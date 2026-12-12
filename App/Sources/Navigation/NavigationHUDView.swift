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
    @Binding public var isNorthUpCamera: Bool
    public var onOpenSearch: () -> Void
    public var onOpenCctvNearMe: () -> Void
    public var onOpenSettings: () -> Void
    public var onLongPressSettings: () -> Void
    public var onOpenDeveloperDebug: () -> Void
    public var onOpenWaypoints: () -> Void
    public var onInspectEnforcement: ((NKEnforcementDetailItem) -> Void)?

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isLandscape: Bool { verticalSizeClass == .compact }

    public init(
        nav: NavSessionController,
        theme: ThemeManager,
        isFollowingMapCamera: Binding<Bool>,
        isNorthUpCamera: Binding<Bool> = .constant(false),
        onOpenSearch: @escaping () -> Void,
        onOpenCctvNearMe: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onLongPressSettings: @escaping () -> Void = {},
        onOpenDeveloperDebug: @escaping () -> Void = {},
        onOpenWaypoints: @escaping () -> Void = {},
        onInspectEnforcement: ((NKEnforcementDetailItem) -> Void)? = nil
    ) {
        self.nav = nav
        self.theme = theme
        self._isFollowingMapCamera = isFollowingMapCamera
        self._isNorthUpCamera = isNorthUpCamera
        self.onOpenSearch = onOpenSearch
        self.onOpenCctvNearMe = onOpenCctvNearMe
        self.onOpenSettings = onOpenSettings
        self.onLongPressSettings = onLongPressSettings
        self.onOpenDeveloperDebug = onOpenDeveloperDebug
        self.onOpenWaypoints = onOpenWaypoints
        self.onInspectEnforcement = onInspectEnforcement
    }

    public var body: some View {
        Group {
            if isLandscape {
                landscapeHUDLayout
            } else {
                portraitHUDLayout
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var portraitHUDLayout: some View {
        VStack(spacing: 10) {
            // Cruise Radar is now always-on by default with no status badge clutter!
            if nav.driveMode == .activeNavigation {
                TopUnifiedNavAndSpeedBannerCard(nav: nav, theme: theme, compact: false, onInspectEnforcement: onInspectEnforcement)
            } else {
                HStack(alignment: .top, spacing: 8) {
                    if nav.isDeveloperDebugMode {
                        DeveloperDebugStatusPillView(
                            nav: nav,
                            theme: theme,
                            onOpenDebugSheet: onOpenDeveloperDebug
                        )
                    }
                    Spacer(minLength: 0)
                    TopUnifiedNavAndSpeedBannerCard(nav: nav, theme: theme, compact: false, onInspectEnforcement: onInspectEnforcement)
                }
            }

            // Row 2: Developer Debug Pill (when navigating) / `[ 路線彈窗 ]` on Left + `[ 右側按鈕列 ]` on Right
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    if nav.driveMode == .activeNavigation && nav.isDeveloperDebugMode {
                        DeveloperDebugStatusPillView(
                            nav: nav,
                            theme: theme,
                            onOpenDebugSheet: onOpenDeveloperDebug
                        )
                    }
                    LiveRoadContextPillsView(nav: nav, theme: theme)
                    if nav.activeJunctionImage != nil {
                        JunctionRealViewCard(nav: nav, theme: theme, isLandscape: false)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)

                EdgeActionIconRailView(
                    nav: nav,
                    theme: theme,
                    isFollowingMapCamera: $isFollowingMapCamera,
                    isNorthUpCamera: $isNorthUpCamera,
                    compactForLandscape: false,
                    onOpenSearch: onOpenSearch,
                    onOpenCctvNearMe: onOpenCctvNearMe,
                    onOpenSettings: onOpenSettings,
                    onLongPressSettings: onLongPressSettings
                )
            }

            Spacer(minLength: 10)

            if !isFollowingMapCamera {
                RecenterCameraButtonView(theme: theme, isFollowingMapCamera: $isFollowingMapCamera)
            }

            // Mod 7m1: Destination Weather badge swapped to bottom-left above controls
            HStack(alignment: .bottom) {
                EtaWeatherSlotView(nav: nav, theme: theme)
                Spacer(minLength: 0)
            }

            if nav.driveMode == .activeNavigation {
                BottomNavigationControlBarView(nav: nav, theme: theme, onOpenWaypoints: onOpenWaypoints)
            }

            // Item #5 Refinement: Tappable bottom road strip -> strict existence check + Wheel Picker!
            CurrentRoadFooterStripView(nav: nav, theme: theme)
        }
    }

    private var landscapeHUDLayout: some View {
        VStack(spacing: 8) {
            if nav.driveMode == .activeNavigation {
                TopUnifiedNavAndSpeedBannerCard(nav: nav, theme: theme, compact: true, onInspectEnforcement: onInspectEnforcement)
            } else {
                HStack(alignment: .top, spacing: 8) {
                    if nav.isDeveloperDebugMode {
                        DeveloperDebugStatusPillView(
                            nav: nav,
                            theme: theme,
                            onOpenDebugSheet: onOpenDeveloperDebug
                        )
                    }
                    Spacer(minLength: 0)
                    TopUnifiedNavAndSpeedBannerCard(nav: nav, theme: theme, compact: true, onInspectEnforcement: onInspectEnforcement)
                }
            }

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    if nav.driveMode == .activeNavigation && nav.isDeveloperDebugMode {
                        DeveloperDebugStatusPillView(
                            nav: nav,
                            theme: theme,
                            onOpenDebugSheet: onOpenDeveloperDebug
                        )
                    }
                    LiveRoadContextPillsView(nav: nav, theme: theme)
                    if nav.activeJunctionImage != nil {
                        JunctionRealViewCard(nav: nav, theme: theme, isLandscape: true)
                            .frame(maxWidth: 320)
                    }
                    Spacer(minLength: 4)
                    EtaWeatherSlotView(nav: nav, theme: theme)
                    CurrentRoadFooterStripView(nav: nav, theme: theme)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 6) {
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        if !isFollowingMapCamera {
                            RecenterCameraButtonView(theme: theme, isFollowingMapCamera: $isFollowingMapCamera)
                        }
                        if nav.driveMode == .activeNavigation {
                            BottomNavigationControlBarView(nav: nav, theme: theme, onOpenWaypoints: onOpenWaypoints)
                        }
                    }
                }

                EdgeActionIconRailView(
                    nav: nav,
                    theme: theme,
                    isFollowingMapCamera: $isFollowingMapCamera,
                    isNorthUpCamera: $isNorthUpCamera,
                    compactForLandscape: true,
                    onOpenSearch: onOpenSearch,
                    onOpenCctvNearMe: onOpenCctvNearMe,
                    onOpenSettings: onOpenSettings,
                    onLongPressSettings: onLongPressSettings
                )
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

/// Compact Developer Debug indicator pill shown ONLY while Developer Debug Mode is active.
/// Tap to reopen the Debug Console; long-press Settings button again to exit and return to real GPS.
private struct DeveloperDebugStatusPillView: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let onOpenDebugSheet: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if nav.isPickingDebugOriginOnMap {
                Image(systemName: "mappin.and.ellipse")
                    .font(.caption.bold())
                    .foregroundStyle(.orange)
                Text("長按地圖設定虛擬起點")
                    .font(.caption.bold())
                    .foregroundStyle(.orange)
                Button {
                    nav.isPickingDebugOriginOnMap = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Button(action: onOpenDebugSheet) {
                    HStack(spacing: 6) {
                        Image(systemName: "wrench.and.screwdriver.fill")
                            .font(.caption2.bold())
                            .foregroundStyle(.orange)
                        Text(nav.isDeveloperAutoDriving ? "DEV 虛擬巡航中" : "DEV 調試中")
                            .font(.caption.bold())
                            .foregroundStyle(.orange)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.75), lineWidth: 1.5)
        )
        .nkLiquidGlass(theme, cornerRadius: 18, prominent: true)
    }
}

/// v1.0.22: Live offline road-context pills backed by `HSRInfo.dat` (Open Shoulder),
/// `RoadkillInfo.dat` (Wildlife Hazard), `net.extra` (Overhead Height Limit), and `net.highway` (Next Exit/Service Area).
/// Renders zero views when none are active so the map viewport stays completely uncluttered.
private struct LiveRoadContextPillsView: View {
    let nav: NavSessionController
    let theme: ThemeManager

    var body: some View {
        let hasShoulder = nav.openShoulderActive
        let hasRoadkill = nav.roadkillHazardAhead && nav.roadkillDistanceMeters > 0
        let hasHeight = nav.currentHeightLimitMeters > 0
        let hasFacility = !nav.nextHighwayFacilityName.isEmpty && nav.nextHighwayFacilityDistMeters > 0

        if hasShoulder || hasRoadkill || hasHeight || hasFacility {
            VStack(alignment: .leading, spacing: 6) {
                if hasShoulder {
                    HStack(spacing: 6) {
                        Image(systemName: "road.lanes.curved.right")
                            .font(.caption.bold())
                            .foregroundStyle(.green)
                        Text("開放路肩 限速 \(nav.openShoulderSpeedKmh > 0 ? nav.openShoulderSpeedKmh : 60)")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                        if !nav.openShoulderHours.isEmpty {
                            Text(nav.openShoulderHours)
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.green)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.green.opacity(0.75), lineWidth: 1.2)
                    )
                    .nkLiquidGlass(theme, cornerRadius: 14, prominent: true)
                }

                if hasRoadkill {
                    HStack(spacing: 6) {
                        Image(systemName: "pawprint.fill")
                            .font(.caption.bold())
                            .foregroundStyle(.yellow)
                        Text("注意動物出沒 • \(NavigationHUDView.formatDistance(nav.roadkillDistanceMeters))")
                            .font(.caption.bold().monospacedDigit())
                            .foregroundStyle(.yellow)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.yellow.opacity(0.75), lineWidth: 1.2)
                    )
                    .nkLiquidGlass(theme, cornerRadius: 14, prominent: true)
                }

                if hasHeight {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.and.down.square.fill")
                            .font(.caption.bold())
                            .foregroundStyle(.orange)
                        Text(String(format: "限高 %.1f m", nav.currentHeightLimitMeters))
                            .font(.caption.bold().monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.75), lineWidth: 1.2)
                    )
                    .nkLiquidGlass(theme, cornerRadius: 14, prominent: true)
                }

                if hasFacility {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.right.square.fill")
                            .font(.caption.bold())
                            .foregroundStyle(Color(red: 0.25, green: 0.85, blue: 0.55))
                        Text(nav.nextHighwayFacilityName)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(NavigationHUDView.formatDistance(nav.nextHighwayFacilityDistMeters))
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(theme.routeGlowColor)
                            .fixedSize()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .nkLiquidGlass(theme, cornerRadius: 14, prominent: false)
                }
            }
        }
    }
}

