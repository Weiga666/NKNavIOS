import SwiftUI
import CoreLocation
#if canImport(UIKit)
import UIKit
#endif
import NKMapCoreSwift

// MARK: - Persisted Parked Vehicle Store (Easter Egg #2)

public struct NKParkedVehicleRecord: Codable, Sendable, Equatable {
    public let latitude: Double
    public let longitude: Double
    public let savedAt: Date
    public let roadName: String
    public let detailAddress: String
    public var note: String

    public var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

@MainActor
@Observable
public final class NKParkedVehicleStore {
    public private(set) var record: NKParkedVehicleRecord?

    private static let storageKey = "nknav.easteregg.parkedVehicle.v1"

    public init() {
        load()
    }

    public func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode(NKParkedVehicleRecord.self, from: data) else {
            record = nil
            return
        }
        record = decoded
    }

    public func saveSpot(
        coordinate: CLLocationCoordinate2D,
        roadName: String,
        detailAddress: String,
        note: String
    ) {
        let rec = NKParkedVehicleRecord(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            savedAt: Date(),
            roadName: roadName,
            detailAddress: detailAddress,
            note: note
        )
        record = rec
        persist()
    }

    public func updateNote(_ note: String) {
        guard var current = record else { return }
        current.note = note
        record = current
        persist()
    }

    public func clear() {
        record = nil
        UserDefaults.standard.removeObject(forKey: Self.storageKey)
    }

    private func persist() {
        guard let record, let data = try? JSONEncoder().encode(record) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
}

// MARK: - Easter Egg #1: Night Windshield HUD Mirror Projection Mode

/// Full-screen pure OLED black, horizontally mirrored Windshield HUD projection (`Req #66`).
/// Trigger: Long-press the right-side Speedometer cluster in the top banner.
public struct WindshieldHudMirrorView: View {
    public let nav: NavSessionController
    public let theme: ThemeManager
    public var onDismiss: () -> Void

    @State private var isMirrored: Bool = true
    @State private var showControls: Bool = true
    @State private var hideControlsTask: Task<Void, Never>?

    public init(nav: NavSessionController, theme: ThemeManager, onDismiss: @escaping () -> Void) {
        self.nav = nav
        self.theme = theme
        self.onDismiss = onDismiss
    }

    private var effectiveSpeedLimit: Int {
        if let cam = nav.approachingCameras.first, cam.speedLimitKmh > 0 {
            return cam.speedLimitKmh
        }
        if let zone = nav.activeSectionSpeedZone, zone.speedLimitKmh > 0 {
            return zone.speedLimitKmh
        }
        return nav.currentSpeedLimitKmh
    }

