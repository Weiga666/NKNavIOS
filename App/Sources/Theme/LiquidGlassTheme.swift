import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
import NKMapCoreSwift

public enum NKThemePreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case glacierWhite = "冰川白"
    case obsidianDark = "曜石黑"
    case auroraCyan = "極光青"
    case racingOrange = "重機競速橘"
    case cyberViolet = "賽博紫"
    case custom = "自由調色盤"

    public var id: String { rawValue }

    public var defaultTintHex: String {
        switch self {
        case .glacierWhite: return "#E8F4FF"
        case .obsidianDark: return "#16202E"
        case .auroraCyan:   return "#00E5FF"
        case .racingOrange: return "#FF6D00"
        case .cyberViolet:  return "#B388FF"
        case .custom:       return "#00E5FF"
        }
    }

    public var defaultRouteGlowHex: String {
        switch self {
        case .glacierWhite: return "#007AFF"
        case .obsidianDark: return "#38BDF8"
        case .auroraCyan:   return "#00F0FF"
        case .racingOrange: return "#FF7A00"
        case .cyberViolet:  return "#C084FC"
        case .custom:       return "#00F0FF"
        }
    }

    public var prefersDarkMap: Bool {
        switch self {
        case .glacierWhite: return false
        case .obsidianDark, .auroraCyan, .racingOrange, .cyberViolet, .custom: return true
        }
    }
}

/// New Req #16: Configurable performance & power profiles with explicit behavioral changes.
public enum NKPerformanceMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case powerSaver = "省電模式"
    case balanced = "一般模式"
    case highRefresh = "高幀率模式"

    public var id: String { rawValue }

    public var shortDescription: String {
        switch self {
        case .powerSaver:
            return "地圖 30 FPS • IMU 2Hz • 待機瀏覽允許系統休眠（巡航／導航仍保持常亮）"
        case .balanced:
            return "地圖 60 FPS（高溫降頻）• IMU 5Hz • App 開啟時全程維持螢幕常亮"
        case .highRefresh:
            return "ProMotion 最高 120 FPS • IMU 10Hz • App 開啟時全程維持螢幕常亮"
        }
    }

    public var detailedChangesSummary: [String] {
        switch self {
        case .powerSaver:
            return [
                "地圖渲染幀率上限：鎖定 30 FPS（顯著降低 GPU 耗電與機身發熱）",
                "IMU 姿態／高架感測取樣率：2 Hz（每 0.5 秒更新一次）",
                "螢幕防休眠策略：僅在「純巡航測速」或「導航中」維持常亮；待機瀏覽地圖時允許系統自動休眠省電"
            ]
        case .balanced:
            return [
                "地圖渲染幀率上限：60 FPS（機身嚴重發熱時自動降至 30 FPS 保護電池）",
                "IMU 姿態／高架感測取樣率：5 Hz（每 0.2 秒更新一次，兼具順暢與續航）",
                "螢幕防休眠策略：開啟 App 停留在前景期間全程維持螢幕常亮，待機看地圖也不會休眠"
            ]
        case .highRefresh:
            return [
                "地圖渲染幀率上限：開啟 ProMotion 最高 120 FPS（極致絲滑，高溫時階梯降頻至 60 / 30 FPS）",
                "IMU 姿態／高架感測取樣率：10 Hz（每 0.1 秒更新，隧道慣性推算與高架爬升最即時）",
                "螢幕防休眠策略：開啟 App 停留在前景期間全程維持螢幕常亮，待機看地圖也不會休眠"
            ]
        }
    }

    public var imuUpdateIntervalSeconds: TimeInterval {
        switch self {
        case .powerSaver: return 0.5
        case .balanced: return 0.2
        case .highRefresh: return 0.1
        }
    }

    public var keepsScreenAwakeWhileIdleBrowsing: Bool {
        switch self {
        case .powerSaver: return false
        case .balanced, .highRefresh: return true
        }
    }
}

/// Manages iOS 26 Liquid Glass visual appearance, 3-dimensional custom color wheel
/// (Glass Tint, Glass Opacity, Route Glow), per-vehicle auto-switching, 0.6s tunnel anti-glare transition,
/// and noon handlebar sunlight high-contrast mode.
@MainActor
@Observable
public final class ThemeManager {
    public var selectedPreset: NKThemePreset {
        didSet { applyPresetIfNeeded(); persist() }
    }
    public var glassTintColor: Color { didSet { persist() } }
    public var routeGlowColor: Color { didSet { persist() } }
    public var glassOpacity: Double { didSet { persist() } }           // 0.25 ... 0.92
    public var autoSwitchByVehicle: Bool { didSet { persist() } }
    public var isSunlightHighContrast: Bool { didSet { persist() } }
    public var isGloveLargeButtonMode: Bool { didSet { persist() } }
    public var autoRecenterMapAfterPan: Bool { didSet { persist() } }     // DEF-10a: 8s auto-recenter vs manual button only
    public var autoDetectClipboardLinks: Bool { didSet { persist() } }    // DEF-11b: Silent detectPatterns toggle

