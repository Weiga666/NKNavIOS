import SwiftUI
import SwiftData
import CoreLocation
import NKMapCoreSwift

/// Google Maps-inspired Liquid Glass Route Preview overlay displayed on the live map
/// when the user taps 「預覽路線」 from Search (Req #32, v1.0.19).
public struct RoutePreviewOverlayView: View {
    @Bindable public var nav: NavSessionController
    public let theme: ThemeManager
    public var onExitPreview: () -> Void
    public var onStartNavigation: () -> Void
    public var onStartSimulation: () -> Void
    public var onOpenWaypoints: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Query(
        sort: [SortDescriptor(\NKFavoriteFolderModel.createdAt, order: .forward)],
        animation: .default
    )
    private var folderModels: [NKFavoriteFolderModel]
    @Query(
        sort: [SortDescriptor(\NKFavoritePlaceModel.createdAt, order: .reverse)],
        animation: .default
    )
    private var favoriteModels: [NKFavoritePlaceModel]

    @State private var showStepsDrawer: Bool = false
    @State private var showOptionsRow: Bool = false
    @State private var showSaveFavoriteSheet: Bool = false
    @State private var favoriteDraftName: String = ""
    @State private var favoriteDraftFolder: String = "預設收藏"

    public init(
        nav: NavSessionController,
        theme: ThemeManager,
        onExitPreview: @escaping () -> Void,
        onStartNavigation: @escaping () -> Void,
        onStartSimulation: @escaping () -> Void,
        onOpenWaypoints: @escaping () -> Void = {}
    ) {
        self.nav = nav
        self.theme = theme
        self.onExitPreview = onExitPreview
        self.onStartNavigation = onStartNavigation
        self.onStartSimulation = onStartSimulation
        self.onOpenWaypoints = onOpenWaypoints
    }

    private var selectedRoute: NKCalculatedRoute? {
        nav.previewRoutes.first(where: { $0.id == nav.selectedPreviewRouteID }) ?? nav.activeRoute
    }

    private var originLabel: String {
        if nav.isDeveloperDebugMode && !nav.developerVirtualOriginLabel.isEmpty {
            return theme.tr(
                "虛擬起點：\(nav.developerVirtualOriginLabel)",
                "Virtual Origin: \(nav.developerVirtualOriginLabel)",
                "仮想出発地：\(nav.developerVirtualOriginLabel)"
            )
        }
        return nav.currentRoadName.isEmpty
            ? theme.tr("目前位置", "Current Location")
            : theme.tr(
                "目前位置（\(nav.currentRoadName)）",
                "Current Location (\(nav.currentRoadName))",
                "現在地（\(nav.currentRoadName)）"
            )
    }

    private var actionableSteps: [NKRouteStep] {
        guard let r = selectedRoute else { return [] }
        return r.steps.filter { $0.maneuver != .depart && ($0.maneuver == .arrive || $0.voiceSemanticCode != 900003) }
    }

    private var allFolderNames: [String] {
        var names = ["預設收藏"]
        for f in folderModels where !names.contains(f.name) {
            names.append(f.name)
        }
        return names
    }

    private var existingFavoriteAtDestination: NKFavoritePlaceModel? {
        guard let dest = nav.destinationCoordinate else { return nil }
        return favoriteModels.first { fav in
            Swift.abs(fav.latitude - dest.latitude) < 0.00025 &&
            Swift.abs(fav.longitude - dest.longitude) < 0.00025
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            topRouteHeader
                .padding(.horizontal, 12)
                .padding(.top, 6)

            Spacer(minLength: 16)

            bottomPreviewSheet
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: showStepsDrawer)
        .animation(.spring(response: 0.30, dampingFraction: 0.85), value: showOptionsRow)
        .sheet(isPresented: $showSaveFavoriteSheet) {
            previewSaveFavoriteSheet
                .presentationDetents([.height(380)])
        }
    }

    // MARK: - Top Origin -> Destination + Vehicle Mode Bar

