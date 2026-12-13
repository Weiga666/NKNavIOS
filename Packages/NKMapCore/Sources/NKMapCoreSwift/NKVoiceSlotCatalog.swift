import Foundation

/// Req #74 (v1.0.32): Independent Navigation Voice Language (configurable separately from UI language!).
public enum NKVoiceLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case traditionalChinese = "zh-TW"
    case english = "en-US"

    public var id: String { rawValue }

    public var bcp47Code: String { rawValue }

    public var nativeLabel: String {
        switch self {
        case .traditionalChinese: return "繁體中文"
        case .english: return "English"
        }
    }
}

/// Categories for the Custom Voice Pack Studio (`VoicePackKit`).
/// Default voice uses native zh-TW or en-US TTS for every slot; once the user records or imports an audio file
/// for a slot, `AudioPromptManager` seamlessly plays the custom clip instead of TTS for that slot.
public enum NKVoiceCategory: String, Sendable, CaseIterable, Codable {
    case turnAndLane = "轉彎與車道指引"
    case rampAndTunnel = "高架、匝道與圓環"
    case speedAndCamera = "測速與執法警示"
    case sessionStatus = "路線狀態與行程事件"
}

public struct NKVoiceSlot: Identifiable, Sendable, Codable, Hashable {
    public let id: UInt32               // Stable semantic slot ID (backwards-compatible with existing .nvpack)
    public let slotNumber: Int          // 1...N human-friendly index
    public let category: NKVoiceCategory
    public let title: String            // Short label shown in studio list (zh-TW)
    public let teleprompterLine: String // Default zh-TW TTS script & recording teleprompter prompt
    public let fallbackVawFile: String? // Optional legacy alert chime reference

    public func teleprompterLine(for language: NKVoiceLanguage) -> String {
        switch language {
        case .traditionalChinese:
            return teleprompterLine
        case .english:
            let en = NKVoiceSlotCatalog.defaultText(for: id, language: .english)
            return en.isEmpty ? teleprompterLine : en
        }
    }
}

/// Atomic voice token combining an optional customizable `slotID` with its canonical default TTS text.
public struct NKVoiceToken: Sendable, Equatable {
    public let slotID: UInt32?
    public let text: String
    /// When merging consecutive default-TTS tokens into one natural sentence, controls whether a pause comma follows.
    public let pauseAfter: Bool

    public init(slotID: UInt32? = nil, text: String, pauseAfter: Bool = false) {
        self.slotID = slotID
        self.text = text
        self.pauseAfter = pauseAfter
    }
}

