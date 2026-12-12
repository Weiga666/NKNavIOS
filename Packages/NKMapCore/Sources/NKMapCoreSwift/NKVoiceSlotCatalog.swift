import Foundation

/// Categories for the Custom Voice Pack Studio (`VoicePackKit`).
/// Default voice uses native zh-TW TTS for every slot; once the user records or imports an audio file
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
    public let title: String            // Short label shown in studio list
    public let teleprompterLine: String // Default zh-TW TTS script & recording teleprompter prompt
    public let fallbackVawFile: String? // Optional legacy alert chime reference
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
        .init(id: 300210, slotNumber: 1,  category: .turnAndLane, title: "前方 100 公尺",          teleprompterLine: "前方 100 公尺", fallbackVawFile: nil),
        .init(id: 300220, slotNumber: 2,  category: .turnAndLane, title: "前方 200 公尺",          teleprompterLine: "前方 200 公尺", fallbackVawFile: nil),
        .init(id: 300300, slotNumber: 3,  category: .turnAndLane, title: "前方 300 公尺",          teleprompterLine: "前方 300 公尺", fallbackVawFile: nil),
        .init(id: 300400, slotNumber: 4,  category: .turnAndLane, title: "前方 400 公尺",          teleprompterLine: "前方 400 公尺", fallbackVawFile: nil),
        .init(id: 300500, slotNumber: 5,  category: .turnAndLane, title: "前方 500 公尺",          teleprompterLine: "前方 500 公尺", fallbackVawFile: nil),
        .init(id: 300600, slotNumber: 6,  category: .turnAndLane, title: "前方 600 公尺",          teleprompterLine: "前方 600 公尺", fallbackVawFile: nil),
        .init(id: 301000, slotNumber: 7,  category: .turnAndLane, title: "前方 1 公里",            teleprompterLine: "前方 1 公里", fallbackVawFile: nil),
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

        // 2. 高架、匝道與圓環 (14 句)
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
        .init(id: 800403, slotNumber: 64, category: .speedAndCamera, title: "已通過區間測速終點",   teleprompterLine: "已通過區間測速終點", fallbackVawFile: nil),
        .init(id: 800404, slotNumber: 65, category: .speedAndCamera, title: "區間超速降速提醒前綴", teleprompterLine: "區間均速超速，接下來請降速至", fallbackVawFile: nil),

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

    /// Default zh-TW TTS text for any semantic slot ID (including extended distance/speed-limit codes).
    public static func defaultText(for slotID: UInt32) -> String {
        if let slot = slotMap[slotID] {
            return slot.teleprompterLine
        }
        switch slotID {
        case 300215: return "前方 150 公尺"
        case 300700: return "前方 700 公尺"
        case 300800: return "前方 800 公尺"
        case 300900: return "前方 900 公尺"
        case 301500: return "前方 1.5 公里"
        case 302000: return "前方 2 公里"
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

    public static func gsdFallbackCode(for slotID: UInt32) -> UInt32 {
        slotID
    }
}
