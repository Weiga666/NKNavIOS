import Foundation
import CoreLocation
import UIKit
import SwiftData
import NKMapCoreSwift

public enum NKNavigationDriveMode: String, Sendable, Equatable {
    case idle = "瀏覽地圖"
    case cruiseRadar = "純巡航測速"
    case activeNavigation = "導航中"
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
@MainActor
@Observable
public final class NavSessionController {
    public private(set) var driveMode: NKNavigationDriveMode = .idle
    public var preferences = NKRoutePreferences()

    // Live Telemetry & Map-Matched Road State
    public private(set) var currentCoordinate = CLLocationCoordinate2D(latitude: 25.033964, longitude: 121.564468)
    public private(set) var currentHeading: Double = 0.0
    public private(set) var currentSpeedKmh: Double = 0.0
    public private(set) var currentRoadName: String = "信義路五段"
    public private(set) var currentLaneLabel: String = ""
    public private(set) var currentNearbyDoorplate: String = ""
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
    private var rawGPSCoordinate = CLLocationCoordinate2D(latitude: 25.033964, longitude: 121.564468)

    // Active Route & Turn-by-Turn Guidance
    public private(set) var destinationName: String = ""
    public private(set) var destinationCoordinate: CLLocationCoordinate2D?
    public private(set) var activeRoute: NKCalculatedRoute?
    public private(set) var currentStepIndex: Int = 0
    public private(set) var activePolylineSegmentIndex: Int = 0
    private var activeRouteLinkIndex: Int = 0
    public private(set) var distanceToNextManeuverMeters: Double = 0.0
    public private(set) var remainingDistanceMeters: Double = 0.0
    public private(set) var remainingDurationSeconds: Double = 0.0
    /// Pre-decoded once per ramp (`SWUI-01` Fix: avoids decoding 800x480 PNG inside SwiftUI `body` at 10Hz).
    public private(set) var activeJunctionImage: UIImage?
    public private(set) var approachingCameras: [NKSpeedCameraAlert] = []
    public private(set) var destinationEtaWeather: NKDestinationWeatherSummary?

    private var loadedJunctionImageName: String?
    private var dismissedJunctionImageName: String?
    private var cumulativeRemainingMeters: [Double] = []

    // Off-route debounce & reroute guard (DEF-06)
    private var consecutiveOffRouteSamples: Int = 0
    private var isRerouting: Bool = false
    private var lastRerouteTimestamp: TimeInterval = 0

    // Simulation Mode (1x / 2x / 4x)
    public private(set) var isSimulating: Bool = false
    public var simulationSpeedMultiplier: Double = 1.0
    private var simTask: Task<Void, Never>?
    private var simCoordIndex: Int = 0

    // Dedup & Cooldown for spoken prompts (DEF-08)
    private var lastSpokenStepKey: String = ""
    private var lastSpokenCameraID: Int32 = -1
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

        self.sensorFusion.onTelemetryUpdate = { [weak self] sample in
            Task { @MainActor [weak self] in
                await self?.processTelemetrySample(sample)
            }
        }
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
        themeManager.onVehicleModeChanged(mode)
        if driveMode == .activeNavigation, let dest = destinationCoordinate {
            Task { await startNavigation(to: dest, title: destinationName) }
        }
    }

    // MARK: - Start / Stop Modes

    /// Starts foreground GPS & heading updates immediately on map appear so the user's real location & road speed limit show right away.
    public func startBrowseLocationUpdates() {
        if driveMode == .idle {
            sensorFusion.startBrowseLocation()
        }
    }

    public func dismissActiveJunctionImage() {
        dismissedJunctionImageName = loadedJunctionImageName
        activeJunctionImage = nil
    }

