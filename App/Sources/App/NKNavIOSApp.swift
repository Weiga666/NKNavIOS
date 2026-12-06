import SwiftUI
import SwiftData
import UIKit
import UniformTypeIdentifiers
import NKMapCoreSwift

/// Single root dependency graph wired at `init()` time (`ARCH-01` Fix: guarantees cold-start `onOpenURL` deep links
/// immediately have live `audioManager`, `tripRecorder`, and local SwiftData `ModelContainer` without `.task` race).
@MainActor
public final class NKAppDependencies {
    public let modelContainer: ModelContainer
    public let mapManager: MapDataManager
    public let themeManager: ThemeManager
    public let audioManager: AudioPromptManager
    public let trackStore: TripTrackStoreActor
    public let tripRecorder: TripRecorder
    public let backupManager: BackupManager
    public let navSession: NavSessionController

    public init(inMemoryPreview: Bool = false) {
        let container: ModelContainer
        if inMemoryPreview {
            container = NKNavDataContainerFactory.makePreviewContainer()
        } else if let diskContainer = try? NKNavDataContainerFactory.makeContainer(inMemory: false) {
            container = diskContainer
        } else {
            container = (try? NKNavDataContainerFactory.makeContainer(inMemory: true))
                ?? NKNavDataContainerFactory.makePreviewContainer()
        }

        let map = MapDataManager()
        let theme = ThemeManager()
        let audio = AudioPromptManager()
        let tracks = TripTrackStoreActor()
        let recorder = TripRecorder(modelContainer: container, trackStore: tracks)
        let backup = BackupManager(modelContainer: container, trackStore: tracks)
        let routing: any NKMapRoutingClient = inMemoryPreview ? NKPreviewMapRoutingClient() : NKMapEngine.shared
        let telemetry: any NKTelemetryProviding = inMemoryPreview ? NKPreviewTelemetryService() : SensorFusionService()

        let nav = NavSessionController(
            routingClient: routing,
            sensorFusion: telemetry,
            themeManager: theme,
            audioManager: audio,
            tripRecorder: recorder
        )

        self.modelContainer = container
        self.mapManager = map
        self.themeManager = theme
        self.audioManager = audio
        self.trackStore = tracks
        self.tripRecorder = recorder
        self.backupManager = backup
        self.navSession = nav
    }
}

/// Bug #9 Fix: UIApplicationDelegate hook ensuring Dynamic Island & Lock Screen Live Activities
/// are immediately dismissed when the user swipes the app closed (`applicationWillTerminate`)
/// or purged on cold launch after an abrupt OS Jetsam termination.
@MainActor
public final class NKNavAppDelegate: NSObject, UIApplicationDelegate {
    public func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        NavLiveActivityController.shared.end()
        return true
    }

    public func applicationWillTerminate(_ application: UIApplication) {
        NavLiveActivityController.shared.endSynchronouslyForTermination()
    }
}

@main
public struct NKNavIOSApp: App {
    @UIApplicationDelegateAdaptor(NKNavAppDelegate.self) private var appDelegate
    @State private var dependencies: NKAppDependencies

    public init() {
        NKMapTileURLProtocol.registerProtocol()
        _dependencies = State(initialValue: NKAppDependencies(inMemoryPreview: false))
    }

    public var body: some Scene {
        WindowGroup {
            RootNavigationShellView(
                modelContainer: dependencies.modelContainer,
                mapManager: dependencies.mapManager,
                theme: dependencies.themeManager,
                audio: dependencies.audioManager,
                backup: dependencies.backupManager,
                recorder: dependencies.tripRecorder,
                nav: dependencies.navSession
            )
            .environment(dependencies.themeManager)
            .environment(dependencies.audioManager)
            .environment(dependencies.backupManager)
            .environment(dependencies.tripRecorder)
            .environment(dependencies.navSession)
        }
        .modelContainer(dependencies.modelContainer)
    }
}

/// Top-level root view handling first-launch `MAP.zip` onboarding, 120Hz MapLibre + Liquid Glass HUD,
/// incoming `.nvpack` / `.nkbak` / `nknav://` deep links, and Smart Clipboard Google Maps / LINE detection.
public struct RootNavigationShellView: View {
    public let modelContainer: ModelContainer
    public let mapManager: MapDataManager
    public let theme: ThemeManager
    public let audio: AudioPromptManager
    public let backup: BackupManager
    public let recorder: TripRecorder
    public let nav: NavSessionController

    @Environment(\.scenePhase) private var scenePhase

