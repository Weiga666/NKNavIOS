import SwiftUI
import SwiftData
import CoreLocation
import NKMapCoreSwift

/// Post-drive `TripBlackBox` Battle Report UI (`DATA-02` Option B & `ARCH-02` Hardened):
/// - Uses SwiftData `@Query` (`NKTripRecordModel` + `.cascade` `cameraPasses`) with `$tripRecords.fetchError` handling!
/// - Loads 1Hz trajectory points & generates `.gpx` XML asynchronously off `@MainActor` via `.task(id: selectedTrip?.id)`!
public struct TripHistoryView: View {
    public let recorder: TripRecorder
    public let theme: ThemeManager
    public let embeddedInNavigationStack: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(
        sort: [SortDescriptor(\NKTripRecordModel.startTime, order: .reverse)],
        animation: .default
    )
    private var tripRecords: [NKTripRecordModel]

    @State private var selectedTrip: NKTripSummary?
    @State private var selectedPoints: [NKTripTrackPoint] = []
    @State private var selectedCameraPasses: [NKRecordedCameraPass] = []
    @State private var exportedGpxURL: URL?
    @State private var isLoadingTripDetails: Bool = false

    public init(recorder: TripRecorder, theme: ThemeManager, embeddedInNavigationStack: Bool = false) {
        self.recorder = recorder
        self.theme = theme
        self.embeddedInNavigationStack = embeddedInNavigationStack
    }

    public var body: some View {
        if embeddedInNavigationStack {
            historyContent
        } else {
            NavigationStack {
                historyContent
            }
        }
    }

    private var historyContent: some View {
        Group {
            if let trip = selectedTrip {
                tripDetailReport(trip)
            } else {
                tripList
            }
        }
        .navigationTitle(selectedTrip == nil ? "路線紀錄與黑盒子" : "行程測速戰報")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if selectedTrip != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("返回列表") {
                        selectedTrip = nil
                        selectedPoints = []
                        selectedCameraPasses = []
                        exportedGpxURL = nil
                    }
                }
            } else if !embeddedInNavigationStack {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { dismiss() }
                }
            }
        }
        .task(id: selectedTrip?.id) {
            guard let trip = selectedTrip else { return }
            await loadTripDetailsOffMain(trip: trip)
        }
    }

    private var tripList: some View {
        List {
            if tripRecords.isEmpty {
                ContentUnavailableView(
                    "尚無行車紀錄",
                    systemImage: "car.rear.road.lane.dashed",
                    description: Text("啟動「正式導航」或「純巡航測速」後，系統將自動以 1Hz 記錄車速與通過每支測速桿的瞬間時速。")
                )
            } else {
                ForEach(tripRecords) { record in
                    let summary = record.toSummary()
                    Button {
                        selectedCameraPasses = record.cameraPasses
                            .sorted { $0.timestamp < $1.timestamp }
                            .map { $0.toSnapshot() }
                        selectedTrip = summary
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label(summary.modeLabel, systemImage: summary.vehicle.sfSymbolName)
                                    .font(.caption.bold())
                                    .foregroundStyle(theme.routeGlowColor)
                                Spacer()
                                Text(summary.startTime, style: .date)
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Text(summary.destinationTitle ?? "純巡航電子狗守護行程")
                                .font(.headline)
                            HStack(spacing: 14) {
                                Text(String(format: "%.1f km", summary.totalDistanceMeters / 1000.0))
                                Text(String(format: "極速 %.0f km/h", summary.maxSpeedKmh))
                                Text("經過測速 \(summary.cameraPassCount) 支")
                                if summary.overspeedCount > 0 {
                                    Text("超速 \(summary.overspeedCount) 次")
                                        .foregroundStyle(.red)
                                        .bold()
                                }
                            }
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .onDelete { offsets in
                    for idx in offsets {
                        let rec = tripRecords[idx]
                        let tid = rec.tripID
                        modelContext.delete(rec)
                        Task {
                            await recorder.trackStore.deleteTrackPoints(forTrip: tid)
                        }
                    }
                    try? modelContext.save()
                }
            }
        }
    }

    private func loadTripDetailsOffMain(trip: NKTripSummary) async {
        isLoadingTripDetails = true
        let pts = await recorder.trackStore.fetchTrackPoints(forTrip: trip.id)
        let passes: [NKRecordedCameraPass]
        if selectedCameraPasses.isEmpty {
            passes = await recorder.persistenceActor.fetchCameraPasses(forTrip: trip.id)
        } else {
            passes = selectedCameraPasses
        }
        let gpxURL = try? await recorder.trackStore.exportTripToGPX(trip: trip, cameraPasses: passes)
        guard !Task.isCancelled else { return }

        selectedPoints = pts
        selectedCameraPasses = passes
        exportedGpxURL = gpxURL
        isLoadingTripDetails = false
    }

    private func tripDetailReport(_ trip: NKTripSummary) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if isLoadingTripDetails {
                    ProgressView("正在載入 1Hz 軌跡與組裝 GPX 檔案...")
                        .frame(maxWidth: .infinity)
                        .frame(height: 220)
                } else {
                    SpeedGradientTrajectoryCanvas(points: selectedPoints, cameraPasses: selectedCameraPasses)
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }

                HStack {
                    StatTile(title: "總里程", value: String(format: "%.2f km", trip.totalDistanceMeters / 1000.0))
                    StatTile(title: "最高時速", value: String(format: "%.1f km/h", trip.maxSpeedKmh))
                    StatTile(title: "測速通過", value: "\(selectedCameraPasses.count) 處")
                }

                if let gpxURL = exportedGpxURL {
                    ShareLink(item: gpxURL) {
                        Label("匯出標準 .gpx 軌跡與測速點檔", systemImage: "square.and.arrow.up")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(theme.routeGlowColor, in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(.black)
                    }
                }

                Text("經過測速桿瞬間時速明細（Virtual Gate 線性內插）")
                    .font(.headline)

                if selectedCameraPasses.isEmpty {
                    Text("本趟行程未經過固定測速或區間測速門檻。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(selectedCameraPasses) { pass in
                        let isOver = pass.speedDeltaKmh > 0
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(pass.isSectionAverage ? "區間測速終點 #\(pass.cameraID)" : "測速桿 #\(pass.cameraID)")
                                    .font(.subheadline.bold())
                                Text(pass.timestamp, style: .time)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(String(format: "通過 %.1f km/h", pass.passSpeedKmh))
                                    .font(.headline.monospacedDigit())
                                    .foregroundStyle(isOver ? .red : .green)
                                Text(
                                    isOver
                                    ? String(format: "限速 %d (超速 +%.1f)", pass.speedLimitKmh, pass.speedDeltaKmh)
                                    : "限速 \(pass.speedLimitKmh) km/h (安全)"
                                )
                                .font(.caption2.bold())
                                .foregroundStyle(isOver ? .red : .secondary)
                            }
                        }
                        .padding(12)
                        .background(
                            (isOver ? Color.red : Color.green).opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 14)
                        )
                    }
                }
            }
            .padding()
        }
    }
}

