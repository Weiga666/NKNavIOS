import SwiftUI
import NKMapCoreSwift

/// v1.0.22 & Audit #10 (v1.0.25): Live offline road-context pills backed by `HSRInfo.dat` (Open Shoulder),
/// `RoadkillInfo.dat` (Wildlife Hazard), `net.extra` (Overhead Height Limit), and `net.highway` (Next Exit/Service Area).
/// Renders zero views when none are active. Automatically hides the non-critical "Next Highway Facility" pill
/// whenever a Junction Real-View photo is visible or in landscape mode to protect map viewport space.
struct LiveRoadContextPillsView: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let suppressSecondaryFacilityPill: Bool

    var body: some View {
        let hasShoulder = nav.openShoulderActive
        let hasRoadkill = nav.roadkillHazardAhead && nav.roadkillDistanceMeters > 0
        let hasHeight = nav.currentHeightLimitMeters > 0
        let hasFacility = !suppressSecondaryFacilityPill &&
            !nav.nextHighwayFacilityName.isEmpty &&
            nav.nextHighwayFacilityDistMeters > 0

        if hasShoulder || hasRoadkill || hasHeight || hasFacility {
            VStack(alignment: .leading, spacing: 6) {
                if hasShoulder {
                    HStack(spacing: 6) {
                        Image(systemName: "road.lanes.curved.right")
                            .font(.caption.bold())
                            .foregroundStyle(.green)
                        Text(theme.tr(
                            "開放路肩 限速 \(nav.openShoulderSpeedKmh > 0 ? nav.openShoulderSpeedKmh : 60)",
                            "Open Shoulder \(nav.openShoulderSpeedKmh > 0 ? nav.openShoulderSpeedKmh : 60) km/h",
                            "路肩開放 制限 \(nav.openShoulderSpeedKmh > 0 ? nav.openShoulderSpeedKmh : 60) km/h"
                        ))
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
                        Text(theme.tr(
                            "注意動物出沒 • \(NavigationHUDView.formatDistance(nav.roadkillDistanceMeters))",
                            "Wildlife Ahead • \(NavigationHUDView.formatDistance(nav.roadkillDistanceMeters))",
                            "動物飛び出し注意 • \(NavigationHUDView.formatDistance(nav.roadkillDistanceMeters))"
                        ))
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
                        Text(String(format: theme.tr("限高 %.1f m", "Height %.1f m"), nav.currentHeightLimitMeters))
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
