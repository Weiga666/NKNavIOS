import Foundation
import CoreLocation

public struct NKDestinationWeatherSummary: Sendable, Equatable {
    public let arrivalDate: Date
    public let temperatureCelsius: Double
    public let precipitationProbabilityPercent: Int
    public let windSpeedKmh: Double
    public let weatherCode: Int
    public let conditionText: String
    public let sfSymbolName: String
}

/// Serverless, zero-entitlement live data client (100% Free Personal Apple ID compatible — NO Apple WeatherKit!):
/// 1. Keyless **Open-Meteo API** aligned to exact **Destination ETA (`arrivalTime`)** for temperature, rain %, and wind!
/// 2. Optional user-supplied Taiwan **CWA (`中央氣象署`)** Open Data key & **MOTC TDX** traffic credentials.
public struct ServerlessLiveClient: Sendable {
    public init() {}

    public func fetchEtaWeather(
        at destination: CLLocationCoordinate2D,
        arrivalTime: Date
    ) async -> NKDestinationWeatherSummary? {
        let urlString = String(
            format: "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&hourly=temperature_2m,precipitation_probability,weather_code,wind_speed_10m&timezone=GMT",
            destination.latitude,
            destination.longitude
        )
        guard let url = URL(string: urlString) else { return nil }

        var req = URLRequest(url: url)
        req.timeoutInterval = 6.0

        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            let decoded = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
            return Self.matchClosestHour(in: decoded.hourly, targetDate: arrivalTime)
        } catch {
            return nil
        }
    }

    private struct OpenMeteoResponse: Decodable {
        struct Hourly: Decodable {
            let time: [String]
            let temperature_2m: [Double]
            let precipitation_probability: [Int]?
            let weather_code: [Int]
            let wind_speed_10m: [Double]
        }
        let hourly: Hourly
    }

    private static func matchClosestHour(in hourly: OpenMeteoResponse.Hourly, targetDate: Date) -> NKDestinationWeatherSummary? {
        guard !hourly.time.isEmpty else { return nil }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd'T'HH:mm"
        df.timeZone = TimeZone(secondsFromGMT: 0)

        var bestIdx = 0
        var bestDiff = Double.greatestFiniteMagnitude
        for (i, tStr) in hourly.time.enumerated() {
            if let dt = df.date(from: tStr) {
                let diff = Swift.abs(dt.timeIntervalSince(targetDate))
                if diff < bestDiff {
                    bestDiff = diff
                    bestIdx = i
                }
            }
        }

        let temp = bestIdx < hourly.temperature_2m.count ? hourly.temperature_2m[bestIdx] : 25.0
        let rain = (hourly.precipitation_probability != nil && bestIdx < hourly.precipitation_probability!.count)
            ? hourly.precipitation_probability![bestIdx] : 0
        let wcode = bestIdx < hourly.weather_code.count ? hourly.weather_code[bestIdx] : 0
        let wind = bestIdx < hourly.wind_speed_10m.count ? hourly.wind_speed_10m[bestIdx] : 0.0
        let (label, symbol) = decodeWmoWeatherCode(wcode)

        return NKDestinationWeatherSummary(
            arrivalDate: targetDate,
            temperatureCelsius: temp,
            precipitationProbabilityPercent: rain,
            windSpeedKmh: wind,
            weatherCode: wcode,
            conditionText: label,
            sfSymbolName: symbol
        )
    }

    private static func decodeWmoWeatherCode(_ code: Int) -> (String, String) {
        switch code {
        case 0: return ("晴朗", "sun.max.fill")
        case 1, 2: return ("晴時多雲", "cloud.sun.fill")
        case 3: return ("陰天", "cloud.fill")
        case 45, 48: return ("濃霧", "cloud.fog.fill")
        case 51, 53, 55: return ("毛毛雨", "cloud.drizzle.fill")
        case 61, 63, 80, 81: return ("陣雨", "cloud.rain.fill")
        case 65, 82: return ("豪大雨", "cloud.heavyrain.fill")
        case 95, 96, 99: return ("雷陣雨", "cloud.bolt.rain.fill")
        default: return ("多雲", "cloud.fill")
        }
    }
}

// MARK: - Bug #99 (v1.0.31): Live Taiwan Freeway / Expressway CCTV Open-Data Catalog (TISVCLOUD CCTV.xml)

public struct NKLiveCctvStation: Identifiable, Sendable, Equatable {
    public let id: String
    public let roadName: String
    public let locationMile: String
    public let roadDirection: String
    public let descriptionText: String
    public let streamURL: URL
    public let latitude: Double
    public let longitude: Double
    public let distanceMeters: Double

    public var displayTitle: String {
        let base = [roadName, locationMile].filter { !$0.isEmpty }.joined(separator: " ")
        if !descriptionText.isEmpty {
            return base.isEmpty ? descriptionText : "\(base) • \(descriptionText)"
        }
        return base.isEmpty ? id : base
    }
}