    // New Req #3: Naviking-style customizable alert & guidance toggles (persisted under "nknav.alert.*" -> auto-included in .nkbak!)
    public var enableFixedCameraAlerts: Bool { didSet { persist() } }
    public var enableTechEnforcementAlerts: Bool { didSet { persist() } }
    public var enableSectionSpeedAlerts: Bool { didSet { persist() } }
    public var enableJunctionRealViewPopup: Bool { didSet { persist() } }
    public var enableVoiceGuidance: Bool { didSet { persist() } }
    public var enableRerouteVoicePrompt: Bool { didSet { persist() } }     // Req #26: Default OFF; user can opt in
    public var enableOverspeedWarning: Bool { didSet { persist() } }
    public var overspeedToleranceKmh: Int { didSet { persist() } }         // 0, 5, 10 km/h
    // New Req #16: Selectable Performance Mode (powerSaver / balanced / highRefresh)
    public var performanceMode: NKPerformanceMode { didSet { persist() } }

    /// Automatically driven by `SensorFusionActor` / `NavSessionActor` when entering `isTunnel == true`
    public private(set) var isTunnelDarkActive: Bool = false
    @ObservationIgnored private var isReloadingFromDefaults: Bool = false

    /// Per-vehicle bound presets so riders instantly distinguish Car vs BigBike vs Scooter road rights!
    public var vehicleThemeBinding: [NKVehicleMode: NKThemePreset] = [
        .car: .auroraCyan,
        .bigBike: .racingOrange,
        .scooter: .cyberViolet
    ]

    public init() {
        let savedPreset = UserDefaults.standard.string(forKey: "nknav.theme.preset")
            .flatMap(NKThemePreset.init(rawValue:)) ?? .auroraCyan
        self.selectedPreset = savedPreset
        self.glassTintColor = Color(hex: UserDefaults.standard.string(forKey: "nknav.theme.tintHex") ?? savedPreset.defaultTintHex)
        self.routeGlowColor = Color(hex: UserDefaults.standard.string(forKey: "nknav.theme.glowHex") ?? savedPreset.defaultRouteGlowHex)
        let op = UserDefaults.standard.double(forKey: "nknav.theme.opacity")
        self.glassOpacity = (op > 0.1) ? op : 0.58
        self.autoSwitchByVehicle = UserDefaults.standard.object(forKey: "nknav.theme.autoVehicle") as? Bool ?? true
        self.isSunlightHighContrast = UserDefaults.standard.bool(forKey: "nknav.theme.sunlightHC")
        self.isGloveLargeButtonMode = UserDefaults.standard.bool(forKey: "nknav.theme.gloveMode")
        self.autoRecenterMapAfterPan = UserDefaults.standard.object(forKey: "nknav.theme.autoRecenter") as? Bool ?? true
        self.autoDetectClipboardLinks = UserDefaults.standard.object(forKey: "nknav.theme.clipboardDetect") as? Bool ?? true

        self.enableFixedCameraAlerts = UserDefaults.standard.object(forKey: "nknav.alert.fixedCamera") as? Bool ?? true
        self.enableTechEnforcementAlerts = UserDefaults.standard.object(forKey: "nknav.alert.techEnforcement") as? Bool ?? true
        self.enableSectionSpeedAlerts = UserDefaults.standard.object(forKey: "nknav.alert.sectionSpeed") as? Bool ?? true
        self.enableJunctionRealViewPopup = UserDefaults.standard.object(forKey: "nknav.alert.junctionPopup") as? Bool ?? true
        self.enableVoiceGuidance = UserDefaults.standard.object(forKey: "nknav.alert.voiceGuidance") as? Bool ?? true
        self.enableRerouteVoicePrompt = UserDefaults.standard.object(forKey: "nknav.alert.rerouteVoice") as? Bool ?? false
        self.enableOverspeedWarning = UserDefaults.standard.object(forKey: "nknav.alert.overspeedWarning") as? Bool ?? true
        // New Req #9: Default overspeed grace tolerance is +10 km/h (Taiwan enforcement tolerance)
        let tol = UserDefaults.standard.object(forKey: "nknav.alert.overspeedToleranceV2") as? Int ?? 10
        self.overspeedToleranceKmh = tol
        self.performanceMode = UserDefaults.standard.string(forKey: "nknav.perf.mode")
            .flatMap(NKPerformanceMode.init(rawValue:)) ?? .balanced
    }

