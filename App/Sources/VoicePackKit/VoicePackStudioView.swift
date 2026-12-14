import SwiftUI
import SwiftData
import AVFoundation
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif
import NKMapCoreSwift

/// Req #78 & #89 (v1.0.45): Redesigned 112-Slot Voice Script & Audio Pack Studio (`VoicePackKit`).
/// Cleanly separates System TTS text scripts (`zh-TW` / `en-US` / neutral `ja-JP`) from per-character VOICEVOX
/// script packs (`ずんだもん`, `四国めたん`, etc.) and `.nvpack` custom audio packs!
/// Strict Playback Rules:
/// 1. Imported / Recorded Custom Audio Clip (`pack.slotFiles[slotID]`) — highest priority (including Easter Eggs).
/// 2. Active VOICEVOX Character Script Pack (isolated per character, supports Easter Eggs).
/// 3. System TTS Text (`customTtsTextsByLanguage` > built-in neutral default; Easter Eggs strictly prohibited).
public struct VoicePackStudioView: View {
    @Bindable public var audioManager: AudioPromptManager
    public let theme: ThemeManager
    public let embeddedInNavigationStack: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var scriptTarget: NKVoiceScriptTarget
    @State private var selectedCategory: NKVoiceCategory = .turnAndLane
    @State private var searchText: String = ""
    @State private var showOnlyCustomized: Bool = false
    @State private var editingSlot: NKVoiceSlot?
    @State private var showingNewPackAlert: Bool = false
    @State private var newPackTitle: String = ""
    @State private var showingNvpackImporter: Bool = false
    @State private var showingVoicevoxManager: Bool = false
    @State private var exportedNvpackURL: URL?
    @State private var statusBanner: String?

    @MainActor
    public init(
        audioManager: AudioPromptManager,
        theme: ThemeManager,
        embeddedInNavigationStack: Bool = false,
        initialTarget: NKVoiceScriptTarget? = nil
    ) {
        self.audioManager = audioManager
        self.theme = theme
        self.embeddedInNavigationStack = embeddedInNavigationStack
        _scriptTarget = State(initialValue: initialTarget ?? audioManager.activeScriptTarget)
    }

    private var activePack: NKCustomVoicePackManifest? {
        audioManager.installedPacks.first { $0.id == audioManager.activePackID }
    }

    private var isEditingVoicevox: Bool {
        if case .voicevoxCharacter = scriptTarget { return true }
        return false
    }

    private var scriptTargetLabel: String {
        switch scriptTarget {
        case .systemTTS(let lang):
            let suffix = (lang == .japanese) ? theme.tr("・標準", " (Standard)", "・標準") : ""
            return theme.tr("系統 TTS（\(lang.nativeLabel)\(suffix)）", "System TTS (\(lang.nativeLabel)\(suffix))", "標準TTS（\(lang.nativeLabel)\(suffix)）")
        case .voicevoxCharacter(let charKey):
            return "VOICEVOX：\(charKey)"
        }
    }

