import Foundation
import NKMapCoreSwift

/// Req #74 (v1.0.32): Independent App UI Display Language (configurable separately from Voice Language!).
public enum NKAppLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case traditionalChinese = "zh-Hant"
    case english = "en"

    public var id: String { rawValue }

    public var nativeLabel: String {
        switch self {
        case .traditionalChinese: return "繁體中文"
        case .english: return "English"
        }
    }
}

public extension ThemeManager {
    var isEnglishUI: Bool { appLanguage == .english }

    @inline(__always)
    func tr(_ zh: String, _ en: String) -> String {
        appLanguage == .english ? en : zh
    }
}

// MARK: - Domain Bilingual Formatters

public enum NKAppLocalizer {
    public static func laneLabel(_ raw: String, lang: NKAppLanguage) -> String {
        guard lang == .english else { return raw }
        switch raw {
        case "快車道": return "Fast Lane"
        case "慢車道": return "Slow Lane"
        case "快速道路": return "Expressway"
        case "高架道路": return "Viaduct"
        case "隧道": return "Tunnel"
        case "地下道": return "Underpass"
        case "平面道路": return "Surface"
        default: return raw
        }
    }

    public static func directionLabel(_ raw: String, lang: NKAppLanguage) -> String {
        guard lang == .english else { return raw }
        switch raw {
        case "北上", "北向": return "North"
        case "南下", "南向": return "South"
        case "東向", "東行": return "East"
        case "西向", "西行": return "West"
        default: return raw
        }
    }

    public static func laneGuidanceHint(laneCount: Int, mask: UInt8, lang: NKAppLanguage) -> String? {
        guard laneCount >= 2, mask != 0 else { return nil }
        let fullMask = UInt8((1 << min(laneCount, 8)) - 1)
        let active = mask & fullMask
        guard active != 0, active != fullMask else { return nil }

        let count = active.nonzeroBitCount
        let leftBit: UInt8 = 1
        let rightBit: UInt8 = UInt8(1 << (laneCount - 1))
        let hasLeft = (active & leftBit) != 0
        let hasRight = (active & rightBit) != 0

        if lang == .english {
            if hasLeft && !hasRight {
                if count == 1 { return laneCount >= 3 ? "Leftmost lane" : "Left lane" }
                if count == 2 { return "Left 2 lanes" }
                return "Left \(count) lanes"
            }
            if hasRight && !hasLeft {
                if count == 1 { return laneCount >= 3 ? "Rightmost lane" : "Right lane" }
                if count == 2 { return "Right 2 lanes" }
                return "Right \(count) lanes"
            }
            if !hasLeft && !hasRight {
                return count == 1 ? "Middle lane" : "Middle \(count) lanes"
            }
            return nil
        }

        if hasLeft && !hasRight {
            if count == 1 { return laneCount >= 3 ? "行駛最左側車道" : "行駛左側車道" }
            if count == 2 { return "行駛左側兩車道" }
            return "行駛左側 \(count) 車道"
        }
        if hasRight && !hasLeft {
            if count == 1 { return laneCount >= 3 ? "行駛最右側車道" : "行駛右側車道" }
            if count == 2 { return "行駛右側兩車道" }
            return "行駛右側 \(count) 車道"
        }
        if !hasLeft && !hasRight {
            return count == 1 ? "行駛中間車道" : "行駛中間 \(count) 車道"
        }
        return nil
    }

    public static func routeStrategyLabel(_ raw: String, lang: NKAppLanguage) -> String {
        guard lang == .english else { return raw }
        switch raw {
        case "最快推薦", "推薦路線": return "Fastest"
        case "少紅綠燈": return "Fewer Lights"
        case "避開收費", "避開國道": return "No Tolls"
        case "最短距離": return "Shortest"
        case "避開小巷": return "Main Roads"
        default: return raw
        }
    }

    public static func weatherCondition(_ raw: String, lang: NKAppLanguage) -> String {
        guard lang == .english else { return raw }
        switch raw {
        case "晴朗": return "Clear"
        case "晴時多雲": return "Partly Cloudy"
        case "陰天": return "Overcast"
        case "濃霧": return "Fog"
        case "毛毛雨": return "Drizzle"
        case "陣雨": return "Showers"
        case "豪大雨": return "Heavy Rain"
        case "雷陣雨": return "Thunderstorm"
        default: return "Cloudy"
        }
    }

    public static func techViolation(_ zh: String, lang: NKAppLanguage) -> String {
        guard lang == .english else { return zh }
        let en = NKVoiceSlotCatalog.translateTechEnforcementItem(zh, to: .english)
        guard let first = en.first else { return en }
        return first.uppercased() + en.dropFirst()
    }
}

public extension NKVehicleMode {
    func localizedName(_ lang: NKAppLanguage) -> String {
        guard lang == .english else { return displayName }
        switch self {
        case .car: return "Car"
        case .bigBike: return "Big Bike"
        case .scooter: return "Scooter"
        }
    }
}