    /// Audit #12 (v1.0.25): Hot-reloads all persisted theme, alert, and performance settings immediately after `.nkbak` restore.
    public func reloadFromUserDefaults() {
        isReloadingFromDefaults = true
        defer { isReloadingFromDefaults = false }
        let savedPreset = UserDefaults.standard.string(forKey: "nknav.theme.preset")
            .flatMap(NKThemePreset.init(rawValue:)) ?? .auroraCyan
        self.selectedPreset = savedPreset
        self.glassTintColor = Color(hex: UserDefaults.standard.string(forKey: "nknav.theme.tintHex") ?? savedPreset.defaultTintHex)
        self.routeGlowColor = Color(hex: UserDefaults.standard.string(forKey: "nknav.theme.glowHex") ?? savedPreset.defaultRouteGlowHex)
        let op = UserDefaults.standard.double(forKey: "nknav.theme.opacity")
        self.glassOpacity = (op > 0.1) ? op : 0.58
        self.autoSwitchByVehicle = UserDefaults.standard.object(forKey: "nknav.theme.autoVehicle") as? Bool ?? true
        self.isSunlightHighContrast = UserDefaults.standard.bool(forKey: "nknav.theme.sunlightHC")
        self.isGloveLargeButtonMode = UserDefaults.standard.bool(forKey: "nknav.theme.gloveMode")
        self.autoRecenterMapAfterPan = UserDefaults.standard.object(forKey: "nknav.theme.autoRecenter") as? Bool ?? true
        self.autoDetectClipboardLinks = UserDefaults.standard.object(forKey: "nknav.theme.clipboardDetect") as? Bool ?? true

        self.enableFixedCameraAlerts = UserDefaults.standard.object(forKey: "nknav.alert.fixedCamera") as? Bool ?? true
        self.enableTechEnforcementAlerts = UserDefaults.standard.object(forKey: "nknav.alert.techEnforcement") as? Bool ?? true
        self.enableSectionSpeedAlerts = UserDefaults.standard.object(forKey: "nknav.alert.sectionSpeed") as? Bool ?? true
        self.enableJunctionRealViewPopup = UserDefaults.standard.object(forKey: "nknav.alert.junctionPopup") as? Bool ?? true
        self.enableVoiceGuidance = UserDefaults.standard.object(forKey: "nknav.alert.voiceGuidance") as? Bool ?? true
        self.enableRerouteVoicePrompt = UserDefaults.standard.object(forKey: "nknav.alert.rerouteVoice") as? Bool ?? false
        self.enableOverspeedWarning = UserDefaults.standard.object(forKey: "nknav.alert.overspeedWarning") as? Bool ?? true
        let tol = UserDefaults.standard.object(forKey: "nknav.alert.overspeedToleranceV2") as? Int ?? 10
        self.overspeedToleranceKmh = tol
        self.performanceMode = UserDefaults.standard.string(forKey: "nknav.perf.mode")
            .flatMap(NKPerformanceMode.init(rawValue:)) ?? .balanced
    }

    public func onVehicleModeChanged(_ vehicle: NKVehicleMode) {
        guard autoSwitchByVehicle, let target = vehicleThemeBinding[vehicle] else { return }
        withAnimation(.spring(duration: 0.45)) {
            selectedPreset = target
            glassTintColor = Color(hex: target.defaultTintHex)
            routeGlowColor = Color(hex: target.defaultRouteGlowHex)
        }
    }

    public func setTunnelEnvironment(_ inTunnel: Bool) {
        guard inTunnel != isTunnelDarkActive else { return }
        // Smooth 0.6s anti-glare transition upon entering/exiting tunnel
        withAnimation(.easeInOut(duration: 0.6)) {
            isTunnelDarkActive = inTunnel
        }
    }

    public var effectiveDarkMapMode: Bool {
        if isSunlightHighContrast && !isTunnelDarkActive {
            return false // High-luminance daytime map under direct sunlight
        }
        return isTunnelDarkActive || selectedPreset.prefersDarkMap
    }

    public var effectiveGlassTint: Color {
        if isTunnelDarkActive {
            return Color(hex: "#0F172A")
        }
        return glassTintColor
    }

    public var effectiveRouteHex: String {
        routeGlowColor.toHexString()
    }

