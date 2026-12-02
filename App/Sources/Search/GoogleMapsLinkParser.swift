import Foundation
import CoreLocation
import NKMapCoreSwift

public struct NKResolvedSharedDestination: Sendable, Equatable {
    public let title: String
    public let coordinate: CLLocationCoordinate2D

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.title == rhs.title &&
        Swift.abs(lhs.coordinate.latitude - rhs.coordinate.latitude) < 1e-6 &&
        Swift.abs(lhs.coordinate.longitude - rhs.coordinate.longitude) < 1e-6
    }
}

/// Resolves Google Maps App share links (`https://maps.app.goo.gl/...`), LINE forwarded location messages,
/// full Google Maps URLs (`!3d25.033964!4d121.564468` / `@25.033964,121.564468`), and `nknav://` deep links.
public enum GoogleMapsLinkParser {

    public static func containsGoogleMapsLink(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("maps.app.goo.gl") ||
               lower.contains("goo.gl/maps") ||
               lower.contains("google.com/maps") ||
               lower.contains("maps.google.")
    }

    public static func resolveSharedInput(_ rawTextOrURL: String) async -> NKResolvedSharedDestination? {
        // 1. Direct nknav:// deep link
        if let url = URL(string: rawTextOrURL.trimmingCharacters(in: .whitespacesAndNewlines)),
           url.scheme?.lowercased() == "nknav" {
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let items = comps?.queryItems ?? []
            if let latStr = items.first(where: { $0.name == "lat" })?.value,
               let lonStr = items.first(where: { $0.name == "lon" })?.value,
               let lat = Double(latStr), let lon = Double(lonStr) {
                let name = items.first(where: { $0.name == "name" })?.value ?? "分享目的地"
                return NKResolvedSharedDestination(
                    title: name,
                    coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon)
                )
            }
            if let nested = items.first(where: { $0.name == "text" || $0.name == "url" })?.value {
                return await resolveSharedInput(nested)
            }
        }

        // 2. Extract first HTTP(S) URL if embedded inside a multi-line LINE / Google Maps share message
        var targetString = rawTextOrURL
        if let firstURL = extractFirstWebURL(from: rawTextOrURL) {
            if let expanded = await followShortLinkRedirect(firstURL) {
                targetString = expanded.absoluteString
            } else {
                targetString = firstURL.absoluteString
            }
        }

        let titleHint = extractPlaceName(from: targetString) ?? extractLeadingTitleLine(from: rawTextOrURL) ?? "Google 地圖選點"

        // 3. Priority 1: Exact POI pin coordinates `!3d<lat>!4d<lon>` (more accurate than viewport `@lat,lon`)
        if let pin = matchLatLon(pattern: #"!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)"#, in: targetString) {
            return NKResolvedSharedDestination(title: titleHint, coordinate: pin)
        }

        // 4. Priority 2: Query `?q=<lat>,<lon>` or `query=<lat>,<lon>` or `@<lat>,<lon>`
        if let qCoord = matchLatLon(pattern: #"(?:q=|query=|@)(-?\d+\.\d+),\s*(-?\d+\.\d+)"#, in: targetString) {
            return NKResolvedSharedDestination(title: titleHint, coordinate: qCoord)
        }

        // 5. Fallback: Offline Taiwan Doorplate / POI match using extracted place name
        if titleHint != "Google 地圖選點" {
            let addrs = await NKMapEngine.shared.searchAddress(titleHint, limit: 1)
            if let first = addrs.first {
                return NKResolvedSharedDestination(title: first.fullAddress, coordinate: first.coordinate)
            }
            let pois = await NKMapEngine.shared.searchPoi(
                keyword: titleHint,
                near: CLLocationCoordinate2D(latitude: 25.033964, longitude: 121.564468),
                radiusMeters: 250_000,
                limit: 1
            )
            if let firstPoi = pois.first {
                return NKResolvedSharedDestination(title: firstPoi.name, coordinate: firstPoi.coordinate)
            }
        }
        return nil
    }

    // MARK: - Helpers

    private static func extractFirstWebURL(from text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let ns = text as NSString
        let matches = detector.matches(in: text, range: NSRange(location: 0, length: ns.length))
        return matches.compactMap(\.url).first { $0.scheme?.hasPrefix("http") == true }
    }

    private static func followShortLinkRedirect(_ url: URL) async -> URL? {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 6.0
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            return response.url
        } catch {
            return nil
        }
    }

    private static func matchLatLon(pattern: String, in text: String) -> CLLocationCoordinate2D? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 3,
              let lat = Double(ns.substring(with: m.range(at: 1))),
              let lon = Double(ns.substring(with: m.range(at: 2))),
              Swift.abs(lat) <= 90.0, Swift.abs(lon) <= 180.0 else {
            return nil
        }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    private static func extractPlaceName(from urlString: String) -> String? {
        // Matches `/maps/place/<EncodedName>/`
        if let regex = try? NSRegularExpression(pattern: #"/maps/place/([^/?@]+)"#) {
            let ns = urlString as NSString
            if let m = regex.firstMatch(in: urlString, range: NSRange(location: 0, length: ns.length)),
               m.numberOfRanges >= 2 {
                let raw = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: "+", with: " ")
                if let decoded = raw.removingPercentEncoding, !decoded.isEmpty {
                    return decoded
                }
            }
        }
        return nil
    }

    private static func extractLeadingTitleLine(from rawText: String) -> String? {
        let lines = rawText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.lowercased().hasPrefix("http") }
        return lines.first
    }
}
