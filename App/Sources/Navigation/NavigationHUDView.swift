import SwiftUI
import SwiftData
import UIKit
import NKMapCoreSwift

/// Portrait & Landscape Adaptive iOS 26 Liquid Glass Navigation & Cruise HUD (v1.0.6 Minimalist Edition).
///
/// v1.0.6 Highlights:
/// - Item #5 Refinement: Tapping the bottom road-status capsule opens a parallel road/lane switcher
///   (`高架道路` / `平面道路` / `快車道` / `慢車道` / `自動判別`), removing floating clutter.
/// - New Req #3: Voice Studio & Trip BlackBox live inside the categorized Settings Center.
/// - New Req #4, #5, #6: Search, Vehicle Switcher (with iOS 18 `moped.fill` scooter icon), and Cruise Radar
///   are minimized into compact Liquid Glass edge icon buttons.
/// - New Req #7: Speedometer + Speed Limit and Speed Camera / Tech Enforcement are unified into a single
///   card whose right boundary expands smoothly rightward whenever an enforcement alert is active.
public struct NavigationHUDView: View {
    public let nav: NavSessionController
    public let theme: ThemeManager
    @Binding public var isFollowingMapCamera: Bool
    public var onOpenSearch: () -> Void
    public var onOpenCctvNearMe: () -> Void
    public var onOpenSettings: () -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isLandscape: Bool { verticalSizeClass == .compact }

    public init(
        nav: NavSessionController,
        theme: ThemeManager,
        isFollowingMapCamera: Binding<Bool>,
        onOpenSearch: @escaping () -> Void,
        onOpenCctvNearMe: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.nav = nav
        self.theme = theme
        self._isFollowingMapCamera = isFollowingMapCamera
        self.onOpenSearch = onOpenSearch
        self.onOpenCctvNearMe = onOpenCctvNearMe
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        Group {
            if isLandscape {
                landscapeHUDLayout
            } else {
                portraitHUDLayout
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var portraitHUDLayout: some View {
        VStack(spacing: 10) {
            if nav.driveMode == .activeNavigation {
                TopTurnGuidanceCardView(nav: nav, theme: theme)
            }

            // Mod 7m1, 5m1 & Bug #24 Fix: ALWAYS keep unified Speed/Limit + Camera card & Edge Action Rail visible!
            // Stack JunctionRealViewCard cleanly underneath so the junction popup NEVER hides or covers the speedometer!
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    UnifiedSpeedAndCameraClusterView(nav: nav, theme: theme)
                    if nav.driveMode == .cruiseRadar {
                        CruiseActiveStatusBadgeView(theme: theme)
                    }
                }
                Spacer(minLength: 4)
                EdgeActionIconRailView(
                    nav: nav,
                    theme: theme,
                    onOpenSearch: onOpenSearch,
                    onOpenCctvNearMe: onOpenCctvNearMe,
                    onOpenSettings: onOpenSettings
                )
            }

            // Bug #3 & Bug #24 Fix: Non-overlapping junction real-view popup docked below the speed/camera row!
            if nav.activeJunctionImage != nil {
                JunctionRealViewCard(nav: nav, theme: theme, isLandscape: false)
            }

            Spacer(minLength: 16)

            if !isFollowingMapCamera {
                RecenterCameraButtonView(theme: theme, isFollowingMapCamera: $isFollowingMapCamera)
            }

            // Mod 7m1: Destination Weather badge swapped to bottom-left above controls
            HStack(alignment: .bottom) {
                EtaWeatherSlotView(nav: nav, theme: theme)
                Spacer(minLength: 0)
            }

            if nav.driveMode == .activeNavigation {
                BottomNavigationControlBarView(nav: nav, theme: theme)
            }

            // Item #5 Refinement: Tappable bottom road strip -> strict existence check + Wheel Picker!
            CurrentRoadFooterStripView(nav: nav, theme: theme)
        }
    }

    private var landscapeHUDLayout: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                if nav.driveMode == .activeNavigation {
                    TopTurnGuidanceCardView(nav: nav, theme: theme)
                }
                // Bug #24 Fix: Always keep Speed/Limit+Camera visible in landscape, docking junction popup underneath!
                UnifiedSpeedAndCameraClusterView(nav: nav, theme: theme)
                if nav.driveMode == .cruiseRadar {
                    CruiseActiveStatusBadgeView(theme: theme)
                }
                if nav.activeJunctionImage != nil {
                    JunctionRealViewCard(nav: nav, theme: theme, isLandscape: true)
                }
                Spacer(minLength: 8)
                EtaWeatherSlotView(nav: nav, theme: theme)
                CurrentRoadFooterStripView(nav: nav, theme: theme)
            }
            .frame(maxWidth: 400, alignment: .leading)