    private var filteredSlots: [NKVoiceSlot] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: [NKVoiceSlot] = q.isEmpty
            ? NKVoiceSlotCatalog.allSlots.filter { $0.category == selectedCategory }
            : NKVoiceSlotCatalog.allSlots.filter { slot in
                let effective = audioManager.effectiveScript(for: slot.id, target: scriptTarget)
                let defText = audioManager.defaultScript(for: slot.id, target: scriptTarget)
                return slot.title.localizedCaseInsensitiveContains(q) ||
                       effective.localizedCaseInsensitiveContains(q) ||
                       defText.localizedCaseInsensitiveContains(q) ||
                       "\(slot.slotNumber)".contains(q)
            }
        if showOnlyCustomized {
            return base.filter {
                let src = audioManager.playbackSource(for: $0.id, target: scriptTarget)
                return src == .customAudio || src == .customText || src == .voicevoxCustomScript
            }
        }
        return base
    }

    public var body: some View {
        if embeddedInNavigationStack {
            studioContent
        } else {
            NavigationStack {
                studioContent
            }
        }
    }

    private var studioContent: some View {
        VStack(spacing: 10) {
            topPackAndPriorityHeader
            searchAndFilterBar
            if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                categoryPicker
            }
            slotList
        }
        .navigationTitle(theme.tr("自訂語音文字與語音包", "Custom Text & Voice Packs", "音声テキスト・パック編集"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !embeddedInNavigationStack {
                ToolbarItem(placement: .cancellationAction) {
                    Button(theme.tr("完成", "Done")) { dismiss() }
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showingNvpackImporter = true
                } label: {
                    Label(theme.tr("匯入語音包", "Import Pack"), systemImage: "square.and.arrow.down")
                }
                Button {
                    showingNewPackAlert = true
                } label: {
                    Label(theme.tr("新增語音包", "New Pack"), systemImage: "plus.circle.fill")
                }
            }
        }
        .alert(theme.tr("建立新自訂語音包", "Create Custom Voice Pack"), isPresented: $showingNewPackAlert) {
            TextField(theme.tr("語音包名稱（如：專屬導航語音）", "Pack Name (e.g. My Voice)"), text: $newPackTitle)
                .writingToolsBehavior(.disabled)
            Button(theme.tr("建立", "Create")) {
                let title = newPackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                _ = audioManager.createNewPack(name: title.isEmpty ? theme.tr("我的自訂語音包", "My Voice Pack") : title)
                newPackTitle = ""
            }
            Button(theme.tr("取消", "Cancel"), role: .cancel) {}
        }
        .sheet(item: $editingSlot) { slot in
            VoiceSlotEditorSheet(
                slot: slot,
                scriptTarget: scriptTarget,
                audioManager: audioManager,
                theme: theme
            )
            .presentationDetents([.large])
        }
        .sheet(isPresented: $showingVoicevoxManager) {
            VoicevoxPackManagerView(audioManager: audioManager, theme: theme)
        }
        .fileImporter(
            isPresented: $showingNvpackImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                Task {
                    do {
                        let imported = try await audioManager.importVoicePack(from: url)
                        statusBanner = theme.tr(
                            "已成功匯入「\(imported.packName)」（\(imported.slotFiles.count) 句音檔）！",
                            "Imported \"\(imported.packName)\" (\(imported.slotFiles.count) clips)!",
                            "「\(imported.packName)」を読み込みました（\(imported.slotFiles.count)件）！"
                        )
                    } catch {
                        statusBanner = theme.tr(
                            "匯入失敗：\(error.localizedDescription)",
                            "Import failed: \(error.localizedDescription)",
                            "読み込み失敗：\(error.localizedDescription)"
                        )
                    }
                }
            }
        }
    }

    // MARK: - Top Script Target Selector (System TTS vs VOICEVOX Character Pack) + .nvpack Audio Bar

    private var topPackAndPriorityHeader: some View {
        let vvChars = audioManager.voicevox.availableCharacterKeys
        return VStack(spacing: 8) {
            // Row 1: Isolated Script Profile Picker (System TTS Languages vs Per-Character VOICEVOX Script Packs)
            HStack(spacing: 8) {
                Menu {
                    Section(theme.tr("系統 TTS 台詞庫（標準口調・不播彩蛋）", "System TTS Scripts (Standard, No Easter Eggs)", "標準TTS台本（標準口調・おまけ無効）")) {
                        ForEach(NKVoiceLanguage.allCases) { lang in
                            let target = NKVoiceScriptTarget.systemTTS(lang)
                            let editedCnt = audioManager.customizedScriptCount(for: target)
                            let suffix = (lang == .japanese) ? theme.tr("・標準", " Standard", "・標準") : ""
                            Button {
                                scriptTarget = target
                            } label: {
                                Label(
                                    editedCnt > 0
                                        ? "\(lang.nativeLabel)\(suffix) (\(editedCnt))"
                                        : "\(lang.nativeLabel)\(suffix)",
                                    systemImage: scriptTarget == target ? "checkmark" : "text.bubble"
                                )
                            }
                        }
                    }

                    if !vvChars.isEmpty {
                        Section(theme.tr("VOICEVOX 角色專屬台詞包（獨立儲存・含彩蛋）", "VOICEVOX Character Script Packs (Isolated)", "VOICEVOXキャラ専用台本パック（独立保存）")) {
                            ForEach(vvChars, id: \.self) { charKey in
                                let target = NKVoiceScriptTarget.voicevoxCharacter(charKey)
                                let editedCnt = audioManager.customizedScriptCount(for: target)
                                Button {
                                    scriptTarget = target
                                } label: {
                                    Label(
                                        editedCnt > 0
                                            ? "VOICEVOX：\(charKey) (\(editedCnt))"
                                            : "VOICEVOX：\(charKey)",
                                        systemImage: scriptTarget == target ? "checkmark" : "sparkles"
                                    )
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isEditingVoicevox ? "sparkles" : "text.bubble.fill")
                            .foregroundStyle(isEditingVoicevox ? Color.green : theme.routeGlowColor)
                        Text(scriptTargetLabel)
                            .font(.caption.bold())
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        (isEditingVoicevox ? Color.green : theme.routeGlowColor).opacity(0.15),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    showingVoicevoxManager = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: audioManager.voicevox.isActive ? "waveform.circle.fill" : "sparkles.rectangle.stack")
                            .font(.caption2.bold())
                        Text(audioManager.voicevox.isActive ? audioManager.voicevox.activeCharacterName : "VOICEVOX")
                            .font(.caption2.bold())
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        (audioManager.voicevox.isActive ? Color.green : Color.secondary).opacity(0.16),
                        in: Capsule()
                    )
                    .foregroundStyle(audioManager.voicevox.isActive ? Color.green : Color.primary)
                }
                .buttonStyle(.plain)
            }

            // Row 2: Active Custom Audio Pack (.nvpack) Selector + Export
            HStack(spacing: 8) {
                Menu {
                    Button {
                        audioManager.activePackID = nil
                    } label: {
                        Label(
                            theme.tr("不使用錄音包（僅使用台詞／VOICEVOX）", "No Audio Pack (Script / VOICEVOX Only)", "録音パック未使用（台本／VOICEVOX）"),
                            systemImage: audioManager.activePackID == nil ? "checkmark" : "waveform.slash"
                        )
                    }
                    if !audioManager.installedPacks.isEmpty {
                        Divider()
                        ForEach(audioManager.installedPacks) { pack in
                            Button {
                                audioManager.activePackID = pack.id
                            } label: {
                                Label(
                                    "\(pack.packName) (\(pack.slotFiles.count)/\(NKVoiceSlotCatalog.allSlots.count))",
                                    systemImage: audioManager.activePackID == pack.id ? "checkmark" : "waveform"
                                )
                            }
                        }
                    }
                    Divider()
                    Button {
                        showingNvpackImporter = true
                    } label: {
                        Label(theme.tr("匯入 .nvpack 錄音包...", "Import .nvpack...", ".nvpack を読み込む..."), systemImage: "square.and.arrow.down")
                    }
                    Button {
                        showingNewPackAlert = true
                    } label: {
                        Label(theme.tr("建立新錄音包...", "New Audio Pack...", "新規録音パック作成..."), systemImage: "plus.circle")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: activePack != nil ? "waveform.badge.mic" : "folder")
                            .foregroundStyle(activePack != nil ? Color.green : Color.secondary)
                        Text(activePack.map { "\($0.packName) (\($0.slotFiles.count)/\(NKVoiceSlotCatalog.allSlots.count))" }
                             ?? theme.tr("錄音包 (.nvpack)：未啟用", "Audio Pack: None", "録音パック：未使用"))
                            .font(.caption.bold())
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                if let pack = activePack {
                    Button {
                        Task {
                            exportedNvpackURL = try? await audioManager.exportVoicePack(packID: pack.id)
                        }
                    } label: {
                        Label(theme.tr("打包 .nvpack", "Export .nvpack"), systemImage: "square.and.arrow.up")
                            .font(.caption2.bold())
                    }
                    .buttonStyle(.bordered)
                }

                if let shareURL = exportedNvpackURL {
                    ShareLink(item: shareURL) {
                        Text(theme.tr("分享", "Share"))
                            .font(.caption2.bold())
                    }
                }
            }

            // Context-Aware Isolation & Priority Banner
            HStack(spacing: 6) {
                Image(systemName: isEditingVoicevox ? "sparkles" : "arrow.triangle.branch")
                    .font(.caption2.bold())
                    .foregroundStyle(isEditingVoicevox ? Color.green : theme.routeGlowColor)
                Text(isEditingVoicevox
                     ? theme.tr(
                         "VOICEVOX 角色台詞包與系統 TTS 完全分離儲存，編輯此處絕不影響系統 TTS。",
                         "VOICEVOX character scripts are stored separately from System TTS — switching back never leaks character tone.",
                         "VOICEVOXキャラ台本は標準TTSと完全分離保存されます。標準TTS切替時に口調が混ざることはありません。"
                     )
                     : theme.tr(
                         "系統 TTS 採標準口調且不播報彩蛋；優先順序：匯入音檔 ＞ 系統 TTS 自訂文字 ＞ 預設文字。",
                         "System TTS uses standard phrasing & never plays Easter Eggs. Priority: Audio Clip > Custom TTS > Default.",
                         "標準TTSは標準口調でおまけ音声を再生しません。優先順位：音声ファイル ＞ カスタム文字 ＞ 標準文字。"
                     ))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if let msg = statusBanner {
                Text(msg)
                    .font(.caption.bold())
                    .foregroundStyle(.green)
            }
        }
        .padding(.horizontal)
        .padding(.top, 4)
    }

    // MARK: - Search & "Only Modified" Filter

    private var searchAndFilterBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(
                    theme.tr(
                        "搜尋 \(NKVoiceSlotCatalog.allSlots.count) 句語音項目或台詞...",
                        "Search \(NKVoiceSlotCatalog.allSlots.count) voice slots...",
                        "\(NKVoiceSlotCatalog.allSlots.count)フレーズを検索..."
                    ),
                    text: $searchText
                )
                .autocorrectionDisabled()
                .writingToolsBehavior(.disabled)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                showOnlyCustomized.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: showOnlyCustomized ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .font(.caption.bold())
                    Text(theme.tr("已自訂", "Edited", "変更済"))
                        .font(.caption.bold())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    showOnlyCustomized ? theme.routeGlowColor : Color.secondary.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .foregroundStyle(showOnlyCustomized ? Color.black : Color.primary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal)
    }

    private var categoryPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(NKVoiceCategory.allCases, id: \.self) { cat in
                    let isSelected = (selectedCategory == cat)
                    Button {
                        selectedCategory = cat
                    } label: {
                        HStack(spacing: 4) {
                            if cat == .easterEgg {
                                Image(systemName: "sparkles")
                                    .font(.caption2.bold())
                            }
                            Text(cat.localizedName(theme.appLanguage))
                                .font(.caption.bold())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            isSelected ? theme.routeGlowColor : Color.secondary.opacity(0.14),
                            in: Capsule()
                        )
                        .foregroundStyle(isSelected ? Color.black : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
        }
    }

    // MARK: - 112-Slot Clean Scannable List

    private var slotList: some View {
        List {
            if !isEditingVoicevox && selectedCategory == .easterEgg && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Label(
                    theme.tr(
                        "預設語音（系統 TTS）一律不播報彩蛋。若要啟用彩蛋播報，請點選項目匯入自訂錄音檔，或切換至 VOICEVOX 角色語音。",
                        "Default System TTS never plays Easter Eggs. Import a custom audio clip for a slot or activate a VOICEVOX character to enable them.",
                        "標準TTSではおまけ音声は再生されません。音声ファイルを登録するか、VOICEVOXキャラを有効にしてください。"
                    ),
                    systemImage: "info.circle.fill"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .listRowBackground(Color.orange.opacity(0.08))
            }

            if filteredSlots.isEmpty {
                ContentUnavailableView(
                    showOnlyCustomized
                        ? theme.tr("目前沒有已自訂的語音項目", "No Customized Phrases Yet", "カスタム済みのフレーズはありません")
                        : theme.tr("找不到相符的語音項目", "No Matching Voice Slots", "一致するフレーズがありません"),
                    systemImage: "waveform.slash",
                    description: Text(theme.tr(
                        "點擊任意語音項目即可修改台詞內容，或匯入／錄製專屬音檔。",
                        "Tap any phrase to edit its script or import/record a custom audio clip.",
                        "任意の項目をタップすると台本編集や音声ファイルの読込ができます。"
                    ))
                )
            } else {
                ForEach(filteredSlots) { slot in
                    let source = audioManager.playbackSource(for: slot.id, target: scriptTarget)
                    let effectiveText = audioManager.effectiveScript(for: slot.id, target: scriptTarget)
                    let canPreview = (source != .disabledOnSystemTTS)
                    HStack(spacing: 10) {
                        Button {
                            editingSlot = slot
                        } label: {
                            HStack(spacing: 10) {
                                Text("\(slot.slotNumber)")
                                    .font(.caption.monospacedDigit().bold())
                                    .frame(width: 28, height: 28)
                                    .background(sourceBadgeColor(source).opacity(0.22), in: Circle())
                                    .foregroundStyle(
                                        (source == .defaultText || source == .disabledOnSystemTTS)
                                            ? Color.primary
                                            : sourceBadgeColor(source)
                                    )

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(slot.title)
                                            .font(.subheadline.bold())
                                            .foregroundStyle(source == .disabledOnSystemTTS ? Color.secondary : Color.primary)
                                            .lineLimit(1)
                                        sourceChip(source)
                                    }
                                    Text(effectiveText)
                                        .font(.caption)
                                        .foregroundStyle(
                                            source == .customText ? Color.orange
                                                : (source == .voicevoxCustomScript ? Color.purple : Color.secondary)
                                        )
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 4)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        // Quick 1-tap preview of the EXACT effective output for the selected target
                        Button {
                            Task { await audioManager.previewEffectiveSlot(slot.id, target: scriptTarget) }
                        } label: {
                            Image(systemName: canPreview ? "play.circle.fill" : "speaker.slash.circle")
                                .font(.title3)
                                .foregroundStyle(canPreview ? sourceBadgeColor(source) : Color.secondary.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canPreview)
                        .accessibilityLabel(theme.tr("試聽", "Preview", "試聴"))

                        Image(systemName: "chevron.right")
                            .font(.caption2.bold())
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.plain)
    }

    private func sourceBadgeColor(_ source: NKVoiceSlotSource) -> Color {
        switch source {
        case .customAudio: return .green
        case .voicevoxCustomScript: return .purple
        case .voicevoxDefaultScript: return .teal
        case .customText: return .orange
        case .defaultText: return .secondary
        case .disabledOnSystemTTS: return .gray
        }
    }

    @ViewBuilder
    private func sourceChip(_ source: NKVoiceSlotSource) -> some View {
        switch source {
        case .customAudio:
            Text(theme.tr("音檔優先", "Audio", "音声優先"))
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.green.opacity(0.20), in: Capsule())
                .foregroundStyle(.green)
        case .voicevoxCustomScript:
            Text(theme.tr("角色自訂", "Custom VV", "キャラ編集"))
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.purple.opacity(0.20), in: Capsule())
                .foregroundStyle(.purple)
        case .voicevoxDefaultScript:
            EmptyView()
        case .customText:
            Text(theme.tr("TTS 自訂", "Custom TTS", "TTS編集"))
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.orange.opacity(0.20), in: Capsule())
                .foregroundStyle(.orange)
        case .defaultText:
            EmptyView()
        case .disabledOnSystemTTS:
            Text(theme.tr("TTS 不播報", "Off on TTS", "TTS無効"))
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.gray.opacity(0.22), in: Capsule())
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Dedicated Per-Slot Editor Sheet (Edit Isolated Script OR Import/Record Custom Audio)

private struct VoiceSlotEditorSheet: View {
    let slot: NKVoiceSlot
    let scriptTarget: NKVoiceScriptTarget
    @Bindable var audioManager: AudioPromptManager
    let theme: ThemeManager

    @Environment(\.dismiss) private var dismiss
    @State private var draftText: String = ""
    @State private var isRecordingMic: Bool = false
    @State private var isNormalizingAudio: Bool = false
    @State private var recorder: AVAudioRecorder?
    @State private var showingAudioImporter: Bool = false
    @State private var feedbackMessage: String?

    private var activePack: NKCustomVoicePackManifest? {
        audioManager.installedPacks.first { $0.id == audioManager.activePackID }
    }

    private var isVoicevoxTarget: Bool {
        if case .voicevoxCharacter = scriptTarget { return true }
        return false
    }

    private var isBlockedEasterEggOnSystemTTS: Bool {
        if case .systemTTS = scriptTarget {
            return NKVoiceSlotCatalog.isEasterEggSlot(slot.id)
        }
        return false
    }

    private var defaultTextForTarget: String {
        audioManager.defaultScript(for: slot.id, target: scriptTarget)
    }

    private var currentSource: NKVoiceSlotSource {
        audioManager.playbackSource(for: slot.id, target: scriptTarget)
    }

    private var hasAudioClip: Bool {
        audioManager.hasCustomAudioClip(for: slot.id)
    }

    private var isTextEdited: Bool {
        audioManager.customScript(for: slot.id, target: scriptTarget) != nil
    }

    private var targetSubtitle: String {
        switch scriptTarget {
        case .systemTTS(let lang):
            let suffix = (lang == .japanese) ? theme.tr("・標準口調", " Standard", "・標準口調") : ""
            return theme.tr(
                "系統 TTS（\(lang.nativeLabel)\(suffix)）• 與 VOICEVOX 分離",
                "System TTS (\(lang.nativeLabel)\(suffix)) • Isolated from VOICEVOX",
                "標準TTS（\(lang.nativeLabel)\(suffix)）• VOICEVOXと独立"
            )
        case .voicevoxCharacter(let charKey):
            return theme.tr(
                "VOICEVOX 角色台詞包：\(charKey) • 不影響系統 TTS",
                "VOICEVOX Script Pack: \(charKey) • Isolated from System TTS",
                "VOICEVOX台本パック：\(charKey) • 標準TTSと独立"
            )
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                // 1. Live Effective Mode & 1-Tap Road Preview
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: effectiveIcon)
                            .font(.title2.bold())
                            .foregroundStyle(effectiveColor)
                            .frame(width: 40, height: 40)
                            .background(effectiveColor.opacity(0.16), in: Circle())

                        VStack(alignment: .leading, spacing: 3) {
                            Text(effectiveModeTitle)
                                .font(.subheadline.bold())
                                .foregroundStyle(effectiveColor)
                            Text(targetSubtitle)
                                .font(.caption2)
                                .foregroundStyle(isVoicevoxTarget ? Color.green : Color.secondary)
                        }

                        Spacer()

                        Button {
                            Task { await audioManager.previewEffectiveSlot(slot.id, target: scriptTarget) }
                        } label: {
                            Label(theme.tr("試聽目前效果", "Play Active", "現在の設定を試聴"), systemImage: "play.fill")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(effectiveColor == .secondary ? theme.routeGlowColor : effectiveColor)
                        .disabled(currentSource == .disabledOnSystemTTS)
                    }

                    if let msg = feedbackMessage {
                        Text(msg)
                            .font(.caption.bold())
                            .foregroundStyle(.green)
                    }
                } header: {
                    Text(theme.tr(
                        "第 \(slot.slotNumber) 句 • \(slot.title)",
                        "Slot \(slot.slotNumber) • \(slot.title)",
                        "スロット \(slot.slotNumber) • \(slot.title)"
                    ))
                }

                // 2. Section A — Editable Script Content (Strictly Scoped to Selected Target)
                Section {
                    if isBlockedEasterEggOnSystemTTS {
                        Label(
                            theme.tr(
                                "預設語音（系統 TTS）一律禁止播報彩蛋。若要播報此彩蛋，請於下方匯入／錄製專屬音檔，或在語音工坊頂部切換至 VOICEVOX 角色台詞包。",
                                "Default System TTS never plays Easter Eggs. Import/record a custom audio clip below, or switch to a VOICEVOX character script pack.",
                                "標準TTSではおまけ音声を再生しません。下の音声ファイルを追加するか、VOICEVOXキャラ台本に切り替えてください。"
                            ),
                            systemImage: "hand.raised.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    } else {
                        if hasAudioClip {
                            Label(
                                theme.tr(
                                    "本句已綁定匯入音檔（優先播放音檔）；移除下方音檔後即會唸出此台詞。",
                                    "An audio clip is currently active (highest priority). Remove the clip below to use this script.",
                                    "音声ファイルが設定中のため音声が優先されます。下の音声を削除するとこの台本が再生されます。"
                                ),
                                systemImage: "info.circle.fill"
                            )
                            .font(.caption2)
                            .foregroundStyle(.orange)
                        }

                        TextField(
                            defaultTextForTarget,
                            text: $draftText,
                            axis: .vertical
                        )
                        .lineLimit(2...5)
                        .font(.body.weight(.semibold))
                        .writingToolsBehavior(.disabled)

                        HStack(spacing: 8) {
                            Button {
                                audioManager.setCustomScript(draftText, for: slot.id, target: scriptTarget)
                                feedbackMessage = isVoicevoxTarget
                                    ? theme.tr("已儲存角色專屬台詞！", "Saved character script!", "キャラ専用台本を保存しました！")
                                    : theme.tr("已儲存系統 TTS 自訂文字！", "Saved System TTS text!", "標準TTSカスタム文字を保存しました！")
                            } label: {
                                Label(theme.tr("儲存台詞", "Save Script", "台本保存"), systemImage: "checkmark.circle.fill")
                                    .font(.caption.bold())
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(isVoicevoxTarget ? Color.green : theme.routeGlowColor)

                            Button {
                                let toSpeak = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
                                Task { await audioManager.previewScriptText(toSpeak.isEmpty ? defaultTextForTarget : toSpeak, target: scriptTarget) }
                            } label: {
                                Label(theme.tr("試聽台詞", "Test Script", "台本を試聴"), systemImage: "speaker.wave.2.fill")
                                    .font(.caption.bold())
                            }
                            .buttonStyle(.bordered)
                            .disabled(isVoicevoxTarget && !audioManager.voicevox.isActive)

                            Button {
                                #if canImport(UIKit)
                                let textToCopy = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
                                UIPasteboard.general.string = textToCopy.isEmpty ? defaultTextForTarget : textToCopy
                                #endif
                                feedbackMessage = theme.tr(
                                    "已複製台詞到剪貼簿！",
                                    "Script copied to clipboard!",
                                    "台本をコピーしました！"
                                )
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption.bold())
                            }
                            .buttonStyle(.bordered)
                            .accessibilityLabel(theme.tr("複製台詞", "Copy"))
                        }

                        if isTextEdited || draftText.trimmingCharacters(in: .whitespacesAndNewlines) != defaultTextForTarget {
                            Button(role: .destructive) {
                                draftText = defaultTextForTarget
                                audioManager.setCustomScript(nil, for: slot.id, target: scriptTarget)
                                feedbackMessage = theme.tr(
                                    "已還原為此台詞庫的預設台詞。",
                                    "Restored built-in default script.",
                                    "この台本パックの標準に戻しました。"
                                )
                            } label: {
                                Label(theme.tr("還原預設台詞", "Reset to Default", "標準に戻す"), systemImage: "arrow.uturn.backward")
                                    .font(.caption.bold())
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(isVoicevoxTarget
                                 ? theme.tr("角色預設台詞", "Character Default Script", "キャラ標準台本")
                                 : theme.tr("系統預設文字", "Built-In Default Text", "標準デフォルトテキスト"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(defaultTextForTarget)
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text(isVoicevoxTarget
                         ? theme.tr("VOICEVOX 角色專屬台詞（獨立儲存，不影響系統 TTS）", "VOICEVOX Character Script (Isolated from System TTS)", "VOICEVOXキャラ専用台本（標準TTSと完全分離）")
                         : theme.tr("系統 TTS 播報文字（無匯入音檔時自動唸出）", "System TTS Script (used when no audio clip is imported)", "標準TTSテキスト（音声未設定時に再生）"))
                } footer: {
                    Text(isVoicevoxTarget
                         ? theme.tr(
                             "修改後會直接由 VOICEVOX 以您編輯的原文合成（不會再額外改寫口調），且切回系統 TTS 時完全不會帶入角色口調。",
                             "Edited lines are synthesized verbatim by VOICEVOX and never affect System TTS when switching back.",
                             "編集後のテキストをそのままVOICEVOXで合成します。標準TTSに戻しても口調は一切混ざりません。"
                         )
                         : theme.tr(
                             "僅套用於系統 TTS 播報，不會影響任何 VOICEVOX 角色台詞包。",
                             "Applies strictly to System TTS and never overwrites VOICEVOX character scripts.",
                             "標準TTSのみに適用され、VOICEVOXキャラ台本には影響しません。"
                         ))
                }

                // 3. Section B — Custom Imported / Recorded Audio Override (Highest Priority)
                Section {
                    if hasAudioClip, let pack = activePack {
                        HStack {
                            Label(theme.tr("已綁定自訂音檔 (-16 LUFS)", "Custom Audio Bound (-16 LUFS)", "カスタム音声設定済 (-16 LUFS)"), systemImage: "checkmark.seal.fill")
                                .font(.subheadline.bold())
                                .foregroundStyle(.green)
                            Spacer()
                            Button {
                                audioManager.previewCustomSlot(slot.id, in: pack.id)
                            } label: {
                                Label(theme.tr("試聽音檔", "Play Clip", "音声試聴"), systemImage: "play.circle.fill")
                                    .font(.caption.bold())
                            }
                            .buttonStyle(.bordered)
                        }

                        Button(role: .destructive) {
                            audioManager.removeSlotOverride(slotID: slot.id, in: pack.id)
                            feedbackMessage = theme.tr(
                                "已移除匯入音檔，改回使用 TTS 文字播報。",
                                "Removed audio clip; reverted to TTS text.",
                                "音声ファイルを削除し、TTSテキスト再生に戻しました。"
                            )
                        } label: {
                            Label(theme.tr("移除此句匯入音檔（改回 TTS 文字）", "Remove Audio Clip (Revert to TTS)", "この音声を削除（TTSテキストに戻す）"), systemImage: "trash")
                                .font(.subheadline)
                        }
                    }

                    if isNormalizingAudio {
                        ProgressView(theme.tr("正在背景執行 -16 LUFS 響度平衡與防破音處理...", "Normalizing audio to -16 LUFS..."))
                            .font(.caption)
                    } else {
                        Button {
                            showingAudioImporter = true
                        } label: {
                            Label(
                                theme.tr("從「檔案」匯入音檔 (WAV / MP3 / M4A)", "Import Audio Clip (WAV / MP3 / M4A)", "ファイルから音声を読み込む (WAV/MP3/M4A)"),
                                systemImage: "folder.badge.plus"
                            )
                            .font(.subheadline.bold())
                            .foregroundStyle(theme.routeGlowColor)
                        }

                        Button {
                            toggleMicRecording()
                        } label: {
                            Label(
                                isRecordingMic
                                    ? theme.tr("點擊結束錄音並套用", "Tap to Stop & Save Recording", "タップして録音終了・保存")
                                    : theme.tr("使用麥克風現場錄製本句", "Record This Phrase with Mic", "マイクでこのフレーズを録音"),
                                systemImage: isRecordingMic ? "stop.circle.fill" : "mic.circle.fill"
                            )
                            .font(.subheadline.bold())
                            .foregroundStyle(isRecordingMic ? Color.red : Color.primary)
                        }
                    }
                } header: {
                    Text(theme.tr("匯入／錄製專屬音檔（最高優先權）", "Import / Record Audio Clip (Highest Priority)", "音声ファイルの読込・録音（最優先）"))
                } footer: {
                    Text(theme.tr(
                        "匯入或錄製後會自動進行 -16 LUFS 響度正規化，播報時優先播放此音檔。",
                        "Imported or recorded clips are normalized to -16 LUFS and take top priority over TTS text.",
                        "読み込み・録音した音声は自動で-16 LUFS正規化され、TTSテキストより優先して再生されます。"
                    ))
                }
            }
            .navigationTitle(theme.tr("編輯語音項目", "Edit Voice Slot", "音声フレーズ編集"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(theme.tr("完成", "Done")) {
                        // Auto-save text changes when dismissing if editable and modified
                        if !isBlockedEasterEggOnSystemTTS {
                            let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
                            let currentEffective = audioManager.effectiveScript(for: slot.id, target: scriptTarget)
                            if trimmed != currentEffective {
                                audioManager.setCustomScript(trimmed, for: slot.id, target: scriptTarget)
                            }
                        }
                        dismiss()
                    }
                }
            }
            .onAppear {
                draftText = audioManager.effectiveScript(for: slot.id, target: scriptTarget)
            }
            .onDisappear {
                if isRecordingMic {
                    recorder?.stop()
                    recorder = nil
                    isRecordingMic = false
                }
            }
            .fileImporter(
                isPresented: $showingAudioImporter,
                allowedContentTypes: [.audio, .wav, .mp3, .mpeg4Audio, .item],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    Task { await importExternalAudioClip(from: url) }
                }
            }
        }
    }

    private var effectiveIcon: String {
        switch currentSource {
        case .customAudio: return "music.note"
        case .voicevoxCustomScript: return "sparkles.rectangle.stack.fill"
        case .voicevoxDefaultScript: return "sparkles"
        case .customText: return "pencil.and.outline"
        case .defaultText: return "speaker.wave.2.fill"
        case .disabledOnSystemTTS: return "speaker.slash.fill"
        }
    }

    private var effectiveColor: Color {
        switch currentSource {
        case .customAudio: return .green
        case .voicevoxCustomScript: return .purple
        case .voicevoxDefaultScript: return .teal
        case .customText: return .orange
        case .defaultText: return .secondary
        case .disabledOnSystemTTS: return .gray
        }
    }

    private var effectiveModeTitle: String {
        switch currentSource {
        case .customAudio:
            return theme.tr("目前生效：匯入音檔（最高優先）", "Active: Custom Audio Clip", "現在有効：カスタム音声（最優先）")
        case .voicevoxCustomScript:
            return theme.tr("目前生效：VOICEVOX 角色自訂台詞", "Active: Custom VOICEVOX Script", "現在有効：VOICEVOXカスタム台本")
        case .voicevoxDefaultScript:
            return theme.tr("目前生效：VOICEVOX 角色預設台詞", "Active: VOICEVOX Character Script", "現在有効：VOICEVOXキャラ標準台本")
        case .customText:
            return theme.tr("目前生效：系統 TTS 自訂文字", "Active: Custom System TTS Text", "現在有効：標準TTSカスタム文字")
        case .defaultText:
            return theme.tr("目前生效：系統 TTS 預設文字", "Active: System TTS Default Text", "現在有効：標準TTSデフォルト文字")
        case .disabledOnSystemTTS:
            return theme.tr("系統 TTS 不播報此彩蛋（需音檔或 VOICEVOX）", "Disabled on System TTS (Needs Audio or VOICEVOX)", "標準TTSでは再生されません（音声またはVOICEVOX必要）")
        }
    }

    private func ensureEditablePack() -> NKCustomVoicePackManifest {
        if let existing = activePack { return existing }
        return audioManager.createNewPack(name: theme.tr("我的自訂語音包", "My Voice Pack"))
    }

    private func toggleMicRecording() {
        if isRecordingMic {
            recorder?.stop()
            let rawURL = recorder?.url
            recorder = nil
            isRecordingMic = false
            if let rawURL {
                Task { await finalizeClip(sourceURL: rawURL) }
            }
            return
        }

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try? session.setActive(true)

        let rawURL = FileManager.default.temporaryDirectory.appendingPathComponent("raw_rec_\(slot.id).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 24_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16
        ]
        if let rec = try? AVAudioRecorder(url: rawURL, settings: settings) {
            rec.record()
            recorder = rec
            isRecordingMic = true
        }
    }

    private func importExternalAudioClip(from securityURL: URL) async {
        let accessed = securityURL.startAccessingSecurityScopedResource()
        defer { if accessed { securityURL.stopAccessingSecurityScopedResource() } }
        await finalizeClip(sourceURL: securityURL)
    }

    private func finalizeClip(sourceURL: URL) async {
        var pack = ensureEditablePack()
        let outFileName = "slot_\(slot.id).wav"
        let dstURL = audioManager.folderURL(for: pack.id).appendingPathComponent(outFileName)
        isNormalizingAudio = true
        defer { isNormalizingAudio = false }

        do {
            try await LoudnessNormalizer.trimAndNormalizeAsync(sourceURL: sourceURL, destinationWavURL: dstURL)
            pack.slotFiles[slot.id] = outFileName
            audioManager.saveManifest(pack)
            feedbackMessage = theme.tr(
                "已儲存「\(slot.title)」並完成 -16 LUFS 響度平衡",
                "Saved \"\(slot.title)\" (-16 LUFS normalized)",
                "「\(slot.title)」を保存しました (-16 LUFS 調整済)"
            )
        } catch {
            feedbackMessage = theme.tr(
                "音訊處理失敗：\(error.localizedDescription)",
                "Audio processing failed: \(error.localizedDescription)",
                "音声処理に失敗しました：\(error.localizedDescription)"
            )
        }
    }
}

#Preview("VoicePack Studio") {
    let deps = NKAppDependencies(inMemoryPreview: true)
    VoicePackStudioView(audioManager: deps.audioManager, theme: deps.themeManager)
        .modelContainer(deps.modelContainer)
}