    public func startCruiseRadarMode() {
        stopSimulation()
        driveMode = .cruiseRadar
        UIApplication.shared.isIdleTimerDisabled = true
        sensorFusion.start()
        tripRecorder.beginTripIfNeeded(modeLabel: "純巡航測速", vehicle: preferences.vehicle, destinationTitle: nil)
        // Verified SOUND.GSD 700007 = 「請小心駕駛」
        if themeManager.enableVoiceGuidance {
            audioManager.enqueuePrompt(slotID: 700007)
        }
        NavLiveActivityController.shared.startOrUpdate(
            destination: "純巡航測速守護",
            modeLabel: "巡航測速",
            nextRoad: currentRoadName,
            maneuverSymbol: "shield.checkered",
            distanceMeters: 0,
            etaMinutes: 0,
            speedKmh: Int(currentSpeedKmh.rounded()),
            speedLimitKmh: currentSpeedLimitKmh,
            cameraAlertText: nil
        )
    }

    public func startNavigation(
        to destination: CLLocationCoordinate2D,
        title: String,
        precomputedRoute: NKCalculatedRoute? = nil
    ) async {
        stopSimulation()
        destinationName = title
        destinationCoordinate = destination

        let route: NKCalculatedRoute?
        if let pre = precomputedRoute {
            route = pre
        } else {
            route = await routingClient.calculateRoute(
                from: currentCoordinate,
                to: destination,
                originHeadingDegrees: currentSpeedKmh > 5.0 ? currentHeading : nil,
                preferences: preferences,
                strategyLabel: "推薦路線"
            )
        }
        guard let route else { return }

        applyNewActiveRoute(route)
        driveMode = .activeNavigation
        UIApplication.shared.isIdleTimerDisabled = true

        sensorFusion.start()
        tripRecorder.beginTripIfNeeded(modeLabel: "導航行程", vehicle: preferences.vehicle, destinationTitle: title)
        // Verified SOUND.GSD 700007 = 「請小心駕駛」 (old 900001 was 「請右轉」!)
        if themeManager.enableVoiceGuidance {
            audioManager.enqueuePrompt(slotID: 700007)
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
        activeRouteLinkIndex = 0
        consecutiveOffRouteSamples = 0
        lastSpokenStepKey = ""
        loadedJunctionImageName = nil
        dismissedJunctionImageName = nil
        activeJunctionImage = nil
        cumulativeRemainingMeters = Self.buildCumulativeRemainingTable(for: route.coordinates)
        remainingDistanceMeters = route.totalDistanceMeters
        remainingDurationSeconds = route.expectedTravelTimeSeconds
        if currentStepIndex < route.steps.count {
            let vtx = min(route.steps[currentStepIndex].polylineVertexIndex, max(0, cumulativeRemainingMeters.count - 1))
            distanceToNextManeuverMeters = max(0.0, remainingDistanceMeters - cumulativeRemainingMeters[vtx])
        } else {
            distanceToNextManeuverMeters = route.steps.first?.distanceMeters ?? 0
        }
    }

    public func stopSession() {
        stopSimulation()
        UIApplication.shared.isIdleTimerDisabled = false
        sensorFusion.stop()
        sensorFusion.clearManualLayerLock()
        tripRecorder.finishActiveTrip()
        NavLiveActivityController.shared.end()
        driveMode = .idle
        activeRoute = nil
        destinationCoordinate = nil
        destinationName = ""
        cumulativeRemainingMeters = []
        loadedJunctionImageName = nil
        dismissedJunctionImageName = nil
        activeJunctionImage = nil
        approachingCameras = []
        destinationEtaWeather = nil
        showParallelLayerSwitchButton = false
        preferences.startLayer = .automatic
        themeManager.setTunnelEnvironment(false)
        // Resume lightweight foreground GPS tracking in browse mode so the location puck stays live!
        sensorFusion.startBrowseLocation()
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

    private func applyCommittedSnap(_ snap: NKRoadSnapInfo, isDeadReckoningInTunnel: Bool, speedKmh: Double) {
        lastSnappedLinkID = snap.globalLinkID
        lastCommittedSnap = snap
        currentCoordinate = snap.snappedCoordinate
        if isDeadReckoningInTunnel || speedKmh > 6.0 {
            currentHeading = snap.roadHeadingDegrees
        }
        if !snap.roadName.isEmpty { currentRoadName = snap.roadName }
        currentLaneLabel = snap.laneLabel
        currentNearbyDoorplate = snap.nearbyDoorplate
        if snap.speedLimitKmh > 0 { currentSpeedLimitKmh = snap.speedLimitKmh }
        isOnElevatedRoad = snap.isElevated
        isInTunnel = snap.isTunnel
        showParallelLayerSwitchButton = snap.hasParallelElevatedOrSurface
        sensorFusion.notifyParallelOverlapState(snap.hasParallelElevatedOrSurface)
        sensorFusion.currentRoadIsTunnel = snap.isTunnel
        sensorFusion.tunnelReferenceHeadingDeg = snap.isTunnel ? snap.roadHeadingDegrees : nil
        themeManager.setTunnelEnvironment(snap.isTunnel)
    }

    // MARK: - Structured Concurrency Simulation Mode (1x / 2x / 4x)

    public func startSimulation(multiplier: Double = 2.0) {
        guard let route = activeRoute, route.coordinates.count >= 2 else { return }
        simulationSpeedMultiplier = multiplier
        isSimulating = true
        simCoordIndex = 0
        if themeManager.enableVoiceGuidance {
            audioManager.enqueuePrompt(slotID: 900070) // 「導航模擬開始」
        }
        simTask?.cancel()
        simTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, !Task.isCancelled, self.isSimulating else { break }
                await self.stepSimulation()
            }
        }
    }

