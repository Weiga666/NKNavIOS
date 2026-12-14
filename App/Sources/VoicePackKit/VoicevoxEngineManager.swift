import Foundation
import CryptoKit
import Observation
import NKMapCoreSwift

/// `NKVoicevoxBridge` protects all native `voicevox_core` C API calls with an internal `std::mutex`.
extension NKVoicevoxBridge: @unchecked Sendable {}

// MARK: - VOICEVOX `.vvm` Metadata Models

public struct NKVoicevoxStyle: Identifiable, Codable, Sendable, Hashable {
    public let id: UInt32
    public let name: String
    public let type: String?

    public var isTalkStyle: Bool {
        guard let t = type?.lowercased(), !t.isEmpty else { return true }
        // Bug #102 (v1.0.37): VOICEVOX Core 0.17.1 VVM v2 (`0.vvm` etc.) uses `"type": "streaming_talk"`!
        // Accept both legacy `"talk"` and v2 `"streaming_talk"` while still filtering out singing-only styles.
        return t == "talk" || t == "streaming_talk" || t.contains("talk")
    }
}

public struct NKVoicevoxStyleChoice: Identifiable, Hashable, Sendable {
    public let packFileName: String
    public let character: NKVoicevoxCharacter
    public let style: NKVoicevoxStyle

    public var id: String { "\(packFileName)|\(style.id)" }
    public var displayName: String { "\(character.name)（\(style.name)）" }
}

public struct NKVoicevoxCharacter: Identifiable, Codable, Sendable, Hashable {
    public let name: String
    public let speakerUUID: String
    public let styles: [NKVoicevoxStyle]
    public let version: String?

    public var id: String { speakerUUID }

    public var talkStyles: [NKVoicevoxStyle] {
        styles.filter(\.isTalkStyle)
    }

    enum CodingKeys: String, CodingKey {
        case name
        case speakerUUID = "speaker_uuid"
        case styles
        case version
    }
}

public struct NKVoicevoxVvmPack: Identifiable, Sendable, Hashable {
    public let fileName: String
    public let fileURL: URL
    public let fileSizeBytes: Int64
    public let modelIdHex: String
    public let characters: [NKVoicevoxCharacter]

    public var id: String { fileName }

    public var characterSummary: String {
        let names = characters.filter { !$0.talkStyles.isEmpty }.map(\.name)
        return names.isEmpty ? fileName : names.joined(separator: "・")
    }

    public var sizeLabel: String {
        String(format: "%.1f MB", Double(fileSizeBytes) / (1024.0 * 1024.0))
    }
}

public struct NKVoicevoxOfficialCatalogEntry: Identifiable, Sendable {
    public let fileName: String
    public let zhTitle: String
    public let enTitle: String
    public let jaTitle: String
    public let sizeHint: String
    public let downloadURL: URL

    public var id: String { fileName }
}

// MARK: - Native On-Device VOICEVOX `.vvm` Engine Manager (Req #77, v1.0.34)

/// Manages native on-device VOICEVOX Core (`voicevox_core.xcframework` + `voicevox_onnxruntime.xcframework`)
/// with dynamic `.vvm` file loading, automatic character/style discovery, persistent SHA-256 WAV caching,
/// 1-tap official `.vvm` downloading (e.g. `0.vvm` ずんだもん), and optional Zundamon 「〜なのだ！」 tone!
@MainActor
@Observable
public final class VoicevoxEngineManager {
    public private(set) var installedPacks: [NKVoicevoxVvmPack] = []
    public private(set) var isEngineInitialized: Bool = false
    public private(set) var loadedModelIdHexes: Set<String> = []
    public private(set) var isDownloadingPack: String?
    public private(set) var downloadProgress: Double = 0.0
    public private(set) var isPrecaching: Bool = false
    public private(set) var precacheCompletedCount: Int = 0
    public private(set) var precacheTotalCount: Int = 0
    public private(set) var statusMessage: String?
    public private(set) var lastErrorMessage: String?