public extension NKThemePreset {
    func localizedName(_ lang: NKAppLanguage) -> String {
        guard lang == .english else { return rawValue }
        switch self {
        case .glacierWhite: return "Glacier White"
        case .obsidianDark: return "Obsidian Dark"
        case .auroraCyan: return "Aurora Cyan"
        case .racingOrange: return "Racing Orange"
        case .cyberViolet: return "Cyber Violet"
        case .custom: return "Custom Palette"
        }
    }
}

public extension NKPerformanceMode {
    func localizedName(_ lang: NKAppLanguage) -> String {
        guard lang == .english else { return rawValue }
        switch self {
        case .powerSaver: return "Power Saver"
        case .balanced: return "Balanced"
        case .highRefresh: return "High FPS"
        }
    }
}

public extension NKNavigationMusicMixMode {
    func localizedName(_ lang: NKAppLanguage) -> String {
        guard lang == .english else { return rawValue }
        switch self {
        case .duckMusic: return "Duck Music"
        case .mixWithMusic: return "Mix with Music"
        case .pauseSpokenAudio: return "Pause Spoken Audio"
        }
    }

    func localizedDescription(_ lang: NKAppLanguage) -> String {
        guard lang == .english else { return descriptionText }
        switch self {
        case .duckMusic:
            return "Temporarily lowers background music during voice prompts, then restores automatically (default)."
        case .mixWithMusic:
            return "Keeps music volume steady without ducking during prompts."
        case .pauseSpokenAudio:
            return "Pauses podcasts or audiobooks while speaking prompts; music continues playing."
        }
    }
}

public extension NKVoiceCategory {
    func localizedName(_ lang: NKAppLanguage) -> String {
        guard lang == .english else { return rawValue }
        switch self {
        case .turnAndLane: return "Turns & Lanes"
        case .rampAndTunnel: return "Ramps & Roundabouts"
        case .speedAndCamera: return "Cameras & Speed"
        case .sessionStatus: return "Route & Session"
        }
    }
}

public extension NKRoadLayerLock {
    func localizedBadge(_ lang: NKAppLanguage) -> String {
        guard lang == .english else { return displayBadge }
        switch self {
        case .automatic: return "Auto"
        case .elevatedOnly: return "Elevated Lock"
        case .surfaceOnly: return "Surface Lock"
        case .fastLaneOnly: return "Fast Lane Lock"
        case .slowLaneOnly: return "Slow Lane Lock"
        }
    }
}

public extension NKSpeedCameraAlert {
    func localizedCategoryLabel(_ lang: NKAppLanguage) -> String {
        guard lang == .english else { return categoryLabel }
        switch category {
        case 2: return camType == 5 ? "Zone End" : "Avg Speed"
        case 3: return "Red Light + Speed"
        case 7: return "Red Light Cam"
        case 6:
            if techItemCount == 1 && !techItemsText.isEmpty {
                return NKAppLocalizer.techViolation(techItemsText, lang: .english)
            }
            return techItemCount >= 2 ? "Multi Tech Cam" : "AI Enforcement"
        case 1: return "Mobile Trap"
        default: return speedLimitKmh > 0 ? "Speed Camera" : "AI Enforcement"
        }
    }
}

public extension NKEnforcementDetailItem {
    func localizedTitle(_ lang: NKAppLanguage) -> String {
        guard lang == .english else { return title }
        switch category {
        case 2: return camType == 5 ? "Average Speed Zone End" : "Average Speed Zone"
        case 3: return "Red Light & Speed Camera"
        case 7: return "Red Light Camera"
        case 6:
            if techItemCount == 1 && !techItemsText.isEmpty {
                return "AI Enforcement: \(NKAppLocalizer.techViolation(techItemsText, lang: .english))"
            }
            return techItemCount >= 2 ? "Multi-Violation AI Enforcement" : "AI Automated Enforcement"
        case 1: return "Frequent Mobile Speed Trap"
        default: return speedLimitKmh > 0 ? "Fixed Speed Camera" : "AI Automated Enforcement"
        }
    }

    func localizedDescription(_ lang: NKAppLanguage) -> String {
        guard lang == .english else { return descriptionText }
        switch category {
        case 2:
            if zoneLengthMeters > 0 {
                return "Measures average speed across a \(zoneLengthMeters) m corridor. Keep average speed within the posted limit."
            }
            return "Average speed enforcement corridor. Maintain steady speed within the posted limit."
        case 3:
            return "Monitors both red-light running and overspeeding at this intersection."
        case 7:
            return "Monitors red-light violations and stop-line crossings at this intersection."
        case 6:
            if !techItemsList.isEmpty {
                let translated = techItemsList.map { NKAppLocalizer.techViolation($0, lang: .english) }.joined(separator: ", ")
                return "AI camera actively enforces: \(translated)."
            }
            return "Automated AI enforcement camera monitoring traffic violations."
        case 1:
            return "Frequent mobile police speed enforcement zone. Watch your speed."
        default:
            return speedLimitKmh > 0
                ? "Fixed speed enforcement camera with a posted speed limit of \(speedLimitKmh) km/h."
                : "Automated traffic enforcement monitoring point."
        }
    }
}
