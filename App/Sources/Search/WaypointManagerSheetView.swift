import SwiftUI
import SwiftData
import CoreLocation
import NKMapCoreSwift

/// Req #50 (v1.0.24): Active-Navigation Waypoint Manager (`加入中途點`) with:
/// - Full itinerary chain (`目前位置` → numbered editable/reorderable waypoints → `最終目的地`)
/// - One-tap offline along-route quick-stop categories (`加油站`、`7-ELEVEN`、`全家`、`停車場`、`休息站`)
/// - Offline Taiwan Doorplate / POI / Favorites search to insert any waypoint and recalculate multi-leg route immediately.
public struct WaypointManagerSheetView: View {
    @Bindable public var nav: NavSessionController
    public let theme: ThemeManager

    @Environment(\.dismiss) private var dismiss
    @Query(
        sort: [SortDescriptor(\NKFavoritePlaceModel.createdAt, order: .reverse)],
        animation: .default
    )
    private var favoriteModels: [NKFavoritePlaceModel]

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

    public init(nav: NavSessionController, theme: ThemeManager) {
        self.nav = nav
        self.theme = theme
    }

    public var body: some View {
        NavigationStack {
            List {
                // 1. Live Multi-Stop Itinerary Chain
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

                    ForEach(Array(nav.waypoints.enumerated()), id: \.element.id) { idx, wp in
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
                            if nav.waypoints.count > 1 && idx > 0 {
                                Button {
                                    Task {
                                        isUpdatingRoute = true
                                        await nav.moveWaypoint(from: IndexSet(integer: idx), to: idx - 1)
                                        isUpdatingRoute = false
                                    }
                                } label: {
                                    Image(systemName: "arrow.up.circle")
                                        .foregroundStyle(theme.routeGlowColor)
                                }
                                .buttonStyle(.plain)
                            }
                            Button(role: .destructive) {
                                Task {
                                    isUpdatingRoute = true
                                    await nav.removeWaypoint(id: wp.id)
                                    isUpdatingRoute = false
                                }
                            } label: {
                                Image(systemName: "trash.circle.fill")
                                    .foregroundStyle(.red.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .onMove { src, dst in
                        Task {
                            isUpdatingRoute = true
                            await nav.moveWaypoint(from: src, to: dst)
                            isUpdatingRoute = false
                        }
                    }

                    HStack(spacing: 10) {
                        Image(systemName: "flag.checkered.circle.fill")
                            .foregroundStyle(.red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(nav.destinationName.isEmpty ? theme.tr("目的地", "Destination") : nav.destinationName)
                                .font(.subheadline.bold())
                                .lineLimit(1)
                            Text(theme.tr("最終目的地", "Final Destination"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    HStack {
                        Text(theme.tr(
                            "目前行程順序（中途點 \(nav.waypoints.count) 處）",
                            "Itinerary (\(nav.waypoints.count) stops)",
                            "ルート順（経由地 \(nav.waypoints.count)件）"
                        ))
                        Spacer()
                        if isUpdatingRoute {
                            ProgressView().scaleEffect(0.75)
                        }
                    }
                }

                // 2. Quick-Add Category Chips (Offline Along-Route POI Lookup)
                Section(theme.tr("沿途快捷搜尋", "Quick Stops Along Route")) {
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
                        TextField(theme.tr("搜尋地址或地標加入中途點（如：中油、星巴克）", "Search address or place to add stop"), text: $queryText)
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
                    Section(theme.tr("附近地標與店家（點擊加入中途點）", "Nearby Places (tap to add stop)")) {
                        ForEach(poiResults) { poi in
                            Button {
                                addStop(
                                    title: poi.branchName.isEmpty ? poi.name : "\(poi.name)（\(poi.branchName)）",
                                    address: poi.address,
                                    coordinate: poi.coordinate
                                )
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(poi.branchName.isEmpty ? poi.name : "\(poi.name)（\(poi.branchName)）")
                                            .font(.subheadline.bold())
                                            .foregroundStyle(.primary)
                                        Text(poi.address)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(formatMeters(poi.distanceMeters))
                                        .font(.caption.bold().monospacedDigit())
                                        .foregroundStyle(theme.routeGlowColor)
                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }

                if !addressResults.isEmpty {
                    Section(theme.tr("台灣門牌地址（點擊加入中途點）", "Taiwan Addresses (tap to add stop)")) {
                        ForEach(addressResults) { addr in
                            Button {
                                addStop(
                                    title: addr.fullAddress,
                                    address: "\(addr.county)\(addr.town)",
                                    coordinate: addr.coordinate
                                )
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(addr.fullAddress)
                                            .font(.subheadline.bold())
                                            .foregroundStyle(.primary)
                                        Text("\(addr.county)\(addr.town) \(addr.road)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }

                // 4. Favorites Quick Insert (when query is empty)
                if queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !favoriteModels.isEmpty {
                    Section(theme.tr("從常用收藏加入中途點", "Add Stop from Saved Places")) {
                        ForEach(favoriteModels.prefix(8)) { fav in
                            Button {
                                addStop(
                                    title: fav.title,
                                    address: fav.subtitle,
                                    coordinate: CLLocationCoordinate2D(latitude: fav.latitude, longitude: fav.longitude)
                                )
                            } label: {
                                HStack {
                                    Image(systemName: "star.fill")
                                        .font(.caption)
                                        .foregroundStyle(.yellow)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(fav.title)
                                            .font(.subheadline.bold())
                                            .foregroundStyle(.primary)
                                        if !fav.subtitle.isEmpty {
                                            Text(fav.subtitle)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(theme.tr("加入中途點", "Add Stop"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(theme.tr("完成", "Done")) { dismiss() }
                }
                if !nav.waypoints.isEmpty {
                    ToolbarItem(placement: .destructiveAction) {
                        Button(theme.tr("清除全部", "Clear All")) {
                            Task {
                                isUpdatingRoute = true
                                await nav.clearWaypoints()
                                isUpdatingRoute = false
                            }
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

    private func addStop(title: String, address: String, coordinate: CLLocationCoordinate2D) {
        Task {
            isUpdatingRoute = true
            await nav.addWaypoint(title: title, address: address, coordinate: coordinate)
            isUpdatingRoute = false
            dismiss()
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
        let searchCenter = alongRouteMidpointCoordinate()
        async let pois = NKMapEngine.shared.searchPoi(keyword: trimmed, near: searchCenter, radiusMeters: 6000, limit: 15)
        async let addrs = NKMapEngine.shared.searchAddress(trimmed, limit: 10)
        let (pRes, aRes) = await (pois, addrs)
        guard !Task.isCancelled else { return }
        poiResults = pRes
        addressResults = aRes
        isSearching = false
    }

    /// Searches near a forward point ~1.2km ahead on the active route (or current location if short),
    /// prioritizing convenient along-route stops with minimal detour!
    private func alongRouteMidpointCoordinate() -> CLLocationCoordinate2D {
        guard let coords = nav.activeRoute?.coordinates, !coords.isEmpty else {
            return nav.currentCoordinate
        }
        let targetIdx = min(coords.count - 1, nav.activePolylineSegmentIndex + max(1, (coords.count - nav.activePolylineSegmentIndex) / 3))
        return coords[targetIdx]
    }

    private func formatMeters(_ m: Double) -> String {
        if m >= 1000 {
            return String(format: "%.1f km", m / 1000.0)
        }
        return "\(Int(m.rounded())) m"
    }
}
