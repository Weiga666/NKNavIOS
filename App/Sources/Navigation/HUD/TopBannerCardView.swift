import SwiftUI
import NKMapCoreSwift

/// Bug #24 & Audit #2 (v1.0.25) Granularly Isolated Top Unified Banner Card:
/// - `TopUnifiedNavAndSpeedBannerCard` NEVER reads `nav.currentSpeedKmh` directly!
/// - High-frequency speed ticks (`49 <-> 50 km/h`) ONLY invalidate `TopSpeedAndLimitClusterView` (and the tiny
///   overspeed tint background when a camera is active), leaving the left turn icon, `DFPLiHei-Md` overhead signpost,
///   and SF Symbols lane arrow strip completely untouched with zero redundant SwiftUI diffs!
struct TopUnifiedNavAndSpeedBannerCard: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let compact: Bool
    let onInspectEnforcement: ((NKEnforcementDetailItem) -> Void)?
    var onLongPressSpeedometer: (() -> Void)? = nil

    private var btnScale: CGFloat {
        let base: CGFloat = compact ? 0.90 : 1.0
        return theme.isGloveLargeButtonMode ? (base * 1.12) : base
    }

    var body: some View {
        let activeCam = nav.approachingCameras.first
        let activeSectionZone = nav.activeSectionSpeedZone
        let hasActiveTurnGuidance = (nav.driveMode == .activeNavigation &&
            nav.activeRoute != nil &&
            nav.currentStepIndex < (nav.activeRoute?.steps.count ?? 0))

        VStack(spacing: compact ? 6 : 8) {
            HStack(alignment: .center, spacing: compact ? 10 : 12) {
                // LEFT SLOT: Turn Guidance (`道路指向`) OR Browse/Cruise Camera + Section Timer
                if hasActiveTurnGuidance,
                   let route = nav.activeRoute,
                   nav.currentStepIndex < route.steps.count {
                    let step = route.steps[nav.currentStepIndex]
                    let maxLaneDisplayMeters: Double = (step.roadFRC <= 1) ? 800.0 : 400.0
                    let showLaneGuidance = (step.maneuver != .depart && step.maneuver != .arrive &&
                        nav.distanceToNextManeuverMeters <= maxLaneDisplayMeters)

                    TopLeftTurnGuidanceView(
                        nav: nav,
                        theme: theme,
                        step: step,
                        showLaneGuidance: showLaneGuidance,
                        activeSectionZone: activeSectionZone,
                        compact: compact,
                        btnScale: btnScale,
                        onInspectEnforcement: onInspectEnforcement
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)

                    let hasExtraLeftRow = (step.signpostText?.isEmpty == false) ||
                        (showLaneGuidance && (!step.laneArrowMasks.isEmpty || step.recommendedLaneMask != 0))
                    Rectangle()
                        .fill(Color.white.opacity(0.24))
                        .frame(
                            width: 1,
                            height: activeSectionZone != nil
                                ? (compact ? 82 : 98)
                                : (hasExtraLeftRow ? (compact ? 68 : 80) : (compact ? 50 : 62))
                        )
                } else if activeCam != nil || activeSectionZone != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        if let cam = activeCam {
                            TopCameraAlertRowView(
                                nav: nav,
                                theme: theme,
                                cam: cam,
                                btnScale: btnScale,
                                onInspectEnforcement: onInspectEnforcement
                            )
                            .transition(AnyTransition.asymmetric(
                                insertion: AnyTransition.move(edge: .trailing).combined(with: .opacity),
                                removal: .opacity
                            ))
                        }
                        if let sectionZone = activeSectionZone {
                            TopSectionSpeedLeftTimerRow(
                                zone: sectionZone,
                                theme: theme,
                                btnScale: btnScale,
                                onInspectEnforcement: onInspectEnforcement
                            )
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

                // RIGHT SLOT (`限速時速`): Observation-isolated speedometer cluster (Audit #2 + Easter Egg #1 HUD Mirror)
                TopSpeedAndLimitClusterView(
                    nav: nav,
                    theme: theme,
                    compact: compact,
                    btnScale: btnScale,
                    onInspectEnforcement: onInspectEnforcement,
                    onLongPressSpeedometer: onLongPressSpeedometer
                )
            }

            // In Active Navigation, show active Speed Camera / Tech Enforcement strip cleanly inside bottom of top banner
            if hasActiveTurnGuidance, let cam = activeCam {
                Rectangle()
                    .fill(Color.white.opacity(0.20))
                    .frame(height: 1)

                TopCameraAlertRowView(
                    nav: nav,
                    theme: theme,
                    cam: cam,
                    btnScale: btnScale,
                    onInspectEnforcement: onInspectEnforcement
                )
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
        .background {
            TopBannerOverspeedTintBackground(
                nav: nav,
                theme: theme,
                activeCam: activeCam,
                activeSectionZone: activeSectionZone
            )
        }
        .nkLiquidGlass(theme, cornerRadius: 24, prominent: hasActiveTurnGuidance || activeCam != nil || activeSectionZone != nil)
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: activeCam?.id)
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: activeSectionZone?.startCameraID)
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: nav.driveMode)
    }
}

