import Foundation
import AVFoundation
import CryptoKit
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
    /// Req #78 (v1.0.35): Optional per-language custom TTS text overrides bundled in `.nvpack` (`[bcp47: [slotID: text]]`).
    public var customTexts: [String: [UInt32: String]]? = nil

    public init(
        id: UUID = UUID(),
        packName: String,
        authorName: String = "自訂錄製",
        createdAt: Date = Date(),
        slotFiles: [UInt32: String] = [:],
        customTexts: [String: [UInt32: String]]? = nil
    ) {
        self.id = id
        self.packName = packName
        self.authorName = authorName
        self.createdAt = createdAt
        self.slotFiles = slotFiles
        self.customTexts = customTexts
    }

    private enum CodingKeys: String, CodingKey {
        case id, packName, authorName, createdAt, slotFiles, customTexts
    }

    /// Bug #117 (v1.0.47): Tolerant decoder accepting BOTH standard JSON object `"slotFiles": {"900001": "slot_900001.wav"}`
    /// (per custom voice pack spec) AND legacy Swift `[UInt32: String]` alternating-array encoding, with optional `id`/`authorName`/`createdAt`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let uuid = try? c.decode(UUID.self, forKey: .id) {
            self.id = uuid
        } else if let uuidStr = try? c.decode(String.self, forKey: .id), let parsed = UUID(uuidString: uuidStr) {
            self.id = parsed
        } else {
            self.id = UUID()
        }
        self.packName = (try? c.decode(String.self, forKey: .packName))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.authorName = (try? c.decode(String.self, forKey: .authorName))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "自訂語音包"

        if let date = try? c.decode(Date.self, forKey: .createdAt) {
            self.createdAt = date
        } else if let isoStr = try? c.decode(String.self, forKey: .createdAt) {
            let iso = ISO8601DateFormatter()
            self.createdAt = iso.date(from: isoStr) ?? Date()
        } else {
            self.createdAt = Date()
        }

        var parsedSlots: [UInt32: String] = [:]
        if let strMap = try? c.decode([String: String].self, forKey: .slotFiles) {
            for (k, v) in strMap {
                if let sid = UInt32(k.trimmingCharacters(in: .whitespacesAndNewlines)), !v.isEmpty {
                    parsedSlots[sid] = v
                }
            }
        } else if let legacyMap = try? c.decode([UInt32: String].self, forKey: .slotFiles) {
            parsedSlots = legacyMap
        }
        self.slotFiles = parsedSlots

        if let strTexts = try? c.decode([String: [String: String]].self, forKey: .customTexts) {
            var out: [String: [UInt32: String]] = [:]
            for (lang, inner) in strTexts {
                var innerOut: [UInt32: String] = [:]
                for (k, v) in inner {
                    if let sid = UInt32(k.trimmingCharacters(in: .whitespacesAndNewlines)), !v.isEmpty {
                        innerOut[sid] = v
                    }
                }
                if !innerOut.isEmpty { out[lang] = innerOut }
            }
            self.customTexts = out.isEmpty ? nil : out
        } else if let legacyTexts = try? c.decode([String: [UInt32: String]].self, forKey: .customTexts) {
            self.customTexts = legacyTexts.isEmpty ? nil : legacyTexts
        } else {
            self.customTexts = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(packName, forKey: .packName)
        try c.encode(authorName, forKey: .authorName)
        try c.encode(createdAt, forKey: .createdAt)
        let strSlots = Dictionary(uniqueKeysWithValues: slotFiles.map { (String($0.key), $0.value) })
        try c.encode(strSlots, forKey: .slotFiles)
        if let customTexts, !customTexts.isEmpty {
            let strTexts = customTexts.mapValues { inner in
                Dictionary(uniqueKeysWithValues: inner.map { (String($0.key), $0.value) })
            }
            try c.encode(strTexts, forKey: .customTexts)
        }
    }
}

/// Bug #123 / Req #96 (v1.0.51): Unified broadcast loudness boost applied to custom `.nvpack` audio packs
/// (WAV/MP3/M4A), VOICEVOX `.vvm`, and System TTS so Bluetooth headsets & helmet intercoms are genuinely loud!
public enum NKVoiceBoostLevel: Int, CaseIterable, Codable, Sendable, Identifiable {
    case off = 0       // 原音（不額外增益）
    case standard = 1  // 標準增強（約 -10 dBFS RMS）
    case ultra = 2     // 藍牙／安全帽超強（約 -6.9 dBFS RMS，最高 +19 dB 軟限幅，預設）

    public var id: Int { rawValue }
}

/// Req #91 (v1.0.48): For Japanese voice with an active `.nvpack` audio pack, chooses which engine voices slots
/// that do NOT have a custom recorded audio clip in the pack.
public enum NKJapaneseMissingSlotFallback: String, CaseIterable, Codable, Sendable, Identifiable {
    case systemTTS = "systemTTS"
    case voicevox = "voicevox"

    public var id: String { rawValue }
}

/// Req #89 (v1.0.45): Cleanly separates System TTS text scripts from per-character VOICEVOX script packs.
public enum NKVoiceScriptTarget: Hashable, Sendable {
    case systemTTS(NKVoiceLanguage)
    case voicevoxCharacter(String)
}

/// Req #78 & #89 (v1.0.45): Strict playback resolution order for every voice slot:
/// `customAudio` (imported/recorded clip) > VOICEVOX character script pack (when active) OR System TTS text;
/// Easter Egg slots (`990001`–`990008`) resolve to `.disabledOnSystemTTS` when using System TTS without audio.
public enum NKVoiceSlotSource: Sendable, Equatable {
    case customAudio
    case voicevoxCustomScript
    case voicevoxDefaultScript
    case customText
    case defaultText
    case disabledOnSystemTTS
}

private enum NKSpeechEngineMode: Equatable {
    case auto(systemFallback: String?)
    case systemTtsOnly(NKVoiceLanguage)
    case voicevoxOnly
}

private enum NKQueuedAudioItem: Equatable {
    case customFile(URL)
    case speech(String, Double, NKSpeechEngineMode) // (phrase, postUtteranceDelaySeconds, engineMode)
}

/// Section 6 Voice Priority Arbitration (P1 Highest -> P4 Lowest).
/// Smaller rawValue = higher priority.
public enum NKVoicePriority: Int, Sendable, Comparable {
    case p1Arrival = 1      // 抵達播報、終點接近提示
    case p2PreManeuver = 2  // 動作前播報、動作後改播之動作前、關鍵安全警示
    case p3Preview = 3      // 預告動作播報、一般測速照相預告
    case p4PostManeuver = 4 // 動作後「繼續行駛 X 後…」距離＋下一動作播報、系統一般狀態

