import Foundation
import Synchronization
import NKMapCoreSwift
#if canImport(MapLibre)
import MapLibre
#endif

/// Custom in-memory URLProtocol serving:
/// 1. `https://nkmap.local/tiles/{z}/{x}/{y}.mvt` directly from `NKMapEngine` (`map.tzip` + `city.tzip`) with ZERO disk conversion.
/// 2. `https://nkmap.local/glyphs/{fontstack}/{range}.pbf` with persistent local cache + valid offline PBF fallback so road labels
///    render cleanly both online and in 100% Airplane Mode!
///
/// Configured directly onto `MLNNetworkConfiguration.sharedManager.sessionConfiguration.protocolClasses` BEFORE `MLNMapView` creation!
public final class NKMapTileURLProtocol: URLProtocol, @unchecked Sendable {
    private struct LoadState: Sendable {
        var isStopped: Bool = false
        var task: Task<Void, Never>?
    }

    private static let registrationLock = Mutex(false)
    private let stateMutex = Mutex(LoadState())

    public static func registerProtocol() {
        registrationLock.withLock { alreadyRegistered in
            if !alreadyRegistered {
                purgeStaleMapLibreDiskCacheIfBuildChanged()
            }
            URLProtocol.registerClass(NKMapTileURLProtocol.self)
            #if canImport(MapLibre)
            let sessionConfig = URLSessionConfiguration.default
            sessionConfig.urlCache = nil
            sessionConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
            var classes = sessionConfig.protocolClasses ?? []
            if !classes.contains(where: { $0 == NKMapTileURLProtocol.self }) {
                classes.insert(NKMapTileURLProtocol.self, at: 0)
            }
            sessionConfig.protocolClasses = classes
            MLNNetworkConfiguration.sharedManager.sessionConfiguration = sessionConfig
            #endif
            alreadyRegistered = true
        }
    }

    /// Bug #103 (v1.0.38): Removes stale MapLibre SQLite `cache.db*` ambient tile caches once on build upgrade
    /// (BEFORE `MLNMapView` opens SQLite) so old tile geometry from previous builds is never reused!
    private static func purgeStaleMapLibreDiskCacheIfBuildChanged() {
        let currentBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "40"
        let key = "nknav.map.lastPurgedTileCacheBuild"
        guard UserDefaults.standard.string(forKey: key) != currentBuild else { return }
        UserDefaults.standard.set(currentBuild, forKey: key)
        URLCache.shared.removeAllCachedResponses()

        let fm = FileManager.default
        let searchRoots = [
            fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
            fm.urls(for: .cachesDirectory, in: .userDomainMask).first
        ].compactMap { $0 }

        for root in searchRoots {
            guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { continue }
            for case let fileURL as URL in enumerator {
                let name = fileURL.lastPathComponent
                if name == "cache.db" || name == "cache.db-wal" || name == "cache.db-shm" {
                    try? fm.removeItem(at: fileURL)
                }
            }
        }
    }

    public override class func canInit(with request: URLRequest) -> Bool {
        guard let url = request.url else { return false }
        let scheme = url.scheme?.lowercased()
        let host = url.host?.lowercased()
        return scheme == "nkmap" || host == "nkmap.local"
    }

    public override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    public override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let path = url.path

        // Branch A: Glyph PBF request (`/glyphs/{fontstack}/{range}.pbf`)
        if path.contains("/glyphs/") {
            let glyphTask = Task(priority: .userInitiated) { [weak self] in
                let pbfData = await Self.resolveGlyphPbfData(for: url)
                self?.deliverResponse(url: url, data: pbfData, contentType: "application/x-protobuf", statusCode: 200, allowDiskCache: true)
            }
            storeOrCancel(glyphTask)
            return
        }

