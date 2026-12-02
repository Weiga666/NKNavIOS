import Foundation

/// Categories for the 40-slot 1-to-1 Custom Voice Pack Studio (`VoicePackKit`).
/// Mapped directly to verified semantic IDs inside `MAP/SND/SOUND.GSD` (108-clip default voice bank).
public enum NKVoiceCategory: String, Sendable, CaseIterable, Codable {
    case turnAndLane = "轉彎與車道指引"
    case rampAndTunnel = "高架、匝道與圓環"
    case speedAndCamera = "測速與執法警示"
    case sessionStatus = "路線狀態與行程事件"
}

public struct NKVoiceSlot: Identifiable, Sendable, Codable, Hashable {
    public let id: UInt32              // Exact semantic_code in SOUND.GSD (or auxiliary .vaw ID)
    public let slotNumber: Int         // 1...40 human-friendly index
    public let category: NKVoiceCategory
    public let title: String           // Short label shown in studio list
    public let teleprompterLine: String// Standard script shown during recording
    public let fallbackVawFile: String?// Optional .vaw alert chime in MAP/SND/
}

public enum NKVoiceSlotCatalog {
    /// Complete 40-slot 1-to-1 replacement catalog backed by `SOUND.GSD` fallback clips.
    public static let allSlots: [NKVoiceSlot] = [
        // 1. 轉彎與車道指引 (16 句)
        .init(id: 300100_01, slotNumber: 1,  category: .turnAndLane, title: "前方 100 公尺", teleprompterLine: "前方一百公尺", fallbackVawFile: nil),
        .init(id: 300220,    slotNumber: 2,  category: .turnAndLane, title: "前方 200 公尺", teleprompterLine: "前方兩百公尺", fallbackVawFile: nil),
        .init(id: 300300,    slotNumber: 3,  category: .turnAndLane, title: "前方 300 公尺", teleprompterLine: "前方三百公尺", fallbackVawFile: nil),
        .init(id: 300500,    slotNumber: 4,  category: .turnAndLane, title: "前方 500 公尺", teleprompterLine: "前方五百公尺", fallbackVawFile: nil),
        .init(id: 301000,    slotNumber: 5,  category: .turnAndLane, title: "前方 1 公里",   teleprompterLine: "前方一公里", fallbackVawFile: nil),
        .init(id: 500501,    slotNumber: 6,  category: .turnAndLane, title: "請左轉",       teleprompterLine: "請左轉", fallbackVawFile: nil),
        .init(id: 500502,    slotNumber: 7,  category: .turnAndLane, title: "請右轉",       teleprompterLine: "請右轉", fallbackVawFile: nil),
        .init(id: 500503,    slotNumber: 8,  category: .turnAndLane, title: "微靠左行駛",   teleprompterLine: "請微靠左行駛", fallbackVawFile: nil),
        .init(id: 500504,    slotNumber: 9,  category: .turnAndLane, title: "微靠右行駛",   teleprompterLine: "請微靠右行駛", fallbackVawFile: nil),
        .init(id: 500505,    slotNumber: 10, category: .turnAndLane, title: "左後轉彎",     teleprompterLine: "請向左後方轉彎", fallbackVawFile: nil),
        .init(id: 500506,    slotNumber: 11, category: .turnAndLane, title: "右後轉彎",     teleprompterLine: "請向右後方轉彎", fallbackVawFile: nil),
        .init(id: 500509,    slotNumber: 12, category: .turnAndLane, title: "前方迴轉",     teleprompterLine: "請於前方路口迴轉", fallbackVawFile: nil),
        .init(id: 500500,    slotNumber: 13, category: .turnAndLane, title: "繼續直行",     teleprompterLine: "請保持直行", fallbackVawFile: nil),
        .init(id: 500513,    slotNumber: 14, category: .turnAndLane, title: "請走左側車道", teleprompterLine: "請靠左側車道行駛", fallbackVawFile: nil),
        .init(id: 500514,    slotNumber: 15, category: .turnAndLane, title: "請走右側車道", teleprompterLine: "請靠右側車道行駛", fallbackVawFile: nil),
        .init(id: 500528,    slotNumber: 16, category: .turnAndLane, title: "機車兩段式左轉", teleprompterLine: "前方路口請依規定兩段式左轉", fallbackVawFile: nil),

        // 2. 高架、匝道與圓環 (8 句)
        .init(id: 500519,    slotNumber: 17, category: .rampAndTunnel, title: "準備上高架橋", teleprompterLine: "前方準備行駛高架道路", fallbackVawFile: nil),
        .init(id: 500520,    slotNumber: 18, category: .rampAndTunnel, title: "靠右進入匝道", teleprompterLine: "請靠右進入交流道匝道", fallbackVawFile: nil),
        .init(id: 500521,    slotNumber: 19, category: .rampAndTunnel, title: "靠左進入匝道", teleprompterLine: "請靠左進入匝道", fallbackVawFile: nil),
        .init(id: 500522,    slotNumber: 20, category: .rampAndTunnel, title: "下高架走平面", teleprompterLine: "前方離開高架橋，請走平面道路", fallbackVawFile: nil),
        .init(id: 500524,    slotNumber: 21, category: .rampAndTunnel, title: "高架旁平面側道", teleprompterLine: "請勿上高架橋，保持平面側道行駛", fallbackVawFile: nil),
        .init(id: 500530,    slotNumber: 22, category: .rampAndTunnel, title: "進入隧道開頭燈", teleprompterLine: "即將進入隧道，請開啟頭燈並注意車速", fallbackVawFile: nil),
        .init(id: 500531,    slotNumber: 23, category: .rampAndTunnel, title: "進入地下道",   teleprompterLine: "前方進入車行地下道", fallbackVawFile: nil),
        .init(id: 500534,    slotNumber: 24, category: .rampAndTunnel, title: "駛出圓環",     teleprompterLine: "請準備駛出圓環", fallbackVawFile: nil),

        // 3. 測速與執法警示 (8 句)
        .init(id: 700006,    slotNumber: 25, category: .speedAndCamera, title: "前方測速照相", teleprompterLine: "注意，前方有固定測速照相", fallbackVawFile: "speedLimit.vaw"),
        .init(id: 700800,    slotNumber: 26, category: .speedAndCamera, title: "區間測速起點", teleprompterLine: "進入區間測速起點，請穩定控制平均車速", fallbackVawFile: "speedLimit.vaw"),
        .init(id: 700801,    slotNumber: 27, category: .speedAndCamera, title: "區間測速終點", teleprompterLine: "已通過區間測速終點", fallbackVawFile: nil),
        .init(id: 700802,    slotNumber: 28, category: .speedAndCamera, title: "路口科技執法", teleprompterLine: "前方為路口科技執法路段，請勿違規跨越車道", fallbackVawFile: nil),
        .init(id: 700050,    slotNumber: 29, category: .speedAndCamera, title: "速限 50 公里", teleprompterLine: "本路段限速五十公里", fallbackVawFile: nil),
        .init(id: 700060,    slotNumber: 30, category: .speedAndCamera, title: "速限 60 公里", teleprompterLine: "本路段限速六十公里", fallbackVawFile: nil),
        .init(id: 700080,    slotNumber: 31, category: .speedAndCamera, title: "速限 80 公里", teleprompterLine: "本路段限速八十公里", fallbackVawFile: nil),
        .init(id: 700999,    slotNumber: 32, category: .speedAndCamera, title: "超速減速提醒", teleprompterLine: "您已超速，請減速慢行", fallbackVawFile: "speedOver.vaw"),

        // 4. 路線狀態與行程事件 (8 句)
        .init(id: 900001,    slotNumber: 33, category: .sessionStatus, title: "開始導航",     teleprompterLine: "導航開始，祝您一路行車平安", fallbackVawFile: nil),
        .init(id: 900006,    slotNumber: 34, category: .sessionStatus, title: "偏航重新規劃", teleprompterLine: "已偏離路線，正在為您重新規劃", fallbackVawFile: nil),
        .init(id: 900013,    slotNumber: 35, category: .sessionStatus, title: "即將抵達途經點", teleprompterLine: "即將抵達途經點", fallbackVawFile: nil),
        .init(id: 900016,    slotNumber: 36, category: .sessionStatus, title: "抵達目的地",   teleprompterLine: "即將抵達目的地，導航結束", fallbackVawFile: nil),
        .init(id: 900039,    slotNumber: 37, category: .sessionStatus, title: "GPS 訊號微弱", teleprompterLine: "目前衛星訊號微弱，已切換慣性推算", fallbackVawFile: nil),
        .init(id: 900050,    slotNumber: 38, category: .sessionStatus, title: "開啟巡航測速", teleprompterLine: "已啟動純巡航測速守護模式", fallbackVawFile: nil),
        .init(id: 900073,    slotNumber: 39, category: .sessionStatus, title: "已切換高架/平面", teleprompterLine: "已為您切換高架與平面路線", fallbackVawFile: nil),
        .init(id: 900100,    slotNumber: 40, category: .sessionStatus, title: "目的地降雨提醒", teleprompterLine: "提醒您，預計抵達時目的地降雨機率較高，請備妥雨具", fallbackVawFile: nil)
    ]

    /// Maps normalized slot ID to actual `SOUND.GSD` semantic code (handles `300100_01` -> `300210`).
    public static func gsdFallbackCode(for slotID: UInt32) -> UInt32 {
        if slotID == 300100_01 { return 300210 }
        if slotID == 700999 { return 700007 }
        return slotID
    }
}