public enum NKVoiceSlotCatalog {
    /// Complete finite customizable slot catalog covering the Navigation Voice Guidance State Machine (S1–S16),
    /// speed/section cameras, and session lifecycle events. All legacy slot IDs are preserved for `.nvpack` compatibility.
    public static let allSlots: [NKVoiceSlot] = [
        // 1. 轉彎與車道指引 (31 句)
        .init(id: 300210, slotNumber: 1,  category: .turnAndLane, title: "100 公尺後",             teleprompterLine: "100 公尺後", fallbackVawFile: nil),
        .init(id: 300220, slotNumber: 2,  category: .turnAndLane, title: "200 公尺後",             teleprompterLine: "200 公尺後", fallbackVawFile: nil),
        .init(id: 300300, slotNumber: 3,  category: .turnAndLane, title: "300 公尺後",             teleprompterLine: "300 公尺後", fallbackVawFile: nil),
        .init(id: 300400, slotNumber: 4,  category: .turnAndLane, title: "400 公尺後",             teleprompterLine: "400 公尺後", fallbackVawFile: nil),
        .init(id: 300500, slotNumber: 5,  category: .turnAndLane, title: "500 公尺後",             teleprompterLine: "500 公尺後", fallbackVawFile: nil),
        .init(id: 300600, slotNumber: 6,  category: .turnAndLane, title: "600 公尺後",             teleprompterLine: "600 公尺後", fallbackVawFile: nil),
        .init(id: 301000, slotNumber: 7,  category: .turnAndLane, title: "1 公里後",               teleprompterLine: "1 公里後", fallbackVawFile: nil),
        .init(id: 800111, slotNumber: 8,  category: .turnAndLane, title: "在紅綠燈（號誌前綴）",    teleprompterLine: "在紅綠燈", fallbackVawFile: nil),
        .init(id: 800112, slotNumber: 9,  category: .turnAndLane, title: "雙號誌預告前綴",          teleprompterLine: "過下個紅綠燈後，在第二個紅綠燈", fallbackVawFile: nil),
        .init(id: 800113, slotNumber: 10, category: .turnAndLane, title: "號誌後下個路口前綴",      teleprompterLine: "過紅綠燈後的下個路口", fallbackVawFile: nil),
        .init(id: 800114, slotNumber: 11, category: .turnAndLane, title: "前方路口（無號誌前綴）",  teleprompterLine: "前方路口", fallbackVawFile: nil),
        .init(id: 800115, slotNumber: 12, category: .turnAndLane, title: "前方（非路口前綴）",      teleprompterLine: "前方", fallbackVawFile: nil),
        .init(id: 800116, slotNumber: 13, category: .turnAndLane, title: "然後（連續動作連接詞）",  teleprompterLine: "然後", fallbackVawFile: nil),
        .init(id: 800117, slotNumber: 14, category: .turnAndLane, title: "繼續行駛（動作後前綴）",  teleprompterLine: "繼續行駛", fallbackVawFile: nil),
        .init(id: 900002, slotNumber: 15, category: .turnAndLane, title: "左轉",                   teleprompterLine: "左轉", fallbackVawFile: nil),
        .init(id: 900001, slotNumber: 16, category: .turnAndLane, title: "右轉",                   teleprompterLine: "右轉", fallbackVawFile: nil),
        .init(id: 900007, slotNumber: 17, category: .turnAndLane, title: "微左轉",                 teleprompterLine: "微左轉", fallbackVawFile: nil),
        .init(id: 900004, slotNumber: 18, category: .turnAndLane, title: "微右轉",                 teleprompterLine: "微右轉", fallbackVawFile: nil),
        .init(id: 900009, slotNumber: 19, category: .turnAndLane, title: "急左轉",                 teleprompterLine: "急左轉", fallbackVawFile: nil),
        .init(id: 900006, slotNumber: 20, category: .turnAndLane, title: "急右轉",                 teleprompterLine: "急右轉", fallbackVawFile: nil),
        .init(id: 400300, slotNumber: 21, category: .turnAndLane, title: "迴轉",                   teleprompterLine: "迴轉", fallbackVawFile: nil),
        .init(id: 900050, slotNumber: 22, category: .turnAndLane, title: "兩段式左轉",              teleprompterLine: "兩段式左轉", fallbackVawFile: nil),
        .init(id: 900003, slotNumber: 23, category: .turnAndLane, title: "繼續行駛",               teleprompterLine: "繼續行駛", fallbackVawFile: nil),
        .init(id: 400200, slotNumber: 24, category: .turnAndLane, title: "請行駛左側車道",          teleprompterLine: "請行駛左側車道", fallbackVawFile: nil),
        .init(id: 400100, slotNumber: 25, category: .turnAndLane, title: "請行駛右側車道",          teleprompterLine: "請行駛右側車道", fallbackVawFile: nil),
        .init(id: 800201, slotNumber: 26, category: .turnAndLane, title: "請行駛最左側車道",        teleprompterLine: "請行駛最左側車道", fallbackVawFile: nil),
        .init(id: 800202, slotNumber: 27, category: .turnAndLane, title: "請行駛左側兩車道",        teleprompterLine: "請行駛左側兩車道", fallbackVawFile: nil),
        .init(id: 800203, slotNumber: 28, category: .turnAndLane, title: "請行駛最右側車道",        teleprompterLine: "請行駛最右側車道", fallbackVawFile: nil),
        .init(id: 800204, slotNumber: 29, category: .turnAndLane, title: "請行駛右側兩車道",        teleprompterLine: "請行駛右側兩車道", fallbackVawFile: nil),
        .init(id: 800205, slotNumber: 30, category: .turnAndLane, title: "請行駛中間車道",          teleprompterLine: "請行駛中間車道", fallbackVawFile: nil),
        .init(id: 800206, slotNumber: 31, category: .turnAndLane, title: "請行駛中間兩車道",        teleprompterLine: "請行駛中間兩車道", fallbackVawFile: nil),

        // 2. 高架、匝道與圓環 (20 句)
        .init(id: 500101, slotNumber: 32, category: .rampAndTunnel, title: "進入高架道路",          teleprompterLine: "進入高架道路", fallbackVawFile: nil),
        .init(id: 500511, slotNumber: 33, category: .rampAndTunnel, title: "靠右上匝道",            teleprompterLine: "靠右上匝道", fallbackVawFile: nil),
        .init(id: 500522, slotNumber: 34, category: .rampAndTunnel, title: "靠左上匝道",            teleprompterLine: "靠左上匝道", fallbackVawFile: nil),
        .init(id: 500526, slotNumber: 35, category: .rampAndTunnel, title: "右轉上匝道",            teleprompterLine: "右轉上匝道", fallbackVawFile: nil),
        .init(id: 500525, slotNumber: 36, category: .rampAndTunnel, title: "左轉上匝道",            teleprompterLine: "左轉上匝道", fallbackVawFile: nil),
        .init(id: 500502, slotNumber: 37, category: .rampAndTunnel, title: "出匝道",                teleprompterLine: "靠右出匝道", fallbackVawFile: nil),
        .init(id: 500503, slotNumber: 38, category: .rampAndTunnel, title: "進入快速道路",          teleprompterLine: "進入快速道路", fallbackVawFile: nil),
        .init(id: 500501, slotNumber: 39, category: .rampAndTunnel, title: "進入高速公路",          teleprompterLine: "進入高速公路", fallbackVawFile: nil),
        .init(id: 500500, slotNumber: 40, category: .rampAndTunnel, title: "離開高速公路",          teleprompterLine: "離開高速公路", fallbackVawFile: nil),
        .init(id: 500540, slotNumber: 41, category: .rampAndTunnel, title: "離開快速道路",          teleprompterLine: "離開快速道路", fallbackVawFile: nil),
        .init(id: 500541, slotNumber: 42, category: .rampAndTunnel, title: "靠左離開快速道路",      teleprompterLine: "靠左離開快速道路", fallbackVawFile: nil),
        .init(id: 500542, slotNumber: 43, category: .rampAndTunnel, title: "靠右離開快速道路",      teleprompterLine: "靠右離開快速道路", fallbackVawFile: nil),
        .init(id: 400201, slotNumber: 44, category: .rampAndTunnel, title: "靠左行駛（岔路）",      teleprompterLine: "靠左行駛", fallbackVawFile: nil),
        .init(id: 400101, slotNumber: 45, category: .rampAndTunnel, title: "靠右行駛（岔路）",      teleprompterLine: "靠右行駛", fallbackVawFile: nil),
        .init(id: 500504, slotNumber: 46, category: .rampAndTunnel, title: "進入快車道",            teleprompterLine: "進入快車道", fallbackVawFile: nil),
        .init(id: 500505, slotNumber: 47, category: .rampAndTunnel, title: "進入慢車道",            teleprompterLine: "進入慢車道", fallbackVawFile: nil),
        .init(id: 500300, slotNumber: 48, category: .rampAndTunnel, title: "進入隧道",              teleprompterLine: "進入隧道", fallbackVawFile: nil),
        .init(id: 500201, slotNumber: 49, category: .rampAndTunnel, title: "進入地下道",            teleprompterLine: "進入地下道", fallbackVawFile: nil),
        .init(id: 200009, slotNumber: 50, category: .rampAndTunnel, title: "進入圓環",              teleprompterLine: "進入圓環", fallbackVawFile: nil),
        .init(id: 200010, slotNumber: 51, category: .rampAndTunnel, title: "請離開圓環",            teleprompterLine: "請離開圓環", fallbackVawFile: nil),

        // 3. 測速與執法警示 (14 句)
        .init(id: 700800, slotNumber: 52, category: .speedAndCamera, title: "固定測速照相",         teleprompterLine: "有固定測速照相", fallbackVawFile: "speedLimit.vaw"),
        .init(id: 700804, slotNumber: 53, category: .speedAndCamera, title: "區間測速",             teleprompterLine: "有區間測速", fallbackVawFile: "speedLimit.vaw"),
        .init(id: 700803, slotNumber: 54, category: .speedAndCamera, title: "闖紅燈兼測速照相",     teleprompterLine: "有闖紅燈兼測速照相", fallbackVawFile: nil),
        .init(id: 700805, slotNumber: 55, category: .speedAndCamera, title: "闖紅燈照相",           teleprompterLine: "有闖紅燈照相", fallbackVawFile: nil),
        .init(id: 700806, slotNumber: 56, category: .speedAndCamera, title: "科技執法",             teleprompterLine: "有科技執法", fallbackVawFile: nil),
        .init(id: 700801, slotNumber: 57, category: .speedAndCamera, title: "員警取締超速",         teleprompterLine: "常有員警取締超速", fallbackVawFile: nil),
        .init(id: 700050, slotNumber: 58, category: .speedAndCamera, title: "限速 50 公里",         teleprompterLine: "限速 50 公里", fallbackVawFile: nil),
        .init(id: 700060, slotNumber: 59, category: .speedAndCamera, title: "限速 60 公里",         teleprompterLine: "限速 60 公里", fallbackVawFile: nil),
        .init(id: 700080, slotNumber: 60, category: .speedAndCamera, title: "限速 80 公里",         teleprompterLine: "限速 80 公里", fallbackVawFile: nil),
        .init(id: 700006, slotNumber: 61, category: .speedAndCamera, title: "請放慢速度",           teleprompterLine: "請放慢速度", fallbackVawFile: "speedOver.vaw"),
        .init(id: 800401, slotNumber: 62, category: .speedAndCamera, title: "進入區間測速",         teleprompterLine: "進入區間測速", fallbackVawFile: nil),
        .init(id: 800402, slotNumber: 63, category: .speedAndCamera, title: "即將通過區間終點",     teleprompterLine: "前方即將通過區間測速終點", fallbackVawFile: nil),
        .init(id: 800403, slotNumber: 64, category: .speedAndCamera, title: "區間測速結束",         teleprompterLine: "區間測速結束", fallbackVawFile: nil),
        .init(id: 800404, slotNumber: 65, category: .speedAndCamera, title: "區間超速降速提醒前綴", teleprompterLine: "超速中，建議降速至", fallbackVawFile: nil),

        // 4. 路線狀態與行程事件 (10 句)
        .init(id: 700007, slotNumber: 66, category: .sessionStatus, title: "請小心駕駛",            teleprompterLine: "請小心駕駛", fallbackVawFile: nil),
        .init(id: 900013, slotNumber: 67, category: .sessionStatus, title: "偏離重新規劃",          teleprompterLine: "偏離行程，重新規劃路線", fallbackVawFile: nil),
        .init(id: 900018, slotNumber: 68, category: .sessionStatus, title: "已到達中途點",          teleprompterLine: "已到達中途點", fallbackVawFile: nil),
        .init(id: 800301, slotNumber: 69, category: .sessionStatus, title: "抵達目的地（動作詞）",  teleprompterLine: "抵達目的地", fallbackVawFile: nil),
        .init(id: 800302, slotNumber: 70, category: .sessionStatus, title: "目的地在左側",          teleprompterLine: "目的地就在您的左側", fallbackVawFile: nil),
        .init(id: 800303, slotNumber: 71, category: .sessionStatus, title: "目的地在右側",          teleprompterLine: "目的地就在您的右側", fallbackVawFile: nil),
        .init(id: 800304, slotNumber: 72, category: .sessionStatus, title: "目的地就在前方",        teleprompterLine: "目的地就在前方", fallbackVawFile: nil),
        .init(id: 900016, slotNumber: 73, category: .sessionStatus, title: "已抵達目的地",          teleprompterLine: "已抵達目的地", fallbackVawFile: nil),
        .init(id: 900070, slotNumber: 74, category: .sessionStatus, title: "導航模擬開始",          teleprompterLine: "導航模擬開始", fallbackVawFile: nil),
        .init(id: 900071, slotNumber: 75, category: .sessionStatus, title: "導航模擬結束",          teleprompterLine: "導航模擬結束", fallbackVawFile: nil)
    ]

