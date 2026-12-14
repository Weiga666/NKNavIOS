import SwiftUI
import SwiftData
import AVFoundation
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif
import NKMapCoreSwift

/// Req #78 (v1.0.35): Redesigned 83-Slot Voice Text & Audio Pack Studio (`VoicePackKit`).
/// Strict 3-Tier Per-Slot Playback Priority:
/// 1. Imported / Recorded Custom Audio Clip (`pack.slotFiles[slotID]`)
/// 2. User-Edited Custom TTS Text (`customTtsText(for: slotID, language:)`) — spoken via VOICEVOX `.vvm` or System TTS
/// 3. Built-In Default Text (`NKVoiceSlotCatalog.defaultText(for:language:)`)
public struct VoicePackStudioView: View {
    @Bindable public var audioManager: AudioPromptManager
    public let theme: ThemeManager
    public let embeddedInNavigationStack: Bool
    @Environment(\.dismiss) private var dismiss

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

    public init(audioManager: AudioPromptManager, theme: ThemeManager, embeddedInNavigationStack: Bool = false) {
        self.audioManager = audioManager
        self.theme = theme
        self.embeddedInNavigationStack = embeddedInNavigationStack
    }

    private var activePack: NKCustomVoicePackManifest? {
        audioManager.installedPacks.first { $0.id == audioManager.activePackID }
    }

