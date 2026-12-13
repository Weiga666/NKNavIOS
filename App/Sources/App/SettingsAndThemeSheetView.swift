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
    public var onOpenEasterEggGuide: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var versionTapCount: Int = 0

    public init(
        theme: ThemeManager,
        mapManager: MapDataManager,
        backup: BackupManager,
        audio: AudioPromptManager,
        recorder: TripRecorder,
        nav: NavSessionController,
        onOpenEasterEggGuide: (() -> Void)? = nil
    ) {
        self.theme = theme
        self.mapManager = mapManager
        self.backup = backup
        self.audio = audio
        self.recorder = recorder
        self.nav = nav
        self.onOpenEasterEggGuide = onOpenEasterEggGuide
    }

    public var body: some View {
        let lang = theme.appLanguage
        return NavigationStack {
            List {
                // Req #74 (v1.0.32): Independent App UI Language & Voice Guidance Language Controls
                Section(theme.tr("語言設定", "Language")) {
                    HStack {
                        Label(theme.tr("介面語言", "App Language"), systemImage: "globe")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Picker(theme.tr("介面語言", "App Language"), selection: $theme.appLanguage) {
                            ForEach(NKAppLanguage.allCases) { item in
                                Text(item.nativeLabel).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 245)
                    }

                    HStack {
                        Label(theme.tr("語音語言", "Voice Language"), systemImage: "waveform")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Picker(theme.tr("語音語言", "Voice Language"), selection: Binding(
                            get: { audio.voiceLanguage },
                            set: { audio.voiceLanguage = $0 }
                        )) {
                            ForEach(NKVoiceLanguage.allCases) { item in
                                Text(item.nativeLabel).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 245)
                    }
                }

                Section(theme.tr("導航與行車警示", "Navigation & Safety Alerts")) {
                    NavigationLink {
                        NavAlertSettingsSubView(theme: theme, nav: nav)
                    } label: {
                        settingsCategoryRow(
                            icon: "bell.badge.fill",
                            tint: .red,
                            title: theme.tr("測速與導航提示設定", "Cameras & Route Preferences"),
                            subtitle: theme.tr("測速照相、科技執法、區間測速、複雜路口實景圖", "Speed cameras, AI enforcement, average speed zones & junction views")
                        )
                    }

                    NavigationLink {
                        VoiceSettingsContainerView(theme: theme, audio: audio)
                    } label: {
                        settingsCategoryRow(
                            icon: "waveform.badge.mic",
                            tint: .indigo,
                            title: theme.tr("語音設定與自訂語音包", "Voice Guidance & Voice Packs"),
                            subtitle: theme.enableVoiceGuidance
                                ? (audio.voiceLanguage == .japanese && audio.voicevox.isActive
                                    ? "VOICEVOX：\(audio.voicevox.activeCharacterName)（\(audio.voicevox.activeStyleName)）"
                                    : theme.tr(
                                        "語音：\(audio.voiceLanguage.nativeLabel) • \(NKVoiceSlotCatalog.allSlots.count) 槽位自訂與藍牙延遲",
                                        "Voice: \(audio.voiceLanguage.nativeLabel) • \(NKVoiceSlotCatalog.allSlots.count) customizable slots & BT lead-in",
                                        "音声：\(audio.voiceLanguage.nativeLabel) • \(NKVoiceSlotCatalog.allSlots.count)スロット＆Bluetooth調整"
                                    ))
                                : theme.tr("語音播報已靜音", "Voice guidance muted")
                        )
                    }
                }

                Section(theme.tr("行程紀錄與介面外觀", "Trips, Appearance & Performance")) {
                    NavigationLink {
                        TripHistoryView(recorder: recorder, theme: theme, embeddedInNavigationStack: true)
                    } label: {
                        settingsCategoryRow(
                            icon: "gauge.with.dots.needle.67percent",
                            tint: .teal,
                            title: theme.tr("路線紀錄（行車黑盒子）", "Trip History (BlackBox)"),
                            subtitle: theme.tr("歷史軌跡速度熱圖、測速通過紀錄與 GPX 匯出", "Speed heatmap, camera pass log & GPX export")
                        )
                    }

                    NavigationLink {
                        ThemeAppearanceSubView(theme: theme)
                    } label: {
                        settingsCategoryRow(
                            icon: "paintbrush.fill",
                            tint: .purple,
                            title: theme.tr("地圖外觀與 Liquid Glass 主題", "Map Style & Liquid Glass Theme"),
                            subtitle: "\(theme.selectedPreset.localizedName(lang)) • \(theme.tr("調色盤、手套模式與強光高對比", "Palette, glove mode & sunlight contrast"))"
                        )
                    }

                    NavigationLink {
                        PerformanceSettingsSubView(theme: theme, nav: nav)
                    } label: {
                        settingsCategoryRow(
                            icon: "bolt.batteryblock.fill",
                            tint: .orange,
                            title: theme.tr("效能與省電細部設定", "Performance & Power Controls"),
                            subtitle: theme.performanceSummaryText
                        )
                    }
                }

                Section(theme.tr("離線圖資與資料管理", "Offline Map & Local Backup")) {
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
                            title: theme.tr("離線圖資與本機備份", "Offline Map & .nkbak Backup"),
                            subtitle: mapStatusSubtitle
                        )
                    }
                }

                Section(theme.tr("彩蛋與關於", "Utilities & About")) {
                    if let onOpenEasterEggGuide {
                        Button {
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(160))
                                onOpenEasterEggGuide()
                            }
                        } label: {
                            settingsCategoryRow(
                                icon: "sparkles",
                                tint: .pink,
                                title: theme.tr("隱藏彩蛋與實用快捷", "Hidden Utilities & Shortcuts"),
                                subtitle: theme.tr("擋風玻璃抬頭投影、找車雷達、道路救援大字卡", "Windshield HUD mirror, parked radar & SOS card")
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        versionTapCount += 1
                        if versionTapCount >= 5 {
                            versionTapCount = 0
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(160))
                                onOpenEasterEggGuide?()
                            }
                        }
                    } label: {
                        HStack {
                            Text(theme.tr("NKNav 離線導航", "NKNav Offline Navigation"))
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                            Spacer()
                            let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.34"
                            let bld = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "36"
                            Text(versionTapCount > 0
                                 ? theme.tr(
                                     "v\(ver) (\(bld)) • 再點 \(5 - versionTapCount) 次",
                                     "v\(ver) (\(bld)) • \(5 - versionTapCount) more taps",
                                     "v\(ver) (\(bld)) • あと \(5 - versionTapCount) 回タップ"
                                 )
                                 : "v\(ver) (Build \(bld))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(theme.tr("設定中心", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(theme.tr("完成", "Done")) { dismiss() }
                }
            }
        }
    }

    private var mapStatusSubtitle: String {
        switch mapManager.state {
        case .ready(let info):
            return theme.tr(
                "圖資 \(info.mapVersion) 已就緒 • .nkbak 本機備份",
                "Map \(info.mapVersion) ready • .nkbak local backup",
                "地図 \(info.mapVersion) 準備完了 • .nkbak バックアップ"
            )
        case .extracting(let p, _):
            return theme.tr(
                "圖資匯入中 (\(Int(p * 100))%)",
                "Importing map (\(Int(p * 100))%)",
                "地図を読み込み中 (\(Int(p * 100))%)"
            )
        case .mounting:
            return theme.tr("正在掛載本機圖資...", "Mounting offline map...")
        case .notInstalled:
            return theme.tr("尚未安裝圖資 • 點此匯入 MAP.zip", "No map installed • Tap to import MAP.zip")
        case .failed:
            return theme.tr("圖資載入異常 • 點此重新匯入", "Map load error • Tap to re-import")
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
            Section(theme.tr("執法與測速照相提醒", "Enforcement & Speed Camera Alerts")) {
                Toggle(isOn: $theme.enableFixedCameraAlerts) {
                    Label(theme.tr("固定／移動測速照相提醒", "Fixed & Mobile Speed Cameras"), systemImage: "camera.metering.spot")
                }
                Toggle(isOn: $theme.enableTechEnforcementAlerts) {
                    Label(theme.tr("科技執法與闖紅燈提醒", "AI Enforcement & Red Light Cameras"), systemImage: "exclamationmark.triangle.fill")
                }
                Toggle(isOn: $theme.enableSectionSpeedAlerts) {
                    Label(theme.tr("區間測速提醒", "Average Speed Zones"), systemImage: "gauge.with.dots.needle.67percent")
                }
                Text(theme.tr(
                    "提醒距離一律依車速動態公式自動計算（350m–900m，區間起點 500m–1000m）。",
                    "Alert distance scales dynamically with speed (350m–900m; average speed zones 500m–1000m)."
                ))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section(theme.tr("超速與複雜路口輔助", "Overspeed & Junction Guidance")) {
                Toggle(isOn: $theme.enableJunctionRealViewPopup) {
                    Label(theme.tr("開啟複雜道路實景圖片提示", "Show Junction Real-View Popups"), systemImage: "photo.on.rectangle.angled")
                }
                Toggle(isOn: $theme.enableOverspeedWarning) {
                    Label(theme.tr("超速紅底警示與減速提醒", "Overspeed Red Banner & Beep Alarm"), systemImage: "speedometer")
                }
                if theme.enableOverspeedWarning {
                    Picker(theme.tr("超速提醒寬限值", "Overspeed Grace Tolerance"), selection: $theme.overspeedToleranceKmh) {
                        Text(theme.tr("0 km/h（嚴格）", "0 km/h (Strict)")).tag(0)
                        Text("+5 km/h").tag(5)
                        Text(theme.tr("+10 km/h（預設／寬限值）", "+10 km/h (Default)")).tag(10)
                    }
                }
            }

            Section(theme.tr("預設路徑規劃偏好", "Default Routing Preferences")) {
                Toggle(theme.tr("算路結合離線歷史路況 (LocationTb)", "Use Offline Traffic DB (LocationTb)"), isOn: $nav.preferences.useOfflineTraffic)
                Toggle(theme.tr("少紅綠燈優先", "Prefer Fewer Traffic Lights"), isOn: $nav.preferences.fewerTrafficLights)
                Toggle(theme.tr("避開極窄小巷", "Avoid Narrow Alleys"), isOn: $nav.preferences.avoidNarrowAlleys)
                Toggle(theme.tr("避開收費國道（汽車）", "Avoid Toll Freeways (Car)"), isOn: $nav.preferences.avoidTolls)
                Toggle(theme.tr("大型重機國道實驗解鎖", "Big Bike Freeway Experimental Unlock"), isOn: $nav.preferences.unlockBigBikeFreeway)
            }
        }
        .navigationTitle(theme.tr("測速與導航提示", "Cameras & Route Preferences"))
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
                    Label(theme.tr("啟用導航與測速語音播報", "Enable Voice Guidance & Alerts"), systemImage: theme.enableVoiceGuidance ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.subheadline.bold())
                }

                // Req #74 (v1.0.32): Independent Voice Language picker directly inside Voice Settings too!
                HStack {
                    Label(theme.tr("播報語音語言", "Voice Language"), systemImage: "waveform")
                        .font(.subheadline)
                    Spacer()
                    Picker(theme.tr("播報語音語言", "Voice Language"), selection: $audio.voiceLanguage) {
                        ForEach(NKVoiceLanguage.allCases) { item in
                            Text(item.nativeLabel).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 245)
                }

                // Bug #50 Fix: User-selectable music mixing behavior & uniform navigation voice volume
                HStack {
                    Label(theme.tr("同時播放音樂行為", "Music Mixing Behavior"), systemImage: "music.note.list")
                        .font(.subheadline)
                    Spacer()
                    Picker(theme.tr("同時播放音樂行為", "Music Mixing Behavior"), selection: $audio.musicMixMode) {
                        ForEach(NKNavigationMusicMixMode.allCases) { mode in
                            Text(mode.localizedName(theme.appLanguage)).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
                Text(audio.musicMixMode.localizedDescription(theme.appLanguage))
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Label(theme.tr("語音播報音量", "Voice Volume"), systemImage: "speaker.wave.3.fill")
                        .font(.subheadline)
                    Slider(value: $audio.voiceVolume, in: 0.1...1.0, step: 0.05)
                    Text("\(Int((audio.voiceVolume * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }

                // Bug #50 & #100 Fix: Loud clarity boost + Req #26 optional reroute announcement toggle (default OFF)
                Toggle(isOn: $audio.voiceLoudnessBoost) {
                    Label(theme.tr("語音響度增強（數位增益＋防破音）", "Loudness Boost (Digital Gain + Limiter)"), systemImage: "waveform.path.ecg")
                        .font(.caption.bold())
                }
                Toggle(isOn: $theme.enableRerouteVoicePrompt) {
                    Label(theme.tr("偏離時播報「重新規劃路線」語音", "Announce \"Recalculating\" When Off-Route"), systemImage: "arrow.triangle.branch")
                        .font(.caption.bold())
                }
                Toggle(isOn: $audio.enableEasterEggVoices) {
                    Label(theme.tr("彩蛋語音（ずんだもん口調／VOICEVOX 音檔）", "Easter Egg Voices (Zundamon / VOICEVOX)"), systemImage: "sparkles")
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
            Section(theme.tr("Liquid Glass 精選主題與 3D 自由調色盤", "Liquid Glass Theme & Custom Palette")) {
                Picker(theme.tr("主題預設", "Theme Preset"), selection: $theme.selectedPreset) {
                    ForEach(NKThemePreset.allCases) { p in
                        Text(p.localizedName(theme.appLanguage)).tag(p)
                    }
                }

                ColorPicker(theme.tr("玻璃折射色調 (Glass Tint)", "Glass Tint Color"), selection: Binding(
                    get: { theme.glassTintColor },
                    set: { theme.selectedPreset = .custom; theme.glassTintColor = $0 }
                ), supportsOpacity: false)

                ColorPicker(theme.tr("導航路線主色 (Route Color)", "Route Accent Color"), selection: Binding(
                    get: { theme.routeGlowColor },
                    set: { theme.selectedPreset = .custom; theme.routeGlowColor = $0 }
                ), supportsOpacity: false)

                VStack(alignment: .leading) {
                    Text(theme.tr(
                        "玻璃通透濃度：\(Int(theme.glassOpacity * 100))%",
                        "Glass Opacity: \(Int(theme.glassOpacity * 100))%",
                        "ガラス透明度：\(Int(theme.glassOpacity * 100))%"
                    ))
                        .font(.caption)
                    Slider(value: $theme.glassOpacity, in: 0.25...0.92)
                }
            }

            Section(theme.tr("騎士與環境智慧輔助", "Rider & Smart Display Options")) {
                Toggle(theme.tr("顯示離線歷史路況熱圖（僅標示車多／壅塞）", "Show Offline Traffic Overlay (Slow/Congested Only)"), isOn: $theme.showOfflineTrafficOverlay)
                Toggle(theme.tr("無觸控 7 秒自動隱藏非必要介面按鈕", "Auto-Hide HUD Buttons After 7s Idle"), isOn: $theme.autoHideHudControls)
                Toggle(theme.tr("切換車種時自動變換專屬配色", "Auto-Switch Theme by Vehicle"), isOn: $theme.autoSwitchByVehicle)
                Toggle(theme.tr("騎士手套大按鈕模式 (放大觸控區)", "Glove Large Button Mode"), isOn: $theme.isGloveLargeButtonMode)
                Toggle(theme.tr("正午強光高對比模式 (加粗邊框與字體)", "Sunlight High-Contrast Mode"), isOn: $theme.isSunlightHighContrast)
                Toggle(theme.tr("拖曳地圖 8 秒後自動回正車標", "Auto-Recenter Map 8s After Pan"), isOn: $theme.autoRecenterMapAfterPan)
                Toggle(theme.tr("靜默預檢剪貼簿 Google Maps / LINE 連結", "Auto-Detect Clipboard Map Links"), isOn: $theme.autoDetectClipboardLinks)
            }
        }
        .navigationTitle(theme.tr("地圖外觀與主題", "Map Style & Theme"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Sub-Page 4: Granular Performance & Power Settings (Req #60)

private struct PerformanceSettingsSubView: View {
    @Bindable var theme: ThemeManager
    @Bindable var nav: NavSessionController

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(theme.tr("地圖渲染幀率上限", "Map Frame-Rate Cap"))
                        .font(.subheadline.bold())
                    Picker(theme.tr("地圖渲染幀率上限", "Map Frame-Rate Cap"), selection: $theme.mapFrameRateCap) {
                        ForEach(NKMapFrameRateCap.allCases) { cap in
                            Text(cap.displayLabel).tag(cap)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(theme.tr(
                        "30 FPS 最省電低溫；60 FPS 兼顧順暢與續航；120 FPS 需 ProMotion 螢幕支援。",
                        "30 FPS saves power & heat; 60 FPS balances smoothness; 120 FPS requires ProMotion."
                    ))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)

                Toggle(isOn: $theme.enableStationaryFrameRateDrop) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(theme.tr("靜止時自動降為 30 FPS", "Auto-Drop to 30 FPS When Stationary"))
                        Text(theme.tr(
                            "等紅綠燈或車輛停妥（< 1.5 km/h）時自動降低地圖更新頻率，行駛立即恢復。",
                            "Reduces refresh rate while stopped (< 1.5 km/h) and restores instantly on movement."
                        ))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $theme.enableThermalFrameRateThrottle) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(theme.tr("高溫發熱時自動降幀與省電保護", "Thermal Auto-Throttle Protection"))
                        Text(theme.tr(
                            "裝置進入嚴重／過熱狀態時階梯降低幀率、IMU 頻率與 3D 建築負荷，避免發燙。",
                            "Automatically reduces FPS, IMU rate & 3D buildings under serious/critical thermal load."
                        ))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $theme.enable3DBuildings) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(theme.tr("顯示 3D 立體建築物", "Show 3D Extruded Buildings"))
                        Text(theme.tr(
                            "關閉後可大幅降低 GPU 填充率與發熱，地圖視野也更清爽。",
                            "Turning off significantly lowers GPU fill load & heat for a cleaner map view."
                        ))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(theme.tr("地圖渲染與畫面流暢度", "Map Rendering & Smoothness"))
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(theme.tr("IMU 姿態／高架與隧道感測取樣頻率", "IMU / Barometer Sampling Rate"))
                        .font(.subheadline.bold())
                    Picker(theme.tr("IMU 取樣頻率", "IMU Rate"), selection: $theme.imuSamplingRate) {
                        ForEach(NKImuSamplingRate.allCases) { rate in
                            Text(rate.displayLabel).tag(rate)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(theme.tr(
                        "2 Hz 最省電；5 Hz 為日常平衡；10 Hz 適合頻繁進出隧道與高架匝道。",
                        "2 Hz saves power; 5 Hz for daily use; 10 Hz for frequent tunnels & viaduct ramps."
                    ))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)

                Toggle(isOn: $theme.keepScreenAwakeWhileIdle) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(theme.tr("待機瀏覽地圖時維持螢幕常亮", "Keep Screen Awake While Idle"))
                        Text(theme.tr(
                            "關閉時僅在「導航中」或「行駛移動中」維持常亮；靜止瀏覽地圖將允許系統自動休眠。",
                            "When off, keeps awake only during navigation or motion; allows sleep while parked."
                        ))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(theme.tr("感測器與螢幕省電策略", "Sensors & Screen Power"))
            }

            Section {
                HStack(spacing: 8) {
                    ForEach(NKPerformanceMode.allCases) { preset in
                        Button {
                            theme.applyPerformancePreset(preset)
                        } label: {
                            Text(preset.localizedName(theme.appLanguage))
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.bordered)
                        .tint(theme.performanceSettings == preset.presetSettings ? theme.routeGlowColor : .secondary)
                    }
                }
            } header: {
                Text(theme.tr("一鍵快速套用預設組", "Quick Presets"))
            } footer: {
                Text(theme.tr(
                    "點擊預設組會批次填入上方各選項，您隨時可再個別調整任意單一項目。",
                    "Tapping a preset fills all options above; you can fine-tune any toggle individually."
                ))
            }
        }
        .navigationTitle(theme.tr("效能與省電設定", "Performance & Power"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: theme.performanceSettings) { _, _ in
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
            Section(theme.tr("離線圖資管理 (Documents/MAP)", "Offline Map Data (Documents/MAP)")) {
                switch mapManager.state {
                case .ready(let info):
                    LabeledContent(theme.tr("圖資版本", "Map Version"), value: info.mapVersion)
                    LabeledContent(theme.tr("全台路網", "Road Links"), value: "\(info.roadLinks.formatted())")
                    LabeledContent(theme.tr("台灣門牌", "Doorplates"), value: "\(info.doorplates.formatted())")
                    LabeledContent(theme.tr("離線地標", "Offline POIs"), value: "\(info.pois.formatted())")
                    LabeledContent(theme.tr("測速執法", "Speed Cameras"), value: "\(info.speedCameras.formatted())")
                    LabeledContent(theme.tr("離線路況廊道", "Traffic Corridors"), value: "\(info.trafficCorridors.formatted())")
                case .extracting(let prog, let entry):
                    ProgressView(value: prog) {
                        Text(theme.tr(
                            "解壓匯入中 (\(Int(prog * 100))%)：\(entry)",
                            "Extracting (\(Int(prog * 100))%): \(entry)",
                            "展開・読込中 (\(Int(prog * 100))%)：\(entry)"
                        ))
                            .font(.caption)
                    }
                case .mounting:
                    ProgressView(theme.tr("正在以零拷貝 mmap 掛載圖資...", "Mounting offline map via zero-copy mmap..."))
                case .notInstalled:
                    Text(theme.tr(
                        "尚未安裝圖資，請選擇 MAP.zip 匯入，或透過「檔案」App 將 MAP 資料夾複製進 NKNav。",
                        "No offline map installed. Import MAP.zip or copy the MAP folder via Files App."
                    ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .failed(let err):
                    Text(err).font(.caption).foregroundStyle(.red)
                }

                Button {
                    showingMapZipImporter = true
                } label: {
                    Label(theme.tr("從「檔案」選擇 MAP.zip 匯入／更新", "Import / Update MAP.zip from Files"), systemImage: "doc.zipper")
                }

                Button {
                    Task { await mapManager.checkAndMountExistingMap() }
                } label: {
                    Label(theme.tr("重新掃描並掛載 Documents/MAP 資料夾", "Rescan & Mount Documents/MAP"), systemImage: "folder.badge.gearshape")
                }
            }

            Section(theme.tr("通用本機完整備份 (.nkbak — 重簽名免重設)", "Full Local Backup (.nkbak)")) {
                if backup.isProcessingBackup {
                    ProgressView(theme.tr("正在背景打包／還原 SwiftData 與軌跡備份...", "Exporting / Restoring backup..."))
                } else {
                    Button {
                        Task {
                            exportedBackupURL = try? await backup.exportBackupArchive()
                        }
                    } label: {
                        Label(theme.tr("產生完整本機備份檔 (.nkbak)", "Export Full Backup (.nkbak)"), systemImage: "externaldrive.badge.timemachine")
                    }

                    Button {
                        showingBackupRestoreImporter = true
                    } label: {
                        Label(theme.tr("從 .nkbak 備份檔一鍵還原", "Restore from .nkbak Backup"), systemImage: "arrow.clockwise.icloud")
                    }
                }

                if let url = exportedBackupURL {
                    ShareLink(item: url) {
                        Label(theme.tr(
                            "分享／儲存 \(url.lastPathComponent)",
                            "Share / Save \(url.lastPathComponent)",
                            "\(url.lastPathComponent) を共有・保存"
                        ), systemImage: "square.and.arrow.up")
                    }
                }

                if let msg = backup.lastBackupMessage {
                    Text(msg).font(.caption).foregroundStyle(.green)
                }
            }
        }
        .navigationTitle(theme.tr("離線圖資與備份", "Offline Map & Backup"))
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