    /// `SWUI-04` Fix: Stable `String`-backed identity instead of per-process randomized `hashValue`.
    private enum ActiveSheet: String, Identifiable {
        case search
        case voiceStudio
        case tripBlackBox
        case cctvNearMe
        case settings

        var id: Self { self }
    }

    @State private var activeSheet: ActiveSheet?
    @State private var isFollowingMapCamera: Bool = true
    @State private var showingOnboardingZipPicker: Bool = false
    @State private var clipboardResolvedLink: NKResolvedSharedDestination?
    @State private var lastCheckedClipboardChangeCount: Int = -1

    public init(
        modelContainer: ModelContainer,
        mapManager: MapDataManager,
        theme: ThemeManager,
        audio: AudioPromptManager,
        backup: BackupManager,
        recorder: TripRecorder,
        nav: NavSessionController
    ) {
        self.modelContainer = modelContainer
        self.mapManager = mapManager
        self.theme = theme
        self.audio = audio
        self.backup = backup
        self.recorder = recorder
        self.nav = nav
    }

    public var body: some View {
        ZStack {
            switch mapManager.state {
            case .ready:
                mainMapAndHUD
            default:
                mapOnboardingView
            }

            if let sharedDest = clipboardResolvedLink {
                ClipboardDestinationBanner(
                    destination: sharedDest,
                    vehicleDisplayName: nav.preferences.vehicle.displayName,
                    theme: theme,
                    onStartNavigation: {
                        let target = sharedDest
                        clipboardResolvedLink = nil
                        Task { await nav.startNavigation(to: target.coordinate, title: target.title) }
                    },
                    onDismiss: {
                        clipboardResolvedLink = nil
                    }
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .task {
            await mapManager.checkAndMountExistingMap()
            if case .ready = mapManager.state {
                nav.startBrowseLocationUpdates()
            }
        }
        .onChange(of: mapManager.state) { _, newState in
            if case .ready = newState {
                nav.startBrowseLocationUpdates()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                checkClipboardForSharedMapLink()
            }
        }
        .onOpenURL { url in
            handleIncomingURL(url)
        }
        .sheet(item: $activeSheet) { sheet in
            Group {
                switch sheet {
                case .search:
                    DualSearchSheetView(nav: nav, theme: theme, backup: backup)
                case .voiceStudio:
                    VoicePackStudioView(audioManager: audio, theme: theme)
                case .tripBlackBox:
                    TripHistoryView(recorder: recorder, theme: theme)
                case .cctvNearMe:
                    CctvPlayerSheet(centerCoordinate: nav.currentCoordinate)
                case .settings:
                    SettingsAndThemeSheetView(theme: theme, mapManager: mapManager, backup: backup)
                }
            }
            .modelContainer(modelContainer)
        }
    }

    private var mainMapAndHUD: some View {
        ZStack {
            NKMapLibreView(
                userCoordinate: nav.currentCoordinate,
                userHeading: nav.currentHeading,
                speedKmh: nav.currentSpeedKmh,
                isSceneActive: scenePhase == .active,
                isFollowingUser: $isFollowingMapCamera,
                autoRecenterAfterPan: theme.autoRecenterMapAfterPan,
                activeRouteID: nav.activeRoute?.id,
                activeRouteCoordinates: nav.activeRoute?.coordinates ?? [],
                approachingCameras: nav.approachingCameras,
                theme: theme,
                onLongPressCoordinate: { coord in
                    Task {
                        isFollowingMapCamera = true
                        await nav.startNavigation(
                            to: coord,
                            title: String(format: "自選座標 (%.4f, %.4f)", coord.latitude, coord.longitude)
                        )
                    }
                }
            )

            NavigationHUDView(
                nav: nav,
                theme: theme,
                isFollowingMapCamera: $isFollowingMapCamera,
                onOpenSearch: { activeSheet = .search },
                onOpenVoiceStudio: { activeSheet = .voiceStudio },
                onOpenTripBlackBox: { activeSheet = .tripBlackBox },
                onOpenCctvNearMe: { activeSheet = .cctvNearMe },
                onOpenSettings: { activeSheet = .settings }
            )
        }
    }

    private var mapOnboardingView: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: "#080E1A"), Color(hex: "#111F36")],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 22) {
                Image(systemName: "location.north.circle.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(theme.routeGlowColor)

                Text("NKNav 台灣三車種導航")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)

                Text("原生 C++20 零轉檔直讀 MAP 圖資引擎\n支援汽車・大型重機・白牌機車路權與 Liquid Glass 介面")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.75))

                switch mapManager.state {
                case .extracting(let progress, let entry):
                    VStack(spacing: 8) {
                        ProgressView(value: progress)
                            .tint(theme.routeGlowColor)
                        Text("正在解壓並精簡圖資 (\(Int(progress * 100))%)：\(entry)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 32)

                case .mounting:
                    ProgressView("正在以 mmap 零拷貝掛載全台 151 萬路段與 668 萬門牌...")
                        .tint(theme.routeGlowColor)
                        .foregroundStyle(.white)

                case .failed(let msg):
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 24)

                case .notInstalled, .ready:
                    EmptyView()
                }

                VStack(spacing: 12) {
                    Button {
                        showingOnboardingZipPicker = true
                    } label: {
                        Label("從 iPhone「檔案」選擇 MAP.zip 匯入", systemImage: "doc.zipper")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(theme.routeGlowColor, in: RoundedRectangle(cornerRadius: 18))
                            .foregroundStyle(.black)
                    }

                    Button {
                        Task { await mapManager.checkAndMountExistingMap() }
                    } label: {
                        Label("已透過 USB Finder 拖入 MAP 資料夾？點此掛載", systemImage: "cable.connector")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 18))
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 28)
            }
        }
        .fileImporter(
            isPresented: $showingOnboardingZipPicker,
            allowedContentTypes: [.zip, .archive, .data, .content, .item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                Task { await mapManager.importMapZip(from: url) }
            }
        }
    }

    // MARK: - Deep Links & Smart Clipboard

    private func handleIncomingURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "nvpack" {
            Task {
                try? await audio.importVoicePack(from: url)
                activeSheet = .voiceStudio
            }
            return
        }
        if ext == "nkbak" {
            Task {
                try? await backup.restoreBackupArchive(from: url)
                audio.reloadInstalledPacks()
                await recorder.refreshTrips()
                activeSheet = .settings
            }
            return
        }
        if url.scheme?.lowercased() == "nknav" {
            Task {
                if let resolved = await GoogleMapsLinkParser.resolveSharedInput(url.absoluteString) {
                    await nav.startNavigation(to: resolved.coordinate, title: resolved.title)
                }
            }
        }
    }

    /// DEF-11b + Bug #7 Fix: Evaluates `UIPasteboard.general.detectedPatterns` inside a `nonisolated` async helper
    /// (returning only `Bool` across the `@MainActor` boundary — 100% Swift 6 Sendable-safe & crash-free on resume!).
    nonisolated private static func pasteboardHasProbableWebURL() async -> Bool {
        let targetPatterns: Set<PartialKeyPath<UIPasteboard.DetectedValues>> = [\.probableWebURL]
        guard let patterns = try? await UIPasteboard.general.detectedPatterns(for: targetPatterns) else {
            return false
        }
        return patterns.contains(\.probableWebURL)
    }

    private func checkClipboardForSharedMapLink() {
        guard theme.autoDetectClipboardLinks,
              case .ready = mapManager.state else {
            return
        }
        let pb = UIPasteboard.general
        guard pb.changeCount != lastCheckedClipboardChangeCount else { return }
        lastCheckedClipboardChangeCount = pb.changeCount

        Task { @MainActor in
            guard await Self.pasteboardHasProbableWebURL(),
                  let str = UIPasteboard.general.string,
                  GoogleMapsLinkParser.containsGoogleMapsLink(str),
                  let resolved = await GoogleMapsLinkParser.resolveSharedInput(str) else {
                return
            }
            withAnimation(.spring()) {
                clipboardResolvedLink = resolved
            }
        }
    }
}

private struct ClipboardDestinationBanner: View {
    let destination: NKResolvedSharedDestination
    let vehicleDisplayName: String
    let theme: ThemeManager
    let onStartNavigation: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack {
            HStack(spacing: 12) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.title2)
                    .foregroundStyle(theme.routeGlowColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("偵測到複製的地圖地點：\(destination.title)")
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Text("依 \(vehicleDisplayName) 路權直接導航？")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("導航", action: onStartNavigation)
                    .font(.caption.bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(theme.routeGlowColor, in: Capsule())
                    .foregroundStyle(.black)

                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .nkLiquidGlass(theme, cornerRadius: 22, prominent: true)
            .padding(.horizontal, 16)
            .padding(.top, 56)
            Spacer()
        }
    }
}

#Preview("Onboarding Shell") {
    let deps = NKAppDependencies(inMemoryPreview: true)
    RootNavigationShellView(
        modelContainer: deps.modelContainer,
        mapManager: deps.mapManager,
        theme: deps.themeManager,
        audio: deps.audioManager,
        backup: deps.backupManager,
        recorder: deps.tripRecorder,
        nav: deps.navSession
    )
    .modelContainer(deps.modelContainer)
}
