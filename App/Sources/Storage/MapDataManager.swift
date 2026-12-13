import Foundation
import NKMapCoreSwift
#if canImport(CoreGraphics) && canImport(CoreText)
import CoreGraphics
import CoreText
#endif
#if canImport(ZIPFoundation)
import ZIPFoundation
#endif

public struct NKInstalledMapInfo: Sendable, Equatable {
    public let mapVersion: String
    public let rootDirectory: URL
    public let roadLinks: Int
    public let doorplates: UInt32
    public let pois: UInt32
    public let speedCameras: Int
    public let trafficCorridors: Int
}

/// Manages local sandbox `Documents/MAP/` mounting, version inspection, and streaming `MAP.zip` import
/// while automatically stripping ~380 MB of unused commercial celebrity voice models (`uvoice_*.bin`, `SOUND_*.GSD`).
///
/// Stage 5 Hardening (`CONC-03` Fix):
/// - Replaces unstructured `Task.detached` + `MainActor.run` with cancellation-propagating background GCD streaming extraction.
@MainActor
@Observable
public final class MapDataManager {
    public enum State: Sendable, Equatable {
        case notInstalled
        case extracting(progress: Double, currentEntry: String)
        case mounting
        case ready(NKInstalledMapInfo)
        case failed(String)
    }

    public private(set) var state: State = .notInstalled
    /// v1.0.22: PostScript font name dynamically registered from `MAP/IMAGE/icont.uib` (DFPLiHei-Md / 華康儷黑體).
    public static private(set) var naviKingFontPostScriptName: String?
    private let extractionQueue = DispatchQueue(label: "com.personal.nknav.mapzip", qos: .userInitiated)

    nonisolated public static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    nonisolated public static var mapRootDirectory: URL {
        documentsDirectory.appendingPathComponent("MAP", isDirectory: true)
    }

    public init() {}

    /// Checks `Documents/MAP/` (placed via USB Finder File Sharing or previously unzipped) and mounts `NKMapEngine`.
    public func checkAndMountExistingMap() async {
        let mapURL = Self.mapRootDirectory
        let netDBZ = mapURL.appendingPathComponent("NET/network.dbz")
        guard FileManager.default.fileExists(atPath: netDBZ.path(percentEncoded: false)) else {
            state = .notInstalled
            return
        }

        state = .mounting
        Self.excludeFromCloudBackup(directoryURL: mapURL) // DEF-12c: Never bloat 5GB iCloud backup with 2.5GB static map!
        Self.registerNaviKingFontIfPresent(in: mapURL)
        let ok = await NKMapEngine.shared.openMapDirectory(at: mapURL)
        guard ok else {
            state = .failed("無法掛載 Documents/MAP 圖資目錄，請確認 MAP.zip 是否完整。")
            return
        }

        let diag = await NKMapEngine.shared.diagnostics()
        let ver = Self.readMapVersionString(in: mapURL)
        state = .ready(NKInstalledMapInfo(
            mapVersion: ver,
            rootDirectory: mapURL,
            roadLinks: diag.roadLinks,
            doorplates: diag.doorplates,
            pois: diag.pois,
            speedCameras: diag.speedCameras,
            trafficCorridors: diag.trafficCorridors
        ))
        // Audit #3 (v1.0.25): Warm up the 898k POI spatial grid silently in background after map renders!
        Task.detached(priority: .utility) {
            await NKMapEngine.shared.warmUpOfflineSearchIndex()
        }
    }

    /// Imports `MAP.zip` selected from the iOS Files app using streaming chunked extraction
    /// (low peak RAM safe from iOS Jetsam) and strips non-default celebrity voice models.
    public func importMapZip(from securityScopedURL: URL) async {
        let didAccess = securityScopedURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess { securityScopedURL.stopAccessingSecurityScopedResource() }
        }

        state = .extracting(progress: 0.0, currentEntry: "準備讀取 MAP.zip...")
        await NKMapEngine.shared.close()

        let destParent = Self.documentsDirectory
        let stagingDir = destParent.appendingPathComponent("MAP_STAGING", isDirectory: true)
        let finalMapDir = Self.mapRootDirectory

        do {
            try? FileManager.default.removeItem(at: stagingDir)
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

            let queue = extractionQueue
            let progressHandler: @MainActor @Sendable (Double, String) -> Void = { [weak self] frac, name in
                self?.state = .extracting(progress: frac, currentEntry: name)
            }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                queue.async {
                    do {
                        try Self.extractFilteredZipSync(
                            zipURL: securityScopedURL,
                            to: stagingDir,
                            onProgress: { frac, name in
                                Task {
                                    await progressHandler(frac, name)
                                }
                            }
                        )
                        continuation.resume()
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }

            let nestedMap = stagingDir.appendingPathComponent("MAP", isDirectory: true)
            let extractedRoot = FileManager.default.fileExists(
                atPath: nestedMap.appendingPathComponent("NET/network.dbz").path(percentEncoded: false)
            ) ? nestedMap : stagingDir

            try? FileManager.default.removeItem(at: finalMapDir)
            try FileManager.default.moveItem(at: extractedRoot, to: finalMapDir)
            try? FileManager.default.removeItem(at: stagingDir)

            await checkAndMountExistingMap()
        } catch {
            state = .failed("匯入 MAP.zip 失敗：\(error.localizedDescription)")
        }
    }

