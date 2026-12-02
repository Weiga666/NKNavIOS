import Foundation
import Synchronization
import NKMapCoreSwift

/// Custom in-memory URLProtocol serving `nkmap://tiles/{z}/{x}/{y}.mvt` directly from `NKMapEngine`
/// (`map.tidx`/`map.tzip` + `city.tidx`/`city.tzip`) to MapLibre Native Metal with ZERO disk conversion.
///
/// `@unchecked Sendable` Safety Invariants (`CONC-03` Hardened):
/// 1. **Mutable State**: `LoadState(isStopped: Bool, task: Task<Void, Never>?)`.
/// 2. **Synchronization**: Protected exclusively by `stateMutex: Mutex<LoadState>` (`Synchronization` framework, iOS 18+).
/// 3. **Lifecycle Guarantee**: `stopLoading()` atomically sets `isStopped = true` and cancels `task`; the tile
///    delivery path verifies `!isStopped` inside the lock before forwarding bytes to `URLProtocolClient`.
public final class NKMapTileURLProtocol: URLProtocol, @unchecked Sendable {
    private struct LoadState: Sendable {
        var isStopped: Bool = false
        var task: Task<Void, Never>?
    }

    private let stateMutex = Mutex(LoadState())

    public static func registerProtocol() {
        URLProtocol.registerClass(NKMapTileURLProtocol.self)
    }

    public override class func canInit(with request: URLRequest) -> Bool {
        request.url?.scheme?.lowercased() == "nkmap"
    }

    public override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    public override func startLoading() {
        guard let url = request.url,
              let (z, x, y) = Self.parseSlippyTile(from: url) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let newTask = Task(priority: .userInitiated) { [weak self] in
            let mvtData = await NKMapEngine.shared.vectorTileMvtData(z: z, x: x, y: y)
            guard let self, !Task.isCancelled else { return }

            let canDeliver = self.stateMutex.withLock { state in
                !state.isStopped
            }
            guard canDeliver else { return }

            let headers = [
                "Content-Type": "application/vnd.mapbox-vector-tile",
                "Content-Length": "\(mvtData.count)",
                "Cache-Control": "max-age=300"
            ]
            if let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) {
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowedInMemoryOnly)
                self.client?.urlProtocol(self, didLoad: mvtData)
                self.client?.urlProtocolDidFinishLoading(self)
            }
        }

        stateMutex.withLock { state in
            if state.isStopped {
                newTask.cancel()
            } else {
                state.task = newTask
            }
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

    /// Parses `nkmap://tiles/{z}/{x}/{y}.mvt`
    private static func parseSlippyTile(from url: URL) -> (Int32, Int32, Int32)? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 3,
              let z = Int32(parts[0]),
              let x = Int32(parts[1]) else {
            return nil
        }
        let yStr = parts[2].replacingOccurrences(of: ".mvt", with: "")
        guard let y = Int32(yStr) else { return nil }
        return (z, x, y)
    }
}
