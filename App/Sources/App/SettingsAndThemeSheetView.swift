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

                    // Req #79 (v1.0.36): Dedicated Language Settings Sub-Page for UI & Voice Languages
                    NavigationLink {
                        LanguageSettingsSubView(theme: theme, audio: audio)
                    } label: {
                        settingsCategoryRow(
                            icon: "globe",
                            tint: .cyan,
                            title: theme.tr("語言設定", "Language Settings", "言語設定"),
                            subtitle: theme.tr(
                                "介面：\(theme.appLanguage.nativeLabel) • 語音：\(audio.voiceLanguage.nativeLabel)",
                                "UI: \(theme.appLanguage.nativeLabel) • Voice: \(audio.voiceLanguage.nativeLabel)",
                                "表示：\(theme.appLanguage.nativeLabel) • 音声：\(audio.voiceLanguage.nativeLabel)"
                            )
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
                            let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.47"
                            let bld = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "49"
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

// MARK: - Sub-Page 0: Dedicated Language Settings (Req #79, v1.0.36)

private struct LanguageSettingsSubView: View {
    @Bindable var theme: ThemeManager
    @Bindable var audio: AudioPromptManager

    var body: some View {
        Form {
            Section {
                ForEach(NKAppLanguage.allCases) { item in
                    Button {
                        theme.appLanguage = item
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.nativeLabel)
                                    .font(.body.weight(theme.appLanguage == item ? .semibold : .regular))
                                    .foregroundStyle(.primary)
                                Text(uiLanguageDescription(item))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if theme.appLanguage == item {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(theme.routeGlowColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Label(
                    theme.tr("介面語言", "App Display Language", "アプリ表示言語"),
                    systemImage: "globe"
                )
            } footer: {
                Text(theme.tr(
                    "變更後立即生效；台灣道路名稱與門牌會維持中文顯示，方便對照實際路牌。",
                    "Applies immediately. Taiwan road names and addresses stay in Chinese to match local road signs.",
                    "変更は即時に反映されます。台湾の道路名・住所は現地の標識に合わせて中国語のまま表示されます。"
                ))
            }

            Section {
                ForEach(NKVoiceLanguage.allCases) { item in
                    Button {
                        audio.voiceLanguage = item
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.nativeLabel)
                                    .font(.body.weight(audio.voiceLanguage == item ? .semibold : .regular))
                                    .foregroundStyle(.primary)
                                Text(voiceLanguageDescription(item))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if audio.voiceLanguage == item {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(theme.routeGlowColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Label(
                    theme.tr("播報語音語言", "Voice Guidance Language", "案内音声言語"),
                    systemImage: "waveform"
                )
            } footer: {
                Text(theme.tr(
                    "介面語言與語音語言完全獨立，可自由混搭（例如繁體中文介面搭配日文 VOICEVOX 語音）。",
                    "UI language and voice language are independent and can be freely mixed (e.g. English UI with Japanese VOICEVOX).",
                    "アプリ表示言語と案内音声言語は独立して設定できます（例：中国語UI＋日本語VOICEVOX音声）。"
                ))
            }

            Section(theme.tr("進階語音設定", "Advanced Voice Options", "詳細音声設定")) {
                NavigationLink {
                    VoiceSettingsContainerView(theme: theme, audio: audio)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "waveform.badge.mic")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.indigo.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(theme.tr("語音設定、自訂文字與 VOICEVOX", "Voice Packs, Custom Texts & VOICEVOX", "音声パック・テキスト編集・VOICEVOX"))
                                .font(.subheadline.weight(.semibold))
                            Text(audio.voiceLanguage == .japanese && audio.voicevox.isActive
                                 ? "VOICEVOX：\(audio.voicevox.activeCharacterName)（\(audio.voicevox.activeStyleName)）"
                                 : theme.tr(
                                     "調整 \(NKVoiceSlotCatalog.allSlots.count) 句自訂文字、匯入音檔或下載 .vvm 角色語音",
                                     "Customize \(NKVoiceSlotCatalog.allSlots.count) phrase texts, import audio packs or .vvm characters",
                                     "\(NKVoiceSlotCatalog.allSlots.count)フレーズ文字編集・音声パック・.vvmキャラ音声設定"
                                 ))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .navigationTitle(theme.tr("語言設定", "Language Settings", "言語設定"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func uiLanguageDescription(_ lang: NKAppLanguage) -> String {
        switch lang {
        case .traditionalChinese:
            return theme.tr("繁體中文（台灣）", "Traditional Chinese (Taiwan)", "繁体字中国語（台湾）")
        case .english:
            return theme.tr("英文介面（台灣路名維持中文）", "English UI (Taiwan road names in Chinese)", "英語UI（台湾道路名は中国語）")
        case .japanese:
            return theme.tr("日文介面（台灣路名維持中文）", "Japanese UI (Taiwan road names in Chinese)", "日本語UI（台湾道路名は中国語）")
        }
    }

    private func voiceLanguageDescription(_ lang: NKVoiceLanguage) -> String {
        switch lang {
        case .traditionalChinese:
            return theme.tr("國語導航與執法播報（支援自訂文字與 .nvpack）", "Mandarin Taiwan TTS (custom texts & .nvpack)", "台湾中国語ナビ音声（カスタム文字・.nvpack対応）")
        case .english:
            return theme.tr("英文導航與執法播報（en-US）", "English navigation & camera alerts (en-US)", "英語ナビ・取締り音声（en-US）")
        case .japanese:
            return theme.tr("日文導航播報（支援 VOICEVOX .vvm ずんだもん）", "Japanese guidance (supports VOICEVOX .vvm Zundamon)", "日本語ナビ音声（VOICEVOX .vvm ずんだもん対応）")
        }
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

// MARK: - Sub-Page 2: Redesigned Clean Voice Settings Form (Req #78, v1.0.35)

private struct VoiceSettingsContainerView: View {
    @Bindable var theme: ThemeManager
    @Bindable var audio: AudioPromptManager

    @State private var showingVoicevoxSheet: Bool = false
    @State private var showingNvpackImporter: Bool = false
    @State private var showingResetTextsConfirm: Bool = false
    @State private var importNotice: String?

    var body: some View {
        let activeTarget = audio.activeScriptTarget
        let customTextCnt = audio.customizedScriptCount(for: activeTarget)
        let customAudioCnt = audio.customizedAudioCount()
        let isVoicevoxActive = audio.isVoicevoxSpeechActive

        Form {
            // 1. Master Toggle & Language
            Section(theme.tr("語音開關與語言", "Voice & Language", "音声スイッチ・言語")) {
                Toggle(isOn: $theme.enableVoiceGuidance) {
                    Label(
                        theme.tr("啟用導航與測速語音播報", "Enable Voice Guidance & Alerts"),
                        systemImage: theme.enableVoiceGuidance ? "speaker.wave.2.fill" : "speaker.slash.fill"
                    )
                    .font(.subheadline.bold())
                }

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
            }

            // 2. Voice Source: Custom Text Studio, Audio Pack Import (.nvpack), & VOICEVOX (.vvm)
            Section {
                NavigationLink {
                    VoicePackStudioView(
                        audioManager: audio,
                        theme: theme,
                        embeddedInNavigationStack: true
                    )
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "slider.horizontal.below.square.and.square.filled")
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.indigo.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(theme.tr("自訂語音台詞與音檔工坊", "Voice Script & Audio Pack Studio", "音声台本・パックスタジオ"))
                                .font(.subheadline.bold())
                            Text(isVoicevoxActive
                                 ? theme.tr(
                                     "VOICEVOX \(audio.voicevox.activeCharacterName)台詞包（已改 \(customTextCnt) 句）• 音檔 \(customAudioCnt) 句",
                                     "VOICEVOX \(audio.voicevox.activeCharacterName) (\(customTextCnt) edited) • \(customAudioCnt) clips",
                                     "VOICEVOX \(audio.voicevox.activeCharacterName)台本（変更 \(customTextCnt)件）• 音声 \(customAudioCnt)件"
                                 )
                                 : theme.tr(
                                     "系統 TTS（已改 \(customTextCnt) 句）• 匯入音檔 \(customAudioCnt) 句（共 \(NKVoiceSlotCatalog.allSlots.count) 句）",
                                     "System TTS (\(customTextCnt) edited) • \(customAudioCnt) clips (\(NKVoiceSlotCatalog.allSlots.count) total)",
                                     "標準TTS（変更 \(customTextCnt)件）• 音声 \(customAudioCnt)件（全 \(NKVoiceSlotCatalog.allSlots.count)件）"
                                 ))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Button {
                    showingVoicevoxSheet = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: audio.voicevox.isActive ? "waveform.circle.fill" : "sparkles.rectangle.stack")
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background((audio.voicevox.isActive ? Color.green : Color.orange).gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(audio.voicevox.isActive
                                 ? "VOICEVOX：\(audio.voicevox.activeCharacterName)（\(audio.voicevox.activeStyleName)）"
                                 : theme.tr("VOICEVOX (.vvm) 角色語音包", "VOICEVOX (.vvm) Character Packs", "VOICEVOX (.vvm) キャラ音声パック"))
                                .font(.subheadline.bold())
                                .foregroundStyle(.primary)
                            Text(audio.voicevox.isActive
                                 ? theme.tr("已啟用離線神經網路語音（點擊切換角色／口調／快取）", "Active on-device neural voice (tap to configure)", "オフライン音声有効（タップで設定・切替）")
                                 : theme.tr("原生支援匯入 .vvm 或一鍵下載ずんだもん (0.vvm)", "Native .vvm import or 1-tap Zundamon (0.vvm)", "任意の.vvm読込・ずんだもん(0.vvm)取得"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain)

                // Req #80 (v1.0.37): Direct 1-tap VOICEVOX `.vvm` character/style switcher right inside Voice Settings!
                if !audio.voicevox.selectableStyleChoices.isEmpty {
                    Picker(
                        theme.tr("VOICEVOX 角色語音", "VOICEVOX Character Voice", "VOICEVOXキャラ音声"),
                        selection: Binding(
                            get: { audio.voicevox.activeSelectionKey },
                            set: { newKey in
                                audio.voicevox.selectStyleByKey(newKey)
                                if !newKey.isEmpty {
                                    audio.activePackID = nil
                                    audio.voiceLanguage = .japanese
                                }
                            }
                        )
                    ) {
                        Text(theme.tr("停用（改用系統 TTS）", "Off (System TTS)", "オフ（標準TTS）")).tag("")
                        ForEach(audio.voicevox.selectableStyleChoices) { choice in
                            Text(choice.displayName).tag(choice.id)
                        }
                    }
                }

                Picker(theme.tr("自訂音檔包 (.nvpack)", "Custom Audio Pack (.nvpack)", "音声ファイルパック (.nvpack)"), selection: $audio.activePackID) {
                    Text(theme.tr("不使用音檔包（走文字／VOICEVOX）", "None (Use Text / VOICEVOX)", "未使用（テキスト／VOICEVOX）")).tag(UUID?.none)
                    ForEach(audio.installedPacks) { pack in
                        Text("\(pack.packName) (\(pack.slotFiles.count)/\(NKVoiceSlotCatalog.allSlots.count))").tag(UUID?.some(pack.id))
                    }
                }

                Button {
                    showingNvpackImporter = true
                } label: {
                    Label(theme.tr("從「檔案」匯入 .nvpack 語音包", "Import .nvpack Voice Pack from Files", "ファイルから .nvpack を読み込む"), systemImage: "square.and.arrow.down")
                        .font(.subheadline.bold())
                        .foregroundStyle(theme.routeGlowColor)
                }

                if customTextCnt > 0 {
                    Button(role: .destructive) {
                        showingResetTextsConfirm = true
                    } label: {
                        Label(
                            isVoicevoxActive
                                ? theme.tr(
                                    "重設「\(audio.voicevox.activeCharacterName)」自訂台詞（\(customTextCnt) 句）",
                                    "Reset \(audio.voicevox.activeCharacterName) Custom Scripts (\(customTextCnt))",
                                    "「\(audio.voicevox.activeCharacterName)」のカスタム台本をリセット（\(customTextCnt)件）"
                                )
                                : theme.tr(
                                    "重設目前語系系統 TTS 自訂文字（\(customTextCnt) 句）",
                                    "Reset System TTS Custom Texts for Current Language (\(customTextCnt))",
                                    "現在の言語の標準TTSカスタム文字をリセット（\(customTextCnt)件）"
                                ),
                            systemImage: "arrow.uturn.backward.circle"
                        )
                        .font(.caption.bold())
                    }
                }

                if let note = importNotice {
                    Text(note)
                        .font(.caption.bold())
                        .foregroundStyle(.green)
                }
            } header: {
                Text(theme.tr("語音內容與語音包", "Voice Script & Packs", "音声内容・パック設定"))
            } footer: {
                Text(theme.tr(
                    "系統 TTS、VOICEVOX 角色台詞包與 .nvpack 錄音包各自獨立儲存，切換語音來源不會混用口調。優先順序：匯入音檔 ＞ 啟用中引擎台詞。",
                    "System TTS, VOICEVOX character script packs, and .nvpack audio packs are stored independently so switching voices never leaks character tone. Priority: Imported Audio > Active Engine Script.",
                    "標準TTS・VOICEVOXキャラ台本・.nvpack録音パックは完全分離保存されるため、切替時に口調が混ざることはありません。"
                ))
            }

            // 3. Volume, Bluetooth & Audio Mixing
            Section(theme.tr("音量、藍牙延遲與混音", "Volume, Bluetooth & Mixing", "音量・Bluetooth・ミキシング")) {
                HStack(spacing: 10) {
                    Label(theme.tr("語音播報音量", "Voice Volume"), systemImage: "speaker.wave.3.fill")
                        .font(.subheadline)
                    Slider(value: $audio.voiceVolume, in: 0.1...1.0, step: 0.05)
                    Text("\(Int((audio.voiceVolume * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(theme.tr("藍牙防吞字前導靜音", "BT Lead-in Silence", "Bluetooth頭切れ防止無音"), systemImage: "headphones")
                            .font(.subheadline)
                        Spacer()
                        Text("\(audio.bluetoothLeadInSilenceMs) ms")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(audio.bluetoothLeadInSilenceMs) },
                            set: { audio.bluetoothLeadInSilenceMs = Int($0.rounded()) }
                        ),
                        in: 0...500,
                        step: 20
                    )
                }

                VStack(alignment: .leading, spacing: 4) {
                    Picker(theme.tr("同時播放音樂行為", "Music Mixing Behavior"), selection: $audio.musicMixMode) {
                        ForEach(NKNavigationMusicMixMode.allCases) { mode in
                            Text(mode.localizedName(theme.appLanguage)).tag(mode)
                        }
                    }
                    Text(audio.musicMixMode.localizedDescription(theme.appLanguage))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Toggle(isOn: $audio.voiceLoudnessBoost) {
                    Label(theme.tr("語音響度增強（數位增益＋防破音）", "Loudness Boost (Digital Gain + Limiter)"), systemImage: "waveform.path.ecg")
                        .font(.subheadline)
                }
                Toggle(isOn: $audio.enableEasterEggVoices) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(
                            theme.tr("彩蛋語音（自訂錄音包／VOICEVOX 專用）", "Easter Egg Voices (Audio Pack / VOICEVOX Only)", "おまけ音声（録音パック／VOICEVOX専用）"),
                            systemImage: "sparkles"
                        )
                        .font(.subheadline)
                        Text(theme.tr(
                            "預設語音（系統 TTS）一律不播報彩蛋；僅於自訂語音包有匯入該彩蛋音檔或啟用 VOICEVOX 時播報。",
                            "Never played on default System TTS; only plays when a custom audio clip is imported or VOICEVOX is active.",
                            "標準TTSでは一切再生されず、録音パックに該当音声があるかVOICEVOX有効時のみ再生されます。"
                        ))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: $theme.enableRerouteVoicePrompt) {
                    Label(theme.tr("偏離時播報「重新規劃路線」語音", "Announce \"Recalculating\" When Off-Route"), systemImage: "arrow.triangle.branch")
                        .font(.subheadline)
                }
            }
        }
        .navigationTitle(theme.tr("語音設定與語音包", "Voice Settings & Packs", "音声設定・パック"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await audio.voicevox.reloadInstalledPacks(allowAutoSelect: audio.voiceLanguage == .japanese)
        }
        .sheet(isPresented: $showingVoicevoxSheet) {
            VoicevoxPackManagerView(audioManager: audio, theme: theme)
        }
        .fileImporter(
            isPresented: $showingNvpackImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                Task {
                    do {
                        let imported = try await audio.importVoicePack(from: url)
                        importNotice = theme.tr(
                            "已成功匯入「\(imported.packName)」（\(imported.slotFiles.count) 句音檔）！",
                            "Imported \"\(imported.packName)\" (\(imported.slotFiles.count) clips)!",
                            "「\(imported.packName)」を読み込みました（\(imported.slotFiles.count)件）！"
                        )
                    } catch {
                        importNotice = theme.tr(
                            "匯入失敗：\(error.localizedDescription)",
                            "Import failed: \(error.localizedDescription)",
                            "読み込み失敗：\(error.localizedDescription)"
                        )
                    }
                }
            }
        }
        .confirmationDialog(
            isVoicevoxActive
                ? theme.tr("確定要重設「\(audio.voicevox.activeCharacterName)」的全部自訂台詞？", "Reset all custom scripts for \(audio.voicevox.activeCharacterName)?", "「\(audio.voicevox.activeCharacterName)」のカスタム台本をすべて標準に戻しますか？")
                : theme.tr("確定要重設目前語系的全部系統 TTS 自訂文字？", "Reset all custom System TTS texts for this language?", "現在の言語の標準TTSカスタム文字をすべて標準に戻しますか？"),
            isPresented: $showingResetTextsConfirm,
            titleVisibility: .visible
        ) {
            Button(theme.tr("重設全部自訂台詞", "Reset All Custom Scripts", "すべてリセット"), role: .destructive) {
                audio.resetAllCustomScripts(for: activeTarget)
            }
            Button(theme.tr("取消", "Cancel"), role: .cancel) {}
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
            allowedContentTypes: [.item],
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
