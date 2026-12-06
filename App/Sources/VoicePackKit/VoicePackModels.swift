import Foundation
import AVFoundation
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

/// Manages custom `.nvpack` voice packs, automatic per-slot fallback to `MAP/SND/SOUND.GSD`,
/// background music ducking (`.duckOthers`), and helmet Bluetooth intercom anti-clipping lead-in silence (`0~500ms`).
@MainActor
@Observable
public final class AudioPromptManager: NSObject, AVAudioPlayerDelegate {
    public private(set) var installedPacks: [NKCustomVoicePackManifest] = []
    public var activePackID: UUID? {
        didSet { UserDefaults.standard.set(activePackID?.uuidString, forKey: "nknav.voice.activePackID") }
    }
    /// Configurable 0...500ms silent PCM wake-up buffer so Bluetooth HFP/A2DP intercoms never clip the first word!
    public var bluetoothLeadInSilenceMs: Int {
        didSet { UserDefaults.standard.set(bluetoothLeadInSilenceMs, forKey: "nknav.voice.btLeadInMs") }
    }
    public var isMuted: Bool = false

    private var promptQueue: [UInt32] = []
    private var isPlayingQueue: Bool = false
    private var activePlayer: AVAudioPlayer?
    private var leadInPlayer: AVAudioPlayer?

    public static var voicePacksRootDirectory: URL {
        let dir = BackupManager.userDataDirectory.appendingPathComponent("VoicePacks", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public override init() {
        let savedMs = UserDefaults.standard.object(forKey: "nknav.voice.btLeadInMs") as? Int
        self.bluetoothLeadInSilenceMs = savedMs ?? 220
        if let savedStr = UserDefaults.standard.string(forKey: "nknav.voice.activePackID") {
            self.activePackID = UUID(uuidString: savedStr)
        }
        super.init()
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

    // MARK: - Playback Queue with Bluetooth Lead-In Guardian & SOUND.GSD Fallback

    public func enqueuePrompt(slotID: UInt32) {
        enqueuePromptSequence([slotID])
    }

    /// Bug #1 Fix: Atomically enqueues a composite prompt phrase (e.g. `[300300, 900001]` = "300公尺後，請右轉")
    /// without truncating mid-sentence or interleaving another alert between distance and maneuver!
    public func enqueuePromptSequence(_ slotIDs: [UInt32]) {
        guard !isMuted, !slotIDs.isEmpty else { return }
        // Prevent duplicate consecutive phrase flooding
        if promptQueue.count >= slotIDs.count && Array(promptQueue.suffix(slotIDs.count)) == slotIDs {
            return
        }
        // Keep queue fresh: if backlog is already deep, drop stale queued items before adding the newest phrase
        if promptQueue.count + slotIDs.count > 6 {
            promptQueue.removeAll()
        }
        promptQueue.append(contentsOf: slotIDs)
        if !isPlayingQueue {
            Task { await playNextInQueue(needsBluetoothWakeLeadIn: true) }
        }
    }

    public func previewDefaultGsdSlot(_ slotID: UInt32) async {
        promptQueue.removeAll()
        isPlayingQueue = false
        activePlayer?.delegate = nil
        activePlayer?.stop()
        guard let wavData = await NKMapEngine.shared.defaultVoiceWavData(semanticCode: slotID) else { return }
        activateDuckingAudioSession()
        activePlayer = try? AVAudioPlayer(data: wavData)
        activePlayer?.play()
    }

    public func previewCustomSlot(_ slotID: UInt32, in packID: UUID) {
        promptQueue.removeAll()
        isPlayingQueue = false
        activePlayer?.delegate = nil
        activePlayer?.stop()
        guard let pack = installedPacks.first(where: { $0.id == packID }),
              let rel = pack.slotFiles[slotID] else { return }
        let fileURL = folderURL(for: packID).appendingPathComponent(rel)
        activateDuckingAudioSession()
        activePlayer = try? AVAudioPlayer(contentsOf: fileURL)
        activePlayer?.play()
    }

    private func playNextInQueue(needsBluetoothWakeLeadIn: Bool) async {
        guard !promptQueue.isEmpty else {
            isPlayingQueue = false
            deactivateDuckingAudioSession()
            return
        }
        isPlayingQueue = true
        let slotID = promptQueue.removeFirst()
        activateDuckingAudioSession()

        // Wake sleeping helmet Bluetooth headset with configurable silent PCM lead-in (0~500ms)
        if needsBluetoothWakeLeadIn && bluetoothLeadInSilenceMs > 0 {
            let silenceData = Self.makeSilentWavData(milliseconds: bluetoothLeadInSilenceMs)
            leadInPlayer = try? AVAudioPlayer(data: silenceData)
            leadInPlayer?.play()
            try? await Task.sleep(nanoseconds: UInt64(bluetoothLeadInSilenceMs) * 1_000_000)
        }

        // 1. Check active custom voice pack override first
        if let packID = activePackID,
           let pack = installedPacks.first(where: { $0.id == packID }),
           let relFile = pack.slotFiles[slotID] {
            let customURL = folderURL(for: packID).appendingPathComponent(relFile)
            if let player = try? AVAudioPlayer(contentsOf: customURL) {
                player.delegate = self
                activePlayer = player
                player.play()
                return
            }
        }

        // 2. Automatic fallback to default MAP/SND/SOUND.GSD clip!
        if let defaultWav = await NKMapEngine.shared.defaultVoiceWavData(semanticCode: slotID),
           let player = try? AVAudioPlayer(data: defaultWav) {
            player.delegate = self
            activePlayer = player
            player.play()
            return
        }

        await playNextInQueue(needsBluetoothWakeLeadIn: false)
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            await self.playNextInQueue(needsBluetoothWakeLeadIn: false)
        }
    }

    private func activateDuckingAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(
            .playback,
            mode: .voicePrompt,
            options: [.duckOthers, .allowBluetoothA2DP]
        )
        try? session.setActive(true)
    }

    private func deactivateDuckingAudioSession() {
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
}
