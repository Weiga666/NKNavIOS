import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import NKMapCoreSwift

/// Unified Settings, Liquid Glass 3D Color Palette Customizer, `MAP.zip` Importer, and `.nkbak` Backup Center.
public struct SettingsAndThemeSheetView: View {
    @Bindable public var theme: ThemeManager
    public let mapManager: MapDataManager
    public let backup: BackupManager
    @Environment(\.dismiss) private var dismiss

    @State private var showingMapZipImporter: Bool = false
    @State private var showingBackupRestoreImporter: Bool = false
    @State private var exportedBackupURL: URL?

    public init(theme: ThemeManager, mapManager: MapDataManager, backup: BackupManager) {
        self.theme = theme
        self.mapManager = mapManager
        self.backup = backup
    }

    public var body: some View {
        NavigationStack {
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

                Section("原生直讀圖資管理 (Documents/MAP)") {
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
                        Text("尚未安裝圖資，請匯入 MAP.zip 或由 Finder 檔案共享拖入 MAP 資料夾。")
                            .font(.caption).foregroundStyle(.secondary)
                    case .failed(let err):
                        Text(err).font(.caption).foregroundStyle(.red)
                    }

                    Button {
                        showingMapZipImporter = true
                    } label: {
                        Label("從「檔案」選擇 MAP.zip 更新／匯入", systemImage: "doc.zipper")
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
            .navigationTitle("主題、圖資與備份中心")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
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
                    Task { try? await backup.restoreBackupArchive(from: url) }
                }
            }
        }
    }
}

#Preview("Settings & Liquid Glass Theme") {
    let deps = NKAppDependencies(inMemoryPreview: true)
    SettingsAndThemeSheetView(
        theme: deps.themeManager,
        mapManager: deps.mapManager,
        backup: deps.backupManager
    )
    .modelContainer(deps.modelContainer)
}