            Spacer()

            VStack(alignment: .trailing, spacing: 10) {
                EdgeActionIconRailView(
                    nav: nav,
                    theme: theme,
                    onOpenSearch: onOpenSearch,
                    onOpenCctvNearMe: onOpenCctvNearMe,
                    onOpenSettings: onOpenSettings
                )
                Spacer()
                if !isFollowingMapCamera {
                    RecenterCameraButtonView(theme: theme, isFollowingMapCamera: $isFollowingMapCamera)
                }
                if nav.driveMode == .activeNavigation {
                    BottomNavigationControlBarView(nav: nav, theme: theme)
                }
            }
        }
    }

    fileprivate static func formatDistance(_ meters: Double) -> String {
        if meters >= 1000 {
            return String(format: "%.1f km", meters / 1000.0)
        }
        return "\(max(10, Int((meters / 10.0).rounded() * 10))) m"
    }
}

// MARK: - Granular Observation-Isolated HUD Subviews (`SWUI-01`)

private struct CruiseActiveStatusBadgeView: View {
    let theme: ThemeManager

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color.green)
                .frame(width: 8, height: 8)
            Text("巡航測速守護中")
                .font(.caption.bold())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .nkLiquidGlass(theme, cornerRadius: 18)
    }
}

private struct JunctionRealViewCard: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let isLandscape: Bool

    var body: some View {
        if let uiImage = nav.activeJunctionImage {
            ZStack(alignment: .topTrailing) {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .frame(height: isLandscape ? 124 : 142)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .nkLiquidGlass(theme, cornerRadius: 20, prominent: true)

                Button {
                    nav.dismissActiveJunctionImage()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.65))
                        .padding(8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("關閉路口實景圖")
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

private struct TopTurnGuidanceCardView: View {
    let nav: NavSessionController
    let theme: ThemeManager

    private var btnScale: CGFloat { theme.isGloveLargeButtonMode ? 1.22 : 1.0 }

    var body: some View {
        if let route = nav.activeRoute,
           nav.currentStepIndex < route.steps.count {
            let step = route.steps[nav.currentStepIndex]
            HStack(spacing: 16) {
                Image(systemName: step.maneuver.sfSymbolName)
                    .font(.system(size: 36 * btnScale, weight: .bold))
                    .foregroundStyle(theme.routeGlowColor)
                    .frame(width: 56 * btnScale, height: 56 * btnScale)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(NavigationHUDView.formatDistance(nav.distanceToNextManeuverMeters))
                            .font(.system(size: 28, weight: .heavy, design: .rounded).monospacedDigit())
                        if step.maneuver == .twoStageLeftTurn {
                            Text("兩段式待轉")
                                .font(.caption.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.orange, in: Capsule())
                                .foregroundStyle(.black)
                        }
                        if nav.isDeadReckoningInTunnel {
                            Label("隧道慣性推算", systemImage: "waveform.path.ecg")
                                .font(.caption2.bold())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.cyan.opacity(0.28), in: Capsule())
                        }
                    }
                    Text(step.roadName.isEmpty ? "繼續行駛" : step.roadName)
                        .font(.title3.bold())
                        .lineLimit(1)
                    if let laneHint = NavSessionController.laneGuidanceText(
                        laneCount: step.laneCount,
                        mask: step.recommendedLaneMask
                    ) {
                        Label(laneHint, systemImage: "road.lanes")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(theme.routeGlowColor.opacity(0.24), in: Capsule())
                            .foregroundStyle(theme.routeGlowColor)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .padding(16)
            .nkLiquidGlass(theme, cornerRadius: 26, prominent: true)
        }
    }
}

private struct EtaWeatherSlotView: View {
    let nav: NavSessionController
    let theme: ThemeManager

    var body: some View {
        if let weather = nav.destinationEtaWeather {
            let rainAlert = (nav.preferences.vehicle != .car && weather.precipitationProbabilityPercent >= 60)
            HStack(spacing: 8) {
                Image(systemName: rainAlert ? "cloud.heavyrain.fill" : weather.sfSymbolName)
                    .foregroundStyle(rainAlert ? .yellow : .cyan)
                VStack(alignment: .leading, spacing: 1) {
                    Text("抵達時 \(Int(weather.temperatureCelsius.rounded()))°C • 降雨 \(weather.precipitationProbabilityPercent)%")
                        .font(.caption.bold())
                    if rainAlert {
                        Text("建議騎士備妥雨衣")
                            .font(.caption2.bold())
                            .foregroundStyle(.yellow)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .nkLiquidGlass(theme, cornerRadius: 18)
        }
    }
}

/// New Req #7: Unified Speed + Speed Limit + Camera/Tech Enforcement card.
/// Shows compact `[Speed | Limit]` when clear, and smoothly expands its right boundary rightward
/// to display camera/enforcement alerts when approaching a verified road-bound camera!
private struct UnifiedSpeedAndCameraClusterView: View {
    let nav: NavSessionController
    let theme: ThemeManager

    private var btnScale: CGFloat { theme.isGloveLargeButtonMode ? 1.18 : 1.0 }

    private func cameraSymbol(for category: UInt8) -> String {
        switch category {
        case 2: return "gauge.with.dots.needle.67percent"
        case 3, 6: return "exclamationmark.triangle.fill"
        default: return "camera.metering.spot"
        }
    }

    var body: some View {
        let roundedSpeed = Int(nav.currentSpeedKmh.rounded())
        let activeCam = nav.approachingCameras.first
        let effectiveLimit = (activeCam?.speedLimitKmh ?? 0) > 0 ? (activeCam?.speedLimitKmh ?? 0) : nav.currentSpeedLimitKmh
        let tol = theme.overspeedToleranceKmh
        // Mod 9m1: Exceeds speed limit + grace tolerance -> Red; over speed limit within grace -> Yellow; normal -> Primary
        let isOverGrace = theme.enableOverspeedWarning && effectiveLimit > 0 && roundedSpeed > (effectiveLimit + tol)
        let isWithinGraceOverspeed = theme.enableOverspeedWarning && effectiveLimit > 0 && roundedSpeed > effectiveLimit && !isOverGrace
        let speedTextColor: Color = isOverGrace ? Color.red : (isWithinGraceOverspeed ? Color.yellow : Color.primary)

        let isCamOverspeed = theme.enableOverspeedWarning && (activeCam.map { cam in
            cam.speedLimitKmh > 0 && roundedSpeed > (cam.speedLimitKmh + tol)
        } ?? false)
        let isCamWithinGrace = theme.enableOverspeedWarning && !isCamOverspeed && (activeCam.map { cam in
            cam.speedLimitKmh > 0 && roundedSpeed > cam.speedLimitKmh
        } ?? false)
        let cardAlertBackground: Color = isCamOverspeed
            ? Color.red.opacity(0.76)
            : (isCamWithinGrace ? Color.yellow.opacity(0.24) : Color.clear)

        HStack(spacing: 12) {
            // Left: Speedometer
            VStack(spacing: 0) {
                Text("\(roundedSpeed)")
                    .font(.system(size: 34 * btnScale, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(speedTextColor)
                Text("km/h")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 68 * btnScale, minHeight: 68 * btnScale)

            // Middle: Official Taiwan circular speed limit sign
            if effectiveLimit > 0 {
                Text("\(effectiveLimit)")
                    .font(.system(size: 21 * btnScale, weight: .black, design: .rounded))
                    .foregroundStyle(.black)
                    .frame(width: 50 * btnScale, height: 50 * btnScale)
                    .background(Circle().fill(.white))
                    .overlay(Circle().strokeBorder(Color.red, lineWidth: 5.0))
            }

            // Rightward-expanding Enforcement Alert panel (only when approaching a camera/tech enforcement!)
            if let cam = activeCam {
                Rectangle()
                    .fill(Color.white.opacity(0.24))
                    .frame(width: 1, height: 48 * btnScale)

                HStack(spacing: 10) {
                    Image(systemName: cameraSymbol(for: cam.category))
                        .font(.system(size: 22 * btnScale, weight: .bold))
                        .foregroundStyle(isCamOverspeed ? Color.white : Color.yellow)
                        .frame(width: 32 * btnScale, height: 32 * btnScale)
                        .background(
                            (isCamOverspeed ? Color.red : Color.orange.opacity(0.24)),
                            in: Circle()
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(cam.categoryLabel)
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(isCamOverspeed ? Color.white : Color.primary)
                            .lineLimit(1)

                        HStack(spacing: 5) {
                            Text("\(max(10, Int((cam.distanceMeters / 10.0).rounded() * 10)))m")
                                .font(.headline.weight(.bold).monospacedDigit())
                                .foregroundStyle(isCamOverspeed ? Color.yellow : theme.routeGlowColor)
                            if cam.speedLimitKmh > 0 {
                                Text("• 限\(cam.speedLimitKmh)")
                                    .font(.caption.bold())
                                    .foregroundStyle(isCamOverspeed ? Color.white.opacity(0.92) : Color.secondary)
                            }
                        }
                    }
                }
                .padding(.trailing, 4)
                .transition(.asymmetric(
                    insertion: .move(edge: .leading).combined(with: .opacity),
                    removal: .opacity
                ))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            cardAlertBackground,
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
        .nkLiquidGlass(theme, cornerRadius: 28, prominent: activeCam != nil)
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: activeCam?.id)
    }
}

private struct RecenterCameraButtonView: View {
    let theme: ThemeManager
    @Binding var isFollowingMapCamera: Bool

    private var btnScale: CGFloat { theme.isGloveLargeButtonMode ? 1.22 : 1.0 }

    var body: some View {
        Button {
            withAnimation(.spring(duration: 0.35)) {
                isFollowingMapCamera = true
            }
        } label: {
            Label("回到目前位置", systemImage: "location.fill")
                .font(.subheadline.bold())
                .padding(.horizontal, 16 * btnScale)
                .padding(.vertical, 10 * btnScale)
                .nkLiquidGlass(theme, cornerRadius: 22, prominent: true)
        }
        .buttonStyle(.plain)
    }
}

/// Mod 5m1: Trailing-edge Liquid Glass icon rail in exact user-requested order:
/// 1. 設定  2. CCTV  3. 巡航監視  4. 搜尋  5. 改變模式 (smoothly expands other vehicle modes downward on tap!)
private struct EdgeActionIconRailView: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let onOpenSearch: () -> Void
    let onOpenCctvNearMe: () -> Void
    let onOpenSettings: () -> Void

    @State private var isVehicleDrawerExpanded: Bool = false

    private var btnScale: CGFloat { theme.isGloveLargeButtonMode ? 1.20 : 1.0 }
    private var iconFrameSize: CGFloat { 46 * btnScale }

    private var otherVehicleModes: [NKVehicleMode] {
        NKVehicleMode.allCases.filter { $0 != nav.preferences.vehicle }
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            // 1. 設定
            hudIconButton(
                symbol: "gearshape.fill",
                label: "設定",
                tint: .primary,
                highlighted: false,
                action: {
                    collapseVehicleDrawerIfNeeded()
                    onOpenSettings()
                }
            )

            // 2. CCTV
            hudIconButton(
                symbol: "video.fill",
                label: "路況",
                tint: .primary,
                highlighted: false,
                action: {
                    collapseVehicleDrawerIfNeeded()
                    onOpenCctvNearMe()
                }
            )

            // 3. 巡航監視 (hidden during active route navigation)
            if nav.driveMode != .activeNavigation {
                let cruising = (nav.driveMode == .cruiseRadar)
                hudIconButton(
                    symbol: cruising ? "shield.checkered" : "shield.lefthalf.filled.badge.checkmark",
                    label: cruising ? "停止巡航" : "巡航",
                    tint: cruising ? .green : .primary,
                    highlighted: cruising,
                    action: {
                        collapseVehicleDrawerIfNeeded()
                        if cruising {
                            nav.stopSession()
                        } else {
                            nav.startCruiseRadarMode()
                        }
                    }
                )
            }

            // 4. 搜尋
            hudIconButton(
                symbol: "magnifyingglass",
                label: "搜尋",
                tint: theme.routeGlowColor,
                highlighted: false,
                action: {
                    collapseVehicleDrawerIfNeeded()
                    onOpenSearch()
                }
            )

            // 5. 改變模式 (shows active vehicle icon; expands remaining modes downward with silky spring physics!)
            VStack(alignment: .trailing, spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                        isVehicleDrawerExpanded.toggle()
                    }
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        VStack(spacing: 2) {
                            Image(systemName: nav.preferences.vehicle.sfSymbolName)
                                .font(.system(size: 18 * btnScale, weight: .bold))
                                .foregroundStyle(theme.routeGlowColor)
                                .contentTransition(.symbolEffect(.replace))
                            if theme.isGloveLargeButtonMode {
                                Text(nav.preferences.vehicle.displayName)
                                    .font(.system(size: 8, weight: .bold))
                            }
                        }
                        .frame(width: iconFrameSize, height: iconFrameSize)

                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .black))
                            .foregroundStyle(Color.secondary)
                            .rotationEffect(.degrees(isVehicleDrawerExpanded ? 180 : 0))
                            .padding(5)
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(isVehicleDrawerExpanded ? theme.routeGlowColor.opacity(0.85) : Color.clear, lineWidth: 1.8)
                    )
                    .nkLiquidGlass(theme, cornerRadius: 16, prominent: isVehicleDrawerExpanded)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("改變模式：目前 \(nav.preferences.vehicle.displayName)")

                if isVehicleDrawerExpanded {
                    VStack(alignment: .trailing, spacing: 8) {
                        ForEach(otherVehicleModes) { mode in
                            Button {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                                    nav.setVehicleMode(mode)
                                    isVehicleDrawerExpanded = false
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Text(mode.displayName)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.primary)
                                        .fixedSize()
                                    Image(systemName: mode.sfSymbolName)
                                        .font(.system(size: 17 * btnScale, weight: .bold))
                                        .foregroundStyle(theme.routeGlowColor)
                                        .frame(width: 24 * btnScale)
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 42 * btnScale)
                                .nkLiquidGlass(theme, cornerRadius: 15, prominent: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("切換至 \(mode.displayName) 模式")
                        }
                    }
                    .transition(AnyTransition.asymmetric(
                        insertion: AnyTransition.move(edge: .top)
                            .combined(with: AnyTransition.scale(scale: 0.78, anchor: .topTrailing))
                            .combined(with: AnyTransition.opacity),
                        removal: AnyTransition.move(edge: .top)
                            .combined(with: AnyTransition.scale(scale: 0.85, anchor: .topTrailing))
                            .combined(with: AnyTransition.opacity)
                    ))
                }
            }
        }
    }

    private func collapseVehicleDrawerIfNeeded() {
        if isVehicleDrawerExpanded {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                isVehicleDrawerExpanded = false
            }
        }
    }

    private func hudIconButton(
        symbol: String,
        label: String,
        tint: Color,
        highlighted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 18 * btnScale, weight: .semibold))
                    .foregroundStyle(tint)
                if theme.isGloveLargeButtonMode {
                    Text(label).font(.system(size: 9, weight: .bold))
                }
            }
            .frame(width: iconFrameSize, height: iconFrameSize)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(highlighted ? Color.green.opacity(0.90) : Color.clear, lineWidth: 2.0)
            )
            .nkLiquidGlass(theme, cornerRadius: 16, prominent: highlighted)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct BottomNavigationControlBarView: View {
    let nav: NavSessionController
    let theme: ThemeManager

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                let mins = max(1, Int(nav.remainingDurationSeconds / 60))
                Text("預計 \(mins) 分鐘 • 剩餘 \(NavigationHUDView.formatDistance(nav.remainingDistanceMeters))")
                    .font(.subheadline.bold().monospacedDigit())
                Text(nav.destinationName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if nav.isSimulating {
                Button(nav.simulationSpeedMultiplier >= 1.8 ? "2x" : "1x") {
                    let nextMul: Double = (nav.simulationSpeedMultiplier >= 1.8) ? 1.0 : 2.0
                    nav.setSimulationSpeedMultiplier(nextMul)
                }
                .font(.caption.bold().monospacedDigit())
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
                .background(theme.routeGlowColor.opacity(0.28), in: Capsule())

                Button("停止模擬") {
                    nav.stopSimulation(restoreRealLocation: true, playEndPrompt: true)
                }
                .font(.caption.bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.16), in: Capsule())
            } else {
                Button("模擬 1x") {
                    nav.startSimulation(multiplier: 1.0)
                }
                .font(.caption.bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.16), in: Capsule())
            }

            Button("結束") { nav.stopSession() }
                .font(.subheadline.bold())
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.85), in: Capsule())
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .nkLiquidGlass(theme, cornerRadius: 24)
    }
}