/// Fetches & caches Taiwan Freeway Bureau's live official CCTV open data (`tisvcloud.freeway.gov.tw/history/motc20/CCTV.xml`,
/// ~1,900+ live MJPEG cameras) so users get instant, working live video streams instead of 404 web pages!
public actor LiveFreewayCctvCatalog {
    public static let shared = LiveFreewayCctvCatalog()

    private struct RawEntry: Sendable {
        let id: String
        let roadName: String
        let locationMile: String
        let roadDirection: String
        let descriptionText: String
        let streamURL: URL
        let latitude: Double
        let longitude: Double
    }

    private var cachedEntries: [RawEntry] = []
    private var lastFetchDate: Date?

    public func nearbyStations(
        near center: CLLocationCoordinate2D,
        radiusMeters: Double = 25_000,
        limit: Int = 35
    ) async throws -> [NKLiveCctvStation] {
        let entries = try await loadCatalogIfNeeded()
        let cosLat = cos(center.latitude * .pi / 180.0)
        var scored: [(RawEntry, Double)] = []
        scored.reserveCapacity(entries.count)
        for e in entries {
            let dx = (e.longitude - center.longitude) * 111_320.0 * cosLat
            let dy = (e.latitude - center.latitude) * 111_132.0
            let dist = hypot(dx, dy)
            scored.append((e, dist))
        }
        scored.sort { $0.1 < $1.1 }

        let withinRadius = scored.filter { $0.1 <= radiusMeters }
        let picked = (withinRadius.count >= 5 ? withinRadius : Array(scored.prefix(limit))).prefix(limit)
        return picked.map { (e, d) in
            NKLiveCctvStation(
                id: e.id,
                roadName: e.roadName,
                locationMile: e.locationMile,
                roadDirection: e.roadDirection,
                descriptionText: e.descriptionText,
                streamURL: e.streamURL,
                latitude: e.latitude,
                longitude: e.longitude,
                distanceMeters: d
            )
        }
    }

    public func invalidateCache() {
        cachedEntries = []
        lastFetchDate = nil
    }

    private func loadCatalogIfNeeded() async throws -> [RawEntry] {
        if !cachedEntries.isEmpty,
           let last = lastFetchDate,
           Date().timeIntervalSince(last) < 6 * 3600 {
            return cachedEntries
        }
        guard let url = URL(string: "https://tisvcloud.freeway.gov.tw/history/motc20/CCTV.xml") else {
            return []
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12.0
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw NSError(domain: "NKCctv", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "高公局 CCTV 清單回應錯誤 (\(http.statusCode))"])
        }
        let parsed = Self.parseCctvXML(data: data)
        if !parsed.isEmpty {
            cachedEntries = parsed
            lastFetchDate = Date()
        }
        return parsed
    }

    private static func parseCctvXML(data: Data) -> [RawEntry] {
        final class ParserDelegate: NSObject, XMLParserDelegate {
            var results: [RawEntry] = []
            private var inCCTV = false
            private var currentElement = ""
            private var buffer = ""
            private var id = ""
            private var roadName = ""
            private var locationMile = ""
            private var roadDirection = ""
            private var desc = ""
            private var secStart = ""
            private var secEnd = ""
            private var streamURLStr = ""
            private var latStr = ""
            private var lonStr = ""

            func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
                currentElement = elementName
                buffer = ""
                if elementName == "CCTV" {
                    inCCTV = true
                    id = ""; roadName = ""; locationMile = ""; roadDirection = ""
                    desc = ""; secStart = ""; secEnd = ""; streamURLStr = ""; latStr = ""; lonStr = ""
                }
            }

            func parser(_ parser: XMLParser, foundCharacters string: String) {
                if inCCTV { buffer.append(string) }
            }

            func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
                guard inCCTV else { return }
                let val = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                switch elementName {
                case "CCTVID": id = val
                case "RoadName": roadName = val
                case "LocationMile": locationMile = val
                case "RoadDirection": roadDirection = val
                case "SurveillanceDescription": desc = val
                case "Start": secStart = val
                case "End": secEnd = val
                case "VideoStreamURL": streamURLStr = val
                case "PositionLat": latStr = val
                case "PositionLon": lonStr = val
                case "CCTV":
                    inCCTV = false
                    var cleanedURLStr = streamURLStr
                    if cleanedURLStr.hasPrefix("http://") {
                        cleanedURLStr = "https://" + cleanedURLStr.dropFirst("http://".count)
                    }
                    if let lat = Double(latStr), let lon = Double(lonStr),
                       lat > 20.0 && lat < 27.0 && lon > 118.0 && lon < 124.0,
                       let u = URL(string: cleanedURLStr) {
                        let sectionLabel: String = {
                            if !desc.isEmpty { return desc }
                            if !secStart.isEmpty && !secEnd.isEmpty { return "\(secStart)→\(secEnd)" }
                            return secStart.isEmpty ? secEnd : secStart
                        }()
                        results.append(RawEntry(
                            id: id.isEmpty ? cleanedURLStr : id,
                            roadName: roadName,
                            locationMile: locationMile,
                            roadDirection: roadDirection,
                            descriptionText: sectionLabel,
                            streamURL: u,
                            latitude: lat,
                            longitude: lon
                        ))
                    }
                default: break
                }
                buffer = ""
            }
        }

        let delegate = ParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.results
    }
}