    public var body: some View {
        let roundedSpeed = Int(nav.currentSpeedKmh.rounded())
        let limit = effectiveSpeedLimit
        let tol = theme.overspeedToleranceKmh
        let isOverGrace = theme.enableOverspeedWarning && limit > 0 && roundedSpeed > (limit + tol)
        let isWithinGrace = theme.enableOverspeedWarning && limit > 0 && roundedSpeed > limit && !isOverGrace
        let speedColor: Color = isOverGrace ? .red : (isWithinGrace ? .yellow : Color(hex: "#38BDF8"))
        let activeStep: NKRouteStep? = {
            guard nav.driveMode == .activeNavigation,
                  let route = nav.activeRoute,
                  nav.currentStepIndex < route.steps.count else { return nil }
            return route.steps[nav.currentStepIndex]
        }()

        ZStack {
            Color.black.ignoresSafeArea()

            // Mirrored projection canvas (place phone flat on dashboard at night to reflect onto windshield)
            VStack(spacing: 24) {
                if let step = activeStep {
                    HStack(spacing: 18) {
                        Image(systemName: step.maneuver.sfSymbolName)
                            .font(.system(size: 54, weight: .bold))
                            .foregroundStyle(Color(hex: "#22D3EE"))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(NavigationHUDView.formatDistance(nav.distanceToNextManeuverMeters))
                                .font(.system(size: 42, weight: .black, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white)
                            Text(step.roadName.isEmpty ? "繼續行駛" : step.roadName)
                                .font(.title2.bold())
                                .foregroundStyle(Color.white.opacity(0.85))
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 24)
                }

                HStack(alignment: .center, spacing: 26) {
                    VStack(spacing: 2) {
                        Text("\(roundedSpeed)")
                            .font(.system(size: 118, weight: .black, design: .rounded).monospacedDigit())
                            .foregroundStyle(speedColor)
                            .minimumScaleFactor(0.65)
                            .lineLimit(1)
                        Text("KM/H")
                            .font(.title3.weight(.heavy))
                            .foregroundStyle(speedColor.opacity(0.75))
                    }

                    if limit > 0 {
                        Text("\(limit)")
                            .font(.system(size: 36, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(width: 82, height: 82)
                            .overlay(Circle().strokeBorder(Color.red, lineWidth: 7))
                    }
                }

                if let cam = nav.approachingCameras.first {
                    HStack(spacing: 12) {
                        Image(systemName: "camera.metering.spot")
                            .font(.title2.bold())
                            .foregroundStyle(.yellow)
                        Text("\(cam.categoryLabel)  \(max(10, Int((cam.distanceMeters / 10.0).rounded() * 10)))m")
                            .font(.title2.weight(.heavy).monospacedDigit())
                            .foregroundStyle(.yellow)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .overlay(
                        Capsule().strokeBorder(Color.yellow.opacity(0.85), lineWidth: 2)
                    )
                } else if !nav.currentRoadName.isEmpty {
                    Text(nav.currentRoadName)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.68))
                        .lineLimit(1)
                }
            }
            .padding(24)
            .scaleEffect(x: isMirrored ? -1.0 : 1.0, y: 1.0)
            .allowsHitTesting(false)

            // Non-mirrored subtle control strip (auto-fades after 5 seconds so windshield reflection stays pure)
            if showControls {
                VStack {
                    HStack {
                        Text(isMirrored ? "擋風玻璃鏡像投影中（平放儀表板）" : "純黑夜間大字模式（未鏡像）")
                            .font(.caption.bold())
                            .foregroundStyle(Color.white.opacity(0.72))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.12), in: Capsule())
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 14)

                    Spacer()

                    HStack(spacing: 14) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                isMirrored.toggle()
                            }
                            scheduleHideControls()
                        } label: {
                            Label(isMirrored ? "切換正向" : "切換鏡像", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right.fill")
                                .font(.subheadline.bold())
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                                .background(Color.white.opacity(0.18), in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)

                        Button {
                            onDismiss()
                        } label: {
                            Label("結束抬頭投影", systemImage: "xmark.circle.fill")
                                .font(.subheadline.bold())
                                .padding(.horizontal, 18)
                                .padding(.vertical, 11)
                                .background(Color.red.opacity(0.85), in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.bottom, 28)
                }
                .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) {
                showControls.toggle()
            }
            if showControls {
                scheduleHideControls()
            }
        }
        .onAppear {
            scheduleHideControls()
        }
        .onDisappear {
            hideControlsTask?.cancel()
        }
        .statusBarHidden(true)
    }

    private func scheduleHideControls() {
        hideControlsTask?.cancel()
        hideControlsTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5.0))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) {
                showControls = false
            }
        }
    }
}

// MARK: - Easter Egg #2: Parked Vehicle Finder Radar