/// Audit #2 (v1.0.25) & Req #56 (v1.0.26): Tiny background-only observer that turns the banner red ONLY when:
/// 1. Approaching an ordinary speed-enforced camera (`camType != 4`) above `limit + tolerance`, OR
/// 2. Approaching the END gate of an active Section Speed zone (`remainingMeters <= max(350m, v * 12s)`) while
///    average speed still exceeds `limit + tolerance`.
/// Approaching or entering a Section Speed Start Gate (`camType == 4`) NEVER turns the banner red!
private struct TopBannerOverspeedTintBackground: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let activeCam: NKSpeedCameraAlert?
    let activeSectionZone: NKSectionSpeedZoneState?

    var body: some View {
        let tol = theme.overspeedToleranceKmh
        let roundedSpeed = Int(nav.currentSpeedKmh.rounded())
        let ordinaryCamOverspeed: Bool = {
            guard theme.enableOverspeedWarning,
                  let cam = activeCam,
                  cam.camType != 4,
                  cam.speedLimitKmh > 0 else { return false }
            return roundedSpeed > (cam.speedLimitKmh + tol)
        }()
        let sectionExitOverspeed: Bool = {
            guard theme.enableOverspeedWarning,
                  let zone = activeSectionZone,
                  zone.speedLimitKmh > 0,
                  zone.traveledMeters >= 120.0,
                  zone.averageSpeedKmh > Double(zone.speedLimitKmh + tol) else { return false }
            let speedMps = max(0.0, nav.currentSpeedKmh / 3.6)
            let endWarnDist = max(350.0, speedMps * 12.0)
            return zone.remainingMeters <= endWarnDist
        }()

        if ordinaryCamOverspeed || sectionExitOverspeed {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.red.opacity(0.84))
        }
    }
}