    public var activeVvmFileName: String? {
        didSet { UserDefaults.standard.set(activeVvmFileName, forKey: "nknav.voicevox.activeVvm") }
    }
    /// Selected VOICEVOX talk style ID (e.g. `3` = ずんだもん ノーマル). `nil` = use system TTS instead.
    public var activeStyleID: UInt32? {
        didSet {
            if let sid = activeStyleID {
                UserDefaults.standard.set(Int(sid), forKey: "nknav.voicevox.activeStyleID")
            } else {
                UserDefaults.standard.removeObject(forKey: "nknav.voicevox.activeStyleID")
            }
        }
    }
    public var activeCharacterName: String {
        didSet { UserDefaults.standard.set(activeCharacterName, forKey: "nknav.voicevox.activeCharacterName") }
    }
    public var activeStyleName: String {
        didSet { UserDefaults.standard.set(activeStyleName, forKey: "nknav.voicevox.activeStyleName") }
    }
    /// Automatically converts standard Japanese navigation phrases to 「〜なのだ！」 when speaking as ずんだもん!
    public var zundamonToneEnabled: Bool {
        didSet { UserDefaults.standard.set(zundamonToneEnabled, forKey: "nknav.voicevox.zundamonTone") }
    }
    public var speechSpeedScale: Double {
        didSet { UserDefaults.standard.set(speechSpeedScale, forKey: "nknav.voicevox.speedScale") }
    }

    @ObservationIgnored private var activeLoadedModelIdHex: String?
    @ObservationIgnored private var loadedVvmFileName: String?
    @ObservationIgnored private var precacheTask: Task<Void, Never>?

    public var isRuntimeAvailable: Bool {
        NKVoicevoxBridge.isRuntimeAvailable
    }

    public var coreVersion: String {
        NKVoicevoxBridge.coreVersionString
    }

    public var isActive: Bool {
        activeStyleID != nil && activeVvmFileName != nil
    }

    public var activeCreditText: String? {
        guard isActive, !activeCharacterName.isEmpty else { return nil }
        return "VOICEVOX:\(activeCharacterName)"
    }

    /// Req #80 (v1.0.37): Flattened list of all selectable talk styles across all installed `.vvm` packs
    /// for 1-tap switching directly from Voice Settings!
    public var selectableStyleChoices: [NKVoicevoxStyleChoice] {
        installedPacks.flatMap { pack in
            pack.characters.flatMap { char in
                char.talkStyles.map { style in
                    NKVoicevoxStyleChoice(packFileName: pack.fileName, character: char, style: style)
                }
            }
        }
    }

    public var activeSelectionKey: String {
        guard let file = activeVvmFileName, let sid = activeStyleID else { return "" }
        return "\(file)|\(sid)"
    }

    public func selectStyleByKey(_ key: String) {
        if key.isEmpty {
            deactivateVoicevox()
            return
        }
        for pack in installedPacks {
            for char in pack.characters {
                for style in char.talkStyles {
                    if "\(pack.fileName)|\(style.id)" == key {
                        selectStyle(pack: pack, character: char, style: style)
                        return
                    }
                }
            }
        }
    }

