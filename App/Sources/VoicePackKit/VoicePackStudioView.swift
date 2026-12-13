import SwiftUI
import SwiftData
import AVFoundation
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif
import NKMapCoreSwift

/// Interactive 40-Slot 1-to-1 Voice Pack Teleprompter Recording & Import Studio (`VoicePackKit`).
/// - Pure `SOUND.GSD` default fallback for any unrecorded slot (even recording 3 slots works immediately!)
/// - Off-main `-16 LUFS` loudness normalization (`ARCH-02` Fix) + WAV/MP3/M4A file importer
/// - Helmet Bluetooth anti-clipping lead-in silence slider (`0...500 ms`) & `.nvpack` AirDrop export
public struct VoicePackStudioView: View {
    @Bindable public var audioManager: AudioPromptManager
    public let theme: ThemeManager
    public let embeddedInNavigationStack: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var selectedCategory: NKVoiceCategory = .turnAndLane
    @State private var activeTeleprompterSlot: NKVoiceSlot = NKVoiceSlotCatalog.allSlots[0]
    @State private var isRecordingMic: Bool = false
    @State private var isNormalizingAudio: Bool = false
    @State private var recorder: AVAudioRecorder?
    @State private var showingNewPackAlert: Bool = false
    @State private var newPackTitle: String = ""
    @State private var showingAudioImporter: Bool = false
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
        NKVoiceSlotCatalog.allSlots.filter { $0.category == selectedCategory }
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
        VStack(spacing: 12) {
            packHeaderAndBluetoothBar
            teleprompterStageCard
            categoryPicker
            slotChecklist
        }
        .navigationTitle(theme.tr("語音包與播報設定", "Voice Packs & Studio"))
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
        .fileImporter(
            isPresented: $showingAudioImporter,
            allowedContentTypes: [.audio, .wav, .mp3, .mpeg4Audio],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                let slot = activeTeleprompterSlot
                Task { await importExternalAudioClip(from: url, for: slot) }
            }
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

    // MARK: - Pack Selector & Bluetooth Anti-Clipping Control

