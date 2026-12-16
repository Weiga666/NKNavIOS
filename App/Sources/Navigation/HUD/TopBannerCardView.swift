import SwiftUI
import NKMapCoreSwift

/// Req #109 (v1.0.61) + Bug #24 & Audit #2 Granularly Isolated iOS 26 Apple Maps Smoked-Glass Top Banner:
/// - Upper primary tier: crisp pure-white maneuver arrow, distance, road name & observation-isolated speedometer cluster.
/// - Lower integrated translucent tier (within the same `28pt` continuous glass card): overhead signpost, monochrome
///   lane arrows, next-step "Then / 然後" preview, active speed camera & section speed status, plus a subtle bottom handle.
/// - `TopUnifiedNavAndSpeedBannerCard` NEVER reads `nav.currentSpeedKmh` directly so high-frequency speed ticks only
///   invalidate `TopSpeedAndLimitClusterView` and `TopBannerOverspeedTintBackground`.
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

    private func nextActionableStep(in route: NKCalculatedRoute, after idx: Int) -> NKRouteStep? {
        guard idx + 1 < route.steps.count else { return nil }
        for k in (idx + 1)..<route.steps.count {
            let cand = route.steps[k]
            if cand.maneuver == .depart { continue }
            if cand.maneuver != .arrive && cand.voiceSemanticCode == 900003 { continue }
            return cand
        }
        return nil
    }

    var body: some View {
        let activeCam = nav.approachingCameras.first
        let activeSectionZone = nav.activeSectionSpeedZone
        let hasActiveTurnGuidance = (nav.driveMode == .activeNavigation &&
            nav.activeRoute != nil &&
            nav.currentStepIndex < (nav.activeRoute?.steps.count ?? 0))

        if hasActiveTurnGuidance,
           let route = nav.activeRoute,
           nav.currentStepIndex < route.steps.count {
            let step = route.steps[nav.currentStepIndex]
            let nextStep = nextActionableStep(in: route, after: nav.currentStepIndex)
            let maxLaneDisplayMeters: Double = (step.roadFRC <= 1) ? 800.0 : 400.0
            let showLaneGuidance = (step.maneuver != .depart && step.maneuver != .arrive &&
                nav.distanceToNextManeuverMeters <= maxLaneDisplayMeters &&
                (!step.laneArrowMasks.isEmpty || step.recommendedLaneMask != 0))
            let hasSignpost = (step.signpostText?.isEmpty == false)
            let showNextStepRow = (nextStep != nil && activeCam == nil && activeSectionZone == nil && !hasSignpost)
            let hasSecondaryTier = hasSignpost || showLaneGuidance || activeCam != nil || activeSectionZone != nil || showNextStepRow
            let cornerRadius: CGFloat = compact ? 22 : 28

            VStack(spacing: 0) {
                // UPPER PRIMARY TIER — Crisp Pure White Turn + Speedometer on Smoked Frosted Glass
                HStack(alignment: .center, spacing: compact ? 10 : 12) {
                    TopPrimaryManeuverHeaderView(
                        nav: nav,
                        theme: theme,
                        step: step,
                        compact: compact,
                        btnScale: btnScale
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Rectangle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 0.6, height: compact ? 44 : 54)

                    TopSpeedAndLimitClusterView(
                        nav: nav,
                        theme: theme,
                        compact: compact,
                        btnScale: btnScale,
                        onInspectEnforcement: onInspectEnforcement,
                        onLongPressSpeedometer: onLongPressSpeedometer
                    )
                }
                .padding(.horizontal, compact ? 14 : 18)
                .padding(.top, compact ? 10 : 14)
                .padding(.bottom, hasSecondaryTier ? (compact ? 9 : 12) : (compact ? 10 : 14))

                // LOWER SECONDARY TIER — Apple Maps Signature Translucent Sub-Band inside the Same Card
                if hasSecondaryTier {
                    VStack(alignment: .leading, spacing: compact ? 6 : 8) {
                        if let spText = step.signpostText, !spText.isEmpty {
                            TopOverheadSignpostPill(
                                text: spText,
                                style: step.signpostBoardStyle,
                                compact: compact
                            )
                        }

                        if showLaneGuidance {
                            TopMonochromeLaneBarView(
                                step: step,
                                theme: theme
                            )
                        }

                        if showNextStepRow, let next = nextStep {
                            TopNextManeuverPreviewRow(
                                nextStep: next,
                                theme: theme,
                                compact: compact
                            )
                        }

                        if let sectionZone = activeSectionZone {
                            TopSectionSpeedLeftTimerRow(
                                zone: sectionZone,
                                theme: theme,
                                btnScale: btnScale,
                                onInspectEnforcement: onInspectEnforcement
                            )
                        }

                        if let cam = activeCam {
                            TopCameraAlertRowView(
                                nav: nav,
                                theme: theme,
                                cam: cam,
                                btnScale: btnScale,
                                onInspectEnforcement: onInspectEnforcement
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .transition(.opacity)
                        }

                        // Apple Maps subtle centered bottom handle pill
                        HStack {
                            Spacer(minLength: 0)
                            Capsule()
                                .fill(Color.white.opacity(0.28))
                                .frame(width: 32, height: 3.5)
                            Spacer(minLength: 0)
                        }
                        .padding(.top, 1)
                    }
                    .padding(.horizontal, compact ? 14 : 18)
                    .padding(.top, compact ? 8 : 10)
                    .padding(.bottom, compact ? 7 : 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.08))
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(Color.white.opacity(0.10))
                            .frame(height: 0.5)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .background {
                TopBannerOverspeedTintBackground(
                    nav: nav,
                    theme: theme,
                    activeCam: activeCam,
                    activeSectionZone: activeSectionZone,
                    cornerRadius: cornerRadius
                )
            }
            .nkAppleMapsTopBannerGlass(theme, cornerRadius: cornerRadius)
            .animation(.spring(response: 0.34, dampingFraction: 0.84), value: activeCam?.id)
            .animation(.spring(response: 0.34, dampingFraction: 0.84), value: activeSectionZone?.startCameraID)
            .animation(.spring(response: 0.34, dampingFraction: 0.84), value: nav.driveMode)
        } else {
            // BROWSE / CRUISE MODE — Compact Floating Smoked Glass Speed & Enforcement Cluster
            let cruiseRadius: CGFloat = compact ? 20 : 24
            HStack(alignment: .center, spacing: compact ? 10 : 12) {
                if activeCam != nil || activeSectionZone != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        if let cam = activeCam {
                            TopCameraAlertRowView(
                                nav: nav,
                                theme: theme,
                                cam: cam,
                                btnScale: btnScale,
                                onInspectEnforcement: onInspectEnforcement
                            )
                            .transition(.opacity)
                        }
                        if let sectionZone = activeSectionZone {
                            TopSectionSpeedLeftTimerRow(
                                zone: sectionZone,
                                theme: theme,
                                btnScale: btnScale,
                                onInspectEnforcement: onInspectEnforcement
                            )
                            .transition(.opacity)
                        }
                    }

                    Rectangle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 0.6, height: (activeSectionZone != nil ? 68 : 42) * btnScale)
                }

                TopSpeedAndLimitClusterView(
                    nav: nav,
                    theme: theme,
                    compact: compact,
                    btnScale: btnScale,
                    onInspectEnforcement: onInspectEnforcement,
                    onLongPressSpeedometer: onLongPressSpeedometer
                )
            }
            .padding(.horizontal, compact ? 12 : 15)
            .padding(.vertical, compact ? 9 : 11)
            .background {
                TopBannerOverspeedTintBackground(
                    nav: nav,
                    theme: theme,
                    activeCam: activeCam,
                    activeSectionZone: activeSectionZone,
                    cornerRadius: cruiseRadius
                )
            }
            .nkAppleMapsTopBannerGlass(theme, cornerRadius: cruiseRadius)
            .animation(.spring(response: 0.34, dampingFraction: 0.84), value: activeCam?.id)
            .animation(.spring(response: 0.34, dampingFraction: 0.84), value: activeSectionZone?.startCameraID)
        }
    }
}