    public static func < (lhs: NKVoicePriority, rhs: NKVoicePriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

private struct NKPendingUtterance {
    let items: [NKQueuedAudioItem]
    let priority: NKVoicePriority
    let isSafety: Bool
    let isProtected: Bool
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
    /// Req #77 (v1.0.34): Native on-device VOICEVOX `.vvm` voice engine (ずんだもん & any `.vvm` character pack!).
    public let voicevox = VoicevoxEngineManager()
    public private(set) var installedPacks: [NKCustomVoicePackManifest] = []
    /// Bug #118 (v1.0.48): `.nvpack` / `.nvpak` archive files discovered inside app Documents (`VoicePacks/`, root, `VoicevoxModels/`).
    public private(set) var detectedLocalPackArchives: [URL] = []
    @ObservationIgnored private var packFolderURLsByID: [UUID: URL] = [:]
    /// Req #78 (v1.0.35): Per-language user-edited TTS text overrides (`[NKVoiceLanguage.rawValue: [slotID: customText]]`),
    /// persisted under `"nknav.voice.customTtsTexts.v1"` so it is automatically included in `.nkbak` backups!
    public private(set) var customTtsTextsByLanguage: [String: [UInt32: String]] = [:]
    public var activePackID: UUID? {
        didSet { UserDefaults.standard.set(activePackID?.uuidString, forKey: "nknav.voice.activePackID") }
    }
    /// Req #91 (v1.0.48): When using a custom `.nvpack` under Japanese voice, chooses whether missing slots fall back
    /// to standard Japanese System TTS or the active VOICEVOX `.vvm` character!
    public var japanesePackFallbackMode: NKJapaneseMissingSlotFallback {
        didSet { UserDefaults.standard.set(japanesePackFallbackMode.rawValue, forKey: "nknav.voice.jpPackFallbackMode") }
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
    /// Bug #50 & #123 Fix: Wide voice volume scaling (0.1...1.0) + 3-tier broadcast loudness boost (`voiceBoostLevel`),
    /// applied uniformly to custom `.nvpack` audio files, VOICEVOX `.vvm`, AND System TTS!
    public var voiceVolume: Double {
        didSet { UserDefaults.standard.set(voiceVolume, forKey: "nknav.voice.volume") }
    }
    public var voiceBoostLevel: NKVoiceBoostLevel {
        didSet {
            UserDefaults.standard.set(voiceBoostLevel.rawValue, forKey: "nknav.voice.boostLevel")
            UserDefaults.standard.set(voiceBoostLevel != .off, forKey: "nknav.voice.loudnessBoost")
            boostedCustomClipCache.removeAll()
            lastAppliedMixMode = nil
        }
    }
    public var voiceLoudnessBoost: Bool {
        get { voiceBoostLevel != .off }
        set { voiceBoostLevel = newValue ? .ultra : .off }
    }
    /// Req #74 & #75 (v1.0.32–v1.0.33): Independent navigation voice language (`zh-TW` / `en-US` / `ja-JP`), decoupled from UI language!
    /// Bug #106 (v1.0.39): Switching voice language resets active voice-pack selections (`.nvpack` and Japanese-only VOICEVOX)
    /// back to default so the newly chosen language speaks cleanly and UI pickers stay synchronized!
    public var voiceLanguage: NKVoiceLanguage {
        didSet {
            UserDefaults.standard.set(voiceLanguage.rawValue, forKey: "nknav.voice.language")
            guard oldValue != voiceLanguage else { return }
            if activePackID != nil {
                activePackID = nil
            }
            if voiceLanguage != .japanese && voicevox.isActive {
                voicevox.deactivateVoicevox(markUserDisabled: true)
            }
        }
    }
    /// Req #76 (v1.0.33): Enables playful Easter Egg voice prompts (Slots 990001–990008, Zundamon Japanese scripts
    /// out-of-the-box via TTS or custom imported VOICEVOX `.wav`/`.mp3`/`.m4a` files). Never blocks safety prompts!
    public var enableEasterEggVoices: Bool {
        didSet { UserDefaults.standard.set(enableEasterEggVoices, forKey: "nknav.voice.easterEggs") }
    }
    public var isMuted: Bool = false {
        didSet {
            if isMuted {
                setContinuousOverspeedAlarm(active: false)
            }
        }
    }
    /// Req #52 (v1.0.24): True while the highest-priority P0 continuous overspeed radar beep is sounding.
    public private(set) var isOverspeedAlarmActive: Bool = false

    /// Bug #63 Helper: True while speaking a `POST_MANEUVER` (P4) navigation announcement so post-turn cameras wait cleanly.
    public var isSpeakingNavigationPostManeuver: Bool {
        (isPlayingQueue || speechSynthesizer.isSpeaking || activePlayer != nil) && !activeIsSafetyAlert && activePriority == .p4PostManeuver
    }

    /// Bug #95 (v1.0.31) Helper: True while a speed camera / enforcement voice alert is actively playing so the P0
    /// overspeed beep waits cleanly until the camera announcement finishes or gets interrupted!
    public var isSpeakingSafetyAlert: Bool {
        (isPlayingQueue || speechSynthesizer.isSpeaking || activePlayer != nil) && activeIsSafetyAlert
    }

    /// Req #51 (v1.0.24): True while any navigation or safety utterance is actively speaking or queued.
    public var isBusySpeaking: Bool {
        isPlayingQueue || speechSynthesizer.isSpeaking || activePlayer != nil
    }

    @ObservationIgnored private var promptQueue: [NKQueuedAudioItem] = []
    @ObservationIgnored private var isPlayingQueue: Bool = false
    @ObservationIgnored private var activePriority: NKVoicePriority?
    @ObservationIgnored private var activeIsSafetyAlert: Bool = false
    @ObservationIgnored private var activeIsProtected: Bool = false
    /// Req #51 (v1.0.24): Separate nav vs safety follow-up slots so camera & turn follow-ups NEVER overwrite each other!
    @ObservationIgnored private var pendingNavFollowUp: NKPendingUtterance?
    @ObservationIgnored private var pendingSafetyFollowUp: NKPendingUtterance?
    @ObservationIgnored private var currentItemStartedAt: TimeInterval = 0
    @ObservationIgnored private var currentItemEstimatedDuration: TimeInterval = 0
    @ObservationIgnored private var playbackEpoch: UInt64 = 0
    @ObservationIgnored private var activeUtteranceID: ObjectIdentifier?
    @ObservationIgnored private var activeUtteranceDidStart: Bool = false
    @ObservationIgnored private var lastAppliedMixMode: NKNavigationMusicMixMode?
    @ObservationIgnored private var activePlayer: AVAudioPlayer?
    @ObservationIgnored private var leadInPlayer: AVAudioPlayer?
    @ObservationIgnored private var chimePlayer: AVAudioPlayer?
    @ObservationIgnored private var overspeedAlarmPlayer: AVAudioPlayer?
    @ObservationIgnored private var speechSynthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var ttsRenderSynthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var currentSpeechPauseAfterSec: Double = 0.0
    @ObservationIgnored private var isSynthesizingAudio: Bool = false
    @ObservationIgnored private var queueRunnerTask: Task<Void, Never>?
    @ObservationIgnored private var prefetchTask: Task<Void, Never>?
    @ObservationIgnored private var utteranceWatchdogTask: Task<Void, Never>?
    @ObservationIgnored private var deactivateSessionTask: Task<Void, Never>?
    @ObservationIgnored private var sessionObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var isAudioSessionActive: Bool = false
    @ObservationIgnored private var lastEasterEggTimestamps: [UInt32: TimeInterval] = [:]
    @ObservationIgnored private var boostedCustomClipCache: [String: Data] = [:]

    public static var voicePacksRootDirectory: URL {
        let dir = BackupManager.userDataDirectory.appendingPathComponent("VoicePacks", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Bug #118 (v1.0.48): Top-level visible `Documents/VoicePacks/` folder in iOS Files App (`我的 iPhone → NKNav 導航 → VoicePacks`)
    /// so users can simply drop `.nvpack` / `.nvpak` files or unzipped folders directly into it!
    public static var visibleVoicePacksDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? BackupManager.userDataDirectory
        let dir = docs.appendingPathComponent("VoicePacks", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public override init() {
        let savedMs = UserDefaults.standard.object(forKey: "nknav.voice.btLeadInMs") as? Int
        self.bluetoothLeadInSilenceMs = savedMs ?? 220
        self.musicMixMode = UserDefaults.standard.string(forKey: "nknav.voice.musicMixMode")
            .flatMap(NKNavigationMusicMixMode.init(rawValue:)) ?? .duckMusic
        let savedVol = UserDefaults.standard.object(forKey: "nknav.voice.volume") as? Double
        self.voiceVolume = (savedVol != nil) ? min(1.0, max(0.1, savedVol!)) : 1.0
        if let savedLevel = UserDefaults.standard.object(forKey: "nknav.voice.boostLevel") as? Int,
           let parsedLevel = NKVoiceBoostLevel(rawValue: savedLevel) {
            self.voiceBoostLevel = parsedLevel
        } else {
            let legacyBoost = UserDefaults.standard.object(forKey: "nknav.voice.loudnessBoost") as? Bool ?? true
            self.voiceBoostLevel = legacyBoost ? .ultra : .off
        }
        self.voiceLanguage = UserDefaults.standard.string(forKey: "nknav.voice.language")
            .flatMap(NKVoiceLanguage.init(rawValue:)) ?? .traditionalChinese
        self.enableEasterEggVoices = UserDefaults.standard.object(forKey: "nknav.voice.easterEggs") as? Bool ?? true
        self.japanesePackFallbackMode = UserDefaults.standard.string(forKey: "nknav.voice.jpPackFallbackMode")
            .flatMap(NKJapaneseMissingSlotFallback.init(rawValue:)) ?? .systemTTS
        if let savedStr = UserDefaults.standard.string(forKey: "nknav.voice.activePackID") {
            self.activePackID = UUID(uuidString: savedStr)
        }
        self.customTtsTextsByLanguage = Self.loadCustomTtsTextsFromDefaults()
        super.init()
        speechSynthesizer.delegate = self
        installAudioSessionObservers()
        _ = Self.visibleVoicePacksDirectory
        reloadInstalledPacks()
        scanLocalVoicePackArchives()
    }

    private func installAudioSessionObservers() {
        let nc = NotificationCenter.default
        sessionObservers.append(nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let typeVal = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor [weak self] in
                guard let self, let typeVal,
                      let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
                if type == .began {
                    self.isAudioSessionActive = false
                    self.interruptCurrentPlaybackOnly()
                } else if type == .ended {
                    self.lastAppliedMixMode = nil
                    self.recreateSpeechSynthesizer()
                    // Audit #13 (v1.0.25): Zero-latency auto-resume of P0 overspeed alarm after phone call interruption ends
                    if self.isOverspeedAlarmActive && !self.isMuted {
                        self.setContinuousOverspeedAlarm(active: true)
                    }
                }
            }
        })
        sessionObservers.append(nc.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isAudioSessionActive = false
                self.lastAppliedMixMode = nil
                self.interruptCurrentPlaybackOnly()
                self.recreateSpeechSynthesizer()
            }
        })
    }

    private func recreateSpeechSynthesizer() {
        speechSynthesizer.delegate = nil
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
        let fresh = AVSpeechSynthesizer()
        fresh.delegate = self
        speechSynthesizer = fresh
    }

    /// Audit #12 (v1.0.25): Hot-reloads persisted voice preferences & restored custom packs right after `.nkbak` restore.
    public func reloadFromUserDefaults() {
        let savedMs = UserDefaults.standard.object(forKey: "nknav.voice.btLeadInMs") as? Int
        self.bluetoothLeadInSilenceMs = savedMs ?? 220
        self.musicMixMode = UserDefaults.standard.string(forKey: "nknav.voice.musicMixMode")
            .flatMap(NKNavigationMusicMixMode.init(rawValue:)) ?? .duckMusic
        let savedVol = UserDefaults.standard.object(forKey: "nknav.voice.volume") as? Double
        self.voiceVolume = (savedVol != nil) ? min(1.0, max(0.1, savedVol!)) : 1.0
        if let savedLevel = UserDefaults.standard.object(forKey: "nknav.voice.boostLevel") as? Int,
           let parsedLevel = NKVoiceBoostLevel(rawValue: savedLevel) {
            self.voiceBoostLevel = parsedLevel
        } else {
            let legacyBoost = UserDefaults.standard.object(forKey: "nknav.voice.loudnessBoost") as? Bool ?? true
            self.voiceBoostLevel = legacyBoost ? .ultra : .off
        }
        self.voiceLanguage = UserDefaults.standard.string(forKey: "nknav.voice.language")
            .flatMap(NKVoiceLanguage.init(rawValue:)) ?? .traditionalChinese
        self.enableEasterEggVoices = UserDefaults.standard.object(forKey: "nknav.voice.easterEggs") as? Bool ?? true
        self.japanesePackFallbackMode = UserDefaults.standard.string(forKey: "nknav.voice.jpPackFallbackMode")
            .flatMap(NKJapaneseMissingSlotFallback.init(rawValue:)) ?? .systemTTS
        if let savedStr = UserDefaults.standard.string(forKey: "nknav.voice.activePackID") {
            self.activePackID = UUID(uuidString: savedStr)
        } else {
            self.activePackID = nil
        }
        self.lastAppliedMixMode = nil
        self.customTtsTextsByLanguage = Self.loadCustomTtsTextsFromDefaults()
        reloadInstalledPacks()
        scanLocalVoicePackArchives()
        voicevox.reloadFromUserDefaults()
    }

    // MARK: - Req #78 (v1.0.35): Per-Slot Custom TTS Text Overrides & 3-Tier Source Resolution

    private static let customTtsDefaultsKey = "nknav.voice.customTtsTexts.v1"

    private static func loadCustomTtsTextsFromDefaults() -> [String: [UInt32: String]] {
        guard let data = UserDefaults.standard.data(forKey: customTtsDefaultsKey),
              let decoded = try? JSONDecoder().decode([String: [UInt32: String]].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func persistCustomTtsTexts() {
        if let data = try? JSONEncoder().encode(customTtsTextsByLanguage) {
            UserDefaults.standard.set(data, forKey: Self.customTtsDefaultsKey)
        }
    }

    public func hasCustomAudioClip(for slotID: UInt32) -> Bool {
        guard let packID = activePackID,
              let pack = installedPacks.first(where: { $0.id == packID }),
              let relFile = pack.slotFiles[slotID] else {
            return false
        }
        let fileURL = folderURL(for: pack.id).appendingPathComponent(relFile)
        return FileManager.default.fileExists(atPath: fileURL.path)
    }

    /// Req #88 & #91 (v1.0.48): True when Japanese VOICEVOX `.vvm` neural character synthesis is actively governing speech:
    /// - Strictly disabled for non-Japanese voice languages (`zh-TW` / `en-US`).
    /// - When a custom `.nvpack` audio pack is active under Japanese, obeys `japanesePackFallbackMode` (`.voicevox` vs `.systemTTS`)!
    public var isVoicevoxSpeechActive: Bool {
        guard voiceLanguage == .japanese && voicevox.isActive else { return false }
        if activePackID != nil {
            return japanesePackFallbackMode == .voicevox
        }
        return true
    }

    /// Req #89 (v1.0.45): The script target currently governing active playback (VOICEVOX character pack vs System TTS language).
    public var activeScriptTarget: NKVoiceScriptTarget {
        if isVoicevoxSpeechActive && !voicevox.activeCharacterKey.isEmpty {
            return .voicevoxCharacter(voicevox.activeCharacterKey)
        }
        return .systemTTS(voiceLanguage)
    }

    /// Req #88 (v1.0.45): Default System TTS is STRICTLY prohibited from speaking Easter Egg prompts (`990001`–`990008`).
    /// Easter Eggs may ONLY play when `enableEasterEggVoices == true` AND either:
    /// 1. The active custom `.nvpack` has an imported/recorded audio clip for `slotID`, OR
    /// 2. A VOICEVOX `.vvm` character pack is actively enabled (`isVoicevoxSpeechActive`).
    public func canPlayEasterEggVoice(for slotID: UInt32) -> Bool {
        guard enableEasterEggVoices else { return false }
        return hasCustomAudioClip(for: slotID) || isVoicevoxSpeechActive
    }

    /// Returns the user-edited custom System TTS text for `(language, slotID)` if modified, or `nil` when using default text.
    /// Completely isolated from VOICEVOX character script packs!
    public func customTtsText(for slotID: UInt32, language: NKVoiceLanguage? = nil) -> String? {
        let langKey = (language ?? voiceLanguage).rawValue
        if let packID = activePackID,
           let pack = installedPacks.first(where: { $0.id == packID }),
           let packText = pack.customTexts?[langKey]?[slotID]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !packText.isEmpty {
            return packText
        }
        if let text = customTtsTextsByLanguage[langKey]?[slotID]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            return text
        }
        return nil
    }

    /// Effective System TTS text after applying user custom text override (or clean built-in default if unchanged).
    public func effectiveTtsText(for slotID: UInt32, language: NKVoiceLanguage? = nil, fallback: String? = nil) -> String {
        let lang = language ?? voiceLanguage
        if let custom = customTtsText(for: slotID, language: lang) {
            return custom
        }
        let catalog = NKVoiceSlotCatalog.defaultText(for: slotID, language: lang)
        if !catalog.isEmpty {
            return catalog
        }
        return fallback ?? ""
    }

    /// Built-in default script for a specific `NKVoiceScriptTarget` (System TTS language vs VOICEVOX character pack).
    public func defaultScript(for slotID: UInt32, target: NKVoiceScriptTarget) -> String {
        switch target {
        case .systemTTS(let lang):
            return NKVoiceSlotCatalog.defaultText(for: slotID, language: lang)
        case .voicevoxCharacter(let charKey):
            return voicevox.defaultScript(for: slotID, characterKey: charKey)
        }
    }

    /// User-edited custom script for a specific `NKVoiceScriptTarget` (strictly isolated between System TTS & VOICEVOX characters).
    public func customScript(for slotID: UInt32, target: NKVoiceScriptTarget) -> String? {
        switch target {
        case .systemTTS(let lang):
            return customTtsText(for: slotID, language: lang)
        case .voicevoxCharacter(let charKey):
            return voicevox.customScript(for: slotID, characterKey: charKey)
        }
    }

    /// Effective script for a specific `NKVoiceScriptTarget` (`customScript > defaultScript`).
    public func effectiveScript(for slotID: UInt32, target: NKVoiceScriptTarget, fallback: String? = nil) -> String {
        switch target {
        case .systemTTS(let lang):
            return effectiveTtsText(for: slotID, language: lang, fallback: fallback)
        case .voicevoxCharacter(let charKey):
            return voicevox.effectiveScript(for: slotID, characterKey: charKey, fallback: fallback)
        }
    }

    public func setCustomScript(_ text: String?, for slotID: UInt32, target: NKVoiceScriptTarget) {
        switch target {
        case .systemTTS(let lang):
            setCustomTtsText(text, for: slotID, language: lang)
        case .voicevoxCharacter(let charKey):
            voicevox.setCustomScript(text, for: slotID, characterKey: charKey)
        }
    }

    public func resetAllCustomScripts(for target: NKVoiceScriptTarget) {
        switch target {
        case .systemTTS(let lang):
            resetAllCustomTtsTexts(for: lang)
        case .voicevoxCharacter(let charKey):
            voicevox.resetAllCustomScripts(for: charKey)
        }
    }

    public func customizedScriptCount(for target: NKVoiceScriptTarget) -> Int {
        switch target {
        case .systemTTS(let lang):
            return customizedTextCount(for: lang)
        case .voicevoxCharacter(let charKey):
            return voicevox.customizedScriptCount(for: charKey)
        }
    }

    /// Reports which tier currently governs playback for `slotID` under `target` (defaults to `activeScriptTarget`).
    public func playbackSource(for slotID: UInt32, target: NKVoiceScriptTarget? = nil) -> NKVoiceSlotSource {
        if hasCustomAudioClip(for: slotID) {
            return .customAudio
        }
        let resolvedTarget = target ?? activeScriptTarget
        switch resolvedTarget {
        case .voicevoxCharacter(let charKey):
            if voicevox.customScript(for: slotID, characterKey: charKey) != nil {
                return .voicevoxCustomScript
            }
            return .voicevoxDefaultScript
        case .systemTTS(let lang):
            if NKVoiceSlotCatalog.isEasterEggSlot(slotID) {
                return .disabledOnSystemTTS
            }
            if customTtsText(for: slotID, language: lang) != nil {
                return .customText
            }
            return .defaultText
        }
    }

    public func setCustomTtsText(_ text: String?, for slotID: UInt32, language: NKVoiceLanguage? = nil) {
        let lang = language ?? voiceLanguage
        let langKey = lang.rawValue
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let builtInDefault = NKVoiceSlotCatalog.defaultText(for: slotID, language: lang)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var langDict = customTtsTextsByLanguage[langKey] ?? [:]
        if trimmed.isEmpty || trimmed == builtInDefault {
            langDict.removeValue(forKey: slotID)
        } else {
            langDict[slotID] = trimmed
        }
        if langDict.isEmpty {
            customTtsTextsByLanguage.removeValue(forKey: langKey)
        } else {
            customTtsTextsByLanguage[langKey] = langDict
        }
        persistCustomTtsTexts()

        // Also mirror into active custom pack manifest if one is active so `.nvpack` export preserves custom text!
        if let packID = activePackID, var pack = installedPacks.first(where: { $0.id == packID }) {
            var allPackTexts = pack.customTexts ?? [:]
            var pDict = allPackTexts[langKey] ?? [:]
            if trimmed.isEmpty || trimmed == builtInDefault {
                pDict.removeValue(forKey: slotID)
            } else {
                pDict[slotID] = trimmed
            }
            if pDict.isEmpty {
                allPackTexts.removeValue(forKey: langKey)
            } else {
                allPackTexts[langKey] = pDict
            }
            pack.customTexts = allPackTexts.isEmpty ? nil : allPackTexts
            saveManifest(pack)
        }
    }

    public func resetAllCustomTtsTexts(for language: NKVoiceLanguage? = nil) {
        let langKey = (language ?? voiceLanguage).rawValue
        customTtsTextsByLanguage.removeValue(forKey: langKey)
        persistCustomTtsTexts()
        if let packID = activePackID, var pack = installedPacks.first(where: { $0.id == packID }) {
            pack.customTexts?.removeValue(forKey: langKey)
            if pack.customTexts?.isEmpty == true {
                pack.customTexts = nil
            }
            saveManifest(pack)
        }
    }

    public func customizedTextCount(for language: NKVoiceLanguage? = nil) -> Int {
        let lang = language ?? voiceLanguage
        var count = 0
        for slot in NKVoiceSlotCatalog.allSlots where customTtsText(for: slot.id, language: lang) != nil {
            count += 1
        }
        return count
    }

    public func customizedAudioCount() -> Int {
        guard let packID = activePackID,
              let pack = installedPacks.first(where: { $0.id == packID }) else {
            return 0
        }
        return pack.slotFiles.count
    }

    public func reloadInstalledPacks() {
        var found: [NKCustomVoicePackManifest] = []
        var folderMap: [UUID: URL] = [:]
        let fm = FileManager.default
        let searchRoots = [Self.voicePacksRootDirectory, Self.visibleVoicePacksDirectory]
        for root in searchRoots {
            if let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for folder in entries {
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else { continue }
                    let manifestURL = folder.appendingPathComponent("manifest.json")
                    if let data = try? Data(contentsOf: manifestURL),
                       var m = try? JSONDecoder().decode(NKCustomVoicePackManifest.self, from: data) {
                        if m.packName.isEmpty {
                            m.packName = folder.lastPathComponent
                        }
                        if folderMap[m.id] == nil {
                            folderMap[m.id] = folder
                            found.append(m)
                        }
                    }
                }
            }
        }
        packFolderURLsByID = folderMap
        installedPacks = found.sorted { $0.createdAt > $1.createdAt }
        if let activeID = activePackID, !installedPacks.contains(where: { $0.id == activeID }) {
            activePackID = nil
        }
    }

    /// Bug #118 (v1.0.48): Scans visible app Documents folders (`VoicePacks/`, Documents root, and `VoicevoxModels/`)
    /// for `.nvpack` / `.nvpak` archives so users can 1-tap import files dropped via Files App / Finder without fighting iOS's file picker!
    public func scanLocalVoicePackArchives() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? BackupManager.userDataDirectory
        let dirs = [
            Self.visibleVoicePacksDirectory,
            docs,
            VoicevoxEngineManager.modelsDirectory
        ]
        var seen = Set<String>()
        var archives: [URL] = []
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
            for url in items {
                let ext = url.pathExtension.lowercased()
                guard ext == "nvpack" || ext == "nvpak" else { continue }
                if seen.insert(url.standardizedFileURL.path).inserted {
                    archives.append(url)
                }
            }
        }
        detectedLocalPackArchives = archives.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
    }