    private static let slotMap: [UInt32: NKVoiceSlot] = Dictionary(uniqueKeysWithValues: allSlots.map { ($0.id, $0) })

    private static let englishTextMap: [UInt32: String] = [
        // Distances
        300210: "In 100 meters",
        300215: "In 150 meters",
        300220: "In 200 meters",
        300300: "In 300 meters",
        300400: "In 400 meters",
        300500: "In 500 meters",
        300600: "In 600 meters",
        300700: "In 700 meters",
        300800: "In 800 meters",
        300900: "In 900 meters",
        301000: "In 1 kilometer",
        301500: "In 1.5 kilometers",
        302000: "In 2 kilometers",
        // Prefixes & connectors
        800111: "at the traffic light",
        800112: "after the next traffic light, at the second light",
        800113: "at the next intersection after the traffic light",
        800114: "at the intersection ahead",
        800115: "ahead",
        800116: "then",
        800117: "Continue for",
        // Turns & lanes
        900002: "turn left",
        900001: "turn right",
        900007: "bear left",
        900004: "bear right",
        900009: "make a sharp left",
        900006: "make a sharp right",
        400300: "make a U-turn",
        900050: "make a two-stage left turn",
        900003: "continue straight",
        400200: "Use the left lane",
        400100: "Use the right lane",
        800201: "Use the leftmost lane",
        800202: "Use the left two lanes",
        800203: "Use the rightmost lane",
        800204: "Use the right two lanes",
        800205: "Use the middle lane",
        800206: "Use the middle two lanes",
        // Ramps, highways, tunnels, roundabouts
        500101: "enter the viaduct",
        500511: "keep right onto the ramp",
        500522: "keep left onto the ramp",
        500526: "turn right onto the ramp",
        500525: "turn left onto the ramp",
        500502: "take the exit on the right",
        500503: "enter the expressway",
        500501: "enter the freeway",
        500500: "exit the freeway",
        500518: "keep left to exit the freeway",
        500519: "keep right to exit the freeway",
        500529: "keep left to enter the expressway",
        500530: "keep right to enter the expressway",
        500533: "keep left to enter the freeway",
        500534: "keep right to enter the freeway",
        500540: "exit the expressway",
        500541: "keep left to exit the expressway",
        500542: "keep right to exit the expressway",
        400201: "keep left",
        400101: "keep right",
        500504: "enter the fast lane",
        500505: "enter the slow lane",
        500300: "enter the tunnel",
        500201: "enter the underpass",
        200009: "enter the roundabout",
        200010: "exit the roundabout",
        // Cameras & speed enforcement
        700800: "fixed speed camera ahead",
        700804: "average speed zone ahead",
        700803: "red light and speed camera ahead",
        700805: "red light camera ahead",
        700806: "automated enforcement camera ahead",
        700801: "mobile speed trap zone ahead",
        700010: "speed limit 15",
        700020: "speed limit 20",
        700030: "speed limit 30",
        700040: "speed limit 40",
        700050: "speed limit 50",
        700060: "speed limit 60",
        700070: "speed limit 70",
        700080: "speed limit 80",
        700090: "speed limit 90",
        700100: "speed limit 100",
        700110: "speed limit 110",
        700006: "please slow down",
        800401: "entering average speed zone",
        800402: "approaching end of average speed zone",
        800403: "average speed zone ended",
        800404: "overspeeding, slow down to",
        // Session events
        700007: "drive safely",
        900013: "off route, recalculating",
        900018: "waypoint reached",
        800301: "arrive at your destination",
        800302: "your destination is on the left",
        800303: "your destination is on the right",
        800304: "your destination is ahead",
        900016: "you have arrived at your destination",
        900039: "please turn on your headlights",
        900070: "simulation started",
        900071: "simulation ended"
    ]

