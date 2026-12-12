import Foundation
import CoreLocation
import UIKit
import SwiftData
import NKMapCoreSwift

public enum NKNavigationDriveMode: String, Sendable, Equatable {
    case idle = "瀏覽地圖"
    case cruiseRadar = "純巡航測速"
    case routePreview = "路線預覽"
    case activeNavigation = "導航中"
}

/// Req #50 (v1.0.24): Intermediate stop along an active multi-leg navigation route.
public struct NKRouteWaypoint: Identifiable, Sendable, Equatable, Codable {
    public let id: UUID
    public let name: String
    public let address: String
    public let latitude: Double
    public let longitude: Double

    public var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    public init(
        id: UUID = UUID(),
        name: String,
        address: String = "",
        coordinate: CLLocationCoordinate2D
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.latitude = coordinate.latitude
        self.longitude = coordinate.longitude
    }
}

/// Central navigation & cruise-mode state machine coordinating `NKMapRoutingClient`, `NKTelemetryProviding`,
/// `AudioPromptManager`, `TripRecorder`, `ThemeManager`, and `NavLiveActivityController`.
///
/// Stage 4 + Stage 5 Hardening:
/// - DEF-04 Fix: Live along-track polyline projection dynamically updates `remainingDistanceMeters` & `remainingDurationSeconds`.
/// - DEF-06 Fix: Exact Point-to-Segment perpendicular distance + 3-sample hysteresis + 6s cooldown + `isRerouting` lock.
/// - DEF-08 Fix: 15-second cooldown on overspeed voice warning.
/// - DEF-12a Fix: Manages `UIApplication.shared.isIdleTimerDisabled` so screen never auto-locks mid-ride.
/// - ARCH-01 Fix: Constructor dependency injection + `NKMapRoutingClient` / `NKTelemetryProviding` seams (zero cold-start `nil` weak wiring!).
/// - SWUI-01 Fix: Decodes 800x480 junction PNG (`activeJunctionImage: UIImage?`) ONCE per ramp instead of 10x/sec inside SwiftUI `body`!
public struct NKVoiceEngineDebugSnapshot: Sendable {
    public let stateLabel: String
    public let activeStepIndex: Int
    public let totalEffectiveSteps: Int
    public let smoothedSpeedKmh: Double
    public let dCloseMeters: Double
    public let dPreMeters: Double
    public let dPreviewMeters: Double
    public let snappedLinkID: UInt32?
    public let roadName: String
    public let laneLabel: String
    public let isElevated: Bool
    public let speedLimitKmh: Int
    public let lastVoiceSummary: String
}

public enum NKDeveloperVoiceTestKind: String, Sendable {
    case p3Preview = "P3 預告"
    case p2PreManeuver = "P2 動作前"
    case s10Preempt = "S10 P2 搶斷 P3"
    case p1Arrival = "P1 抵達右側"
    case sectionSpeed = "區間測速起點"
}

@MainActor
@Observable
public final class NavSessionController {
    // Default to always-on Cruise Radar protection on app launch!
    public private(set) var driveMode: NKNavigationDriveMode = .cruiseRadar
    public var preferences = NKRoutePreferences()

    // Live Telemetry & Map-Matched Road State
    public private(set) var currentCoordinate = CLLocationCoordinate2D(latitude: 25.033964, longitude: 121.564468)
    public private(set) var currentHeading: Double = 0.0
    public private(set) var currentSpeedKmh: Double = 0.0
    public private(set) var currentRoadName: String = "信義路五段"
    public private(set) var currentLaneLabel: String = ""
    public private(set) var currentNearbyDoorplate: String = ""
    public private(set) var currentRouteNumber: String = ""
    public private(set) var currentRouteDirection: String = ""
    public private(set) var currentRouteMileageKm: Double? = nil
    // v1.0.22 Integrated MAP datasets live telemetry
    public private(set) var currentAdminDistrict: String = ""
    public private(set) var currentHeightLimitMeters: Float = 0.0
    public private(set) var openShoulderActive: Bool = false
    public private(set) var openShoulderSpeedKmh: Int = 0
    public private(set) var openShoulderHours: String = ""
    public private(set) var roadkillHazardAhead: Bool = false
    public private(set) var roadkillDistanceMeters: Double = 0.0
    public private(set) var nextHighwayFacilityName: String = ""
    public private(set) var nextHighwayFacilityDistMeters: Double = 0.0
    public private(set) var currentSpeedLimitKmh: Int = 50
    public private(set) var isOnElevatedRoad: Bool = false
    public private(set) var isInTunnel: Bool = false
    public private(set) var showParallelLayerSwitchButton: Bool = false
    public private(set) var isDeadReckoningInTunnel: Bool = false
    /// Item #5 Refinement: Available nearby parallel lanes/layers for the bottom road-strip switcher.
    public private(set) var availableParallelRoadOptions: [NKParallelRoadOption] = []

    // Bug #17 Fix: Anti-jitter map-matching hysteresis & unconnected parallel-road debounce state
    private var lastSnappedLinkID: UInt32?
    private var lastCommittedSnap: NKRoadSnapInfo?
    private var pendingSwitchLinkID: UInt32?
    private var pendingSwitchCount: Int = 0
    private var lastReliableTravelHeadingDeg: Double?
    private var rawGPSCoordinate = CLLocationCoordinate2D(latitude: 25.033964, longitude: 121.564468)
    /// Bug #21 Fix: Independent last real hardware GPS sample (never overwritten by simulation!)
    private var lastRealHardwareSample: NKFusedTelemetrySample?
    private var lastParallelOptionsRefreshTimestamp: TimeInterval = 0
    private var lastParallelOptionsLinkID: UInt32?
    // Req #15: Throttle nearby doorplate updates to at most once per 1.0 second
    private var lastDoorplateUpdateTimestamp: TimeInterval = 0
    // Bug #30 & Req #16: Track foreground scene state for idle timer vs performance profile
    private var isAppForegroundActive: Bool = true

    // Active Route & Turn-by-Turn Guidance
    public private(set) var destinationName: String = ""
    public private(set) var destinationCoordinate: CLLocationCoordinate2D?
    /// Req #50 (v1.0.24): Active ordered intermediate stops (`中途點`) visited before final destination.
    public private(set) var waypoints: [NKRouteWaypoint] = []
    public private(set) var activeRoute: NKCalculatedRoute?
    // Req #31 (v1.0.19): Google Maps-style Route Preview state
    public private(set) var previewRoutes: [NKCalculatedRoute] = []
    public private(set) var selectedPreviewRouteID: UUID?
    public private(set) var previewDestinationAddress: String = ""
    public private(set) var previewFocusCoordinate: CLLocationCoordinate2D?
    public private(set) var previewFitBoundsTrigger: Int = 0
    public private(set) var isRecalculatingPreview: Bool = false
    public private(set) var currentStepIndex: Int = 0
    public private(set) var activePolylineSegmentIndex: Int = 0
    public private(set) var activePolylineSegmentFraction: Double = 0.0
    private var activeRouteLinkIndex: Int = 0
    public private(set) var distanceToNextManeuverMeters: Double = 0.0
    public private(set) var remainingDistanceMeters: Double = 0.0
    public private(set) var remainingDurationSeconds: Double = 0.0
    /// Pre-decoded once per ramp (`SWUI-01` Fix: avoids decoding 800x480 PNG inside SwiftUI `body` at 10Hz).
    public private(set) var activeJunctionImage: UIImage?
    public private(set) var approachingCameras: [NKSpeedCameraAlert] = []
    public private(set) var activeSectionSpeedZone: NKSectionSpeedZoneState?
    public private(set) var destinationEtaWeather: NKDestinationWeatherSummary?

    private var loadedJunctionImageName: String?
    private var dismissedJunctionImageName: String?
    private var cumulativeRemainingMeters: [Double] = []
    // Req #18 + Bug #43/#44: Section speed zone tracking
    private var pendingSectionStartCam: NKSpeedCameraAlert?
    private var sectionStartTimestamp: TimeInterval = 0
    private var sectionTraveledMeters: Double = 0
    private var sectionLastCoord: CLLocationCoordinate2D?
    private var sawSectionEndGateAhead: Bool = false
    private var announcedSectionEndApproaching: Bool = false
    // Req #53 (v1.0.24): Section speed overspeed recovery target speed cadence state
    private var lastSectionOverspeedVoiceTimestamp: TimeInterval = 0
    private var lastSectionTargetSpeedKmh: Int?

    // Off-route debounce & reroute guard (DEF-06)
    private var consecutiveOffRouteSamples: Int = 0
    private var isRerouting: Bool = false
    private var lastRerouteTimestamp: TimeInterval = 0

    // Simulation Mode (realistic 1x / 2x arc-length speed)
    public private(set) var isSimulating: Bool = false
    public var simulationSpeedMultiplier: Double = 1.0
    private var simTask: Task<Void, Never>?
    private var simDistanceAlongRouteMeters: Double = 0.0
    private var simTotalPolylineLengthMeters: Double = 0.0
    /// Bug #55 Fix: Deterministic simulated clock so section-speed average matches simulated cruise speed!
    private var simClockTimestamp: TimeInterval = 0.0

    // Developer Debug Mode (Long-press Settings to toggle; virtual origin & mock driving)
    public private(set) var isDeveloperDebugMode: Bool = false
    public var isPickingDebugOriginOnMap: Bool = false
    public private(set) var developerVirtualOriginCoordinate: CLLocationCoordinate2D?
    public private(set) var developerVirtualOriginLabel: String = ""
    public var developerMockHeadingDeg: Double = 0.0
    public var developerMockSpeedKmh: Double = 0.0
    public private(set) var isDeveloperAutoDriving: Bool = false
    public private(set) var lastVoiceDebugSummary: String = "尚未播報"
    private var developerDebugTask: Task<Void, Never>?
    private var developerClockTimestamp: TimeInterval = 0.0

    // Dedup, Cooldown & Spec-Compliant Voice Guidance State Machine (`NavVoiceGuidanceEngine`)
    private static let savedVehicleDefaultsKey = "nknav.prefs.selectedVehicle"
    private var voiceGuidanceEngine = NavVoiceGuidanceEngine()
    private var lastSpokenRouteStepIndex: Int?
    /// Item #5 Spec Compliance: Monotonic set of already-announced camera IDs (mapped to pole coordinate so
    /// each enforcement camera is spoken STRICTLY ONCE; only pruned after traveling > 500m past it).
    private var announcedCameraCoords: [Int32: CLLocationCoordinate2D] = [:]
    private var activeAnnouncedCamera: NKSpeedCameraAlert?
    private var lastCameraPassedChimeTimestamp: TimeInterval = 0
    private var lastOverspeedVoiceTimestamp: TimeInterval = 0
    private var previousSample: NKFusedTelemetrySample?

    // Constructor-injected collaborators (`ARCH-01` Fix)
    public let routingClient: any NKMapRoutingClient
    private let sensorFusion: any NKTelemetryProviding
    private let themeManager: ThemeManager
    private let audioManager: AudioPromptManager
    private let tripRecorder: TripRecorder
    public let liveClient: ServerlessLiveClient