    public func stopSimulation() {
        isSimulating = false
        simTask?.cancel()
        simTask = nil
    }

    private func stepSimulation() async {
        guard let route = activeRoute else { stopSimulation(); return }
        let stepStride = max(1, Int(simulationSpeedMultiplier))
        guard simCoordIndex < route.coordinates.count else {
            stopSimulation()
            if themeManager.enableVoiceGuidance {
                audioManager.enqueuePrompt(slotID: 900016)
            }
            return
        }
        let coord = route.coordinates[simCoordIndex]
        let nextIdx = min(simCoordIndex + 1, route.coordinates.count - 1)
        let nextCoord = route.coordinates[nextIdx]
        let brg = Self.bearingDegrees(from: coord, to: nextCoord)

        let fakeSample = NKFusedTelemetrySample(
            timestamp: Date().timeIntervalSince1970,
            coordinate: coord,
            altitudeMeters: 15.0,
            relativeClimb8sMeters: 0.0,
            deltaPitchDegrees: 0.0,
            speedKmh: 58.0 * simulationSpeedMultiplier,
            headingDegrees: brg,
            hasReliableMovementHeading: true,
            isDeadReckoningInTunnel: false,
            inferredLayerLock: preferences.startLayer
        )
        simCoordIndex += stepStride
        await processTelemetrySample(fakeSample)
    }

    // MARK: - Core 1Hz-10Hz Telemetry & Guidance Pipeline