private struct StatTile: View {
    let title: String
    let value: String
    var body: some View {
        VStack(spacing: 4) {
            Text(value).font(.headline.monospacedDigit())
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Renders the recorded trajectory colored by instantaneous speed (`<40` emerald -> `40..70` cyan -> `70..95` amber -> `>=95` crimson).
private struct SpeedGradientTrajectoryCanvas: View {
    let points: [NKTripTrackPoint]
    let cameraPasses: [NKRecordedCameraPass]

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: "#0B111E")))
            guard points.count >= 2 else { return }

            let lats = points.map(\.latitude)
            let lons = points.map(\.longitude)
            let minLat = lats.min()!, maxLat = lats.max()!
            let minLon = lons.min()!, maxLon = lons.max()!
            let spanLat = max(maxLat - minLat, 0.001)
            let spanLon = max(maxLon - minLon, 0.001)
            let pad: CGFloat = 22

            func project(_ lat: Double, _ lon: Double) -> CGPoint {
                let x = pad + CGFloat((lon - minLon) / spanLon) * (size.width - pad * 2)
                let y = size.height - pad - CGFloat((lat - minLat) / spanLat) * (size.height - pad * 2)
                return CGPoint(x: x, y: y)
            }

            for i in 0..<(points.count - 1) {
                var seg = Path()
                seg.move(to: project(points[i].latitude, points[i].longitude))
                seg.addLine(to: project(points[i + 1].latitude, points[i + 1].longitude))
                let spd = points[i].speedKmh
                let col: Color = spd < 40 ? .green : (spd < 70 ? .cyan : (spd < 95 ? .orange : .red))
                ctx.stroke(seg, with: .color(col), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
            }

            for cam in cameraPasses {
                let pt = project(cam.latitude, cam.longitude)
                let rect = CGRect(x: pt.x - 6, y: pt.y - 6, width: 12, height: 12)
                ctx.fill(Path(ellipseIn: rect), with: .color(cam.speedDeltaKmh > 0 ? .red : .yellow))
            }
        }
    }
}

#Preview("TripBlackBox SwiftData Battle Report") {
    let deps = NKAppDependencies(inMemoryPreview: true)
    TripHistoryView(recorder: deps.tripRecorder, theme: deps.themeManager)
        .modelContainer(deps.modelContainer)
}
