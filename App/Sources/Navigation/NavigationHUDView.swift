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

            // Bug #3 Fix: Dedicated non-overlapping top-docked slot for 800x480 Junction Real View!
            if nav.activeJunctionImage != nil {
                JunctionRealViewCard(nav: nav, theme: theme, isLandscape: false)
            } else {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        if nav.driveMode == .cruiseRadar {
                            CruiseActiveStatusBadgeView(theme: theme)
                        }
                        EtaWeatherSlotView(nav: nav, theme: theme)
                    }
                    Spacer()
                    EdgeActionIconRailView(
                        nav: nav,
                        theme: theme,
                        onOpenSearch: onOpenSearch,
                        onOpenCctvNearMe: onOpenCctvNearMe,
                        onOpenSettings: onOpenSettings
                    )
                }
            }

            Spacer(minLength: 16)

            if !isFollowingMapCamera {
                RecenterCameraButtonView(theme: theme, isFollowingMapCamera: $isFollowingMapCamera)
            }

            // New Req #7: Unified Speed + Speed Limit card expanding rightward on camera/tech alerts
            HStack(alignment: .bottom) {
                UnifiedSpeedAndCameraClusterView(nav: nav, theme: theme)
                Spacer(minLength: 0)
            }

            if nav.driveMode == .activeNavigation {
                BottomNavigationControlBarView(nav: nav, theme: theme)
            }

            // Item #5 Refinement: Tappable bottom road strip -> parallel lane / elevated-surface switcher
            CurrentRoadFooterStripView(nav: nav, theme: theme)
        }
    }

    private var landscapeHUDLayout: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                if nav.driveMode == .activeNavigation {
                    TopTurnGuidanceCardView(nav: nav, theme: theme)
                }
                if nav.activeJunctionImage != nil {
                    JunctionRealViewCard(nav: nav, theme: theme, isLandscape: true)
                } else if nav.driveMode == .cruiseRadar {
                    CruiseActiveStatusBadgeView(theme: theme)
                }
                Spacer(minLength: 8)
                UnifiedSpeedAndCameraClusterView(nav: nav, theme: theme)
                CurrentRoadFooterStripView(nav: nav, theme: theme)
            }
            .frame(maxWidth: 400, alignment: .leading)

            Spacer()

            VStack(alignment: .trailing, spacing: 10) {
                EtaWeatherSlotView(nav: nav, theme: theme)
                Spacer()
                if !isFollowingMapCamera {
                    RecenterCameraButtonView(theme: theme, isFollowingMapCamera: $isFollowingMapCamera)
                }
                EdgeActionIconRailView(
                    nav: nav,
                    theme: theme,
                    onOpenSearch: onOpenSearch,
                    onOpenCctvNearMe: onOpenCctvNearMe,
                    onOpenSettings: onOpenSettings
                )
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
                    .frame(height: isLandscape ? 132 : 168)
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
        let isOverspeed = theme.enableOverspeedWarning && effectiveLimit > 0 && roundedSpeed > (effectiveLimit + tol)
        let isCamOverspeed = theme.enableOverspeedWarning && (activeCam != nil) &&
            ((activeCam!.speedLimitKmh > 0 && roundedSpeed > activeCam!.speedLimitKmh + tol) || activeCam!.isOverspeed)

        HStack(spacing: 12) {
            // Left: Speedometer
            VStack(spacing: 0) {
                Text("\(roundedSpeed)")
                    .font(.system(size: 34 * btnScale, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(isOverspeed ? Color.red : Color.primary)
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
            isCamOverspeed ? Color.red.opacity(0.76) : Color.clear,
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

/// New Reqs #3, #4, #5, #6: Compact trailing-edge Liquid Glass icon rail.
/// Houses Search, Vehicle Switcher (`car.fill` / `motorcycle.fill` / `moped.fill`),
/// Minimized Cruise Radar toggle, CCTV, and Categorized Settings Hub.
private struct EdgeActionIconRailView: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let onOpenSearch: () -> Void
    let onOpenCctvNearMe: () -> Void
    let onOpenSettings: () -> Void

    private var btnScale: CGFloat { theme.isGloveLargeButtonMode ? 1.20 : 1.0 }
    private var iconFrameSize: CGFloat { 46 * btnScale }

    var body: some View {
        VStack(spacing: 10) {
            // New Req #4: Compact Search icon button on edge
            hudIconButton(
                symbol: "magnifyingglass",
                label: "搜尋",
                tint: theme.routeGlowColor,
                highlighted: false,
                action: onOpenSearch
            )

            // New Req #5: Compact current-vehicle icon button (`moped.fill` for Scooter!)
            Menu {
                ForEach(NKVehicleMode.allCases) { mode in
                    Button {
                        nav.setVehicleMode(mode)
                    } label: {
                        Label(
                            nav.preferences.vehicle == mode ? "\(mode.displayName)（使用中）" : mode.displayName,
                            systemImage: mode.sfSymbolName
                        )
                    }
                }
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: nav.preferences.vehicle.sfSymbolName)
                        .font(.system(size: 18 * btnScale, weight: .bold))
                        .foregroundStyle(theme.routeGlowColor)
                    if theme.isGloveLargeButtonMode {
                        Text(nav.preferences.vehicle.displayName)
                            .font(.system(size: 8, weight: .bold))
                    }
                }
                .frame(width: iconFrameSize, height: iconFrameSize)
                .nkLiquidGlass(theme, cornerRadius: 16)
            }
            .accessibilityLabel("切換車種：目前 \(nav.preferences.vehicle.displayName)")

            // New Req #6: Minimized Cruise Radar icon button (hidden during active route navigation)
            if nav.driveMode != .activeNavigation {
                let cruising = (nav.driveMode == .cruiseRadar)
                hudIconButton(
                    symbol: cruising ? "shield.checkered" : "shield.lefthalf.filled.badge.checkmark",
                    label: cruising ? "停止巡航" : "巡航",
                    tint: cruising ? .green : .primary,
                    highlighted: cruising,
                    action: {
                        if cruising {
                            nav.stopSession()
                        } else {
                            nav.startCruiseRadarMode()
                        }
                    }
                )
            }

            hudIconButton(
                symbol: "video.fill",
                label: "路況",
                tint: .primary,
                highlighted: false,
                action: onOpenCctvNearMe
            )

            hudIconButton(
                symbol: "gearshape.fill",
                label: "設定",
                tint: .primary,
                highlighted: false,
                action: onOpenSettings
            )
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
            Button(nav.isSimulating ? "停止模擬" : "模擬 2x") {
                if nav.isSimulating { nav.stopSimulation() }
                else { nav.startSimulation(multiplier: 2.0) }
            }
            .font(.caption.bold())
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.16), in: Capsule())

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
/// Tapping opens a parallel lane / elevated-surface selector to lock onto the user's actual carriageway!
private struct CurrentRoadFooterStripView: View {
    let nav: NavSessionController
    let theme: ThemeManager

    @State private var showingRoadSwitcher: Bool = false

    private var laneBadgeColor: Color {
        switch nav.currentLaneLabel {
        case "快車道": return .cyan
        case "慢車道": return .mint
        case "高架道路": return .orange
        case "隧道", "地下道": return .indigo
        default: return theme.routeGlowColor
        }
    }

    var body: some View {
        Button {
            Task {
                await nav.refreshParallelRoadOptions()
                showingRoadSwitcher = true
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

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .nkLiquidGlass(theme, cornerRadius: 18)
        }
        .buttonStyle(.plain)
        .confirmationDialog("切換目前行駛道路／車道", isPresented: $showingRoadSwitcher, titleVisibility: .visible) {
            if nav.availableParallelRoadOptions.isEmpty {
                Button("切換至高架道路") {
                    Task { await nav.selectRoadLayerLock(.elevatedOnly) }
                }
                Button("切換至平面道路") {
                    Task { await nav.selectRoadLayerLock(.surfaceOnly) }
                }
                Button("切換至快車道") {
                    Task { await nav.selectRoadLayerLock(.fastLaneOnly) }
                }
                Button("切換至慢車道") {
                    Task { await nav.selectRoadLayerLock(.slowLaneOnly) }
                }
            } else {
                ForEach(nav.availableParallelRoadOptions) { opt in
                    let roadPrefix = opt.roadName.isEmpty ? "" : "\(opt.roadName) • "
                    let suffix = opt.isCurrent ? "（目前）" : ""
                    Button("\(roadPrefix)\(opt.label)\(suffix)") {
                        Task { await nav.selectRoadLayerLock(opt.targetLock) }
                    }
                }
            }

            Button("恢復智慧自動判別") {
                Task { await nav.selectRoadLayerLock(.automatic) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("目前狀態：\(nav.preferences.startLayer.displayBadge)（選擇目標車道後將立即鎖定並重算路線）")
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
