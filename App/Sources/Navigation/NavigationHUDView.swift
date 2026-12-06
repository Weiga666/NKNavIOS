import SwiftUI
import SwiftData
import UIKit
import NKMapCoreSwift

/// Portrait & Landscape Adaptive iOS 26 Liquid Glass Navigation & Cruise HUD.
///
/// Stage 5 Hardening (`SWUI-01` & `SWUI-02` Fix):
/// - Decomposed into dedicated child `View` structs so 10Hz `@Observable` mutations (`currentSpeedKmh`,
///   `distanceToNextManeuverMeters`, `remainingDistanceMeters`) ONLY re-evaluate their respective leaf subviews,
///   eliminating 10Hz full-HUD invalidation storms!
/// - Displays pre-decoded `nav.activeJunctionImage` (`UIImage?`) instead of calling `UIImage(data:)` inside `body`!
/// - Uses read-only `let` references instead of unnecessary `@Bindable` wrappers.
public struct NavigationHUDView: View {
    public let nav: NavSessionController
    public let theme: ThemeManager
    @Binding public var isFollowingMapCamera: Bool
    public var onOpenSearch: () -> Void
    public var onOpenVoiceStudio: () -> Void
    public var onOpenTripBlackBox: () -> Void
    public var onOpenCctvNearMe: () -> Void
    public var onOpenSettings: () -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isLandscape: Bool { verticalSizeClass == .compact }

    public init(
        nav: NavSessionController,
        theme: ThemeManager,
        isFollowingMapCamera: Binding<Bool>,
        onOpenSearch: @escaping () -> Void,
        onOpenVoiceStudio: @escaping () -> Void,
        onOpenTripBlackBox: @escaping () -> Void,
        onOpenCctvNearMe: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.nav = nav
        self.theme = theme
        self._isFollowingMapCamera = isFollowingMapCamera
        self.onOpenSearch = onOpenSearch
        self.onOpenVoiceStudio = onOpenVoiceStudio
        self.onOpenTripBlackBox = onOpenTripBlackBox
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
            TopTurnGuidanceCardView(nav: nav, theme: theme, onOpenSearch: onOpenSearch)

            // Bug #3 Fix: Dedicated non-overlapping top-docked slot for 800x480 Junction Real View!
            // Never covers the bottom speedometer, speed limit, camera alert, or center vehicle puck!
            if nav.activeJunctionImage != nil {
                JunctionRealViewCard(nav: nav, theme: theme, isLandscape: false)
            } else {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 10) {
                        VehicleSelectorPillView(nav: nav, theme: theme, isLandscape: false)
                        SmartLayerSwitchSlotView(nav: nav, theme: theme)
                        EtaWeatherSlotView(nav: nav, theme: theme)
                    }
                    Spacer()
                    QuickActionRailView(
                        theme: theme,
                        onOpenCctvNearMe: onOpenCctvNearMe,
                        onOpenVoiceStudio: onOpenVoiceStudio,
                        onOpenTripBlackBox: onOpenTripBlackBox,
                        onOpenSettings: onOpenSettings
                    )
                }
            }

            Spacer(minLength: 16)

            if !isFollowingMapCamera {
                RecenterCameraButtonView(theme: theme, isFollowingMapCamera: $isFollowingMapCamera)
            }

            HStack(alignment: .bottom) {
                SpeedAndLimitClusterView(nav: nav, theme: theme)
                Spacer()
                ApproachingCameraSlotView(nav: nav, theme: theme)
            }

            BottomSessionControlBarView(nav: nav, theme: theme)
            CurrentRoadFooterStripView(nav: nav, theme: theme)
        }
    }

    private var landscapeHUDLayout: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                TopTurnGuidanceCardView(nav: nav, theme: theme, onOpenSearch: onOpenSearch)
                if nav.activeJunctionImage != nil {
                    JunctionRealViewCard(nav: nav, theme: theme, isLandscape: true)
                } else {
                    SmartLayerSwitchSlotView(nav: nav, theme: theme)
                }
                Spacer(minLength: 8)
                HStack(spacing: 12) {
                    SpeedAndLimitClusterView(nav: nav, theme: theme)
                    ApproachingCameraSlotView(nav: nav, theme: theme)
                }
                CurrentRoadFooterStripView(nav: nav, theme: theme)
            }
            .frame(maxWidth: 360)

            Spacer()

            VStack(alignment: .trailing, spacing: 10) {
                HStack(spacing: 8) {
                    EtaWeatherSlotView(nav: nav, theme: theme)
                    VehicleSelectorPillView(nav: nav, theme: theme, isLandscape: true)
                }
                Spacer()
                if !isFollowingMapCamera {
                    RecenterCameraButtonView(theme: theme, isFollowingMapCamera: $isFollowingMapCamera)
                }
                QuickActionRailView(
                    theme: theme,
                    onOpenCctvNearMe: onOpenCctvNearMe,
                    onOpenVoiceStudio: onOpenVoiceStudio,
                    onOpenTripBlackBox: onOpenTripBlackBox,
                    onOpenSettings: onOpenSettings
                )
                BottomSessionControlBarView(nav: nav, theme: theme)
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
    let onOpenSearch: () -> Void

    private var btnScale: CGFloat { theme.isGloveLargeButtonMode ? 1.22 : 1.0 }

    var body: some View {
        if nav.driveMode == .activeNavigation,
           let route = nav.activeRoute,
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
        } else {
            Button(action: onOpenSearch) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.title3.bold())
                        .foregroundStyle(theme.routeGlowColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(nav.driveMode == .cruiseRadar ? "巡航測速中：\(nav.currentRoadName)" : "搜尋門牌、路口或內嵌 Google 地圖")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("\(nav.preferences.vehicle.displayName)路權 • 離線 668 萬門牌就緒")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13 * btnScale)
                .nkLiquidGlass(theme, cornerRadius: 24)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct VehicleSelectorPillView: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let isLandscape: Bool

    private var btnScale: CGFloat { theme.isGloveLargeButtonMode ? 1.22 : 1.0 }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(NKVehicleMode.allCases) { mode in
                let active = (nav.preferences.vehicle == mode)
                Button {
                    nav.setVehicleMode(mode)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode.sfSymbolName)
                        if active || !isLandscape {
                            Text(mode.displayName)
                                .font(.caption.bold())
                        }
                    }
                    .padding(.horizontal, 11 * btnScale)
                    .padding(.vertical, 8 * btnScale)
                    .background(
                        active ? theme.routeGlowColor.opacity(0.88) : Color.clear,
                        in: Capsule()
                    )
                    .foregroundStyle(active ? Color.black : Color.primary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .nkLiquidGlass(theme, cornerRadius: 28)
    }
}