    private func processTelemetrySample(_ sample: NKFusedTelemetrySample) async {
        rawGPSCoordinate = sample.coordinate
        currentSpeedKmh = sample.speedKmh
        isDeadReckoningInTunnel = sample.isDeadReckoningInTunnel

        // 1. Curve, Heading, & Bug #17 HMM-Hysteresis Map-Matching (DEF-01, DEF-03, Item #5, Bug #16, Bug #17)
        let routeLinksForAffinity: [UInt32] = (driveMode == .activeNavigation) ? (activeRoute?.linkIDs ?? []) : []
        let rawMatchedSnap = await routingClient.snapLocation(
            sample.coordinate,
            headingDegrees: sample.hasReliableMovementHeading ? sample.headingDegrees : nil,
            vehicle: preferences.vehicle,
            layerLock: sample.inferredLayerLock,
            unlockBigBikeFreeway: preferences.unlockBigBikeFreeway,
            previousLinkID: lastSnappedLinkID,
            activeRouteLinkIDs: routeLinksForAffinity
        )

        var effectiveSnap: NKRoadSnapInfo? = rawMatchedSnap
        if let candidate = rawMatchedSnap, let prevSnap = lastCommittedSnap, let prevID = lastSnappedLinkID {
            if candidate.globalLinkID == prevID {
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
                // Bug #17 Parallel-Road Debounce Gate: Require 3 consecutive consistent samples before switching
                // to a topologically unconnected parallel road unless overwhelmingly closer!
                let connected = await routingClient.areLinksConnected(prevID, candidate.globalLinkID)
                if connected || (candidate.distanceMeters < 3.0 && prevSnap.distanceMeters > 14.0) {
                    pendingSwitchLinkID = nil
                    pendingSwitchCount = 0
                    effectiveSnap = candidate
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
            applyCommittedSnap(snap, isDeadReckoningInTunnel: sample.isDeadReckoningInTunnel, speedKmh: sample.speedKmh)
        } else {
            currentCoordinate = sample.coordinate
            if sample.hasReliableMovementHeading {
                currentHeading = sample.headingDegrees
            }
        }

        // 2. Bug #16 + New Req #3: Strictly Road-Link & Direction-Bound Camera Alerts filtered by user settings!
        let maxCamDist = Double(max(200, themeManager.cameraAlertDistanceMeters))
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
                    rawCams = await routingClient.approachingCamerasAlongRoute(
                        snappedLinkID: snap.globalLinkID,
                        snappedForwardSE: snap.snappedForwardSE,
                        fractionAlongLink: snap.fractionAlongLink,
                        routeLinkIDs: route.linkIDs,
                        startRouteIndex: idx,
                        speedKmh: currentSpeedKmh,
                        lookaheadMeters: maxCamDist
                    )
                } else {
                    rawCams = await routingClient.approachingCamerasOnRoad(
                        snappedLinkID: snap.globalLinkID,
                        snappedForwardSE: snap.snappedForwardSE,
                        fractionAlongLink: snap.fractionAlongLink,
                        speedKmh: currentSpeedKmh,
                        lookaheadMeters: maxCamDist
                    )
                }
            } else {
                rawCams = await routingClient.approachingCamerasOnRoad(
                    snappedLinkID: snap.globalLinkID,
                    snappedForwardSE: snap.snappedForwardSE,
                    fractionAlongLink: snap.fractionAlongLink,
                    speedKmh: currentSpeedKmh,
                    lookaheadMeters: maxCamDist
                )
            }
        } else {
            rawCams = []
        }

        let cams = rawCams.filter { cam in
            guard cam.distanceMeters <= maxCamDist else { return false }
            switch cam.category {
            case 2:
                return themeManager.enableSectionSpeedAlerts
            case 3, 6:
                return themeManager.enableTechEnforcementAlerts
            default:
                return themeManager.enableFixedCameraAlerts
            }
        }
        approachingCameras = cams

        if driveMode != .idle,
           themeManager.enableVoiceGuidance,
           let nearestCam = cams.first,
           nearestCam.distanceMeters <= maxCamDist {
            let tol = Double(themeManager.overspeedToleranceKmh)
            let exceedsWithTol = nearestCam.speedLimitKmh > 0 &&
                currentSpeedKmh > (Double(nearestCam.speedLimitKmh) + tol)

            if nearestCam.id != lastSpokenCameraID {
                lastSpokenCameraID = nearestCam.id
                let camSlot: UInt32
                if nearestCam.category == 2 {
                    camSlot = 700804 // 有區間測速
                } else if nearestCam.category == 1 {
                    camSlot = 700801 // 常有員警取締超速
                } else if nearestCam.category == 3 || nearestCam.category == 6 || nearestCam.speedLimitKmh == 0 {
                    camSlot = 700803 // 有闖紅燈照相 / 科技執法
                } else {
                    camSlot = 700800 // 有固定測速照相
                }
                if let limitSlot = Self.speedLimitVoiceSlot(forKmh: nearestCam.speedLimitKmh) {
                    audioManager.enqueuePromptSequence([camSlot, limitSlot])
                } else {
                    audioManager.enqueuePrompt(slotID: camSlot)
                }
            } else if themeManager.enableOverspeedWarning && exceedsWithTol {
                if sample.timestamp - lastOverspeedVoiceTimestamp >= 15.0 {
                    lastOverspeedVoiceTimestamp = sample.timestamp
                    audioManager.enqueuePrompt(slotID: 700006) // 請放慢速度
                }
            }
        }

