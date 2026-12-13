import SwiftUI
import CoreLocation
import NKMapCoreSwift

/// Developer Debug Console (triggered by long-pressing the Settings gear button;
/// long-press Settings again to exit Developer Mode and snap back to real hardware GPS).
public struct DeveloperDebugSheetView: View {
    @Bindable public var nav: NavSessionController
    public let theme: ThemeManager
    public var onPickOriginOnMap: () -> Void
    public var onExitAndRestoreRealGPS: () -> Void

    @Environment(\.dismiss) private var dismiss

    private struct FieldTestPreset: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        let coordinate: CLLocationCoordinate2D
        let headingDeg: Double
    }

    private static let taiwanPresets: [FieldTestPreset] = [
        FieldTestPreset(
            title: "秀朗橋往新店快速道路入口",
            subtitle: "驗證匝道進入（靠右上匝道）與快慢分流",
            coordinate: CLLocationCoordinate2D(latitude: 24.9892, longitude: 121.5280),
            headingDeg: 120.0
        ),
        FieldTestPreset(
            title: "辛亥隧道區間測速起點前",
            subtitle: "驗證區間測速起終點語音與區間均速計時",
            coordinate: CLLocationCoordinate2D(latitude: 25.0124, longitude: 121.5562),
            headingDeg: 175.0
        ),
        FieldTestPreset(
            title: "建國高架 × 仁愛路重疊段",
            subtitle: "驗證高架／平面圖層切換與測速隔離",
            coordinate: CLLocationCoordinate2D(latitude: 25.0377, longitude: 121.5376),
            headingDeg: 180.0
        ),
        FieldTestPreset(
            title: "忠孝東路四段多號誌路段",
            subtitle: "驗證雙號誌／號誌後轉向與車道語音",
            coordinate: CLLocationCoordinate2D(latitude: 25.0416, longitude: 121.5435),
            headingDeg: 90.0
        ),
        FieldTestPreset(
            title: "台北橋往三重入口",
            subtitle: "驗證白牌機車專用道 vs 汽車／重機主橋",
            coordinate: CLLocationCoordinate2D(latitude: 25.0630, longitude: 121.5112),
            headingDeg: 270.0
        ),
        FieldTestPreset(
            title: "仁愛圓環",
            subtitle: "驗證圓環導航與敦化南路快慢車道",
            coordinate: CLLocationCoordinate2D(latitude: 25.0377, longitude: 121.5491),
            headingDeg: 90.0
        )
    ]

    @State private var searchQuery: String = ""
    @State private var addressResults: [NKAddressItem] = []
    @State private var poiResults: [NKPoiItem] = []
    @State private var coordOrLinkInput: String = ""
    @State private var statusBanner: String?

    public init(
        nav: NavSessionController,
        theme: ThemeManager,
        onPickOriginOnMap: @escaping () -> Void,
        onExitAndRestoreRealGPS: @escaping () -> Void
    ) {
        self.nav = nav
        self.theme = theme
        self.onPickOriginOnMap = onPickOriginOnMap
        self.onExitAndRestoreRealGPS = onExitAndRestoreRealGPS
    }

    public var body: some View {
        let snap = nav.voiceEngineDebugSnapshot

        NavigationStack {
            Form {
                // 1. Virtual Origin Control
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label("目前虛擬起點", systemImage: "location.viewfinder")
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                            Spacer()
                            Text(nav.developerVirtualOriginLabel.isEmpty ? "目前位置" : nav.developerVirtualOriginLabel)
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Text(String(format: "%.6f, %.6f  •  %@ %@", nav.currentCoordinate.latitude, nav.currentCoordinate.longitude, snap.roadName, snap.laneLabel))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        onPickOriginOnMap()
                    } label: {
                        Label("返回地圖長按指定新起點", systemImage: "mappin.and.ellipse")
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                    }

                    HStack(spacing: 8) {
                        TextField("輸入 lat, lon 或貼上 Google Maps 連結", text: $coordOrLinkInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.caption)
                        Button("傳送") {
                            Task { await applyCoordinateOrLinkInput() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .font(.caption.bold())
                        .disabled(coordOrLinkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if let msg = statusBanner {
                        Text(msg)
                            .font(.caption.bold())
                            .foregroundStyle(.green)
                    }
                } header: {
                    Text("自由起點定位（所有導航／巡航／搜尋功能皆以起點執行）")
                } footer: {
                    Text("提示：設定虛擬起點後關閉面板，即可直接搜尋目的地、長按地圖規劃路線、啟動模擬導航或測試巡航測速。再次長按主畫面「設定鍵」即可立即退出並回到真實 GPS 定位點。")
                }

                // 2. Offline Search to Set Origin
                Section("搜尋地址／地標設為虛擬起點") {
                    HStack {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("輸入地址或地標（如：台北車站、信義路五段7號）", text: $searchQuery)
                            .autocorrectionDisabled()
                        if !searchQuery.isEmpty {
                            Button {
                                searchQuery = ""
                                addressResults = []
                                poiResults = []
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    ForEach(addressResults.prefix(5)) { item in
                        Button {
                            Task {
                                await nav.setDeveloperVirtualOrigin(item.coordinate, label: item.fullAddress)
                                statusBanner = "起點已設為：\(item.fullAddress)"
                                searchQuery = ""
                                addressResults = []
                                poiResults = []
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.fullAddress)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                Text(String(format: "%.5f, %.5f", item.coordinate.latitude, item.coordinate.longitude))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    ForEach(poiResults.prefix(5)) { poi in
                        Button {
                            Task {
                                await nav.setDeveloperVirtualOrigin(poi.coordinate, label: poi.name)
                                statusBanner = "起點已設為：\(poi.name)"
                                searchQuery = ""
                                addressResults = []
                                poiResults = []
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(poi.name)
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.primary)
                                if !poi.address.isEmpty {
                                    Text(poi.address)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                // 3. Taiwan Field-Test Quick Presets
                Section("台灣實測熱點一鍵傳送") {
                    ForEach(Self.taiwanPresets) { preset in
                        Button {
                            Task {
                                await nav.setDeveloperVirtualOrigin(
                                    preset.coordinate,
                                    label: preset.title,
                                    headingDegrees: preset.headingDeg
                                )
                                statusBanner = "已傳送至：\(preset.title)"
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.title)
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.primary)
                                Text(preset.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                // 4. Virtual Heading, Speed & Free-Drive Cruise
                Section("虛擬方向、車速與自由巡航") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("車頭方位角")
                            Spacer()
                            Text("\(Int(nav.developerMockHeadingDeg.rounded()))°")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { nav.developerMockHeadingDeg },
                                set: { nav.applyDeveloperMockKinematics(headingDegrees: $0, speedKmh: nav.developerMockSpeedKmh) }
                            ),
                            in: 0...359,
                            step: 5
                        )
                        HStack(spacing: 8) {
                            ForEach([("北 0°", 0.0), ("東 90°", 90.0), ("南 180°", 180.0), ("西 270°", 270.0)], id: \.0) { label, deg in
                                Button(label) {
                                    nav.applyDeveloperMockKinematics(headingDegrees: deg, speedKmh: nav.developerMockSpeedKmh)
                                }
                                .buttonStyle(.bordered)
                                .font(.caption2.bold())
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("虛擬車速")
                            Spacer()
                            Text("\(Int(nav.developerMockSpeedKmh.rounded())) km/h")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { nav.developerMockSpeedKmh },
                                set: { nav.applyDeveloperMockKinematics(headingDegrees: nav.developerMockHeadingDeg, speedKmh: $0) }
                            ),
                            in: 0...120,
                            step: 5
                        )
                        HStack(spacing: 8) {
                            ForEach([0.0, 40.0, 60.0, 85.0, 100.0], id: \.self) { spd in
                                Button("\(Int(spd))") {
                                    nav.applyDeveloperMockKinematics(headingDegrees: nav.developerMockHeadingDeg, speedKmh: spd)
                                }
                                .buttonStyle(.bordered)
                                .font(.caption2.bold())
                            }
                        }
                    }

                    Toggle(isOn: Binding(
                        get: { nav.isDeveloperAutoDriving },
                        set: { nav.setDeveloperAutoDriving($0) }
                    )) {
                        Label("巡航自由行駛（無路線沿道路前進）", systemImage: "car.side.arrowtriangle.up")
                    }

                    // Bug #93 (v1.0.27): Dedicated Simulation Navigation Speed (km/h) & Multiplier controls (always accessible!)
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { nav.simulationUseCustomSpeed },
                            set: { nav.setSimulationCustomSpeed(enabled: $0) }
                        )) {
                            Label("模擬導航自訂車速", systemImage: "speedometer")
                        }

                        if nav.simulationUseCustomSpeed {
                            HStack {
                                Text("模擬目標車速")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(Int(nav.simulationCustomSpeedKmh.rounded())) km/h")
                                    .font(.subheadline.bold().monospacedDigit())
                                    .foregroundStyle(theme.routeGlowColor)
                            }
                            Slider(
                                value: Binding(
                                    get: { nav.simulationCustomSpeedKmh },
                                    set: { nav.setSimulationCustomSpeed(enabled: true, kmh: $0) }
                                ),
                                in: 10...140,
                                step: 5
                            )
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach([30.0, 50.0, 70.0, 90.0, 110.0, 130.0], id: \.self) { spd in
                                        Button("\(Int(spd))") {
                                            nav.setSimulationCustomSpeed(enabled: true, kmh: spd)
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(Swift.abs(nav.simulationCustomSpeedKmh - spd) < 2.5 ? .orange : nil)
                                        .font(.caption2.bold())
                                    }
                                }
                            }
                        } else {
                            Text("目前為「自動依道路速限」模式（市區約 48 km/h、高架／快速約 85 km/h）。開啟後可自由設定 10–140 km/h 實測測速與超速提醒。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("模擬導航時間倍速")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("模擬導航倍速", selection: Binding(
                                get: { nav.simulationSpeedMultiplier },
                                set: { nav.setSimulationSpeedMultiplier($0) }
                            )) {
                                Text("0.5x").tag(0.5)
                                Text("1x").tag(1.0)
                                Text("2x").tag(2.0)
                                Text("3x").tag(3.0)
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                }

                // 5. Live Telemetry & Voice State-Machine Diagnostics
                Section("即時遙測與語音狀態機診斷") {
                    LabeledContent("路網匹配 Link") {
                        Text(snap.snappedLinkID.map { "#\($0)" } ?? "無匹配")
                            .monospacedDigit()
                    }
                    LabeledContent("道路與圖層") {
                        Text("\(snap.roadName.isEmpty ? "-" : snap.roadName) • \(snap.isElevated ? "高架" : "平面") • 限速 \(snap.speedLimitKmh)")
                            .font(.caption)
                    }
                    LabeledContent("語音狀態機") {
                        Text("\(snap.stateLabel) (\(snap.activeStepIndex)/\(snap.totalEffectiveSteps))")
                            .font(.caption.monospacedDigit())
                    }
                    LabeledContent("動態門檻 (EMA \(Int(snap.smoothedSpeedKmh.rounded())) km/h)") {
                        Text("近 \(Int(snap.dCloseMeters))m / 前 \(Int(snap.dPreMeters))m / P4 \(Int(snap.dPostP4MinMeters))m / 預 \(Int(snap.dPreviewMeters))m")
                            .font(.caption.monospacedDigit())
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("最後播報紀錄")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(snap.lastVoiceSummary)
                            .font(.caption.bold())
                            .foregroundStyle(theme.routeGlowColor)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach([
                                NKDeveloperVoiceTestKind.p3Preview,
                                .p2PreManeuver,
                                .s10Preempt,
                                .p1Arrival,
                                .sectionSpeed
                            ], id: \.rawValue) { kind in
                                Button(kind.rawValue) {
                                    nav.triggerDeveloperVoiceTest(kind)
                                }
                                .buttonStyle(.bordered)
                                .font(.caption.bold())
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                // 6. Exit Developer Mode
                Section {
                    Button(role: .destructive) {
                        onExitAndRestoreRealGPS()
                    } label: {
                        Label("退出開發者調試並回到真實 GPS 定位點", systemImage: "location.fill")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
            .navigationTitle("開發者調試模式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("收合面板") { dismiss() }
                }
            }
            .task(id: searchQuery) {
                let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !q.isEmpty else {
                    addressResults = []
                    poiResults = []
                    return
                }
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled else { return }
                let addrs = await NKMapEngine.shared.searchAddress(q, limit: 8)
                let pois = await NKMapEngine.shared.searchPoi(
                    keyword: q,
                    near: nav.currentCoordinate,
                    radiusMeters: 80_000,
                    limit: 8
                )
                guard !Task.isCancelled else { return }
                addressResults = addrs
                poiResults = pois
            }
        }
    }

    private func applyCoordinateOrLinkInput() async {
        let raw = coordOrLinkInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        // 1. Direct "lat, lon" parsing
        let parts = raw
            .replacingOccurrences(of: "，", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if parts.count == 2,
           let lat = Double(parts[0]),
           let lon = Double(parts[1]),
           lat >= -90, lat <= 90, lon >= -180, lon <= 180 {
            let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            await nav.setDeveloperVirtualOrigin(coord, label: String(format: "座標 (%.4f, %.4f)", lat, lon))
            statusBanner = "已傳送至座標 (\(lat), \(lon))"
            coordOrLinkInput = ""
            return
        }

        // 2. Google Maps shared link fallback
        if let resolved = await GoogleMapsLinkParser.resolveSharedInput(raw) {
            await nav.setDeveloperVirtualOrigin(resolved.coordinate, label: resolved.title)
            statusBanner = "已解析連結並設為起點：\(resolved.title)"
            coordOrLinkInput = ""
            return
        }

        statusBanner = "無法解析座標或連結，請輸入如 25.0339, 121.5644"
    }
}
