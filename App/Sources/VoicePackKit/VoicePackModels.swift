import Foundation
import AVFoundation
#if canImport(AVFAudio)
import AVFAudio
#endif
import Observation
import NKMapCoreSwift
#if canImport(ZIPFoundation)
import ZIPFoundation
#endif

public struct NKCustomVoicePackManifest: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID = UUID()
    public var packName: String
    public var authorName: String
    public var createdAt: Date = Date()
    /// Maps `NKVoiceSlot.id` (`UInt32`) -> relative audio filename inside pack folder (e.g. `"slot_500528.wav"`)
    public var slotFiles: [UInt32: String] = [:]
}

private enum NKQueuedAudioItem: Equatable {
    case customFile(URL)
    case speech(String)
}

/// Section 6 Voice Priority Arbitration (P1 Highest -> P4 Lowest).
/// Smaller rawValue = higher priority.
public enum NKVoicePriority: Int, Sendable, Comparable {
    case p1Arrival = 1      // 抵達播報、終點接近提示
    case p2PreManeuver = 2  // 動作前播報、動作後改播之動作前、關鍵安全警示
    case p3Preview = 3      // 預告動作播報、一般測速照相預告
    case p4PostManeuver = 4 // 動作後「直行 X 後…」距離＋下一動作播報、系統一般狀態

    public static func < (lhs: NKVoicePriority, rhs: NKVoicePriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

private struct NKPendingSafetyUtterance {
    let items: [NKQueuedAudioItem]
    let priority: NKVoicePriority
}

/// Bug #50 Fix: Configurable background music behavior during navigation voice prompts.
public enum NKNavigationMusicMixMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case duckMusic = "壓低音樂音量"
    case mixWithMusic = "與音樂同時播放"
    case pauseSpokenAudio = "暫停音樂／節目"

    public var id: String { rawValue }

    public var descriptionText: String {
        switch self {
        case .duckMusic:
            return "播報時暫時降低背景音樂音量，播報結束後自動恢復原音量（預設）"
        case .mixWithMusic:
            return "維持音樂原本音量不降音，適合不希望音樂忽大忽小的騎士"
        case .pauseSpokenAudio:
            return "播報時暫停 Podcast 或有聲書，音樂仍維持正常播放"
        }
    }
}

/// Manages custom `.nvpack` voice packs, automatic per-slot fallback to `MAP/SND/SOUND.GSD`,
/// native `zh-TW` TTS for signalized traffic-light turn guidance (`800111`), urgent turn preemption,
/// background music ducking (`.duckOthers`), and helmet Bluetooth intercom anti-clipping lead-in silence (`0~500ms`).
@MainActor
@Observable
public final class AudioPromptManager: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    public private(set) var installedPacks: [NKCustomVoicePackManifest] = []
    public var activePackID: UUID? {
        didSet { UserDefaults.standard.set(activePackID?.uuidString, forKey: "nknav.voice.activePackID") }
    }
    /// Configurable 0...500ms silent PCM wake-up buffer so Bluetooth HFP/A2DP intercoms never clip the first word!
    public var bluetoothLeadInSilenceMs: Int {
        didSet { UserDefaults.standard.set(bluetoothLeadInSilenceMs, forKey: "nknav.voice.btLeadInMs") }
    }
    /// Bug #50 Fix: User-configurable background music mix behavior & uniform navigation voice volume.
    public var musicMixMode: NKNavigationMusicMixMode {
        didSet {
            UserDefaults.standard.set(musicMixMode.rawValue, forKey: "nknav.voice.musicMixMode")
            lastAppliedMixMode = nil
        }
    }
    public var voiceVolume: Double {
        didSet { UserDefaults.standard.set(voiceVolume, forKey: "nknav.voice.volume") }
    }
    public var isMuted: Bool = false