    private var topRouteHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    onExitPreview()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .background(Color.secondary.opacity(0.16), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(theme.tr("退出路線預覽", "Exit Route Preview"))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.blue)
                            .frame(width: 7, height: 7)
                        Text(originLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if !nav.waypoints.isEmpty {
                        Button(action: onOpenWaypoints) {
                            HStack(spacing: 5) {
                                Image(systemName: "smallcircle.filled.circle")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                Text(theme.tr(
                                    "途經 \(nav.waypoints.count) 處中途點（點擊編輯）",
                                    "\(nav.waypoints.count) intermediate stop(s) (tap to edit)",
                                    "経由地 \(nav.waypoints.count)箇所（タップで編集）"
                                ))
                                    .font(.caption2.bold())
                                    .foregroundStyle(.orange)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                        Text(nav.destinationName.isEmpty ? theme.tr("目的地", "Destination") : nav.destinationName)
                            .font(.subheadline.bold())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                // Req #83 (v1.0.40): Add intermediate stops or extend destination directly during Route Preview!
                Button(action: onOpenWaypoints) {
                    Image(systemName: nav.waypoints.isEmpty ? "plus.circle.fill" : "list.number")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.orange)
                        .frame(width: 36, height: 36)
                        .background(Color.orange.opacity(0.16), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(theme.tr("新增中途點或延長路線", "Add Stop or Extend Route", "経由地追加・ルート延長"))

                // Req #61 (v1.0.27): Save or rename this route destination (including long-pressed map pins!) as a named favorite
                Button {
                    if let existing = existingFavoriteAtDestination {
                        favoriteDraftName = existing.title
                        favoriteDraftFolder = existing.categoryTag.isEmpty || existing.categoryTag == "收藏" ? "預設收藏" : existing.categoryTag
                    } else {
                        let rawTitle = nav.destinationName
                        favoriteDraftName = rawTitle.hasPrefix("自選座標") ? "" : rawTitle
                        favoriteDraftFolder = "預設收藏"
                    }
                    showSaveFavoriteSheet = true
                } label: {
                    let isSaved = (existingFavoriteAtDestination != nil)
                    Image(systemName: isSaved ? "star.fill" : "star")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(isSaved ? Color.yellow : theme.routeGlowColor)
                        .frame(width: 36, height: 36)
                        .background((isSaved ? Color.yellow : theme.routeGlowColor).opacity(0.16), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(existingFavoriteAtDestination != nil
                    ? theme.tr("編輯收藏名稱", "Edit Saved Name")
                    : theme.tr("收藏並命名此地點", "Save & Name Place"))

                Button {
                    nav.fitEntirePreviewRoute()
                } label: {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(theme.routeGlowColor)
                        .frame(width: 36, height: 36)
                        .background(theme.routeGlowColor.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(theme.tr("全覽完整路線", "Fit Entire Route"))
            }

            // Google Maps-style Vehicle Mode Switcher Row
            HStack(spacing: 8) {
                ForEach(NKVehicleMode.allCases) { mode in
                    let isSelected = (nav.preferences.vehicle == mode)
                    Button {
                        nav.setVehicleMode(mode)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.sfSymbolName)
                                .font(.caption.bold())
                            Text(mode.localizedName(theme.appLanguage))
                                .font(.caption.bold())
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            isSelected ? theme.routeGlowColor : Color.secondary.opacity(0.12),
                            in: Capsule()
                        )
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showOptionsRow.toggle()
                } label: {
                    Image(systemName: showOptionsRow ? "slider.horizontal.3" : "slider.horizontal.3")
                        .font(.caption.bold())
                        .frame(width: 34, height: 30)
                        .background(
                            showOptionsRow ? theme.routeGlowColor.opacity(0.22) : Color.secondary.opacity(0.12),
                            in: Capsule()
                        )
                        .foregroundStyle(showOptionsRow ? theme.routeGlowColor : Color.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(theme.tr("路線偏好選項", "Route Preferences"))
            }

            if showOptionsRow {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        optionChip(theme.tr("結合離線路況", "Offline Traffic"), isOn: $nav.preferences.useOfflineTraffic)
                        optionChip(theme.tr("少紅綠燈", "Fewer Lights"), isOn: $nav.preferences.fewerTrafficLights)
                        optionChip(theme.tr("避開小巷", "Avoid Alleys"), isOn: $nav.preferences.avoidNarrowAlleys)
                        if nav.preferences.vehicle == .car {
                            optionChip(theme.tr("避開收費國道", "Avoid Tolls"), isOn: $nav.preferences.avoidTolls)
                        }
                        if nav.preferences.vehicle == .bigBike {
                            optionChip(theme.tr("重機國道解鎖", "Freeway Unlock"), isOn: $nav.preferences.unlockBigBikeFreeway)
                        }
                    }
                }
                .onChange(of: nav.preferences) { _, _ in
                    Task { await nav.recalculatePreviewRoutes() }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .nkLiquidGlass(theme, cornerRadius: 24, prominent: true)
    }

    private func optionChip(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(title)
                .font(.caption2.bold())
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    isOn.wrappedValue ? theme.routeGlowColor.opacity(0.22) : Color.secondary.opacity(0.12),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(isOn.wrappedValue ? theme.routeGlowColor : Color.clear, lineWidth: 1.2)
                )
                .foregroundStyle(isOn.wrappedValue ? theme.routeGlowColor : Color.primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom Google Maps-Style Route Cards + Steps Drawer + Action Bar

    private var bottomPreviewSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let weather = nav.destinationEtaWeather {
                HStack(spacing: 8) {
                    Image(systemName: weather.sfSymbolName)
                        .font(.caption.bold())
                        .foregroundStyle(.cyan)
                    Text(theme.tr(
                        "抵達時 \(Int(weather.temperatureCelsius.rounded()))°C • 降雨 \(weather.precipitationProbabilityPercent)%",
                        "ETA \(Int(weather.temperatureCelsius.rounded()))°C • Rain \(weather.precipitationProbabilityPercent)%",
                        "到着時 \(Int(weather.temperatureCelsius.rounded()))°C • 降水 \(weather.precipitationProbabilityPercent)%"
                    ))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    if let r = selectedRoute {
                        let etaStr = formattedArrivalTime(secondsFromNow: r.expectedTravelTimeSeconds)
                        Text(theme.tr("預計 \(etaStr) 抵達", "Arrive \(etaStr)", "\(etaStr) 到着予定"))
                            .font(.caption.bold().monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if nav.isRecalculatingPreview {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(theme.tr(
                        "正在重新計算 \(nav.preferences.vehicle.displayName) 預覽路線...",
                        "Recalculating \(nav.preferences.vehicle.localizedName(.english)) route...",
                        "\(nav.preferences.vehicle.localizedName(.japanese))ルートを再計算中..."
                    ))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else if !nav.previewRoutes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(nav.previewRoutes) { route in
                            routeStrategyCard(route: route, isSelected: route.id == selectedRoute?.id)
                        }
                    }
                }
            } else {
                Text(theme.tr(
                    "找不到符合目前車種條件的路線，請切換車種或路線選項。",
                    "No route found for this vehicle mode. Try switching vehicle or options."
                ))
                    .font(.caption.bold())
                    .foregroundStyle(.orange)
                    .padding(.vertical, 8)
            }

            // Expandable Turn-by-Turn Steps Preview (tapping any step zooms the map directly there!)
            if showStepsDrawer, !actionableSteps.isEmpty {
                Divider()
                    .opacity(0.35)
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(actionableSteps.enumerated()), id: \.offset) { _, step in
                            Button {
                                nav.focusPreviewStep(step.coordinate)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: step.maneuver.sfSymbolName)
                                        .font(.subheadline.bold())
                                        .foregroundStyle(theme.routeGlowColor)
                                        .frame(width: 28, height: 28)
                                        .background(theme.routeGlowColor.opacity(0.14), in: Circle())

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(step.roadName.isEmpty ? maneuverLabel(for: step) : step.roadName)
                                            .font(.caption.bold())
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        HStack(spacing: 6) {
                                            Text(maneuverLabel(for: step))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                            if step.hasTrafficLight {
                                                Text(theme.tr("• 紅綠燈", "• Signal"))
                                                    .font(.caption2.bold())
                                                    .foregroundStyle(.orange)
                                            }
                                        }
                                    }

                                    Spacer()

                                    Text(formatMeters(step.distanceMeters))
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 200)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            // Bottom Primary CTA Row
            HStack(spacing: 10) {
                Button {
                    onStartNavigation()
                } label: {
                    Label(theme.tr("開始導航", "Start"), systemImage: "location.fill")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(selectedRoute != nil ? Color.green : Color.gray.opacity(0.4), in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(selectedRoute == nil || nav.isRecalculatingPreview)

                // Bug #105 (v1.0.39): Hide Simulation CTA in normal mode; only visible in Developer Debug Mode!
                if nav.isDeveloperDebugMode {
                    Button {
                        onStartSimulation()
                    } label: {
                        Label(theme.tr("模擬", "Sim"), systemImage: "play.fill")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(theme.routeGlowColor.opacity(0.18), in: Capsule())
                            .foregroundStyle(theme.routeGlowColor)
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedRoute == nil || nav.isRecalculatingPreview)
                }

                Button {
                    showStepsDrawer.toggle()
                } label: {
                    Label(
                        showStepsDrawer ? theme.tr("收合", "Hide") : theme.tr("步驟", "Steps"),
                        systemImage: showStepsDrawer ? "chevron.down" : "list.bullet"
                    )
                        .font(.subheadline.bold())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            showStepsDrawer ? theme.routeGlowColor : Color.secondary.opacity(0.15),
                            in: Capsule()
                        )
                        .foregroundStyle(showStepsDrawer ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
                .disabled(actionableSteps.isEmpty)
            }
        }
            .padding(14)
            .nkLiquidGlass(theme, cornerRadius: 26, prominent: true)
    }

    private var previewSaveFavoriteSheet: some View {
        let destCoord = nav.destinationCoordinate
        let origAddr: String = {
            if !nav.previewDestinationAddress.isEmpty { return nav.previewDestinationAddress }
            if !nav.destinationName.isEmpty { return nav.destinationName }
            if let c = destCoord { return String(format: "%.5f, %.5f", c.latitude, c.longitude) }
            return ""
        }()
        let quickNames: [String] = {
            switch theme.appLanguage {
            case .english: return ["Home", "Work", "Shop", "Meetup", "Frequent"]
            case .japanese: return ["自宅", "職場", "バイク店", "集合場所", "よく行く場所"]
            case .traditionalChinese: return ["住家", "公司", "車行", "車聚點", "常去地點"]
            }
        }()
        let existing = existingFavoriteAtDestination

        return NavigationStack {
            Form {
                Section(theme.tr("自訂收藏名稱（原始地址保留不變）", "Custom Name (original address preserved)")) {
                    HStack(spacing: 8) {
                        TextField(theme.tr("輸入自訂名稱（如：家、公司、車行）", "Enter name (e.g. Home, Work)"), text: $favoriteDraftName)
                            .writingToolsBehavior(.disabled)
                        if !favoriteDraftName.isEmpty {
                            Button {
                                favoriteDraftName = ""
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
                                    favoriteDraftName = preset
                                }
                                .buttonStyle(.bordered)
                                .tint(favoriteDraftName == preset ? theme.routeGlowColor : .secondary)
                                .font(.caption2.bold())
                            }
                        }
                    }

                    LabeledContent(theme.tr("原始位置", "Original Address"), value: origAddr)
                        .font(.caption)
                }

                Section(theme.tr("收藏資料夾", "Folder")) {
                    Picker(theme.tr("歸類資料夾", "Save to Folder"), selection: $favoriteDraftFolder) {
                        ForEach(allFolderNames, id: \.self) { folder in
                            Text(folder == "預設收藏" ? theme.tr("預設收藏", "Default") : folder).tag(folder)
                        }
                    }
                }
            }
            .navigationTitle(existing != nil
                ? theme.tr("編輯收藏名稱", "Edit Saved Name")
                : theme.tr("收藏並命名地點", "Save & Name Place"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(theme.tr("取消", "Cancel")) { showSaveFavoriteSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(theme.tr("儲存", "Save")) {
                        let trimmed = favoriteDraftName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let finalTitle = trimmed.isEmpty ? (origAddr.isEmpty ? "收藏地點" : origAddr) : trimmed
                        if let existingFav = existing {
                            existingFav.title = finalTitle
                            existingFav.categoryTag = favoriteDraftFolder
                            try? modelContext.save()
                        } else if let c = destCoord {
                            let newFav = NKFavoritePlaceModel(
                                title: finalTitle,
                                subtitle: origAddr.isEmpty ? String(format: "%.5f, %.5f", c.latitude, c.longitude) : origAddr,
                                categoryTag: favoriteDraftFolder,
                                latitude: c.latitude,
                                longitude: c.longitude
                            )
                            modelContext.insert(newFav)
                            try? modelContext.save()
                        }
                        showSaveFavoriteSheet = false
                    }
                }
            }
        }
    }

    private func routeStrategyCard(route: NKCalculatedRoute, isSelected: Bool) -> some View {
        Button {
            nav.selectPreviewRoute(route.id)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(NKAppLocalizer.routeStrategyLabel(route.strategyLabel, lang: theme.appLanguage))
                        .font(.caption2.bold())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(isSelected ? theme.routeGlowColor : Color.secondary.opacity(0.2), in: Capsule())
                        .foregroundStyle(isSelected ? Color.white : Color.primary)

                    Spacer(minLength: 4)

                    let etaClock = formattedArrivalTime(secondsFromNow: route.expectedTravelTimeSeconds)
                    Text(theme.tr("約 \(etaClock)", "ETA \(etaClock)", "\(etaClock)頃"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    let mins = max(1, Int((route.expectedTravelTimeSeconds / 60.0).rounded()))
                    Text(theme.tr("\(mins) 分鐘", "\(mins) min", "\(mins) 分"))
                        .font(.title3.weight(.heavy).monospacedDigit())
                        .foregroundStyle(isSelected ? theme.routeGlowColor : Color.primary)
                    Text(formatMeters(route.totalDistanceMeters))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Label("\(route.trafficLightCount)", systemImage: "light.beacon.max")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                    if route.usedOfflineTraffic {
                        let delayMins = Int((route.trafficDelaySeconds / 60.0).rounded())
                        if delayMins >= 1 {
                            Label(theme.tr("路況 +\(delayMins)分", "Traffic +\(delayMins)m", "渋滞 +\(delayMins)分"), systemImage: "car.2.fill")
                                .font(.caption2.bold())
                                .foregroundStyle(delayMins >= 5 ? Color.red : Color.orange)
                        } else {
                            Label(theme.tr("路況順暢", "Smooth"), systemImage: "checkmark.circle.fill")
                                .font(.caption2.bold())
                                .foregroundStyle(.mint)
                        }
                    }
                    if route.vehicle == .scooter && route.twoStageLeftTurnCount > 0 {
                        Label(theme.tr("待轉 \(route.twoStageLeftTurnCount)", "2-Stg \(route.twoStageLeftTurnCount)", "二段階 \(route.twoStageLeftTurnCount)"), systemImage: "2.square")
                            .font(.caption2.bold())
                            .foregroundStyle(.orange)
                    }
                    Text(theme.tr("\(route.steps.count) 路段", "\(route.steps.count) steps", "\(route.steps.count)区間"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minWidth: 185, alignment: .leading)
            .background(
                isSelected ? theme.routeGlowColor.opacity(0.14) : Color.secondary.opacity(0.09),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isSelected ? theme.routeGlowColor : Color.clear, lineWidth: 1.8)
            )
        }
        .buttonStyle(.plain)
    }

    private func maneuverLabel(for step: NKRouteStep) -> String {
        let lang: NKVoiceLanguage = theme.appLanguage.matchingVoiceLanguage
        let catalog = NKVoiceSlotCatalog.defaultText(for: step.voiceSemanticCode, language: lang)
        if !catalog.isEmpty {
            if theme.appLanguage == .english, let first = catalog.first {
                return first.uppercased() + catalog.dropFirst()
            }
            return catalog
        }
        switch step.maneuver {
        case .depart: return theme.tr("出發", "Depart")
        case .straight: return theme.tr("繼續行駛", "Continue straight")
        case .slightRight: return theme.tr("靠右行駛", "Keep right")
        case .turnRight: return theme.tr("右轉", "Turn right")
        case .sharpRight: return theme.tr("轉右後方", "Sharp right")
        case .slightLeft: return theme.tr("靠左行駛", "Keep left")
        case .turnLeft: return theme.tr("左轉", "Turn left")
        case .sharpLeft: return theme.tr("轉左後方", "Sharp left")
        case .uTurn: return theme.tr("迴轉", "Make a U-turn")
        case .twoStageLeftTurn: return theme.tr("兩段式左轉", "Two-stage left turn")
        case .enterRamp: return theme.tr("靠右上匝道", "Keep right onto ramp")
        case .enterRampLeft: return theme.tr("靠左上匝道", "Keep left onto ramp")
        case .enterRoundabout: return theme.tr("進入圓環", "Enter roundabout")
        case .enterTunnel: return theme.tr("進入隧道", "Enter tunnel")
        case .arrive: return theme.tr("抵達目的地", "Arrive at destination")
        }
    }

    private func formattedArrivalTime(secondsFromNow: Double) -> String {
        let etaDate = Date().addingTimeInterval(max(60, secondsFromNow))
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt.string(from: etaDate)
    }

    private func formatMeters(_ meters: Double) -> String {
        if meters >= 1000.0 {
            return String(format: "%.1f km", meters / 1000.0)
        }
        return "\(max(10, Int((meters / 10.0).rounded() * 10))) m"
    }
}