/// Audit #2 (v1.0.25): Independently observed right-side Speed Limit + Live Speedometer + Section Speed Average cluster.
/// High-frequency `nav.currentSpeedKmh` changes stay 100% localized inside this lightweight view!
private struct TopSpeedAndLimitClusterView: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let compact: Bool
    let btnScale: CGFloat
    let onInspectEnforcement: ((NKEnforcementDetailItem) -> Void)?
    let onLongPressSpeedometer: (() -> Void)?

    var body: some View {
        let roundedSpeed = Int(nav.currentSpeedKmh.rounded())
        let activeCam = nav.approachingCameras.first
        let activeSectionZone = nav.activeSectionSpeedZone
        let effectiveLimit = (activeCam?.speedLimitKmh ?? 0) > 0
            ? (activeCam?.speedLimitKmh ?? 0)
            : ((activeSectionZone?.speedLimitKmh ?? 0) > 0 ? (activeSectionZone?.speedLimitKmh ?? 0) : nav.currentSpeedLimitKmh)
        let tol = theme.overspeedToleranceKmh
        // Req 9m1.2: normal -> white, within grace -> yellow, over grace -> orange
        let isOverGrace = theme.enableOverspeedWarning && effectiveLimit > 0 && roundedSpeed > (effectiveLimit + tol)
        let isWithinGraceOverspeed = theme.enableOverspeedWarning && effectiveLimit > 0 && roundedSpeed > effectiveLimit && !isOverGrace
        let speedTextColor: Color = isOverGrace ? Color.orange : (isWithinGraceOverspeed ? Color.yellow : Color.white)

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
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 0.65) {
                    onLongPressSpeedometer?()
                }
            }

            if let sectionZone = activeSectionZone {
                sectionSpeedRightLimitsRow(zone: sectionZone)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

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
                    let graceLimit = zone.speedLimitKmh + theme.overspeedToleranceKmh
                    if let recExact = zone.recommendedExactSpeedKmh ?? (zone.speedLimitKmh > 0 ? graceLimit : nil) {
                        let recColor: Color = {
                            if zone.speedLimitKmh > 0 && recExact < zone.speedLimitKmh {
                                return isOverGrace ? .red : .orange
                            }
                            if zone.speedLimitKmh > 0 && recExact < graceLimit {
                                return .yellow
                            }
                            return .cyan
                        }()
                        HStack(spacing: 1) {
                            Text("\(roundedAvg)")
                                .foregroundStyle(avgColor)
                            Text("/")
                                .foregroundStyle(.secondary)
                            Text("\(recExact)")
                                .foregroundStyle(recColor)
                        }
                        .font(.system(size: (compact ? 17 : 20) * btnScale, weight: .black, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                        Text(theme.tr("均速/建議", "Avg / Rec"))
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(roundedAvg)")
                            .font(.system(size: (compact ? 20 : 24) * btnScale, weight: .black, design: .rounded).monospacedDigit())
                            .foregroundStyle(avgColor)
                        Text(theme.tr("均速", "Avg"))
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minWidth: (compact ? 54 : 66) * btnScale)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Left turn guidance column (zero dependency on `nav.currentSpeedKmh`!).
private struct TopLeftTurnGuidanceView: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let step: NKRouteStep
    let showLaneGuidance: Bool
    let activeSectionZone: NKSectionSpeedZoneState?
    let compact: Bool
    let btnScale: CGFloat
    let onInspectEnforcement: ((NKEnforcementDetailItem) -> Void)?

    var body: some View {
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
                            Text(theme.tr("兩段式", "2-Stage"))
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

                    Text(step.roadName.isEmpty ? theme.tr("繼續行駛", "Continue") : step.roadName)
                        .font(compact ? .subheadline.bold() : .headline.bold())
                        .lineLimit(2)
                        .minimumScaleFactor(0.78)
                        .allowsTightening(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Req #48: Full-width overhead highway signpost pill beneath the big maneuver arrow
            if let spText = step.signpostText, !spText.isEmpty {
                overheadSignpostPill(text: spText, style: step.signpostBoardStyle)
            }

            // Req #48 & #49: Full-width SF Symbols per-lane directional arrow strip
            if showLaneGuidance {
                if !step.laneArrowMasks.isEmpty {
                    laneArrowGuidanceBar(
                        masks: step.laneArrowMasks,
                        recommendedMask: step.recommendedLaneMask,
                        hint: NKAppLocalizer.laneGuidanceHint(
                            laneCount: Int(step.laneCount),
                            mask: step.recommendedLaneMask,
                            lang: theme.appLanguage
                        )
                    )
                } else if let laneHint = NKAppLocalizer.laneGuidanceHint(
                    laneCount: Int(step.laneCount),
                    mask: step.recommendedLaneMask,
                    lang: theme.appLanguage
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

            if let sectionZone = activeSectionZone {
                TopSectionSpeedLeftTimerRow(
                    zone: sectionZone,
                    theme: theme,
                    btnScale: btnScale,
                    onInspectEnforcement: onInspectEnforcement
                )
            }
        }
    }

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

    @ViewBuilder
    private func laneArrowGuidanceBar(masks: [UInt16], recommendedMask: UInt8, hint: String?) -> some View {
        let stackHintBelow = masks.count >= 5
        let boxMinSize: CGFloat = masks.count >= 6 ? 18 : 20
        let laneRow = HStack(spacing: masks.count >= 6 ? 2.5 : 3) {
            ForEach(Array(masks.enumerated()), id: \.offset) { idx, mask in
                let isRec = (recommendedMask & UInt8(1 << min(idx, 7))) != 0
                let tint: Color = isRec ? theme.routeGlowColor : Color.white.opacity(0.38)
                laneArrowSymbolView(for: mask, tint: tint)
                    .frame(minWidth: boxMinSize, minHeight: boxMinSize)
                    .padding(.horizontal, masks.count >= 6 ? 1.5 : 2)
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
        if stackHintBelow {
            VStack(alignment: .leading, spacing: 3) {
                laneRow
                if let hint {
                    Text(hint)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(theme.routeGlowColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 6) {
                laneRow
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
        } else if hasLeft && hasStraight && hasRight {
            HStack(spacing: -3) {
                Image(systemName: "arrow.turn.up.left")
                    .font(.system(size: 8.5, weight: .bold))
                Image(systemName: "arrow.up")
                    .font(.system(size: 8.5, weight: .bold))
                Image(systemName: "arrow.turn.up.right")
                    .font(.system(size: 8.5, weight: .bold))
            }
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
}

private struct TopCameraAlertRowView: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let cam: NKSpeedCameraAlert
    let btnScale: CGFloat
    let onInspectEnforcement: ((NKEnforcementDetailItem) -> Void)?

    private func cameraSymbol(for category: UInt8) -> String {
        switch category {
        case 2: return "gauge.with.dots.needle.67percent"
        case 3, 6: return "exclamationmark.triangle.fill"
        default: return "camera.metering.spot"
        }
    }

    var body: some View {
        let roundedSpeed = Int(nav.currentSpeedKmh.rounded())
        let isCamOverspeed = theme.enableOverspeedWarning &&
            cam.camType != 4 &&
            cam.speedLimitKmh > 0 &&
            roundedSpeed > (cam.speedLimitKmh + theme.overspeedToleranceKmh)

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
                    Text(cam.localizedCategoryLabel(theme.appLanguage))
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(isCamOverspeed ? Color.white : Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Text("\(max(10, Int((cam.distanceMeters / 10.0).rounded() * 10)))m")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(isCamOverspeed ? Color.yellow : theme.routeGlowColor)
                    if cam.speedLimitKmh > 0 {
                        Text(theme.tr("• 限\(cam.speedLimitKmh)", "• \(cam.speedLimitKmh)", "• 制限\(cam.speedLimitKmh)"))
                            .font(.caption.bold())
                            .foregroundStyle(isCamOverspeed ? Color.white.opacity(0.92) : Color.secondary)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct TopSectionSpeedLeftTimerRow: View {
    let zone: NKSectionSpeedZoneState
    let theme: ThemeManager
    let btnScale: CGFloat
    let onInspectEnforcement: ((NKEnforcementDetailItem) -> Void)?

    var body: some View {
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
                Text(theme.tr(
                    "餘 \(NavigationHUDView.formatDistance(zone.remainingMeters))",
                    "\(NavigationHUDView.formatDistance(zone.remainingMeters)) left",
                    "残り \(NavigationHUDView.formatDistance(zone.remainingMeters))"
                ))
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(theme.routeGlowColor)
            }
            .lineLimit(1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