        if let prev = previousSample, driveMode != .idle {
            let gateEvents = await routingClient.evaluateVirtualGate(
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
        previousSample = sample

        // Update Dynamic Island & Lock Screen Live Activity in Cruise Radar mode too!
        if driveMode == .cruiseRadar {
            let camText: String? = approachingCameras.first.map { cam in
                "\(cam.categoryLabel) \(Int(cam.distanceMeters))m"
            }
            NavLiveActivityController.shared.startOrUpdate(
                destination: "純巡航測速守護",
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
            hintIndex: activePolylineSegmentIndex
        )
        activePolylineSegmentIndex = proj.segmentIndex

        if !isSimulating && !isInTunnel && sample.speedKmh > 8.0 && proj.perpendicularDistanceMeters > 48.0 {
            consecutiveOffRouteSamples += 1
            if consecutiveOffRouteSamples >= 3 &&
               !isRerouting &&
               (sample.timestamp - lastRerouteTimestamp) >= 6.0,
               let dest = destinationCoordinate {
                isRerouting = true
                lastRerouteTimestamp = sample.timestamp
                consecutiveOffRouteSamples = 0
                if themeManager.enableVoiceGuidance {
                    audioManager.enqueuePrompt(slotID: 900013) // Verified: 「偏離行程，重新規劃路線」
                }
                if let rerouted = await routingClient.calculateRoute(
                    from: currentCoordinate,
                    to: dest,
                    originHeadingDegrees: currentHeading,
                    preferences: preferences,
                    strategyLabel: "偏航重算"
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

        guard !route.steps.isEmpty else { return }
        while currentStepIndex + 1 < route.steps.count {
            let step = route.steps[currentStepIndex]
            let radialDist = Self.planarApproxDistanceMeters(currentCoordinate, step.coordinate)
            let passedAlongPolyline = (proj.segmentIndex > step.polylineVertexIndex) ||
                                      (proj.segmentIndex == step.polylineVertexIndex && proj.segmentFraction > 0.5)
            if radialDist < 22.0 || passedAlongPolyline {
                currentStepIndex += 1
                loadedJunctionImageName = nil
                dismissedJunctionImageName = nil
                activeJunctionImage = nil
                if currentStepIndex == route.steps.count - 1 && radialDist < 35.0 {
                    if themeManager.enableVoiceGuidance {
                        audioManager.enqueuePrompt(slotID: 900016) // 已到達目的地
                    }
                }
            } else {
                break
            }
        }

        let step = route.steps[min(currentStepIndex, route.steps.count - 1)]
        let stepVtx = min(step.polylineVertexIndex, max(0, cumulativeRemainingMeters.count - 1))
        let distToTurn: Double
        if stepVtx < cumulativeRemainingMeters.count {
            distToTurn = max(0.0, remainingDistanceMeters - cumulativeRemainingMeters[stepVtx])
        } else {
            distToTurn = Self.planarApproxDistanceMeters(currentCoordinate, step.coordinate)
        }
        distanceToNextManeuverMeters = distToTurn

        // Bug #1 Fix: Speak verified distance prefix + verified maneuver code cleanly as an atomic sequence
        // (skipping redundant "請直行" 900003 prompts and Depart index 0!)
        let shouldSpeakStep = themeManager.enableVoiceGuidance && currentStepIndex > 0 && step.voiceSemanticCode != 900003
        if shouldSpeakStep {
            if distToTurn <= 350 && distToTurn > 220 {
                let key = "\(currentStepIndex)-300"
                if lastSpokenStepKey != key {
                    lastSpokenStepKey = key
                    audioManager.enqueuePromptSequence([300300, step.voiceSemanticCode])
                }
            } else if distToTurn <= 135 && distToTurn > 55 {
                let key = "\(currentStepIndex)-100"
                if lastSpokenStepKey != key {
                    lastSpokenStepKey = key
                    audioManager.enqueuePromptSequence([300210, step.voiceSemanticCode])
                }
            } else if distToTurn <= 55 && distToTurn > 10 {
                let key = "\(currentStepIndex)-now"
                if lastSpokenStepKey != key {
                    lastSpokenStepKey = key
                    audioManager.enqueuePrompt(slotID: step.voiceSemanticCode)
                }
            }
        }

        // Bug #2, SWUI-01 & New Req #3 Fix: Only display Entryinfo.dat junction real-view popup when user setting is ON!
        if !themeManager.enableJunctionRealViewPopup {
            if activeJunctionImage != nil {
                loadedJunctionImageName = nil
                activeJunctionImage = nil
            }
        } else {
            var candidateJunctionImg: String?
            let peekEnd = min(route.steps.count - 1, currentStepIndex + 2)
            if currentStepIndex <= peekEnd {
                for sIdx in currentStepIndex...peekEnd {
                    let s = route.steps[sIdx]
                    guard let img = s.junctionImageName else { continue }
                    let svtx = min(s.polylineVertexIndex, max(0, cumulativeRemainingMeters.count - 1))
                    let sDist = (svtx < cumulativeRemainingMeters.count)
                        ? max(0.0, remainingDistanceMeters - cumulativeRemainingMeters[svtx])
                        : Self.planarApproxDistanceMeters(currentCoordinate, s.coordinate)
                    if sDist <= 420 && sDist >= 15 {
                        candidateJunctionImg = img
                        break
                    }
                }
            }
            if let imgName = candidateJunctionImg, imgName != dismissedJunctionImageName {
                if loadedJunctionImageName != imgName {
                    loadedJunctionImageName = imgName
                    if let pngData = await routingClient.junctionImagePngData(named: imgName, underpass: false),
                       let decoded = UIImage(data: pngData) {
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
            cam.distanceMeters <= 550 ? "\(cam.categoryLabel) \(Int(cam.distanceMeters))m" : nil
        }
        NavLiveActivityController.shared.startOrUpdate(
            destination: destinationName,
            modeLabel: "導航中",
            nextRoad: step.roadName,
            maneuverSymbol: step.maneuver.sfSymbolName,
            distanceMeters: Int(distToTurn),
            etaMinutes: max(1, Int(remainingDurationSeconds / 60)),
            speedKmh: Int(currentSpeedKmh.rounded()),
            speedLimitKmh: currentSpeedLimitKmh,
            cameraAlertText: camBadge
        )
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
        hintIndex: Int
    ) -> PolylineProjection {
        let segCount = polyline.count - 1
        let winStart = max(0, hintIndex - 5)
        let winEnd = min(segCount - 1, hintIndex + 40)

        let localBest = scanSegments(point: point, polyline: polyline, range: winStart...winEnd)
        if localBest.perpendicularDistanceMeters <= 75.0 || segCount <= 45 {
            return localBest
        }
        return scanSegments(point: point, polyline: polyline, range: 0...(segCount - 1))
    }

    private static func scanSegments(
        point: CLLocationCoordinate2D,
        polyline: [CLLocationCoordinate2D],
        range: ClosedRange<Int>
    ) -> PolylineProjection {
        let cosLat = cos(point.latitude * .pi / 180.0)
        let mPerLat = 111_132.0
        let mPerLon = 111_320.0 * cosLat

        var bestIdx = range.lowerBound
        var bestT = 0.0
        var bestSegLen = 0.0
        var bestDist2 = Double.greatestFiniteMagnitude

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
            let d2 = px * px + py * py
            if d2 < bestDist2 {
                bestDist2 = d2
                bestIdx = i
                bestT = t
                bestSegLen = sqrt(len2)
            }
        }
        return PolylineProjection(
            segmentIndex: bestIdx,
            segmentFraction: bestT,
            segmentLengthMeters: bestSegLen,
            perpendicularDistanceMeters: sqrt(bestDist2)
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
}