/// Audit #2 (v1.0.25) & Req #56 (v1.0.26): Tiny background-only observer that turns the banner red ONLY when:
/// 1. Approaching an ordinary speed-enforced camera (`camType != 4`) above `limit + tolerance`, OR
/// 2. Approaching the END gate of an active Section Speed zone (`remainingMeters <= max(350m, v * 12s)`) while
///    average speed still exceeds `limit + tolerance`.
private struct TopBannerOverspeedTintBackground: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let activeCam: NKSpeedCameraAlert?
    let activeSectionZone: NKSectionSpeedZoneState?
    let cornerRadius: CGFloat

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
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.red.opacity(0.82))
        }
    }
}

/// Primary Apple Maps Maneuver Header (pure crisp white arrow, distance & road name — zero speed dependency).
private struct TopPrimaryManeuverHeaderView: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let step: NKRouteStep
    let compact: Bool
    let btnScale: CGFloat

    var body: some View {
        HStack(alignment: .center, spacing: compact ? 10 : 14) {
            Image(systemName: step.maneuver.sfSymbolName)
                .font(.system(size: (compact ? 28 : 34) * btnScale, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: (compact ? 40 : 46) * btnScale, height: (compact ? 40 : 46) * btnScale)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(NavigationHUDView.formatDistance(nav.distanceToNextManeuverMeters))
                        .font(.system(size: compact ? 22 : 26, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if step.maneuver == .twoStageLeftTurn {
                        Text(theme.tr("兩段式", "2-Stage"))
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.22), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    if nav.isDeadReckoningInTunnel {
                        Image(systemName: "waveform.path.ecg")
                            .font(.caption2.bold())
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(4)
                            .background(Color.white.opacity(0.16), in: Circle())
                    }
                }

                Text(step.roadName.isEmpty ? theme.tr("繼續行駛", "Continue") : step.roadName)
                    .font(.system(size: compact ? 15 : 17, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(2)
                    .minimumScaleFactor(0.78)
                    .allowsTightening(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Apple Maps-style lower-tier "Then / 然後" next-maneuver preview row (matching `↰ Huaxin St Ln 109`).
private struct TopNextManeuverPreviewRow: View {
    let nextStep: NKRouteStep
    let theme: ThemeManager
    let compact: Bool

    private var fallbackActionLabel: String {
        switch nextStep.maneuver {
        case .turnLeft, .slightLeft, .sharpLeft: return theme.tr("左轉", "Turn left", "左折")
        case .turnRight, .slightRight, .sharpRight: return theme.tr("右轉", "Turn right", "右折")
        case .uTurn: return theme.tr("迴轉", "U-turn", "Uターン")
        case .enterRamp, .enterRampLeft: return theme.tr("進入匝道", "Enter ramp", "ランプへ")
        case .enterRoundabout: return theme.tr("進入圓環", "Roundabout", "ロータリー")
        case .arrive: return theme.tr("抵達目的地", "Destination", "目的地")
        default: return theme.tr("繼續行駛", "Continue", "直進")
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: nextStep.maneuver.sfSymbolName)
                .font(.system(size: compact ? 15 : 17, weight: .semibold))
                .foregroundStyle(.white.opacity(0.86))
                .frame(width: 24, alignment: .center)

            Text(theme.tr("然後", "Then", "その先"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.58))

            Text(nextStep.roadName.isEmpty ? fallbackActionLabel : nextStep.roadName)
                .font(.system(size: compact ? 14 : 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.90))
                .lineLimit(1)
                .minimumScaleFactor(0.80)
        }
    }
}

/// Refined Taiwan Freeway Green / Expressway Blue Overhead Signpost Pill inside the lower tier.
private struct TopOverheadSignpostPill: View {
    let text: String
    let style: UInt8
    let compact: Bool

    var body: some View {
        let boardColor: Color = (style == 1)
            ? Color(red: 0.055, green: 0.365, blue: 0.220)   // Taiwan Freeway Green
            : Color(red: 0.095, green: 0.320, blue: 0.620)   // Expressway / Arterial Blue
        let fontSize: CGFloat = compact ? 11.5 : 12.5
        let customFont: Font = {
            if let psName = MapDataManager.naviKingFontPostScriptName {
                return .custom(psName, size: fontSize)
            }
            return .system(size: fontSize, weight: .semibold)
        }()

        HStack(spacing: 5) {
            Image(systemName: "signpost.right.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.90))
            Text(text)
                .font(customFont)
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.82)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(boardColor.opacity(0.90), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.42), lineWidth: 0.7)
        )
    }
}

/// Monochrome Apple Maps-style per-lane guidance bar (crisp white recommended lanes vs subtle dimmed inactive lanes).
private struct TopMonochromeLaneBarView: View {
    let step: NKRouteStep
    let theme: ThemeManager

    var body: some View {
        let hint = NKAppLocalizer.laneGuidanceHint(
            laneCount: Int(step.laneCount),
            mask: step.recommendedLaneMask,
            lang: theme.appLanguage
        )
        if !step.laneArrowMasks.isEmpty {
            let masks = step.laneArrowMasks
            let boxMinSize: CGFloat = masks.count >= 6 ? 20 : 22
            HStack(spacing: 8) {
                HStack(spacing: masks.count >= 6 ? 3 : 4) {
                    ForEach(Array(masks.enumerated()), id: \.offset) { idx, mask in
                        let isRec = (step.recommendedLaneMask & UInt8(1 << min(idx, 7))) != 0
                        let tint: Color = isRec ? .white : Color.white.opacity(0.32)
                        laneArrowSymbolView(for: mask, tint: tint)
                            .frame(minWidth: boxMinSize, minHeight: boxMinSize)
                            .padding(.horizontal, 2)
                            .background(
                                isRec ? Color.white.opacity(0.18) : Color.white.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                    }
                }
                if let hint {
                    Text(hint)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let hint {
            Label(hint, systemImage: "road.lanes")
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(1)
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
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(tint)
        } else if hasLeft && hasStraight && hasRight {
            HStack(spacing: -3) {
                Image(systemName: "arrow.turn.up.left").font(.system(size: 8.5, weight: .bold))
                Image(systemName: "arrow.up").font(.system(size: 8.5, weight: .bold))
                Image(systemName: "arrow.turn.up.right").font(.system(size: 8.5, weight: .bold))
            }
            .foregroundStyle(tint)
        } else if hasLeft && hasStraight {
            HStack(spacing: -2) {
                Image(systemName: "arrow.turn.up.left").font(.system(size: 9.5, weight: .bold))
                Image(systemName: "arrow.up").font(.system(size: 9.5, weight: .bold))
            }
            .foregroundStyle(tint)
        } else if hasStraight && hasRight {
            HStack(spacing: -2) {
                Image(systemName: "arrow.up").font(.system(size: 9.5, weight: .bold))
                Image(systemName: "arrow.turn.up.right").font(.system(size: 9.5, weight: .bold))
            }
            .foregroundStyle(tint)
        } else if hasLeft && hasRight {
            HStack(spacing: -2) {
                Image(systemName: "arrow.turn.up.left").font(.system(size: 9.5, weight: .bold))
                Image(systemName: "arrow.turn.up.right").font(.system(size: 9.5, weight: .bold))
            }
            .foregroundStyle(tint)
        } else if hasLeft {
            Image(systemName: "arrow.turn.up.left")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(tint)
        } else if hasRight {
            Image(systemName: "arrow.turn.up.right")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(tint)
        } else {
            Image(systemName: "arrow.up")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(tint)
        }
    }
}

/// Audit #2 (v1.0.25): Independently observed right-side Speed Limit + Live Speedometer + Section Speed Average cluster.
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
        let isOverGrace = theme.enableOverspeedWarning && effectiveLimit > 0 && roundedSpeed > (effectiveLimit + tol)
        let isWithinGraceOverspeed = theme.enableOverspeedWarning && effectiveLimit > 0 && roundedSpeed > effectiveLimit && !isOverGrace
        let speedTextColor: Color = isOverGrace ? Color.orange : (isWithinGraceOverspeed ? Color.yellow : Color.white)

        VStack(alignment: .trailing, spacing: compact ? 5 : 7) {
            HStack(spacing: compact ? 7 : 9) {
                if effectiveLimit > 0 {
                    Text("\(effectiveLimit)")
                        .font(.system(size: (compact ? 15 : 18) * btnScale, weight: .bold, design: .rounded))
                        .foregroundStyle(.black)
                        .frame(width: (compact ? 36 : 42) * btnScale, height: (compact ? 36 : 42) * btnScale)
                        .background(Circle().fill(.white))
                        .overlay(Circle().strokeBorder(Color.red.opacity(0.92), lineWidth: 3.6))
                }

                VStack(alignment: .center, spacing: -1) {
                    Text("\(roundedSpeed)")
                        .font(.system(size: (compact ? 25 : 30) * btnScale, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(speedTextColor)
                    Text("km/h")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(minWidth: (compact ? 42 : 50) * btnScale)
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
            HStack(spacing: compact ? 6 : 8) {
                if zone.speedLimitKmh > 0 {
                    Text("\(zone.speedLimitKmh)")
                        .font(.system(size: (compact ? 12 : 14) * btnScale, weight: .bold, design: .rounded))
                        .foregroundStyle(.black)
                        .frame(width: (compact ? 28 : 32) * btnScale, height: (compact ? 28 : 32) * btnScale)
                        .background(Circle().fill(.white))
                        .overlay(Circle().strokeBorder(Color.purple, lineWidth: 3.0))
                } else {
                    Image(systemName: "timer")
                        .font(.system(size: 13 * btnScale, weight: .semibold))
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
                            Text("\(roundedAvg)").foregroundStyle(avgColor)
                            Text("/").foregroundStyle(.white.opacity(0.45))
                            Text("\(recExact)").foregroundStyle(recColor)
                        }
                        .font(.system(size: (compact ? 15 : 18) * btnScale, weight: .bold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                        Text(theme.tr("均速/建議", "Avg / Rec"))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    } else {
                        Text("\(roundedAvg)")
                            .font(.system(size: (compact ? 18 : 22) * btnScale, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(avgColor)
                        Text(theme.tr("均速", "Avg"))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
                .frame(minWidth: (compact ? 50 : 62) * btnScale)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                    .font(.system(size: 14 * btnScale, weight: .semibold))
                    .foregroundStyle(isCamOverspeed ? Color.white : Color.yellow)
                    .frame(width: 24 * btnScale, height: 24 * btnScale)
                    .background(
                        (isCamOverspeed ? Color.white.opacity(0.22) : Color.yellow.opacity(0.18)),
                        in: Circle()
                    )

                HStack(spacing: 6) {
                    Text(cam.localizedCategoryLabel(theme.appLanguage))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text("\(max(10, Int((cam.distanceMeters / 10.0).rounded() * 10)))m")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(isCamOverspeed ? Color.yellow : Color.white.opacity(0.92))
                    if cam.speedLimitKmh > 0 {
                        Text(theme.tr("• 限\(cam.speedLimitKmh)", "• \(cam.speedLimitKmh)", "• 制限\(cam.speedLimitKmh)"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.68))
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
                    .font(.system(size: 12 * btnScale, weight: .semibold))
                    .foregroundStyle(Color(red: 0.78, green: 0.56, blue: 1.0))
                    .frame(width: 22 * btnScale, height: 22 * btnScale)
                    .background(Color.purple.opacity(0.26), in: Circle())

                Text(timeStr)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                Text("•")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.45))
                Text(theme.tr(
                    "餘 \(NavigationHUDView.formatDistance(zone.remainingMeters))",
                    "\(NavigationHUDView.formatDistance(zone.remainingMeters)) left",
                    "残り \(NavigationHUDView.formatDistance(zone.remainingMeters))"
                ))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
            }
            .lineLimit(1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