    private var filteredSlots: [NKVoiceSlot] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: [NKVoiceSlot] = q.isEmpty
            ? NKVoiceSlotCatalog.allSlots.filter { $0.category == selectedCategory }
            : NKVoiceSlotCatalog.allSlots.filter { slot in
                let effective = audioManager.effectiveTtsText(for: slot.id)
                let defText = slot.teleprompterLine(for: audioManager.voiceLanguage)
                return slot.title.localizedCaseInsensitiveContains(q) ||
                       effective.localizedCaseInsensitiveContains(q) ||
                       defText.localizedCaseInsensitiveContains(q) ||
                       "\(slot.slotNumber)".contains(q)
            }
        if showOnlyCustomized {
            return base.filter { audioManager.playbackSource(for: $0.id) != .defaultText }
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
            allowedContentTypes: [.data, .zip],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                Task {
                    try? await audioManager.importVoicePack(from: url)
                    statusBanner = theme.tr("已成功匯入 .nvpack 語音包！", "Imported .nvpack voice pack!")
                }
            }
        }
    }

    // MARK: - Top Pack Bar, VOICEVOX Quick Access & 3-Tier Priority Legend

    private var topPackAndPriorityHeader: some View {
        VStack(spacing: 8) {
            // Active Pack Selector + Export
            HStack(spacing: 8) {
                Menu {
                    Button {
                        audioManager.activePackID = nil
                    } label: {
                        Label(
                            theme.tr("僅使用 TTS／VOICEVOX 文字語音", "TTS / VOICEVOX Text Only", "TTS・VOICEVOXテキストのみ"),
                            systemImage: audioManager.activePackID == nil ? "checkmark" : "text.bubble"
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
                        Label(theme.tr("匯入 .nvpack 語音包...", "Import .nvpack...", ".nvpack を読み込む..."), systemImage: "square.and.arrow.down")
                    }
                    Button {
                        showingNewPackAlert = true
                    } label: {
                        Label(theme.tr("建立新音檔語音包...", "New Audio Pack...", "新規音声パック作成..."), systemImage: "plus.circle")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: activePack != nil ? "waveform.badge.mic" : "text.bubble.fill")
                            .foregroundStyle(theme.routeGlowColor)
                        Text(activePack.map { "\($0.packName) (\($0.slotFiles.count))" }
                             ?? theme.tr("TTS／VOICEVOX 模式", "TTS / VOICEVOX Mode", "TTS・VOICEVOXモード"))
                            .font(.caption.bold())
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.secondary.opacity(0.13), in: Capsule())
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

                Button {
                    showingVoicevoxManager = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: audioManager.voicevox.isActive ? "waveform.circle.fill" : "sparkles")
                            .font(.caption2.bold())
                        Text(audioManager.voicevox.isActive ? audioManager.voicevox.activeCharacterName : "VOICEVOX")
                            .font(.caption2.bold())
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        (audioManager.voicevox.isActive ? Color.green : theme.routeGlowColor).opacity(0.18),
                        in: Capsule()
                    )
                    .foregroundStyle(audioManager.voicevox.isActive ? Color.green : theme.routeGlowColor)
                }
                .buttonStyle(.plain)
            }

            // Crisp 3-Tier Playback Priority Banner
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.caption2.bold())
                    .foregroundStyle(theme.routeGlowColor)
                Text(theme.tr(
                    "優先順序：匯入音檔 ＞ 自訂文字 ＞ 預設文字（點擊任一句即可編輯）",
                    "Priority: Imported Audio > Custom Text > Default (tap any phrase to edit)",
                    "優先順位：音声ファイル ＞ カスタム文字 ＞ 標準文字（タップで編集）"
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

    // MARK: - 83-Slot Clean Scannable List

    private var slotList: some View {
        List {
            if filteredSlots.isEmpty {
                ContentUnavailableView(
                    showOnlyCustomized
                        ? theme.tr("目前沒有已自訂的語音項目", "No Customized Phrases Yet", "カスタム済みのフレーズはありません")
                        : theme.tr("找不到相符的語音項目", "No Matching Voice Slots", "一致するフレーズがありません"),
                    systemImage: "waveform.slash",
                    description: Text(theme.tr(
                        "點擊任意語音項目即可修改 TTS 文字內容，或匯入／錄製專屬音檔。",
                        "Tap any phrase to edit its TTS text or import/record a custom audio clip.",
                        "任意の項目をタップするとTTSテキスト編集や音声ファイルの読込ができます。"
                    ))
                )
            } else {
                ForEach(filteredSlots) { slot in
                    let source = audioManager.playbackSource(for: slot.id)
                    let effectiveText = audioManager.effectiveTtsText(for: slot.id)
                    HStack(spacing: 10) {
                        Button {
                            editingSlot = slot
                        } label: {
                            HStack(spacing: 10) {
                                Text("\(slot.slotNumber)")
                                    .font(.caption.monospacedDigit().bold())
                                    .frame(width: 28, height: 28)
                                    .background(sourceBadgeColor(source).opacity(0.22), in: Circle())
                                    .foregroundStyle(source == .defaultText ? Color.primary : sourceBadgeColor(source))

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(slot.title)
                                            .font(.subheadline.bold())
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        sourceChip(source)
                                    }
                                    Text(effectiveText)
                                        .font(.caption)
                                        .foregroundStyle(source == .customText ? Color.orange : Color.secondary)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 4)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        // Quick 1-tap preview of the EXACT effective output (Audio > Custom Text > Default)
                        Button {
                            Task { await audioManager.previewEffectiveSlot(slot.id) }
                        } label: {
                            Image(systemName: "play.circle.fill")
                                .font(.title3)
                                .foregroundStyle(sourceBadgeColor(source))
                        }
                        .buttonStyle(.plain)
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
        case .customText: return .orange
        case .defaultText: return .secondary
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
        case .customText:
            Text(theme.tr("自訂文字", "Custom Text", "カスタム文字"))
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.orange.opacity(0.20), in: Capsule())
                .foregroundStyle(.orange)
        case .defaultText:
            EmptyView()
        }
    }
}

// MARK: - Dedicated Per-Slot Editor Sheet (Edit TTS Text OR Import/Record Custom Audio)

private struct VoiceSlotEditorSheet: View {
    let slot: NKVoiceSlot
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

    private var defaultTextForCurrentLang: String {
        slot.teleprompterLine(for: audioManager.voiceLanguage)
    }

    private var currentSource: NKVoiceSlotSource {
        audioManager.playbackSource(for: slot.id)
    }

    private var hasAudioClip: Bool {
        audioManager.hasCustomAudioClip(for: slot.id)
    }

    private var isTextEdited: Bool {
        audioManager.customTtsText(for: slot.id) != nil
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
                            if audioManager.voiceLanguage == .japanese && audioManager.voicevox.isActive && !hasAudioClip {
                                Text("VOICEVOX：\(audioManager.voicevox.activeCharacterName)（\(audioManager.voicevox.activeStyleName)）")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.green)
                            } else {
                                Text(theme.tr(
                                    "語音語言：\(audioManager.voiceLanguage.nativeLabel)",
                                    "Voice Language: \(audioManager.voiceLanguage.nativeLabel)",
                                    "音声言語：\(audioManager.voiceLanguage.nativeLabel)"
                                ))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        Button {
                            Task { await audioManager.previewEffectiveSlot(slot.id) }
                        } label: {
                            Label(theme.tr("試聽目前效果", "Play Active", "現在の設定を試聴"), systemImage: "play.fill")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(effectiveColor == .secondary ? theme.routeGlowColor : effectiveColor)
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

                // 2. Section A — Editable TTS Text Content
                Section {
                    if hasAudioClip {
                        Label(
                            theme.tr(
                                "本句已綁定匯入音檔（優先播放音檔）；移除下方音檔後即會唸出此文字。",
                                "An audio clip is currently active (highest priority). Remove the clip below to use this TTS text.",
                                "音声ファイルが設定中のため音声が優先されます。下の音声を削除するとこのテキストが再生されます。"
                            ),
                            systemImage: "info.circle.fill"
                        )
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    }

                    TextField(
                        defaultTextForCurrentLang,
                        text: $draftText,
                        axis: .vertical
                    )
                    .lineLimit(2...5)
                    .font(.body.weight(.semibold))
                    .writingToolsBehavior(.disabled)

                    HStack(spacing: 8) {
                        Button {
                            audioManager.setCustomTtsText(draftText, for: slot.id)
                            feedbackMessage = theme.tr(
                                "已儲存自訂 TTS 文字！",
                                "Saved custom TTS text!",
                                "カスタムTTSテキストを保存しました！"
                            )
                        } label: {
                            Label(theme.tr("儲存文字", "Save Text", "テキスト保存"), systemImage: "checkmark.circle.fill")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.routeGlowColor)

                        Button {
                            let toSpeak = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
                            Task { await audioManager.previewTtsPhrase(toSpeak.isEmpty ? defaultTextForCurrentLang : toSpeak) }
                        } label: {
                            Label(theme.tr("試聽文字", "Test Text", "文字を試聴"), systemImage: "speaker.wave.2.fill")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.bordered)

                        Button {
                            #if canImport(UIKit)
                            let textToCopy = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
                            UIPasteboard.general.string = textToCopy.isEmpty ? defaultTextForCurrentLang : textToCopy
                            #endif
                            feedbackMessage = theme.tr(
                                "已複製台詞，可直接貼入 VOICEVOX 產生音檔！",
                                "Script copied — paste into VOICEVOX to render audio!"
                            )
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel(theme.tr("複製台詞", "Copy"))
                    }

                    if isTextEdited || draftText.trimmingCharacters(in: .whitespacesAndNewlines) != defaultTextForCurrentLang {
                        Button(role: .destructive) {
                            draftText = defaultTextForCurrentLang
                            audioManager.setCustomTtsText(nil, for: slot.id)
                            feedbackMessage = theme.tr(
                                "已還原為系統預設文字。",
                                "Restored default text.",
                                "標準テキストに戻しました。"
                            )
                        } label: {
                            Label(theme.tr("還原預設文字", "Reset to Default Text", "標準テキストに戻す"), systemImage: "arrow.uturn.backward")
                                .font(.caption.bold())
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(theme.tr("系統預設文字", "Built-In Default Text", "標準デフォルトテキスト"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(defaultTextForCurrentLang)
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(theme.tr("自訂 TTS 播報文字（無匯入音檔時自動唸出）", "Custom TTS Script (used when no audio clip is imported)", "カスタムTTSテキスト（音声未設定時に再生）"))
                } footer: {
                    Text(theme.tr(
                        "若未更動將維持預設文字；更動後會直接唸出您編輯的新文字（搭配日文 VOICEVOX .vvm 時即會以ずんだもん等角色說出您的自訂台詞！）。",
                        "Leave unchanged for default text, or edit to speak your own wording (also synthesized by active VOICEVOX .vvm characters!).",
                        "未変更なら標準テキスト、変更すると編集後のテキストを読み上げます（VOICEVOX .vvm有効時はずんだもん等の声で合成されます！）。"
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
                            .foregroundStyle(isRecordingMic ? .red : .primary)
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
                        // Auto-save text changes when dismissing if user edited the field
                        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let currentEffective = audioManager.effectiveTtsText(for: slot.id)
                        if trimmed != currentEffective {
                            audioManager.setCustomTtsText(trimmed, for: slot.id)
                        }
                        dismiss()
                    }
                }
            }
            .onAppear {
                draftText = audioManager.effectiveTtsText(for: slot.id)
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
                allowedContentTypes: [.audio, .wav, .mp3, .mpeg4Audio],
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
        case .customText: return "pencil.and.outline"
        case .defaultText: return "speaker.wave.2.fill"
        }
    }

    private var effectiveColor: Color {
        switch currentSource {
        case .customAudio: return .green
        case .customText: return .orange
        case .defaultText: return .secondary
        }
    }

    private var effectiveModeTitle: String {
        switch currentSource {
        case .customAudio:
            return theme.tr("目前生效：匯入音檔（最高優先）", "Active: Custom Audio Clip", "現在有効：カスタム音声（最優先）")
        case .customText:
            return theme.tr("目前生效：自訂 TTS 文字", "Active: Custom TTS Text", "現在有効：カスタムTTSテキスト")
        case .defaultText:
            return theme.tr("目前生效：系統預設文字", "Active: Built-In Default Text", "現在有効：標準デフォルトテキスト")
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
