import SwiftUI
import NKMapCoreSwift

/// Req #109 (v1.0.61): Authentic iOS 26 Apple Maps Floating 3-Column Liquid Glass Navigation Card.
/// - Displays Arrival Clock Time (`15:49 抵達`), Remaining Minutes (`23 分`), and Distance (`8.2 km`)
///   in crisp equal-width tabular columns inside a concentric `30pt` crystal glass card with top grabber pill.
/// - Preserves 100% of all navigation actions (Add Stop / Extend Route, Simulation Speed/Multiplier/Toggle in Dev mode,
///   and End Navigation) in a clean smoothly collapsible strip inside the same card!
struct BottomNavigationControlBarView: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let showActionButtons: Bool
    var compact: Bool = false
    let onOpenWaypoints: () -> Void
    let onExpandControls: () -> Void

    private func arrivalTimeText(now: Date) -> String {
        let etaDate = now.addingTimeInterval(max(60.0, nav.remainingDurationSeconds))
        return etaDate.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits))
    }

    private var remainingTimePair: (value: String, unit: String) {
        let totalMins = max(1, Int((nav.remainingDurationSeconds / 60.0).rounded()))
        if totalMins >= 60 {
            let hrs = totalMins / 60
            let mins = totalMins % 60
            return (String(format: "%d:%02d", hrs, mins), theme.tr("時:分", "hr", "時間"))
        }
        return ("\(totalMins)", theme.tr("分", "min", "分"))
    }

    private var remainingDistancePair: (value: String, unit: String) {
        let m = max(0.0, nav.remainingDistanceMeters)
        if m >= 10_000.0 {
            return ("\(Int((m / 1000.0).rounded()))", "km")
        }
        if m >= 1000.0 {
            return (String(format: "%.1f", m / 1000.0), "km")
        }
        return ("\(max(10, Int((m / 10.0).rounded() * 10)))", "m")
    }

    var body: some View {
        let timePair = remainingTimePair
        let distPair = remainingDistancePair

        VStack(spacing: 0) {
            // Iconic Apple Maps top centered grabber pill
            Capsule()
                .fill(Color.primary.opacity(0.22))
                .frame(width: 36, height: 4)
                .padding(.top, 8)
                .padding(.bottom, 10)

            // Iconic 3-Column Metrics Row: Arrival | Minutes | Distance
            HStack(spacing: 0) {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    metricColumn(
                        value: arrivalTimeText(now: context.date),
                        label: theme.tr("抵達", "arrival", "到着")
                    )
                }
                metricColumn(
                    value: timePair.value,
                    label: timePair.unit
                )
                metricColumn(
                    value: distPair.value,
                    label: distPair.unit
                )
            }
            .padding(.horizontal, compact ? 10 : 12)
            .padding(.bottom, showActionButtons ? (compact ? 8 : 12) : (compact ? 10 : 14))
            .contentShape(Rectangle())
            .onTapGesture {
                onExpandControls()
            }

            // Expandable Compact Action Strip (all buttons preserved cleanly!)
            if showActionButtons {
                Rectangle()
                    .fill(Color.primary.opacity(0.10))
                    .frame(height: 0.5)
                    .padding(.horizontal, 16)

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(nav.destinationName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if !nav.waypoints.isEmpty {
                            Text(theme.tr(
                                "含 \(nav.waypoints.count) 中途點",
                                "\(nav.waypoints.count) stop(s)",
                                "経由地 \(nav.waypoints.count)件"
                            ))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if nav.isDeveloperDebugMode {
                        Button(action: onOpenWaypoints) {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.primary)
                                .frame(width: 32, height: 32)
                                .background(Color.primary.opacity(0.10), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(theme.tr("編輯停靠點與順序", "Edit Stops", "経由地を編集"))

                        if nav.isSimulating {
                            // Bug #93 (v1.0.27): Live HUD menu to adjust BOTH simulated km/h speed & time multiplier mid-drive!
                            Menu {
                                Section(theme.tr("模擬車速 (km/h)", "Sim Speed (km/h)")) {
                                    Button {
                                        nav.setSimulationCustomSpeed(enabled: false)
                                    } label: {
                                        Label(theme.tr("自動依道路速限", "Auto Road Speed"), systemImage: nav.simulationUseCustomSpeed ? "speedometer" : "checkmark")
                                    }
                                    ForEach([40.0, 60.0, 80.0, 100.0, 120.0], id: \.self) { spd in
                                        let selected = nav.simulationUseCustomSpeed && Swift.abs(nav.simulationCustomSpeedKmh - spd) < 2.5
                                        Button {
                                            nav.setSimulationCustomSpeed(enabled: true, kmh: spd)
                                        } label: {
                                            Label("\(Int(spd)) km/h", systemImage: selected ? "checkmark" : "gauge.medium")
                                        }
                                    }
                                }
                                Section(theme.tr("時間倍速", "Time Speed")) {
                                    ForEach([0.5, 1.0, 2.0, 3.0], id: \.self) { mul in
                                        let label = (mul == 0.5) ? "0.5x" : "\(Int(mul))x"
                                        let selected = Swift.abs(nav.simulationSpeedMultiplier - mul) < 0.1
                                        Button {
                                            nav.setSimulationSpeedMultiplier(mul)
                                        } label: {
                                            Label(label, systemImage: selected ? "checkmark" : "forward.fill")
                                        }
                                    }
                                }
                            } label: {
                                let mulStr = (nav.simulationSpeedMultiplier < 0.8)
                                    ? "0.5x"
                                    : "\(Int(nav.simulationSpeedMultiplier.rounded()))x"
                                let spdStr = nav.simulationUseCustomSpeed ? " \(Int(nav.simulationCustomSpeedKmh.rounded()))" : ""
                                Text("\(mulStr)\(spdStr)")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(Color.primary.opacity(0.10), in: Capsule())
                            }

                            Button(theme.tr("停止模擬", "Stop Sim")) {
                                nav.stopSimulation(restoreRealLocation: true, playEndPrompt: true)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.primary.opacity(0.10), in: Capsule())
                        } else {
                            Button(theme.tr("模擬 1x", "Sim 1x")) {
                                nav.startSimulation(multiplier: 1.0)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.primary.opacity(0.10), in: Capsule())
                        }
                    } else {
                        // Req #112 (v1.0.62): Clean crystal capsule opening the live-map draggable Stop Editor!
                        Button(action: onOpenWaypoints) {
                            HStack(spacing: 4) {
                                Image(systemName: nav.waypoints.isEmpty ? "plus" : "list.bullet")
                                    .font(.system(size: 11, weight: .bold))
                                Text(nav.waypoints.isEmpty
                                     ? theme.tr("停靠點", "Stops", "経由地")
                                     : theme.tr("停靠點 (\(nav.waypoints.count))", "Stops (\(nav.waypoints.count))", "経由 (\(nav.waypoints.count))"))
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.primary.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Button(theme.tr("結束", "End")) {
                        nav.stopSession()
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.red.opacity(0.88), in: Capsule())
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .nkAppleMapsSheetGlass(theme, cornerRadius: 30)
        .animation(.spring(response: 0.34, dampingFraction: 0.85), value: showActionButtons)
    }

    private func metricColumn(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}
