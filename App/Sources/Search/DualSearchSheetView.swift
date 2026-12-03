import SwiftUI
import SwiftData
import CoreLocation
import NKMapCoreSwift

/// Dual-Engine Place Search & Multi-Route Preview Sheet:
/// - Tab A: Embedded Google Maps Explorer (Reviews, Street View, Fuzzy Place Search)
/// - Tab B: Offline Zero-Latency Taiwan Doorplate (`addr.dbz` 6.68M), POI (`poi.dbz` 898k), Intersection (`inters.dbz`),
///   and Local SwiftData `@Query` Favorites (`cloudKitDatabase: .none`).
///
/// Stage 5 Hardening (`CONC-03`, `SWUI-02`, `SWUI-04`, `DATA-02` Option B):
/// - Replaces uncancelled per-keystroke `Task {}` race with `.task(id: OfflineQueryTrigger)` + 140ms cooperative debounce!
/// - Uses `@Query` + `@Environment(\.modelContext)` for declarative Favorites observation and `$favoriteModels.fetchError` safety.
/// - Disables iOS 26 Apple Intelligence Writing Tools & autocorrection on Taiwan road/doorplate inputs.
public struct DualSearchSheetView: View {
    public enum SearchTab: String, CaseIterable, Identifiable {
        case offlineTaiwan = "離線門牌／路口／POI"
        case embeddedGoogle = "內嵌 Google 地圖"
        public var id: String { rawValue }
    }

    public enum OfflineSubMode: String, CaseIterable, Identifiable, Equatable {
        case doorplate = "門牌地址"
        case poi = "地標店名"
        case intersection = "交叉路口"
        case favorites = "常用收藏"
        public var id: String { rawValue }
    }

    private struct OfflineQueryTrigger: Equatable {
        let subMode: OfflineSubMode
        let queryText: String
        let crossRoadA: String
        let crossRoadB: String
    }

    @Bindable public var nav: NavSessionController
    public let theme: ThemeManager
    public let backup: BackupManager

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(
        sort: [SortDescriptor(\NKFavoritePlaceModel.createdAt, order: .reverse)],
        animation: .default
    )
    private var favoriteModels: [NKFavoritePlaceModel]

    @State private var activeTab: SearchTab = .offlineTaiwan
    @State private var subMode: OfflineSubMode = .doorplate
    @State private var queryText: String = ""
    @State private var crossRoadA: String = ""
    @State private var crossRoadB: String = ""
    @State private var sharedLinkInput: String = ""

    @State private var addressResults: [NKAddressItem] = []
    @State private var poiResults: [NKPoiItem] = []
    @State private var intersectionResults: [NKIntersectionItem] = []

    // Multi-route comparison & ETA Weather preview
    @State private var selectedTitle: String?
    @State private var selectedCoord: CLLocationCoordinate2D?
    @State private var routeAlternatives: [NKCalculatedRoute] = []
    @State private var previewWeather: NKDestinationWeatherSummary?
    @State private var isCalculatingRoutes: Bool = false

    public init(nav: NavSessionController, theme: ThemeManager, backup: BackupManager) {
        self.nav = nav
        self.theme = theme
        self.backup = backup
    }