    public func deletePack(_ packID: UUID) {
        if let folder = packFolderURLsByID[packID] ?? Optional(Self.voicePacksRootDirectory.appendingPathComponent(packID.uuidString, isDirectory: true)) {
            try? FileManager.default.removeItem(at: folder)
        }
        if activePackID == packID {
            activePackID = nil
        }
        reloadInstalledPacks()
    }

    public func createNewPack(name: String, author: String = "自訂錄製") -> NKCustomVoicePackManifest {
        let pack = NKCustomVoicePackManifest(packName: name, authorName: author)
        saveManifest(pack)
        reloadInstalledPacks()
        activePackID = pack.id
        return pack
    }

    public func folderURL(for packID: UUID) -> URL {
        if let mapped = packFolderURLsByID[packID] {
            return mapped
        }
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

    /// Bug #117 (v1.0.47): Bulletproof `.nvpack` / `.nvpak` / `.zip` importer:
    /// - Copies security-scoped archive locally before unzipping so iCloud / external storage providers never fail.
    /// - Finds `manifest.json` even when zipped inside a single wrapper subfolder (ignoring `__MACOSX`).
    /// - Tolerates standard JSON object `slotFiles`, legacy array `slotFiles`, missing `id`/`createdAt`, AND case mismatches on APFS.
    /// - Auto-discovers `slot_<ID>.<ext>` / `<ID>.<ext>` audio files even if `manifest.json` is omitted!
    @discardableResult
    public func importVoicePack(from incomingURL: URL) async throws -> NKCustomVoicePackManifest {
        let didAccess = incomingURL.startAccessingSecurityScopedResource()
        defer { if didAccess { incomingURL.stopAccessingSecurityScopedResource() } }

        let fallbackPackName = incomingURL.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let localZipURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("nvpack_src_\(UUID().uuidString).zip")
        try FileManager.default.copyItem(at: incomingURL, to: localZipURL)

        let rootVoiceDir = Self.voicePacksRootDirectory
        let importedManifest: NKCustomVoicePackManifest = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let fm = FileManager.default
                let tempDir = fm.temporaryDirectory.appendingPathComponent("nvpack_\(UUID().uuidString)", isDirectory: true)
                defer {
                    try? fm.removeItem(at: localZipURL)
                    try? fm.removeItem(at: tempDir)
                }

                do {
                    #if canImport(ZIPFoundation)
                    try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
                    try fm.unzipItem(at: localZipURL, to: tempDir)

                    // Locate `manifest.json` at root or inside a single nested subfolder (ignoring __MACOSX)
                    var manifestURL: URL?
                    var contentRoot = tempDir
                    let rootManifest = tempDir.appendingPathComponent("manifest.json")
                    if fm.fileExists(atPath: rootManifest.path) {
                        manifestURL = rootManifest
                    } else if let enumerator = fm.enumerator(at: tempDir, includingPropertiesForKeys: [.isRegularFileKey]) {
                        for case let fileURL as URL in enumerator {
                            if fileURL.path.contains("__MACOSX") { continue }
                            if fileURL.lastPathComponent.lowercased() == "manifest.json" {
                                manifestURL = fileURL
                                contentRoot = fileURL.deletingLastPathComponent()
                                break
                            }
                        }
                    }

                    // Index all audio files under contentRoot (handles case differences on iOS APFS + manifest-less packs)
                    let audioExts: Set<String> = ["wav", "mp3", "m4a", "caf", "aac", "aiff"]
                    var relFilesByLower: [String: String] = [:]
                    var baseNameByLower: [String: String] = [:]
                    var autoDiscoveredSlots: [UInt32: String] = [:]
                    let rootPathPrefix = contentRoot.standardizedFileURL.path.hasSuffix("/")
                        ? contentRoot.standardizedFileURL.path
                        : contentRoot.standardizedFileURL.path + "/"

                    if let enumerator = fm.enumerator(at: contentRoot, includingPropertiesForKeys: [.isRegularFileKey]) {
                        for case let fileURL as URL in enumerator {
                            if fileURL.path.contains("__MACOSX") { continue }
                            let ext = fileURL.pathExtension.lowercased()
                            guard audioExts.contains(ext) else { continue }
                            let stdPath = fileURL.standardizedFileURL.path
                            let relPath = stdPath.hasPrefix(rootPathPrefix)
                                ? String(stdPath.dropFirst(rootPathPrefix.count))
                                : fileURL.lastPathComponent
                            relFilesByLower[relPath.lowercased()] = relPath
                            baseNameByLower[fileURL.lastPathComponent.lowercased()] = relPath

                            // Auto-detect `slot_900001.wav` or `900001.wav`
                            var stem = fileURL.deletingPathExtension().lastPathComponent.lowercased()
                            if stem.hasPrefix("slot_") { stem = String(stem.dropFirst(5)) }
                            if let sid = UInt32(stem), autoDiscoveredSlots[sid] == nil {
                                autoDiscoveredSlots[sid] = relPath
                            }
                        }
                    }

                    var manifest: NKCustomVoicePackManifest
                    if let mURL = manifestURL {
                        let data = try Data(contentsOf: mURL)
                        manifest = try JSONDecoder().decode(NKCustomVoicePackManifest.self, from: data)
                    } else {
                        manifest = NKCustomVoicePackManifest(
                            packName: fallbackPackName.isEmpty ? "匯入語音包" : fallbackPackName,
                            authorName: "匯入語音包",
                            slotFiles: autoDiscoveredSlots
                        )
                    }

                    if manifest.packName.isEmpty {
                        manifest.packName = fallbackPackName.isEmpty ? "匯入語音包" : fallbackPackName
                    }

                    // Normalize `slotFiles` relative paths against actual extracted files (case-insensitive)
                    var verifiedSlots: [UInt32: String] = [:]
                    for (sid, rawRel) in manifest.slotFiles {
                        let cleanRel = rawRel.trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(of: "\\", with: "/")
                        let directURL = contentRoot.appendingPathComponent(cleanRel)
                        if fm.fileExists(atPath: directURL.path) {
                            verifiedSlots[sid] = cleanRel
                        } else if let matched = relFilesByLower[cleanRel.lowercased()] {
                            verifiedSlots[sid] = matched
                        } else {
                            let fileOnly = (cleanRel as NSString).lastPathComponent.lowercased()
                            if let matchedByName = baseNameByLower[fileOnly] {
                                verifiedSlots[sid] = matchedByName
                            }
                        }
                    }
                    // Merge any auto-discovered `slot_<ID>` files not explicitly listed in manifest
                    for (sid, rel) in autoDiscoveredSlots where verifiedSlots[sid] == nil {
                        verifiedSlots[sid] = rel
                    }
                    manifest.slotFiles = verifiedSlots

                    if manifest.slotFiles.isEmpty && (manifest.customTexts?.isEmpty ?? true) {
                        throw NSError(
                            domain: "VoicePackKit",
                            code: 422,
                            userInfo: [NSLocalizedDescriptionKey: "語音包內找不到有效的音檔或 manifest.json（請確認壓縮包為 ZIP 格式並包含 slot_*.wav/.mp3/.m4a）"]
                        )
                    }

                    manifest.id = UUID()
                    let dstFolder = rootVoiceDir.appendingPathComponent(manifest.id.uuidString, isDirectory: true)
                    try? fm.removeItem(at: dstFolder)
                    try fm.copyItem(at: contentRoot, to: dstFolder)
                    continuation.resume(returning: manifest)
                    #else
                    throw NSError(
                        domain: "VoicePackKit",
                        code: 501,
                        userInfo: [NSLocalizedDescriptionKey: "此建置未啟用 ZIPFoundation 解壓縮模組"]
                    )
                    #endif
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }

        saveManifest(importedManifest)
        reloadInstalledPacks()
        activePackID = importedManifest.id
        return importedManifest
    }

    // MARK: - TTS-First Voice Pack Resolution + P1–P4 Priority Preemption Engine

    /// Resolves ordered `NKVoiceToken` segments into playable items:
    /// - Tier 1: Custom recorded/imported clip plays whenever `pack.slotFiles[slotID]` exists (including Easter Eggs).
    /// - Tier 2 (VOICEVOX active): Reads from the active VOICEVOX character's isolated `NKVoicevoxCharacterScriptPack`
    ///   (never touches System TTS custom texts; Easter Eggs use `.voicevoxOnly` so System TTS never speaks them!).
    /// - Tier 3 (System TTS): Reads strictly from `customTtsTextsByLanguage` / clean neutral defaults and drops any
    ///   un-recorded Easter Egg tokens as defense-in-depth! (Req #88 & #89, v1.0.45)
    private func resolveTokensToItems(_ tokens: [NKVoiceToken]) -> [NKQueuedAudioItem] {
        let activePack = activePackID.flatMap { id in installedPacks.first(where: { $0.id == id }) }
        var resolved: [NKQueuedAudioItem] = []
        var currentClause = ""
        var currentSystemFallbackClause = ""
        var clauseHasEasterEgg = false

        let lang = voiceLanguage
        let isEnglish = (lang == .english)
        let isJapanese = (lang == .japanese)
        let useVoicevoxPipeline = isVoicevoxSpeechActive

        func cleanClauseText(_ s: String) -> String {
            s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "，，", with: "，")
                .replacingOccurrences(of: ", ,", with: ",")
                .replacingOccurrences(of: "  ", with: " ")
        }

        func flushClause(pauseAfterSec: Double) {
            let clean = cleanClauseText(currentClause)
            let cleanFallback = cleanClauseText(currentSystemFallbackClause)
            let isEgg = clauseHasEasterEgg
            currentClause = ""
            currentSystemFallbackClause = ""
            clauseHasEasterEgg = false
            guard !clean.isEmpty else { return }
            if useVoicevoxPipeline {
                if isEgg {
                    resolved.append(.speech(clean, pauseAfterSec, .voicevoxOnly))
                } else {
                    resolved.append(.speech(clean, pauseAfterSec, .auto(systemFallback: cleanFallback.isEmpty ? nil : cleanFallback)))
                }
            } else {
                resolved.append(.speech(clean, pauseAfterSec, .systemTtsOnly(lang)))
            }
        }

        for (idx, token) in tokens.enumerated() {
            // Tier 1 (Highest Priority): Imported or recorded custom audio file for this slot
            if let slotID = token.slotID,
               let pack = activePack,
               let relFile = pack.slotFiles[slotID] {
                let fileURL = folderURL(for: pack.id).appendingPathComponent(relFile)
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    flushClause(pauseAfterSec: isJapanese ? 0.03 : 0.08)
                    resolved.append(.customFile(fileURL))
                    continue
                }
            }

            let isEggToken = token.slotID.map(NKVoiceSlotCatalog.isEasterEggSlot) ?? false

            // Req #88 (v1.0.45): Defense-in-depth — System TTS NEVER speaks Easter Egg tokens!
            if isEggToken && !useVoicevoxPipeline {
                continue
            }

            let part: String
            let fallbackPart: String
            if useVoicevoxPipeline {
                if let slotID = token.slotID {
                    part = voicevox.effectiveScript(for: slotID, fallback: token.text)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    fallbackPart = isEggToken
                        ? ""
                        : effectiveTtsText(for: slotID, language: .japanese, fallback: token.text)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    let cleanToken = token.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    part = voicevox.applyZundamonToneIfNeeded(cleanToken)
                    fallbackPart = cleanToken
                }
            } else {
                let rawText: String = {
                    if let slotID = token.slotID, let edited = customTtsText(for: slotID, language: lang) {
                        return edited
                    }
                    return token.text
                }()
                part = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                fallbackPart = part
            }

            if !part.isEmpty {
                if isEggToken {
                    clauseHasEasterEgg = true
                }
                if isEnglish && !currentClause.isEmpty && !currentClause.hasSuffix(" ") && !part.hasPrefix(",") {
                    currentClause.append(" ")
                }
                currentClause.append(part)
                if !fallbackPart.isEmpty {
                    currentSystemFallbackClause.append(fallbackPart)
                }
                if token.pauseAfter && idx < tokens.count - 1 {
                    if useVoicevoxPipeline {
                        // Bug #104 & #110 (v1.0.41): For VOICEVOX `.vvm`, split into short cache-friendly clauses
                        // with near-zero gap (`0.02s`) + background lookahead pre-synthesis while the current clause plays!
                        if currentClause.count >= 5 {
                            flushClause(pauseAfterSec: 0.02)
                        } else if !currentClause.hasSuffix("、") && !currentClause.hasSuffix("。") && !currentClause.hasSuffix("！") {
                            currentClause.append("、")
                            if !currentSystemFallbackClause.isEmpty && !currentSystemFallbackClause.hasSuffix("、") {
                                currentSystemFallbackClause.append("、")
                            }
                        }
                    } else if isJapanese {
                        if !currentClause.hasSuffix("、") && !currentClause.hasSuffix("。") && !currentClause.hasSuffix("！") {
                            currentClause.append("、")
                        }
                    } else {
                        let delay: Double = (token.slotID == 800116) ? 0.12 : 0.22
                        flushClause(pauseAfterSec: delay)
                    }
                }
            }
        }
        flushClause(pauseAfterSec: 0.0)
        return resolved
    }

    /// Bug #109 (v1.0.41): Accurate remaining playback duration of the current item (uses exact `AVAudioPlayer`
    /// clock when playing, or protected estimate during active VOICEVOX/TTS synthesis so incoming prompts never think
    /// `remainingEstSec == 0` mid-synthesis!).
    private func currentRemainingPlaybackSeconds() -> Double {
        if let player = activePlayer, player.isPlaying {
            return max(0.0, (player.duration - player.currentTime) + currentSpeechPauseAfterSec)
        }
        if isSynthesizingAudio {
            return max(1.8, (currentItemStartedAt + currentItemEstimatedDuration) - Date().timeIntervalSince1970)
        }
        return max(0.0, (currentItemStartedAt + currentItemEstimatedDuration) - Date().timeIntervalSince1970)
    }

    private func estimateInitialDuration(for items: [NKQueuedAudioItem]) -> Double {
        guard let first = items.first else { return 1.5 }
        switch first {
        case .speech(let text, let pause, _):
            return max(1.8, Double(text.count) * 0.16 + pause)
        case .customFile:
            return 1.5
        }
    }

    /// Section 6 + Req #51 (v1.0.24) Predictive Navigation Priority Arbitration:
    /// - P1: Immediately interrupts any lower-priority audio.
    /// - P2: Soft-yields if the current sentence is already in its final clause (< 1.35s left) AND `allowSoftYield == true`,
    ///       eliminating abrupt mid-word cut-offs; preempts immediately when close to turn (`allowSoftYield == false`)!
    /// - P3: Soft-yields behind finishing P4/safety clauses; queues cleanly into `pendingNavFollowUp` instead of cutting off.
    /// - P4: Dropped if higher-priority speech is active.
    public func enqueueNavigationTokens(
        _ tokens: [NKVoiceToken],
        priority: NKVoicePriority,
        allowSoftYield: Bool = true
    ) {
        guard !isMuted else { return }
        let items = resolveTokensToItems(tokens)
        guard !items.isEmpty else { return }

        let currentlyBusy = isPlayingQueue || isSynthesizingAudio || speechSynthesizer.isSpeaking || activePlayer != nil
        if currentlyBusy, let currentP = activePriority {
            if activeIsProtected && priority != .p1Arrival {
                if priority <= .p2PreManeuver {
                    pendingNavFollowUp = NKPendingUtterance(items: items, priority: priority, isSafety: false, isProtected: false)
                }
                return
            }
            let remainingEstSec = currentRemainingPlaybackSeconds()
            let isInFinalClauseNearlyDone = promptQueue.isEmpty && !isSynthesizingAudio && remainingEstSec <= 1.5

            switch priority {
            case .p1Arrival:
                break // P1 always preempts immediately
            case .p2PreManeuver:
                if currentP == .p1Arrival {
                    return
                }
                if allowSoftYield && (isInFinalClauseNearlyDone || isSynthesizingAudio) {
                    pendingNavFollowUp = NKPendingUtterance(items: items, priority: priority, isSafety: false, isProtected: false)
                    return
                }
            case .p3Preview:
                if currentP <= .p3Preview {
                    // Queue into nav follow-up if a camera/safety alert is speaking instead of silently dropping!
                    if activeIsSafetyAlert {
                        pendingNavFollowUp = NKPendingUtterance(items: items, priority: priority, isSafety: false, isProtected: false)
                    }
                    return
                }
                if allowSoftYield && (isInFinalClauseNearlyDone || isSynthesizingAudio) {
                    pendingNavFollowUp = NKPendingUtterance(items: items, priority: priority, isSafety: false, isProtected: false)
                    return
                }
            case .p4PostManeuver:
                return
            }
            interruptCurrentPlaybackOnly()
        }

        // Bug #109 (v1.0.41): Mark busy & initialize timing SYNCHRONOUSLY before spawning the async playback Task!
        // Prevents same-tick follow-ups (like Departure + Zundamon Easter Egg, or Arrival + Easter Egg) from
        // seeing `isPlayingQueue == false` and killing the first utterance before it even starts!
        isPlayingQueue = true
        activePriority = priority
        activeIsSafetyAlert = false
        activeIsProtected = false
        promptQueue = items
        currentItemStartedAt = Date().timeIntervalSince1970
        currentItemEstimatedDuration = estimateInitialDuration(for: items)
        playbackEpoch &+= 1
        let epoch = playbackEpoch
        queueRunnerTask?.cancel()
        queueRunnerTask = Task { @MainActor [weak self] in
            await self?.playNextInQueue(needsBluetoothWakeLeadIn: true, expectedEpoch: epoch)
        }
    }

    /// Safety alerts (speed cameras, overspeed, section speed start/end & recovery speed):
    /// - Uses dedicated `pendingSafetyFollowUp` so safety alerts and navigation turns never overwrite each other!
    /// - `deferBehindActiveNavigation`: When true (e.g. Section Speed entry), politely queues behind any currently
    ///   speaking road navigation prompt instead of cutting it off mid-sentence!
    public func enqueueSafetyTokens(
        _ tokens: [NKVoiceToken],
        priority: NKVoicePriority = .p3Preview,
        protected: Bool = false,
        deferBehindActiveNavigation: Bool = false
    ) {
        guard !isMuted else { return }
        let items = resolveTokensToItems(tokens)
        guard !items.isEmpty else { return }

        let currentlyBusy = isPlayingQueue || isSynthesizingAudio || speechSynthesizer.isSpeaking || activePlayer != nil
        if currentlyBusy, let currentP = activePriority {
            let remainingEstSec = currentRemainingPlaybackSeconds()
            let nearlyDone = promptQueue.isEmpty && !isSynthesizingAudio && remainingEstSec <= 1.5

            if deferBehindActiveNavigation && !activeIsSafetyAlert {
                if let existing = pendingSafetyFollowUp, existing.isProtected && !protected {
                    return
                }
                pendingSafetyFollowUp = NKPendingUtterance(items: items, priority: priority, isSafety: true, isProtected: protected)
                return
            }

            if protected && !activeIsProtected && currentP > .p1Arrival && !nearlyDone && !isSynthesizingAudio {
                interruptCurrentPlaybackOnly()
            } else if !activeIsSafetyAlert && !activeIsProtected && priority <= .p2PreManeuver && currentP > .p2PreManeuver && !nearlyDone && !isSynthesizingAudio {
                interruptCurrentPlaybackOnly()
            } else {
                if let existing = pendingSafetyFollowUp, existing.isProtected && !protected {
                    return
                }
                if pendingSafetyFollowUp == nil || protected || priority <= pendingSafetyFollowUp!.priority {
                    pendingSafetyFollowUp = NKPendingUtterance(items: items, priority: priority, isSafety: true, isProtected: protected)
                }
                return
            }
        }

        isPlayingQueue = true
        activePriority = priority
        activeIsSafetyAlert = true
        activeIsProtected = protected
        promptQueue = items
        currentItemStartedAt = Date().timeIntervalSince1970
        currentItemEstimatedDuration = estimateInitialDuration(for: items)
        playbackEpoch &+= 1
        let epoch = playbackEpoch
        queueRunnerTask?.cancel()
        queueRunnerTask = Task { @MainActor [weak self] in
            await self?.playNextInQueue(needsBluetoothWakeLeadIn: true, expectedEpoch: epoch)
        }
    }

    /// Req #52 (v1.0.24): Highest-priority (`P0`) continuous radar overspeed beep on an independent audio channel.
    /// Never blocked by TTS/navigation/camera prompts, and stops immediately once speed drops within grace tolerance!
    public func setContinuousOverspeedAlarm(active: Bool) {
        let shouldPlay = active && !isMuted
        guard shouldPlay != isOverspeedAlarmActive else {
            if shouldPlay, let p = overspeedAlarmPlayer, !p.isPlaying {
                p.play()
            }
            return
        }
        isOverspeedAlarmActive = shouldPlay
        if shouldPlay {
            activateAudioSession()
            if overspeedAlarmPlayer == nil {
                overspeedAlarmPlayer = try? AVAudioPlayer(data: Self.cachedOverspeedBeepLoopWav)
                overspeedAlarmPlayer?.numberOfLoops = -1
            }
            let clampedVol = min(1.0, max(0.25, voiceVolume))
            overspeedAlarmPlayer?.volume = Float(min(1.0, clampedVol * 0.92))
            overspeedAlarmPlayer?.currentTime = 0
            overspeedAlarmPlayer?.play()
        } else {
            overspeedAlarmPlayer?.stop()
            overspeedAlarmPlayer = nil
            scheduleDeactivateAudioSessionIfIdle()
        }
    }

    public func enqueuePrompt(slotID: UInt32, urgent: Bool = false) {
        enqueuePromptSequence([slotID], urgent: urgent)
    }

    public func enqueuePromptSequence(_ slotIDs: [UInt32], urgent: Bool = false) {
        guard !isMuted, !slotIDs.isEmpty else { return }
        let lang = voiceLanguage
        let tokens = slotIDs.map { NKVoiceToken(slotID: $0, text: NKVoiceSlotCatalog.defaultText(for: $0, language: lang)) }
        let isSafety = slotIDs.contains(where: { $0 >= 700000 && $0 < 701000 && $0 != 700007 })
        if isSafety {
            enqueueSafetyTokens(tokens, priority: urgent ? .p2PreManeuver : .p3Preview)
        } else {
            enqueueNavigationTokens(tokens, priority: urgent ? .p2PreManeuver : .p4PostManeuver)
        }
    }

    public func enqueueTrafficLightTurnPrompt(turnSlotID: UInt32, turnSpeechText: String, urgent: Bool = false) {
        let lang = voiceLanguage
        let tokens: [NKVoiceToken]
        switch lang {
        case .english:
            tokens = [
                NKVoiceToken(slotID: turnSlotID, text: turnSpeechText.isEmpty ? "turn" : turnSpeechText),
                NKVoiceToken(slotID: 800111, text: NKVoiceSlotCatalog.defaultText(for: 800111, language: .english))
            ]
        case .japanese:
            tokens = [
                NKVoiceToken(slotID: 800111, text: NKVoiceSlotCatalog.defaultText(for: 800111, language: .japanese)),
                NKVoiceToken(slotID: turnSlotID, text: turnSpeechText.isEmpty ? "曲がります" : turnSpeechText)
            ]
        case .traditionalChinese:
            tokens = [
                NKVoiceToken(slotID: 800111, text: NKVoiceSlotCatalog.defaultText(for: 800111, language: .traditionalChinese)),
                NKVoiceToken(slotID: turnSlotID, text: turnSpeechText.isEmpty ? "轉彎" : turnSpeechText)
            ]
        }
        enqueueNavigationTokens(tokens, priority: urgent ? .p2PreManeuver : .p3Preview)
    }

    /// Req #76 & #88 (v1.0.45): Plays a non-intrusive Easter Egg voice slot (`990001`–`990008`).
    /// STRICT RULE: Default System TTS is NEVER permitted to speak Easter Eggs!
    /// Only triggers when `enableEasterEggVoices == true` AND either:
    /// - The active `.nvpack` has an imported/recorded audio clip for `slotID`, OR
    /// - A VOICEVOX `.vvm` character pack is actively enabled (`isVoicevoxSpeechActive`).
    public func enqueueEasterEggPrompt(slotID: UInt32, cooldownSeconds: TimeInterval = 30.0, allowQueueIfBusy: Bool = false) {
        guard !isMuted, !isOverspeedAlarmActive, canPlayEasterEggVoice(for: slotID) else { return }
        let now = Date().timeIntervalSince1970
        if let last = lastEasterEggTimestamps[slotID], (now - last) < cooldownSeconds {
            return
        }
        let text = isVoicevoxSpeechActive
            ? voicevox.effectiveScript(for: slotID)
            : NKVoiceSlotCatalog.defaultText(for: slotID, language: voiceLanguage)
        let tokens = [NKVoiceToken(slotID: slotID, text: text, pauseAfter: false)]
        let items = resolveTokensToItems(tokens)
        guard !items.isEmpty else { return }

        let currentlyBusy = isPlayingQueue || isSynthesizingAudio || speechSynthesizer.isSpeaking || activePlayer != nil
        if currentlyBusy {
            if allowQueueIfBusy && pendingNavFollowUp == nil && pendingSafetyFollowUp == nil {
                lastEasterEggTimestamps[slotID] = now
                pendingNavFollowUp = NKPendingUtterance(items: items, priority: .p4PostManeuver, isSafety: false, isProtected: false)
            }
            return
        }
        lastEasterEggTimestamps[slotID] = now
        enqueueNavigationTokens(tokens, priority: .p4PostManeuver, allowSoftYield: true)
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
        pendingNavFollowUp = nil
        pendingSafetyFollowUp = nil
        setContinuousOverspeedAlarm(active: false)
        interruptCurrentPlaybackOnly()
        chimePlayer?.delegate = nil
        chimePlayer?.stop()
        chimePlayer = nil
        scheduleDeactivateAudioSessionIfIdle()
    }

    /// Bug #86 Defense-in-Depth: Immediately cancels a stale non-arrival, non-safety navigation prompt
    /// if the vehicle has already completed that maneuver step and advanced to a new turn!
    /// Also drains any deferred safety/nav follow-up so deferred Section Speed announcements are never stranded.
    public func cancelStaleNavigationPrompt() {
        guard !activeIsSafetyAlert && !activeIsProtected,
              let curP = activePriority, curP != .p1Arrival else { return }
        if isPlayingQueue || speechSynthesizer.isSpeaking || activePlayer != nil || !promptQueue.isEmpty {
            interruptCurrentPlaybackOnly()
            if pendingSafetyFollowUp != nil || pendingNavFollowUp != nil {
                let epoch = playbackEpoch
                queueRunnerTask = Task { @MainActor [weak self] in
                    await self?.playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: epoch)
                }
            } else {
                scheduleDeactivateAudioSessionIfIdle()
            }
        }
    }

    private func interruptCurrentPlaybackOnly() {
        let hadActiveSpeech = speechSynthesizer.isSpeaking || activeUtteranceID != nil
        playbackEpoch &+= 1
        queueRunnerTask?.cancel()
        queueRunnerTask = nil
        prefetchTask?.cancel()
        prefetchTask = nil
        utteranceWatchdogTask?.cancel()
        utteranceWatchdogTask = nil
        isSynthesizingAudio = false
        activeUtteranceID = nil
        activeUtteranceDidStart = false
        promptQueue.removeAll()
        isPlayingQueue = false
        activePriority = nil
        activeIsSafetyAlert = false
        activeIsProtected = false
        leadInPlayer?.stop()
        leadInPlayer = nil
        activePlayer?.delegate = nil
        activePlayer?.stop()
        activePlayer = nil
        if hadActiveSpeech {
            // Bug #91 (v1.0.26): iOS AVSpeechSynthesizer frequently wedges if `speak()` is called on the
            // same synthesizer instance immediately after `stopSpeaking(at: .immediate)`. Always replace with a fresh instance!
            recreateSpeechSynthesizer()
        }
    }

    /// Previews the effective output for a catalog slot under `target` (defaults to `activeScriptTarget`):
    /// 1. Custom Audio Clip (highest priority) > 2. VOICEVOX Character Script OR System TTS Script.
    /// Respects Req #88: System TTS preview refuses un-recorded Easter Egg slots instead of leaking TTS.
    public func previewEffectiveSlot(_ slotID: UInt32, target: NKVoiceScriptTarget? = nil) async {
        stopAllPlayback()
        if let packID = activePackID, hasCustomAudioClip(for: slotID) {
            previewCustomSlot(slotID, in: packID)
            return
        }
        let resolvedTarget = target ?? activeScriptTarget
        if case .systemTTS = resolvedTarget, NKVoiceSlotCatalog.isEasterEggSlot(slotID) {
            return
        }
        let text = effectiveScript(for: slotID, target: resolvedTarget)
        await previewScriptText(text, target: resolvedTarget)
    }

    /// Previews a specific text phrase through the exact engine selected by `target` (strictly isolated!).
    public func previewScriptText(_ text: String, target: NKVoiceScriptTarget) async {
        stopAllPlayback()
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        activePriority = .p2PreManeuver
        activeIsSafetyAlert = false
        activeIsProtected = false
        switch target {
        case .systemTTS(let lang):
            promptQueue = [.speech(clean, 0.0, .systemTtsOnly(lang))]
        case .voicevoxCharacter:
            promptQueue = [.speech(clean, 0.0, .voicevoxOnly)]
        }
        let epoch = playbackEpoch
        await playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: epoch)
    }

    /// Previews a slot strictly through the active VOICEVOX `.vvm` character script pack.
    public func previewVoicevoxSlot(_ slotID: UInt32) async {
        guard voicevox.isActive else { return }
        let text = voicevox.effectiveScript(for: slotID)
        await previewScriptText(text, target: .voicevoxCharacter(voicevox.activeCharacterKey))
    }

    /// Previews any TTS text immediately using the currently active script engine.
    public func previewTtsPhrase(_ text: String) async {
        await previewScriptText(text, target: activeScriptTarget)
    }

    /// Previews the effective text for a catalog slot under the currently active script target.
    public func previewDefaultGsdSlot(_ slotID: UInt32) async {
        let target = activeScriptTarget
        let text = effectiveScript(for: slotID, target: target)
        await previewScriptText(text, target: target)
    }

    public func previewCustomSlot(_ slotID: UInt32, in packID: UUID) {
        stopAllPlayback()
        guard let pack = installedPacks.first(where: { $0.id == packID }),
              let rel = pack.slotFiles[slotID] else { return }
        let fileURL = folderURL(for: packID).appendingPathComponent(rel)
        let level = voiceBoostLevel
        let targetVol = Float(min(1.0, max(0.2, voiceVolume)))
        let epoch = playbackEpoch
        Task { @MainActor [weak self] in
            guard let self else { return }
            let boostedData: Data? = (level != .off) ? await self.resolveBoostedCustomClipWav(url: fileURL, level: level) : nil
            guard self.playbackEpoch == epoch, !self.isMuted else { return }
            self.activateAudioSession()
            let player: AVAudioPlayer? = boostedData.flatMap { try? AVAudioPlayer(data: $0) }
                ?? (try? AVAudioPlayer(contentsOf: fileURL))
            if let player {
                player.delegate = self
                player.volume = targetVol
                self.activePlayer = player
                player.play()
            }
        }
    }

    private func playNextInQueue(needsBluetoothWakeLeadIn: Bool, expectedEpoch: UInt64) async {
        guard expectedEpoch == playbackEpoch else { return }
        guard !isMuted else {
            isPlayingQueue = false
            activePriority = nil
            activeIsSafetyAlert = false
            activeIsProtected = false
            scheduleDeactivateAudioSessionIfIdle()
            return
        }
        if promptQueue.isEmpty {
            let nextDeferred: NKPendingUtterance? = {
                switch (pendingNavFollowUp, pendingSafetyFollowUp) {
                case (let n?, let s?):
                    if s.isProtected && !n.isProtected && n.priority != .p1Arrival {
                        pendingSafetyFollowUp = nil
                        return s
                    }
                    if n.priority <= s.priority {
                        pendingNavFollowUp = nil
                        return n
                    } else {
                        pendingSafetyFollowUp = nil
                        return s
                    }
                case (let n?, nil):
                    pendingNavFollowUp = nil
                    return n
                case (nil, let s?):
                    pendingSafetyFollowUp = nil
                    return s
                case (nil, nil):
                    return nil
                }
            }()
            if let deferred = nextDeferred {
                activePriority = deferred.priority
                activeIsSafetyAlert = deferred.isSafety
                activeIsProtected = deferred.isProtected
                promptQueue = deferred.items
            } else {
                isPlayingQueue = false
                activePriority = nil
                activeIsSafetyAlert = false
                activeIsProtected = false
                scheduleDeactivateAudioSessionIfIdle()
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
            // v1.0.21 & Bug #91 Fix: Check BOTH Task.isCancelled AND playbackEpoch so a cancelled task NEVER double-speaks!
            guard !Task.isCancelled, expectedEpoch == playbackEpoch else { return }
            guard !isMuted else {
                isPlayingQueue = false
                activePriority = nil
                activeIsSafetyAlert = false
                activeIsProtected = false
                scheduleDeactivateAudioSessionIfIdle()
                return
            }
        }

        // Bug #50 Fix: Wide perceptual volume curve (pow 0.65 so mid-to-high stays punchy, low truly quiets)
        let clampedVol = min(1.0, max(0.1, voiceVolume))
        let targetVol = Float(voiceLoudnessBoost ? max(clampedVol, pow(clampedVol, 0.55)) : clampedVol)
        switch nextItem {
        case .speech(let phrase, let pauseAfterSec, let engineMode):
            let shouldTryVoicevox: Bool = {
                switch engineMode {
                case .voicevoxOnly: return voicevox.isActive
                case .auto: return isVoicevoxSpeechActive
                case .systemTtsOnly: return false
                }
            }()

            // Req #77 + #89 + Bug #109/#110: Native on-device `voicevox_core` synthesis using the already-resolved
            // per-character script (`applyTone: false` so manual edits stay verbatim and System TTS never leaks!).
            if shouldTryVoicevox {
                isSynthesizingAudio = true
                let vvmWav = await voicevox.synthesizeLoudnessBoostedWav(phrase: phrase, highBoost: voiceLoudnessBoost, applyTone: false)
                isSynthesizingAudio = false
                guard !Task.isCancelled, expectedEpoch == playbackEpoch, !isMuted else { return }
                if let vvmWav, let player = try? AVAudioPlayer(data: vvmWav) {
                    player.delegate = self
                    player.volume = targetVol
                    currentSpeechPauseAfterSec = pauseAfterSec
                    currentItemStartedAt = Date().timeIntervalSince1970
                    currentItemEstimatedDuration = max(0.35, player.duration + pauseAfterSec)
                    activePlayer = player
                    if player.play() {
                        prefetchNextVoicevoxClauseIfNeeded(expectedEpoch: expectedEpoch)
                        return
                    } else {
                        activePlayer = nil
                    }
                }
            }

            // Req #88 (v1.0.45): Strictly VOICEVOX-only items (Easter Eggs & VOICEVOX Studio previews)
            // NEVER fall through to System TTS if VOICEVOX is inactive or fails!
            if case .voicevoxOnly = engineMode {
                await playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: expectedEpoch)
                return
            }

            let systemLang: NKVoiceLanguage
            let systemPhrase: String
            switch engineMode {
            case .systemTtsOnly(let explicitLang):
                systemLang = explicitLang
                systemPhrase = phrase
            case .auto(let neutralFallback):
                systemLang = voiceLanguage
                guard let fallback = neutralFallback, !fallback.isEmpty else {
                    await playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: expectedEpoch)
                    return
                }
                systemPhrase = fallback
            case .voicevoxOnly:
                return
            }

            // Bug #100 (v1.0.31): Synthesize System TTS into PCM buffers via `AVSpeechSynthesizer.write`,
            // apply genuine +8~+12 dB RMS loudness boost with soft-clipping limiter, and play through
            // full-headroom `AVAudioPlayer` so 100% volume is unmistakably loud over wind/helmet/music!
            isSynthesizingAudio = true
            let boostedWav = await synthesizeBoostedSpeechWav(phrase: systemPhrase, language: systemLang)
            isSynthesizingAudio = false
            guard !Task.isCancelled, expectedEpoch == playbackEpoch, !isMuted else { return }
            if let boostedWav, let player = try? AVAudioPlayer(data: boostedWav) {
                player.delegate = self
                player.volume = targetVol
                currentSpeechPauseAfterSec = pauseAfterSec
                currentItemStartedAt = Date().timeIntervalSince1970
                currentItemEstimatedDuration = max(0.35, player.duration + pauseAfterSec)
                activePlayer = player
                if player.play() {
                    return
                } else {
                    activePlayer = nil
                }
            }
            guard !Task.isCancelled, expectedEpoch == playbackEpoch, !isMuted else { return }
            currentSpeechPauseAfterSec = 0.0
            speakPhraseWithRecovery(
                phrase: systemPhrase,
                language: systemLang,
                pauseAfterSec: pauseAfterSec,
                targetVol: targetVol,
                expectedEpoch: expectedEpoch,
                allowRetry: true
            )
            return

        case .customFile(let customURL):
            currentSpeechPauseAfterSec = 0.0
            // Bug #123 (v1.0.51): Apply unified broadcast loudness boost + silence trimming to `.nvpack` audio files
            // (WAV / MP3 / M4A) so custom voice packs play at full Bluetooth/helmet loudness instead of quiet -18..-22 LUFS!
            let level = voiceBoostLevel
            let boostedWav: Data?
            if level != .off {
                isSynthesizingAudio = true
                boostedWav = await resolveBoostedCustomClipWav(url: customURL, level: level)
                isSynthesizingAudio = false
                guard !Task.isCancelled, expectedEpoch == playbackEpoch, !isMuted else { return }
            } else {
                boostedWav = nil
            }
            let player: AVAudioPlayer? = boostedWav.flatMap { try? AVAudioPlayer(data: $0) }
                ?? (try? AVAudioPlayer(contentsOf: customURL))
            if let player {
                player.delegate = self
                player.volume = targetVol
                currentItemStartedAt = Date().timeIntervalSince1970
                currentItemEstimatedDuration = max(0.35, player.duration)
                activePlayer = player
                if player.play() {
                    prefetchNextQueueItemIfNeeded(expectedEpoch: expectedEpoch)
                    return
                } else {
                    activePlayer = nil
                }
            }
            await playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: expectedEpoch)
        }
    }

    /// Bug #110 + #123: Pre-synthesizes the next VOICEVOX clause OR pre-boosts the next custom `.nvpack` clip
    /// in background while the current clip plays, eliminating inter-clip gaps on Bluetooth headsets!
    private func prefetchNextQueueItemIfNeeded(expectedEpoch: UInt64) {
        guard let nextItem = promptQueue.first else { return }
        switch nextItem {
        case .customFile(let nextURL):
            let level = voiceBoostLevel
            guard level != .off else { return }
            prefetchTask?.cancel()
            prefetchTask = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled, self.playbackEpoch == expectedEpoch else { return }
                _ = await self.resolveBoostedCustomClipWav(url: nextURL, level: level)
            }
        case .speech(let nextPhrase, _, let mode):
            guard isVoicevoxSpeechActive else { return }
            if case .systemTtsOnly = mode { return }
            let boost = voiceLoudnessBoost
            prefetchTask?.cancel()
            prefetchTask = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled, self.playbackEpoch == expectedEpoch else { return }
                _ = await self.voicevox.synthesizeLoudnessBoostedWav(phrase: nextPhrase, highBoost: boost, applyTone: false)
            }
        }
    }

    private func prefetchNextVoicevoxClauseIfNeeded(expectedEpoch: UInt64) {
        prefetchNextQueueItemIfNeeded(expectedEpoch: expectedEpoch)
    }

    private static var customClipBoostCacheDir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("CustomPackBoostCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Returns a cached loudness-boosted 16-bit mono WAV for any custom voice pack audio clip (WAV/MP3/M4A/CAF).
    private func resolveBoostedCustomClipWav(url: URL, level: NKVoiceBoostLevel) async -> Data? {
        guard level != .off else { return nil }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = Int64(((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0).rounded())
        let cacheKey = "v3|\(level.rawValue)|\(url.path)|\(size)|\(mtime)"
        if let mem = boostedCustomClipCache[cacheKey] {
            return mem
        }
        let cacheDir = Self.customClipBoostCacheDir
        let data: Data? = await Task.detached(priority: .userInitiated) {
            let digest = SHA256.hash(data: Data(cacheKey.utf8))
            let hex = digest.compactMap { String(format: "%02x", $0) }.joined()
            let diskURL = cacheDir.appendingPathComponent("\(hex).wav")
            if let cached = try? Data(contentsOf: diskURL), cached.count > 64 {
                return cached
            }
            guard let boosted = Self.decodeAndBoostAudioFile(url: url, level: level) else {
                return nil
            }
            try? boosted.write(to: diskURL, options: .atomic)
            return boosted
        }.value

        if let data {
            if boostedCustomClipCache.count >= 180 {
                boostedCustomClipCache.removeAll(keepingCapacity: true)
            }
            boostedCustomClipCache[cacheKey] = data
        }
        return data
    }

    /// Decodes ANY iOS-supported audio file (WAV, MP3, M4A, AAC, CAF) via `AVAudioFile` in safe chunks
    /// (handles VBR MP3/M4A where `inFile.length` can be approximate) and applies broadcast speech RMS
    /// normalization + smooth `tanh` soft-clipping limiter for Bluetooth / helmet clarity!
    nonisolated private static func decodeAndBoostAudioFile(url: URL, level: NKVoiceBoostLevel) -> Data? {
        guard let inFile = try? AVAudioFile(forReading: url) else { return nil }
        let format = inFile.processingFormat
        let chCount = Int(format.channelCount)
        let sampleRate = format.sampleRate
        guard chCount >= 1, sampleRate >= 8_000 else { return nil }

        let maxFrames = Int(sampleRate * 60.0) // 60s safety cap per navigation clip
        let chunkFrames: AVAudioFrameCount = 8_192
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else {
            return nil
        }

        let estimated = max(0, min(maxFrames, Int(inFile.length)))
        var mono: [Float] = []
        mono.reserveCapacity(estimated)
        let invCh = 1.0 / Float(chCount)

        while mono.count < maxFrames {
            pcmBuffer.frameLength = 0
            do {
                try inFile.read(into: pcmBuffer, frameCount: chunkFrames)
            } catch {
                break
            }
            let readCount = Int(pcmBuffer.frameLength)
            if readCount <= 0 { break }
            guard let chData = pcmBuffer.floatChannelData else { break }

            if chCount == 1 {
                let ptr = chData[0]
                for i in 0..<readCount { mono.append(ptr[i]) }
            } else {
                let baseIdx = mono.count
                mono.append(contentsOf: repeatElement(Float(0), count: readCount))
                for c in 0..<chCount {
                    let ptr = chData[c]
                    for i in 0..<readCount { mono[baseIdx + i] += ptr[i] * invCh }
                }
            }
            if readCount < Int(chunkFrames) { break }
        }

        guard mono.count > 64 else { return nil }
        return encodeLoudnessBoostedWav(samples: mono, sampleRate: sampleRate, boostLevel: level)
    }

    /// Bug #100 + Req #74/#75 (v1.0.32–v1.0.33): Prefers the highest-quality installed voice for the active `voiceLanguage`
    /// (Enhanced/Premium `ja-JP`, `en-US`, or `zh-TW`).
    private static func bestVoice(for language: NKVoiceLanguage) -> AVSpeechSynthesisVoice? {
        let targetPrefix = language.bcp47Code.lowercased()
        let exact = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix(targetPrefix)
        }
        if let best = exact.max(by: { $0.quality.rawValue < $1.quality.rawValue }) {
            return best
        }
        let langRoot: String = {
            switch language {
            case .english: return "en"
            case .japanese: return "ja"
            case .traditionalChinese: return "zh"
            }
        }()
        let broad = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix(langRoot)
        }
        if let best = broad.max(by: { $0.quality.rawValue < $1.quality.rawValue }) {
            return best
        }
        return AVSpeechSynthesisVoice(language: language.bcp47Code)
    }

    /// Bug #100 (v1.0.31): Renders `AVSpeechUtterance` offscreen via Apple's documented `write(_:toBufferCallback:)`,
    /// RMS-normalizes + boosts loudness (+8 to +12 dB with smooth `tanh` soft-clipping so zero harsh clipping occurs),
    /// and packs into a ready-to-play 16-bit mono WAV for full-power `AVAudioPlayer` playback!
    private func synthesizeBoostedSpeechWav(phrase: String, language: NKVoiceLanguage) async -> Data? {
        let utterance = AVSpeechUtterance(string: phrase)
        utterance.voice = Self.bestVoice(for: language)
        utterance.rate = voiceLoudnessBoost ? 0.51 : 0.52
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0

        let level = voiceBoostLevel
        let pcmResult: (samples: [Float], sampleRate: Double)? = await withCheckedContinuation { continuation in
            final class CaptureBox: @unchecked Sendable {
                let lock = NSLock()
                var synth: AVSpeechSynthesizer?
                var samples: [Float] = []
                var sampleRate: Double = 22_050.0
                var finished: Bool = false
                var continuation: CheckedContinuation<(samples: [Float], sampleRate: Double)?, Never>?
                init(_ cont: CheckedContinuation<(samples: [Float], sampleRate: Double)?, Never>, synth: AVSpeechSynthesizer) {
                    self.continuation = cont
                    self.synth = synth
                }
                func finish(_ val: (samples: [Float], sampleRate: Double)?) {
                    lock.lock()
                    guard !finished else { lock.unlock(); return }
                    finished = true
                    let c = continuation
                    continuation = nil
                    synth = nil
                    lock.unlock()
                    c?.resume(returning: val)
                }
            }
            let localSynth = AVSpeechSynthesizer()
            let box = CaptureBox(continuation, synth: localSynth)

            // Safety timeout (1.5s) so a slow/unavailable offline voice asset falls back immediately to direct speak()
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 1.5) {
                box.lock.lock()
                let hasSamples = !box.samples.isEmpty
                let collected = box.samples
                let sr = box.sampleRate
                box.lock.unlock()
                box.finish(hasSamples ? (collected, sr) : nil)
            }

            localSynth.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                let count = Int(pcm.frameLength)
                if count == 0 {
                    box.lock.lock()
                    let collected = box.samples
                    let sr = box.sampleRate
                    box.lock.unlock()
                    box.finish(collected.isEmpty ? nil : (collected, sr))
                    return
                }
                let sr = pcm.format.sampleRate
                var chunk = [Float]()
                chunk.reserveCapacity(count)
                if let fData = pcm.floatChannelData?[0] {
                    for i in 0..<count { chunk.append(fData[i]) }
                } else if let i16Data = pcm.int16ChannelData?[0] {
                    let inv: Float = 1.0 / 32768.0
                    for i in 0..<count { chunk.append(Float(i16Data[i]) * inv) }
                } else if let i32Data = pcm.int32ChannelData?[0] {
                    let inv: Float = 1.0 / 2147483648.0
                    for i in 0..<count { chunk.append(Float(i32Data[i]) * inv) }
                }
                if !chunk.isEmpty {
                    box.lock.lock()
                    if sr > 0 { box.sampleRate = sr }
                    box.samples.append(contentsOf: chunk)
                    box.lock.unlock()
                }
            }
        }

        guard let (rawSamples, sr) = pcmResult, rawSamples.count > 128 else {
            return nil
        }
        return Self.encodeLoudnessBoostedWav(samples: rawSamples, sampleRate: sr, boostLevel: level)
    }

    /// Req #77 & Bug #123: Parses a 16-bit mono/stereo PCM RIFF WAVE buffer (such as VOICEVOX Core output)
    /// and applies the same broadcast RMS loudness lift + smooth `tanh` soft-clipping limiter.
    nonisolated public static func boostWavLoudness(wavData: Data, highBoost: Bool) -> Data {
        let level: NKVoiceBoostLevel = highBoost ? .ultra : .standard
        guard wavData.count > 44,
              String(data: wavData.prefix(4), encoding: .ascii) == "RIFF" else {
            return wavData
        }
        var offset = 12
        var sampleRate: Double = 24_000.0
        var channels: Int = 1
        var bitsPerSample: Int = 16
        var pcmRange: Range<Int>?

        while offset + 8 <= wavData.count {
            let chunkID = String(data: wavData[offset..<(offset + 4)], encoding: .ascii) ?? ""
            let size = Int(wavData[offset + 4]) |
                       (Int(wavData[offset + 5]) << 8) |
                       (Int(wavData[offset + 6]) << 16) |
                       (Int(wavData[offset + 7]) << 24)
            let bodyStart = offset + 8
            let bodyEnd = min(wavData.count, bodyStart + max(0, size))
            if chunkID == "fmt " && bodyEnd - bodyStart >= 16 {
                channels = Int(wavData[bodyStart + 2]) | (Int(wavData[bodyStart + 3]) << 8)
                let sr = UInt32(wavData[bodyStart + 4]) |
                         (UInt32(wavData[bodyStart + 5]) << 8) |
                         (UInt32(wavData[bodyStart + 6]) << 16) |
                         (UInt32(wavData[bodyStart + 7]) << 24)
                if sr >= 8_000 { sampleRate = Double(sr) }
                bitsPerSample = Int(wavData[bodyStart + 14]) | (Int(wavData[bodyStart + 15]) << 8)
            } else if chunkID == "data" {
                pcmRange = bodyStart..<bodyEnd
                break
            }
            offset = bodyStart + max(0, size) + (size & 1)
        }

        guard let range = pcmRange, bitsPerSample == 16, channels >= 1 else {
            return wavData
        }
        let frameStride = channels * 2
        let frameCount = (range.upperBound - range.lowerBound) / frameStride
        guard frameCount > 64 else { return wavData }

        var samples = [Float]()
        samples.reserveCapacity(frameCount)
        let inv: Float = 1.0 / 32768.0
        wavData.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            let ptr = base.advanced(by: range.lowerBound).assumingMemoryBound(to: UInt8.self)
            for i in 0..<frameCount {
                let b0 = UInt16(ptr[i * frameStride])
                let b1 = UInt16(ptr[i * frameStride + 1])
                let s16 = Int16(bitPattern: b0 | (b1 << 8))
                samples.append(Float(s16) * inv)
            }
        }
        return encodeLoudnessBoostedWav(samples: samples, sampleRate: sampleRate, boostLevel: level)
    }

    nonisolated private static func encodeLoudnessBoostedWav(samples rawSamples: [Float], sampleRate: Double, boostLevel: NKVoiceBoostLevel) -> Data {
        // Bug #104 (v1.0.39): Trim excess leading/trailing dead silence (e.g. VOICEVOX pre/post phoneme padding)
        // down to crisp 20ms lead-in + 30ms tail so consecutive prompts feel snappy and natural!
        var firstActive = 0
        var lastActive = rawSamples.count - 1
        var foundActive = false
        for i in 0..<rawSamples.count {
            if Swift.abs(rawSamples[i]) > 0.004 {
                firstActive = i
                foundActive = true
                break
            }
        }
        let samples: ArraySlice<Float>
        if foundActive {
            for i in stride(from: rawSamples.count - 1, through: firstActive, by: -1) {
                if Swift.abs(rawSamples[i]) > 0.004 {
                    lastActive = i
                    break
                }
            }
            let leadPad = Int(sampleRate * 0.020)
            let tailPad = Int(sampleRate * 0.030)
            let trimStart = max(0, firstActive - leadPad)
            let trimEnd = min(rawSamples.count - 1, lastActive + tailPad)
            samples = (trimEnd > trimStart + 64) ? rawSamples[trimStart...trimEnd] : rawSamples[...]
        } else {
            samples = rawSamples[...]
        }

        // Compute active speech RMS (ignoring leading/trailing silence < 0.005)
        var sumSq: Double = 0.0
        var activeCount: Int = 0
        for s in samples {
            let a = Double(Swift.abs(s))
            if a > 0.005 {
                sumSq += a * a
                activeCount += 1
            }
        }
        let rms = activeCount > 0 ? sqrt(sumSq / Double(activeCount)) : 0.08
        // Bug #100 & #123 (v1.0.51): Broadcast navigation loudness targets for Bluetooth headsets & helmet intercoms:
        // - `.ultra` (default): -6.9 dBFS RMS (targetRMS 0.45, max +19 dB lift) with warm tanh soft-clipper
        // - `.standard`:        -10.0 dBFS RMS (targetRMS 0.32, max +15 dB lift)
        // - `.off`:             -13.2 dBFS RMS (targetRMS 0.22, gentle baseline)
        let targetRMS: Double
        let maxGain: Double
        let limiterDrive: Float
        let limiterCeiling: Float
        switch boostLevel {
        case .ultra:
            targetRMS = 0.45
            maxGain = 9.0
            limiterDrive = 1.15
            limiterCeiling = 0.98
        case .standard:
            targetRMS = 0.32
            maxGain = 5.5
            limiterDrive = 1.05
            limiterCeiling = 0.96
        case .off:
            targetRMS = 0.22
            maxGain = 3.0
            limiterDrive = 1.0
            limiterCeiling = 0.95
        }
        let gain = Float(min(maxGain, max(1.0, targetRMS / max(0.015, rms))))

        let sampleCount = samples.count
        let srU32 = UInt32(max(8_000, Int(sampleRate.rounded())))
        let dataBytes = UInt32(sampleCount * 2)
        let riffSize = 36 + dataBytes

        var header = Data(capacity: 44 + Int(dataBytes))
        header.append("RIFF".data(using: .ascii)!)
        withUnsafeBytes(of: riffSize.littleEndian) { header.append(contentsOf: $0) }
        header.append("WAVEfmt ".data(using: .ascii)!)
        withUnsafeBytes(of: UInt32(16).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: srU32.littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: (srU32 * 2).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(2).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(16).littleEndian) { header.append(contentsOf: $0) }
        header.append("data".data(using: .ascii)!)
        withUnsafeBytes(of: dataBytes.littleEndian) { header.append(contentsOf: $0) }

        var pcm = [Int16](repeating: 0, count: sampleCount)
        var outIdx = 0
        for s in samples {
            // Smooth tanh soft-clipping limiter keeps peaks warm & completely free of harsh digital crackle
            let driven = s * gain
            let limited = tanh(driven * limiterDrive) * limiterCeiling
            pcm[outIdx] = Int16(max(-32767.0, min(32767.0, (limited * 32767.0).rounded())))
            outIdx += 1
        }
        pcm.withUnsafeBufferPointer { buf in
            header.append(UnsafeBufferPointer(
                start: UnsafeRawPointer(buf.baseAddress)?.assumingMemoryBound(to: UInt8.self),
                count: Int(dataBytes)
            ))
        }
        return header
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedPlayerID = ObjectIdentifier(player)
        Task { @MainActor in
            if self.chimePlayer.map({ ObjectIdentifier($0) }) == finishedPlayerID {
                self.chimePlayer = nil
                self.scheduleDeactivateAudioSessionIfIdle()
                return
            }
            if self.activePlayer.map({ ObjectIdentifier($0) }) == finishedPlayerID {
                self.activePlayer = nil
            }
            guard !self.isMuted else {
                self.isPlayingQueue = false
                self.scheduleDeactivateAudioSessionIfIdle()
                return
            }
            let pauseSec = self.currentSpeechPauseAfterSec
            self.currentSpeechPauseAfterSec = 0.0
            let expectedEpoch = self.playbackEpoch
            if pauseSec > 0.01 && self.isPlayingQueue && !self.promptQueue.isEmpty {
                try? await Task.sleep(nanoseconds: UInt64(pauseSec * 1_000_000_000))
                guard expectedEpoch == self.playbackEpoch, !self.isMuted else { return }
            }
            if self.isPlayingQueue {
                await self.playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: expectedEpoch)
            } else {
                self.scheduleDeactivateAudioSessionIfIdle()
            }
        }
    }

    /// Bug #91 (v1.0.26): Two-stage TTS watchdog — if iOS fails to fire `didStart` within 2.0s, immediately
    /// recreates `AVSpeechSynthesizer` and RETRIES the exact same phrase once (so alerts like "進入區間測速" are never lost!).
    private func speakPhraseWithRecovery(
        phrase: String,
        language: NKVoiceLanguage,
        pauseAfterSec: Double,
        targetVol: Float,
        expectedEpoch: UInt64,
        allowRetry: Bool
    ) {
        guard expectedEpoch == playbackEpoch else { return }
        let utterance = AVSpeechUtterance(string: phrase)
        utterance.voice = Self.bestVoice(for: language)
        utterance.rate = voiceLoudnessBoost ? 0.50 : 0.52
        utterance.pitchMultiplier = 1.0
        utterance.volume = targetVol
        utterance.postUtteranceDelay = pauseAfterSec
        currentItemStartedAt = Date().timeIntervalSince1970
        currentItemEstimatedDuration = max(0.7, Double(phrase.count) * 0.21 + pauseAfterSec)
        let uid = ObjectIdentifier(utterance)
        activeUtteranceID = uid
        activeUtteranceDidStart = false

        utteranceWatchdogTask?.cancel()
        let maxWaitSec = max(4.5, Double(phrase.count) * 0.42 + pauseAfterSec + 3.0)
        utteranceWatchdogTask = Task { @MainActor [weak self] in
            // Stage 1: Fast start-stall check (2.0s)
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled,
                  self.playbackEpoch == expectedEpoch,
                  self.activeUtteranceID == uid else { return }
            if !self.activeUtteranceDidStart {
                self.activeUtteranceID = nil
                self.recreateSpeechSynthesizer()
                if allowRetry {
                    self.speakPhraseWithRecovery(
                        phrase: phrase,
                        language: language,
                        pauseAfterSec: pauseAfterSec,
                        targetVol: targetVol,
                        expectedEpoch: expectedEpoch,
                        allowRetry: false
                    )
                } else {
                    await self.playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: expectedEpoch)
                }
                return
            }
            // Stage 2: Full completion watchdog if didFinish never arrives
            let remainingSec = max(2.5, maxWaitSec - 2.0)
            try? await Task.sleep(nanoseconds: UInt64(remainingSec * 1_000_000_000))
            guard !Task.isCancelled,
                  self.playbackEpoch == expectedEpoch,
                  self.activeUtteranceID == uid else { return }
            self.activeUtteranceID = nil
            self.activeUtteranceDidStart = false
            self.recreateSpeechSynthesizer()
            await self.playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: expectedEpoch)
        }
        speechSynthesizer.speak(utterance)
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let startedID = ObjectIdentifier(utterance)
        Task { @MainActor in
            if self.activeUtteranceID == startedID {
                self.activeUtteranceDidStart = true
            }
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let finishedID = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard self.activeUtteranceID == finishedID else { return }
            self.activeUtteranceID = nil
            self.utteranceWatchdogTask?.cancel()
            self.utteranceWatchdogTask = nil
            guard !self.isMuted else {
                self.isPlayingQueue = false
                self.activePriority = nil
                self.activeIsSafetyAlert = false
                self.activeIsProtected = false
                self.scheduleDeactivateAudioSessionIfIdle()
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
            self.utteranceWatchdogTask?.cancel()
            self.utteranceWatchdogTask = nil
            if !self.isMuted && !self.promptQueue.isEmpty && !self.isPlayingQueue {
                await self.playNextInQueue(needsBluetoothWakeLeadIn: false, expectedEpoch: self.playbackEpoch)
            } else if self.promptQueue.isEmpty && !self.speechSynthesizer.isSpeaking {
                self.isPlayingQueue = false
                self.activePriority = nil
                self.activeIsSafetyAlert = false
                self.activeIsProtected = false
                self.scheduleDeactivateAudioSessionIfIdle()
            }
        }
    }

    private func activateAudioSession() {
        deactivateSessionTask?.cancel()
        deactivateSessionTask = nil
        let session = AVAudioSession.sharedInstance()
        if lastAppliedMixMode != musicMixMode {
            // Bug #100 & #123 (v1.0.51):
            // 1. NEVER pass `.allowBluetoothA2DP` or `.allowAirPlay` with `.playback`! Apple only allows those
            //    options on `.playAndRecord`/`.multiRoute`; passing them to `.playback` throws `paramErr (-50)`
            //    and silently fails `setCategory`, leaving iOS in `.soloAmbient` without `.duckOthers`!
            //    `.playback` automatically routes full-bandwidth stereo A2DP to Bluetooth headsets & AirPlay.
            // 2. Avoid `.voicePrompt` mode which caps Bluetooth/speaker headroom; use `.default` for full 0 dBFS.
            let mode: AVAudioSession.Mode
            let options: AVAudioSession.CategoryOptions
            switch musicMixMode {
            case .duckMusic:
                mode = .default
                options = [.mixWithOthers, .duckOthers]
            case .mixWithMusic:
                mode = .default
                options = [.mixWithOthers]
            case .pauseSpokenAudio:
                mode = .spokenAudio
                options = [.interruptSpokenAudioAndMixWithOthers]
            }
            do {
                try session.setCategory(.playback, mode: mode, options: options)
                lastAppliedMixMode = musicMixMode
            } catch {
                // Safe fallback without extra options so playback still routes over Bluetooth A2DP
                try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            }
        }
        if !isAudioSessionActive {
            try? session.setActive(true)
            isAudioSessionActive = true
        }
    }

    /// v1.0.21 Fix: Debounce AVAudioSession deactivation by 1.2s so back-to-back stop->start prompts
    /// (e.g. ending/starting simulation) never yank CoreAudio mid-utterance and wedge AVSpeechSynthesizer!
    private func scheduleDeactivateAudioSessionIfIdle() {
        deactivateSessionTask?.cancel()
        deactivateSessionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard let self, !Task.isCancelled else { return }
            self.deactivateAudioSessionIfIdle()
        }
    }

    private func deactivateAudioSessionIfIdle() {
        guard isAudioSessionActive,
              !isPlayingQueue,
              !isOverspeedAlarmActive,
              promptQueue.isEmpty,
              chimePlayer == nil,
              overspeedAlarmPlayer == nil,
              activePlayer == nil,
              !speechSynthesizer.isSpeaking else {
            return
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        isAudioSessionActive = false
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
    private static let cachedOverspeedBeepLoopWav: Data = makeOverspeedBeepLoopWav()

    /// Req #52 (v1.0.24): Synthesizes a clean, unmistakable radar-style double-chirp continuous overspeed
    /// alarm WAV (~0.68s loop: 1320Hz 75ms -> 45ms gap -> 1760Hz 75ms -> 485ms pause) with smooth sine envelopes.
    private static func makeOverspeedBeepLoopWav() -> Data {
        let sampleRate = 22_050
        let pulse1 = Int(Double(sampleRate) * 0.075)
        let gap = Int(Double(sampleRate) * 0.045)
        let pulse2 = Int(Double(sampleRate) * 0.075)
        let rest = Int(Double(sampleRate) * 0.485)
        let totalSamples = pulse1 + gap + pulse2 + rest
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
        let amp = 13_500.0
        for i in 0..<pulse1 {
            let t = Double(i) / Double(sampleRate)
            let env = sin(Double.pi * Double(i) / Double(pulse1))
            pcm[i] = Int16((amp * env * sin(2.0 * Double.pi * 1320.0 * t)).rounded())
        }
        let p2Start = pulse1 + gap
        for i in 0..<pulse2 {
            let t = Double(i) / Double(sampleRate)
            let env = sin(Double.pi * Double(i) / Double(pulse2))
            pcm[p2Start + i] = Int16((amp * env * sin(2.0 * Double.pi * 1760.0 * t)).rounded())
        }
        pcm.withUnsafeBufferPointer { buf in
            header.append(UnsafeBufferPointer(
                start: UnsafeRawPointer(buf.baseAddress)?.assumingMemoryBound(to: UInt8.self),
                count: Int(dataBytes)
            ))
        }
        return header
    }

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