    public init(
        routingClient: any NKMapRoutingClient = NKMapEngine.shared,
        sensorFusion: any NKTelemetryProviding,
        themeManager: ThemeManager,
        audioManager: AudioPromptManager,
        tripRecorder: TripRecorder,
        liveClient: ServerlessLiveClient = ServerlessLiveClient()
    ) {
        self.routingClient = routingClient
        self.sensorFusion = sensorFusion
        self.themeManager = themeManager
        self.audioManager = audioManager
        self.tripRecorder = tripRecorder
        self.liveClient = liveClient

        // Bug #37 Fix: Restore persisted vehicle mode across launches
        if let savedNum = UserDefaults.standard.object(forKey: Self.savedVehicleDefaultsKey) as? NSNumber,
           let savedMode = NKVehicleMode(rawValue: savedNum.uint8Value) {
            self.preferences.vehicle = savedMode
            if savedMode == .scooter {
                self.preferences.avoidNarrowAlleys = false
            }
        }

        self.sensorFusion.onTelemetryUpdate = { [weak self] sample in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastRealHardwareSample = sample
                // Bug #21 + Developer Debug Fix: Never let hardware GPS fight an active route simulation or virtual origin!
                guard !self.isSimulating && !self.isDeveloperDebugMode else { return }
                await self.processTelemetrySample(sample)
            }
        }
        refreshIdleTimerAndPerformanceMode()
    }

    public func setSceneActive(_ active: Bool) {
        isAppForegroundActive = active
        refreshIdleTimerAndPerformanceMode()
    }

    /// Bug #30 & Req #16 Fix: Keeps screen awake during active navigation/moving/simulation OR when foreground
    /// under `一般模式` / `高幀率模式`, while allowing stationary sleep under `省電模式`.
    public func refreshIdleTimerAndPerformanceMode() {
        sensorFusion.setPerformanceMode(themeManager.performanceMode)
        let isActivelyMovingOrNavigating = (driveMode == .activeNavigation) ||
            isSimulating || isDeveloperAutoDriving || currentSpeedKmh >= 5.0
        let keepAwake = isAppForegroundActive &&
            (isActivelyMovingOrNavigating || themeManager.performanceMode.keepsScreenAwakeWhileIdleBrowsing)
        UIApplication.shared.isIdleTimerDisabled = keepAwake
    }

    public static func makePreviewController(modelContainer: ModelContainer) -> NavSessionController {
        let theme = ThemeManager()
        let audio = AudioPromptManager()
        let recorder = TripRecorder(modelContainer: modelContainer)
        return NavSessionController(
            routingClient: NKPreviewMapRoutingClient(),
            sensorFusion: NKPreviewTelemetryService(),
            themeManager: theme,
            audioManager: audio,
            tripRecorder: recorder
        )
    }

    public func setVehicleMode(_ mode: NKVehicleMode) {
        preferences.vehicle = mode
        if mode == .scooter { preferences.avoidNarrowAlleys = false }
        UserDefaults.standard.set(Int(mode.rawValue), forKey: Self.savedVehicleDefaultsKey)
        themeManager.onVehicleModeChanged(mode)
        if driveMode == .activeNavigation, let dest = destinationCoordinate {
            Task { await startNavigation(to: dest, title: destinationName) }
        } else if driveMode == .routePreview {
            Task { await recalculatePreviewRoutes() }
        }
    }

    // MARK: - Google Maps-Style Route Preview Mode (Req #31)

    /// Alternative preview routes (all computed preview routes other than the currently selected one).
    public var alternativePreviewRoutePolylines: [[CLLocationCoordinate2D]] {
        guard driveMode == .routePreview else { return [] }
        return previewRoutes
            .filter { $0.id != selectedPreviewRouteID }
            .map(\.coordinates)
    }

    public func enterRoutePreview(
        destination: CLLocationCoordinate2D,
        title: String,
        address: String = "",
        routes: [NKCalculatedRoute] = [],
        selectedRouteID: UUID? = nil,
        weather: NKDestinationWeatherSummary? = nil
    ) {
        stopSimulation(restoreRealLocation: false, playEndPrompt: false)
        audioManager.stopAllPlayback()
        driveMode = .routePreview
        destinationCoordinate = destination
        destinationName = title
        previewDestinationAddress = address
        destinationEtaWeather = weather
        previewFocusCoordinate = nil
        previewRoutes = routes
        if let chosen = routes.first(where: { $0.id == selectedRouteID }) ?? routes.first {
            selectedPreviewRouteID = chosen.id
            activeRoute = chosen
            remainingDistanceMeters = chosen.totalDistanceMeters
            remainingDurationSeconds = chosen.expectedTravelTimeSeconds
        } else {
            selectedPreviewRouteID = nil
            activeRoute = nil
        }
        previewFitBoundsTrigger &+= 1
        refreshIdleTimerAndPerformanceMode()

        if routes.isEmpty {
            Task { await recalculatePreviewRoutes() }
        } else if weather == nil {
            let etaSec = activeRoute?.expectedTravelTimeSeconds ?? 900
            Task {
                let etaDate = Date().addingTimeInterval(etaSec)
                if let w = await liveClient.fetchEtaWeather(at: destination, arrivalTime: etaDate),
                   driveMode == .routePreview {
                    destinationEtaWeather = w
                }
            }
        }
    }

    public func selectPreviewRoute(_ routeID: UUID) {
        guard driveMode == .routePreview,
              let chosen = previewRoutes.first(where: { $0.id == routeID }) else { return }
        selectedPreviewRouteID = chosen.id
        activeRoute = chosen
        remainingDistanceMeters = chosen.totalDistanceMeters
        remainingDurationSeconds = chosen.expectedTravelTimeSeconds
        previewFocusCoordinate = nil
    }

    public func focusPreviewStep(_ coordinate: CLLocationCoordinate2D) {
        guard driveMode == .routePreview else { return }
        previewFocusCoordinate = coordinate
    }

    public func fitEntirePreviewRoute() {
        guard driveMode == .routePreview else { return }
        previewFocusCoordinate = nil
        previewFitBoundsTrigger &+= 1
    }

    public func recalculatePreviewRoutes() async {
        guard driveMode == .routePreview, let dest = destinationCoordinate else { return }
        isRecalculatingPreview = true
        defer { isRecalculatingPreview = false }

        let hdgHint: Double? = (currentSpeedKmh >= 4.0 || isDeveloperDebugMode) ? currentHeading : nil
        var startPrefs = preferences
        if startPrefs.startLayer == .automatic, let snap = lastCommittedSnap {
            if snap.isElevated {
                startPrefs.startLayer = .elevatedOnly
            } else if snap.laneLabel == "快車道" {
                startPrefs.startLayer = .fastLaneOnly
            }
        }

        var variants: [(String, NKRoutePreferences)] = [
            ("推薦路線", startPrefs)
        ]
        var fewerLights = startPrefs
        fewerLights.fewerTrafficLights = !startPrefs.fewerTrafficLights
        variants.append((fewerLights.fewerTrafficLights ? "少紅綠燈優先" : "標準幹道", fewerLights))
        if startPrefs.vehicle == .car && !startPrefs.avoidTolls {
            var noTolls = startPrefs
            noTolls.avoidTolls = true
            variants.append(("避開收費國道", noTolls))
        }

        var computed: [NKCalculatedRoute] = []
        for (label, pref) in variants {
            if let r = await routingClient.calculateRoute(
                from: currentCoordinate,
                to: dest,
                originHeadingDegrees: hdgHint,
                preferences: pref,
                strategyLabel: label
            ) {
                let isDup = computed.contains { existing in
                    Swift.abs(existing.totalDistanceMeters - r.totalDistanceMeters) < 40.0 &&
                    existing.trafficLightCount == r.trafficLightCount
                }
                if !isDup {
                    computed.append(r)
                }
            }
        }
        guard driveMode == .routePreview else { return }
        previewRoutes = computed
        if let first = computed.first {
            selectedPreviewRouteID = first.id
            activeRoute = first
            remainingDistanceMeters = first.totalDistanceMeters
            remainingDurationSeconds = first.expectedTravelTimeSeconds
        } else {
            selectedPreviewRouteID = nil
            activeRoute = nil
        }
        previewFocusCoordinate = nil
        previewFitBoundsTrigger &+= 1
    }

    public func startNavigationFromPreview() async {
        guard let dest = destinationCoordinate else { return }
        let selected = previewRoutes.first(where: { $0.id == selectedPreviewRouteID }) ?? activeRoute
        let title = destinationName
        previewRoutes = []
        selectedPreviewRouteID = nil
        previewFocusCoordinate = nil
        await startNavigation(to: dest, title: title, precomputedRoute: selected)
    }

    public func startSimulationFromPreview() async {
        await startNavigationFromPreview()
        if driveMode == .activeNavigation {
            startSimulation()
        }
    }

    public func exitRoutePreview() {
        previewRoutes = []
        selectedPreviewRouteID = nil
        previewDestinationAddress = ""
        previewFocusCoordinate = nil
        activeRoute = nil
        destinationCoordinate = nil
        destinationName = ""
        destinationEtaWeather = nil
        driveMode = .cruiseRadar
        refreshIdleTimerAndPerformanceMode()
    }

    // MARK: - Start / Stop Modes

    /// Starts default always-on Cruise Radar location & enforcement protection silently on launch.
    public func startBrowseLocationUpdates() {
        if driveMode != .activeNavigation {
            driveMode = .cruiseRadar
        }
        refreshIdleTimerAndPerformanceMode()
        sensorFusion.start()
        tripRecorder.beginTripIfNeeded(modeLabel: "純巡航測速", vehicle: preferences.vehicle, destinationTitle: nil)
    }

    public func dismissActiveJunctionImage() {
        dismissedJunctionImageName = loadedJunctionImageName
        activeJunctionImage = nil
    }

    public func startCruiseRadarMode() {
        stopSimulation()
        driveMode = .cruiseRadar
        refreshIdleTimerAndPerformanceMode()
        sensorFusion.start()
        tripRecorder.beginTripIfNeeded(modeLabel: "純巡航測速", vehicle: preferences.vehicle, destinationTitle: nil)
    }

    // MARK: - Developer Debug Mode (Long-press Settings to enter / exit & restore real GPS)

    public var voiceEngineDebugSnapshot: NKVoiceEngineDebugSnapshot {
        let v = voiceGuidanceEngine.smoothedSpeedMps
        let stateStr: String
        switch voiceGuidanceEngine.state {
        case .initCheck:    stateStr = "INIT_CHECK"
        case .preview:      stateStr = "PREVIEW"
        case .preManeuver:  stateStr = "PRE_MANEUVER"
        case .waitComplete: stateStr = "WAIT_COMPLETE"
        case .postManeuver: stateStr = "POST_MANEUVER"
        case .arrived:      stateStr = "ARRIVED"
        }
        return NKVoiceEngineDebugSnapshot(
            stateLabel: stateStr,
            activeStepIndex: voiceGuidanceEngine.activeIndex,
            totalEffectiveSteps: voiceGuidanceEngine.steps.count,
            smoothedSpeedKmh: v * 3.6,
            dCloseMeters: NavVoiceGuidanceEngine.dClose(speedMps: v),
            dPreMeters: NavVoiceGuidanceEngine.dPre(speedMps: v),
            dPreviewMeters: NavVoiceGuidanceEngine.dPreview(speedMps: v),
            snappedLinkID: lastSnappedLinkID,
            roadName: currentRoadName,
            laneLabel: currentLaneLabel,
            isElevated: isOnElevatedRoad,
            speedLimitKmh: currentSpeedLimitKmh,
            lastVoiceSummary: lastVoiceDebugSummary
        )
    }

    public func enterDeveloperDebugMode() {
        guard !isDeveloperDebugMode else { return }
        isDeveloperDebugMode = true
        isPickingDebugOriginOnMap = false
        isDeveloperAutoDriving = false
        developerVirtualOriginCoordinate = currentCoordinate
        developerVirtualOriginLabel = currentRoadName.isEmpty ? "目前位置" : currentRoadName
        developerMockHeadingDeg = currentHeading
        developerMockSpeedKmh = 0.0
        developerClockTimestamp = Date().timeIntervalSince1970
        startDeveloperDebugTicker()
        Task { @MainActor [weak self] in
            await self?.injectDeveloperTelemetryTick(dtSeconds: 0.0)
        }
    }

    public func exitDeveloperDebugMode() {
        guard isDeveloperDebugMode else { return }
        stopSimulation(restoreRealLocation: false, playEndPrompt: false)
        isDeveloperAutoDriving = false
        isPickingDebugOriginOnMap = false
        isDeveloperDebugMode = false
        developerDebugTask?.cancel()
        developerDebugTask = nil
        developerVirtualOriginCoordinate = nil
        developerVirtualOriginLabel = ""
        developerMockSpeedKmh = 0.0
        refreshIdleTimerAndPerformanceMode()

        // Clear hysteresis & immediately restore live real hardware GPS location
        resetSnapAndAlertState()
        if let realSample = lastRealHardwareSample {
            rawGPSCoordinate = realSample.coordinate
            currentCoordinate = realSample.coordinate
            currentHeading = realSample.headingDegrees
            currentSpeedKmh = realSample.speedKmh
            Task { @MainActor [weak self] in
                await self?.processTelemetrySample(realSample)
            }
        }
    }

    public func setDeveloperVirtualOrigin(
        _ coordinate: CLLocationCoordinate2D,
        label: String,
        headingDegrees: Double? = nil,
        speedKmh: Double? = nil
    ) async {
        guard CLLocationCoordinate2DIsValid(coordinate) else { return }
        if !isDeveloperDebugMode {
            enterDeveloperDebugMode()
        }
        stopSimulation(restoreRealLocation: false, playEndPrompt: false)
        isPickingDebugOriginOnMap = false
        developerVirtualOriginCoordinate = coordinate
        developerVirtualOriginLabel = label
        if let hdg = headingDegrees {
            developerMockHeadingDeg = fmod(hdg + 360.0, 360.0)
        }
        if let spd = speedKmh {
            developerMockSpeedKmh = max(0.0, min(140.0, spd))
        }
        developerClockTimestamp = Date().timeIntervalSince1970
        resetSnapAndAlertState()
        currentCoordinate = coordinate
        rawGPSCoordinate = coordinate
        currentHeading = developerMockHeadingDeg
        currentSpeedKmh = developerMockSpeedKmh
        await injectDeveloperTelemetryTick(dtSeconds: 0.0)
    }

    public func applyDeveloperMockKinematics(headingDegrees: Double, speedKmh: Double) {
        developerMockHeadingDeg = fmod(headingDegrees + 360.0, 360.0)
        developerMockSpeedKmh = max(0.0, min(140.0, speedKmh))
        guard isDeveloperDebugMode, !isSimulating else { return }
        Task { @MainActor [weak self] in
            await self?.injectDeveloperTelemetryTick(dtSeconds: 0.0)
        }
    }

    public func setDeveloperAutoDriving(_ enabled: Bool) {
        guard isDeveloperDebugMode else { return }
        isDeveloperAutoDriving = enabled
        if enabled && developerMockSpeedKmh < 10.0 {
            developerMockSpeedKmh = 50.0
        }
        refreshIdleTimerAndPerformanceMode()
        startDeveloperDebugTicker()
    }

    public func triggerDeveloperVoiceTest(_ kind: NKDeveloperVoiceTestKind) {
        switch kind {
        case .p3Preview:
            let tokens: [NKVoiceToken] = [
                NKVoiceToken(slotID: 300500, text: "前方 500 公尺", pauseAfter: true),
                NKVoiceToken(slotID: 800202, text: "請行駛左側兩車道", pauseAfter: true),
                NKVoiceToken(slotID: 800111, text: "在紅綠燈", pauseAfter: false),
                NKVoiceToken(slotID: 900002, text: "左轉", pauseAfter: false)
            ]
            lastVoiceDebugSummary = "[P3] 前方 500 公尺，請行駛左側兩車道，在紅綠燈左轉"
            audioManager.enqueueNavigationTokens(tokens, priority: .p3Preview)
        case .p2PreManeuver:
            let tokens: [NKVoiceToken] = [
                NKVoiceToken(slotID: 800111, text: "在紅綠燈", pauseAfter: false),
                NKVoiceToken(slotID: 900001, text: "右轉", pauseAfter: true),
                NKVoiceToken(slotID: 800116, text: "然後", pauseAfter: true),
                NKVoiceToken(slotID: 800115, text: "前方", pauseAfter: false),
                NKVoiceToken(slotID: 500503, text: "進入快速道路", pauseAfter: false)
            ]
            lastVoiceDebugSummary = "[P2] 在紅綠燈右轉，然後，前方進入快速道路"
            audioManager.enqueueNavigationTokens(tokens, priority: .p2PreManeuver)
        case .s10Preempt:
            let p3Tokens: [NKVoiceToken] = [
                NKVoiceToken(slotID: 300400, text: "前方 400 公尺", pauseAfter: true),
                NKVoiceToken(slotID: 400100, text: "請行駛右側車道", pauseAfter: true),
                NKVoiceToken(slotID: 800111, text: "在紅綠燈", pauseAfter: false),
                NKVoiceToken(slotID: 900001, text: "右轉", pauseAfter: false)
            ]
            audioManager.enqueueNavigationTokens(p3Tokens, priority: .p3Preview)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                guard let self else { return }
                let p2Tokens: [NKVoiceToken] = [
                    NKVoiceToken(slotID: 400100, text: "請行駛右側車道", pauseAfter: true),
                    NKVoiceToken(slotID: 800111, text: "在紅綠燈", pauseAfter: false),
                    NKVoiceToken(slotID: 900001, text: "右轉", pauseAfter: false)
                ]
                self.lastVoiceDebugSummary = "[S10 P2 搶斷 P3] 請行駛右側車道，在紅綠燈右轉"
                self.audioManager.enqueueNavigationTokens(p2Tokens, priority: .p2PreManeuver)
            }
        case .p1Arrival:
            let tokens = NavVoiceGuidanceEngine.buildArrivalAnnouncement(side: .right)
            lastVoiceDebugSummary = "[P1] 已抵達目的地，位於您的右側"
            audioManager.enqueueNavigationTokens(tokens, priority: .p1Arrival)
        case .sectionSpeed:
            let tokens: [NKVoiceToken] = [
                NKVoiceToken(slotID: 800401, text: "進入區間測速", pauseAfter: true),
                NKVoiceToken(slotID: 700060, text: "限速 60 公里", pauseAfter: false)
            ]
            lastVoiceDebugSummary = "[安全 P2] 進入區間測速，限速 60 公里"
            audioManager.enqueueSafetyTokens(tokens, priority: .p2PreManeuver)
        }
    }

    private func resetSnapAndAlertState() {
        lastSnappedLinkID = nil
        lastCommittedSnap = nil
        pendingSwitchLinkID = nil
        pendingSwitchCount = 0
        lastReliableTravelHeadingDeg = nil
        lastDoorplateUpdateTimestamp = 0
        announcedCameraCoords.removeAll()
        activeAnnouncedCamera = nil
        activeSectionSpeedZone = nil
        pendingSectionStartCam = nil
        sectionStartTimestamp = 0
        sectionTraveledMeters = 0
        sectionLastCoord = nil
        sawSectionEndGateAhead = false
        announcedSectionEndApproaching = false
    }

    private func startDeveloperDebugTicker() {
        developerDebugTask?.cancel()
        guard isDeveloperDebugMode else { return }
        developerDebugTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isDeveloperDebugMode else { break }
                let intervalMs: Int = self.isDeveloperAutoDriving ? 100 : 1000
                try? await Task.sleep(for: .milliseconds(intervalMs))
                guard !Task.isCancelled, self.isDeveloperDebugMode else { break }
                if !self.isSimulating {
                    await self.injectDeveloperTelemetryTick(dtSeconds: Double(intervalMs) / 1000.0)
                }
            }
        }
    }

    private func injectDeveloperTelemetryTick(dtSeconds: Double) async {
        guard isDeveloperDebugMode, var coord = developerVirtualOriginCoordinate else { return }
        if developerClockTimestamp <= 0 {
            developerClockTimestamp = Date().timeIntervalSince1970
        }
        if isDeveloperAutoDriving && dtSeconds > 0 && developerMockSpeedKmh > 0.5 {
            // Advance virtual origin along snapped road heading (or user-selected mock heading)
            let driveHeading = lastCommittedSnap?.roadHeadingDegrees ?? developerMockHeadingDeg
            developerMockHeadingDeg = driveHeading
            let moveMeters = (developerMockSpeedKmh / 3.6) * dtSeconds
            let rad = driveHeading * .pi / 180.0
            let cosLat = max(0.2, cos(coord.latitude * .pi / 180.0))
            coord = CLLocationCoordinate2D(
                latitude: coord.latitude + (cos(rad) * moveMeters) / 111_132.0,
                longitude: coord.longitude + (sin(rad) * moveMeters) / (111_320.0 * cosLat)
            )
            developerVirtualOriginCoordinate = coord
        }
        developerClockTimestamp += max(0.05, dtSeconds)
        let sample = NKFusedTelemetrySample(
            timestamp: developerClockTimestamp,
            coordinate: coord,
            altitudeMeters: 15.0,
            relativeClimb8sMeters: 0.0,
            deltaPitchDegrees: 0.0,
            speedKmh: isDeveloperAutoDriving ? developerMockSpeedKmh : developerMockSpeedKmh,
            headingDegrees: developerMockHeadingDeg,
            hasReliableMovementHeading: true,
            isDeadReckoningInTunnel: false,
            inferredLayerLock: preferences.startLayer
        )
        await processTelemetrySample(sample)
    }

    public func startNavigation(
        to destination: CLLocationCoordinate2D,
        title: String,
        precomputedRoute: NKCalculatedRoute? = nil
    ) async {
        stopSimulation()
        waypoints = []
        destinationName = title
        destinationCoordinate = destination

        let effectiveStartHeading: Double? = (currentSpeedKmh >= 4.5)
            ? currentHeading
            : lastReliableTravelHeadingDeg
        let route: NKCalculatedRoute?
        if let pre = precomputedRoute {
            route = pre
        } else {
            // Bug #68 Fix: Respect current snapped fast lane / elevated / expressway layer when starting navigation
            // so driving on a fast lane NEVER routes down onto the parallel slow lane!
            var startPrefs = preferences
            if startPrefs.startLayer == .automatic, let snap = lastCommittedSnap {
                if snap.isElevated {
                    startPrefs.startLayer = .elevatedOnly
                } else if snap.laneLabel == "快車道" {
                    startPrefs.startLayer = .fastLaneOnly
                }
            }
            if let lockedRoute = await routingClient.calculateRoute(
                from: currentCoordinate,
                to: destination,
                originHeadingDegrees: effectiveStartHeading,
                preferences: startPrefs,
                strategyLabel: "推薦路線"
            ) {
                route = lockedRoute
            } else if startPrefs.startLayer != preferences.startLayer {
                route = await routingClient.calculateRoute(
                    from: currentCoordinate,
                    to: destination,
                    originHeadingDegrees: effectiveStartHeading,
                    preferences: preferences,
                    strategyLabel: "推薦路線"
                )
            } else {
                route = nil
            }
        }
        guard let route else { return }

        applyNewActiveRoute(route)
        driveMode = .activeNavigation
        refreshIdleTimerAndPerformanceMode()

        sensorFusion.start()
        tripRecorder.beginTripIfNeeded(modeLabel: "導航行程", vehicle: preferences.vehicle, destinationTitle: title)
        // Bug #71 & Req #25 Fix: Immediately evaluate INIT_CHECK on route start so departure next-maneuver voice fires right away!
        if themeManager.enableVoiceGuidance,
           let initialEmission = voiceGuidanceEngine.evaluateWithCurrentSpeed(
               remainingDistanceToStep: { vStep in
                   let vIdx = min(max(0, vStep.polylineVertexIndex), max(0, cumulativeRemainingMeters.count - 1))
                   let rawRem: Double = (vIdx < cumulativeRemainingMeters.count)
                       ? max(0.0, remainingDistanceMeters - cumulativeRemainingMeters[vIdx])
                       : vStep.distanceFromPrevMeters
                   let vStopOffset: Double = (vStep.roadFRC <= 1 || vStep.isDestination) ? 0.0 : 14.0
                   return max(0.0, rawRem - vStopOffset)
               },
               currentRouteStepIndex: currentStepIndex,
               signalContextForStep: { vStep in
                   self.computeSignalAheadContext(for: vStep, in: route, currentSegIndex: 0)
               }
           ) {
            let pTag: String
            switch initialEmission.priority {
            case .p1Arrival: pTag = "P1"
            case .p2PreManeuver: pTag = "P2"
            case .p3Preview: pTag = "P3"
            case .p4PostManeuver: pTag = "P4"
            }
            lastVoiceDebugSummary = "[\(pTag) 啟程] \(initialEmission.renderedDefaultText)"
            audioManager.enqueueNavigationTokens(initialEmission.tokens, priority: initialEmission.priority)
        }
        let firstStep = route.steps[min(currentStepIndex, max(0, route.steps.count - 1))]
        NavLiveActivityController.shared.startOrUpdate(
            destination: title,
            nextRoad: firstStep.roadName,
            maneuverSymbol: firstStep.maneuver.sfSymbolName,
            distanceMeters: Int(distanceToNextManeuverMeters),
            etaMinutes: max(1, Int(route.expectedTravelTimeSeconds / 60))
        )

        let etaDate = Date().addingTimeInterval(route.expectedTravelTimeSeconds)
        if let weather = await liveClient.fetchEtaWeather(at: destination, arrivalTime: etaDate) {
            destinationEtaWeather = weather
        }
    }

    private func applyNewActiveRoute(_ route: NKCalculatedRoute) {
        activeRoute = route
        currentStepIndex = (route.steps.count > 1 && route.steps[0].maneuver == .depart) ? 1 : 0
        activePolylineSegmentIndex = 0
        activePolylineSegmentFraction = 0.0
        activeRouteLinkIndex = 0
        consecutiveOffRouteSamples = 0
        // Item #5 Fix: Do NOT clear `announcedCameraCoords` on reroute so an already-announced camera right ahead
        // is NEVER spoken a second time! Only release the active lock if needed.
        activeAnnouncedCamera = nil
        loadedJunctionImageName = nil
        dismissedJunctionImageName = nil
        activeJunctionImage = nil
        cumulativeRemainingMeters = Self.buildCumulativeRemainingTable(for: route.coordinates)
        let effectiveVoiceSteps = NavVoiceGuidanceEngine.buildSteps(
            from: route,
            cumulativeRemainingMeters: cumulativeRemainingMeters,
            destinationCoordinate: destinationCoordinate
        )
        voiceGuidanceEngine.reset(steps: effectiveVoiceSteps, initialSpeedKmh: currentSpeedKmh)
        lastSpokenRouteStepIndex = nil
        remainingDistanceMeters = route.totalDistanceMeters
        remainingDurationSeconds = route.expectedTravelTimeSeconds
        if currentStepIndex < route.steps.count {
            let step = route.steps[currentStepIndex]
            let vtx = min(step.polylineVertexIndex, max(0, cumulativeRemainingMeters.count - 1))
            let rawDist = max(0.0, remainingDistanceMeters - cumulativeRemainingMeters[vtx])
            let stopLineOffset: Double = (step.roadFRC <= 1) ? 0.0 : 14.0
            distanceToNextManeuverMeters = max(0.0, rawDist - stopLineOffset)
        } else {
            distanceToNextManeuverMeters = route.steps.first?.distanceMeters ?? 0
        }
    }

    // MARK: - Req #50 (v1.0.24): Multi-Stop Waypoints (`中途點`) Management & Leg Chaining

    public func addWaypoint(title: String, address: String = "", coordinate: CLLocationCoordinate2D) async {
        guard driveMode == .activeNavigation, destinationCoordinate != nil else { return }
        waypoints.append(NKRouteWaypoint(name: title, address: address, coordinate: coordinate))
        await recalculateActiveRouteWithWaypoints()
    }

    public func removeWaypoint(id: UUID) async {
        guard let idx = waypoints.firstIndex(where: { $0.id == id }) else { return }
        waypoints.remove(at: idx)
        await recalculateActiveRouteWithWaypoints()
    }

    public func moveWaypoint(from source: IndexSet, to destination: Int) async {
        guard !waypoints.isEmpty else { return }
        var reordered = waypoints
        let moving = source.sorted().map { reordered[$0] }
        for idx in source.sorted(by: >) {
            reordered.remove(at: idx)
        }
        let target = min(reordered.count, max(0, destination - source.filter { $0 < destination }.count))
        reordered.insert(contentsOf: moving, at: target)
        waypoints = reordered
        await recalculateActiveRouteWithWaypoints()
    }

    public func clearWaypoints() async {
        guard !waypoints.isEmpty else { return }
        waypoints = []
        await recalculateActiveRouteWithWaypoints()
    }

    private func recalculateActiveRouteWithWaypoints() async {
        guard driveMode == .activeNavigation, let dest = destinationCoordinate else { return }
        let wasSimulating = isSimulating
        let simMul = simulationSpeedMultiplier
        if wasSimulating {
            stopSimulation(restoreRealLocation: false, playEndPrompt: false)
        }
        let hdgHint: Double? = (currentSpeedKmh >= 4.5 || isDeveloperDebugMode) ? currentHeading : lastReliableTravelHeadingDeg
        var legPrefs = preferences
        if legPrefs.startLayer == .automatic, let snap = lastCommittedSnap {
            if snap.isElevated { legPrefs.startLayer = .elevatedOnly }
            else if snap.laneLabel == "快車道" { legPrefs.startLayer = .fastLaneOnly }
        }
        if let merged = await computeMultiLegRoute(
            from: currentCoordinate,
            waypoints: waypoints,
            to: dest,
            originHeadingDegrees: hdgHint,
            preferences: legPrefs,
            strategyLabel: waypoints.isEmpty ? "推薦路線" : "含中途點路線",
            isReroute: false,
            rerouteBufferMeters: 0.0
        ) {
            applyNewActiveRoute(merged)
            if wasSimulating {
                startSimulation(multiplier: simMul)
            }
        }
    }

    private func computeMultiLegRoute(
        from origin: CLLocationCoordinate2D,
        waypoints wps: [NKRouteWaypoint],
        to destination: CLLocationCoordinate2D,
        originHeadingDegrees: Double?,
        preferences legPrefs: NKRoutePreferences,
        strategyLabel: String,
        isReroute: Bool,
        rerouteBufferMeters: Double
    ) async -> NKCalculatedRoute? {
        guard !wps.isEmpty else {
            return await routingClient.calculateRoute(
                from: origin,
                to: destination,
                originHeadingDegrees: originHeadingDegrees,
                preferences: legPrefs,
                strategyLabel: strategyLabel,
                isReroute: isReroute,
                rerouteBufferMeters: rerouteBufferMeters
            )
        }

        let stopCoords: [CLLocationCoordinate2D] = wps.map(\.coordinate) + [destination]
        var legOrigin = origin
        var legHeading = originHeadingDegrees
        var totalDist = 0.0
        var totalDur = 0.0
        var totalLights: UInt32 = 0
        var totalHooks: UInt32 = 0
        var totalMs = 0.0
        var mergedLinks: [UInt32] = []
        var mergedCoords: [CLLocationCoordinate2D] = []
        var mergedSteps: [NKRouteStep] = []
        var mergedTLIndices: [Int] = []

        for (legIdx, stopCoord) in stopCoords.enumerated() {
            var curPrefs = legPrefs
            if legIdx > 0 { curPrefs.startLayer = .automatic }
            guard let leg = await routingClient.calculateRoute(
                from: legOrigin,
                to: stopCoord,
                originHeadingDegrees: legHeading,
                preferences: curPrefs,
                strategyLabel: strategyLabel,
                isReroute: (legIdx == 0) ? isReroute : false,
                rerouteBufferMeters: (legIdx == 0) ? rerouteBufferMeters : 0.0
            ) else {
                return nil
            }

            let vtxOffset: Int
            if mergedCoords.isEmpty {
                vtxOffset = 0
                mergedCoords.append(contentsOf: leg.coordinates)
            } else {
                vtxOffset = max(0, mergedCoords.count - 1)
                if leg.coordinates.count > 1 {
                    mergedCoords.append(contentsOf: leg.coordinates.dropFirst())
                }
            }

            mergedLinks.append(contentsOf: leg.linkIDs)
            for tlIdx in leg.trafficLightVertexIndices {
                mergedTLIndices.append(tlIdx + vtxOffset)
            }

            let isIntermediateLeg = (legIdx < wps.count)
            for st in leg.steps {
                if legIdx > 0 && st.maneuver == .depart { continue }
                if isIntermediateLeg && st.maneuver == .arrive {
                    let wp = wps[legIdx]
                    mergedSteps.append(NKRouteStep(
                        maneuver: .straight,
                        roadName: "中途點：\(wp.name)",
                        junctionImageName: nil,
                        distanceMeters: st.distanceMeters,
                        durationSeconds: st.durationSeconds,
                        coordinate: wp.coordinate,
                        polylineVertexIndex: st.polylineVertexIndex + vtxOffset,
                        voiceSemanticCode: 900018, // 已到達中途點
                        isElevated: st.isElevated,
                        isTunnel: st.isTunnel,
                        junctionEndVertexIndex: st.junctionEndVertexIndex + vtxOffset,
                        hasTrafficLight: false,
                        roadFRC: st.roadFRC
                    ))
                } else {
                    mergedSteps.append(NKRouteStep(
                        maneuver: st.maneuver,
                        roadName: st.roadName,
                        junctionImageName: st.junctionImageName,
                        distanceMeters: st.distanceMeters,
                        durationSeconds: st.durationSeconds,
                        coordinate: st.coordinate,
                        polylineVertexIndex: st.polylineVertexIndex + vtxOffset,
                        voiceSemanticCode: st.voiceSemanticCode,
                        isElevated: st.isElevated,
                        isTunnel: st.isTunnel,
                        junctionEndVertexIndex: st.junctionEndVertexIndex + vtxOffset,
                        hasTrafficLight: st.hasTrafficLight,
                        roadFRC: st.roadFRC,
                        laneCount: st.laneCount,
                        recommendedLaneMask: st.recommendedLaneMask,
                        entersFastLane: st.entersFastLane,
                        entersSlowLane: st.entersSlowLane,
                        isFirstIntersectionAfterSignal: st.isFirstIntersectionAfterSignal,
                        roundaboutExitNumber: st.roundaboutExitNumber,
                        isRoundaboutExit: st.isRoundaboutExit,
                        signpostText: st.signpostText,
                        signpostBoardStyle: st.signpostBoardStyle,
                        realImageDay: st.realImageDay,
                        realImageNight: st.realImageNight,
                        laneArrowMasks: st.laneArrowMasks
                    ))
                }
            }

            totalDist += leg.totalDistanceMeters
            totalDur += leg.expectedTravelTimeSeconds
            totalLights += leg.trafficLightCount
            totalHooks += leg.twoStageLeftTurnCount
            totalMs += leg.computeTimeMs
            legOrigin = stopCoord
            if leg.coordinates.count >= 2 {
                legHeading = Self.bearingDegrees(from: leg.coordinates[leg.coordinates.count - 2], to: leg.coordinates[leg.coordinates.count - 1])
            } else {
                legHeading = nil
            }
        }

        return NKCalculatedRoute(
            strategyLabel: strategyLabel,
            vehicle: legPrefs.vehicle,
            totalDistanceMeters: totalDist,
            expectedTravelTimeSeconds: totalDur,
            trafficLightCount: totalLights,
            twoStageLeftTurnCount: totalHooks,
            linkIDs: mergedLinks,
            coordinates: mergedCoords,
            steps: mergedSteps,
            computeTimeMs: totalMs,
            trafficLightVertexIndices: mergedTLIndices
        )
    }

    public func stopSession() {
        stopSimulation(restoreRealLocation: false, playEndPrompt: false)
        audioManager.stopAllPlayback()
        sensorFusion.clearManualLayerLock()
        tripRecorder.finishActiveTrip()
        NavLiveActivityController.shared.end()
        // Always return seamlessly to default always-on Cruise Radar protection (never drop to unguarded idle!)
        driveMode = .cruiseRadar
        refreshIdleTimerAndPerformanceMode()
        activeRoute = nil
        waypoints = []
        destinationCoordinate = nil
        destinationName = ""
        activePolylineSegmentIndex = 0
        activePolylineSegmentFraction = 0.0
        cumulativeRemainingMeters = []
        lastDoorplateUpdateTimestamp = 0
        voiceGuidanceEngine.reset(steps: [])
        lastSpokenRouteStepIndex = nil
        announcedCameraCoords.removeAll()
        loadedJunctionImageName = nil
        dismissedJunctionImageName = nil
        activeJunctionImage = nil
        approachingCameras = []
        activeSectionSpeedZone = nil
        pendingSectionStartCam = nil
        sectionStartTimestamp = 0
        sectionTraveledMeters = 0
        sectionLastCoord = nil
        sawSectionEndGateAhead = false
        announcedSectionEndApproaching = false
        lastSectionOverspeedVoiceTimestamp = 0
        lastSectionTargetSpeedKmh = nil
        destinationEtaWeather = nil
        showParallelLayerSwitchButton = false
        preferences.startLayer = .automatic
        themeManager.setTunnelEnvironment(false)
        lastSnappedLinkID = nil
        lastCommittedSnap = nil
        pendingSwitchLinkID = nil
        pendingSwitchCount = 0
        lastReliableTravelHeadingDeg = nil
        if isDeveloperDebugMode {
            // Stay pinned at Developer virtual origin until user explicitly exits Debug Mode
            Task { @MainActor [weak self] in
                await self?.injectDeveloperTelemetryTick(dtSeconds: 0.0)
            }
        } else if let realSample = lastRealHardwareSample {
            rawGPSCoordinate = realSample.coordinate
            currentCoordinate = realSample.coordinate
            currentSpeedKmh = realSample.speedKmh
            Task { @MainActor [weak self] in
                await self?.processTelemetrySample(realSample)
            }
        }
        sensorFusion.start()
    }

    // MARK: - Item #5 Refinement: Bottom Road-Strip Parallel Lane / Layer Switcher

    public func refreshParallelRoadOptions() async {
        availableParallelRoadOptions = await routingClient.parallelRoadOptions(
            at: rawGPSCoordinate,
            headingDegrees: currentSpeedKmh > 4.0 ? currentHeading : nil,
            vehicle: preferences.vehicle,
            unlockBigBikeFreeway: preferences.unlockBigBikeFreeway,
            currentLinkID: lastSnappedLinkID
        )
    }

    public func selectRoadLayerLock(_ lock: NKRoadLayerLock) async {
        sensorFusion.setManualLayerLock(lock)
        preferences.startLayer = lock
        // Reset Bug #17 hysteresis immediately so the user's explicit lane/layer choice takes effect at once
        lastSnappedLinkID = nil
        lastCommittedSnap = nil
        pendingSwitchLinkID = nil
        pendingSwitchCount = 0
        lastDoorplateUpdateTimestamp = 0

        if let freshSnap = await routingClient.snapLocation(
            rawGPSCoordinate,
            headingDegrees: currentSpeedKmh > 4.0 ? currentHeading : nil,
            vehicle: preferences.vehicle,
            layerLock: lock,
            unlockBigBikeFreeway: preferences.unlockBigBikeFreeway,
            previousLinkID: nil,
            activeRouteLinkIDs: []
        ) {
            applyCommittedSnap(freshSnap, isDeadReckoningInTunnel: isDeadReckoningInTunnel, speedKmh: currentSpeedKmh)
        }

        if driveMode == .activeNavigation, let dest = destinationCoordinate {
            if themeManager.enableVoiceGuidance {
                audioManager.enqueuePrompt(slotID: 900013)
            }
            if let rerouted = await routingClient.calculateRoute(
                from: currentCoordinate,
                to: dest,
                originHeadingDegrees: currentSpeedKmh > 5.0 ? currentHeading : nil,
                preferences: preferences,
                strategyLabel: lock.displayBadge
            ) {
                applyNewActiveRoute(rerouted)
            }
        }
    }

    public func switchParallelRoadLayer() async {
        let locked = sensorFusion.toggleElevatedSurfaceManualLock(currentlyElevated: isOnElevatedRoad)
        await selectRoadLayerLock(locked)
    }

    private func applyCommittedSnap(
        _ snap: NKRoadSnapInfo,
        isDeadReckoningInTunnel: Bool,
        speedKmh: Double,
        travelHeadingFallback: Double? = nil,
        sampleTimestamp: TimeInterval = Date().timeIntervalSince1970
    ) {
        lastSnappedLinkID = snap.globalLinkID
        lastCommittedSnap = snap
        currentCoordinate = snap.snappedCoordinate
        if snap.isWrongWay {
            if let fallback = travelHeadingFallback {
                currentHeading = fallback
            }
        } else if isDeadReckoningInTunnel || speedKmh >= 4.5 {
            currentHeading = snap.roadHeadingDegrees
        }
        if !snap.roadName.isEmpty && currentRoadName != snap.roadName { currentRoadName = snap.roadName }
        if currentLaneLabel != snap.laneLabel { currentLaneLabel = snap.laneLabel }
        if currentRouteNumber != snap.routeNumber { currentRouteNumber = snap.routeNumber }
        if currentRouteDirection != snap.routeDirection { currentRouteDirection = snap.routeDirection }
        if currentRouteMileageKm != snap.routeMileageKm { currentRouteMileageKm = snap.routeMileageKm }
        // v1.0.22 Integrated MAP datasets (equality-guarded to avoid unnecessary SwiftUI invalidations)
        if !snap.adminDistrict.isEmpty && currentAdminDistrict != snap.adminDistrict {
            currentAdminDistrict = snap.adminDistrict
        }
        if currentHeightLimitMeters != snap.heightLimitMeters {
            currentHeightLimitMeters = snap.heightLimitMeters
        }
        if openShoulderActive != snap.openShoulderActive {
            openShoulderActive = snap.openShoulderActive
        }
        if openShoulderSpeedKmh != snap.openShoulderSpeedKmh {
            openShoulderSpeedKmh = snap.openShoulderSpeedKmh
        }
        if openShoulderHours != snap.openShoulderHours {
            openShoulderHours = snap.openShoulderHours
        }
        if roadkillHazardAhead != snap.roadkillHazardAhead {
            roadkillHazardAhead = snap.roadkillHazardAhead
        }
        let roundedRk = (snap.roadkillDistanceMeters / 10.0).rounded() * 10.0
        if roadkillDistanceMeters != roundedRk {
            roadkillDistanceMeters = roundedRk
        }
        if nextHighwayFacilityName != snap.nextHighwayFacilityName {
            nextHighwayFacilityName = snap.nextHighwayFacilityName
        }
        let roundedFac = (snap.nextHighwayFacilityDistMeters / 50.0).rounded() * 50.0
        if nextHighwayFacilityDistMeters != roundedFac {
            nextHighwayFacilityDistMeters = roundedFac
        }
        // Req #15 Fix: Update nearby doorplate at most once every 1.0 second to avoid rapid churn
        if lastDoorplateUpdateTimestamp == 0 || (sampleTimestamp - lastDoorplateUpdateTimestamp) >= 1.0 {
            if currentNearbyDoorplate != snap.nearbyDoorplate {
                currentNearbyDoorplate = snap.nearbyDoorplate
            }
            lastDoorplateUpdateTimestamp = sampleTimestamp
        }
        if snap.speedLimitKmh > 0 && currentSpeedLimitKmh != snap.speedLimitKmh { currentSpeedLimitKmh = snap.speedLimitKmh }
        if isOnElevatedRoad != snap.isElevated { isOnElevatedRoad = snap.isElevated }
        if isInTunnel != snap.isTunnel { isInTunnel = snap.isTunnel }
        if showParallelLayerSwitchButton != snap.hasParallelElevatedOrSurface {
            showParallelLayerSwitchButton = snap.hasParallelElevatedOrSurface
        }
        sensorFusion.notifyParallelOverlapState(snap.hasParallelElevatedOrSurface)
        sensorFusion.currentRoadIsTunnel = snap.isTunnel
        sensorFusion.tunnelReferenceHeadingDeg = snap.isTunnel ? snap.roadHeadingDegrees : nil
        themeManager.setTunnelEnvironment(snap.isTunnel)
    }

    // MARK: - Realistic Arc-Length Simulation Mode (Bug #21 Fix: 1x / 2x Real-World Speed + GPS Snap-Back)

    public func startSimulation(multiplier: Double = 1.0) {
        guard let route = activeRoute, route.coordinates.count >= 2 else { return }
        simulationSpeedMultiplier = max(0.5, min(3.0, multiplier))
        isSimulating = true
        simDistanceAlongRouteMeters = 0.0
        simClockTimestamp = Date().timeIntervalSince1970
        if cumulativeRemainingMeters.isEmpty {
            cumulativeRemainingMeters = Self.buildCumulativeRemainingTable(for: route.coordinates)
        }
        simTotalPolylineLengthMeters = cumulativeRemainingMeters.first ?? route.totalDistanceMeters
        currentStepIndex = (route.steps.count > 1 && route.steps[0].maneuver == .depart) ? 1 : 0
        activePolylineSegmentIndex = 0
        activePolylineSegmentFraction = 0.0
        activeRouteLinkIndex = 0
        let simVoiceSteps = NavVoiceGuidanceEngine.buildSteps(
            from: route,
            cumulativeRemainingMeters: cumulativeRemainingMeters,
            destinationCoordinate: destinationCoordinate
        )
        voiceGuidanceEngine.reset(steps: simVoiceSteps, initialSpeedKmh: 50.0)
        lastSpokenRouteStepIndex = nil
        announcedCameraCoords.removeAll()
        activeSectionSpeedZone = nil
        pendingSectionStartCam = nil
        sectionStartTimestamp = 0
        sectionTraveledMeters = 0
        sectionLastCoord = nil
        lastSnappedLinkID = nil
        lastCommittedSnap = nil
        pendingSwitchLinkID = nil
        pendingSwitchCount = 0
        lastReliableTravelHeadingDeg = nil

        // v1.0.21 Thermal Fix: Pause hardware GPS/IMU/Compass while simulating to save battery & heat!
        sensorFusion.stop()
        // v1.0.21 Voice Fix: Clear any stale utterance cleanly before starting simulation voice
        audioManager.stopAllPlayback()
        if themeManager.enableVoiceGuidance {
            audioManager.enqueuePrompt(slotID: 900070) // 「導航模擬開始」
        }
        simTask?.cancel()
        simTask = Task { @MainActor [weak self] in
            // Let "導航模擬開始" begin cleanly before the first telemetry tick
            try? await Task.sleep(for: .milliseconds(250))
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled, self.isSimulating else { break }
                await self.stepSimulation(dtSeconds: 0.1)
            }
        }
    }

    public func setSimulationSpeedMultiplier(_ multiplier: Double) {
        simulationSpeedMultiplier = max(0.5, min(3.0, multiplier))
    }

    public func stopSimulation(restoreRealLocation: Bool = true, playEndPrompt: Bool = true) {
        let wasSimulating = isSimulating
        isSimulating = false
        simTask?.cancel()
        simTask = nil
        if wasSimulating {
            audioManager.stopAllPlayback()
            if playEndPrompt && themeManager.enableVoiceGuidance {
                audioManager.enqueuePrompt(slotID: 900071) // 「導航模擬結束」
            }
            if restoreRealLocation {
                if !isDeveloperDebugMode {
                    sensorFusion.start()
                }
                lastSnappedLinkID = nil
                lastCommittedSnap = nil
                pendingSwitchLinkID = nil
                pendingSwitchCount = 0
                lastReliableTravelHeadingDeg = nil
                if isDeveloperDebugMode {
                    Task { @MainActor [weak self] in
                        await self?.injectDeveloperTelemetryTick(dtSeconds: 0.0)
                    }
                } else if let realSample = lastRealHardwareSample {
                    rawGPSCoordinate = realSample.coordinate
                    currentCoordinate = realSample.coordinate
                    currentSpeedKmh = realSample.speedKmh
                    Task { @MainActor [weak self] in
                        await self?.processTelemetrySample(realSample)
                    }
                }
            }
        }
    }

    private func stepSimulation(dtSeconds: Double) async {
        guard let route = activeRoute,
              route.coordinates.count >= 2,
              cumulativeRemainingMeters.count == route.coordinates.count else {
            stopSimulation(restoreRealLocation: true, playEndPrompt: false)
            return
        }

        if simDistanceAlongRouteMeters >= simTotalPolylineLengthMeters {
            if themeManager.enableVoiceGuidance && voiceGuidanceEngine.state != .arrived {
                audioManager.enqueueNavigationTokens(
                    NavVoiceGuidanceEngine.buildArrivalAnnouncement(side: .ahead),
                    priority: .p1Arrival
                )
            }
            stopSimulation(restoreRealLocation: true, playEndPrompt: false)
            return
        }

        // Realistic Taiwan road speed profile: urban ~48 km/h, expressway/freeway ~85 km/h, slowing to 28 km/h into turns!
        let nextStep = (currentStepIndex < route.steps.count) ? route.steps[currentStepIndex] : nil
        let isHighway = (nextStep?.roadFRC ?? 5) <= 1 || isOnElevatedRoad
        var cruiseKmh: Double = isHighway ? 85.0 : Double(max(38, min(55, currentSpeedLimitKmh > 0 ? currentSpeedLimitKmh : 48)))
        if let st = nextStep,
           st.maneuver != .straight && st.maneuver != .depart && st.maneuver != .arrive,
           distanceToNextManeuverMeters < 45.0 {
            cruiseKmh = min(cruiseKmh, 28.0)
        }

        let stepMeters = (cruiseKmh / 3.6) * dtSeconds * simulationSpeedMultiplier
        simDistanceAlongRouteMeters = min(simTotalPolylineLengthMeters, simDistanceAlongRouteMeters + stepMeters)
        simClockTimestamp += dtSeconds * simulationSpeedMultiplier

        let targetRemaining = max(0.0, simTotalPolylineLengthMeters - simDistanceAlongRouteMeters)
        let (coord, brg) = Self.sampleAlongRoute(
            coordinates: route.coordinates,
            cumulativeRemaining: cumulativeRemainingMeters,
            targetRemainingMeters: targetRemaining
        )

        let fakeSample = NKFusedTelemetrySample(
            timestamp: simClockTimestamp,
            coordinate: coord,
            altitudeMeters: 15.0,
            relativeClimb8sMeters: 0.0,
            deltaPitchDegrees: 0.0,
            speedKmh: cruiseKmh,
            headingDegrees: brg,
            hasReliableMovementHeading: true,
            isDeadReckoningInTunnel: false,
            inferredLayerLock: preferences.startLayer
        )
        await processTelemetrySample(fakeSample)
    }

    private static func sampleAlongRoute(
        coordinates: [CLLocationCoordinate2D],
        cumulativeRemaining: [Double],
        targetRemainingMeters: Double
    ) -> (CLLocationCoordinate2D, Double) {
        guard coordinates.count >= 2 else {
            return (coordinates.first ?? CLLocationCoordinate2D(latitude: 25.033964, longitude: 121.564468), 0.0)
        }
        // cumulativeRemaining is monotonically decreasing from index 0 to count-1 (0.0)
        var lo = 0
        var hi = coordinates.count - 2
        while lo < hi {
            let mid = (lo + hi) / 2
            if cumulativeRemaining[mid + 1] > targetRemainingMeters {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let segStartRem = cumulativeRemaining[lo]
        let segEndRem = cumulativeRemaining[lo + 1]
        let segLen = max(1e-4, segStartRem - segEndRem)
        let frac = max(0.0, min(1.0, (segStartRem - targetRemainingMeters) / segLen))
        let a = coordinates[lo]
        let b = coordinates[lo + 1]
        let coord = CLLocationCoordinate2D(
            latitude: a.latitude + (b.latitude - a.latitude) * frac,
            longitude: a.longitude + (b.longitude - a.longitude) * frac
        )
        let brg = bearingDegrees(from: a, to: b)
        return (coord, brg)
    }

    // MARK: - Core 1Hz-10Hz Telemetry & Guidance Pipeline

    private func processTelemetrySample(_ sample: NKFusedTelemetrySample) async {
        rawGPSCoordinate = sample.coordinate
        currentSpeedKmh = sample.speedKmh
        isDeadReckoningInTunnel = sample.isDeadReckoningInTunnel

        if sample.hasReliableMovementHeading && sample.speedKmh >= 4.5 {
            lastReliableTravelHeadingDeg = sample.headingDegrees
        } else if isSimulating {
            lastReliableTravelHeadingDeg = sample.headingDegrees
        }
        let effectiveHeadingHint: Double? = sample.hasReliableMovementHeading
            ? sample.headingDegrees
            : lastReliableTravelHeadingDeg

        // 1. Curve, Heading, Bug #17 HMM-Hysteresis & Bug #25 Strict Wrong-Way Guard
        // v1.0.21 Thermal Optimization: Pass only a local sliding window of route link IDs (<= 55 links)
        // instead of copying the entire 500+ link route vector across the C++ bridge on every tick!
        let routeLinksForAffinity: [UInt32] = {
            guard driveMode == .activeNavigation, let links = activeRoute?.linkIDs, !links.isEmpty else { return [] }
            let lo = max(0, activeRouteLinkIndex - 6)
            let hi = min(links.count, activeRouteLinkIndex + 48)
            return lo < hi ? Array(links[lo..<hi]) : []
        }()
        var rawMatchedSnap = await routingClient.snapLocation(
            sample.coordinate,
            headingDegrees: effectiveHeadingHint,
            vehicle: preferences.vehicle,
            layerLock: sample.inferredLayerLock,
            unlockBigBikeFreeway: preferences.unlockBigBikeFreeway,
            previousLinkID: lastSnappedLinkID,
            activeRouteLinkIDs: routeLinksForAffinity
        )
        // Bug #33 Fix: If inferred elevation/lane lock yielded nil snap while automatic, retry with .automatic lock
        if rawMatchedSnap == nil && sample.inferredLayerLock != .automatic && preferences.startLayer == .automatic {
            rawMatchedSnap = await routingClient.snapLocation(
                sample.coordinate,
                headingDegrees: effectiveHeadingHint,
                vehicle: preferences.vehicle,
                layerLock: .automatic,
                unlockBigBikeFreeway: preferences.unlockBigBikeFreeway,
                previousLinkID: lastSnappedLinkID,
                activeRouteLinkIDs: routeLinksForAffinity
            )
        }
        // If previous-link/route affinity accidentally contributed to a wrong-way snap, re-snap fresh without history
        if rawMatchedSnap?.isWrongWay == true && lastSnappedLinkID != nil {
            if let freshLegalSnap = await routingClient.snapLocation(
                sample.coordinate,
                headingDegrees: effectiveHeadingHint,
                vehicle: preferences.vehicle,
                layerLock: sample.inferredLayerLock,
                unlockBigBikeFreeway: preferences.unlockBigBikeFreeway,
                previousLinkID: nil,
                activeRouteLinkIDs: []
            ), !freshLegalSnap.isWrongWay {
                rawMatchedSnap = freshLegalSnap
            }
        }

        var effectiveSnap: NKRoadSnapInfo? = rawMatchedSnap
        if let candidate = rawMatchedSnap, let prevSnap = lastCommittedSnap, let prevID = lastSnappedLinkID {
            let prevConflictedWithHeading: Bool = {
                if prevSnap.isWrongWay { return true }
                guard let hdg = effectiveHeadingHint else { return false }
                return Self.angleDifferenceDegrees(hdg, prevSnap.roadHeadingDegrees) > 100.0
            }()

            if !candidate.isWrongWay && prevConflictedWithHeading {
                // Bug #25 Fix: Immediately escape wrong-way lane onto legal matching lane, bypassing lock & debounce!
                pendingSwitchLinkID = nil
                pendingSwitchCount = 0
                effectiveSnap = candidate
            } else if candidate.globalLinkID == prevID {
                pendingSwitchLinkID = nil
                pendingSwitchCount = 0
                effectiveSnap = candidate
            } else if sample.speedKmh < 2.5 && !isSimulating {
                // Bug #17 Stationary Lock: When stopped (< 2.5 km/h), never jump onto an unconnected parallel road!
                let connected = await routingClient.areLinksConnected(prevID, candidate.globalLinkID)
                if !connected && candidate.distanceMeters > 3.0 {
                    effectiveSnap = prevSnap
                } else {
                    pendingSwitchLinkID = nil
                    pendingSwitchCount = 0
                    effectiveSnap = candidate
                }
            } else {
                // Bug #17 + Bug #33 Parallel-Road & Cruise Off-Road Debounce Gate: Require 3 consecutive consistent
                // samples before switching to a topologically unconnected parallel road unless overwhelmingly closer!
                let connected = await routingClient.areLinksConnected(prevID, candidate.globalLinkID)
                if connected || (candidate.distanceMeters < 3.0 && prevSnap.distanceMeters > 14.0) {
                    pendingSwitchLinkID = nil
                    pendingSwitchCount = 0
                    effectiveSnap = candidate
                } else if driveMode != .activeNavigation &&
                          candidate.distanceMeters > 32.0 &&
                          prevSnap.distanceMeters < 18.0 {
                    // Bug #33 Fix: Ignore noisy off-road parallel jumps in cruise/browse while safely on current link
                    effectiveSnap = prevSnap
                } else {
                    let samePendingCorridor: Bool
                    if let pendingID = pendingSwitchLinkID {
                        if pendingID == candidate.globalLinkID {
                            samePendingCorridor = true
                        } else {
                            samePendingCorridor = await routingClient.areLinksConnected(pendingID, candidate.globalLinkID)
                        }
                    } else {
                        samePendingCorridor = false
                    }
                    if samePendingCorridor {
                        pendingSwitchCount += 1
                    } else {
                        pendingSwitchLinkID = candidate.globalLinkID
                        pendingSwitchCount = 1
                    }
                    if pendingSwitchCount >= 3 {
                        pendingSwitchLinkID = nil
                        pendingSwitchCount = 0
                        effectiveSnap = candidate
                    } else {
                        effectiveSnap = prevSnap
                    }
                }
            }
        }

        if let snap = effectiveSnap {
            applyCommittedSnap(
                snap,
                isDeadReckoningInTunnel: sample.isDeadReckoningInTunnel,
                speedKmh: sample.speedKmh,
                travelHeadingFallback: effectiveHeadingHint,
                sampleTimestamp: sample.timestamp
            )
            // Item #5 Refinement: Keep parallel-lane availability lightly refreshed when switching links or every 2.5s
            if lastParallelOptionsLinkID != snap.globalLinkID || (sample.timestamp - lastParallelOptionsRefreshTimestamp) >= 2.5 {
                lastParallelOptionsLinkID = snap.globalLinkID
                lastParallelOptionsRefreshTimestamp = sample.timestamp
                availableParallelRoadOptions = await routingClient.parallelRoadOptions(
                    at: sample.coordinate,
                    headingDegrees: effectiveHeadingHint,
                    vehicle: preferences.vehicle,
                    unlockBigBikeFreeway: preferences.unlockBigBikeFreeway,
                    currentLinkID: snap.globalLinkID
                )
            }
        } else if let prevSnap = lastCommittedSnap,
                  !sample.isDeadReckoningInTunnel,
                  Self.planarApproxDistanceMeters(prevSnap.snappedCoordinate, sample.coordinate) <= 65.0 {
            // Bug #33 Fix: Hold last road-matched position instead of flickering off-road during brief snap dropouts!
            currentCoordinate = prevSnap.snappedCoordinate
            if let fallback = effectiveHeadingHint {
                currentHeading = fallback
            }
        } else {
            lastSnappedLinkID = nil
            lastCommittedSnap = nil
            currentCoordinate = sample.coordinate
            if let fallback = effectiveHeadingHint {
                currentHeading = fallback
            }
        }

        // 2. Bug #16 + Req #33 + v1.0.21 Earlier Speed-Formula Camera Alerts + Req #51 Predictive Scheduler!
        // Formula: D_cam(v) = clamp(v_mps * 28, 350m, 900m); Section Speed Start Gate = min(1000m, max(500m, D_cam(v) + 100m)).
        let camSpeedMps = max(0.0, currentSpeedKmh / 3.6)
        let dynamicCamDist = min(900.0, max(350.0, camSpeedMps * 28.0))
        let sectionStartCamDist = min(1000.0, max(500.0, dynamicCamDist + 100.0))
        // Req #51 Predictive Lookahead: Estimate Time-To-Trigger for the next P2 turn so camera alerts NEVER
        // collide with or get cut off mid-sentence by an imminent P2 navigation prompt!
        let predictedSecondsToNextP2: Double? = {
            guard driveMode == .activeNavigation, activeRoute != nil, camSpeedMps >= 2.5 else { return nil }
            let dPreNow = NavVoiceGuidanceEngine.dPre(speedMps: max(camSpeedMps, voiceGuidanceEngine.smoothedSpeedMps))
            let distUntilP2 = distanceToNextManeuverMeters - dPreNow
            return distUntilP2 / camSpeedMps
        }()
        // Early Lead-In: If a P2 turn will trigger in 3.5..8.0s, pull camera announcement up to +120m earlier
        // so the camera finishes speaking cleanly BEFORE P2 arrives!
        let earlyCameraLeadInBoost: Double = {
            guard let ttt = predictedSecondsToNextP2, ttt >= 3.5, ttt <= 8.0 else { return 0.0 }
            return 120.0
        }()
        // Collision Deferral: If a P2 turn is imminent within 0.0..3.5s, defer starting a new P3 camera prompt
        // until P2 finishes instead of starting a doomed sentence that will be preempted 1.5s later!
        let deferCameraForImminentP2: Bool = {
            guard let ttt = predictedSecondsToNextP2 else { return false }
            return ttt > 0.0 && ttt <= 3.5
        }()
        let queryLookaheadDist = sectionStartCamDist + earlyCameraLeadInBoost
        let rawCams: [NKSpeedCameraAlert]
        if let snap = effectiveSnap {
            if driveMode == .activeNavigation, let route = activeRoute, !route.linkIDs.isEmpty {
                var matchedIdx: Int?
                let searchEnd = min(route.linkIDs.count, activeRouteLinkIndex + 16)
                if activeRouteLinkIndex < searchEnd {
                    for idx in activeRouteLinkIndex..<searchEnd where route.linkIDs[idx] == snap.globalLinkID {
                        matchedIdx = idx
                        break
                    }
                }
                if matchedIdx == nil {
                    matchedIdx = route.linkIDs.firstIndex(of: snap.globalLinkID)
                }
                if let idx = matchedIdx {
                    activeRouteLinkIndex = idx
                    // v1.0.21 Thermal Optimization: Pass only local forward slice (<= 65 links) across C++ bridge!
                    let sliceEnd = min(route.linkIDs.count, idx + 65)
                    let forwardSlice = Array(route.linkIDs[idx..<sliceEnd])
                    rawCams = await routingClient.approachingCamerasAlongRoute(
                        snappedLinkID: snap.globalLinkID,
                        snappedForwardSE: snap.snappedForwardSE,
                        fractionAlongLink: snap.fractionAlongLink,
                        routeLinkIDs: forwardSlice,
                        startRouteIndex: 0,
                        speedKmh: currentSpeedKmh,
                        lookaheadMeters: queryLookaheadDist
                    )
                } else {
                    rawCams = await routingClient.approachingCamerasOnRoad(
                        snappedLinkID: snap.globalLinkID,
                        snappedForwardSE: snap.snappedForwardSE,
                        fractionAlongLink: snap.fractionAlongLink,
                        speedKmh: currentSpeedKmh,
                        lookaheadMeters: queryLookaheadDist
                    )
                }
            } else {
                rawCams = await routingClient.approachingCamerasOnRoad(
                    snappedLinkID: snap.globalLinkID,
                    snappedForwardSE: snap.snappedForwardSE,
                    fractionAlongLink: snap.fractionAlongLink,
                    speedKmh: currentSpeedKmh,
                    lookaheadMeters: queryLookaheadDist
                )
            }
        } else {
            rawCams = []
        }

        let cams = rawCams.filter { cam in
            // Bug #43/#44: camType == 5 (Section Speed END gate) is tracked internally by updateSectionSpeedZoneMonitor
            let camDistCap = ((cam.camType == 4) ? sectionStartCamDist : dynamicCamDist) + earlyCameraLeadInBoost
            guard cam.camType != 5, cam.distanceMeters <= camDistCap else { return false }
            switch cam.category {
            case 2:
                return themeManager.enableSectionSpeedAlerts
            case 3, 6, 7:
                return themeManager.enableTechEnforcementAlerts
            default:
                return themeManager.enableFixedCameraAlerts
            }
        }
        approachingCameras = cams

        // Bug #41 + #53 + Item #5 Fix: Wait until passing an announced enforcement camera before announcing the next one,
        // play passing chime for normal cameras, and NEVER clear announced ID on brief GPS jitter (prune only > 500m away!).
        if let announced = activeAnnouncedCamera {
            let stillAhead = cams.contains(where: { $0.id == announced.id })
            let distToAnnounced = Self.planarApproxDistanceMeters(currentCoordinate, announced.coordinate)
            if !stillAhead {
                // Only play passing chime if we physically passed nearby (not a route reset, mode switch, or Section Speed Start Gate)
                if driveMode != .idle && announced.camType != 4 && distToAnnounced <= 180.0 &&
                   themeManager.enableVoiceGuidance &&
                   (sample.timestamp - lastCameraPassedChimeTimestamp) >= 2.0 {
                    lastCameraPassedChimeTimestamp = sample.timestamp
                    audioManager.playCameraPassedChime()
                }
                activeAnnouncedCamera = nil
            }
        }
        // Prune announcedCameraCoords ONLY after driving > 500m away from a camera that is no longer ahead
        if !announcedCameraCoords.isEmpty {
            let aheadIDs = Set(cams.map(\.id))
            announcedCameraCoords = announcedCameraCoords.filter { camID, coord in
                aheadIDs.contains(camID) || Self.planarApproxDistanceMeters(currentCoordinate, coord) <= 500.0
            }
        }

        // Bug #63 + Req #30 + Req #33 Strict Enforcement Spec:
        // 1. Distance threshold is 100% formula-driven: D_cam(v) = clamp(v * 20, 200m, 650m); Section Speed Start = max(350m, D_cam(v)).
        // 2. STRICT POST-MANEUVER BARRIER: If ANY camera (fixed, mobile, red-light, tech enforcement, or section speed)
        //    is located PAST the next actionable maneuver (turn / ramp entry / ramp exit / U-turn / roundabout),
        //    it MUST NOT be announced until that maneuver is completed!
        // 3. STRICT ONCE-PER-CAMERA-ID: Every camera ID may only be spoken ONCE (`announcedCameraCoords[cam.id] == nil`).
        // 4. After completing a maneuver, wait until post-maneuver navigation speech finishes before announcing post-turn cameras.
        let upcomingActionRawDistanceLimit: Double? = {
            guard driveMode == .activeNavigation,
                  let route = activeRoute,
                  currentStepIndex < route.steps.count else { return nil }
            for sIdx in currentStepIndex..<route.steps.count {
                let st = route.steps[sIdx]
                if Self.isTurningManeuver(st.maneuver) {
                    let vIdx = min(max(0, st.polylineVertexIndex), max(0, cumulativeRemainingMeters.count - 1))
                    let rawDist: Double
                    if vIdx < cumulativeRemainingMeters.count {
                        rawDist = max(0.0, remainingDistanceMeters - cumulativeRemainingMeters[vIdx])
                    } else {
                        rawDist = distanceToNextManeuverMeters + 14.0
                    }
                    // Allow cameras AT the intersection/approach itself (<= rawDist + 12m), strictly block anything AFTER the turn!
                    return rawDist + 12.0
                }
            }
            return nil
        }()

        if driveMode != .idle && driveMode != .routePreview, themeManager.enableVoiceGuidance, !audioManager.isSpeakingNavigationPostManeuver {
            let targetCam: NKSpeedCameraAlert?
            if let lockedCam = activeAnnouncedCamera {
                targetCam = cams.first(where: { $0.id == lockedCam.id })
            } else {
                targetCam = cams.first(where: { cam in
                    // Bug #43: While inside a section speed zone, do not announce redundant section-start alerts
                    if activeSectionSpeedZone != nil && cam.camType == 4 {
                        return false
                    }
                    let camLimitDist = (cam.camType == 4) ? sectionStartCamDist : dynamicCamDist
                    guard cam.distanceMeters <= camLimitDist else { return false }
                    // Item #5 Strict Post-Turn Barrier: NEVER announce ANY enforcement camera located past the next turn/ramp!
                    if let turnLim = upcomingActionRawDistanceLimit, cam.distanceMeters > turnLim {
                        return false
                    }
                    return Self.shouldSpeakEnforcementAlert(for: cam, snap: effectiveSnap)
                })
            }

            if let nearestCam = targetCam,
               nearestCam.distanceMeters <= (((nearestCam.camType == 4) ? sectionStartCamDist : dynamicCamDist) + earlyCameraLeadInBoost),
               Self.shouldSpeakEnforcementAlert(for: nearestCam, snap: effectiveSnap) {
                let tol = Double(themeManager.overspeedToleranceKmh)
                let exceedsWithTol = nearestCam.speedLimitKmh > 0 &&
                    currentSpeedKmh > (Double(nearestCam.speedLimitKmh) + tol)

                // Item #5 Strict Rule: Each enforcement camera ID is announced STRICTLY ONCE!
                let alreadyAnnounced = (announcedCameraCoords[nearestCam.id] != nil)
                if !alreadyAnnounced && (!deferCameraForImminentP2 || nearestCam.camType == 4) {
                    announcedCameraCoords[nearestCam.id] = nearestCam.coordinate
                    activeAnnouncedCamera = nearestCam
                    if nearestCam.camType == 4 {
                        // Bug #53 Fix: Section Speed Start Gate approaching uses P2 protected so overspeed NEVER suppresses it!
                        let distTok = NavVoiceGuidanceEngine.distancePrefixToken(forMeters: nearestCam.distanceMeters, pauseAfter: true)
                        var tokens: [NKVoiceToken] = [
                            distTok,
                            NKVoiceToken(slotID: 700804, text: "有區間測速起點", pauseAfter: nearestCam.speedLimitKmh > 0)
                        ]
                        if nearestCam.speedLimitKmh > 0 {
                            let limitSlot = Self.speedLimitVoiceSlot(forKmh: nearestCam.speedLimitKmh)
                            tokens.append(NKVoiceToken(slotID: limitSlot, text: "限速 \(nearestCam.speedLimitKmh) 公里", pauseAfter: false))
                        }
                        audioManager.enqueueSafetyTokens(tokens, priority: .p2PreManeuver, protected: true)
                    } else if nearestCam.category == 6 || nearestCam.camType == 6 {
                        // Bug #61 Fix: Speak exact official AI tech-enforcement violation item decoded from net.camera!
                        var tokens: [NKVoiceToken] = []
                        if nearestCam.distanceMeters >= 70.0 {
                            tokens.append(NavVoiceGuidanceEngine.distancePrefixToken(forMeters: nearestCam.distanceMeters, pauseAfter: true))
                        }
                        if nearestCam.techItemCount == 1 && !nearestCam.techItemsText.isEmpty {
                            tokens.append(NKVoiceToken(slotID: 700806, text: "有科技執法取締", pauseAfter: true))
                            tokens.append(NKVoiceToken(slotID: nil, text: nearestCam.techItemsText, pauseAfter: false))
                        } else if nearestCam.techItemCount >= 2 {
                            tokens.append(NKVoiceToken(slotID: 700806, text: "有多種科技執法取締", pauseAfter: false))
                        } else {
                            tokens.append(NKVoiceToken(slotID: 700806, text: NKVoiceSlotCatalog.defaultText(for: 700806), pauseAfter: false))
                        }
                        audioManager.enqueueSafetyTokens(tokens, priority: .p3Preview)
                    } else {
                        // Bug #60 Fix: Speak exact enforcement type name matching net.camera b12!
                        let camSlot: UInt32
                        if nearestCam.category == 2 {
                            camSlot = 700804 // 有區間測速
                        } else if nearestCam.category == 1 {
                            camSlot = 700801 // 常有員警取締超速
                        } else if nearestCam.category == 7 || nearestCam.camType == 2 {
                            camSlot = 700805 // 有闖紅燈照相
                        } else if nearestCam.category == 3 || nearestCam.camType == 3 {
                            camSlot = 700803 // 有闖紅燈兼測速照相
                        } else if nearestCam.speedLimitKmh == 0 {
                            camSlot = 700806 // 有科技執法
                        } else {
                            camSlot = 700800 // 有固定測速照相
                        }

                        var tokens: [NKVoiceToken] = []
                        if nearestCam.distanceMeters >= 70.0 {
                            tokens.append(NavVoiceGuidanceEngine.distancePrefixToken(forMeters: nearestCam.distanceMeters, pauseAfter: true))
                        }
                        tokens.append(NKVoiceToken(
                            slotID: camSlot,
                            text: NKVoiceSlotCatalog.defaultText(for: camSlot),
                            pauseAfter: nearestCam.speedLimitKmh > 0
                        ))
                        if nearestCam.speedLimitKmh > 0 {
                            let limitSlot = Self.speedLimitVoiceSlot(forKmh: nearestCam.speedLimitKmh)
                            tokens.append(NKVoiceToken(slotID: limitSlot, text: "限速 \(nearestCam.speedLimitKmh) 公里", pauseAfter: false))
                        }
                        audioManager.enqueueSafetyTokens(tokens, priority: .p3Preview)
                    }
                } else if themeManager.enableOverspeedWarning && exceedsWithTol && nearestCam.camType != 4 {
                    if sample.timestamp - lastOverspeedVoiceTimestamp >= 15.0 {
                        lastOverspeedVoiceTimestamp = sample.timestamp
                        audioManager.enqueueSafetyTokens(
                            [NKVoiceToken(slotID: 700006, text: NKVoiceSlotCatalog.defaultText(for: 700006), pauseAfter: false)],
                            priority: .p2PreManeuver
                        )
                    }
                }
            }
        }

        var gateEvents: [NKVirtualGateEvent] = []
        if let prev = previousSample, driveMode != .idle {
            gateEvents = await routingClient.evaluateVirtualGate(
                from: prev.coordinate,
                prevTime: prev.timestamp,
                prevSpeedKmh: prev.speedKmh,
                to: currentCoordinate,
                currTime: sample.timestamp,
                currSpeedKmh: currentSpeedKmh
            )
            tripRecorder.recordSample(
                sample: sample,
                roadLayer: isOnElevatedRoad ? 1 : 0,
                virtualGateEvents: gateEvents
            )
        }
        updateSectionSpeedZoneMonitor(
            rawCams: rawCams,
            gateEvents: gateEvents,
            snap: effectiveSnap,
            timestamp: sample.timestamp
        )

        // Req #52 & #53 (v1.0.24): Highest-Priority `P0` Continuous Overspeed Beep
        // Sounds continuously whenever:
        //  (A) Approaching a speed-enforced camera (`camType != 4`, `speedLimitKmh > 0`) above `limit + tolerance`, OR
        //  (B) Approaching the end of an active Section Speed zone (`remainingMeters <= max(350m, v * 12s)`) while
        //      average speed still exceeds `limit + tolerance`!
        let overspeedTol = Double(themeManager.overspeedToleranceKmh)
        let fixedCamOverspeedBeep: Bool = driveMode != .idle && driveMode != .routePreview &&
            themeManager.enableOverspeedWarning &&
            (approachingCameras.first.map { cam in
                cam.speedLimitKmh > 0 && cam.camType != 4 &&
                cam.distanceMeters <= dynamicCamDist &&
                currentSpeedKmh > (Double(cam.speedLimitKmh) + overspeedTol)
            } ?? false)
        let sectionEndOverspeedBeep: Bool = {
            guard driveMode != .idle && driveMode != .routePreview,
                  themeManager.enableOverspeedWarning,
                  let zone = activeSectionSpeedZone,
                  zone.speedLimitKmh > 0,
                  zone.traveledMeters >= 120.0,
                  zone.averageSpeedKmh > (Double(zone.speedLimitKmh) + overspeedTol) else {
                return false
            }
            let endWarnDist = max(350.0, camSpeedMps * 12.0)
            return zone.remainingMeters <= endWarnDist
        }()
        audioManager.setContinuousOverspeedAlarm(active: fixedCamOverspeedBeep || sectionEndOverspeedBeep)

        previousSample = sample

        // Update Dynamic Island & Lock Screen Live Activity in Cruise Radar mode only when moving or alerting!
        if driveMode == .cruiseRadar &&
           (!approachingCameras.isEmpty || activeSectionSpeedZone != nil || currentSpeedKmh >= 8.0) {
            let camText: String? = approachingCameras.first.map { cam in
                "\(cam.categoryLabel) \(Int(cam.distanceMeters))m"
            }
            NavLiveActivityController.shared.startOrUpdate(
                destination: "測速守護",
                modeLabel: "巡航測速",
                nextRoad: currentRoadName,
                maneuverSymbol: "shield.checkered",
                distanceMeters: Int(approachingCameras.first?.distanceMeters ?? 0),
                etaMinutes: 0,
                speedKmh: Int(currentSpeedKmh.rounded()),
                speedLimitKmh: approachingCameras.first?.speedLimitKmh ?? currentSpeedLimitKmh,
                cameraAlertText: camText
            )
        }

        // 3. Exact Point-to-Segment Projection, Live ETA Countdown & Debounced Reroute (DEF-04 & DEF-06)
        guard driveMode == .activeNavigation, let route = activeRoute, route.coordinates.count >= 2 else { return }

        let proj = Self.projectAlongPolyline(
            point: currentCoordinate,
            polyline: route.coordinates,
            hintIndex: activePolylineSegmentIndex,
            headingDegrees: effectiveHeadingHint ?? currentHeading
        )
        activePolylineSegmentIndex = proj.segmentIndex
        activePolylineSegmentFraction = proj.segmentFraction

        // Bug #47 Fix: Decisive off-route detection when snapped onto a non-route road link OR > 42m off polyline,
        // and lock reroute `startLayer` to the driver's actual current elevated/surface layer so viaducts (e.g. 台64)
        // NEVER reroute onto the surface road underneath!
        let snappedOffRouteLink: Bool = {
            guard let snap = effectiveSnap, !route.linkIDs.isEmpty, snap.distanceMeters <= 22.0 else { return false }
            return !route.linkIDs.contains(snap.globalLinkID) && proj.perpendicularDistanceMeters > 20.0
        }()
        let isClearlyOffRoute = (proj.perpendicularDistanceMeters > 42.0) || snappedOffRouteLink
        let requiredOffRouteSamples = snappedOffRouteLink ? 2 : 3

        if !isSimulating && !isInTunnel && sample.speedKmh > 8.0 && isClearlyOffRoute {
            consecutiveOffRouteSamples += 1
            if consecutiveOffRouteSamples >= requiredOffRouteSamples &&
               !isRerouting &&
               (sample.timestamp - lastRerouteTimestamp) >= 4.0,
               let dest = destinationCoordinate {
                isRerouting = true
                lastRerouteTimestamp = sample.timestamp
                consecutiveOffRouteSamples = 0
                // Req #26 Fix: Reroute prompt ("偏離行程，重新規劃路線") is OFF by default; only speak if user enabled it!
                if themeManager.enableVoiceGuidance && themeManager.enableRerouteVoicePrompt {
                    audioManager.enqueuePrompt(slotID: 900013)
                }
                // Bug #23 + #47 Fix: Preserve actual elevated/surface layer on reroute so viaduct stays on viaduct!
                var reroutePrefs = preferences
                if reroutePrefs.startLayer == .automatic, let snap = effectiveSnap {
                    if snap.isElevated {
                        reroutePrefs.startLayer = .elevatedOnly
                    } else if snap.laneLabel == "快車道" {
                        reroutePrefs.startLayer = .fastLaneOnly
                    } else if snap.laneLabel == "慢車道" {
                        reroutePrefs.startLayer = .slowLaneOnly
                    } else {
                        reroutePrefs.startLayer = .surfaceOnly
                    }
                }
                let rerouteBufferM = max(45.0, (currentSpeedKmh / 3.6) * 3.0)
                if let rerouted = await computeMultiLegRoute(
                    from: currentCoordinate,
                    waypoints: waypoints,
                    to: dest,
                    originHeadingDegrees: currentHeading,
                    preferences: reroutePrefs,
                    strategyLabel: "偏航重算",
                    isReroute: true,
                    rerouteBufferMeters: rerouteBufferM
                ) {
                    applyNewActiveRoute(rerouted)
                }
                isRerouting = false
                return
            }
        } else {
            consecutiveOffRouteSamples = 0
        }

        if proj.segmentIndex + 1 < cumulativeRemainingMeters.count {
            let remFromNextVtx = cumulativeRemainingMeters[proj.segmentIndex + 1]
            let remOnCurSeg = (1.0 - proj.segmentFraction) * proj.segmentLengthMeters
            let updatedRemDist = max(0.0, remFromNextVtx + remOnCurSeg)
            remainingDistanceMeters = updatedRemDist

            let totalDist = max(1.0, route.totalDistanceMeters)
            let progressRatio = updatedRemDist / totalDist
            remainingDurationSeconds = max(0.0, route.expectedTravelTimeSeconds * progressRatio)
        }

        // Req #50 (v1.0.24): Auto-advance completed intermediate waypoint when arriving within 45m
        if let nextWP = waypoints.first,
           Self.planarApproxDistanceMeters(currentCoordinate, nextWP.coordinate) <= 45.0 {
            waypoints.removeFirst()
            if themeManager.enableVoiceGuidance {
                audioManager.enqueueNavigationTokens(
                    [NKVoiceToken(slotID: 900018, text: NKVoiceSlotCatalog.defaultText(for: 900018), pauseAfter: false)],
                    priority: .p1Arrival,
                    allowSoftYield: false
                )
            }
        }

        guard !route.steps.isEmpty else { return }
        while currentStepIndex + 1 < route.steps.count {
            let step = route.steps[currentStepIndex]
            let radialDist = Self.planarApproxDistanceMeters(currentCoordinate, step.coordinate)
            let isTurn = Self.isTurningManeuver(step.maneuver)
            let passedStep: Bool
            if isTurn {
                // Bug #42 Fix: Never advance a turning step while waiting/stopped at an intersection or before
                // the vehicle actually completes the turn onto the outgoing leg!
                let outgoingBrg = Self.outgoingStepBearing(polyline: route.coordinates, vertexIndex: step.polylineVertexIndex)
                let headingAligned = outgoingBrg.map { Self.angleDifferenceDegrees(currentHeading, $0) <= 52.0 } ?? false
                let clearlyPastIntersection = (proj.segmentIndex >= step.polylineVertexIndex + 2) ||
                                              (proj.segmentIndex > step.polylineVertexIndex && proj.segmentFraction >= 0.45)
                let isMoving = (currentSpeedKmh >= 5.0 || isSimulating)
                let completedTurnAlongPolyline = clearlyPastIntersection ||
                    (isMoving && proj.segmentIndex > step.polylineVertexIndex && headingAligned)
                let allowTurnRadialShortcut = (step.maneuver != .uTurn &&
                                               step.maneuver != .sharpLeft &&
                                               step.maneuver != .sharpRight &&
                                               isMoving &&
                                               headingAligned &&
                                               proj.segmentIndex >= step.polylineVertexIndex &&
                                               radialDist < 12.0)
                passedStep = completedTurnAlongPolyline || allowTurnRadialShortcut
            } else {
                let passedAlongPolyline = (proj.segmentIndex > step.polylineVertexIndex) ||
                                          (proj.segmentIndex == step.polylineVertexIndex && proj.segmentFraction > 0.65)
                let allowRadialShortcut = (proj.segmentIndex + 2 >= step.polylineVertexIndex && radialDist < 16.0)
                passedStep = passedAlongPolyline || allowRadialShortcut
            }
            if passedStep {
                let completedIdx = currentStepIndex
                currentStepIndex += 1
                loadedJunctionImageName = nil
                dismissedJunctionImageName = nil
                activeJunctionImage = nil
                // Bug #86 Defense-in-Depth: If a delayed P2/P3 prompt for the just-completed turn is still speaking
                // (e.g. "左轉") after the HUD already flipped to the next maneuver (e.g. "右轉"), cancel it immediately!
                if let spokenIdx = lastSpokenRouteStepIndex, spokenIdx <= completedIdx {
                    audioManager.cancelStaleNavigationPrompt()
                    lastSpokenRouteStepIndex = nil
                }
            } else {
                break
            }
        }

        let step = route.steps[min(currentStepIndex, route.steps.count - 1)]
        let stepVtx = min(step.polylineVertexIndex, max(0, cumulativeRemainingMeters.count - 1))
        let rawDistToTurn: Double
        if stepVtx < cumulativeRemainingMeters.count {
            rawDistToTurn = max(0.0, remainingDistanceMeters - cumulativeRemainingMeters[stepVtx])
        } else {
            rawDistToTurn = Self.planarApproxDistanceMeters(currentCoordinate, step.coordinate)
        }
        // Bug #19 Fix: Compensate for urban intersection stop-line (~14m) + GPS filter lag (~0.85s) so HUD & voice never read high!
        let speedMps = max(0.0, currentSpeedKmh / 3.6)
        let isHighwayStep = (step.roadFRC <= 1)
        let stopLineOffset: Double = (isHighwayStep || step.maneuver == .arrive) ? 0.0 : 14.0
        let gpsLagPredictM: Double = (currentSpeedKmh >= 10.0 && !isSimulating) ? (speedMps * 0.85) : 0.0
        let distToStopLine = max(0.0, rawDistToTurn - stopLineOffset - gpsLagPredictM)
        distanceToNextManeuverMeters = distToStopLine

        // Spec-Compliant Navigation Voice State Machine (`INIT_CHECK -> PREVIEW -> PRE_MANEUVER -> WAIT_COMPLETE -> POST_MANEUVER -> ARRIVED`)
        if let voiceEmission = voiceGuidanceEngine.evaluateTick(
            remainingDistanceToStep: { vStep in
                let vIdx = min(max(0, vStep.polylineVertexIndex), max(0, cumulativeRemainingMeters.count - 1))
                let rawRem: Double
                if vIdx < cumulativeRemainingMeters.count {
                    rawRem = max(0.0, remainingDistanceMeters - cumulativeRemainingMeters[vIdx])
                } else {
                    rawRem = Self.planarApproxDistanceMeters(currentCoordinate, route.steps[min(vStep.routeStepIndex, route.steps.count - 1)].coordinate)
                }
                let vStopOffset: Double = (vStep.roadFRC <= 1 || vStep.isDestination) ? 0.0 : 14.0
                return max(0.0, rawRem - vStopOffset - gpsLagPredictM)
            },
            currentRouteStepIndex: currentStepIndex,
            signalContextForStep: { vStep in
                self.computeSignalAheadContext(for: vStep, in: route, currentSegIndex: proj.segmentIndex)
            },
            speedKmh: currentSpeedKmh,
            timestamp: sample.timestamp
        ) {
            if themeManager.enableVoiceGuidance {
                let pTag: String
                switch voiceEmission.priority {
                case .p1Arrival: pTag = "P1"
                case .p2PreManeuver: pTag = "P2"
                case .p3Preview: pTag = "P3"
                case .p4PostManeuver: pTag = "P4"
                }
                lastVoiceDebugSummary = "[\(pTag)] \(voiceEmission.renderedDefaultText)"
                if voiceGuidanceEngine.activeIndex < voiceGuidanceEngine.steps.count {
                    lastSpokenRouteStepIndex = voiceGuidanceEngine.steps[voiceGuidanceEngine.activeIndex].routeStepIndex
                }
                // Req #51: Allow soft clause-boundary yielding unless arrival or critically close (< 40m) to turn!
                let allowSoftYield = (voiceEmission.priority != .p1Arrival) && (distToStopLine > 40.0)
                audioManager.enqueueNavigationTokens(
                    voiceEmission.tokens,
                    priority: voiceEmission.priority,
                    allowSoftYield: allowSoftYield
                )
            }
        }

        // Bug #2B, SWUI-01 & New Req #3 Fix: Compound Entryinfo.dat popup triggers 420m before FIRST fork
        // and stays displayed until passing the FINAL exit fork (`junctionEndVertexIndex`)!
        if !themeManager.enableJunctionRealViewPopup {
            if activeJunctionImage != nil {
                loadedJunctionImageName = nil
                activeJunctionImage = nil
            }
        } else {
            var candidateJunctionImg: (name: String, isRealImage: Bool)?
            let prefersNightImg = themeManager.selectedPreset.prefersDarkMap || themeManager.isTunnelDarkActive
            let peekStart = max(0, currentStepIndex - 1)
            let peekEnd = min(route.steps.count - 1, currentStepIndex + 2)
            if peekStart <= peekEnd {
                for sIdx in peekStart...peekEnd {
                    let s = route.steps[sIdx]
                    let chosen: (name: String, isRealImage: Bool)?
                    if let img = s.junctionImageName {
                        chosen = (img, false)
                    } else if let ri = prefersNightImg ? (s.realImageNight ?? s.realImageDay) : (s.realImageDay ?? s.realImageNight) {
                        chosen = (ri, true)
                    } else {
                        chosen = nil
                    }
                    guard let picked = chosen else { continue }
                    let startVtx = min(s.polylineVertexIndex, max(0, cumulativeRemainingMeters.count - 1))
                    let endVtx = min(max(s.polylineVertexIndex, s.junctionEndVertexIndex), max(0, cumulativeRemainingMeters.count - 1))
                    let distToFirstFork = (startVtx < cumulativeRemainingMeters.count)
                        ? (remainingDistanceMeters - cumulativeRemainingMeters[startVtx])
                        : Self.planarApproxDistanceMeters(currentCoordinate, s.coordinate)
                    let distToFinalFork = (endVtx < cumulativeRemainingMeters.count)
                        ? (remainingDistanceMeters - cumulativeRemainingMeters[endVtx])
                        : distToFirstFork
                    // Bug #49 Fix: Show junction real-view popup at 260m on highways/expressways or 160m on surface streets
                    let maxPopupDist: Double = (s.roadFRC <= 1) ? 260.0 : 160.0
                    if distToFirstFork <= maxPopupDist && distToFinalFork >= 12.0 {
                        candidateJunctionImg = picked
                        break
                    }
                }
            }
            if let picked = candidateJunctionImg, picked.name != dismissedJunctionImageName {
                if loadedJunctionImageName != picked.name {
                    loadedJunctionImageName = picked.name
                    let pngData: Data?
                    if picked.isRealImage {
                        pngData = await routingClient.realImagePngData(named: picked.name)
                    } else {
                        pngData = await routingClient.junctionImagePngData(named: picked.name, underpass: false)
                    }
                    if let pngData, let decoded = UIImage(data: pngData) {
                        activeJunctionImage = decoded
                    } else {
                        activeJunctionImage = nil
                    }
                }
            } else if activeJunctionImage != nil {
                loadedJunctionImageName = nil
                activeJunctionImage = nil
            }
        }

        let camBadge: String? = approachingCameras.first.flatMap { cam in
            cam.distanceMeters <= dynamicCamDist ? "\(cam.categoryLabel) \(Int(cam.distanceMeters))m" : nil
        }
        NavLiveActivityController.shared.startOrUpdate(
            destination: destinationName,
            modeLabel: "導航中",
            nextRoad: step.roadName,
            maneuverSymbol: step.maneuver.sfSymbolName,
            distanceMeters: Int(distToStopLine),
            etaMinutes: max(1, Int(remainingDurationSeconds / 60)),
            speedKmh: Int(currentSpeedKmh.rounded()),
            speedLimitKmh: currentSpeedLimitKmh,
            cameraAlertText: camBadge
        )
    }

    private static func distanceVoiceSlot(forMeters meters: Double) -> UInt32? {
        if meters >= 1750.0 { return 302000 } // 兩公里後
        if meters >= 1250.0 { return 301500 } // 一點五公里後
        if meters >= 950.0  { return 301000 } // 一公里後
        if meters >= 850.0  { return 300900 } // 九百公尺後
        if meters >= 750.0  { return 300800 } // 八百公尺後
        if meters >= 650.0  { return 300700 } // 七百公尺後
        if meters >= 550.0  { return 300600 } // 六百公尺後
        if meters >= 450.0  { return 300500 } // 五百公尺後
        if meters >= 350.0  { return 300400 } // 四百公尺後
        if meters >= 250.0  { return 300300 } // 三百公尺後
        if meters >= 175.0  { return 300220 } // 兩百公尺後
        if meters >= 125.0  { return 300215 } // 一百五十公尺後
        if meters >= 70.0   { return 300210 } // 一百公尺後
        return nil
    }

    private static func midTurnDistanceVoiceSlot(forMeters meters: Double) -> UInt32? {
        // Bug #19 Fix: Conservative floor thresholds so spoken meters never overestimate true turn distance
        if meters >= 185.0 { return 300220 }       // 兩百公尺後
        if meters >= 135.0 { return 300215 }       // 一百五十公尺後
        if meters >= 85.0  { return 300210 }       // 一百公尺後
        return nil
    }

    private func updateSectionSpeedZoneMonitor(
        rawCams: [NKSpeedCameraAlert],
        gateEvents: [NKVirtualGateEvent],
        snap: NKRoadSnapInfo?,
        timestamp: TimeInterval
    ) {
        guard driveMode != .idle else {
            activeSectionSpeedZone = nil
            pendingSectionStartCam = nil
            sawSectionEndGateAhead = false
            announcedSectionEndApproaching = false
            return
        }

        // Bug #39 + #43/#44 Fix: Track ONLY verified net.camera Section Speed START gates (camType == 4 with paired endCameraID > 0)
        if activeSectionSpeedZone == nil,
           let startCandidate = rawCams.first(where: {
               $0.camType == 4 && $0.endCameraID > 0 && $0.extraZoneLengthMeters > 0 && $0.distanceMeters <= 120.0
           }) {
            pendingSectionStartCam = startCandidate
        }

        // Bug #43 & #44 Fix: Strictly stay active from Start Gate until paired End Gate (camType == 5) is crossed!
        if var zone = activeSectionSpeedZone {
            let endCam = rawCams.first(where: { $0.id == zone.endCameraID })
            if endCam != nil {
                sawSectionEndGateAhead = true
            }
            if let endC = endCam,
               endC.distanceMeters <= 250.0,
               !announcedSectionEndApproaching,
               themeManager.enableVoiceGuidance {
                announcedSectionEndApproaching = true
                audioManager.enqueueSafetyTokens(
                    [NKVoiceToken(slotID: 800402, text: NKVoiceSlotCatalog.defaultText(for: 800402), pauseAfter: false)],
                    priority: .p3Preview
                )
            }

            let crossedEndGate = zone.endCameraID > 0 && gateEvents.contains(where: { $0.cameraID == zone.endCameraID })
            let nearEndGateCam = (endCam?.distanceMeters ?? 9999.0) <= 15.0
            let passedEndGate = sawSectionEndGateAhead && endCam == nil && (currentSpeedKmh >= 5.0 || isSimulating)
            let corridorTimeout = sectionTraveledMeters >= Double(zone.zoneLengthMeters) + 500.0
            if crossedEndGate || nearEndGateCam || passedEndGate || corridorTimeout {
                if (crossedEndGate || nearEndGateCam || passedEndGate) && themeManager.enableVoiceGuidance {
                    // Bug #54 Fix: Protected spoken end-gate announcement ONLY (cannot be eaten by next prompt!)
                    audioManager.enqueueSafetyTokens(
                        [NKVoiceToken(slotID: 800403, text: NKVoiceSlotCatalog.defaultText(for: 800403), pauseAfter: false)],
                        priority: .p2PreManeuver,
                        protected: true
                    )
                }
                activeSectionSpeedZone = nil
                pendingSectionStartCam = nil
                sectionLastCoord = nil
                sawSectionEndGateAhead = false
                announcedSectionEndApproaching = false
                return
            }

            if let prevC = sectionLastCoord {
                let delta = min(150.0, Self.planarApproxDistanceMeters(prevC, currentCoordinate))
                sectionTraveledMeters += delta
            }
            sectionLastCoord = currentCoordinate
            let elapsed = max(0.5, timestamp - sectionStartTimestamp)
            zone.traveledMeters = sectionTraveledMeters
            zone.elapsedSeconds = elapsed
            zone.averageSpeedKmh = (sectionTraveledMeters / elapsed) * 3.6
            if let endC = endCam {
                zone.remainingMeters = max(0.0, endC.distanceMeters)
            } else {
                zone.remainingMeters = max(0.0, Double(zone.zoneLengthMeters) - sectionTraveledMeters)
            }

            // Req #53 (v1.0.24): Section Speed Overspeed Target Recovery Speed Calculation & Adaptive Voice Reminder
            // When averageSpeedKmh > speedLimit + tolerance (after >=120m & >=5s to avoid gate entry noise),
            // compute exact remaining-corridor max speed so final average returns <= speedLimit, strictly floored
            // to a multiple of 10 km/h ("可報低不可報高")!
            let tol = Double(themeManager.overspeedToleranceKmh)
            let isAvgOverGrace = themeManager.enableOverspeedWarning &&
                zone.speedLimitKmh > 0 &&
                zone.traveledMeters >= 120.0 &&
                elapsed >= 5.0 &&
                zone.averageSpeedKmh > (Double(zone.speedLimitKmh) + tol)

            if isAvgOverGrace {
                let remM = max(1.0, zone.remainingMeters)
                let totalEffM = zone.traveledMeters + remM
                let minLegalTimeSec = totalEffM / (Double(zone.speedLimitKmh) / 3.6)
                let remTimeBudgetSec = minLegalTimeSec - elapsed
                let rawTargetKmh = (remTimeBudgetSec > 1.0) ? ((remM / remTimeBudgetSec) * 3.6) : 10.0
                let floored10 = max(10, Int(floor(rawTargetKmh / 10.0)) * 10)
                let targetKmh = min(max(10, zone.speedLimitKmh - 10), floored10)
                zone.recommendedTargetSpeedKmh = targetKmh

                // Adaptive cadence: repeat every 20s while overspeeding, or earlier after 10s if target drops another >=10 km/h
                let sinceLast = timestamp - lastSectionOverspeedVoiceTimestamp
                let tierDropped = lastSectionTargetSpeedKmh.map { targetKmh <= ($0 - 10) } ?? false
                let shouldSpeakNow = (lastSectionOverspeedVoiceTimestamp == 0) ||
                    (sinceLast >= 20.0) ||
                    (tierDropped && sinceLast >= 10.0)
                if shouldSpeakNow && themeManager.enableVoiceGuidance {
                    lastSectionOverspeedVoiceTimestamp = timestamp
                    lastSectionTargetSpeedKmh = targetKmh
                    let msg = "區間均速超速，接下來請降速至 \(targetKmh) 公里以下"
                    audioManager.enqueueSafetyTokens(
                        [NKVoiceToken(slotID: nil, text: msg, pauseAfter: false)],
                        priority: .p2PreManeuver,
                        protected: true
                    )
                }
            } else {
                zone.recommendedTargetSpeedKmh = nil
            }

            activeSectionSpeedZone = zone
            return
        }

        // Bug #39 Fix: Require a verified pending camType == 4 Section Speed Start Gate before entering!
        guard let pending = pendingSectionStartCam,
              pending.camType == 4,
              pending.endCameraID > 0,
              pending.extraZoneLengthMeters > 0 else {
            return
        }

        // Entry trigger 1: Virtual gate crossing physically near the verified Section Speed Start Gate
        if gateEvents.contains(where: { ev in
            Self.planarApproxDistanceMeters(
                pending.coordinate,
                CLLocationCoordinate2D(latitude: ev.latitude, longitude: ev.longitude)
            ) <= 40.0
        }) {
            startSectionSpeedZone(
                startCameraID: pending.id,
                endCameraID: pending.endCameraID,
                speedLimitKmh: pending.speedLimitKmh > 0 ? pending.speedLimitKmh : (snap?.speedLimitKmh ?? 0),
                zoneLengthMeters: pending.extraZoneLengthMeters,
                roadName: pending.roadName.isEmpty ? currentRoadName : pending.roadName,
                coordinate: pending.coordinate,
                timestamp: timestamp
            )
            pendingSectionStartCam = nil
            return
        }

        // Entry trigger 2: Pending start gate crossed closely (<= 15m or just dropped behind vehicle)
        let stillAhead = rawCams.contains(where: { $0.id == pending.id })
        let veryClose = pending.distanceMeters <= 15.0
        let justPassed = !stillAhead && Self.planarApproxDistanceMeters(currentCoordinate, pending.coordinate) <= 85.0 && (currentSpeedKmh >= 5.0 || isSimulating)
        if veryClose || justPassed {
            startSectionSpeedZone(
                startCameraID: pending.id,
                endCameraID: pending.endCameraID,
                speedLimitKmh: pending.speedLimitKmh > 0 ? pending.speedLimitKmh : (snap?.speedLimitKmh ?? 0),
                zoneLengthMeters: pending.extraZoneLengthMeters,
                roadName: pending.roadName.isEmpty ? currentRoadName : pending.roadName,
                coordinate: pending.coordinate,
                timestamp: timestamp
            )
            pendingSectionStartCam = nil
        }
    }

    private func startSectionSpeedZone(
        startCameraID: Int32,
        endCameraID: Int32,
        speedLimitKmh: Int,
        zoneLengthMeters: Int,
        roadName: String,
        coordinate: CLLocationCoordinate2D,
        timestamp: TimeInterval
    ) {
        sectionStartTimestamp = timestamp
        sectionTraveledMeters = 0.0
        sectionLastCoord = currentCoordinate
        sawSectionEndGateAhead = false
        announcedSectionEndApproaching = false
        lastSectionOverspeedVoiceTimestamp = 0
        lastSectionTargetSpeedKmh = nil
        activeSectionSpeedZone = NKSectionSpeedZoneState(
            startCameraID: startCameraID,
            endCameraID: endCameraID,
            speedLimitKmh: speedLimitKmh,
            zoneLengthMeters: zoneLengthMeters,
            roadName: roadName,
            traveledMeters: 0.0,
            elapsedSeconds: 0.5,
            averageSpeedKmh: currentSpeedKmh,
            remainingMeters: Double(zoneLengthMeters),
            coordinate: coordinate
        )
        // Bug #43 + #53 Fix: Protected Section Speed Start Gate announcement so it is NEVER silenced or dropped
        if themeManager.enableVoiceGuidance {
            var tokens: [NKVoiceToken] = [
                NKVoiceToken(slotID: 800401, text: NKVoiceSlotCatalog.defaultText(for: 800401), pauseAfter: speedLimitKmh > 0)
            ]
            if speedLimitKmh > 0 {
                let limitSlot = Self.speedLimitVoiceSlot(forKmh: speedLimitKmh)
                tokens.append(NKVoiceToken(slotID: limitSlot, text: "限速 \(speedLimitKmh) 公里", pauseAfter: false))
            }
            audioManager.enqueueSafetyTokens(tokens, priority: .p2PreManeuver, protected: true)
        }
        // Clear pending Start Gate lock so downstream cameras inside the corridor don't stay blocked
        if activeAnnouncedCamera?.id == startCameraID {
            activeAnnouncedCamera = nil
        }
    }

    /// Req #22 Helper: Computes exact count, distance to 1st upcoming traffic light, and spacing between last two lights.
    private func computeSignalAheadContext(
        for vStep: NKVoiceGuidanceStep,
        in route: NKCalculatedRoute,
        currentSegIndex: Int
    ) -> NKSignalAheadContext {
        let lights = route.trafficLightVertexIndices.filter { vIdx in
            vIdx > currentSegIndex && vIdx <= vStep.polylineVertexIndex + 1
        }
        guard !lights.isEmpty else {
            return NKSignalAheadContext(countAhead: 0)
        }
        let maxIdx = max(0, cumulativeRemainingMeters.count - 1)
        let firstVtx = min(lights.first!, maxIdx)
        let distToFirst: Double = (firstVtx < cumulativeRemainingMeters.count)
            ? max(0.0, remainingDistanceMeters - cumulativeRemainingMeters[firstVtx])
            : 9999.0
        var spacingLastTwo: Double = 9999.0
        if lights.count >= 2 {
            let secondLastVtx = min(lights[lights.count - 2], maxIdx)
            let lastVtx = min(lights[lights.count - 1], maxIdx)
            if secondLastVtx < cumulativeRemainingMeters.count && lastVtx < cumulativeRemainingMeters.count {
                spacingLastTwo = max(0.0, cumulativeRemainingMeters[secondLastVtx] - cumulativeRemainingMeters[lastVtx])
            }
        }
        return NKSignalAheadContext(
            countAhead: lights.count,
            distToFirstLightMeters: distToFirst,
            spacingBetweenLastTwoLightsMeters: spacingLastTwo
        )
    }

    /// Bug #38 (2) + #53 Fix: Show enforcement visually early on HUD, but defer spoken warning until entering that
    /// enforced corridor — while ALWAYS allowing verified Section Speed Start Gates (`camType == 4`) and intersection cameras!
    private static func shouldSpeakEnforcementAlert(for cam: NKSpeedCameraAlert, snap: NKRoadSnapInfo?) -> Bool {
        if cam.camType == 4 || cam.category == 3 || cam.category == 6 || cam.category == 7 ||
           cam.camType == 2 || cam.camType == 3 || cam.camType == 6 {
            return true
        }
        guard let snap else { return false }
        if cam.globalLinkID != 0 && cam.globalLinkID == snap.globalLinkID {
            return true
        }
        let camBase = normalizeRoadBaseName(cam.roadName)
        let snapBase = normalizeRoadBaseName(snap.roadName)
        if !camBase.isEmpty && !snapBase.isEmpty {
            return camBase == snapBase || camBase.contains(snapBase) || snapBase.contains(camBase)
        }
        // Fallback when legacy camera record lacks road_name
        return cam.distanceMeters <= 250.0
    }

    private static func normalizeRoadBaseName(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["快車道", "慢車道", "高架道", "高架", "平面", "(高架)", "一段", "二段", "三段", "四段", "五段", "六段", "七段", "八段", "九段", "十段"] {
            if s.hasSuffix(suffix) && s.count > suffix.count {
                s.removeLast(suffix.count)
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func laneEntrySuffix(for step: NKRouteStep) -> String? {
        if step.entersFastLane { return "進入快車道" }
        if step.entersSlowLane { return "進入慢車道" }
        return nil
    }

    private static func advanceDistanceSpeechText(forMeters meters: Double, isHighway: Bool) -> String? {
        if isHighway {
            if meters >= 720.0 { return "800公尺後" }
            if meters >= 620.0 { return "700公尺後" }
            if meters >= 520.0 { return "600公尺後" }
            if meters >= 420.0 { return "500公尺後" }
            if meters >= 320.0 { return "400公尺後" }
            if meters >= 220.0 { return "300公尺後" }
            return "200公尺後"
        }
        if meters >= 250.0 { return "300公尺後" }
        if meters >= 175.0 { return "200公尺後" }
        if meters >= 125.0 { return "150公尺後" }
        return "100公尺後"
    }

    private static func postTurnDistanceSpeechText(forMeters meters: Double) -> String {
        if meters >= 1950.0 {
            let km = (meters / 100.0).rounded() / 10.0
            return String(format: "%.1f公里後", km)
        }
        if meters >= 1000.0 {
            let km = (meters / 100.0).rounded() / 10.0
            if Swift.abs(km - 1.0) < 0.05 { return "1公里後" }
            return String(format: "%.1f公里後", km)
        }
        let rounded100 = max(100, Int((meters / 100.0).rounded() * 100))
        return "\(rounded100)公尺後"
    }

    private static func buildNextStepPostTurnPhrase(
        step: NKRouteStep,
        distanceMeters: Double,
        isHighway: Bool
    ) -> String {
        let distText = postTurnDistanceSpeechText(forMeters: distanceMeters)
        let action = turnActionSpeechText(for: step)
        let laneEntry = laneEntrySuffix(for: step).map { "，然後，\($0)" } ?? ""
        if distanceMeters <= (isHighway ? 700.0 : 300.0),
           let laneText = laneGuidanceText(laneCount: step.laneCount, mask: step.recommendedLaneMask) {
            return "\(distText)，\(laneText)，\(action)\(laneEntry)"
        }
        return "\(distText)，\(action)\(laneEntry)"
    }

    private static func midTurnDistanceSpeechText(forMeters meters: Double) -> String? {
        if meters >= 185.0 { return "200公尺後" }
        if meters >= 135.0 { return "150公尺後" }
        if meters >= 85.0  { return "100公尺後" }
        return nil
    }

    /// New Req #11: Generates authentic Naviking lane-guidance phrases (verified against `libKwEngine.so`).
    public static func laneGuidanceText(laneCount: UInt8, mask: UInt8) -> String? {
        guard laneCount >= 2, mask != 0 else { return nil }
        let total = Int(min(laneCount, 8))
        var activeIndices: [Int] = []
        for idx in 0..<total {
            if (mask & UInt8(1 << idx)) != 0 {
                activeIndices.append(idx)
            }
        }
        guard !activeIndices.isEmpty, activeIndices.count < total else { return nil }
        let firstIdx = activeIndices.first!
        let lastIdx = activeIndices.last!
        let count = activeIndices.count

        if firstIdx == 0 {
            switch count {
            case 1: return total >= 3 ? "行駛最左側車道" : "行駛左側車道"
            case 2: return "行駛左側兩個車道"
            case 3: return "行駛左側三個車道"
            default: return "行駛左側車道"
            }
        } else if lastIdx == total - 1 {
            switch count {
            case 1: return total >= 3 ? "行駛最右側車道" : "行駛右側車道"
            case 2: return "行駛右側兩個車道"
            case 3: return "行駛右側三個車道"
            default: return "行駛右側車道"
            }
        } else {
            return count >= 2 ? "行駛中間兩個車道" : "行駛中間車道"
        }
    }

    private static func turnActionSpeechText(for step: NKRouteStep) -> String {
        switch step.voiceSemanticCode {
        case 900001: return "請右轉"
        case 900002: return "請左轉"
        case 900004: return "請往右前方行駛"
        case 900006: return "請轉右後方行駛"
        case 900007: return "請往左前方行駛"
        case 900009: return "請轉左後方行駛"
        case 400300: return "請迴轉"
        case 900050: return "請兩段式左轉"
        case 200009: return "請進入圓環"
        case 500504: return "請進入快車道"
        case 500505: return "請進入慢車道"
        case 500500: return "請離開高速公路"
        case 500501: return "請進入高速公路"
        case 500502: return "請出匝道"
        case 500503: return "請進入快速道路"
        case 500511: return "請靠右進匝道"
        case 500518: return "請靠左離開高速公路"
        case 500519: return "請靠右離開高速公路"
        case 500522: return "請靠左進匝道"
        case 500525: return "請左轉進匝道"
        case 500526: return "請右轉進匝道"
        case 500529: return "請靠左進入快速道路"
        case 500530: return "請靠右進入快速道路"
        case 500533: return "請靠左進入高速公路"
        case 500534: return "請靠右進入高速公路"
        default:
            switch step.maneuver {
            case .turnRight: return "請右轉"
            case .turnLeft: return "請左轉"
            case .slightRight: return "請往右前方行駛"
            case .slightLeft: return "請往左前方行駛"
            case .sharpRight: return "請轉右後方行駛"
            case .sharpLeft: return "請轉左後方行駛"
            case .uTurn: return "請迴轉"
            case .twoStageLeftTurn: return "請兩段式左轉"
            case .enterRamp: return "請靠右進入匝道"
            case .enterRampLeft: return "請靠左進入匝道"
            case .enterRoundabout: return "請進入圓環"
            default: return "請繼續行駛"
            }
        }
    }

    private static func speedLimitVoiceSlot(forKmh kmh: Int) -> UInt32? {
        switch kmh {
        case 15: return 700010
        case 20: return 700020
        case 30: return 700030
        case 40: return 700040
        case 50: return 700050
        case 60: return 700060
        case 70: return 700070
        case 80: return 700080
        case 90: return 700090
        case 100: return 700100
        case 110: return 700110
        default: return nil
        }
    }

    // MARK: - Exact Polyline Projection & Cumulative Distance Helpers (DEF-04 & DEF-06)

    private struct PolylineProjection {
        let segmentIndex: Int
        let segmentFraction: Double
        let segmentLengthMeters: Double
        let perpendicularDistanceMeters: Double
    }

    private static func buildCumulativeRemainingTable(for coords: [CLLocationCoordinate2D]) -> [Double] {
        guard coords.count >= 2 else { return [0.0] }
        var rem = Array(repeating: 0.0, count: coords.count)
        for i in stride(from: coords.count - 2, through: 0, by: -1) {
            rem[i] = rem[i + 1] + planarApproxDistanceMeters(coords[i], coords[i + 1])
        }
        return rem
    }

    private static func projectAlongPolyline(
        point: CLLocationCoordinate2D,
        polyline: [CLLocationCoordinate2D],
        hintIndex: Int,
        headingDegrees: Double? = nil
    ) -> PolylineProjection {
        let segCount = polyline.count - 1
        // Bug #27 Fix: Keep forward search monotonic from `hintIndex` so parallel opposite legs at a U-turn
        // never pull the active segment index backward and flicker!
        let winStart = min(max(0, hintIndex), segCount - 1)
        let winEnd = min(segCount - 1, winStart + 40)

        let localBest = scanSegments(
            point: point,
            polyline: polyline,
            range: winStart...winEnd,
            headingDegrees: headingDegrees
        )
        if localBest.perpendicularDistanceMeters <= 78.0 || segCount <= 45 {
            return localBest
        }
        return scanSegments(
            point: point,
            polyline: polyline,
            range: 0...(segCount - 1),
            headingDegrees: headingDegrees
        )
    }

    private static func scanSegments(
        point: CLLocationCoordinate2D,
        polyline: [CLLocationCoordinate2D],
        range: ClosedRange<Int>,
        headingDegrees: Double? = nil
    ) -> PolylineProjection {
        let cosLat = cos(point.latitude * .pi / 180.0)
        let mPerLat = 111_132.0
        let mPerLon = 111_320.0 * cosLat

        var bestIdx = range.lowerBound
        var bestT = 0.0
        var bestSegLen = 0.0
        var bestPerpDist = Double.greatestFiniteMagnitude
        var bestScore = Double.greatestFiniteMagnitude

        for i in range {
            let a = polyline[i]
            let b = polyline[i + 1]
            let ax = (a.longitude - point.longitude) * mPerLon
            let ay = (a.latitude - point.latitude) * mPerLat
            let bx = (b.longitude - point.longitude) * mPerLon
            let by = (b.latitude - point.latitude) * mPerLat

            let vx = bx - ax, vy = by - ay
            let len2 = vx * vx + vy * vy
            let t = (len2 > 1e-6) ? max(0.0, min(1.0, -(ax * vx + ay * vy) / len2)) : 0.0
            let px = ax + t * vx, py = ay + t * vy
            let perpDist = hypot(px, py)
            let segLen = sqrt(len2)

            var headingPenalty = 0.0
            if let hdg = headingDegrees, len2 > 0.25 {
                let segBrg = bearingDegrees(from: a, to: b)
                let diff = angleDifferenceDegrees(hdg, segBrg)
                if diff > 95.0 {
                    // Strongly reject opposite-direction return legs right across a U-turn median
                    headingPenalty = 45.0 + (diff - 95.0) * 0.8
                } else if diff > 50.0 {
                    headingPenalty = (diff - 50.0) * 0.45
                }
            }

            let score = perpDist + headingPenalty
            if score < bestScore {
                bestScore = score
                bestPerpDist = perpDist
                bestIdx = i
                bestT = t
                bestSegLen = segLen
            }
        }
        return PolylineProjection(
            segmentIndex: bestIdx,
            segmentFraction: bestT,
            segmentLengthMeters: bestSegLen,
            perpendicularDistanceMeters: bestPerpDist
        )
    }

    private static func planarApproxDistanceMeters(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let mPerLat = 111_132.0
        let mPerLon = 111_320.0 * cos(a.latitude * .pi / 180.0)
        let dx = (b.longitude - a.longitude) * mPerLon
        let dy = (b.latitude - a.latitude) * mPerLat
        return hypot(dx, dy)
    }

    private static func bearingDegrees(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return fmod(atan2(y, x) * 180 / .pi + 360, 360)
    }

    private static func isTurningManeuver(_ m: NKManeuverKind) -> Bool {
        switch m {
        case .slightRight, .turnRight, .sharpRight,
             .slightLeft, .turnLeft, .sharpLeft,
             .uTurn, .twoStageLeftTurn,
             .enterRamp, .enterRampLeft, .enterRoundabout:
            return true
        case .depart, .straight, .enterTunnel, .arrive:
            return false
        }
    }

    private static func outgoingStepBearing(polyline: [CLLocationCoordinate2D], vertexIndex: Int) -> Double? {
        guard polyline.count >= 2, vertexIndex >= 0, vertexIndex + 1 < polyline.count else { return nil }
        let start = polyline[vertexIndex]
        var end = polyline[vertexIndex + 1]
        var idx = vertexIndex + 1
        while idx + 1 < polyline.count && planarApproxDistanceMeters(start, end) < 18.0 {
            idx += 1
            end = polyline[idx]
        }
        guard planarApproxDistanceMeters(start, end) >= 2.0 else { return nil }
        return bearingDegrees(from: start, to: end)
    }

    private static func angleDifferenceDegrees(_ a: Double, _ b: Double) -> Double {
        let d = fmod(a - b + 540.0, 360.0) - 180.0
        return Swift.abs(d)
    }
}