    private func applyPresetIfNeeded() {
        guard !isReloadingFromDefaults, selectedPreset != .custom else { return }
        glassTintColor = Color(hex: selectedPreset.defaultTintHex)
        routeGlowColor = Color(hex: selectedPreset.defaultRouteGlowHex)
    }

    private func persist() {
        guard !isReloadingFromDefaults else { return }
        UserDefaults.standard.set(selectedPreset.rawValue, forKey: "nknav.theme.preset")
        UserDefaults.standard.set(glassTintColor.toHexString(), forKey: "nknav.theme.tintHex")
        UserDefaults.standard.set(routeGlowColor.toHexString(), forKey: "nknav.theme.glowHex")
        UserDefaults.standard.set(glassOpacity, forKey: "nknav.theme.opacity")
        UserDefaults.standard.set(autoSwitchByVehicle, forKey: "nknav.theme.autoVehicle")
        UserDefaults.standard.set(isSunlightHighContrast, forKey: "nknav.theme.sunlightHC")
        UserDefaults.standard.set(isGloveLargeButtonMode, forKey: "nknav.theme.gloveMode")
        UserDefaults.standard.set(autoRecenterMapAfterPan, forKey: "nknav.theme.autoRecenter")
        UserDefaults.standard.set(autoDetectClipboardLinks, forKey: "nknav.theme.clipboardDetect")
        UserDefaults.standard.set(enableFixedCameraAlerts, forKey: "nknav.alert.fixedCamera")
        UserDefaults.standard.set(enableTechEnforcementAlerts, forKey: "nknav.alert.techEnforcement")
        UserDefaults.standard.set(enableSectionSpeedAlerts, forKey: "nknav.alert.sectionSpeed")
        UserDefaults.standard.set(enableJunctionRealViewPopup, forKey: "nknav.alert.junctionPopup")
        UserDefaults.standard.set(enableVoiceGuidance, forKey: "nknav.alert.voiceGuidance")
        UserDefaults.standard.set(enableRerouteVoicePrompt, forKey: "nknav.alert.rerouteVoice")
        UserDefaults.standard.set(enableOverspeedWarning, forKey: "nknav.alert.overspeedWarning")
        UserDefaults.standard.set(overspeedToleranceKmh, forKey: "nknav.alert.overspeedTolerance")
        UserDefaults.standard.set(overspeedToleranceKmh, forKey: "nknav.alert.overspeedToleranceV2")
        UserDefaults.standard.set(performanceMode.rawValue, forKey: "nknav.perf.mode")
    }
}

// MARK: - iOS 26 Native Liquid Glass ViewModifier (with iOS 18 Fallback)

public struct NKLiquidGlassModifier: ViewModifier {
    let theme: ThemeManager
    let cornerRadius: CGFloat
    let prominent: Bool

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    .regular.tint(theme.effectiveGlassTint.opacity(theme.glassOpacity)),
                    in: shape
                )
                .overlay(
                    shape.strokeBorder(
                        Color.white.opacity(theme.isSunlightHighContrast ? 0.90 : 0.28),
                        lineWidth: theme.isSunlightHighContrast ? 2.2 : 0.8
                    )
                )
        } else {
            fallbackGlass(content: content, shape: shape)
        }
        #else
        fallbackGlass(content: content, shape: shape)
        #endif
    }

    @ViewBuilder
    private func fallbackGlass(content: Content, shape: RoundedRectangle) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(
                        LinearGradient(
                            colors: [
                                theme.effectiveGlassTint.opacity(theme.glassOpacity * (prominent ? 0.72 : 0.45)),
                                theme.effectiveGlassTint.opacity(theme.glassOpacity * 0.20)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(theme.isSunlightHighContrast ? 0.95 : 0.55),
                            Color.white.opacity(theme.isSunlightHighContrast ? 0.65 : 0.12)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: theme.isSunlightHighContrast ? 2.2 : 1.0
                )
            )
            .shadow(color: .black.opacity(0.24), radius: 14, x: 0, y: 6)
    }
}

public extension View {
    func nkLiquidGlass(_ theme: ThemeManager, cornerRadius: CGFloat = 24, prominent: Bool = false) -> some View {
        modifier(NKLiquidGlassModifier(theme: theme, cornerRadius: cornerRadius, prominent: prominent))
    }
}

// MARK: - Hex <-> Color Utilities

public extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var rgb: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&rgb)
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }

    func toHexString() -> String {
        #if canImport(UIKit)
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
        #else
        return "#00E5FF"
        #endif
    }
}