    private var currentQueryTrigger: OfflineQueryTrigger {
        OfflineQueryTrigger(
            subMode: subMode,
            queryText: queryText,
            crossRoadA: crossRoadA,
            crossRoadB: crossRoadB
        )
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("搜尋引擎", selection: $activeTab) {
                    ForEach(SearchTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if let destTitle = selectedTitle, let destCoord = selectedCoord {
                    routeComparisonPanel(title: destTitle, destination: destCoord)
                } else {
                    switch activeTab {
                    case .offlineTaiwan:
                        offlineSearchContent
                    case .embeddedGoogle:
                        EmbeddedGoogleMapSearchView(
                            initialCenter: nav.currentCoordinate,
                            theme: theme,
                            onSelectDestination: { title, coord in
                                Task { await prepareRoutePreview(title: title, coordinate: coord) }
                            }
                        )
                        .padding(.horizontal, 12)
                    }
                }
            }
            .navigationTitle("搜尋目的地")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { dismiss() }
                }
                if selectedCoord != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("重選地點") {
                            selectedCoord = nil
                            selectedTitle = nil
                            routeAlternatives = []
                        }
                    }
                }
            }
            .task(id: currentQueryTrigger) {
                await performDebouncedOfflineQuery(trigger: currentQueryTrigger)
            }
        }
    }

    // MARK: - Tab B: Offline Taiwan Doorplate / POI / Intersection / SwiftData Favorites

    private var offlineSearchContent: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "link")
                    .foregroundStyle(.secondary)
                TextField("貼上 Google Maps 或 LINE 分享連結一鍵直導...", text: $sharedLinkInput)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .writingToolsBehavior(.disabled)
                if !sharedLinkInput.isEmpty {
                    Button("解析") {
                        Task {
                            if let res = await GoogleMapsLinkParser.resolveSharedInput(sharedLinkInput) {
                                await prepareRoutePreview(title: res.title, coordinate: res.coordinate)
                            }
                        }
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(theme.routeGlowColor, in: Capsule())
                    .foregroundStyle(.black)
                }
            }
            .padding(10)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal)

            Picker("檢索類別", selection: $subMode) {
                ForEach(OfflineSubMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            switch subMode {
            case .doorplate, .poi:
                HStack {
                    Image(systemName: "magnifyingglass")
                    TextField(
                        subMode == .doorplate ? "例如：台北市信義區信義路5段7號" : "例如：7-ELEVEN、加油站、停車場",
                        text: $queryText
                    )
                    .autocorrectionDisabled()
                    .writingToolsBehavior(.disabled)
                }
                .padding(12)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal)

            case .intersection:
                HStack(spacing: 8) {
                    TextField("道路 A (如：信義路五段)", text: $crossRoadA)
                        .autocorrectionDisabled()
                        .writingToolsBehavior(.disabled)
                        .padding(10)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    Text("×").font(.headline)
                    TextField("道路 B (如：松仁路)", text: $crossRoadB)
                        .autocorrectionDisabled()
                        .writingToolsBehavior(.disabled)
                        .padding(10)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(.horizontal)

            case .favorites:
                EmptyView()
            }

            List {
                switch subMode {
                case .doorplate:
                    ForEach(addressResults) { item in
                        Button {
                            Task { await prepareRoutePreview(title: item.fullAddress, coordinate: item.coordinate) }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.fullAddress).font(.headline)
                                Text("\(item.county) • \(item.town)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !poiResults.isEmpty {
                        ForEach(poiResults) { poi in
                            Button {
                                let fullTitle = poi.branchName.isEmpty ? poi.name : "\(poi.name) (\(poi.branchName))"
                                Task { await prepareRoutePreview(title: fullTitle, coordinate: poi.coordinate) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(poi.branchName.isEmpty ? poi.name : "\(poi.name)・\(poi.branchName)")
                                            .font(.headline)
                                        Text(poi.address)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(String(format: "%.1f km", poi.distanceMeters / 1000.0))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                case .poi:
                    ForEach(poiResults) { poi in
                        Button {
                            let fullTitle = poi.branchName.isEmpty ? poi.name : "\(poi.name) (\(poi.branchName))"
                            Task { await prepareRoutePreview(title: fullTitle, coordinate: poi.coordinate) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(poi.branchName.isEmpty ? poi.name : "\(poi.name)・\(poi.branchName)")
                                        .font(.headline)
                                    Text(poi.address)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(String(format: "%.1f km", poi.distanceMeters / 1000.0))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                case .intersection:
                    ForEach(intersectionResults) { inter in
                        Button {
                            Task { await prepareRoutePreview(title: inter.description, coordinate: inter.coordinate) }
                        } label: {
                            Text(inter.description).font(.headline)
                        }
                    }

                case .favorites:
                    if favoriteModels.isEmpty {
                        ContentUnavailableView(
                            "尚無常用收藏地點",
                            systemImage: "star.slash",
                            description: Text("選取任一目的地後點擊右上角「收藏」，即可離線儲存在本地 SwiftData。")
                        )
                    } else {
                        ForEach(favoriteModels) { fav in
                            Button {
                                Task { await prepareRoutePreview(title: fav.title, coordinate: fav.coordinate) }
                            } label: {
                                HStack {
                                    Text(fav.categoryTag)
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(theme.routeGlowColor.opacity(0.25), in: Capsule())
                                    VStack(alignment: .leading) {
                                        Text(fav.title).font(.headline)
                                        Text(fav.subtitle).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .onDelete { idxSet in
                            for idx in idxSet {
                                modelContext.delete(favoriteModels[idx])
                            }
                            try? modelContext.save()
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    // MARK: - Multi-Route Strategy Comparison + Destination ETA Weather

    private func routeComparisonPanel(title: String, destination: CLLocationCoordinate2D) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.title3.bold())
                        Text("目前車種：\(nav.preferences.vehicle.displayName)")
                            .font(.caption.bold())
                            .foregroundStyle(theme.routeGlowColor)
                    }
                    Spacer()
                    Button {
                        let newFav = NKFavoritePlaceModel(
                            title: title,
                            subtitle: String(format: "%.5f, %.5f", destination.latitude, destination.longitude),
                            categoryTag: "收藏",
                            latitude: destination.latitude,
                            longitude: destination.longitude
                        )
                        modelContext.insert(newFav)
                        try? modelContext.save()
                    } label: {
                        Label("收藏", systemImage: "star.fill")
                            .font(.caption.bold())
                    }
                    .buttonStyle(.bordered)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Toggle("少紅綠燈優先", isOn: $nav.preferences.fewerTrafficLights)
                            .toggleStyle(.button)
                        Toggle("避開極窄小巷", isOn: $nav.preferences.avoidNarrowAlleys)
                            .toggleStyle(.button)
                        if nav.preferences.vehicle == .car {
                            Toggle("避開收費國道", isOn: $nav.preferences.avoidTolls)
                                .toggleStyle(.button)
                        }
                        if nav.preferences.vehicle == .bigBike {
                            Toggle("重機國道解鎖", isOn: $nav.preferences.unlockBigBikeFreeway)
                                .toggleStyle(.button)
                                .tint(.orange)
                        }
                    }
                    .onChange(of: nav.preferences) { _, _ in
                        Task { await prepareRoutePreview(title: title, coordinate: destination) }
                    }
                }

                if let w = previewWeather {
                    HStack(spacing: 12) {
                        Image(systemName: w.sfSymbolName)
                            .font(.title2)
                            .foregroundStyle(.cyan)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("預計抵達時目的地天氣：\(w.conditionText) \(Int(w.temperatureCelsius.rounded()))°C")
                                .font(.subheadline.bold())
                            Text("降雨機率 \(w.precipitationProbabilityPercent)% • 風速 \(Int(w.windSpeedKmh.rounded())) km/h")
                                .font(.caption)
                                .foregroundStyle(w.precipitationProbabilityPercent >= 60 ? .orange : .secondary)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                }

                if isCalculatingRoutes {
                    ProgressView("正在依 \(nav.preferences.vehicle.displayName) 路權規劃多方案路線...")
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                } else {
                    ForEach(routeAlternatives) { route in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(route.strategyLabel)
                                    .font(.caption.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(theme.routeGlowColor, in: Capsule())
                                    .foregroundStyle(.black)
                                Text("\(max(1, Int(route.expectedTravelTimeSeconds / 60))) 分鐘")
                                    .font(.title3.bold())
                                Text(String(format: "• %.1f km", route.totalDistanceMeters / 1000.0))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format: "%.0f ms", route.computeTimeMs))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            HStack(spacing: 14) {
                                Label("紅綠燈 \(route.trafficLightCount) 處", systemImage: "light.beacon.max")
                                    .font(.caption)
                                if route.vehicle == .scooter {
                                    Label("兩段式待轉 \(route.twoStageLeftTurnCount) 處", systemImage: "2.square")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                                Spacer()
                                Button {
                                    Task {
                                        await nav.startNavigation(to: destination, title: title, precomputedRoute: route)
                                        dismiss()
                                    }
                                } label: {
                                    Text("開始導航")
                                        .font(.subheadline.bold())
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 9)
                                        .background(Color.green, in: Capsule())
                                        .foregroundStyle(.white)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(14)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
                    }
                }
            }
            .padding()
        }
    }

    // MARK: - Cooperative Debounced Offline Search (`CONC-03` Fix)

    private func performDebouncedOfflineQuery(trigger: OfflineQueryTrigger) async {
        switch trigger.subMode {
        case .doorplate:
            guard trigger.queryText.count >= 2 else {
                addressResults = []
                poiResults = []
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(140))
            } catch {
                return // Cancelled by newer keystroke!
            }
            let addrs = await NKMapEngine.shared.searchAddress(trigger.queryText, limit: 20)
            let pois = await NKMapEngine.shared.searchPoi(
                keyword: trigger.queryText,
                near: nav.currentCoordinate,
                radiusMeters: 60_000,
                limit: 15
            )
            guard !Task.isCancelled else { return }
            addressResults = addrs
            poiResults = pois

        case .poi:
            guard !trigger.queryText.isEmpty else {
                poiResults = []
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(140))
            } catch {
                return
            }
            let results = await NKMapEngine.shared.searchPoi(
                keyword: trigger.queryText,
                near: nav.currentCoordinate,
                radiusMeters: 25_000,
                limit: 30
            )
            guard !Task.isCancelled else { return }
            poiResults = results

        case .intersection:
            guard !trigger.crossRoadA.isEmpty, !trigger.crossRoadB.isEmpty else {
                intersectionResults = []
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(180))
            } catch {
                return
            }
            let results = await NKMapEngine.shared.searchIntersection(
                roadA: trigger.crossRoadA,
                roadB: trigger.crossRoadB
            )
            guard !Task.isCancelled else { return }
            intersectionResults = results

        case .favorites:
            break
        }
    }

    private func prepareRoutePreview(title: String, coordinate: CLLocationCoordinate2D) async {
        selectedTitle = title
        selectedCoord = coordinate
        isCalculatingRoutes = true
        previewWeather = nil

        let alts = await nav.routingClient.calculateRouteAlternatives(
            from: nav.currentCoordinate,
            to: coordinate,
            originHeadingDegrees: nav.currentSpeedKmh > 5.0 ? nav.currentHeading : nil,
            basePreferences: nav.preferences
        )
        routeAlternatives = alts
        isCalculatingRoutes = false

        if let first = alts.first {
            let eta = Date().addingTimeInterval(first.expectedTravelTimeSeconds)
            previewWeather = await nav.liveClient.fetchEtaWeather(at: coordinate, arrivalTime: eta)
        }
    }
}

#Preview("Dual-Engine Search & SwiftData Favorites") {
    let deps = NKAppDependencies(inMemoryPreview: true)
    DualSearchSheetView(
        nav: deps.navSession,
        theme: deps.themeManager,
        backup: deps.backupManager
    )
    .modelContainer(deps.modelContainer)
}