    @ObservationIgnored private var promptQueue: [NKQueuedAudioItem] = []
    @ObservationIgnored private var isPlayingQueue: Bool = false
    @ObservationIgnored private var activePriority: NKVoicePriority?
    @ObservationIgnored private var activeIsSafetyAlert: Bool = false
    @ObservationIgnored private var pendingSafetyAlert: NKPendingSafetyUtterance?
    @ObservationIgnored private var playbackEpoch: UInt64 = 0
    @ObservationIgnored private var activeUtteranceID: ObjectIdentifier?
    @ObservationIgnored private var lastAppliedMixMode: NKNavigationMusicMixMode?
    @ObservationIgnored private var activePlayer: AVAudioPlayer?
    @ObservationIgnored private var leadInPlayer: AVAudioPlayer?
    @ObservationIgnored private var chimePlayer: AVAudioPlayer?
    @ObservationIgnored private let speechSynthesizer = AVSpeechSynthesizer()

    public static var voicePacksRootDirectory: URL {
        let dir = BackupManager.userDataDirectory.appendingPathComponent("VoicePacks", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public override init() {
        let savedMs = UserDefaults.standard.object(forKey: "nknav.voice.btLeadInMs") as? Int
        self.bluetoothLeadInSilenceMs = savedMs ?? 220
        self.musicMixMode = UserDefaults.standard.string(forKey: "nknav.voice.musicMixMode")
            .flatMap(NKNavigationMusicMixMode.init(rawValue:)) ?? .duckMusic
        let savedVol = UserDefaults.standard.object(forKey: "nknav.voice.volume") as? Double
        self.voiceVolume = (savedVol != nil) ? min(1.0, max(0.2, savedVol!)) : 0.85
        if let savedStr = UserDefaults.standard.string(forKey: "nknav.voice.activePackID") {
            self.activePackID = UUID(uuidString: savedStr)
        }
        super.init()
        speechSynthesizer.delegate = self
        reloadInstalledPacks()
    }

    public func reloadInstalledPacks() {
        var found: [NKCustomVoicePackManifest] = []
        let fm = FileManager.default
        if let folders = try? fm.contentsOfDirectory(at: Self.voicePacksRootDirectory, includingPropertiesForKeys: nil) {
            for folder in folders {
                let manifestURL = folder.appendingPathComponent("manifest.json")
                if let data = try? Data(contentsOf: manifestURL),
                   let m = try? JSONDecoder().decode(NKCustomVoicePackManifest.self, from: data) {
                    found.append(m)
                }
            }
        }
        installedPacks = found.sorted { $0.createdAt > $1.createdAt }
        if activePackID == nil, let first = installedPacks.first {
            activePackID = first.id
        }
    }

    public func createNewPack(name: String, author: String = "自訂錄製") -> NKCustomVoicePackManifest {
        let pack = NKCustomVoicePackManifest(packName: name, authorName: author)
        saveManifest(pack)
        reloadInstalledPacks()
        activePackID = pack.id
        return pack
    }

    public func folderURL(for packID: UUID) -> URL {
        let url = Self.voicePacksRootDirectory.appendingPathComponent(packID.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public func saveManifest(_ manifest: NKCustomVoicePackManifest) {
        let manifestURL = folderURL(for: manifest.id).appendingPathComponent("manifest.json")
        if let data = try? JSONEncoder().encode(manifest) {
            try? data.write(to: manifestURL, options: .atomic)
        }
        if let idx = installedPacks.firstIndex(where: { $0.id == manifest.id }) {
            installedPacks[idx] = manifest
        }
    }

    public func removeSlotOverride(slotID: UInt32, in packID: UUID) {
        guard var pack = installedPacks.first(where: { $0.id == packID }) else { return }
        if let fileName = pack.slotFiles.removeValue(forKey: slotID) {
            try? FileManager.default.removeItem(at: folderURL(for: packID).appendingPathComponent(fileName))
        }
        saveManifest(pack)
    }

    // MARK: - `.nvpack` Single-File Off-Main Export & Import (`ARCH-02` Hardened)

    public func exportVoicePack(packID: UUID) async throws -> URL {
        guard let pack = installedPacks.first(where: { $0.id == packID }) else {
            throw NSError(domain: "VoicePackKit", code: 404, userInfo: [NSLocalizedDescriptionKey: "找不到指定語音包"])
        }
        let safeName = pack.packName.replacingOccurrences(of: "/", with: "_")
        let srcFolder = folderURL(for: packID)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, any Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).nvpack")
                    try? FileManager.default.removeItem(at: outURL)
                    #if canImport(ZIPFoundation)
                    try FileManager.default.zipItem(at: srcFolder, to: outURL, shouldKeepParent: false)
                    #endif
                    continuation.resume(returning: outURL)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func importVoicePack(from incomingURL: URL) async throws {
        let didAccess = incomingURL.startAccessingSecurityScopedResource()
        defer { if didAccess { incomingURL.stopAccessingSecurityScopedResource() } }

        let rootVoiceDir = Self.voicePacksRootDirectory
        let importedManifest: NKCustomVoicePackManifest? = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("nvpack_\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: tempDir) }

                do {
                    #if canImport(ZIPFoundation)
                    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                    try FileManager.default.unzipItem(at: incomingURL, to: tempDir)
                    let manifestURL = tempDir.appendingPathComponent("manifest.json")
                    var manifest = try JSONDecoder().decode(NKCustomVoicePackManifest.self, from: Data(contentsOf: manifestURL))
                    manifest.id = UUID()

                    let dstFolder = rootVoiceDir.appendingPathComponent(manifest.id.uuidString, isDirectory: true)
                    try? FileManager.default.removeItem(at: dstFolder)
                    try FileManager.default.copyItem(at: tempDir, to: dstFolder)
                    continuation.resume(returning: manifest)
                    #else
                    continuation.resume(returning: nil)
                    #endif
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }

        if let manifest = importedManifest {
            saveManifest(manifest)
            reloadInstalledPacks()
            activePackID = manifest.id
        }
    }

    // MARK: - TTS-First Voice Pack Resolution + P1–P4 Priority Preemption Engine

    /// Resolves ordered `NKVoiceToken` segments into playable items:
    /// - If the active custom voice pack has a user-recorded/imported file for `token.slotID`, plays that file.
    /// - Otherwise falls back to native zh-TW TTS, automatically merging consecutive TTS tokens into a single
    ///   natural utterance so default playback has smooth prosody with zero choppy pauses.
    private func resolveTokensToItems(_ tokens: [NKVoiceToken]) -> [NKQueuedAudioItem] {
        let activePack = activePackID.flatMap { id in installedPacks.first(where: { $0.id == id }) }
        var resolved: [NKQueuedAudioItem] = []
        var ttsBuffer: [(text: String, pauseAfter: Bool)] = []

        func flushTTS() {
            guard !ttsBuffer.isEmpty else { return }
            var out = ""
            for (idx, part) in ttsBuffer.enumerated() {
                let clean = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { continue }
                out.append(clean)
                if part.pauseAfter && idx < ttsBuffer.count - 1 && !clean.hasSuffix("，") {
                    out.append("，")
                }
            }
            ttsBuffer.removeAll()
            let finalStr = out.replacingOccurrences(of: "，，", with: "，")
            if !finalStr.isEmpty {
                resolved.append(.speech(finalStr))
            }
        }

        for token in tokens {
            if let slotID = token.slotID,
               let pack = activePack,
               let relFile = pack.slotFiles[slotID] {
                let fileURL = folderURL(for: pack.id).appendingPathComponent(relFile)
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    flushTTS()
                    resolved.append(.customFile(fileURL))
                    continue
                }
            }
            if !token.text.isEmpty {
                ttsBuffer.append((token.text, token.pauseAfter))
            }
        }
        flushTTS()
        return resolved
    }

    /// Section 6 Navigation Priority Arbitration (Strict No-FIFO Preemption & Drop):
    /// - P1: Immediately interrupts any lower-priority audio.
    /// - P2: Interrupts P3/P4 or replaces an active P2; dropped if P1 is playing.
    /// - P3: Interrupts P4; dropped immediately if P1/P2/P3 is playing.
    /// - P4: Dropped immediately if any voice is currently playing.
    public func enqueueNavigationTokens(_ tokens: [NKVoiceToken], priority: NKVoicePriority) {
        guard !isMuted else { return }
        let items = resolveTokensToItems(tokens)
        guard !items.isEmpty else { return }

        let currentlyBusy = isPlayingQueue || speechSynthesizer.isSpeaking || activePlayer != nil
        if currentlyBusy, let currentP = activePriority {
            switch priority {
            case .p1Arrival:
                break // P1 always preempts
            case .p2PreManeuver:
                if currentP == .p1Arrival {
                    return // Drop P2 while P1 arrival is speaking
                }
                // Preempt P3/P4 and replace stale P2
            case .p3Preview:
                if currentP <= .p3Preview {
                    return // Drop P3 while P1/P2/P3 is speaking
                }
                // Preempt P4
            case .p4PostManeuver:
                return // Drop P4 if anything is currently speaking
            }
            interruptCurrentPlaybackOnly()
        }

        activePriority = priority
        activeIsSafetyAlert = false
        promptQueue = items
        let epoch = playbackEpoch
        Task { await playNextInQueue(needsBluetoothWakeLeadIn: true, expectedEpoch: epoch) }
    }

    /// Safety alerts (speed cameras, overspeed, section speed start/end):
    /// - Immediately preempts low-priority P3/P4 navigation chatter when critical (`<= .p2PreManeuver`).
    /// - Never builds a stale FIFO backlog; if P1/P2 navigation is speaking, keeps only the single latest safety alert
    ///   to play immediately after the maneuver prompt finishes.
    public func enqueueSafetyTokens(_ tokens: [NKVoiceToken], priority: NKVoicePriority = .p3Preview) {
        guard !isMuted else { return }
        let items = resolveTokensToItems(tokens)
        guard !items.isEmpty else { return }

        let currentlyBusy = isPlayingQueue || speechSynthesizer.isSpeaking || activePlayer != nil
        if currentlyBusy, let currentP = activePriority {
            if !activeIsSafetyAlert && priority <= .p2PreManeuver && currentP > .p2PreManeuver {
                interruptCurrentPlaybackOnly()
            } else {
                // Keep at most 1 latest safety alert so critical speed/section warnings are not silently lost
                if pendingSafetyAlert == nil || priority <= pendingSafetyAlert!.priority {
                    pendingSafetyAlert = NKPendingSafetyUtterance(items: items, priority: priority)
                }
                return
            }
        }

        activePriority = priority
        activeIsSafetyAlert = true
        promptQueue = items
        let epoch = playbackEpoch
        Task { await playNextInQueue(needsBluetoothWakeLeadIn: true, expectedEpoch: epoch) }
    }

    public func enqueuePrompt(slotID: UInt32, urgent: Bool = false) {
        enqueuePromptSequence([slotID], urgent: urgent)
    }

    public func enqueuePromptSequence(_ slotIDs: [UInt32], urgent: Bool = false) {
        guard !isMuted, !slotIDs.isEmpty else { return }
        let tokens = slotIDs.map { NKVoiceToken(slotID: $0, text: NKVoiceSlotCatalog.defaultText(for: $0)) }
        let isSafety = slotIDs.contains(where: { $0 >= 700000 && $0 < 701000 && $0 != 700007 })
        if isSafety {
            enqueueSafetyTokens(tokens, priority: urgent ? .p2PreManeuver : .p3Preview)
        } else {
            enqueueNavigationTokens(tokens, priority: urgent ? .p2PreManeuver : .p4PostManeuver)
        }
    }

    public func enqueueTrafficLightTurnPrompt(turnSlotID: UInt32, turnSpeechText: String, urgent: Bool = false) {
        let tokens: [NKVoiceToken] = [
            NKVoiceToken(slotID: 800111, text: NKVoiceSlotCatalog.defaultText(for: 800111)),
            NKVoiceToken(slotID: turnSlotID, text: turnSpeechText.isEmpty ? "轉彎" : turnSpeechText)
        ]
        enqueueNavigationTokens(tokens, priority: urgent ? .p2PreManeuver : .p3Preview)
    }

    public func enqueueGuidedTurnSpeech(_ phrase: String, urgent: Bool = false) {
        enqueueNavigationTokens([NKVoiceToken(slotID: nil, text: phrase)], priority: urgent ? .p2PreManeuver : .p3Preview)
    }

    public func enqueueSpokenText(_ text: String, urgent: Bool = false) {
        guard !isMuted, !text.isEmpty else { return }
        enqueueSafetyTokens([NKVoiceToken(slotID: nil, text: text)], priority: urgent ? .p2PreManeuver : .p3Preview)
    }

    /// Bug #41 + #50 + #53 Fix: Plays a crisp two-tone passing chime (`880Hz -> 1319Hz`) when clearing an
    /// ordinary enforcement camera, using uniform volume & delegate-tracked session deactivation.
    /// Skipped if a voice prompt is already queued/speaking to prevent overlapping audio or ducking glitches.
    public func playCameraPassedChime() {
        guard !isMuted else { return }
        guard !isPlayingQueue && promptQueue.isEmpty && !speechSynthesizer.isSpeaking else { return }
        let chimeData = Self.cachedCameraPassedChimeWav
        activateAudioSession()
        if let player = try? AVAudioPlayer(data: chimeData) {
            player.delegate = self
            player.volume = Float(min(1.0, max(0.2, voiceVolume)))
            chimePlayer = player
            player.play()
        }
    }

    public func stopAllPlayback() {
        pendingSafetyAlert = nil
        interruptCurrentPlaybackOnly()
        chimePlayer?.delegate = nil
        chimePlayer?.stop()
        chimePlayer = nil
        deactivateAudioSessionIfIdle()
    }

    private func interruptCurrentPlaybackOnly() {
        playbackEpoch &+= 1
        activeUtteranceID = nil
        promptQueue.removeAll()
        isPlayingQueue = false
        activePriority = nil
        activeIsSafetyAlert = false
        leadInPlayer?.stop()
        leadInPlayer = nil
        activePlayer?.delegate = nil
        activePlayer?.stop()
        activePlayer = nil
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
    }

    /// Previews the default voice (native zh-TW TTS) for a catalog slot in VoicePack Studio.
    public func previewDefaultGsdSlot(_ slotID: UInt32) async {
        stopAllPlayback()
        let text = NKVoiceSlotCatalog.defaultText(for: slotID)
        guard !text.isEmpty else { return }
        activePriority = .p2PreManeuver
        activeIsSafetyAlert = false
        promptQueue = [.speech(text)]
        let epoch = playbackEpoch
        await playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: epoch)
    }

    public func previewCustomSlot(_ slotID: UInt32, in packID: UUID) {
        stopAllPlayback()
        guard let pack = installedPacks.first(where: { $0.id == packID }),
              let rel = pack.slotFiles[slotID] else { return }
        let fileURL = folderURL(for: packID).appendingPathComponent(rel)
        activateAudioSession()
        if let player = try? AVAudioPlayer(contentsOf: fileURL) {
            player.delegate = self
            player.volume = Float(min(1.0, max(0.2, voiceVolume)))
            activePlayer = player
            player.play()
        }
    }

    private func playNextInQueue(needsBluetoothWakeLeadIn: Bool, expectedEpoch: UInt64) async {
        guard expectedEpoch == playbackEpoch else { return }
        guard !isMuted else {
            isPlayingQueue = false
            activePriority = nil
            activeIsSafetyAlert = false
            deactivateAudioSessionIfIdle()
            return
        }
        if promptQueue.isEmpty {
            if let deferred = pendingSafetyAlert {
                pendingSafetyAlert = nil
                activePriority = deferred.priority
                activeIsSafetyAlert = true
                promptQueue = deferred.items
            } else {
                isPlayingQueue = false
                activePriority = nil
                activeIsSafetyAlert = false
                deactivateAudioSessionIfIdle()
                return
            }
        }
        isPlayingQueue = true
        let nextItem = promptQueue.removeFirst()
        activateAudioSession()

        // Wake sleeping helmet Bluetooth headset with configurable silent PCM lead-in (0~500ms)
        if needsBluetoothWakeLeadIn && bluetoothLeadInSilenceMs > 0 {
            let silenceData = Self.makeSilentWavData(milliseconds: bluetoothLeadInSilenceMs)
            leadInPlayer = try? AVAudioPlayer(data: silenceData)
            leadInPlayer?.play()
            try? await Task.sleep(nanoseconds: UInt64(bluetoothLeadInSilenceMs) * 1_000_000)
            guard expectedEpoch == playbackEpoch, !isMuted else {
                isPlayingQueue = false
                activePriority = nil
                activeIsSafetyAlert = false
                deactivateAudioSessionIfIdle()
                return
            }
        }

        let targetVol = Float(min(1.0, max(0.2, voiceVolume)))
        switch nextItem {
        case .speech(let phrase):
            let utterance = AVSpeechUtterance(string: phrase)
            utterance.voice = AVSpeechSynthesisVoice(language: "zh-TW")
            utterance.rate = 0.52
            utterance.pitchMultiplier = 1.0
            utterance.volume = targetVol
            activeUtteranceID = ObjectIdentifier(utterance)
            speechSynthesizer.speak(utterance)
            return

        case .customFile(let customURL):
            if let player = try? AVAudioPlayer(contentsOf: customURL) {
                player.delegate = self
                player.volume = targetVol
                activePlayer = player
                player.play()
                return
            }
            await playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: expectedEpoch)
        }
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedPlayerID = ObjectIdentifier(player)
        Task { @MainActor in
            if self.chimePlayer.map({ ObjectIdentifier($0) }) == finishedPlayerID {
                self.chimePlayer = nil
                self.deactivateAudioSessionIfIdle()
                return
            }
            if self.activePlayer.map({ ObjectIdentifier($0) }) == finishedPlayerID {
                self.activePlayer = nil
            }
            guard !self.isMuted else {
                self.isPlayingQueue = false
                self.deactivateAudioSessionIfIdle()
                return
            }
            if self.isPlayingQueue {
                await self.playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: self.playbackEpoch)
            } else {
                self.deactivateAudioSessionIfIdle()
            }
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let finishedID = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard self.activeUtteranceID == finishedID else { return }
            self.activeUtteranceID = nil
            guard !self.isMuted else {
                self.isPlayingQueue = false
                self.activePriority = nil
                self.activeIsSafetyAlert = false
                self.deactivateAudioSessionIfIdle()
                return
            }
            await self.playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: self.playbackEpoch)
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let cancelledID = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard self.activeUtteranceID == cancelledID else { return }
            self.activeUtteranceID = nil
            if !self.isMuted && !self.promptQueue.isEmpty && !self.isPlayingQueue {
                await self.playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: self.playbackEpoch)
            } else if self.promptQueue.isEmpty && !self.speechSynthesizer.isSpeaking {
                self.isPlayingQueue = false
                self.activePriority = nil
                self.activeIsSafetyAlert = false
                self.deactivateAudioSessionIfIdle()
            }
        }
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        if lastAppliedMixMode != musicMixMode {
            let mode: AVAudioSession.Mode
            let options: AVAudioSession.CategoryOptions
            switch musicMixMode {
            case .duckMusic:
                mode = .voicePrompt
                options = [.duckOthers, .allowBluetoothA2DP]
            case .mixWithMusic:
                mode = .default
                options = [.mixWithOthers, .allowBluetoothA2DP]
            case .pauseSpokenAudio:
                mode = .spokenAudio
                options = [.interruptSpokenAudioAndMixWithOthers, .allowBluetoothA2DP]
            }
            try? session.setCategory(.playback, mode: mode, options: options)
            lastAppliedMixMode = musicMixMode
        }
        try? session.setActive(true)
    }

    private func deactivateAudioSessionIfIdle() {
        guard !isPlayingQueue,
              promptQueue.isEmpty,
              chimePlayer == nil,
              activePlayer == nil,
              !speechSynthesizer.isSpeaking else {
            return
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    /// DEF-08 Fix: Synthesizes a 16kHz 16-bit mono RIFF WAVE buffer with `-65 dBFS` imperceptible
    /// comfort-noise dither (`±12` LSB alternating samples) instead of pure digital zeros (`0x0000`),
    /// guaranteeing Qualcomm/CSR helmet Bluetooth intercom DSP gates wake up before the voice prompt starts!
    private static func makeSilentWavData(milliseconds: Int) -> Data {
        let sampleRate: UInt32 = 16_000
        let numSamples = max(160, Int(sampleRate) * milliseconds / 1000)
        let dataBytes = UInt32(numSamples * 2)
        let riffSize = 36 + dataBytes

        var header = Data(capacity: 44 + Int(dataBytes))
        header.append("RIFF".data(using: .ascii)!)
        withUnsafeBytes(of: riffSize.littleEndian) { header.append(contentsOf: $0) }
        header.append("WAVEfmt ".data(using: .ascii)!)
        withUnsafeBytes(of: UInt32(16).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { header.append(contentsOf: $0) } // PCM
        withUnsafeBytes(of: UInt16(1).littleEndian) { header.append(contentsOf: $0) } // Mono
        withUnsafeBytes(of: sampleRate.littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: (sampleRate * 2).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(2).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(16).littleEndian) { header.append(contentsOf: $0) }
        header.append("data".data(using: .ascii)!)
        withUnsafeBytes(of: dataBytes.littleEndian) { header.append(contentsOf: $0) }

        var pcm = [Int16](repeating: 0, count: numSamples)
        for i in 0..<numSamples {
            pcm[i] = (i & 1 == 0) ? Int16(12) : Int16(-12) // ~ -68 dBFS wake-up tone
        }
        pcm.withUnsafeBufferPointer { buf in
            header.append(UnsafeBufferPointer(
                start: UnsafeRawPointer(buf.baseAddress)?.assumingMemoryBound(to: UInt8.self),
                count: Int(dataBytes)
            ))
        }
        return header
    }

    private static let cachedCameraPassedChimeWav: Data = makeCameraPassedChimeWav()

    private static func makeCameraPassedChimeWav() -> Data {
        let sampleRate = 22_050
        let tone1Count = Int(Double(sampleRate) * 0.085)
        let gapCount = Int(Double(sampleRate) * 0.020)
        let tone2Count = Int(Double(sampleRate) * 0.135)
        let totalSamples = tone1Count + gapCount + tone2Count
        let dataBytes = UInt32(totalSamples * 2)
        let riffSize = 36 + dataBytes

        var header = Data(capacity: 44 + Int(dataBytes))
        header.append("RIFF".data(using: .ascii)!)
        withUnsafeBytes(of: riffSize.littleEndian) { header.append(contentsOf: $0) }
        header.append("WAVEfmt ".data(using: .ascii)!)
        withUnsafeBytes(of: UInt32(16).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(sampleRate).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(sampleRate * 2).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(2).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(16).littleEndian) { header.append(contentsOf: $0) }
        header.append("data".data(using: .ascii)!)
        withUnsafeBytes(of: dataBytes.littleEndian) { header.append(contentsOf: $0) }

        var pcm = [Int16](repeating: 0, count: totalSamples)
        let amp = 9500.0
        for i in 0..<tone1Count {
            let t = Double(i) / Double(sampleRate)
            let env = sin(Double.pi * Double(i) / Double(tone1Count))
            pcm[i] = Int16((amp * env * sin(2.0 * Double.pi * 880.0 * t)).rounded())
        }
        let tone2Start = tone1Count + gapCount
        for i in 0..<tone2Count {
            let t = Double(i) / Double(sampleRate)
            let env = sin(Double.pi * Double(i) / Double(tone2Count))
            pcm[tone2Start + i] = Int16((amp * env * sin(2.0 * Double.pi * 1318.5 * t)).rounded())
        }
        pcm.withUnsafeBufferPointer { buf in
            header.append(UnsafeBufferPointer(
                start: UnsafeRawPointer(buf.baseAddress)?.assumingMemoryBound(to: UInt8.self),
                count: Int(dataBytes)
            ))
        }
        return header
    }
}