/// Item #5 Refinement: Tappable bottom road-status strip showing Current Road Name,
/// Fast/Slow/Elevated lane badge, and Nearest Doorplate (`鄰近 XX 號`).
/// Strictly verifies whether parallel fast/slow lanes or elevated/surface layers actually exist at the current location,
/// and opens a smooth inline Liquid Glass Wheel Picker when switchable lanes exist!
private struct CurrentRoadFooterStripView: View {
    let nav: NavSessionController
    let theme: ThemeManager

    @State private var showingWheelPicker: Bool = false
    @State private var pickerSelection: NKRoadLayerLock = .automatic
    @State private var showNoParallelToast: Bool = false
    @State private var toastDismissTask: Task<Void, Never>?

    private var laneBadgeColor: Color {
        switch nav.currentLaneLabel {
        case "快車道": return .cyan
        case "慢車道": return .mint
        case "高架道路": return .orange
        case "隧道", "地下道": return .indigo
        default: return theme.routeGlowColor
        }
    }

    private struct LaneWheelEntry: Identifiable, Hashable {
        let lock: NKRoadLayerLock
        let displayTitle: String
        var id: NKRoadLayerLock { lock }
    }

    private var wheelEntries: [LaneWheelEntry] {
        var list: [LaneWheelEntry] = []
        var seenLocks: Set<NKRoadLayerLock> = []
        for opt in nav.availableParallelRoadOptions {
            if seenLocks.insert(opt.targetLock).inserted {
                let roadPrefix = opt.roadName.isEmpty ? "" : "\(opt.roadName) • "
                let suffix = opt.isCurrent ? "（目前）" : ""
                list.append(LaneWheelEntry(lock: opt.targetLock, displayTitle: "\(roadPrefix)\(opt.label)\(suffix)"))
            }
        }
        if nav.preferences.startLayer != .automatic || !list.isEmpty {
            list.append(LaneWheelEntry(lock: .automatic, displayTitle: "智慧自動判別"))
        }
        return list
    }