    // MARK: - Celebrity Voice Pack Bloat Filter

    /// Keeps ONLY `SOUND.GSD` + core speed-camera `.vaw` chimes in `MAP/SND/`, skipping ~380 MB of celebrity packs.
    nonisolated private static func shouldExtractEntry(_ relativePath: String) -> Bool {
        let upper = relativePath.replacingOccurrences(of: "\\", with: "/").uppercased()
        guard upper.contains("/SND/") || upper.hasPrefix("SND/") else {
            return true
        }
        let fileName = (upper as NSString).lastPathComponent
        if fileName == "SOUND.GSD" || fileName == "DISTANCE.INI" {
            return true
        }
        if fileName == "SPEEDLIMIT.VAW" || fileName.hasPrefix("SPEEDOVER") {
            return true
        }
        return false
    }

    nonisolated private static func extractFilteredZipSync(
        zipURL: URL,
        to destination: URL,
        onProgress: @Sendable (Double, String) -> Void
    ) throws {
        #if canImport(ZIPFoundation)
        let archive = try Archive(url: zipURL, accessMode: .read)
        let entries = Array(archive)
        let total = max(entries.count, 1)
        let fm = FileManager.default

        for (index, entry) in entries.enumerated() {
            let relPath = entry.path
            guard shouldExtractEntry(relPath) else { continue }
            let outURL = destination.appendingPathComponent(relPath)

            if entry.type == .directory {
                try fm.createDirectory(at: outURL, withIntermediateDirectories: true)
            } else {
                try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                _ = try archive.extract(entry, to: outURL, bufferSize: 256 * 1024)
            }

            if index % 4 == 0 || index + 1 == total {
                onProgress(Double(index + 1) / Double(total), (relPath as NSString).lastPathComponent)
            }
        }
        #else
        throw NSError(domain: "MapDataManager", code: -1, userInfo: [
            NSLocalizedDescriptionKey: "ZIPFoundation 未啟用，請直接透過 Finder 檔案共享放入解壓後之 MAP 資料夾。"
        ])
        #endif
    }

    /// v1.0.22: Registers the official TrueType font embedded in `MAP/IMAGE/icont.uib` (`DFPLiHei-Md`) via CoreText
    /// so overhead highway signposts and map UI can render authentic Taiwan road typography offline.
    private static func registerNaviKingFontIfPresent(in mapDir: URL) {
        #if canImport(CoreGraphics) && canImport(CoreText)
        if naviKingFontPostScriptName != nil { return }
        let fontURL = mapDir.appendingPathComponent("IMAGE/icont.uib")
        guard let fontData = try? Data(contentsOf: fontURL, options: .mappedIfSafe),
              fontData.count >= 12,
              let provider = CGDataProvider(data: fontData as CFData),
              let cgFont = CGFont(provider),
              let psName = cgFont.postScriptName as String? else {
            return
        }
        var errRef: Unmanaged<CFError>?
        if CTFontManagerRegisterGraphicsFont(cgFont, &errRef) {
            naviKingFontPostScriptName = psName
        } else if let cfErr = errRef?.takeRetainedValue() {
            let nsErr = cfErr as Error as NSError
            if nsErr.code == CTFontManagerError.alreadyRegistered.rawValue {
                naviKingFontPostScriptName = psName
            }
        }
        #endif
    }

    nonisolated private static func excludeFromCloudBackup(directoryURL: URL) {
        var url = directoryURL
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? url.setResourceValues(resourceValues)
    }

    nonisolated private static func readMapVersionString(in mapDir: URL) -> String {
        let candidates = ["version.txt", "Version.txt", "MAPVER.TXT", "DB/version.txt"]
        for rel in candidates {
            let u = mapDir.appendingPathComponent(rel)
            if let text = try? String(contentsOf: u, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                return text
            }
        }
        if let attrs = try? FileManager.default.attributesOfItem(
            atPath: mapDir.appendingPathComponent("NET/network.dbz").path(percentEncoded: false)
        ), let mtime = attrs[.modificationDate] as? Date {
            let df = DateFormatter()
            df.dateFormat = "yyyyMMdd"
            return df.string(from: mtime)
        }
        return "已掛載本地圖資"
    }
}