    private var packHeaderAndBluetoothBar: some View {
        VStack(spacing: 8) {
            // Req #77 (v1.0.34): Native VOICEVOX (.vvm) Character Pack Quick Entry Bar
            Button {
                showingVoicevoxManager = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: audioManager.voicevox.isActive ? "waveform.circle.fill" : "sparkles.rectangle.stack")
                        .font(.title3)
                        .foregroundStyle(audioManager.voicevox.isActive ? .green : theme.routeGlowColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(audioManager.voicevox.isActive
                             ? "VOICEVOX：\(audioManager.voicevox.activeCharacterName)（\(audioManager.voicevox.activeStyleName)）"
                             : theme.tr("VOICEVOX (.vvm) 角色語音包管理", "VOICEVOX (.vvm) Character Packs", "VOICEVOX (.vvm) キャラ音声パック"))
                            .font(.caption.bold())
                            .foregroundStyle(.primary)
                        Text(audioManager.voicevox.isActive
                             ? theme.tr("點擊切換角色／口調或預先快取全 83 句", "Tap to switch character, tone, or pre-cache", "タップでキャラ切替・口調・事前生成")
                             : theme.tr("原生支援匯入 .vvm 或一鍵下載ずんだもん (0.vvm)", "Native .vvm import or 1-tap Zundamon (0.vvm)", "任意の.vvm読込・ずんだもん(0.vvm)ワンタップ取得"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    (audioManager.voicevox.isActive ? Color.green : theme.routeGlowColor).opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .buttonStyle(.plain)

            HStack {
                Picker(theme.tr("啟用中語音包", "Active Voice Pack"), selection: $audioManager.activePackID) {
                    Text(theme.tr("系統預設語音 (TTS)", "System Default (TTS)")).tag(UUID?.none)
                    ForEach(audioManager.installedPacks) { pack in
                        Text("\(pack.packName) (\(pack.slotFiles.count)/\(NKVoiceSlotCatalog.allSlots.count))").tag(UUID?.some(pack.id))
                    }
                }
                .pickerStyle(.menu)

                Spacer()

                if let pack = activePack {
                    Button {
                        Task {
                            exportedNvpackURL = try? await audioManager.exportVoicePack(packID: pack.id)
                        }
                    } label: {
                        Label(theme.tr("打包 .nvpack", "Export .nvpack"), systemImage: "square.and.arrow.up")
                            .font(.caption.bold())
                    }
                    .buttonStyle(.bordered)
                }

                if let shareURL = exportedNvpackURL {
                    ShareLink(item: shareURL) {
                        Text(theme.tr("分享", "Share"))
                            .font(.caption.bold())
                    }
                }
            }

            HStack(spacing: 10) {
                Image(systemName: "headphones")
                    .foregroundStyle(theme.routeGlowColor)
                Text(theme.tr(
                    "藍牙耳機防吞字前導靜音：\(audioManager.bluetoothLeadInSilenceMs) ms",
                    "BT Lead-in Silence: \(audioManager.bluetoothLeadInSilenceMs) ms",
                    "Bluetooth頭切れ防止無音：\(audioManager.bluetoothLeadInSilenceMs) ms"
                ))
                    .font(.caption.monospacedDigit())
                Slider(
                    value: Binding(
                        get: { Double(audioManager.bluetoothLeadInSilenceMs) },
                        set: { audioManager.bluetoothLeadInSilenceMs = Int($0.rounded()) }
                    ),
                    in: 0...500,
                    step: 20
                )
            }

            if isNormalizingAudio {
                ProgressView(theme.tr("正在背景執行 -16 LUFS 響度平衡與防破音處理...", "Normalizing audio to -16 LUFS..."))
                    .font(.caption)
            } else if let msg = statusBanner {
                Text(msg)
                    .font(.caption.bold())
                    .foregroundStyle(.green)
            }
        }
        .padding(.horizontal)
    }

    // MARK: - Teleprompter Recording Card

    private var teleprompterStageCard: some View {
        let promptLine = activeTeleprompterSlot.teleprompterLine(for: audioManager.voiceLanguage)
        VStack(spacing: 12) {
            HStack {
                Text(theme.tr(
                    "第 \(activeTeleprompterSlot.slotNumber) / \(NKVoiceSlotCatalog.allSlots.count) 句 • \(activeTeleprompterSlot.title)",
                    "Slot \(activeTeleprompterSlot.slotNumber) / \(NKVoiceSlotCatalog.allSlots.count) • \(activeTeleprompterSlot.title)",
                    "スロット \(activeTeleprompterSlot.slotNumber) / \(NKVoiceSlotCatalog.allSlots.count) • \(activeTeleprompterSlot.title)"
                ))
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                if let pack = activePack, pack.slotFiles[activeTeleprompterSlot.id] != nil {
                    Label(theme.tr("已自訂 (-16 LUFS)", "Custom (-16 LUFS)"), systemImage: "checkmark.seal.fill")
                        .font(.caption.bold())
                        .foregroundStyle(.green)
                } else {
                    Text(theme.tr("未錄製（預設由系統 TTS 唸出）", "Default system TTS"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Text(audioManager.voiceLanguage == .english ? "\"\(promptLine)\"" : "「\(promptLine)」")
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .padding(.vertical, 6)

            if activeTeleprompterSlot.category == .easterEgg {
                Text(theme.tr(
                    "提示：點擊「複製台詞」貼入 VOICEVOX 產生ずんだもん WAV 檔後，點「匯入音檔」即可立即替換本句！",
                    "Tip: Copy this script into VOICEVOX to render Zundamon WAV, then tap Import to bind it!",
                    "ヒント：「台詞コピー」でVOICEVOXに貼り付けてずんだもんWAVを作成し、「音声読込」で即適用できます！"
                ))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                Button {
                    Task { await audioManager.previewDefaultGsdSlot(activeTeleprompterSlot.id) }
                } label: {
                    Label(theme.tr("試聽預設 TTS", "Preview TTS"), systemImage: "speaker.wave.2.fill")
                        .font(.caption.bold())
                }
                .buttonStyle(.bordered)

                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = promptLine
                    #endif
                    statusBanner = theme.tr(
                        "已複製台詞，可直接貼入 VOICEVOX 產生音檔！",
                        "Script copied — paste into VOICEVOX to render audio!"
                    )
                } label: {
                    Label(theme.tr("複製台詞", "Copy"), systemImage: "doc.on.doc")
                        .font(.caption.bold())
                }
                .buttonStyle(.bordered)

                Button {
                    toggleMicRecording(for: activeTeleprompterSlot)
                } label: {
                    Label(
                        isRecordingMic ? theme.tr("點擊結束錄音", "Stop Rec") : theme.tr("開始錄音", "Record"),
                        systemImage: isRecordingMic ? "stop.circle.fill" : "mic.circle.fill"
                    )
                    .font(.subheadline.bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(isRecordingMic ? Color.red : theme.routeGlowColor, in: Capsule())
                    .foregroundStyle(isRecordingMic ? .white : .black)
                }
                .buttonStyle(.plain)
                .disabled(isNormalizingAudio)

                Button {
                    showingAudioImporter = true
                } label: {
                    Label(theme.tr("匯入音檔", "Import"), systemImage: "folder.badge.plus")
                        .font(.caption.bold())
                }
                .buttonStyle(.bordered)
                .disabled(isNormalizingAudio)

                if let pack = activePack, pack.slotFiles[activeTeleprompterSlot.id] != nil {
                    Button {
                        audioManager.previewCustomSlot(activeTeleprompterSlot.id, in: pack.id)
                    } label: {
                        Image(systemName: "play.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.green)
                    }
                }
            }
        }
        .padding(16)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal)
    }

    private var categoryPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(NKVoiceCategory.allCases, id: \.self) { cat in
                    let isSelected = (selectedCategory == cat)
                    Button {
                        selectedCategory = cat
                        if let first = NKVoiceSlotCatalog.allSlots.first(where: { $0.category == cat }) {
                            activeTeleprompterSlot = first
                        }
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

    private var slotChecklist: some View {
        List(filteredSlots) { slot in
            let hasCustom = activePack?.slotFiles[slot.id] != nil
            HStack {
                Button {
                    activeTeleprompterSlot = slot
                } label: {
                    HStack(spacing: 10) {
                        Text("\(slot.slotNumber)")
                            .font(.caption.monospacedDigit().bold())
                            .frame(width: 26, height: 26)
                            .background(
                                hasCustom ? Color.green.opacity(0.25) : Color.secondary.opacity(0.15),
                                in: Circle()
                            )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(slot.title).font(.subheadline.bold())
                            Text(slot.teleprompterLine(for: audioManager.voiceLanguage))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                if hasCustom, let pack = activePack {
                    Button(role: .destructive) {
                        audioManager.removeSlotOverride(slotID: slot.id, in: pack.id)
                    } label: {
                        Image(systemName: "arrow.uturn.backward.circle")
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.plain)
    }

    // MARK: - Off-Main Recording & Import Pipeline (`ARCH-02` Fix)

    private func ensureEditablePack() -> NKCustomVoicePackManifest {
        if let existing = activePack { return existing }
        return audioManager.createNewPack(name: "我的自訂語音包")
    }

    private func toggleMicRecording(for slot: NKVoiceSlot) {
        if isRecordingMic {
            recorder?.stop()
            let rawURL = recorder?.url
            recorder = nil
            isRecordingMic = false
            if let rawURL {
                Task { await finalizeClip(sourceURL: rawURL, for: slot) }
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

    private func importExternalAudioClip(from securityURL: URL, for slot: NKVoiceSlot) async {
        let accessed = securityURL.startAccessingSecurityScopedResource()
        defer { if accessed { securityURL.stopAccessingSecurityScopedResource() } }
        await finalizeClip(sourceURL: securityURL, for: slot)
    }

    private func finalizeClip(sourceURL: URL, for slot: NKVoiceSlot) async {
        var pack = ensureEditablePack()
        let outFileName = "slot_\(slot.id).wav"
        let dstURL = audioManager.folderURL(for: pack.id).appendingPathComponent(outFileName)
        isNormalizingAudio = true
        defer { isNormalizingAudio = false }

        do {
            try await LoudnessNormalizer.trimAndNormalizeAsync(sourceURL: sourceURL, destinationWavURL: dstURL)
            pack.slotFiles[slot.id] = outFileName
            audioManager.saveManifest(pack)
            statusBanner = theme.tr(
                "已儲存「\(slot.title)」並完成 -16 LUFS 響度平衡",
                "Saved \"\(slot.title)\" (-16 LUFS normalized)",
                "「\(slot.title)」を保存しました (-16 LUFS 調整済)"
            )
        } catch {
            statusBanner = theme.tr(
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