    /// Default TTS text for any semantic slot ID in Traditional Chinese (`zh-TW`) or English (`en-US`).
    public static func defaultText(for slotID: UInt32, language: NKVoiceLanguage = .traditionalChinese) -> String {
        if language == .english {
            if let en = englishTextMap[slotID] {
                return en
            }
        }
        if let slot = slotMap[slotID] {
            return slot.teleprompterLine
        }
        switch slotID {
        case 300215: return "150 公尺後"
        case 300700: return "700 公尺後"
        case 300800: return "800 公尺後"
        case 300900: return "900 公尺後"
        case 301500: return "1.5 公里後"
        case 302000: return "2 公里後"
        case 500518: return "靠左離開高速公路"
        case 500519: return "靠右離開高速公路"
        case 500529: return "靠左進入快速道路"
        case 500530: return "靠右進入快速道路"
        case 500533: return "靠左進入高速公路"
        case 500534: return "靠右進入高速公路"
        case 700010: return "限速 15 公里"
        case 700020: return "限速 20 公里"
        case 700030: return "限速 30 公里"
        case 700040: return "限速 40 公里"
        case 700070: return "限速 70 公里"
        case 700090: return "限速 90 公里"
        case 700100: return "限速 100 公里"
        case 700110: return "限速 110 公里"
        case 900039: return "請開啟大燈"
        default: return ""
        }
    }

    /// Translates official Taiwan AI Tech Enforcement item labels decoded from `net.camera` into English.
    public static func translateTechEnforcementItem(_ zhItem: String, to language: NKVoiceLanguage) -> String {
        guard language == .english else { return zhItem }
        let trimmed = zhItem.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed {
        case "闖紅燈": return "running a red light"
        case "未依標誌標線號誌行駛": return "disobeying traffic signs or markings"
        case "車輛未禮讓行人": return "failure to yield to pedestrians"
        case "跨越雙白實線": return "crossing double solid white lines"
        case "轉彎未依規定": return "improper turning"
        case "機車未兩段式左轉": return "scooter two-stage left turn violation"
        case "佔用機車停等區": return "occupying scooter waiting box"
        case "未保持路口淨空": return "blocking the intersection"
        case "違規迴轉": return "illegal U-turn"
        case "噪音": return "vehicle noise enforcement"
        case "跨越雙黃線": return "crossing double yellow lines"
        case "跨越槽化線": return "crossing channelization markings"
        default: return "automated traffic enforcement"
        }
    }

    public static func gsdFallbackCode(for slotID: UInt32) -> UInt32 {
        slotID
    }
}