    private var hasSwitchableParallelRoad: Bool {
        nav.availableParallelRoadOptions.count >= 2 || nav.preferences.startLayer != .automatic
    }

    var body: some View {
        VStack(spacing: 8) {
            if showNoParallelToast {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                    Text("此路段無平行高架或快慢車道可切換")
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .nkLiquidGlass(theme, cornerRadius: 16, prominent: true)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if showingWheelPicker && !wheelEntries.isEmpty {
                VStack(spacing: 6) {
                    HStack {
                        Button("取消") {
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                showingWheelPicker = false
                            }
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)

                        Spacer()

                        Text("滾動切換行駛車道")
                            .font(.subheadline.weight(.bold))

                        Spacer()

                        Button("套用") {
                            let chosen = pickerSelection
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                showingWheelPicker = false
                            }
                            Task { await nav.selectRoadLayerLock(chosen) }
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(theme.routeGlowColor)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                    Picker("切換目標車道", selection: $pickerSelection) {
                        ForEach(wheelEntries) { entry in
                            Text(entry.displayTitle)
                                .font(.callout.weight(.semibold))
                                .tag(entry.lock)
                        }
                    }
                    .pickerStyle(.wheel)
                    .frame(height: 118)
                    .clipped()
                }
                .padding(.bottom, 6)
                .nkLiquidGlass(theme, cornerRadius: 22, prominent: true)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            Button {
                if showingWheelPicker {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                        showingWheelPicker = false
                    }
                    return
                }
                Task {
                    await nav.refreshParallelRoadOptions()
                    if nav.availableParallelRoadOptions.count >= 2 || nav.preferences.startLayer != .automatic {
                        if let currentOpt = nav.availableParallelRoadOptions.first(where: { $0.isCurrent }) {
                            pickerSelection = currentOpt.targetLock
                        } else if let firstOpt = nav.availableParallelRoadOptions.first {
                            pickerSelection = firstOpt.targetLock
                        } else {
                            pickerSelection = .automatic
                        }
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            showNoParallelToast = false
                            showingWheelPicker = true
                        }
                    } else {
                        triggerNoParallelToast()
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "road.lanes")
                        .font(.caption.bold())
                        .foregroundStyle(theme.routeGlowColor)

                    Text(nav.currentRoadName.isEmpty ? "定位道路中..." : nav.currentRoadName)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if !nav.currentLaneLabel.isEmpty {
                        Text(nav.currentLaneLabel)
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(laneBadgeColor.opacity(0.24), in: Capsule())
                            .foregroundStyle(laneBadgeColor)
                            .fixedSize()
                    }

                    if nav.preferences.startLayer != .automatic {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.yellow)
                    }

                    if !nav.currentNearbyDoorplate.isEmpty {
                        Text("•")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("鄰近 \(nav.currentNearbyDoorplate)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if hasSwitchableParallelRoad {
                        Image(systemName: showingWheelPicker ? "chevron.down" : "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(theme.routeGlowColor)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .nkLiquidGlass(theme, cornerRadius: 18)
            }
            .buttonStyle(.plain)
        }
    }

    private func triggerNoParallelToast() {
        toastDismissTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            showNoParallelToast = true
        }
        toastDismissTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                showNoParallelToast = false
            }
        }
    }
}

#Preview("Navigation HUD — Portrait") {
    @Previewable @State var following = true
    let deps = NKAppDependencies(inMemoryPreview: true)
    ZStack {
        Color(hex: "#0B111E").ignoresSafeArea()
        NavigationHUDView(
            nav: deps.navSession,
            theme: deps.themeManager,
            isFollowingMapCamera: $following,
            onOpenSearch: {},
            onOpenCctvNearMe: {},
            onOpenSettings: {}
        )
    }
    .modelContainer(deps.modelContainer)
}
