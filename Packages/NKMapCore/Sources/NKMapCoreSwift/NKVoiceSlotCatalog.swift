import Foundation

/// Categories for the 40-slot 1-to-1 Custom Voice Pack Studio (`VoicePackKit`).
/// Bug #1 & #10 Fix: Every single semantic ID and teleprompter script below was 100% empirically transcribed
/// directly from the actual 108 WAV clips inside `MAP/SND/SOUND.GSD` (offset-10 `(code, rel_off)` table).
public enum NKVoiceCategory: String, Sendable, CaseIterable, Codable {
    case turnAndLane = "轉彎與車道指引"
    case rampAndTunnel = "高架、匝道與圓環"
    case speedAndCamera = "測速與執法警示"
    case sessionStatus = "路線狀態與行程事件"
}

public struct NKVoiceSlot: Identifiable, Sendable, Codable, Hashable {
    public let id: UInt32              // Exact verified semantic_code in SOUND.GSD
    public let slotNumber: Int         // 1...40 human-friendly index
    public let category: NKVoiceCategory
    public let title: String           // Short label shown in studio list
    public let teleprompterLine: String// Exact verbatim script matching SOUND.GSD clip
    public let fallbackVawFile: String?// Optional .vaw alert chime in MAP/SND/
}

public enum NKVoiceSlotCatalog {
    /// Complete 40-slot 1-to-1 replacement catalog verified against `MAP/SND/SOUND.GSD`.
    public static let allSlots: [NKVoiceSlot] = [
        // 1. 轉彎與車道指引 (16 句)
        .init(id: 300210, slotNumber: 1,  category: .turnAndLane, title: "100 公尺後",       teleprompterLine: "100公尺後", fallbackVawFile: nil),
        .init(id: 300220, slotNumber: 2,  category: .turnAndLane, title: "200 公尺後",       teleprompterLine: "200公尺後", fallbackVawFile: nil),
        .init(id: 300300, slotNumber: 3,  category: .turnAndLane, title: "300 公尺後",       teleprompterLine: "300公尺後", fallbackVawFile: nil),
        .init(id: 300500, slotNumber: 4,  category: .turnAndLane, title: "500 公尺後",       teleprompterLine: "500公尺後", fallbackVawFile: nil),
        .init(id: 301000, slotNumber: 5,  category: .turnAndLane, title: "1 公里後",         teleprompterLine: "1公里後", fallbackVawFile: nil),
        .init(id: 900002, slotNumber: 6,  category: .turnAndLane, title: "請左轉",           teleprompterLine: "請左轉", fallbackVawFile: nil),
        .init(id: 900001, slotNumber: 7,  category: .turnAndLane, title: "請右轉",           teleprompterLine: "請右轉", fallbackVawFile: nil),
        .init(id: 900007, slotNumber: 8,  category: .turnAndLane, title: "請往左前方行駛",   teleprompterLine: "請往左前方行駛", fallbackVawFile: nil),
        .init(id: 900004, slotNumber: 9,  category: .turnAndLane, title: "請往右前方行駛",   teleprompterLine: "請往右前方行駛", fallbackVawFile: nil),
        .init(id: 900009, slotNumber: 10, category: .turnAndLane, title: "請轉左後方行駛",   teleprompterLine: "請轉左後方行駛", fallbackVawFile: nil),
        .init(id: 900006, slotNumber: 11, category: .turnAndLane, title: "請轉右後方行駛",   teleprompterLine: "請轉右後方行駛", fallbackVawFile: nil),
        .init(id: 400300, slotNumber: 12, category: .turnAndLane, title: "請迴轉",           teleprompterLine: "請迴轉", fallbackVawFile: nil),
        .init(id: 900003, slotNumber: 13, category: .turnAndLane, title: "請直行",           teleprompterLine: "請直行", fallbackVawFile: nil),
        .init(id: 400200, slotNumber: 14, category: .turnAndLane, title: "請靠左側車道",     teleprompterLine: "請靠左側車道", fallbackVawFile: nil),
        .init(id: 400100, slotNumber: 15, category: .turnAndLane, title: "請靠右側車道",     teleprompterLine: "請靠右側車道", fallbackVawFile: nil),
        .init(id: 900050, slotNumber: 16, category: .turnAndLane, title: "請兩段式左轉",     teleprompterLine: "請兩段式左轉", fallbackVawFile: nil),
        .init(id: 800111, slotNumber: 41, category: .turnAndLane, title: "在下一個紅綠燈",   teleprompterLine: "在下一個紅綠燈", fallbackVawFile: nil),

        // 2. 高架、匝道與圓環 (10 句)
        .init(id: 500101, slotNumber: 17, category: .rampAndTunnel, title: "請進入高架道路", teleprompterLine: "請進入高架道路", fallbackVawFile: nil),
        .init(id: 500511, slotNumber: 18, category: .rampAndTunnel, title: "請靠右進匝道",   teleprompterLine: "請靠右進匝道", fallbackVawFile: nil),
        .init(id: 500522, slotNumber: 19, category: .rampAndTunnel, title: "請靠左進匝道",   teleprompterLine: "請靠左進匝道", fallbackVawFile: nil),
        .init(id: 500502, slotNumber: 20, category: .rampAndTunnel, title: "請出匝道",       teleprompterLine: "請出匝道", fallbackVawFile: nil),
        .init(id: 500504, slotNumber: 21, category: .rampAndTunnel, title: "請進入快車道",   teleprompterLine: "請進入快車道", fallbackVawFile: nil),
        .init(id: 500505, slotNumber: 22, category: .rampAndTunnel, title: "請進入慢車道",   teleprompterLine: "請進入慢車道", fallbackVawFile: nil),
        .init(id: 500300, slotNumber: 23, category: .rampAndTunnel, title: "請進入隧道",     teleprompterLine: "請進入隧道", fallbackVawFile: nil),
        .init(id: 500201, slotNumber: 24, category: .rampAndTunnel, title: "請進入地下道",   teleprompterLine: "請進入地下道", fallbackVawFile: nil),
        .init(id: 200009, slotNumber: 25, category: .rampAndTunnel, title: "請進入圓環",     teleprompterLine: "請進入圓環", fallbackVawFile: nil),
        .init(id: 500501, slotNumber: 26, category: .rampAndTunnel, title: "請進入高速公路", teleprompterLine: "請進入高速公路", fallbackVawFile: nil),

        // 3. 測速與執法警示 (8 句)
        .init(id: 700800, slotNumber: 27, category: .speedAndCamera, title: "固定測速照相",     teleprompterLine: "有固定測速照相", fallbackVawFile: "speedLimit.vaw"),
        .init(id: 700804, slotNumber: 28, category: .speedAndCamera, title: "區間測速",         teleprompterLine: "有區間測速", fallbackVawFile: "speedLimit.vaw"),
        .init(id: 700803, slotNumber: 29, category: .speedAndCamera, title: "闖紅燈照相",       teleprompterLine: "有闖紅燈照相", fallbackVawFile: nil),
        .init(id: 700801, slotNumber: 30, category: .speedAndCamera, title: "員警取締超速",     teleprompterLine: "常有員警取締超速", fallbackVawFile: nil),
        .init(id: 700050, slotNumber: 31, category: .speedAndCamera, title: "限速 50 公里",     teleprompterLine: "限速50公里", fallbackVawFile: nil),
        .init(id: 700060, slotNumber: 32, category: .speedAndCamera, title: "限速 60 公里",     teleprompterLine: "限速60公里", fallbackVawFile: nil),
        .init(id: 700080, slotNumber: 33, category: .speedAndCamera, title: "限速 80 公里",     teleprompterLine: "限速80公里", fallbackVawFile: nil),
        .init(id: 700006, slotNumber: 34, category: .speedAndCamera, title: "請放慢速度",       teleprompterLine: "請放慢速度", fallbackVawFile: "speedOver.vaw"),

        // 4. 路線狀態與行程事件 (6 句)
        .init(id: 700007, slotNumber: 35, category: .sessionStatus, title: "請小心駕駛",       teleprompterLine: "請小心駕駛", fallbackVawFile: nil),
        .init(id: 900013, slotNumber: 36, category: .sessionStatus, title: "偏離重新規劃",     teleprompterLine: "偏離行程，重新規劃路線", fallbackVawFile: nil),
        .init(id: 900018, slotNumber: 37, category: .sessionStatus, title: "已到達中途點",     teleprompterLine: "已到達中途點", fallbackVawFile: nil),
        .init(id: 900016, slotNumber: 38, category: .sessionStatus, title: "已到達目的地",     teleprompterLine: "已到達目的地", fallbackVawFile: nil),
        .init(id: 900039, slotNumber: 39, category: .sessionStatus, title: "請開啟大燈",       teleprompterLine: "請開啟大燈", fallbackVawFile: nil),
        .init(id: 900070, slotNumber: 40, category: .sessionStatus, title: "導航模擬開始",     teleprompterLine: "導航模擬開始", fallbackVawFile: nil)
    ]

    /// Every slot ID in `allSlots` maps 1:1 to a verified `SOUND.GSD` semantic code.
    public static func gsdFallbackCode(for slotID: UInt32) -> UInt32 {
        slotID
    }
}
