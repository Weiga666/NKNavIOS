import SwiftUI
import SwiftData
import CoreLocation
import UIKit
import NKMapCoreSwift

/// New Req #4: Address-First Dual-Engine Place Search, Recent Search History,
/// Folder-Organized & Renamable Favorites (preserving original address), Built-In Vehicle Switcher,
/// and Compact Minimized Link-Paste Action.
public struct DualSearchSheetView: View {
    public enum SearchTab: String, CaseIterable, Identifiable {
        case offlineTaiwan = "地址與收藏"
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

    @Query(
        sort: [SortDescriptor(\NKFavoriteFolderModel.createdAt, order: .forward)],
        animation: .default
    )
    private var folderModels: [NKFavoriteFolderModel]

    @Query(
        sort: [SortDescriptor(\NKRecentSearchModel.searchedAt, order: .reverse)],
        animation: .default
    )
    private var recentSearches: [NKRecentSearchModel]

    @State private var activeTab: SearchTab = .offlineTaiwan
    @State private var subMode: OfflineSubMode = .doorplate
    @State private var queryText: String = ""
    @State private var crossRoadA: String = ""
    @State private var crossRoadB: String = ""

    // Minimized Link Paste Alert
    @State private var showingLinkPasteAlert: Bool = false
    @State private var sharedLinkInput: String = ""
    @State private var linkErrorBanner: String?

    @State private var addressResults: [NKAddressItem] = []
    @State private var poiResults: [NKPoiItem] = []
    @State private var intersectionResults: [NKIntersectionItem] = []

    // Favorites Folder & Rename State
    @State private var selectedFolderFilter: String = "全部"
    @State private var showingNewFolderAlert: Bool = false
    @State private var newFolderName: String = ""
    @State private var renamingFavorite: NKFavoritePlaceModel?
    @State private var renameDraftTitle: String = ""
    @State private var movingFavorite: NKFavoritePlaceModel?

    // Save-to-Favorite Sheet from Route Preview or Current Location (Req #61)
    @State private var showingSaveFavoriteSheet: Bool = false
    @State private var saveFavCustomName: String = ""
    @State private var saveFavFolder: String = "預設收藏"
    @State private var saveFavTargetAddress: String = ""
    @State private var saveFavTargetCoord: CLLocationCoordinate2D?

    // Multi-route comparison & ETA Weather preview
    @State private var selectedTitle: String?
    @State private var selectedAddress: String = ""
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

    private func resolvePastedLinkAndPreview(_ raw: String) {
        linkErrorBanner = nil
        Task {
            if let res = await GoogleMapsLinkParser.resolveSharedInput(raw) {
                linkErrorBanner = nil
                sharedLinkInput = ""
                queryText = ""
                await prepareRoutePreview(
                    title: res.title,
                    address: String(format: "%.5f, %.5f", res.coordinate.latitude, res.coordinate.longitude),
                    coordinate: res.coordinate
                )
            } else {
                linkErrorBanner = "無法從此連結解析座標，請確認網路連線正常並貼上完整的 Google 地圖連結或座標。"
            }
        }
    }

    private var allFolderNames: [String] {
        var names = ["預設收藏"]
        for f in folderModels where !names.contains(f.name) {
            names.append(f.name)
        }
        for fav in favoriteModels where !fav.categoryTag.isEmpty && !names.contains(fav.categoryTag) {
            names.append(fav.categoryTag)
        }
        return names
    }