    /// Stored in `Documents/VoicevoxModels/` so users can ALSO drag & drop `.vvm` files directly via iOS Files App
    /// without bloating `.nkbak` settings/favorites backups!
    public static var modelsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? BackupManager.userDataDirectory
        let dir = docs.appendingPathComponent("VoicevoxModels", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var wavCacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("VoicevoxWavCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var openJtalkDictionaryURL: URL? {
        if let bundled = Bundle.main.url(forResource: "open_jtalk_dic_utf_8-1.11", withExtension: nil),
           FileManager.default.fileExists(atPath: bundled.appendingPathComponent("sys.dic").path) {
            return bundled
        }
        let userFallback = BackupManager.userDataDirectory
            .appendingPathComponent("VoicevoxDict/open_jtalk_dic_utf_8-1.11", isDirectory: true)
        if FileManager.default.fileExists(atPath: userFallback.appendingPathComponent("sys.dic").path) {
            return userFallback
        }
        return nil
    }

    /// Official VOICEVOX 0.17.1 VVM packs ready for 1-tap in-app download (in addition to arbitrary user `.vvm` imports!).
    public static let officialCatalog: [NKVoicevoxOfficialCatalogEntry] = [
        NKVoicevoxOfficialCatalogEntry(
            fileName: "0.vvm",
            zhTitle: "0.vvm — ずんだもん・四國めたん・春日部つむぎ・雨晴はう",
            enTitle: "0.vvm — Zundamon, Shikoku Metan, Kasukabe Tsumugi, Amehare Hau",
            jaTitle: "0.vvm — ずんだもん・四国めたん・春日部つむぎ・雨晴はう",
            sizeHint: "56.6 MB",
            downloadURL: URL(string: "https://github.com/VOICEVOX/voicevox_vvm/releases/download/0.17.1/0.vvm")!
        ),
        NKVoicevoxOfficialCatalogEntry(
            fileName: "5.vvm",
            zhTitle: "5.vvm — ずんだもん／四國めたん（低語・悄悄話風格）",
            enTitle: "5.vvm — Zundamon / Metan (Whisper & Soft Styles)",
            jaTitle: "5.vvm — ずんだもん・四国めたん（ささやき・ヒソヒソ）",
            sizeHint: "54.9 MB",
            downloadURL: URL(string: "https://github.com/VOICEVOX/voicevox_vvm/releases/download/0.17.1/5.vvm")!
        ),
        NKVoicevoxOfficialCatalogEntry(
            fileName: "1.vvm",
            zhTitle: "1.vvm — 冥鳴ひまり・九州そら・もち子さん",
            enTitle: "1.vvm — Meimei Himari, Kyushu Sora, Mochiko-san",
            jaTitle: "1.vvm — 冥鳴ひまり・九州そら・もち子さん",
            sizeHint: "57.8 MB",
            downloadURL: URL(string: "https://github.com/VOICEVOX/voicevox_vvm/releases/download/0.17.1/1.vvm")!
        ),
        NKVoicevoxOfficialCatalogEntry(
            fileName: "2.vvm",
            zhTitle: "2.vvm — 劍崎雌雄・WhiteCUL・後鬼",
            enTitle: "2.vvm — Kenzaki Mesuo, WhiteCUL, Goki",
            jaTitle: "2.vvm — 剣崎雌雄・WhiteCUL・後鬼",
            sizeHint: "56.6 MB",
            downloadURL: URL(string: "https://github.com/VOICEVOX/voicevox_vvm/releases/download/0.17.1/2.vvm")!
        ),
        NKVoicevoxOfficialCatalogEntry(
            fileName: "14.vvm",
            zhTitle: "14.vvm — 櫻歌ミコ・小夜/SAYO",
            enTitle: "14.vvm — Ouka Miko, Sayo",
            jaTitle: "14.vvm — 櫻歌ミコ・小夜/SAYO",
            sizeHint: "63.2 MB",
            downloadURL: URL(string: "https://github.com/VOICEVOX/voicevox_vvm/releases/download/0.17.1/14.vvm")!
        )
    ]

    public init() {
        self.activeVvmFileName = UserDefaults.standard.string(forKey: "nknav.voicevox.activeVvm")
        if let savedStyle = UserDefaults.standard.object(forKey: "nknav.voicevox.activeStyleID") as? Int, savedStyle >= 0 {
            self.activeStyleID = UInt32(savedStyle)
        } else {
            self.activeStyleID = nil
        }
        self.activeCharacterName = UserDefaults.standard.string(forKey: "nknav.voicevox.activeCharacterName") ?? ""
        self.activeStyleName = UserDefaults.standard.string(forKey: "nknav.voicevox.activeStyleName") ?? ""
        self.zundamonToneEnabled = UserDefaults.standard.object(forKey: "nknav.voicevox.zundamonTone") as? Bool ?? true
        let savedSpeed = UserDefaults.standard.object(forKey: "nknav.voicevox.speedScale") as? Double
        self.speechSpeedScale = (savedSpeed != nil) ? min(1.40, max(0.80, savedSpeed!)) : 1.08
        Task { await reloadInstalledPacks() }
    }

    public func reloadFromUserDefaults() {
        self.activeVvmFileName = UserDefaults.standard.string(forKey: "nknav.voicevox.activeVvm")
        if let savedStyle = UserDefaults.standard.object(forKey: "nknav.voicevox.activeStyleID") as? Int, savedStyle >= 0 {
            self.activeStyleID = UInt32(savedStyle)
        } else {
            self.activeStyleID = nil
        }
        self.activeCharacterName = UserDefaults.standard.string(forKey: "nknav.voicevox.activeCharacterName") ?? ""
        self.activeStyleName = UserDefaults.standard.string(forKey: "nknav.voicevox.activeStyleName") ?? ""
        self.zundamonToneEnabled = UserDefaults.standard.object(forKey: "nknav.voicevox.zundamonTone") as? Bool ?? true
        let savedSpeed = UserDefaults.standard.object(forKey: "nknav.voicevox.speedScale") as? Double
        self.speechSpeedScale = (savedSpeed != nil) ? min(1.40, max(0.80, savedSpeed!)) : 1.08
        Task { await reloadInstalledPacks() }
    }

    // MARK: - Scan, Import, Download & Delete `.vvm` Packs

    public func reloadInstalledPacks(allowAutoSelect: Bool = false) async {
        let dir = Self.modelsDirectory
        let scanned: [NKVoicevoxVvmPack] = await Task.detached(priority: .utility) {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else {
                return []
            }
            let vvmFiles = files
                .filter { $0.pathExtension.lowercased() == "vvm" }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

            var packs: [NKVoicevoxVvmPack] = []
            for fileURL in vvmFiles {
                let attrs = try? fileURL.resourceValues(forKeys: [.fileSizeKey])
                let size = Int64(attrs?.fileSize ?? 0)
                var modelIdHex = ""
                var chars: [NKVoicevoxCharacter] = []

                if NKVoicevoxBridge.isRuntimeAvailable {
                    do {
                        let info = try NKVoicevoxBridge.shared().inspectVvm(atPath: fileURL.path)
                        modelIdHex = info["modelIdHex"] ?? ""
                        if let jsonStr = info["metasJson"],
                           let jsonData = jsonStr.data(using: .utf8) {
                            let decoded = try JSONDecoder().decode([NKVoicevoxCharacter].self, from: jsonData)
                            chars = decoded.filter { !$0.talkStyles.isEmpty }
                        }
                    } catch {
                        // Surface parse/load failure only if no characters decoded
                    }
                }

                packs.append(NKVoicevoxVvmPack(
                    fileName: fileURL.lastPathComponent,
                    fileURL: fileURL,
                    fileSizeBytes: size,
                    modelIdHex: modelIdHex,
                    characters: chars
                ))
            }
            return packs
        }.value

        installedPacks = scanned
        // Validate active selection still exists on disk
        if let activeName = activeVvmFileName, !scanned.contains(where: { $0.fileName == activeName }) {
            deactivateVoicevox(markUserDisabled: false)
        }
        // Bug #102 & #106: Only auto-activate a `.vvm` pack on reload when explicitly allowed (i.e. Japanese voice active)
        // and the user has not disabled VOICEVOX, so switching back to zh-TW / en-US never re-enables VOICEVOX!
        let userDisabled = UserDefaults.standard.bool(forKey: "nknav.voicevox.userDisabled")
        if allowAutoSelect, !userDisabled, activeStyleID == nil {
            if let preferredPack = scanned.first(where: { $0.characters.contains(where: { $0.name.contains("ずんだもん") }) })
                ?? scanned.first(where: { !$0.characters.isEmpty }) {
                autoSelectPreferredStyle(in: preferredPack)
            }
        } else if isActive {
            // Pre-warm already-active .vvm weights into RAM silently so first prompt speaks immediately
            Task { _ = await ensureEngineAndActiveModelLoaded() }
        }
    }

    public func importVvmFile(from incomingURL: URL) async {
        lastErrorMessage = nil
        statusMessage = nil
        let accessed = incomingURL.startAccessingSecurityScopedResource()
        defer { if accessed { incomingURL.stopAccessingSecurityScopedResource() } }

        let fileName = incomingURL.lastPathComponent
        guard fileName.lowercased().hasSuffix(".vvm") else {
            lastErrorMessage = "請選擇副檔名為 .vvm 的 VOICEVOX 模型檔。"
            return
        }
        let dstURL = Self.modelsDirectory.appendingPathComponent(fileName)
        do {
            try await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                if fm.fileExists(atPath: dstURL.path) {
                    try fm.removeItem(at: dstURL)
                }
                try fm.copyItem(at: incomingURL, to: dstURL)
            }.value
            await reloadInstalledPacks()
            if let importedPack = installedPacks.first(where: { $0.fileName == fileName }) {
                autoSelectPreferredStyle(in: importedPack)
            }
            statusMessage = "已匯入 \(fileName)"
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func downloadOfficialPack(_ entry: NKVoicevoxOfficialCatalogEntry) async {
        guard isDownloadingPack == nil else { return }
        isDownloadingPack = entry.fileName
        downloadProgress = 0.0
        lastErrorMessage = nil
        statusMessage = nil
        defer {
            isDownloadingPack = nil
            downloadProgress = 0.0
        }

        let dstURL = Self.modelsDirectory.appendingPathComponent(entry.fileName)
        do {
            let (asyncBytes, response) = try await URLSession.shared.bytes(from: entry.downloadURL)
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                throw NSError(
                    domain: "VoicevoxDownload",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"]
                )
            }
            let expectedLength = max(1, response.expectedContentLength)
            let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("dl_\(UUID().uuidString)_\(entry.fileName)")
            FileManager.default.createFile(atPath: tmpURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: tmpURL)
            defer {
                try? handle.close()
                try? FileManager.default.removeItem(at: tmpURL)
            }

            var buffer = Data()
            buffer.reserveCapacity(131_072)
            var downloaded: Int64 = 0
            var lastUIUpdate = Date.timeIntervalSinceReferenceDate

            for try await byte in asyncBytes {
                buffer.append(byte)
                downloaded += 1
                if buffer.count >= 65_536 {
                    try handle.write(contentsOf: buffer)
                    buffer.removeAll(keepingCapacity: true)
                    let now = Date.timeIntervalSinceReferenceDate
                    if now - lastUIUpdate >= 0.12 {
                        lastUIUpdate = now
                        downloadProgress = min(0.99, Double(downloaded) / Double(expectedLength))
                    }
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
            }
            try handle.close()

            let fm = FileManager.default
            if fm.fileExists(atPath: dstURL.path) {
                try fm.removeItem(at: dstURL)
            }
            try fm.moveItem(at: tmpURL, to: dstURL)
            downloadProgress = 1.0

            await reloadInstalledPacks()
            if let pack = installedPacks.first(where: { $0.fileName == entry.fileName }) {
                autoSelectPreferredStyle(in: pack)
            }
            statusMessage = "已下載 \(entry.fileName)"
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func deletePack(_ pack: NKVoicevoxVvmPack) async {
        if activeVvmFileName == pack.fileName {
            deactivateVoicevox()
        }
        if loadedVvmFileName == pack.fileName {
            loadedVvmFileName = nil
            activeLoadedModelIdHex = nil
        }
        if !pack.modelIdHex.isEmpty {
            let hex = pack.modelIdHex
            await Task.detached(priority: .utility) {
                try? NKVoicevoxBridge.shared().unloadVvm(idHex: hex)
            }.value
            loadedModelIdHexes.remove(hex)
        }
        try? FileManager.default.removeItem(at: pack.fileURL)
        await reloadInstalledPacks()
    }

    public func selectStyle(pack: NKVoicevoxVvmPack, character: NKVoicevoxCharacter, style: NKVoicevoxStyle) {
        UserDefaults.standard.set(false, forKey: "nknav.voicevox.userDisabled")
        activeVvmFileName = pack.fileName
        activeStyleID = style.id
        activeCharacterName = character.name
        activeStyleName = style.name
        // Automatically enable Zundamon 「〜なのだ！」 tone for Zundamon, standard Japanese for other speakers
        zundamonToneEnabled = character.name.contains("ずんだもん")
        lastErrorMessage = nil
        // Bug #110 (v1.0.41): Warm up ONNX + .vvm weights in background so the first road prompt has zero cold-start delay!
        Task { _ = await ensureEngineAndActiveModelLoaded() }
    }

    public func deactivateVoicevox(markUserDisabled: Bool = true) {
        if markUserDisabled {
            UserDefaults.standard.set(true, forKey: "nknav.voicevox.userDisabled")
        }
        activeVvmFileName = nil
        activeStyleID = nil
        activeCharacterName = ""
        activeStyleName = ""
    }

    private func autoSelectPreferredStyle(in pack: NKVoicevoxVvmPack) {
        // Prefer ずんだもん (ノーマル id=3) when importing 0.vvm!
        if let zunda = pack.characters.first(where: { $0.name.contains("ずんだもん") }),
           let normal = zunda.talkStyles.first(where: { $0.id == 3 || $0.name.contains("ノーマル") }) ?? zunda.talkStyles.first {
            selectStyle(pack: pack, character: zunda, style: normal)
            return
        }
        if let firstChar = pack.characters.first(where: { !$0.talkStyles.isEmpty }),
           let firstStyle = firstChar.talkStyles.first {
            selectStyle(pack: pack, character: firstChar, style: firstStyle)
        }
    }

    // MARK: - On-Device Neural Synthesis + SHA-256 Disk Cache + Pre-Caching

    public func applyZundamonToneIfNeeded(_ phrase: String) -> String {
        guard zundamonToneEnabled else { return phrase }
        let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("なのだ") else { return trimmed }

        let replacements: [(String, String)] = [
            ("左折です", "左折なのだ"),
            ("右折です", "右折なのだ"),
            ("Uターンです", "Uターンなのだ"),
            ("二段階左折です", "二段階左折なのだ"),
            ("斜め左方向です", "斜め左方向なのだ"),
            ("斜め右方向です", "斜め右方向なのだ"),
            ("そのまま直進してください", "そのまま直進するのだ"),
            ("を走行してください", "を走るのだ"),
            ("速度を落としてください", "スピードを落とすのだ"),
            ("安全運転でお進みください", "安全運転で行くのだ"),
            ("ヘッドライトを点灯してください", "ヘッドライトをつけるのだ"),
            ("目的地に到着しました", "目的地に到着したのだ"),
            ("目的地に到着します", "目的地に到着するのだ"),
            ("経由地に到着しました", "経由地に到着したのだ"),
            ("があります", "があるのだ"),
            ("に入ります", "に入るのだ"),
            ("へ進みます", "へ進むのだ"),
            ("へ曲がります", "へ曲がるのだ"),
            ("を降ります", "を降りるのだ"),
            ("を出ます", "を出るのだ"),
            ("再探索します", "再探索するのだ"),
            ("開始します", "開始するのだ"),
            ("終了しました", "終了したのだ"),
            ("終了です", "終了なのだ"),
            ("エリアです", "エリアなのだ"),
            ("地点です", "地点なのだ"),
            ("キロです", "キロなのだ"),
            ("左側です", "左側なのだ"),
            ("右側です", "右側なのだ"),
            ("前方です", "前方なのだ")
        ]

        var result = trimmed
        for (src, dst) in replacements {
            result = result.replacingOccurrences(of: src, with: dst)
        }
        if result.hasSuffix("です") {
            result = String(result.dropLast(2)) + "なのだ"
        }
        return result
    }

    private func ensureEngineAndActiveModelLoaded() async -> Bool {
        guard NKVoicevoxBridge.isRuntimeAvailable else {
            lastErrorMessage = "VOICEVOX Core XCFramework is unavailable in this build."
            return false
        }
        guard let activeFile = activeVvmFileName else { return false }
        // Bug #110 (v1.0.41): Fast-path! Never re-open the 59MB .vvm ZIP from flash disk once already loaded in RAM!
        if isEngineInitialized && loadedVvmFileName == activeFile && activeLoadedModelIdHex != nil {
            return true
        }
        guard let dictURL = Self.openJtalkDictionaryURL else {
            lastErrorMessage = "OpenJTalk 辞書が見つかりません (open_jtalk_dic_utf_8-1.11)。"
            return false
        }
        let vvmURL = Self.modelsDirectory.appendingPathComponent(activeFile)
        guard FileManager.default.fileExists(atPath: vvmURL.path) else { return false }

        let dictPath = dictURL.path
        let vvmPath = vvmURL.path
        let prevLoadedHex = activeLoadedModelIdHex

        let outcome: Result<String, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let bridge = NKVoicevoxBridge.shared()
                try bridge.initialize(openJtalkDictPath: dictPath, cpuThreads: 4)
                let newHex = try bridge.loadVvm(atPath: vvmPath)
                if let prev = prevLoadedHex, !prev.isEmpty, prev != newHex {
                    // Unload previously loaded VVM model weights to keep iOS memory footprint low!
                    try? bridge.unloadVvm(idHex: prev)
                }
                return .success(newHex)
            } catch {
                return .failure(error)
            }
        }.value

        switch outcome {
        case .success(let hex):
            isEngineInitialized = true
            activeLoadedModelIdHex = hex
            loadedVvmFileName = activeFile
            loadedModelIdHexes = [hex]
            lastErrorMessage = nil
            return true
        case .failure(let err):
            lastErrorMessage = err.localizedDescription
            return false
        }
    }

    private static func cacheFileURL(styleID: UInt32, speedScale: Double, highBoost: Bool, text: String) -> URL {
        // v2 cache key invalidates pre-v1.0.39 untrimmed-silence WAV files automatically (Bug #104)
        let key = "v2|\(styleID)|\(String(format: "%.2f", speedScale))|\(highBoost ? 1 : 0)|\(text)"
        let digest = SHA256.hash(data: Data(key.utf8))
        let hashHex = digest.compactMap { String(format: "%02x", $0) }.joined()
        let styleDir = wavCacheDirectory.appendingPathComponent("style_\(styleID)", isDirectory: true)
        try? FileManager.default.createDirectory(at: styleDir, withIntermediateDirectories: true)
        return styleDir.appendingPathComponent("\(hashHex).wav")
    }

    /// Synthesizes or retrieves cached loudness-boosted WAV data for the active VOICEVOX `.vvm` style!
    public func synthesizeLoudnessBoostedWav(phrase: String, highBoost: Bool) async -> Data? {
        guard let styleID = activeStyleID, activeVvmFileName != nil else { return nil }
        let finalText = applyZundamonToneIfNeeded(phrase)
        guard !finalText.isEmpty else { return nil }
        let speed = speechSpeedScale
        let cacheURL = Self.cacheFileURL(styleID: styleID, speedScale: speed, highBoost: highBoost, text: finalText)

        // 1. Instant disk cache hit (< 2 ms, zero CPU!)
        if let cached = try? Data(contentsOf: cacheURL), cached.count > 64 {
            return cached
        }

        // 2. Ensure native VOICEVOX synthesizer + active `.vvm` are loaded
        guard await ensureEngineAndActiveModelLoaded() else { return nil }

        // 3. Off-main neural synthesis via `voicevox_core` + loudness normalization
        let synthResult: Result<Data, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let rawWav = try NKVoicevoxBridge.shared().synthesize(text: finalText, styleId: styleID, speedScale: speed)
                let boosted = AudioPromptManager.boostWavLoudness(wavData: rawWav, highBoost: highBoost)
                try? boosted.write(to: cacheURL, options: .atomic)
                return .success(boosted)
            } catch {
                return .failure(error)
            }
        }.value

        switch synthResult {
        case .success(let wav):
            return wav
        case .failure(let err):
            lastErrorMessage = err.localizedDescription
            return nil
        }
    }