        // Branch B: Vector Tile MVT request (`/tiles/{z}/{x}/{y}.mvt`)
        guard let (z, x, y) = Self.parseSlippyTile(from: url) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let tileTask = Task(priority: .utility) { [weak self] in
            let mvtData = await NKMapEngine.shared.vectorTileMvtData(z: z, x: x, y: y)
            if mvtData.isEmpty {
                // Standard MapLibre / Mapbox HTTP 204 for empty ocean/rural tiles
                self?.deliverResponse(url: url, data: Data(), contentType: "application/vnd.mapbox-vector-tile", statusCode: 204, allowDiskCache: false)
            } else {
                self?.deliverResponse(url: url, data: mvtData, contentType: "application/vnd.mapbox-vector-tile", statusCode: 200, allowDiskCache: false)
            }
        }
        storeOrCancel(tileTask)
    }

    private func storeOrCancel(_ newTask: Task<Void, Never>) {
        stateMutex.withLock { state in
            if state.isStopped {
                newTask.cancel()
            } else {
                state.task = newTask
            }
        }
    }

    private func deliverResponse(url: URL, data: Data, contentType: String, statusCode: Int, allowDiskCache: Bool) {
        guard !Task.isCancelled else { return }
        let canDeliver = stateMutex.withLock { !$0.isStopped }
        guard canDeliver else { return }

        // Bug #103 (v1.0.38): Local offline MVT tiles are already served in <3ms from `NKMapEngine`'s
        // 24MB RAM LRU cache (`mvtTileCache`) with 15-minute traffic buckets; NEVER persist them into
        // MapLibre's SQLite `cache.db` (which previously served stale v1.0.35 smoothed tiles for 1 hour!).
        let headers: [String: String] = allowDiskCache
            ? [
                "Content-Type": contentType,
                "Content-Length": "\(data.count)",
                "Cache-Control": "max-age=86400"
            ]
            : [
                "Content-Type": contentType,
                "Content-Length": "\(data.count)",
                "Cache-Control": "no-store, no-cache, must-revalidate, max-age=0",
                "Pragma": "no-cache"
            ]
        if let response = HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: allowDiskCache ? .allowedInMemoryOnly : .notAllowed)
            if !data.isEmpty {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    public override func stopLoading() {
        let taskToCancel = stateMutex.withLock { state -> Task<Void, Never>? in
            state.isStopped = true
            let existing = state.task
            state.task = nil
            return existing
        }
        taskToCancel?.cancel()
    }

    /// Parses `/tiles/{z}/{x}/{y}.mvt` (takes the trailing 3 path components so both `nkmap://` and `https://nkmap.local/tiles/...` match!)
    private static func parseSlippyTile(from url: URL) -> (Int32, Int32, Int32)? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 3 else { return nil }
        let tail = Array(parts.suffix(3))
        guard let z = Int32(tail[0]),
              let x = Int32(tail[1]) else {
            return nil
        }
        let yStr = tail[2].replacingOccurrences(of: ".mvt", with: "")
        guard let y = Int32(yStr) else { return nil }
        return (z, x, y)
    }

    // MARK: - Offline-First Mapbox Glyph PBF Resolver

    private static func resolveGlyphPbfData(for url: URL) async -> Data {
        let rangeFile = url.lastPathComponent // e.g. "0-255.pbf"
        let rangeName = rangeFile.replacingOccurrences(of: ".pbf", with: "")
        let cacheDir = BackupManager.userDataDirectory.appendingPathComponent("GlyphCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let cachedFile = cacheDir.appendingPathComponent(rangeFile)

        if let cached = try? Data(contentsOf: cachedFile), !cached.isEmpty {
            return cached
        }

        // Fetch once for ASCII / Latin ranges (`0-255.pbf`) and cache permanently on disk;
        // CJK ideographs (`信義路五段`) are rendered locally on-device by iOS CoreText (`PingFang TC`)!
        if rangeName == "0-255" || rangeName == "256-511",
           let remoteURL = URL(string: "https://demotiles.maplibre.org/font/Noto%20Sans%20Regular/\(rangeFile)") {
            var req = URLRequest(url: remoteURL)
            req.timeoutInterval = 3.0
            if let (downloaded, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               !downloaded.isEmpty {
                try? downloaded.write(to: cachedFile, options: .atomic)
                return downloaded
            }
        }

        return makeMinimalValidGlyphsPbf(fontstack: "Noto Sans Regular", range: rangeName)
    }

    /// Synthesizes a 100% spec-compliant Mapbox `glyphs` Protobuf (`message glyphs { repeated fontstack stacks = 1; }`)
    /// so MapLibre NEVER aborts style/symbol loading even in 100% offline Airplane Mode!
    private static func makeMinimalValidGlyphsPbf(fontstack: String, range: String) -> Data {
        let nameBytes = Array(fontstack.utf8)
        let rangeBytes = Array(range.utf8)

        var stackPayload = Data()
        // fontstack.name (field 1, wire type 2)
        stackPayload.append(0x0A)
        stackPayload.append(UInt8(clamping: nameBytes.count))
        stackPayload.append(contentsOf: nameBytes)
        // fontstack.range (field 2, wire type 2)
        stackPayload.append(0x12)
        stackPayload.append(UInt8(clamping: rangeBytes.count))
        stackPayload.append(contentsOf: rangeBytes)

        var root = Data()
        // glyphs.stacks (field 1, wire type 2)
        root.append(0x0A)
        root.append(UInt8(clamping: stackPayload.count))
        root.append(stackPayload)
        return root
    }
}