    private var filteredFavorites: [NKFavoritePlaceModel] {
        if selectedFolderFilter == "全部" {
            return favoriteModels
        }
        return favoriteModels.filter { fav in
            let folder = fav.categoryTag.isEmpty || fav.categoryTag == "收藏" ? "預設收藏" : fav.categoryTag
            return folder == selectedFolderFilter || fav.categoryTag == selectedFolderFilter
        }
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                // New Req #4: Built-in Vehicle Switcher right inside Search!
                vehicleSelectorStrip

                Picker("搜尋引擎", selection: $activeTab) {
                    ForEach(SearchTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if let destTitle = selectedTitle, let destCoord = selectedCoord {
                    routeComparisonPanel(title: destTitle, address: selectedAddress, destination: destCoord)
                } else {
                    switch activeTab {
                    case .offlineTaiwan:
                        offlineSearchContent
                    case .embeddedGoogle:
                        EmbeddedGoogleMapSearchView(
                            initialCenter: nav.currentCoordinate,
                            theme: theme,
                            onSelectDestination: { title, coord in
                                Task {
                                    await prepareRoutePreview(
                                        title: title,
                                        address: String(format: "%.5f, %.5f", coord.latitude, coord.longitude),
                                        coordinate: coord
                                    )
                                }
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
                            selectedAddress = ""
                            routeAlternatives = []
                        }
                    }
                }
            }
            .task(id: currentQueryTrigger) {
                await performDebouncedOfflineQuery(trigger: currentQueryTrigger)
            }
            .alert("貼上 Google Maps／LINE 連結", isPresented: $showingLinkPasteAlert) {
                TextField("https://maps.app.goo.gl/...", text: $sharedLinkInput)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .writingToolsBehavior(.disabled)
                Button("解析導航") {
                    let raw = sharedLinkInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !raw.isEmpty else { return }
                    resolvePastedLinkAndPreview(raw)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("支援 Google 地圖分享短網址、座標或 LINE 位置連結。")
            }
            .alert("新增收藏資料夾", isPresented: $showingNewFolderAlert) {
                TextField("資料夾名稱（如：美食、車聚點、客戶）", text: $newFolderName)
                    .writingToolsBehavior(.disabled)
                Button("建立") {
                    let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && !folderModels.contains(where: { $0.name == trimmed }) {
                        modelContext.insert(NKFavoriteFolderModel(name: trimmed))
                        try? modelContext.save()
                        selectedFolderFilter = trimmed
                    }
                    newFolderName = ""
                }
                Button("取消", role: .cancel) { newFolderName = "" }
            }
            .alert("重新命名收藏地點", isPresented: Binding(
                get: { renamingFavorite != nil },
                set: { if !$0 { renamingFavorite = nil } }
            )) {
                TextField("輸入自訂名稱", text: $renameDraftTitle)
                    .writingToolsBehavior(.disabled)
                Button("儲存") {
                    let trimmed = renameDraftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let fav = renamingFavorite, !trimmed.isEmpty {
                        // Original address (`fav.subtitle`) remains strictly unchanged!
                        fav.title = trimmed
                        try? modelContext.save()
                    }
                    renamingFavorite = nil
                }
                Button("取消", role: .cancel) { renamingFavorite = nil }
            } message: {
                if let fav = renamingFavorite {
                    Text("原始地址保留不變：\(fav.subtitle)")
                }
            }
            .confirmationDialog(
                "移動至資料夾",
                isPresented: Binding(
                    get: { movingFavorite != nil },
                    set: { if !$0 { movingFavorite = nil } }
                ),
                titleVisibility: .visible
            ) {
                ForEach(allFolderNames, id: \.self) { folder in
                    Button(folder) {
                        if let fav = movingFavorite {
                            fav.categoryTag = folder
                            try? modelContext.save()
                        }
                        movingFavorite = nil
                    }
                }
                Button("取消", role: .cancel) { movingFavorite = nil }
            }
            .sheet(isPresented: $showingSaveFavoriteSheet) {
                saveFavoriteSheet
                    .presentationDetents([.height(380)])
            }
        }
    }

    // MARK: - Built-in Search Vehicle Switcher (with `moped.fill`)

    private var vehicleSelectorStrip: some View {
        HStack(spacing: 8) {
            ForEach(NKVehicleMode.allCases) { mode in
                let active = (nav.preferences.vehicle == mode)
                Button {
                    nav.setVehicleMode(mode)
                    if let t = selectedTitle, let c = selectedCoord {
                        Task { await prepareRoutePreview(title: t, address: selectedAddress, coordinate: c, recordHistory: false) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: mode.sfSymbolName)
                            .font(.subheadline.bold())
                        Text(mode.displayName)
                            .font(.caption.bold())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        active ? theme.routeGlowColor.opacity(0.90) : Color.secondary.opacity(0.12),
                        in: Capsule()
                    )
                    .foregroundStyle(active ? Color.black : Color.primary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal)
    }

    // MARK: - Address-First Offline Search + Recent History + Foldered Favorites

    private var offlineSearchContent: some View {
        VStack(spacing: 10) {
            Picker("檢索類別", selection: $subMode) {
                ForEach(OfflineSubMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            switch subMode {
            case .doorplate, .poi:
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField(
                            subMode == .doorplate ? "搜尋地址、門牌或直接貼上 Google 地圖連結" : "搜尋地標、店名或直接貼上 Google 地圖連結",
                            text: $queryText
                        )
                        .autocorrectionDisabled()
                        .writingToolsBehavior(.disabled)
                        .submitLabel(.search)
                        .onSubmit {
                            let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if GoogleMapsLinkParser.containsGoogleMapsLink(trimmed) ||
                               GoogleMapsLinkParser.looksLikeCoordinatePair(trimmed) {
                                resolvePastedLinkAndPreview(trimmed)
                            }
                        }
                        if !queryText.isEmpty {
                            Button {
                                queryText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(11)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))

                    // New Req #4: Minimized compact Link Search button right beside the address search bar
                    Button {
                        if let pb = UIPasteboard.general.string, GoogleMapsLinkParser.containsGoogleMapsLink(pb) {
                            sharedLinkInput = pb
                        }
                        showingLinkPasteAlert = true
                    } label: {
                        Image(systemName: "link")
                            .font(.subheadline.bold())
                            .frame(width: 42, height: 42)
                            .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("貼上地圖連結搜尋")
                }
                .padding(.horizontal)

                if GoogleMapsLinkParser.containsGoogleMapsLink(queryText) ||
                   GoogleMapsLinkParser.looksLikeCoordinatePair(queryText) {
                    Button {
                        resolvePastedLinkAndPreview(queryText.trimmingCharacters(in: .whitespacesAndNewlines))
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "link.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.white)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("解析 Google 地圖連結／座標並規劃路線")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.white)
                                Text("點此立即解析目標位置")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.bold())
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(theme.routeGlowColor, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)
                }

                if let err = linkErrorBanner {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.horizontal)
                }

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
                favoritesFolderBar
            }

            List {
                switch subMode {
                case .doorplate:
                    if queryText.trimmingCharacters(in: .whitespaces).isEmpty {
                        recentSearchHistorySection
                    } else {
                        ForEach(addressResults) { item in
                            Button {
                                Task {
                                    await prepareRoutePreview(
                                        title: item.fullAddress,
                                        address: item.fullAddress,
                                        coordinate: item.coordinate
                                    )
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.fullAddress).font(.headline)
                                    Text("\(item.county) • \(item.town)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if !poiResults.isEmpty {
                            Section("相符地標") {
                                ForEach(poiResults) { poi in
                                    poiRow(poi)
                                }
                            }
                        }
                    }

                case .poi:
                    if queryText.trimmingCharacters(in: .whitespaces).isEmpty {
                        recentSearchHistorySection
                    } else {
                        ForEach(poiResults) { poi in
                            poiRow(poi)
                        }
                    }

                case .intersection:
                    ForEach(intersectionResults) { inter in
                        Button {
                            Task {
                                await prepareRoutePreview(
                                    title: inter.description,
                                    address: inter.description,
                                    coordinate: inter.coordinate
                                )
                            }
                        } label: {
                            Text(inter.description).font(.headline)
                        }
                    }

                case .favorites:
                    if filteredFavorites.isEmpty {
                        ContentUnavailableView(
                            selectedFolderFilter == "全部" ? "尚無常用收藏地點" : "「\(selectedFolderFilter)」資料夾尚無地點",
                            systemImage: "folder.badge.questionmark",
                            description: Text("搜尋目的地並點選「收藏」，即可歸類至自訂資料夾並重新命名。")
                        )
                    } else {
                        ForEach(filteredFavorites) { fav in
                            HStack(spacing: 10) {
                                Button {
                                    Task {
                                        await prepareRoutePreview(
                                            title: fav.title,
                                            address: fav.subtitle,
                                            coordinate: fav.coordinate
                                        )
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "mappin.circle.fill")
                                            .font(.title3)
                                            .foregroundStyle(theme.routeGlowColor)
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text(fav.title)
                                                    .font(.headline)
                                                    .foregroundStyle(.primary)
                                                Text(fav.categoryTag.isEmpty || fav.categoryTag == "收藏" ? "預設收藏" : fav.categoryTag)
                                                    .font(.caption2.bold())
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(theme.routeGlowColor.opacity(0.22), in: Capsule())
                                                    .foregroundStyle(.primary)
                                            }
                                            Text(fav.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                // Req #61 (v1.0.27): Direct, always-visible Rename button right on each favorite row!
                                Button {
                                    renameDraftTitle = fav.title
                                    renamingFavorite = fav
                                } label: {
                                    Image(systemName: "pencil.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(theme.routeGlowColor)
                                        .padding(4)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("重新命名 \(fav.title)")
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                Button {
                                    renameDraftTitle = fav.title
                                    renamingFavorite = fav
                                } label: {
                                    Label("改名", systemImage: "pencil")
                                }
                                .tint(.blue)

                                Button {
                                    movingFavorite = fav
                                } label: {
                                    Label("資料夾", systemImage: "folder")
                                }
                                .tint(.orange)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    modelContext.delete(fav)
                                    try? modelContext.save()
                                } label: {
                                    Label("刪除", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button {
                                    renameDraftTitle = fav.title
                                    renamingFavorite = fav
                                } label: {
                                    Label("重新命名（保留原地址）", systemImage: "pencil")
                                }
                                Button {
                                    movingFavorite = fav
                                } label: {
                                    Label("移動至其他資料夾", systemImage: "folder")
                                }
                                Button(role: .destructive) {
                                    modelContext.delete(fav)
                                    try? modelContext.save()
                                } label: {
                                    Label("刪除收藏", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private var favoritesFolderBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                folderChip(name: "全部", isCustom: false)
                ForEach(allFolderNames, id: \.self) { folder in
                    let isCustom = folderModels.contains(where: { $0.name == folder })
                    folderChip(name: folder, isCustom: isCustom)
                }
                Button {
                    let curAddr: String = {
                        let parts = [nav.currentAdminDistrict, nav.currentRoadName, nav.currentNearbyDoorplate]
                            .filter { !$0.isEmpty }
                        if !parts.isEmpty { return parts.joined(separator: " ") }
                        return String(format: "%.5f, %.5f", nav.currentCoordinate.latitude, nav.currentCoordinate.longitude)
                    }()
                    saveFavCustomName = ""
                    saveFavTargetAddress = curAddr
                    saveFavTargetCoord = nav.currentCoordinate
                    saveFavFolder = (selectedFolderFilter != "全部") ? selectedFolderFilter : "預設收藏"
                    showingSaveFavoriteSheet = true
                } label: {
                    Label("收藏目前位置", systemImage: "star.circle.fill")
                        .font(.caption.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(theme.routeGlowColor.opacity(0.20), in: Capsule())
                        .foregroundStyle(theme.routeGlowColor)
                }
                .buttonStyle(.plain)

                Button {
                    newFolderName = ""
                    showingNewFolderAlert = true
                } label: {
                    Label("新增資料夾", systemImage: "folder.badge.plus")
                        .font(.caption.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.secondary.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal)
        }
    }

    private func folderChip(name: String, isCustom: Bool) -> some View {
        let active = (selectedFolderFilter == name)
        return Button {
            selectedFolderFilter = name
        } label: {
            HStack(spacing: 4) {
                Image(systemName: name == "全部" ? "tray.full.fill" : "folder.fill")
                    .font(.caption2)
                Text(name)
                    .font(.caption.bold())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(active ? theme.routeGlowColor : Color.secondary.opacity(0.14), in: Capsule())
            .foregroundStyle(active ? Color.black : Color.primary)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if isCustom {
                Button(role: .destructive) {
                    deleteCustomFolder(named: name)
                } label: {
                    Label("刪除「\(name)」資料夾", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private var recentSearchHistorySection: some View {
        if recentSearches.isEmpty {
            ContentUnavailableView(
                "輸入門牌地址開始搜尋",
                systemImage: "clock.arrow.circlepath",
                description: Text("搜尋並選取過的地點會自動儲存在「最近搜尋紀錄」中。")
            )
        } else {
            Section {
                let visibleRecents = Array(recentSearches.prefix(20))
                ForEach(visibleRecents) { rec in
                    Button {
                        Task {
                            await prepareRoutePreview(
                                title: rec.title,
                                address: rec.address.isEmpty ? rec.title : rec.address,
                                coordinate: rec.coordinate
                            )
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rec.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                if !rec.address.isEmpty && rec.address != rec.title {
                                    Text(rec.address)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
                .onDelete { idxSet in
                    let items = Array(recentSearches.prefix(20))
                    for idx in idxSet {
                        modelContext.delete(items[idx])
                    }
                    try? modelContext.save()
                }
            } header: {
                HStack {
                    Text("最近搜尋紀錄")
                    Spacer()
                    Button("清除全部") {
                        for rec in recentSearches {
                            modelContext.delete(rec)
                        }
                        try? modelContext.save()
                    }
                    .font(.caption.bold())
                }
            }
        }
    }

    private func poiRow(_ poi: NKPoiItem) -> some View {
        Button {
            let fullTitle = poi.branchName.isEmpty ? poi.name : "\(poi.name) (\(poi.branchName))"
            let addr = poi.address.isEmpty ? fullTitle : poi.address
            Task { await prepareRoutePreview(title: fullTitle, address: addr, coordinate: poi.coordinate) }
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

    private var saveFavoriteSheet: some View {
        let effectiveAddr = !saveFavTargetAddress.isEmpty
            ? saveFavTargetAddress
            : (selectedAddress.isEmpty ? (selectedTitle ?? "") : selectedAddress)
        let effectiveCoord = saveFavTargetCoord ?? selectedCoord
        let quickNames = ["住家", "公司", "車行", "車聚點", "常去地點"]

        return NavigationStack {
            Form {
                Section("自訂地點名稱（原始地址保留不變）") {
                    HStack(spacing: 8) {
                        TextField("輸入自訂名稱（如：家、公司、車行）", text: $saveFavCustomName)
                            .writingToolsBehavior(.disabled)
                        if !saveFavCustomName.isEmpty {
                            Button {
                                saveFavCustomName = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(quickNames, id: \.self) { preset in
                                Button(preset) {
                                    saveFavCustomName = preset
                                }
                                .buttonStyle(.bordered)
                                .tint(saveFavCustomName == preset ? theme.routeGlowColor : .secondary)
                                .font(.caption2.bold())
                            }
                        }
                    }

                    LabeledContent("原始地址", value: effectiveAddr)
                        .font(.caption)
                }
                Section("歸類至資料夾") {
                    Picker("收藏資料夾", selection: $saveFavFolder) {
                        ForEach(allFolderNames, id: \.self) { f in
                            Text(f).tag(f)
                        }
                    }
                }
            }
            .navigationTitle("收藏並命名地點")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showingSaveFavoriteSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        if let coord = effectiveCoord {
                            let displayName = saveFavCustomName.trimmingCharacters(in: .whitespacesAndNewlines)
                            let fallbackTitle = !effectiveAddr.isEmpty ? effectiveAddr : (selectedTitle ?? "收藏地點")
                            let finalTitle = displayName.isEmpty ? fallbackTitle : displayName
                            let immutableAddr = effectiveAddr.isEmpty
                                ? String(format: "%.5f, %.5f", coord.latitude, coord.longitude)
                                : effectiveAddr
                            let newFav = NKFavoritePlaceModel(
                                title: finalTitle,
                                subtitle: immutableAddr,
                                categoryTag: saveFavFolder,
                                latitude: coord.latitude,
                                longitude: coord.longitude
                            )
                            modelContext.insert(newFav)
                            try? modelContext.save()
                        }
                        showingSaveFavoriteSheet = false
                    }
                }
            }
        }
    }

    // MARK: - Multi-Route Strategy Comparison + Destination ETA Weather

    private func routeComparisonPanel(title: String, address: String, destination: CLLocationCoordinate2D) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.title3.bold())
                        if !address.isEmpty && address != title {
                            Text(address)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text("目前車種：\(nav.preferences.vehicle.displayName)")
                            .font(.caption.bold())
                            .foregroundStyle(theme.routeGlowColor)
                    }
                    Spacer()
                    Button {
                        saveFavCustomName = title
                        saveFavTargetAddress = address.isEmpty ? title : address
                        saveFavTargetCoord = destination
                        saveFavFolder = (selectedFolderFilter != "全部") ? selectedFolderFilter : "預設收藏"
                        showingSaveFavoriteSheet = true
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
                        Task { await prepareRoutePreview(title: title, address: address, coordinate: destination, recordHistory: false) }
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
                                .foregroundStyle(w.precipitationProbabilityPercent >= 60 ? Color.orange : Color.secondary)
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
                                HStack(spacing: 8) {
                                    // Req #32 (v1.0.19): Left = Hollow 「開始導航」, Right = Solid 「預覽路線」!
                                    Button {
                                        Task {
                                            await nav.startNavigation(to: destination, title: title, precomputedRoute: route)
                                            dismiss()
                                        }
                                    } label: {
                                        Text("開始導航")
                                            .font(.subheadline.bold())
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                            .foregroundStyle(Color.green)
                                            .background(Color.green.opacity(0.06), in: Capsule())
                                            .overlay(Capsule().strokeBorder(Color.green, lineWidth: 1.8))
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        nav.enterRoutePreview(
                                            destination: destination,
                                            title: title,
                                            address: address,
                                            routes: routeAlternatives,
                                            selectedRouteID: route.id,
                                            weather: previewWeather
                                        )
                                        dismiss()
                                    } label: {
                                        Text("預覽路線")
                                            .font(.subheadline.bold())
                                            .padding(.horizontal, 15)
                                            .padding(.vertical, 9)
                                            .background(theme.routeGlowColor, in: Capsule())
                                            .foregroundStyle(.white)
                                    }
                                    .buttonStyle(.plain)
                                }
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

    // MARK: - Helpers

    private func deleteCustomFolder(named name: String) {
        for fav in favoriteModels where fav.categoryTag == name {
            fav.categoryTag = "預設收藏"
        }
        for f in folderModels where f.name == name {
            modelContext.delete(f)
        }
        if selectedFolderFilter == name {
            selectedFolderFilter = "全部"
        }
        try? modelContext.save()
    }

    private func recordRecentSearch(title: String, address: String, coordinate: CLLocationCoordinate2D) {
        if let existing = recentSearches.first(where: { $0.title == title && $0.address == address }) {
            existing.searchedAt = .now
        } else {
            let entry = NKRecentSearchModel(
                queryText: queryText.isEmpty ? title : queryText,
                title: title,
                address: address,
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                searchedAt: .now
            )
            modelContext.insert(entry)
        }
        if recentSearches.count > 25 {
            for old in recentSearches.dropFirst(25) {
                modelContext.delete(old)
            }
        }
        try? modelContext.save()
    }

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
                return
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

    private func prepareRoutePreview(
        title: String,
        address: String,
        coordinate: CLLocationCoordinate2D,
        recordHistory: Bool = true
    ) async {
        selectedTitle = title
        selectedAddress = address
        selectedCoord = coordinate
        if recordHistory {
            recordRecentSearch(title: title, address: address, coordinate: coordinate)
        }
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