    /// Pre-synthesizes all 83 catalog navigation + Easter Egg slots for the currently selected `.vvm` style
    /// into the persistent disk cache so every driving prompt plays with ZERO latency and ZERO CPU spike!
    /// Respects any user-customized Japanese TTS text passed via `textResolver`.
    public func startPrecachingAllSlots(
        highBoost: Bool,
        textResolver: ((UInt32) -> String)? = nil
    ) {
        guard isActive, !isPrecaching else { return }
        precacheTask?.cancel()
        isPrecaching = true
        let allPhrases = NKVoiceSlotCatalog.allSlots.map { slot in
            textResolver?(slot.id) ?? NKVoiceSlotCatalog.defaultText(for: slot.id, language: .japanese)
        }.filter { !$0.isEmpty }
        precacheCompletedCount = 0
        precacheTotalCount = allPhrases.count

        precacheTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isPrecaching = false }
            for phrase in allPhrases {
                if Task.isCancelled { break }
                _ = await self.synthesizeLoudnessBoostedWav(phrase: phrase, highBoost: highBoost)
                self.precacheCompletedCount += 1
            }
            if !Task.isCancelled {
                self.statusMessage = "\(self.activeCharacterName)（\(self.activeStyleName)）\(self.precacheCompletedCount) 句快取完成！"
            }
        }
    }

    public func cancelPrecaching() {
        precacheTask?.cancel()
        precacheTask = nil
        isPrecaching = false
    }

    public func clearWavCache() {
        try? FileManager.default.removeItem(at: Self.wavCacheDirectory)
        try? FileManager.default.createDirectory(at: Self.wavCacheDirectory, withIntermediateDirectories: true)
    }
}