private struct SmartLayerSwitchSlotView: View {
    let nav: NavSessionController
    let theme: ThemeManager

    private var btnScale: CGFloat { theme.isGloveLargeButtonMode ? 1.22 : 1.0 }

    var body: some View {
        if nav.showParallelLayerSwitchButton {
            Button {
                Task { await nav.switchParallelRoadLayer() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.up.and.down.square.fill")
                        .font(.system(size: 24 * btnScale, weight: .bold))
                        .foregroundStyle(.yellow)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(nav.isOnElevatedRoad ? "目前：高架道路" : "目前：平面道路")
                            .font(.subheadline.bold())
                        Text(nav.isOnElevatedRoad ? "點一下瞬切『平面』" : "點一下瞬切『高架』")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16 * btnScale)
                .padding(.vertical, 12 * btnScale)
                .nkLiquidGlass(theme, cornerRadius: 22, prominent: true)
            }
            .buttonStyle(.plain)
            .transition(.move(edge: .leading).combined(with: .opacity))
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

private struct SpeedAndLimitClusterView: View {
    let nav: NavSessionController
    let theme: ThemeManager

    private var btnScale: CGFloat { theme.isGloveLargeButtonMode ? 1.22 : 1.0 }

    var body: some View {
        let roundedSpeed = Int(nav.currentSpeedKmh.rounded())
        let limit = nav.currentSpeedLimitKmh
        let over = limit > 0 && roundedSpeed > limit

        HStack(spacing: 12) {
            VStack(spacing: 0) {
                Text("\(roundedSpeed)")
                    .font(.system(size: 36 * btnScale, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(over ? Color.red : Color.primary)
                Text("km/h")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
            }
            .frame(width: 78 * btnScale, height: 78 * btnScale)

            if limit > 0 {
                Text("\(limit)")
                    .font(.system(size: 22 * btnScale, weight: .black, design: .rounded))
                    .foregroundStyle(.black)
                    .frame(width: 52 * btnScale, height: 52 * btnScale)
                    .background(Circle().fill(.white))
                    .overlay(Circle().strokeBorder(Color.red, lineWidth: 5.5))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .nkLiquidGlass(theme, cornerRadius: 28)
    }
}

private struct ApproachingCameraSlotView: View {
    let nav: NavSessionController
    let theme: ThemeManager

    private var btnScale: CGFloat { theme.isGloveLargeButtonMode ? 1.22 : 1.0 }

    var body: some View {
        if let cam = nav.approachingCameras.first {
            HStack(spacing: 10) {
                Image(systemName: "camera.metering.spot")
                    .font(.title2.bold())
                    .foregroundStyle(cam.isOverspeed ? .white : .yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(cam.categoryLabel) \(Int(cam.distanceMeters))m")
                        .font(.headline.monospacedDigit())
                    Text(cam.speedLimitKmh > 0 ? "限速 \(cam.speedLimitKmh) km/h" : "路口科技執法")
                        .font(.caption.bold())
                }
            }
            .padding(.horizontal, 14 * btnScale)
            .padding(.vertical, 12 * btnScale)
            .background(
                cam.isOverspeed ? Color.red.opacity(0.86) : Color.clear,
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .nkLiquidGlass(theme, cornerRadius: 22, prominent: true)
        }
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

private struct QuickActionRailView: View {
    let theme: ThemeManager
    let onOpenCctvNearMe: () -> Void
    let onOpenVoiceStudio: () -> Void
    let onOpenTripBlackBox: () -> Void
    let onOpenSettings: () -> Void

    private var btnScale: CGFloat { theme.isGloveLargeButtonMode ? 1.22 : 1.0 }

    var body: some View {
        VStack(spacing: 10) {
            hudIconButton(symbol: "video.fill", label: "CCTV", action: onOpenCctvNearMe)
            hudIconButton(symbol: "waveform.badge.mic", label: "語音包", action: onOpenVoiceStudio)
            hudIconButton(symbol: "gauge.with.dots.needle.67percent", label: "黑盒子", action: onOpenTripBlackBox)
            hudIconButton(symbol: "slider.horizontal.3", label: "主題設定", action: onOpenSettings)
        }
    }

    private func hudIconButton(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 18 * btnScale, weight: .semibold))
                if theme.isGloveLargeButtonMode {
                    Text(label).font(.system(size: 9, weight: .bold))
                }
            }
            .frame(width: 48 * btnScale, height: 48 * btnScale)
            .nkLiquidGlass(theme, cornerRadius: 16)
        }
        .buttonStyle(.plain)
    }
}

private struct BottomSessionControlBarView: View {
    let nav: NavSessionController
    let theme: ThemeManager

    private var btnScale: CGFloat { theme.isGloveLargeButtonMode ? 1.22 : 1.0 }

    var body: some View {
        HStack(spacing: 12) {
            switch nav.driveMode {
            case .idle:
                Button {
                    nav.startCruiseRadarMode()
                } label: {
                    Label("啟動純巡航測速", systemImage: "shield.lefthalf.filled.badge.checkmark")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 18 * btnScale)
                        .padding(.vertical, 13 * btnScale)
                        .nkLiquidGlass(theme, cornerRadius: 22, prominent: true)
                }
                .buttonStyle(.plain)

            case .cruiseRadar:
                Label("純巡航測速紀錄中 • \(nav.currentRoadName)", systemImage: "record.circle.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(.green)
                Spacer()
                Button("結束巡航") { nav.stopSession() }
                    .font(.subheadline.bold())
                    .foregroundStyle(.red)

            case .activeNavigation:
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
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .nkLiquidGlass(theme, cornerRadius: 24)
    }
}

/// Item #5 Enhancement: Compact bottom road-status strip showing Current Road Name,
/// Fast/Slow/Elevated lane badge (when applicable), and Nearest Doorplate (`鄰近 XX 號`) from `addr.dbz -> net2hn`.
private struct CurrentRoadFooterStripView: View {
    let nav: NavSessionController
    let theme: ThemeManager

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

            if !nav.currentNearbyDoorplate.isEmpty {
                Text("•")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("鄰近 \(nav.currentNearbyDoorplate)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .nkLiquidGlass(theme, cornerRadius: 18)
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
            onOpenVoiceStudio: {},
            onOpenTripBlackBox: {},
            onOpenCctvNearMe: {},
            onOpenSettings: {}
        )
    }
    .modelContainer(deps.modelContainer)
}
