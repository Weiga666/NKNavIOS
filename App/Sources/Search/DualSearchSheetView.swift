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
        public func localizedTitle(_ lang: NKAppLanguage) -> String {
            switch lang {
            case .traditionalChinese: return rawValue
            case .english:
                switch self {
                case .offlineTaiwan: return "Offline & Saved"
                case .embeddedGoogle: return "Google Maps"
                }
            case .japanese:
                switch self {
                case .offlineTaiwan: return "住所・お気に入り"
                case .embeddedGoogle: return "Google マップ"
                }
            }
        }
    }

    public enum OfflineSubMode: String, CaseIterable, Identifiable, Equatable {
        case doorplate = "門牌地址"
        case poi = "地標店名"
        case intersection = "交叉路口"
        case favorites = "常用收藏"
        public var id: String { rawValue }
        public func localizedTitle(_ lang: NKAppLanguage) -> String {
            switch lang {
            case .traditionalChinese: return rawValue
            case .english:
                switch self {
                case .doorplate: return "Address"
                case .poi: return "Places"
                case .intersection: return "Crossroad"
                case .favorites: return "Saved"
                }
            case .japanese:
                switch self {
                case .doorplate: return "住所"
                case .poi: return "スポット"
                case .intersection: return "交差点"
                case .favorites: return "保存済"
                }
            }
        }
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
    @State private var draftWaypoints: [NKRouteWaypoint] = []
    @State private var showingDraftStopsSheet: Bool = false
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
                linkErrorBanner = theme.tr(
                    "無法從此連結解析座標，請確認網路連線正常並貼上完整的 Google 地圖連結或座標。",
                    "Could not resolve coordinates. Check your connection and paste a full Google Maps link or lat, lon."
                )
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

                Picker(theme.tr("搜尋引擎", "Search Engine"), selection: $activeTab) {
                    ForEach(SearchTab.allCases) { tab in
                        Text(tab.localizedTitle(theme.appLanguage)).tag(tab)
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
            .navigationTitle(theme.tr("搜尋目的地", "Search Destination"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(theme.tr("關閉", "Close")) { dismiss() }
                }
                if selectedCoord != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button(theme.tr("重選地點", "Change")) {
                            selectedCoord = nil
                            selectedTitle = nil
                            selectedAddress = ""
                            draftWaypoints = []
                            routeAlternatives = []
                        }
                    }
                }
            }
            .task(id: currentQueryTrigger) {
                await performDebouncedOfflineQuery(trigger: currentQueryTrigger)
            }
            .alert(theme.tr("貼上 Google Maps／LINE 連結", "Paste Google Maps / LINE Link"), isPresented: $showingLinkPasteAlert) {
                TextField("https://maps.app.goo.gl/...", text: $sharedLinkInput)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .writingToolsBehavior(.disabled)
                Button(theme.tr("解析導航", "Resolve")) {
                    let raw = sharedLinkInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !raw.isEmpty else { return }
                    resolvePastedLinkAndPreview(raw)
                }
                Button(theme.tr("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(theme.tr("支援 Google 地圖分享短網址、座標或 LINE 位置連結。", "Supports Google Maps share links, coordinates, or LINE location links."))
            }
            .alert(theme.tr("新增收藏資料夾", "New Folder"), isPresented: $showingNewFolderAlert) {
                TextField(theme.tr("資料夾名稱（如：美食、車聚點、客戶）", "Folder name (e.g. Food, Work, Rides)"), text: $newFolderName)
                    .writingToolsBehavior(.disabled)
                Button(theme.tr("建立", "Create")) {
                    let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && !folderModels.contains(where: { $0.name == trimmed }) {
                        modelContext.insert(NKFavoriteFolderModel(name: trimmed))
                        try? modelContext.save()
                        selectedFolderFilter = trimmed
                    }
                    newFolderName = ""
                }
                Button(theme.tr("取消", "Cancel"), role: .cancel) { newFolderName = "" }
            }
            .alert(theme.tr("重新命名收藏地點", "Rename Saved Place"), isPresented: Binding(
                get: { renamingFavorite != nil },
                set: { if !$0 { renamingFavorite = nil } }
            )) {
                TextField(theme.tr("輸入自訂名稱", "Enter custom name"), text: $renameDraftTitle)
                    .writingToolsBehavior(.disabled)
                Button(theme.tr("儲存", "Save")) {
                    let trimmed = renameDraftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let fav = renamingFavorite, !trimmed.isEmpty {
                        // Original address (`fav.subtitle`) remains strictly unchanged!
                        fav.title = trimmed
                        try? modelContext.save()
                    }
                    renamingFavorite = nil
                }
                Button(theme.tr("取消", "Cancel"), role: .cancel) { renamingFavorite = nil }
            } message: {
                if let fav = renamingFavorite {
                    Text(theme.tr(
                        "原始地址保留不變：\(fav.subtitle)",
                        "Original address preserved: \(fav.subtitle)",
                        "元の住所は保持されます：\(fav.subtitle)"
                    ))
                }
            }
            .confirmationDialog(
                theme.tr("移動至資料夾", "Move to Folder"),
                isPresented: Binding(
                    get: { movingFavorite != nil },
                    set: { if !$0 { movingFavorite = nil } }
                ),
                titleVisibility: .visible
            ) {
                ForEach(allFolderNames, id: \.self) { folder in
                    Button(folder == "預設收藏" ? theme.tr("預設收藏", "Default") : folder) {
                        if let fav = movingFavorite {
                            fav.categoryTag = folder
                            try? modelContext.save()
                        }
                        movingFavorite = nil
                    }
                }
                Button(theme.tr("取消", "Cancel"), role: .cancel) { movingFavorite = nil }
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
                        Text(mode.localizedName(theme.appLanguage))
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
            Picker(theme.tr("檢索類別", "Category"), selection: $subMode) {
                ForEach(OfflineSubMode.allCases) { m in
                    Text(m.localizedTitle(theme.appLanguage)).tag(m)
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
                            subMode == .doorplate
                                ? theme.tr("搜尋地址、門牌或直接貼上 Google 地圖連結", "Search address or paste Google Maps link")
                                : theme.tr("搜尋地標、店名或直接貼上 Google 地圖連結", "Search places or paste Google Maps link"),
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
                    .accessibilityLabel(theme.tr("貼上地圖連結搜尋", "Paste Map Link"))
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
                                Text(theme.tr("解析 Google 地圖連結／座標並規劃路線", "Resolve Google Maps Link / Coordinates"))
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.white)
                                Text(theme.tr("點此立即解析目標位置", "Tap to locate destination now"))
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
                    TextField(theme.tr("道路 A (如：信義路五段)", "Road A (e.g. Xinyi Rd Sec 5)"), text: $crossRoadA)
                        .autocorrectionDisabled()
                        .writingToolsBehavior(.disabled)
                        .padding(10)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    Text("×").font(.headline)
                    TextField(theme.tr("道路 B (如：松仁路)", "Road B (e.g. Songren Rd)"), text: $crossRoadB)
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
                            Section(theme.tr("相符地標", "Matching Places")) {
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
                            selectedFolderFilter == "全部"
                                ? theme.tr("尚無常用收藏地點", "No Saved Places Yet")
                                : theme.tr(
                                    "「\(selectedFolderFilter)」資料夾尚無地點",
                                    "No places in \"\(selectedFolderFilter == "預設收藏" ? "Default" : selectedFolderFilter)\"",
                                    "「\(selectedFolderFilter == "預設收藏" ? "デフォルト" : selectedFolderFilter)」フォルダは空です"
                                ),
                            systemImage: "folder.badge.questionmark",
                            description: Text(theme.tr("搜尋目的地並點選「收藏」，即可歸類至自訂資料夾並重新命名。", "Search a place and tap Save to organize and rename your favorites."))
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
                                                Text(fav.categoryTag.isEmpty || fav.categoryTag == "收藏" || fav.categoryTag == "預設收藏"
                                                    ? theme.tr("預設收藏", "Default")
                                                    : fav.categoryTag)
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
                                .accessibilityLabel(theme.tr("重新命名 \(fav.title)", "Rename \(fav.title)", "\(fav.title) の名前を変更"))
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                Button {
                                    renameDraftTitle = fav.title
                                    renamingFavorite = fav
                                } label: {
                                    Label(theme.tr("改名", "Rename"), systemImage: "pencil")
                                }
                                .tint(.blue)

                                Button {
                                    movingFavorite = fav
                                } label: {
                                    Label(theme.tr("資料夾", "Folder"), systemImage: "folder")
                                }
                                .tint(.orange)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    modelContext.delete(fav)
                                    try? modelContext.save()
                                } label: {
                                    Label(theme.tr("刪除", "Delete"), systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button {
                                    renameDraftTitle = fav.title
                                    renamingFavorite = fav
                                } label: {
                                    Label(theme.tr("重新命名（保留原地址）", "Rename (Keep Address)"), systemImage: "pencil")
                                }
                                Button {
                                    movingFavorite = fav
                                } label: {
                                    Label(theme.tr("移動至其他資料夾", "Move to Folder"), systemImage: "folder")
                                }
                                Button(role: .destructive) {
                                    modelContext.delete(fav)
                                    try? modelContext.save()
                                } label: {
                                    Label(theme.tr("刪除收藏", "Delete Saved Place"), systemImage: "trash")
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
                    Label(theme.tr("收藏目前位置", "Save Here"), systemImage: "star.circle.fill")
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
                    Label(theme.tr("新增資料夾", "New Folder"), systemImage: "folder.badge.plus")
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
        let displayName: String = {
            if name == "全部" { return theme.tr("全部", "All") }
            if name == "預設收藏" { return theme.tr("預設收藏", "Default") }
            return name
        }()
        return Button {
            selectedFolderFilter = name
        } label: {
            HStack(spacing: 4) {
                Image(systemName: name == "全部" ? "tray.full.fill" : "folder.fill")
                    .font(.caption2)
                Text(displayName)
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
                    Label(theme.tr("刪除「\(name)」資料夾", "Delete Folder \"\(name)\"", "「\(name)」フォルダを削除"), systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private var recentSearchHistorySection: some View {
        if recentSearches.isEmpty {
            ContentUnavailableView(
                theme.tr("輸入門牌地址開始搜尋", "Search Taiwan Addresses & Places"),
                systemImage: "clock.arrow.circlepath",
                description: Text(theme.tr("搜尋並選取過的地點會自動儲存在「最近搜尋紀錄」中。", "Places you search and select will appear here automatically."))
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
                    Text(theme.tr("最近搜尋紀錄", "Recent Searches"))
                    Spacer()
                    Button(theme.tr("清除全部", "Clear All")) {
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
        let quickNames: [String] = {
            switch theme.appLanguage {
            case .english: return ["Home", "Work", "Shop", "Meetup", "Frequent"]
            case .japanese: return ["自宅", "職場", "バイク店", "集合場所", "よく行く場所"]
            case .traditionalChinese: return ["住家", "公司", "車行", "車聚點", "常去地點"]
            }
        }()

        return NavigationStack {
            Form {
                Section(theme.tr("自訂地點名稱（原始地址保留不變）", "Custom Name (original address preserved)")) {
                    HStack(spacing: 8) {
                        TextField(theme.tr("輸入自訂名稱（如：家、公司、車行）", "Enter custom name (e.g. Home, Work)"), text: $saveFavCustomName)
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

                    LabeledContent(theme.tr("原始地址", "Original Address"), value: effectiveAddr)
                        .font(.caption)
                }
                Section(theme.tr("歸類至資料夾", "Folder")) {
                    Picker(theme.tr("收藏資料夾", "Save to Folder"), selection: $saveFavFolder) {
                        ForEach(allFolderNames, id: \.self) { f in
                            Text(f == "預設收藏" ? theme.tr("預設收藏", "Default") : f).tag(f)
                        }
                    }
                }
            }
            .navigationTitle(theme.tr("收藏並命名地點", "Save & Name Place"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(theme.tr("取消", "Cancel")) { showingSaveFavoriteSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(theme.tr("儲存", "Save")) {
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
                        Text(theme.tr(
                            "目前車種：\(nav.preferences.vehicle.displayName)",
                            "Vehicle: \(nav.preferences.vehicle.localizedName(.english))",
                            "車種：\(nav.preferences.vehicle.localizedName(.japanese))"
                        ))
                            .font(.caption.bold())
                            .foregroundStyle(theme.routeGlowColor)
                    }
                    Spacer()
                    Button {
                        showingDraftStopsSheet = true
                    } label: {
                        Label(
                            draftWaypoints.isEmpty
                                ? theme.tr("中途／延長", "Stops+", "経由・延長")
                                : theme.tr("行程 (\(draftWaypoints.count))", "Stops (\(draftWaypoints.count))", "経由 (\(draftWaypoints.count))"),
                            systemImage: "plus.circle.fill"
                        )
                            .font(.caption.bold())
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)

                    Button {
                        saveFavCustomName = title
                        saveFavTargetAddress = address.isEmpty ? title : address
                        saveFavTargetCoord = destination
                        saveFavFolder = (selectedFolderFilter != "全部") ? selectedFolderFilter : "預設收藏"
                        showingSaveFavoriteSheet = true
                    } label: {
                        Label(theme.tr("收藏", "Save"), systemImage: "star.fill")
                            .font(.caption.bold())
                    }
                    .buttonStyle(.bordered)
                }

                // Req #83 (v1.0.40): Live multi-stop chain summary inside Search Route Preview
                if !draftWaypoints.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(draftWaypoints.enumerated()), id: \.element.id) { idx, wp in
                            HStack(spacing: 8) {
                                Text("\(idx + 1)")
                                    .font(.caption2.weight(.black).monospacedDigit())
                                    .foregroundStyle(.black)
                                    .frame(width: 18, height: 18)
                                    .background(Color.orange, in: Circle())
                                Text(wp.name)
                                    .font(.caption.bold())
                                    .lineLimit(1)
                                Spacer()
                            }
                        }
                        HStack(spacing: 8) {
                            Image(systemName: "flag.checkered.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                            Text(title)
                                .font(.caption.bold())
                                .lineLimit(1)
                            Spacer()
                            Button(theme.tr("編輯行程", "Edit Stops", "編集")) {
                                showingDraftStopsSheet = true
                            }
                            .font(.caption2.bold())
                            .foregroundStyle(.orange)
                        }
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Toggle(theme.tr("少紅綠燈優先", "Fewer Lights"), isOn: $nav.preferences.fewerTrafficLights)
                            .toggleStyle(.button)
                        Toggle(theme.tr("避開極窄小巷", "Avoid Alleys"), isOn: $nav.preferences.avoidNarrowAlleys)
                            .toggleStyle(.button)
                        if nav.preferences.vehicle == .car {
                            Toggle(theme.tr("避開收費國道", "Avoid Tolls"), isOn: $nav.preferences.avoidTolls)
                                .toggleStyle(.button)
                        }
                        if nav.preferences.vehicle == .bigBike {
                            Toggle(theme.tr("重機國道解鎖", "Freeway Unlock"), isOn: $nav.preferences.unlockBigBikeFreeway)
                                .toggleStyle(.button)
                                .tint(.orange)
                        }
                    }
                    .onChange(of: nav.preferences) { _, _ in
                        Task { await prepareRoutePreview(title: title, address: address, coordinate: destination, recordHistory: false, preserveDraftWaypoints: true) }
                    }
                }

                if let w = previewWeather {
                    HStack(spacing: 12) {
                        Image(systemName: w.sfSymbolName)
                            .font(.title2)
                            .foregroundStyle(.cyan)
                        VStack(alignment: .leading, spacing: 2) {
                            let cond = NKAppLocalizer.weatherCondition(w.conditionText, lang: theme.appLanguage)
                            Text(theme.tr(
                                "預計抵達時目的地天氣：\(cond) \(Int(w.temperatureCelsius.rounded()))°C",
                                "ETA Weather: \(cond) \(Int(w.temperatureCelsius.rounded()))°C",
                                "到着時の天気予報：\(cond) \(Int(w.temperatureCelsius.rounded()))°C"
                            ))
                                .font(.subheadline.bold())
                            Text(theme.tr(
                                "降雨機率 \(w.precipitationProbabilityPercent)% • 風速 \(Int(w.windSpeedKmh.rounded())) km/h",
                                "Rain \(w.precipitationProbabilityPercent)% • Wind \(Int(w.windSpeedKmh.rounded())) km/h",
                                "降水確率 \(w.precipitationProbabilityPercent)% • 風速 \(Int(w.windSpeedKmh.rounded())) km/h"
                            ))
                                .font(.caption)
                                .foregroundStyle(w.precipitationProbabilityPercent >= 60 ? Color.orange : Color.secondary)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                }

                if isCalculatingRoutes {
                    ProgressView(theme.tr(
                        "正在依 \(nav.preferences.vehicle.displayName) 路權規劃多方案路線...",
                        "Calculating \(nav.preferences.vehicle.localizedName(.english)) routes...",
                        "\(nav.preferences.vehicle.localizedName(.japanese))ルートを検索中..."
                    ))
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                } else {
                    ForEach(routeAlternatives) { route in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(NKAppLocalizer.routeStrategyLabel(route.strategyLabel, lang: theme.appLanguage))
                                    .font(.caption.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(theme.routeGlowColor, in: Capsule())
                                    .foregroundStyle(.black)
                                let mins = max(1, Int(route.expectedTravelTimeSeconds / 60))
                                Text(theme.tr("\(mins) 分鐘", "\(mins) min", "\(mins) 分"))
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
                                Label(theme.tr("紅綠燈 \(route.trafficLightCount) 處", "\(route.trafficLightCount) lights", "信号 \(route.trafficLightCount)箇所"), systemImage: "light.beacon.max")
                                    .font(.caption)
                                if route.vehicle == .scooter {
                                    Label(theme.tr("兩段式待轉 \(route.twoStageLeftTurnCount) 處", "\(route.twoStageLeftTurnCount) 2-stage", "二段階左折 \(route.twoStageLeftTurnCount)箇所"), systemImage: "2.square")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                                Spacer()
                                HStack(spacing: 8) {
                                    // Req #32 & #83: Left = Hollow 「開始導航」, Right = Solid 「預覽路線」 (both carry draftWaypoints!)
                                    Button {
                                        Task {
                                            await nav.startNavigation(
                                                to: destination,
                                                title: title,
                                                precomputedRoute: route,
                                                initialWaypoints: draftWaypoints
                                            )
                                            dismiss()
                                        }
                                    } label: {
                                        Text(theme.tr("開始導航", "Start"))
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
                                            weather: previewWeather,
                                            initialWaypoints: draftWaypoints
                                        )
                                        dismiss()
                                    } label: {
                                        Text(theme.tr("預覽路線", "Preview"))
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
        .sheet(isPresented: $showingDraftStopsSheet) {
            if let coord = selectedCoord {
                WaypointManagerSheetView(
                    nav: nav,
                    theme: theme,
                    draft: WaypointManagerSheetView.DraftBindings(
                        waypoints: $draftWaypoints,
                        destinationTitle: Binding(
                            get: { selectedTitle ?? title },
                            set: { selectedTitle = $0 }
                        ),
                        destinationAddress: $selectedAddress,
                        destinationCoordinate: Binding(
                            get: { selectedCoord ?? coord },
                            set: { selectedCoord = $0 }
                        ),
                        onRouteChanged: {
                            if let updatedCoord = selectedCoord {
                                await prepareRoutePreview(
                                    title: selectedTitle ?? title,
                                    address: selectedAddress,
                                    coordinate: updatedCoord,
                                    recordHistory: false,
                                    preserveDraftWaypoints: true
                                )
                            }
                        }
                    )
                )
            }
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
        recordHistory: Bool = true,
        preserveDraftWaypoints: Bool = false
    ) async {
        selectedTitle = title
        selectedAddress = address
        selectedCoord = coordinate
        if !preserveDraftWaypoints {
            draftWaypoints = []
        }
        if recordHistory {
            recordRecentSearch(title: title, address: address, coordinate: coordinate)
        }
        isCalculatingRoutes = true
        previewWeather = nil

        let alts: [NKCalculatedRoute]
        if draftWaypoints.isEmpty {
            alts = await nav.routingClient.calculateRouteAlternatives(
                from: nav.currentCoordinate,
                to: coordinate,
                originHeadingDegrees: nav.currentSpeedKmh > 5.0 ? nav.currentHeading : nil,
                basePreferences: nav.preferences
            )
        } else {
            alts = await nav.calculateMultiStopRouteAlternatives(
                waypoints: draftWaypoints,
                to: coordinate
            )
        }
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