private struct JunctionRealViewCard: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let isLandscape: Bool

    var body: some View {
        if let uiImage = nav.activeJunctionImage {
            ZStack(alignment: .topTrailing) {
                // Bug #24 Fix (wireframe Row 2 Left):
                // Occupies full left width beside right-edge button rail cleanly below `[ 道路指向 | 限速時速 ]`,
                // stretching smoothly so 100% of lane arrows & gantries stay visible!
                Image(uiImage: uiImage)
                    .resizable()
                    .frame(maxWidth: .infinity)
                    .frame(height: isLandscape ? 128 : 162)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .nkLiquidGlass(theme, cornerRadius: 20, prominent: true)

                Button {
                    nav.dismissActiveJunctionImage()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.65))
                        .padding(7)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("關閉路口實景圖")
            }
            .transition(AnyTransition.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// Bug #24 Fix (Wireframe Top Band):
/// - Active Navigation: Full-width integrated `[ 道路指向  |  限速 (左側) + 時速 (右側) ]` banner card,
///   with an optional compact enforcement alert bar tucked cleanly along the bottom of the same card.
/// - Browse / Cruise Mode: Compact Top-Right `[ 測速/科技執法 (左擴展) | 限速 (左) + 時速 (右) ]` capsule card.
private struct TopUnifiedNavAndSpeedBannerCard: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let compact: Bool
    let onInspectEnforcement: ((NKEnforcementDetailItem) -> Void)?

    private var btnScale: CGFloat {
        let base: CGFloat = compact ? 0.90 : 1.0
        return theme.isGloveLargeButtonMode ? (base * 1.12) : base
    }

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
        let activeSectionZone = nav.activeSectionSpeedZone
        let effectiveLimit = (activeCam?.speedLimitKmh ?? 0) > 0
            ? (activeCam?.speedLimitKmh ?? 0)
            : ((activeSectionZone?.speedLimitKmh ?? 0) > 0 ? (activeSectionZone?.speedLimitKmh ?? 0) : nav.currentSpeedLimitKmh)
        let tol = theme.overspeedToleranceKmh
        // Req 9m1.2 Fix: Regardless of whether a camera is ahead:
        // normal -> white, within grace -> yellow, over grace -> orange;
        // ONLY when a speed camera IS ahead AND speed exceeds limit + grace -> red banner background!
        let isOverGrace = theme.enableOverspeedWarning && effectiveLimit > 0 && roundedSpeed > (effectiveLimit + tol)
        let isWithinGraceOverspeed = theme.enableOverspeedWarning && effectiveLimit > 0 && roundedSpeed > effectiveLimit && !isOverGrace
        let speedTextColor: Color = isOverGrace ? Color.orange : (isWithinGraceOverspeed ? Color.yellow : Color.white)

        let hasCamAhead = (activeCam != nil)
        let isCamOverspeed = hasCamAhead && theme.enableOverspeedWarning && (activeCam.map { cam in
            cam.speedLimitKmh > 0 && roundedSpeed > (cam.speedLimitKmh + tol)
        } ?? false)
        let cardAlertBackground: Color = isCamOverspeed ? Color.red.opacity(0.84) : Color.clear

        let hasActiveTurnGuidance = (nav.driveMode == .activeNavigation &&
            nav.activeRoute != nil &&
            nav.currentStepIndex < (nav.activeRoute?.steps.count ?? 0))

        VStack(spacing: compact ? 6 : 8) {
            HStack(alignment: .center, spacing: compact ? 10 : 12) {
                // LEFT SLOT: Turn Guidance (`道路指向`) + optional Section Speed Timer/Distance below it,
                // OR Camera Alert / Section Timer in Browse/Cruise
                if hasActiveTurnGuidance,
                   let route = nav.activeRoute,
                   nav.currentStepIndex < route.steps.count {
                    let step = route.steps[nav.currentStepIndex]
                    let maxLaneDisplayMeters: Double = (step.roadFRC <= 1) ? 800.0 : 400.0
                    let showLaneGuidance = (step.maneuver != .depart && step.maneuver != .arrive &&
                        nav.distanceToNextManeuverMeters <= maxLaneDisplayMeters)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: compact ? 8 : 10) {
                            Image(systemName: step.maneuver.sfSymbolName)
                                .font(.system(size: (compact ? 26 : 32) * btnScale, weight: .bold))
                                .foregroundStyle(theme.routeGlowColor)
                                .frame(width: (compact ? 38 : 44) * btnScale, height: (compact ? 38 : 44) * btnScale)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(NavigationHUDView.formatDistance(nav.distanceToNextManeuverMeters))
                                        .font(.system(size: compact ? 20 : 24, weight: .heavy, design: .rounded).monospacedDigit())
                                        .lineLimit(1)
                                    if step.maneuver == .twoStageLeftTurn {
                                        Text("兩段式")
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.orange, in: Capsule())
                                            .foregroundStyle(.black)
                                    }
                                    if nav.isDeadReckoningInTunnel {
                                        Image(systemName: "waveform.path.ecg")
                                            .font(.caption2.bold())
                                            .padding(4)
                                            .background(Color.cyan.opacity(0.28), in: Circle())
                                    }
                                }

                                // Bug #36 Refinement: Balanced 2-line / 0.78 min-scale so long names stay readable instead of shrinking tiny
                                Text(step.roadName.isEmpty ? "繼續行駛" : step.roadName)
                                    .font(compact ? .subheadline.bold() : .headline.bold())
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.78)
                                    .allowsTightening(true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        // Req #48 (v1.0.23): Extend overhead highway signpost across the FULL left column
                        // (directly underneath the big maneuver arrow) so long Taiwan signposts display completely!
                        if let spText = step.signpostText, !spText.isEmpty {
                            overheadSignpostPill(text: spText, style: step.signpostBoardStyle)
                        }

                        // Req #48 & #49 (v1.0.23): Extend per-lane directional arrow strip under the maneuver arrow
                        // using crisp SF Symbols instead of system Unicode arrows!
                        if showLaneGuidance {
                            if !step.laneArrowMasks.isEmpty {
                                laneArrowGuidanceBar(
                                    masks: step.laneArrowMasks,
                                    recommendedMask: step.recommendedLaneMask,
                                    hint: NavSessionController.laneGuidanceText(
                                        laneCount: step.laneCount,
                                        mask: step.recommendedLaneMask
                                    )
                                )
                            } else if let laneHint = NavSessionController.laneGuidanceText(
                                laneCount: step.laneCount,
                                mask: step.recommendedLaneMask
                            ) {
                                Label(laneHint, systemImage: "road.lanes")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(theme.routeGlowColor.opacity(0.24), in: Capsule())
                                    .foregroundStyle(theme.routeGlowColor)
                                    .lineLimit(1)
                            }
                        }

                        // Req 21m1: Below remaining meters & turn guidance, show Timer + Remaining Distance when in Section Speed!
                        if let sectionZone = activeSectionZone {
                            sectionSpeedLeftTimerRow(zone: sectionZone)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    let hasExtraLeftRow = (step.signpostText?.isEmpty == false) || (showLaneGuidance && (!step.laneArrowMasks.isEmpty || step.recommendedLaneMask != 0))
                    Rectangle()
                        .fill(Color.white.opacity(0.24))
                        .frame(width: 1, height: (activeSectionZone != nil ? (compact ? 82 : 98) : (hasExtraLeftRow ? (compact ? 68 : 80) : (compact ? 50 : 62))))
                } else if camOrSectionLeftVisible(activeCam: activeCam, sectionZone: activeSectionZone) {
                    VStack(alignment: .leading, spacing: 6) {
                        if let cam = activeCam {
                            cameraAlertRow(cam: cam, isCamOverspeed: isCamOverspeed)
                                .transition(AnyTransition.asymmetric(
                                    insertion: AnyTransition.move(edge: .trailing).combined(with: .opacity),
                                    removal: .opacity
                                ))
                        }
                        if let sectionZone = activeSectionZone {
                            sectionSpeedLeftTimerRow(zone: sectionZone)
                                .transition(AnyTransition.asymmetric(
                                    insertion: AnyTransition.move(edge: .trailing).combined(with: .opacity),
                                    removal: .opacity
                                ))
                        }
                    }

                    Rectangle()
                        .fill(Color.white.opacity(0.24))
                        .frame(width: 1, height: (activeSectionZone != nil ? 74 : 46) * btnScale)
                }

                // RIGHT SLOT (`限速時速`):
                // Row 1: [目前速限 (左)] + [目前速率 (右)]
                // Row 2 (when in Section Speed, Req 21m1): [區間速限 (左)] + [目前平均速率 (右)]
                VStack(alignment: .trailing, spacing: compact ? 5 : 7) {
                    HStack(spacing: compact ? 8 : 10) {
                        if effectiveLimit > 0 {
                            Text("\(effectiveLimit)")
                                .font(.system(size: (compact ? 17 : 20) * btnScale, weight: .black, design: .rounded))
                                .foregroundStyle(.black)
                                .frame(width: (compact ? 40 : 46) * btnScale, height: (compact ? 40 : 46) * btnScale)
                                .background(Circle().fill(.white))
                                .overlay(Circle().strokeBorder(Color.red, lineWidth: 4.5))
                        }

                        VStack(alignment: .center, spacing: 0) {
                            Text("\(roundedSpeed)")
                                .font(.system(size: (compact ? 28 : 34) * btnScale, weight: .black, design: .rounded).monospacedDigit())
                                .foregroundStyle(speedTextColor)
                            Text("km/h")
                                .font(.caption2.bold())
                                .foregroundStyle(.secondary)
                        }
                        .frame(minWidth: (compact ? 48 : 58) * btnScale)
                    }

                    if let sectionZone = activeSectionZone {
                        sectionSpeedRightLimitsRow(zone: sectionZone)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            // In Active Navigation, show active Speed Camera / Tech Enforcement strip cleanly inside the bottom of the top banner
            if hasActiveTurnGuidance, let cam = activeCam {
                Rectangle()
                    .fill(Color.white.opacity(0.20))
                    .frame(height: 1)

                cameraAlertRow(cam: cam, isCamOverspeed: isCamOverspeed)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(AnyTransition.asymmetric(
                        insertion: AnyTransition.move(edge: .top).combined(with: .opacity),
                        removal: .opacity
                    ))
            }
        }
        .padding(.horizontal, compact ? 12 : 14)
        .padding(.vertical, compact ? 8 : 11)
        .frame(maxWidth: hasActiveTurnGuidance ? .infinity : nil, alignment: .trailing)
        .background(
            cardAlertBackground,
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .nkLiquidGlass(theme, cornerRadius: 24, prominent: hasActiveTurnGuidance || activeCam != nil || activeSectionZone != nil)
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: activeCam?.id)
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: activeSectionZone?.startCameraID)
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: nav.driveMode)
    }

    @ViewBuilder
    private func cameraAlertRow(cam: NKSpeedCameraAlert, isCamOverspeed: Bool) -> some View {
        Button {
            let item = NKEnforcementDetailItem(
                cameraID: cam.id,
                category: cam.category,
                camType: cam.camType,
                speedLimitKmh: cam.speedLimitKmh,
                zoneLengthMeters: cam.extraZoneLengthMeters,
                roadName: cam.roadName,
                distanceMeters: cam.distanceMeters,
                coordinate: cam.coordinate,
                techFlags: cam.techFlags,
                techItemCount: cam.techItemCount,
                techItemsText: cam.techItemsText
            )
            onInspectEnforcement?(item)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: cameraSymbol(for: cam.category))
                    .font(.system(size: 17 * btnScale, weight: .bold))
                    .foregroundStyle(isCamOverspeed ? Color.white : Color.yellow)
                    .frame(width: 28 * btnScale, height: 28 * btnScale)
                    .background(
                        (isCamOverspeed ? Color.orange : Color.orange.opacity(0.24)),
                        in: Circle()
                    )

                HStack(spacing: 6) {
                    Text(cam.categoryLabel)
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(isCamOverspeed ? Color.white : Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Text("\(max(10, Int((cam.distanceMeters / 10.0).rounded() * 10)))m")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(isCamOverspeed ? Color.yellow : theme.routeGlowColor)
                    if cam.speedLimitKmh > 0 {
                        Text("• 限\(cam.speedLimitKmh)")
                            .font(.caption.bold())
                            .foregroundStyle(isCamOverspeed ? Color.white.opacity(0.92) : Color.secondary)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func camOrSectionLeftVisible(activeCam: NKSpeedCameraAlert?, sectionZone: NKSectionSpeedZoneState?) -> Bool {
        activeCam != nil || sectionZone != nil
    }

    /// v1.0.22 & Req #48: Authentic Taiwan Overhead Highway Signpost Pill (`NET/SignpostInfo.dat`)
    /// extending across the full left column beneath the maneuver arrow so full destination text stays legible.
    @ViewBuilder
    private func overheadSignpostPill(text: String, style: UInt8) -> some View {
        let boardColor: Color = (style == 1)
            ? Color(red: 0.055, green: 0.353, blue: 0.212)   // Taiwan Freeway Green (#0E5A36)
            : Color(red: 0.086, green: 0.306, blue: 0.608)   // Expressway / Arterial Blue (#164E9B)
        let fontSize: CGFloat = compact ? 11.5 : 12.5
        let customFont: Font = {
            if let psName = MapDataManager.naviKingFontPostScriptName {
                return .custom(psName, size: fontSize)
            }
            return .system(size: fontSize, weight: .bold)
        }()

        HStack(spacing: 5) {
            Image(systemName: "signpost.right.fill")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.white.opacity(0.92))
            Text(text)
                .font(customFont)
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.82)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(boardColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.white.opacity(0.85), lineWidth: 1.0)
        )
    }

    /// v1.0.22 & Req #49: Per-Lane Directional Arrow Strip (`NET/LaneT.dat` + `LaneCon.dbz`) rendered with
    /// crisp SF Symbols matching the primary navigation maneuver icon instead of thin Unicode glyphs.
    @ViewBuilder
    private func laneArrowGuidanceBar(masks: [UInt16], recommendedMask: UInt8, hint: String?) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(Array(masks.enumerated()), id: \.offset) { idx, mask in
                    let isRec = (recommendedMask & UInt8(1 << min(idx, 7))) != 0
                    let tint: Color = isRec ? theme.routeGlowColor : Color.white.opacity(0.38)
                    laneArrowSymbolView(for: mask, tint: tint)
                        .frame(minWidth: 20, minHeight: 20)
                        .padding(.horizontal, 2)
                        .background(
                            isRec ? theme.routeGlowColor.opacity(0.22) : Color.white.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(isRec ? theme.routeGlowColor.opacity(0.80) : Color.white.opacity(0.12), lineWidth: 0.9)
                        )
                }
            }
            if let hint {
                Text(hint)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(theme.routeGlowColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func laneArrowSymbolView(for mask: UInt16, tint: Color) -> some View {
        let hasStraight = (mask & 0x02) != 0 || (mask & 0x40) != 0
        let hasRight = (mask & 0x08) != 0
        let hasLeft = (mask & 0x20) != 0
        let hasUTurn = (mask & 0x80) != 0

        if hasUTurn {
            Image(systemName: "arrow.uturn.down")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
        } else if hasLeft && hasStraight {
            HStack(spacing: -2) {
                Image(systemName: "arrow.turn.up.left")
                    .font(.system(size: 9.5, weight: .bold))
                Image(systemName: "arrow.up")
                    .font(.system(size: 9.5, weight: .bold))
            }
            .foregroundStyle(tint)
        } else if hasStraight && hasRight {
            HStack(spacing: -2) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 9.5, weight: .bold))
                Image(systemName: "arrow.turn.up.right")
                    .font(.system(size: 9.5, weight: .bold))
            }
            .foregroundStyle(tint)
        } else if hasLeft && hasRight {
            HStack(spacing: -2) {
                Image(systemName: "arrow.turn.up.left")
                    .font(.system(size: 9.5, weight: .bold))
                Image(systemName: "arrow.turn.up.right")
                    .font(.system(size: 9.5, weight: .bold))
            }
            .foregroundStyle(tint)
        } else if hasLeft {
            Image(systemName: "arrow.turn.up.left")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
        } else if hasRight {
            Image(systemName: "arrow.turn.up.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
        } else {
            Image(systemName: "arrow.up")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
        }
    }

    /// Req 21m1: Left side below turn info — Timer icon (`timer`) + elapsed time + remaining distance to End Gate.
    @ViewBuilder
    private func sectionSpeedLeftTimerRow(zone: NKSectionSpeedZoneState) -> some View {
        let elapsedSec = max(0, Int(zone.elapsedSeconds.rounded()))
        let timeStr = String(format: "%d:%02d", elapsedSec / 60, elapsedSec % 60)

        Button {
            onInspectEnforcement?(NKEnforcementDetailItem(
                cameraID: zone.startCameraID,
                category: 2,
                camType: 4,
                speedLimitKmh: zone.speedLimitKmh,
                zoneLengthMeters: zone.zoneLengthMeters,
                roadName: zone.roadName,
                distanceMeters: zone.remainingMeters,
                coordinate: zone.coordinate
            ))
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "timer")
                    .font(.system(size: 13 * btnScale, weight: .bold))
                    .foregroundStyle(.purple)
                    .frame(width: 22 * btnScale, height: 22 * btnScale)
                    .background(Color.purple.opacity(0.22), in: Circle())

                Text(timeStr)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.primary)
                Text("•")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("餘 \(NavigationHUDView.formatDistance(zone.remainingMeters))")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(theme.routeGlowColor)
                if let targetKmh = zone.recommendedTargetSpeedKmh {
                    Text("降速≤\(targetKmh)")
                        .font(.caption2.weight(.black).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.88), in: Capsule())
                        .foregroundStyle(.white)
                        .fixedSize()
                }
            }
            .lineLimit(1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Req 21m1: Right side 2nd row — [區間測速速限 (左)] + [目前平均速率 (右)].
    @ViewBuilder
    private func sectionSpeedRightLimitsRow(zone: NKSectionSpeedZoneState) -> some View {
        let roundedAvg = Int(zone.averageSpeedKmh.rounded())
        let isOverGrace = theme.enableOverspeedWarning && zone.speedLimitKmh > 0 && roundedAvg > (zone.speedLimitKmh + theme.overspeedToleranceKmh)
        let isOverLimit = theme.enableOverspeedWarning && zone.speedLimitKmh > 0 && roundedAvg > zone.speedLimitKmh && !isOverGrace
        let avgColor: Color = isOverGrace ? .orange : (isOverLimit ? .yellow : .green)

        Button {
            onInspectEnforcement?(NKEnforcementDetailItem(
                cameraID: zone.startCameraID,
                category: 2,
                camType: 4,
                speedLimitKmh: zone.speedLimitKmh,
                zoneLengthMeters: zone.zoneLengthMeters,
                roadName: zone.roadName,
                distanceMeters: zone.remainingMeters,
                coordinate: zone.coordinate
            ))
        } label: {
            HStack(spacing: compact ? 8 : 10) {
                if zone.speedLimitKmh > 0 {
                    Text("\(zone.speedLimitKmh)")
                        .font(.system(size: (compact ? 13 : 15) * btnScale, weight: .black, design: .rounded))
                        .foregroundStyle(.black)
                        .frame(width: (compact ? 32 : 36) * btnScale, height: (compact ? 32 : 36) * btnScale)
                        .background(Circle().fill(.white))
                        .overlay(Circle().strokeBorder(Color.purple, lineWidth: 3.5))
                } else {
                    Image(systemName: "timer")
                        .font(.system(size: 14 * btnScale, weight: .bold))
                        .foregroundStyle(.purple)
                }

                VStack(alignment: .center, spacing: 0) {
                    Text("\(roundedAvg)")
                        .font(.system(size: (compact ? 20 : 24) * btnScale, weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(avgColor)
                    Text("均速")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: (compact ? 48 : 58) * btnScale)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

/// Streamlined Trailing-Edge Liquid Glass Icon Rail (Cruise Radar always-on by default):
/// 1. 設定 (長按切換開發者調試)  2. CCTV  3. 搜尋  4. 改變模式 (downward drawer)  5. 指北針 (正北 / 前進方向切換)
private struct EdgeActionIconRailView: View {
    let nav: NavSessionController
    let theme: ThemeManager
    @Binding var isFollowingMapCamera: Bool
    @Binding var isNorthUpCamera: Bool
    let compactForLandscape: Bool
    let onOpenSearch: () -> Void
    let onOpenCctvNearMe: () -> Void
    let onOpenSettings: () -> Void
    let onLongPressSettings: () -> Void

    @State private var isVehicleDrawerExpanded: Bool = false

    private var btnScale: CGFloat {
        let base: CGFloat = compactForLandscape ? 0.84 : 1.0
        return theme.isGloveLargeButtonMode ? (base * 1.15) : base
    }
    private var iconFrameSize: CGFloat { 44 * btnScale }

    private var otherVehicleModes: [NKVehicleMode] {
        NKVehicleMode.allCases.filter { $0 != nav.preferences.vehicle }
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: compactForLandscape ? 6 : 9) {
            // 1. 設定（點擊開設定中心；長按 0.65 秒進入／再次長按退出開發者調試並回到原定位點）
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 2) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 18 * btnScale, weight: .semibold))
                        .foregroundStyle(nav.isDeveloperDebugMode ? Color.orange : Color.primary)
                    if theme.isGloveLargeButtonMode {
                        Text("設定").font(.system(size: 9, weight: .bold))
                    }
                }
                .frame(width: iconFrameSize, height: iconFrameSize)

                if nav.isDeveloperDebugMode {
                    Text("DEV")
                        .font(.system(size: 7, weight: .black))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 3.5)
                        .padding(.vertical, 1)
                        .background(Color.orange, in: Capsule())
                        .offset(x: -2, y: 2)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(nav.isDeveloperDebugMode ? Color.orange.opacity(0.90) : Color.clear, lineWidth: 2.0)
            )
            .nkLiquidGlass(theme, cornerRadius: 16, prominent: nav.isDeveloperDebugMode)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .onTapGesture {
                collapseVehicleDrawerIfNeeded()
                onOpenSettings()
            }
            .highPriorityGesture(
                LongPressGesture(minimumDuration: 0.65).onEnded { _ in
                    collapseVehicleDrawerIfNeeded()
                    onLongPressSettings()
                }
            )
            .accessibilityLabel(nav.isDeveloperDebugMode ? "設定（開發者調試中，長按退出並還原定位）" : "設定（長按進入開發者調試）")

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

            // 3. 搜尋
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

            // 6. 指北針 (New Req #13: Toggles between North-Up and Heading-Up travel direction!)
            // Note: Keep MLNMapView camera state updates OUTSIDE SwiftUI withAnimation transactions so MapLibre
            // camera interpolation is never overridden by a SwiftUI CATransaction frame!
            Button {
                collapseVehicleDrawerIfNeeded()
                isNorthUpCamera.toggle()
                isFollowingMapCamera = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    VStack(spacing: 1) {
                        Image(systemName: isNorthUpCamera ? "location.north.fill" : "safari.fill")
                            .font(.system(size: 18 * btnScale, weight: .bold))
                            .foregroundStyle(isNorthUpCamera ? Color.cyan : theme.routeGlowColor)
                            .rotationEffect(.degrees(isNorthUpCamera ? 0.0 : -nav.currentHeading))
                        Text(isNorthUpCamera ? "正北" : "車頭")
                            .font(.system(size: 8.5 * btnScale, weight: .heavy))
                            .foregroundStyle(isNorthUpCamera ? Color.cyan : Color.secondary)
                    }
                    .frame(width: iconFrameSize, height: iconFrameSize)

                    if isNorthUpCamera {
                        Text("N")
                            .font(.system(size: 8, weight: .black))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.red, in: Capsule())
                            .offset(x: -3, y: 3)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(isNorthUpCamera ? Color.cyan.opacity(0.90) : Color.clear, lineWidth: 2.0)
                )
                .nkLiquidGlass(theme, cornerRadius: 16, prominent: isNorthUpCamera)
                .animation(.spring(response: 0.32, dampingFraction: 0.82), value: isNorthUpCamera)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isNorthUpCamera ? "指北針：正北朝上，點擊切換回前進方向" : "指北針：朝向前進方向，點擊切換朝向正北")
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
    let onOpenWaypoints: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                let mins = max(1, Int(nav.remainingDurationSeconds / 60))
                Text("預計 \(mins) 分鐘 • 剩餘 \(NavigationHUDView.formatDistance(nav.remainingDistanceMeters))")
                    .font(.subheadline.bold().monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                HStack(spacing: 4) {
                    if !nav.waypoints.isEmpty {
                        Text("含 \(nav.waypoints.count) 中途點 •")
                            .font(.caption2.bold())
                            .foregroundStyle(.orange)
                    }
                    Text(nav.destinationName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if nav.isDeveloperDebugMode {
                Button(action: onOpenWaypoints) {
                    Image(systemName: "plus.circle.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(.orange)
                        .padding(7)
                        .background(Color.orange.opacity(0.18), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("加入中途點")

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
            } else {
                // Req #50 (v1.0.24): Normal mode replaces Simulation with "加入中途點" button!
                Button(action: onOpenWaypoints) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus.circle.fill")
                            .font(.caption.bold())
                            .foregroundStyle(.orange)
                        Text(nav.waypoints.isEmpty ? "加入中途點" : "中途點 (\(nav.waypoints.count))")
                            .font(.caption.bold())
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(0.20), in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(Color.orange.opacity(0.55), lineWidth: 1.0)
                    )
                }
                .buttonStyle(.plain)
            }

            Button("結束") { nav.stopSession() }
                .font(.subheadline.bold())
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.85), in: Capsule())
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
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
        case "快速道路": return .blue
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
                HStack(spacing: 7) {
                    if !nav.currentRouteNumber.isEmpty {
                        routeShieldBadge(nav.currentRouteNumber)
                    } else {
                        Image(systemName: "road.lanes")
                            .font(.caption.bold())
                            .foregroundStyle(theme.routeGlowColor)
                        if !nav.currentAdminDistrict.isEmpty {
                            Text(nav.currentAdminDistrict)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }

                    Text(nav.currentRoadName.isEmpty ? "定位道路中..." : nav.currentRoadName)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .allowsTightening(true)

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
                        Text(nav.currentNearbyDoorplate)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    }

                    if !nav.currentRouteNumber.isEmpty,
                       let rightBadge = routeDirectionAndMileageText {
                        Text("•")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(rightBadge)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(theme.routeGlowColor)
                            .fixedSize()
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

    private var routeDirectionAndMileageText: String? {
        var parts: [String] = []
        if !nav.currentRouteDirection.isEmpty {
            parts.append(nav.currentRouteDirection)
        }
        if let km = nav.currentRouteMileageKm {
            parts.append(String(format: "%.1fK", km))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    @ViewBuilder
    private func routeShieldBadge(_ number: String) -> some View {
        let bg: Color = {
            if number.hasPrefix("國道") { return Color.green }
            if number.hasPrefix("台") { return Color.red }
            return Color.indigo
        }()
        Text(number)
            .font(.system(size: 10, weight: .black))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(bg, in: Capsule())
            .fixedSize()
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
    @Previewable @State var northUp = false
    let deps = NKAppDependencies(inMemoryPreview: true)
    ZStack {
        Color(hex: "#0B111E").ignoresSafeArea()
        NavigationHUDView(
            nav: deps.navSession,
            theme: deps.themeManager,
            isFollowingMapCamera: $following,
            isNorthUpCamera: $northUp,
            onOpenSearch: {},
            onOpenCctvNearMe: {},
            onOpenSettings: {}
        )
    }
    .modelContainer(deps.modelContainer)
}
