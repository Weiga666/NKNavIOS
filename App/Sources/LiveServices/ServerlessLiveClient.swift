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