/// One-tap parking spot memory + live compass finder radar (`Req #66`).
/// Trigger: Long-press the Compass button OR triple-tap the bottom Road Footer Strip.
public struct ParkedVehicleFinderSheetView: View {
    public let nav: NavSessionController
    public let store: NKParkedVehicleStore
    public let theme: ThemeManager
    public var onNavigateToParkedSpot: (CLLocationCoordinate2D, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var noteDraft: String = ""
    @State private var copiedToast: Bool = false

    private let quickBayPresets = ["B1", "B2", "B3", "平面格", "路邊停車格", "騎樓旁"]

    public init(
        nav: NavSessionController,
        store: NKParkedVehicleStore,
        theme: ThemeManager,
        onNavigateToParkedSpot: @escaping (CLLocationCoordinate2D, String) -> Void
    ) {
        self.nav = nav
        self.store = store
        self.theme = theme
        self.onNavigateToParkedSpot = onNavigateToParkedSpot
    }

    public var body: some View {
        NavigationStack {
            List {
                if let spot = store.record {
                    Section("愛車尋車雷達") {
                        parkedRadarCard(spot: spot)
                            .listRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
                    }

                    Section("停車位置備註（樓層／柱號）") {
                        TextField("例：B2 C區 18號柱", text: $noteDraft)
                            .writingToolsBehavior(.disabled)
                            .onSubmit {
                                store.updateNote(noteDraft)
                            }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(quickBayPresets, id: \.self) { tag in
                                    Button(tag) {
                                        if noteDraft.isEmpty {
                                            noteDraft = tag
                                        } else if !noteDraft.contains(tag) {
                                            noteDraft += " \(tag)"
                                        }
                                        store.updateNote(noteDraft)
                                    }
                                    .buttonStyle(.bordered)
                                    .font(.caption2.bold())
                                }
                            }
                        }
                        if noteDraft != spot.note {
                            Button("儲存備註") {
                                store.updateNote(noteDraft)
                            }
                            .font(.subheadline.bold())
                            .foregroundStyle(theme.routeGlowColor)
                        }
                    }

                    Section("快速操作") {
                        Button {
                            let label = spot.note.isEmpty ? "停車位置（\(spot.roadName)）" : "愛車：\(spot.note)"
                            dismiss()
                            onNavigateToParkedSpot(spot.coordinate, label)
                        } label: {
                            Label("導航回愛車位置", systemImage: "location.fill")
                                .font(.subheadline.bold())
                                .foregroundStyle(.green)
                        }

                        Button {
                            let txt = formatSpotShareText(spot)
                            UIPasteboard.general.string = txt
                            copiedToast = true
                        } label: {
                            Label(copiedToast ? "已複製停車座標與備註" : "複製停車位置給同行親友", systemImage: copiedToast ? "checkmark.circle.fill" : "doc.on.doc")
                        }

                        Button {
                            saveCurrentLocationAsParked()
                        } label: {
                            Label("以目前位置覆蓋更新停車點", systemImage: "mappin.and.ellipse")
                                .foregroundStyle(theme.routeGlowColor)
                        }

                        Button(role: .destructive) {
                            store.clear()
                            noteDraft = ""
                        } label: {
                            Label("已取車・清除停車紀錄", systemImage: "trash")
                        }
                    }
                } else {
                    Section {
                        VStack(spacing: 14) {
                            Image(systemName: "parkingsign.circle.fill")
                                .font(.system(size: 52))
                                .foregroundStyle(theme.routeGlowColor.gradient)
                            Text("尚未記錄停車位置")
                                .font(.headline.bold())
                            Text("記錄目前愛車位置、路段門牌與地下室柱號，離開逛街後可隨時開啟指北雷達找車或一鍵導航返回。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }

                    Section("停車備註（選填）") {
                        TextField("例：B2 C區 18號柱", text: $noteDraft)
                            .writingToolsBehavior(.disabled)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(quickBayPresets, id: \.self) { tag in
                                    Button(tag) {
                                        noteDraft = noteDraft.isEmpty ? tag : "\(noteDraft) \(tag)"
                                    }
                                    .buttonStyle(.bordered)
                                    .font(.caption2.bold())
                                }
                            }
                        }
                    }

                    Section {
                        Button {
                            saveCurrentLocationAsParked()
                        } label: {
                            Label("立即標記目前位置為停車點", systemImage: "pin.fill")
                                .font(.headline.bold())
                                .frame(maxWidth: .infinity, alignment: .center)
                                .foregroundStyle(theme.routeGlowColor)
                        }
                    }
                }
            }
            .navigationTitle("找車雷達與停車定位")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                noteDraft = store.record?.note ?? ""
            }
        }
    }

    @ViewBuilder
    private func parkedRadarCard(spot: NKParkedVehicleRecord) -> some View {
        let cur = nav.currentCoordinate
        let distMeters = Self.distanceMeters(from: cur, to: spot.coordinate)
        let bearing = Self.bearingDegrees(from: cur, to: spot.coordinate)
        let relativeDeg = bearing - nav.currentHeading

        TimelineView(.periodic(from: .now, by: 30)) { context in
            let elapsedMins = max(0, Int(context.date.timeIntervalSince(spot.savedAt) / 60.0))
            let elapsedStr = elapsedMins >= 60
                ? "已停 \(elapsedMins / 60) 小時 \(elapsedMins % 60) 分"
                : "已停 \(elapsedMins) 分鐘"

            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(theme.routeGlowColor.opacity(0.16))
                        .frame(width: 68, height: 68)
                    Circle()
                        .strokeBorder(theme.routeGlowColor.opacity(0.55), lineWidth: 2)
                        .frame(width: 68, height: 68)
                    Image(systemName: "location.north.fill")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(theme.routeGlowColor)
                        .rotationEffect(.degrees(relativeDeg))
                        .animation(.easeOut(duration: 0.25), value: relativeDeg)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(distMeters >= 1000
                         ? String(format: "距離愛車 %.2f km", distMeters / 1000.0)
                         : "距離愛車 \(Int(distMeters.rounded())) 公尺")
                        .font(.title3.weight(.heavy).monospacedDigit())
                    Text(spot.detailAddress.isEmpty ? spot.roadName : spot.detailAddress)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        Label(elapsedStr, systemImage: "clock.fill")
                            .font(.caption2.bold())
                            .foregroundStyle(.orange)
                        if !spot.note.isEmpty {
                            Text("• \(spot.note)")
                                .font(.caption2.bold())
                                .foregroundStyle(theme.routeGlowColor)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    private func saveCurrentLocationAsParked() {
        let road = nav.currentRoadName.isEmpty ? "目前定位點" : nav.currentRoadName
        var parts: [String] = []
        if !nav.currentAdminDistrict.isEmpty { parts.append(nav.currentAdminDistrict) }
        if !nav.currentRoadName.isEmpty { parts.append(nav.currentRoadName) }
        if !nav.currentNearbyDoorplate.isEmpty { parts.append(nav.currentNearbyDoorplate) }
        let detail = parts.joined(separator: " ")
        store.saveSpot(
            coordinate: nav.currentCoordinate,
            roadName: road,
            detailAddress: detail.isEmpty ? String(format: "%.5f, %.5f", nav.currentCoordinate.latitude, nav.currentCoordinate.longitude) : detail,
            note: noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func formatSpotShareText(_ spot: NKParkedVehicleRecord) -> String {
        var lines = ["【NKNav 停車位置】"]
        if !spot.detailAddress.isEmpty { lines.append("地點：\(spot.detailAddress)") }
        if !spot.note.isEmpty { lines.append("備註：\(spot.note)") }
        lines.append(String(format: "座標：%.6f, %.6f", spot.latitude, spot.longitude))
        lines.append(String(format: "https://maps.google.com/?q=%.6f,%.6f", spot.latitude, spot.longitude))
        return lines.joined(separator: "\n")
    }

    private static func distanceMeters(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let locA = CLLocation(latitude: a.latitude, longitude: a.longitude)
        let locB = CLLocation(latitude: b.latitude, longitude: b.longitude)
        return locA.distance(from: locB)
    }

    private static func bearingDegrees(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180.0
        let lat2 = b.latitude * .pi / 180.0
        let dLon = (b.longitude - a.longitude) * .pi / 180.0
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return fmod(atan2(y, x) * 180.0 / .pi + 360.0, 360.0)
    }
}

// MARK: - Easter Egg #3: Emergency Roadside Rescue / Reporting Location SOS Card

/// High-contrast large-font Taiwan roadside location card for 110 / 119 / 1968 highway rescue (`Req #66`).
/// Trigger: Long-press the bottom Road Footer Strip.
public struct EmergencyLocationCardSheetView: View {
    public let nav: NavSessionController
    public let audio: AudioPromptManager
    public let theme: ThemeManager

    @Environment(\.dismiss) private var dismiss
    @State private var copied: Bool = false

    public init(nav: NavSessionController, audio: AudioPromptManager, theme: ThemeManager) {
        self.nav = nav
        self.audio = audio
        self.theme = theme
    }

    private var headlineLocation: String {
        if !nav.currentRouteNumber.isEmpty {
            var parts = [nav.currentRouteNumber]
            if !nav.currentRouteDirection.isEmpty { parts.append(nav.currentRouteDirection) }
            if let km = nav.currentRouteMileageKm {
                parts.append(String(format: "%.1fK", km))
            }
            return parts.joined(separator: " ")
        }
        var parts: [String] = []
        if !nav.currentAdminDistrict.isEmpty { parts.append(nav.currentAdminDistrict) }
        if !nav.currentRoadName.isEmpty { parts.append(nav.currentRoadName) }
        if !nav.currentNearbyDoorplate.isEmpty { parts.append(nav.currentNearbyDoorplate) }
        return parts.isEmpty ? "定位取得中..." : parts.joined(separator: " ")
    }

    private var copyableSummary: String {
        var lines = ["【NKNav 精準定位回報】", "位置：\(headlineLocation)"]
        if !nav.currentRoadName.isEmpty && !headlineLocation.contains(nav.currentRoadName) {
            lines.append("路段：\(nav.currentRoadName)")
        }
        if !nav.currentLaneLabel.isEmpty {
            lines.append("車道層級：\(nav.currentLaneLabel)")
        }
        lines.append(String(format: "WGS84 座標：%.6f, %.6f", nav.currentCoordinate.latitude, nav.currentCoordinate.longitude))
        lines.append(String(format: "Google 地圖：https://maps.google.com/?q=%.6f,%.6f", nav.currentCoordinate.latitude, nav.currentCoordinate.longitude))
        return lines.joined(separator: "\n")
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("精準位置大字回報卡", systemImage: "sos.circle.fill")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(.red)
                            Spacer()
                            if !nav.currentLaneLabel.isEmpty {
                                Text(nav.currentLaneLabel)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.orange.opacity(0.22), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                        }

                        Text(headlineLocation)
                            .font(.system(size: 28, weight: .black))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)

                        if !nav.currentRouteNumber.isEmpty && !nav.currentRoadName.isEmpty {
                            Text(nav.currentRoadName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("WGS84 經緯度")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(String(format: "%.6f, %.6f", nav.currentCoordinate.latitude, nav.currentCoordinate.longitude))
                                    .font(.callout.weight(.bold).monospacedDigit())
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("目前行進方位")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text("\(Int(nav.currentHeading.rounded()))°")
                                    .font(.callout.weight(.bold).monospacedDigit())
                            }
                        }
                    }
                    .padding(18)
                    .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.red.opacity(0.45), lineWidth: 1.5)
                    )

                    HStack(spacing: 10) {
                        Button {
                            UIPasteboard.general.string = copyableSummary
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            copied = true
                        } label: {
                            Label(copied ? "已複製完整位置" : "一鍵複製位置", systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc.fill")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(copied ? Color.green : theme.routeGlowColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)

                        Button {
                            let spoken = nav.lastVoiceDebugSummary
                            if !spoken.isEmpty && spoken != "尚未播報" {
                                // Strip diagnostic bracket prefix "[P2 ...] " if present before replaying
                                let cleaned: String = {
                                    if let closeIdx = spoken.firstIndex(of: "]") {
                                        return String(spoken[spoken.index(after: closeIdx)...]).trimmingCharacters(in: .whitespaces)
                                    }
                                    return spoken
                                }()
                                audio.enqueueGuidedTurnSpeech(cleaned, urgent: true)
                            } else {
                                audio.enqueueSpokenText("目前位於 \(headlineLocation)", urgent: true)
                            }
                        } label: {
                            Label("重播語音", systemImage: "speaker.wave.2.fill")
                                .font(.subheadline.bold())
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .background(Color.secondary.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .foregroundStyle(.primary)
                        }
                        .buttonStyle(.plain)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("台灣常用救援專線（點擊直撥）")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            quickDialChip(number: "110", title: "報案", tint: .blue)
                            quickDialChip(number: "119", title: "救護", tint: .red)
                            quickDialChip(number: "1968", title: "國道救援", tint: .green)
                            quickDialChip(number: "1999", title: "市民熱線", tint: .orange)
                        }
                    }
                    .padding(14)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .padding(16)
            }
            .navigationTitle("精準位置救援卡")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { dismiss() }
                }
            }
        }
    }

    private func quickDialChip(number: String, title: String, tint: Color) -> some View {
        Button {
            if let url = URL(string: "tel://\(number)") {
                UIApplication.shared.open(url)
            }
        } label: {
            VStack(spacing: 2) {
                Text(number)
                    .font(.subheadline.weight(.black).monospacedDigit())
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Easter Egg #4: Interactive Easter Egg Handbook

public struct EasterEggGuideSheetView: View {
    public let theme: ThemeManager
    public var onLaunchWindshieldHud: () -> Void
    public var onLaunchParkedFinder: () -> Void
    public var onLaunchEmergencyCard: () -> Void

    @Environment(\.dismiss) private var dismiss

    public init(
        theme: ThemeManager,
        onLaunchWindshieldHud: @escaping () -> Void,
        onLaunchParkedFinder: @escaping () -> Void,
        onLaunchEmergencyCard: @escaping () -> Void
    ) {
        self.theme = theme
        self.onLaunchWindshieldHud = onLaunchWindshieldHud
        self.onLaunchParkedFinder = onLaunchParkedFinder
        self.onLaunchEmergencyCard = onLaunchEmergencyCard
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    eggRow(
                        icon: "sparkles.tv.fill",
                        tint: .cyan,
                        title: "夜間擋風玻璃 HUD 鏡像投影",
                        trigger: "長按頂部「右側時速數字」",
                        desc: "切換純黑 OLED 鏡像超大字體時速與下個轉向，晚上平放儀表板即可將車速直接投影在擋風玻璃上。",
                        actionTitle: "立即試用",
                        action: {
                            dismiss()
                            onLaunchWindshieldHud()
                        }
                    )

                    eggRow(
                        icon: "parkingsign.circle.fill",
                        tint: .green,
                        title: "一鍵停車定位與找車雷達",
                        trigger: "長按「指北針」或連點三下「底部路名列」",
                        desc: "記住停車座標、門牌與地下室柱號（如 B2 C區 18 號），提供即時箭頭方位雷達、停車計時與導航回愛車。",
                        actionTitle: "立即開啟",
                        action: {
                            dismiss()
                            onLaunchParkedFinder()
                        }
                    )

                    eggRow(
                        icon: "sos.circle.fill",
                        tint: .red,
                        title: "道路救援／報案精準位置大字卡",
                        trigger: "長按「底部路名／里程列」",
                        desc: "爆胎、拋錨或報案時一秒顯示國道里程（如國道1號 南下 24.5K）或精準門牌＋WGS84 座標，支援一鍵複製、重播語音與直撥 1968／110。",
                        actionTitle: "立即開啟",
                        action: {
                            dismiss()
                            onLaunchEmergencyCard()
                        }
                    )

                    eggRow(
                        icon: "hand.tap.fill",
                        tint: .purple,
                        title: "沉浸無干擾自動隱藏介面",
                        trigger: "7 秒未觸控自動收合・輕點地圖喚醒",
                        desc: "行駛中自動收起右側工具列與非必要按鈕，只保留導航指向、速限測速與精簡 ETA，輕點地圖即可優雅展開。",
                        actionTitle: nil,
                        action: nil
                    )

                    eggRow(
                        icon: "wrench.and.screwdriver.fill",
                        tint: .orange,
                        title: "開發者虛擬定位與調試模式",
                        trigger: "長按右側「設定齒輪」",
                        desc: "可自由指定全台任意起點進行模擬導航、車速倍速調整與語音狀態機檢視，再次長按設定即還原真實 GPS。",
                        actionTitle: nil,
                        action: nil
                    )
                } header: {
                    Text("已探索的隱藏實用彩蛋（5 項）")
                } footer: {
                    Text("提示：點擊設定中心底部的版本資訊 5 次亦可隨時叫出本彩蛋秘笈。")
                }
            }
            .navigationTitle("隱藏彩蛋與實用快捷")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func eggRow(
        icon: String,
        tint: Color,
        title: String,
        trigger: String,
        desc: String,
        actionTitle: String?,
        action: (() -> Void)?
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.bold())
                    Text("觸發方式：\(trigger)")
                        .font(.caption2.bold())
                        .foregroundStyle(tint)
                }
                Spacer()
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .font(.caption.bold())
                        .buttonStyle(.borderedProminent)
                        .tint(tint)
                }
            }
            Text(desc)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }
}
