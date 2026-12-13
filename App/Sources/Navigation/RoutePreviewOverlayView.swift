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
        onStartSimulation: @escaping () -> Void
    ) {
        self.nav = nav
        self.theme = theme
        self.onExitPreview = onExitPreview
        self.onStartNavigation = onStartNavigation
        self.onStartSimulation = onStartSimulation
    }

    private var selectedRoute: NKCalculatedRoute? {
        nav.previewRoutes.first(where: { $0.id == nav.selectedPreviewRouteID }) ?? nav.activeRoute
    }

    private var originLabel: String {
        if nav.isDeveloperDebugMode && !nav.developerVirtualOriginLabel.isEmpty {
            return "虛擬起點：\(nav.developerVirtualOriginLabel)"
        }
        return nav.currentRoadName.isEmpty ? "目前位置" : "目前位置（\(nav.currentRoadName)）"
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
                .accessibilityLabel("退出路線預覽")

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
                    HStack(spacing: 6) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                        Text(nav.destinationName.isEmpty ? "目的地" : nav.destinationName)
                            .font(.subheadline.bold())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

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
                .accessibilityLabel(existingFavoriteAtDestination != nil ? "編輯收藏名稱" : "收藏並命名此地點")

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
                .accessibilityLabel("全覽完整路線")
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
                            Text(mode.displayName)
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
                .accessibilityLabel("路線偏好選項")
            }

            if showOptionsRow {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        optionChip("結合離線路況", isOn: $nav.preferences.useOfflineTraffic)
                        optionChip("少紅綠燈", isOn: $nav.preferences.fewerTrafficLights)
                        optionChip("避開小巷", isOn: $nav.preferences.avoidNarrowAlleys)
                        if nav.preferences.vehicle == .car {
                            optionChip("避開收費國道", isOn: $nav.preferences.avoidTolls)
                        }
                        if nav.preferences.vehicle == .bigBike {
                            optionChip("重機國道解鎖", isOn: $nav.preferences.unlockBigBikeFreeway)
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
                    Text("抵達時 \(Int(weather.temperatureCelsius.rounded()))°C • 降雨 \(weather.precipitationProbabilityPercent)%")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    if let r = selectedRoute {
                        Text("預計 \(formattedArrivalTime(secondsFromNow: r.expectedTravelTimeSeconds)) 抵達")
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
                    Text("正在重新計算 \(nav.preferences.vehicle.displayName) 預覽路線...")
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
                Text("找不到符合目前車種條件的路線，請切換車種或路線選項。")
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
                                                Text("• 紅綠燈")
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
                    Label("開始導航", systemImage: "location.fill")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(selectedRoute != nil ? Color.green : Color.gray.opacity(0.4), in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(selectedRoute == nil || nav.isRecalculatingPreview)

                Button {
                    onStartSimulation()
                } label: {
                    Label("模擬", systemImage: "play.fill")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(theme.routeGlowColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(theme.routeGlowColor)
                }
                .buttonStyle(.plain)
                .disabled(selectedRoute == nil || nav.isRecalculatingPreview)

                Button {
                    showStepsDrawer.toggle()
                } label: {
                    Label(showStepsDrawer ? "收合" : "步驟", systemImage: showStepsDrawer ? "chevron.down" : "list.bullet")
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
        let quickNames = ["住家", "公司", "車行", "車聚點", "常去地點"]
        let existing = existingFavoriteAtDestination

        return NavigationStack {
            Form {
                Section("自訂收藏名稱（原始地址保留不變）") {
                    HStack(spacing: 8) {
                        TextField("輸入自訂名稱（如：家、公司、車行）", text: $favoriteDraftName)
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

                    LabeledContent("原始位置", value: origAddr)
                        .font(.caption)
                }

                Section("收藏資料夾") {
                    Picker("歸類資料夾", selection: $favoriteDraftFolder) {
                        ForEach(allFolderNames, id: \.self) { folder in
                            Text(folder).tag(folder)
                        }
                    }
                }
            }
            .navigationTitle(existing != nil ? "編輯收藏名稱" : "收藏並命名地點")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showSaveFavoriteSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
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
                    Text(route.strategyLabel)
                        .font(.caption2.bold())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(isSelected ? theme.routeGlowColor : Color.secondary.opacity(0.2), in: Capsule())
                        .foregroundStyle(isSelected ? Color.white : Color.primary)

                    Spacer(minLength: 4)

                    Text("約 \(formattedArrivalTime(secondsFromNow: route.expectedTravelTimeSeconds))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(max(1, Int((route.expectedTravelTimeSeconds / 60.0).rounded()))) 分鐘")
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
                            Label("路況 +\(delayMins)分", systemImage: "car.2.fill")
                                .font(.caption2.bold())
                                .foregroundStyle(delayMins >= 5 ? Color.red : Color.orange)
                        } else {
                            Label("路況順暢", systemImage: "checkmark.circle.fill")
                                .font(.caption2.bold())
                                .foregroundStyle(.mint)
                        }
                    }
                    if route.vehicle == .scooter && route.twoStageLeftTurnCount > 0 {
                        Label("待轉 \(route.twoStageLeftTurnCount)", systemImage: "2.square")
                            .font(.caption2.bold())
                            .foregroundStyle(.orange)
                    }
                    Text("\(route.steps.count) 路段")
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
        let catalog = NKVoiceSlotCatalog.defaultText(for: step.voiceSemanticCode)
        if !catalog.isEmpty { return catalog }
        switch step.maneuver {
        case .depart: return "出發"
        case .straight: return "繼續行駛"
        case .slightRight: return "靠右行駛"
        case .turnRight: return "右轉"
        case .sharpRight: return "轉右後方"
        case .slightLeft: return "靠左行駛"
        case .turnLeft: return "左轉"
        case .sharpLeft: return "轉左後方"
        case .uTurn: return "迴轉"
        case .twoStageLeftTurn: return "兩段式左轉"
        case .enterRamp: return "靠右上匝道"
        case .enterRampLeft: return "靠左上匝道"
        case .enterRoundabout: return "進入圓環"
        case .enterTunnel: return "進入隧道"
        case .arrive: return "抵達目的地"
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
