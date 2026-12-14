import SwiftUI
import SwiftData
import CoreLocation
import NKMapCoreSwift

/// Req #50 & #82–#83 (v1.0.40): Google Maps-style Multi-Stop & Route Extension Manager
/// (`新增中途點` + `延長導航路線`) working seamlessly across:
/// 1. Active Navigation (`nav.driveMode == .activeNavigation`)
/// 2. Live Map Route Preview (`nav.driveMode == .routePreview`)
/// 3. Search Route Comparison Preview (`DualSearchSheetView` draft bindings)
public struct WaypointManagerSheetView: View {
    public enum StopActionMode: String, CaseIterable, Identifiable {
        case addStop
        case extendRoute

        public var id: String { rawValue }
    }

    /// Optional draft bindings used when editing stops inside Search (`DualSearchSheetView`)
    /// before entering Active Navigation or Map Route Preview.
    public struct DraftBindings {
        public let waypoints: Binding<[NKRouteWaypoint]>
        public let destinationTitle: Binding<String>
        public let destinationAddress: Binding<String>
        public let destinationCoordinate: Binding<CLLocationCoordinate2D>
        public let onRouteChanged: () async -> Void

        public init(
            waypoints: Binding<[NKRouteWaypoint]>,
            destinationTitle: Binding<String>,
            destinationAddress: Binding<String>,
            destinationCoordinate: Binding<CLLocationCoordinate2D>,
            onRouteChanged: @escaping () async -> Void
        ) {
            self.waypoints = waypoints
            self.destinationTitle = destinationTitle
            self.destinationAddress = destinationAddress
            self.destinationCoordinate = destinationCoordinate
            self.onRouteChanged = onRouteChanged
        }
    }

    @Bindable public var nav: NavSessionController
    public let theme: ThemeManager
    private let draft: DraftBindings?

    @Environment(\.dismiss) private var dismiss
    @Query(
        sort: [SortDescriptor(\NKFavoritePlaceModel.createdAt, order: .reverse)],
        animation: .default
    )
    private var favoriteModels: [NKFavoritePlaceModel]

    @State private var actionMode: StopActionMode = .addStop
    @State private var queryText: String = ""
    @State private var selectedQuickCategory: String?
    @State private var addressResults: [NKAddressItem] = []
    @State private var poiResults: [NKPoiItem] = []
    @State private var isSearching: Bool = false
    @State private var isUpdatingRoute: Bool = false

    private let quickCategories: [(zhTitle: String, enTitle: String, jaTitle: String, keyword: String, symbol: String, color: Color)] = [
        ("加油站", "Gas", "ガソリン", "加油站", "fuelpump.fill", .orange),
        ("7-ELEVEN", "7-ELEVEN", "7-ELEVEN", "7-ELEVEN", "storefront.fill", .green),
        ("全家", "FamilyMart", "ファミマ", "全家", "bag.fill", .blue),
        ("停車場", "Parking", "駐車場", "停車場", "parkingsign.circle.fill", .cyan),
        ("休息站", "Rest Area", "SA・PA", "服務區", "cup.and.saucer.fill", .purple)
    ]

    public init(nav: NavSessionController, theme: ThemeManager, draft: DraftBindings? = nil) {
        self.nav = nav
        self.theme = theme
        self.draft = draft
    }

    private var currentWaypoints: [NKRouteWaypoint] {
        draft?.waypoints.wrappedValue ?? nav.waypoints
    }

    private var currentDestinationName: String {
        if let d = draft {
            return d.destinationTitle.wrappedValue
        }
        return nav.destinationName
    }

    private var currentDestinationCoordinate: CLLocationCoordinate2D? {
        if let d = draft {
            return d.destinationCoordinate.wrappedValue
        }
        return nav.destinationCoordinate
    }

