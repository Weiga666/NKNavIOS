import SwiftUI
import NKMapCoreSwift

struct BottomNavigationControlBarView: View {
    let nav: NavSessionController
    let theme: ThemeManager
    let showActionButtons: Bool
    let onOpenWaypoints: () -> Void
    let onExpandControls: () -> Void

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
            .contentShape(Rectangle())
            .onTapGesture {
                onExpandControls()
            }

            if showActionButtons {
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
                        // Bug #93 (v1.0.27): Live HUD menu to adjust BOTH simulated km/h speed & time multiplier mid-drive!
                        Menu {
                            Section("模擬車速 (km/h)") {
                                Button {
                                    nav.setSimulationCustomSpeed(enabled: false)
                                } label: {
                                    Label("自動依道路速限", systemImage: nav.simulationUseCustomSpeed ? "speedometer" : "checkmark")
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
                            Section("時間倍速") {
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
                                .font(.caption.bold().monospacedDigit())
                                .padding(.horizontal, 9)
                                .padding(.vertical, 8)
                                .background(theme.routeGlowColor.opacity(0.28), in: Capsule())
                        }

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
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .nkLiquidGlass(theme, cornerRadius: 24)
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: showActionButtons)
    }
}
