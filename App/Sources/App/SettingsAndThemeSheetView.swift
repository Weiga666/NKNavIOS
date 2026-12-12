import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import NKMapCoreSwift

/// New Req #3: Naviking-style Categorized Settings Hub separating Navigation/Alerts,
/// Voice Studio, Trip History (BlackBox), Liquid Glass Appearance, and Offline Map/Backup into distinct sub-pages.
public struct SettingsAndThemeSheetView: View {
    @Bindable public var theme: ThemeManager
    public let mapManager: MapDataManager
    public let backup: BackupManager
    public let audio: AudioPromptManager
    public let recorder: TripRecorder
    @Bindable public var nav: NavSessionController
    @Environment(\.dismiss) private var dismiss

    public init(
        theme: ThemeManager,
        mapManager: MapDataManager,
        backup: BackupManager,
        audio: AudioPromptManager,
        recorder: TripRecorder,
        nav: NavSessionController
    ) {
        self.theme = theme
        self.mapManager = mapManager
        self.backup = backup
        self.audio = audio
        self.recorder = recorder
        self.nav = nav
    }

    public var body: some View {
        NavigationStack {
            List {
                Section("導航與行車警示") {
                    NavigationLink {
                        NavAlertSettingsSubView(theme: theme, nav: nav)
                    } label: {
                        settingsCategoryRow(
                            icon: "bell.badge.fill",
                            tint: .red,
                            title: "測速與導航提示設定",
                            subtitle: "測速照相、科技執法、區間測速、複雜路口實景圖"
                        )
                    }

                    NavigationLink {
                        VoiceSettingsContainerView(theme: theme, audio: audio)
                    } label: {
                        settingsCategoryRow(
                            icon: "waveform.badge.mic",
                            tint: .indigo,
                            title: "語音設定與自訂語音包",
                            subtitle: theme.enableVoiceGuidance ? "預設 TTS 語音已開啟 • \(NKVoiceSlotCatalog.allSlots.count) 槽位自訂與藍牙延遲" : "語音播報已靜音"
                        )
                    }
                }

                Section("行程紀錄與介面外觀") {
                    NavigationLink {
                        TripHistoryView(recorder: recorder, theme: theme, embeddedInNavigationStack: true)
                    } label: {
                        settingsCategoryRow(
                            icon: "gauge.with.dots.needle.67percent",
                            tint: .teal,
                            title: "路線紀錄（行車黑盒子）",
                            subtitle: "歷史軌跡速度熱圖、測速通過紀錄與 GPX 匯出"
                        )
                    }

                    NavigationLink {
                        ThemeAppearanceSubView(theme: theme)
                    } label: {
                        settingsCategoryRow(
                            icon: "paintbrush.fill",
                            tint: .purple,
                            title: "地圖外觀與 Liquid Glass 主題",
                            subtitle: "\(theme.selectedPreset.rawValue) • 調色盤、手套模式與強光高對比"
                        )
                    }

                    NavigationLink {
                        PerformanceSettingsSubView(theme: theme, nav: nav)
                    } label: {
                        settingsCategoryRow(
                            icon: "bolt.batteryblock.fill",
                            tint: .orange,
                            title: "效能與省電模式設定",
                            subtitle: "\(theme.performanceMode.rawValue) • \(theme.performanceMode.shortDescription)"
                        )
                    }
                }

                Section("離線圖資與資料管理") {
                    NavigationLink {
                        MapAndBackupSubView(
                            mapManager: mapManager,
                            backup: backup,
                            theme: theme,
                            audio: audio,
                            nav: nav
                        )
                    } label: {
                        settingsCategoryRow(
                            icon: "map.fill",
                            tint: .blue,
                            title: "離線圖資與本機備份",
                            subtitle: mapStatusSubtitle
                        )
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("設定中心")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var mapStatusSubtitle: String {
        switch mapManager.state {
        case .ready(let info):
            return "圖資 \(info.mapVersion) 已就緒 • .nkbak 本機備份"
        case .extracting(let p, _):
            return "圖資匯入中 (\(Int(p * 100))%)"
        case .mounting:
            return "正在掛載本機圖資..."
        case .notInstalled:
            return "尚未安裝圖資 • 點此匯入 MAP.zip"
        case .failed:
            return "圖資載入異常 • 點此重新匯入"
        }
    }

    private func settingsCategoryRow(icon: String, tint: Color, title: String, subtitle: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }
}

// MARK: - Sub-Page 1: Navigation & Camera Alert Settings

private struct NavAlertSettingsSubView: View {
    @Bindable var theme: ThemeManager
    @Bindable var nav: NavSessionController

    var body: some View {
        Form {
            Section("執法與測速照相提醒") {
                Toggle(isOn: $theme.enableFixedCameraAlerts) {
                    Label("固定／移動測速照相提醒", systemImage: "camera.metering.spot")
                }
                Toggle(isOn: $theme.enableTechEnforcementAlerts) {
                    Label("科技執法與闖紅燈提醒", systemImage: "exclamationmark.triangle.fill")
                }
                Toggle(isOn: $theme.enableSectionSpeedAlerts) {
                    Label("區間測速提醒", systemImage: "gauge.with.dots.needle.67percent")
                }
                Text("提醒距離一律依車速動態公式自動計算（350m–900m，區間起點 500m–1000m）。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("超速與複雜路口輔助") {
                Toggle(isOn: $theme.enableJunctionRealViewPopup) {
                    Label("開啟複雜道路實景圖片提示", systemImage: "photo.on.rectangle.angled")
                }
                Toggle(isOn: $theme.enableOverspeedWarning) {
                    Label("超速紅底警示與減速提醒", systemImage: "speedometer")
                }
                if theme.enableOverspeedWarning {
                    Picker("超速提醒寬限值", selection: $theme.overspeedToleranceKmh) {
                        Text("0 km/h（嚴格）").tag(0)
                        Text("+5 km/h").tag(5)
                        Text("+10 km/h（預設／寬限值）").tag(10)
                    }
                }
            }

            Section("預設路徑規劃偏好") {
                Toggle("少紅綠燈優先", isOn: $nav.preferences.fewerTrafficLights)
                Toggle("避開極窄小巷", isOn: $nav.preferences.avoidNarrowAlleys)
                Toggle("避開收費國道（汽車）", isOn: $nav.preferences.avoidTolls)
                Toggle("大型重機國道實驗解鎖", isOn: $nav.preferences.unlockBigBikeFreeway)
            }
        }
        .navigationTitle("測速與導航提示")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Sub-Page 2: Voice Toggle + VoicePack Studio

private struct VoiceSettingsContainerView: View {
    @Bindable var theme: ThemeManager
    @Bindable var audio: AudioPromptManager

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $theme.enableVoiceGuidance) {
                    Label("啟用導航與測速語音播報", systemImage: theme.enableVoiceGuidance ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.subheadline.bold())
                }

                // Bug #50 Fix: User-selectable music mixing behavior & uniform navigation voice volume
                HStack {
                    Label("同時播放音樂行為", systemImage: "music.note.list")
                        .font(.subheadline)
                    Spacer()
                    Picker("同時播放音樂行為", selection: $audio.musicMixMode) {
                        ForEach(NKNavigationMusicMixMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
                Text(audio.musicMixMode.descriptionText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Label("語音播報音量", systemImage: "speaker.wave.3.fill")
                        .font(.subheadline)
                    Slider(value: $audio.voiceVolume, in: 0.1...1.0, step: 0.05)
                    Text("\(Int((audio.voiceVolume * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }

                // Bug #50 Fix: Loud clarity boost + Req #26 optional reroute announcement toggle (default OFF)
                Toggle(isOn: $audio.voiceLoudnessBoost) {
                    Label("語音響度增強（播報時強制壓低背景音）", systemImage: "waveform.path.ecg")
                        .font(.caption.bold())
                }
                Toggle(isOn: $theme.enableRerouteVoicePrompt) {
                    Label("偏離時播報「重新規劃路線」語音", systemImage: "arrow.triangle.branch")
                        .font(.caption.bold())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.secondary.opacity(0.08))

            VoicePackStudioView(
                audioManager: audio,
                theme: theme,
                embeddedInNavigationStack: true
            )
        }
    }
}

// MARK: - Sub-Page 3: Theme & Liquid Glass Appearance

private struct ThemeAppearanceSubView: View {
    @Bindable var theme: ThemeManager

    var body: some View {
        Form {
            Section("Liquid Glass 精選主題與 3D 自由調色盤") {
                Picker("主題預設", selection: $theme.selectedPreset) {
                    ForEach(NKThemePreset.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }

                ColorPicker("玻璃折射色調 (Glass Tint)", selection: Binding(
                    get: { theme.glassTintColor },
                    set: { theme.selectedPreset = .custom; theme.glassTintColor = $0 }
                ), supportsOpacity: false)

                ColorPicker("3D 路線光暈色 (Route Glow)", selection: Binding(
                    get: { theme.routeGlowColor },
                    set: { theme.selectedPreset = .custom; theme.routeGlowColor = $0 }
                ), supportsOpacity: false)

                VStack(alignment: .leading) {
                    Text("玻璃通透濃度：\(Int(theme.glassOpacity * 100))%")
                        .font(.caption)
                    Slider(value: $theme.glassOpacity, in: 0.25...0.92)
                }
            }

            Section("騎士與環境智慧輔助") {
                Toggle("切換車種時自動變換專屬配色", isOn: $theme.autoSwitchByVehicle)
                Toggle("騎士手套大按鈕模式 (放大觸控區)", isOn: $theme.isGloveLargeButtonMode)
                Toggle("正午強光高對比模式 (加粗邊框與字體)", isOn: $theme.isSunlightHighContrast)
                Toggle("拖曳地圖 8 秒後自動回正車標", isOn: $theme.autoRecenterMapAfterPan)
                Toggle("靜默預檢剪貼簿 Google Maps / LINE 連結", isOn: $theme.autoDetectClipboardLinks)
            }
        }
        .navigationTitle("地圖外觀與主題")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Sub-Page 4: Performance & Power Profiles (Req #16)

private struct PerformanceSettingsSubView: View {
    @Bindable var theme: ThemeManager
    @Bindable var nav: NavSessionController

    var body: some View {
        Form {
            Section("選擇運作效能模式") {
                Picker("效能模式", selection: $theme.performanceMode) {
                    ForEach(NKPerformanceMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("各模式實際更動項目說明") {
                ForEach(NKPerformanceMode.allCases) { mode in
                    let isSelected = (theme.performanceMode == mode)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(mode.rawValue)
                                .font(.subheadline.bold())
                                .foregroundStyle(isSelected ? theme.routeGlowColor : .primary)
                            if mode == .balanced {
                                Text("預設")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.2), in: Capsule())
                            }
                            Spacer()
                            if isSelected {
                                Label("目前使用中", systemImage: "checkmark.circle.fill")
                                    .font(.caption.bold())
                                    .foregroundStyle(theme.routeGlowColor)
                            }
                        }

                        ForEach(mode.detailedChangesSummary, id: \.self) { bullet in
                            HStack(alignment: .top, spacing: 6) {
                                Text("•")
                                    .foregroundStyle(isSelected ? theme.routeGlowColor : .secondary)
                                Text(bullet)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        theme.performanceMode = mode
                    }
                }
            }
        }
        .navigationTitle("效能與省電模式")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: theme.performanceMode) { _, _ in
            nav.refreshIdleTimerAndPerformanceMode()
        }
    }
}

// MARK: - Sub-Page 5: Offline Map & Local Backup Center

private struct MapAndBackupSubView: View {
    let mapManager: MapDataManager
    let backup: BackupManager
    let theme: ThemeManager
    let audio: AudioPromptManager
    let nav: NavSessionController

    @State private var showingMapZipImporter: Bool = false
    @State private var showingBackupRestoreImporter: Bool = false
    @State private var exportedBackupURL: URL?

    var body: some View {
        Form {
            Section("離線圖資管理 (Documents/MAP)") {
                switch mapManager.state {
                case .ready(let info):
                    LabeledContent("圖資版本", value: info.mapVersion)
                    LabeledContent("全台路網", value: "\(info.roadLinks.formatted()) 條路段")
                    LabeledContent("台灣門牌", value: "\(info.doorplates.formatted()) 筆")
                    LabeledContent("離線地標", value: "\(info.pois.formatted()) 筆")
                    LabeledContent("測速執法", value: "\(info.speedCameras.formatted()) 處")
                case .extracting(let prog, let entry):
                    ProgressView(value: prog) {
                        Text("解壓匯入中 (\(Int(prog * 100))%)：\(entry)")
                            .font(.caption)
                    }
                case .mounting:
                    ProgressView("正在以零拷貝 mmap 掛載圖資...")
                case .notInstalled:
                    Text("尚未安裝圖資，請選擇 MAP.zip 匯入，或透過「檔案」App 將 MAP 資料夾複製進 NKNav。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .failed(let err):
                    Text(err).font(.caption).foregroundStyle(.red)
                }

                Button {
                    showingMapZipImporter = true
                } label: {
                    Label("從「檔案」選擇 MAP.zip 匯入／更新", systemImage: "doc.zipper")
                }

                Button {
                    Task { await mapManager.checkAndMountExistingMap() }
                } label: {
                    Label("重新掃描並掛載 Documents/MAP 資料夾", systemImage: "folder.badge.gearshape")
                }
            }

            Section("通用本機完整備份 (.nkbak — 重簽名免重設)") {
                if backup.isProcessingBackup {
                    ProgressView("正在背景打包／還原 SwiftData 與軌跡備份...")
                } else {
                    Button {
                        Task {
                            exportedBackupURL = try? await backup.exportBackupArchive()
                        }
                    } label: {
                        Label("產生完整本機備份檔 (.nkbak)", systemImage: "externaldrive.badge.timemachine")
                    }

                    Button {
                        showingBackupRestoreImporter = true
                    } label: {
                        Label("從 .nkbak 備份檔一鍵還原", systemImage: "arrow.clockwise.icloud")
                    }
                }

                if let url = exportedBackupURL {
                    ShareLink(item: url) {
                        Label("分享／儲存 \(url.lastPathComponent)", systemImage: "square.and.arrow.up")
                    }
                }

                if let msg = backup.lastBackupMessage {
                    Text(msg).font(.caption).foregroundStyle(.green)
                }
            }
        }
        .navigationTitle("離線圖資與備份")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showingMapZipImporter,
            allowedContentTypes: [.zip, .archive, .data, .content, .item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                Task { await mapManager.importMapZip(from: url) }
            }
        }
        .fileImporter(
            isPresented: $showingBackupRestoreImporter,
            allowedContentTypes: [.data, .zip],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                Task {
                    if (try? await backup.restoreBackupArchive(from: url)) != nil {
                        // Audit #12 (v1.0.25): Hot-reload restored preferences & voice packs immediately!
                        theme.reloadFromUserDefaults()
                        audio.reloadFromUserDefaults()
                        nav.refreshIdleTimerAndPerformanceMode()
                    }
                }
            }
        }
    }
}

#Preview("Categorized Settings Hub") {
    let deps = NKAppDependencies(inMemoryPreview: true)
    SettingsAndThemeSheetView(
        theme: deps.themeManager,
        mapManager: deps.mapManager,
        backup: deps.backupManager,
        audio: deps.audioManager,
        recorder: deps.tripRecorder,
        nav: deps.navSession
    )
    .modelContainer(deps.modelContainer)
}