    public var body: some View {
        NavigationStack {
            List {
                // 1. Live Multi-Stop Itinerary Chain (Start -> Stops -> Final Destination)
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "location.circle.fill")
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(theme.tr("目前位置", "Current Location"))
                                .font(.subheadline.bold())
                            Text(nav.currentRoadName.isEmpty ? theme.tr("定位中...", "Locating...") : nav.currentRoadName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    ForEach(Array(currentWaypoints.enumerated()), id: \.element.id) { idx, wp in
                        HStack(spacing: 10) {
                            Text("\(idx + 1)")
                                .font(.caption.weight(.black).monospacedDigit())
                                .foregroundStyle(.black)
                                .frame(width: 22, height: 22)
                                .background(Color.orange, in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(wp.name)
                                    .font(.subheadline.bold())
                                    .lineLimit(1)
                                if !wp.address.isEmpty {
                                    Text(wp.address)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            if currentWaypoints.count > 1 && idx > 0 {
                                Button {
                                    performMoveWaypoint(from: IndexSet(integer: idx), to: idx - 1)
                                } label: {
                                    Image(systemName: "arrow.up.circle")
                                        .foregroundStyle(theme.routeGlowColor)
                                }
                                .buttonStyle(.plain)
                            }
                            Button(role: .destructive) {
                                performRemoveWaypoint(id: wp.id)
                            } label: {
                                Image(systemName: "trash.circle.fill")
                                    .foregroundStyle(.red.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .onMove { src, dst in
                        performMoveWaypoint(from: src, to: dst)
                    }

                    HStack(spacing: 10) {
                        Image(systemName: "flag.checkered.circle.fill")
                            .foregroundStyle(.red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(currentDestinationName.isEmpty ? theme.tr("目的地", "Destination") : currentDestinationName)
                                .font(.subheadline.bold())
                                .lineLimit(1)
                            Text(theme.tr("最終目的地", "Final Destination"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !currentWaypoints.isEmpty {
                            Button {
                                performSwapLastStopAndDestination()
                            } label: {
                                Image(systemName: "arrow.up.arrow.down.circle")
                                    .foregroundStyle(theme.routeGlowColor)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(theme.tr("與最後中途點對調", "Swap with last stop", "最後の経由地と入替"))

                            Button(role: .destructive) {
                                performPromoteLastStopToDestination()
                            } label: {
                                Image(systemName: "trash.circle.fill")
                                    .foregroundStyle(.red.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(theme.tr("移除最終目的地", "Remove final destination", "最終目的地を削除"))
                        }
                    }
                } header: {
                    HStack {
                        Text(theme.tr(
                            "目前行程順序（中途點 \(currentWaypoints.count) 處）",
                            "Itinerary (\(currentWaypoints.count) stops)",
                            "ルート順（経由地 \(currentWaypoints.count)件）"
                        ))
                        Spacer()
                        if isUpdatingRoute {
                            ProgressView().scaleEffect(0.75)
                        }
                    }
                }

                // 2. Google Maps-Style Action Mode Picker (Add Stop vs Extend Route) + Search
                Section {
                    Picker(
                        theme.tr("新增方式", "Action Mode", "追加方法"),
                        selection: $actionMode
                    ) {
                        Text(theme.tr("加入中途點", "Add Stop", "経由地を追加")).tag(StopActionMode.addStop)
                        Text(theme.tr("延長導航路線", "Extend Route", "ルートを延長")).tag(StopActionMode.extendRoute)
                    }
                    .pickerStyle(.segmented)

                    Text(actionMode == .addStop
                         ? theme.tr(
                             "新地點將插入在「最終目的地」之前經過。",
                             "The new place will be inserted as a stop before your final destination.",
                             "選択した地点を最終目的地の前の経由地として追加します。"
                         )
                         : theme.tr(
                             "原目的地將自動轉為中途點，並將新地點設為「最終目的地」延長行程。",
                             "Your current destination becomes a stop, and the new place becomes your final destination.",
                             "現在の目的地を経由地にし、選択した地点を新しい最終目的地として延長します。"
                         ))
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickCategories, id: \.zhTitle) { cat in
                                let isSelected = (selectedQuickCategory == cat.zhTitle)
                                Button {
                                    selectedQuickCategory = cat.zhTitle
                                    queryText = cat.keyword
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: cat.symbol)
                                            .font(.caption.bold())
                                            .foregroundStyle(isSelected ? .white : cat.color)
                                        Text(theme.tr(cat.zhTitle, cat.enTitle, cat.jaTitle))
                                            .font(.caption.bold())
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 7)
                                    .background(
                                        isSelected ? cat.color : cat.color.opacity(0.15),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField(
                            actionMode == .addStop
                                ? theme.tr("搜尋地址或地標加入中途點（如：中油、星巴克）", "Search address or place to add stop")
                                : theme.tr("搜尋地址或地標延長路線（設為新終點）", "Search place to extend route as new destination", "ルート延長先の住所・スポットを検索"),
                            text: $queryText
                        )
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        if !queryText.isEmpty {
                            Button {
                                queryText = ""
                                selectedQuickCategory = nil
                                addressResults = []
                                poiResults = []
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text(theme.tr("新增停靠點／延長路線", "Add Stop or Extend Route", "経由地追加・ルート延長"))
                }

                // 3. Offline Search Results (POIs & Addresses)
                if isSearching {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(theme.tr("正在搜尋離線圖資...", "Searching offline map data..."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if !poiResults.isEmpty {
                    Section(actionMode == .addStop
                            ? theme.tr("附近地標與店家（點擊加入中途點）", "Nearby Places (tap to add stop)")
                            : theme.tr("附近地標與店家（點擊延長路線）", "Nearby Places (tap to extend route)", "周辺スポット（タップで延長）")) {
                        ForEach(poiResults) { poi in
                            let displayTitle = poi.branchName.isEmpty ? poi.name : "\(poi.name)（\(poi.branchName)）"
                            placeResultRow(
                                title: displayTitle,
                                subtitle: poi.address,
                                distanceMeters: poi.distanceMeters,
                                coordinate: poi.coordinate
                            )
                        }
                    }
                }

                if !addressResults.isEmpty {
                    Section(actionMode == .addStop
                            ? theme.tr("台灣門牌地址（點擊加入中途點）", "Taiwan Addresses (tap to add stop)")
                            : theme.tr("台灣門牌地址（點擊延長路線）", "Taiwan Addresses (tap to extend route)", "住所検索結果（タップで延長）")) {
                        ForEach(addressResults) { addr in
                            placeResultRow(
                                title: addr.fullAddress,
                                subtitle: "\(addr.county)\(addr.town) \(addr.road)",
                                distanceMeters: nil,
                                coordinate: addr.coordinate
                            )
                        }
                    }
                }

                // 4. Favorites Quick Insert (when query is empty)
                if queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !favoriteModels.isEmpty {
                    Section(actionMode == .addStop
                            ? theme.tr("從常用收藏加入中途點", "Add Stop from Saved Places")
                            : theme.tr("從常用收藏延長路線", "Extend Route from Saved Places", "保存済みからルート延長")) {
                        ForEach(favoriteModels.prefix(10)) { fav in
                            placeResultRow(
                                title: fav.title,
                                subtitle: fav.subtitle,
                                distanceMeters: nil,
                                coordinate: CLLocationCoordinate2D(latitude: fav.latitude, longitude: fav.longitude),
                                leadingStar: true
                            )
                        }
                    }
                }
            }
            .navigationTitle(theme.tr("編輯行程與停靠點", "Edit Stops & Route", "経由地・ルート延長"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(theme.tr("完成", "Done")) { dismiss() }
                }
                if !currentWaypoints.isEmpty {
                    ToolbarItem(placement: .destructiveAction) {
                        Button(theme.tr("清除中途點", "Clear Stops", "経由地削除")) {
                            performClearWaypoints()
                        }
                        .foregroundStyle(.red)
                    }
                }
            }
            .task(id: queryText) {
                await performDebouncedSearch(queryText)
            }
        }
    }

    @ViewBuilder
    private func placeResultRow(
        title: String,
        subtitle: String,
        distanceMeters: Double?,
        coordinate: CLLocationCoordinate2D,
        leadingStar: Bool = false
    ) -> some View {
        HStack(spacing: 8) {
            Button {
                applyStopSelection(mode: actionMode, title: title, address: subtitle, coordinate: coordinate)
            } label: {
                HStack(spacing: 8) {
                    if leadingStar {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline.bold())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    if let d = distanceMeters {
                        Text(formatMeters(d))
                            .font(.caption.bold().monospacedDigit())
                            .foregroundStyle(theme.routeGlowColor)
                    }
                    Image(systemName: actionMode == .addStop ? "plus.circle.fill" : "flag.checkered.circle.fill")
                        .foregroundStyle(actionMode == .addStop ? Color.orange : Color.red)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Secondary 1-tap button for the alternate action (Extend vs Add Stop)
            Button {
                let altMode: StopActionMode = (actionMode == .addStop) ? .extendRoute : .addStop
                applyStopSelection(mode: altMode, title: title, address: subtitle, coordinate: coordinate)
            } label: {
                Text(actionMode == .addStop
                     ? theme.tr("延長", "Extend", "延長")
                     : theme.tr("中途", "Stop", "経由"))
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background((actionMode == .addStop ? Color.red : Color.orange).opacity(0.14), in: Capsule())
                    .foregroundStyle(actionMode == .addStop ? Color.red : Color.orange)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Unified Live & Draft Mutation Actions

    private func applyStopSelection(
        mode: StopActionMode,
        title: String,
        address: String,
        coordinate: CLLocationCoordinate2D
    ) {
        Task {
            isUpdatingRoute = true
            if let d = draft {
                if mode == .addStop {
                    var list = d.waypoints.wrappedValue
                    list.append(NKRouteWaypoint(name: title, address: address, coordinate: coordinate))
                    d.waypoints.wrappedValue = list
                } else {
                    var list = d.waypoints.wrappedValue
                    let oldTitle = d.destinationTitle.wrappedValue
                    let oldAddr = d.destinationAddress.wrappedValue
                    let oldCoord = d.destinationCoordinate.wrappedValue
                    list.append(NKRouteWaypoint(name: oldTitle, address: oldAddr, coordinate: oldCoord))
                    d.waypoints.wrappedValue = list
                    d.destinationTitle.wrappedValue = title
                    d.destinationAddress.wrappedValue = address
                    d.destinationCoordinate.wrappedValue = coordinate
                }
                await d.onRouteChanged()
            } else {
                if mode == .addStop {
                    await nav.addWaypoint(title: title, address: address, coordinate: coordinate)
                } else {
                    await nav.extendRoute(to: title, address: address, coordinate: coordinate)
                }
            }
            isUpdatingRoute = false
            dismiss()
        }
    }

    private func performMoveWaypoint(from source: IndexSet, to destination: Int) {
        Task {
            isUpdatingRoute = true
            if let d = draft {
                var reordered = d.waypoints.wrappedValue
                let moving = source.sorted().map { reordered[$0] }
                for idx in source.sorted(by: >) {
                    reordered.remove(at: idx)
                }
                let target = min(reordered.count, max(0, destination - source.filter { $0 < destination }.count))
                reordered.insert(contentsOf: moving, at: target)
                d.waypoints.wrappedValue = reordered
                await d.onRouteChanged()
            } else {
                await nav.moveWaypoint(from: source, to: destination)
            }
            isUpdatingRoute = false
        }
    }

    private func performRemoveWaypoint(id: UUID) {
        Task {
            isUpdatingRoute = true
            if let d = draft {
                d.waypoints.wrappedValue.removeAll(where: { $0.id == id })
                await d.onRouteChanged()
            } else {
                await nav.removeWaypoint(id: id)
            }
            isUpdatingRoute = false
        }
    }

    private func performSwapLastStopAndDestination() {
        Task {
            isUpdatingRoute = true
            if let d = draft {
                var list = d.waypoints.wrappedValue
                if let last = list.popLast() {
                    let oldTitle = d.destinationTitle.wrappedValue
                    let oldAddr = d.destinationAddress.wrappedValue
                    let oldCoord = d.destinationCoordinate.wrappedValue
                    list.append(NKRouteWaypoint(name: oldTitle, address: oldAddr, coordinate: oldCoord))
                    d.waypoints.wrappedValue = list
                    d.destinationTitle.wrappedValue = last.name
                    d.destinationAddress.wrappedValue = last.address
                    d.destinationCoordinate.wrappedValue = last.coordinate
                    await d.onRouteChanged()
                }
            } else {
                await nav.swapLastWaypointAndDestination()
            }
            isUpdatingRoute = false
        }
    }

    private func performPromoteLastStopToDestination() {
        Task {
            isUpdatingRoute = true
            if let d = draft {
                var list = d.waypoints.wrappedValue
                if let promoted = list.popLast() {
                    d.waypoints.wrappedValue = list
                    d.destinationTitle.wrappedValue = promoted.name
                    d.destinationAddress.wrappedValue = promoted.address
                    d.destinationCoordinate.wrappedValue = promoted.coordinate
                    await d.onRouteChanged()
                }
            } else {
                await nav.removeDestinationAndPromoteLastWaypoint()
            }
            isUpdatingRoute = false
        }
    }

    private func performClearWaypoints() {
        Task {
            isUpdatingRoute = true
            if let d = draft {
                d.waypoints.wrappedValue = []
                await d.onRouteChanged()
            } else {
                await nav.clearWaypoints()
            }
            isUpdatingRoute = false
        }
    }

    private func performDebouncedSearch(_ raw: String) async {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            addressResults = []
            poiResults = []
            isSearching = false
            return
        }
        try? await Task.sleep(for: .milliseconds(220))
        guard !Task.isCancelled else { return }
        isSearching = true
        let searchCenter = searchAnchorCoordinate()
        async let pois = NKMapEngine.shared.searchPoi(keyword: trimmed, near: searchCenter, radiusMeters: 12000, limit: 15)
        async let addrs = NKMapEngine.shared.searchAddress(trimmed, limit: 10)
        let (pRes, aRes) = await (pois, addrs)
        guard !Task.isCancelled else { return }
        poiResults = pRes
        addressResults = aRes
        isSearching = false
    }

    /// Searches around the destination when extending the route, or along the route midpoint when adding a stop!
    private func searchAnchorCoordinate() -> CLLocationCoordinate2D {
        if actionMode == .extendRoute, let dest = currentDestinationCoordinate {
            return dest
        }
        if let dest = currentDestinationCoordinate {
            return CLLocationCoordinate2D(
                latitude: (nav.currentCoordinate.latitude + dest.latitude) * 0.5,
                longitude: (nav.currentCoordinate.longitude + dest.longitude) * 0.5
            )
        }
        return nav.currentCoordinate
    }

    private func formatMeters(_ m: Double) -> String {
        if m >= 1000 {
            return String(format: "%.1f km", m / 1000.0)
        }
        return "\(Int(m.rounded())) m"
    }
}
