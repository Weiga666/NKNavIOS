import Foundation
import CoreLocation
#if canImport(CoreMotion)
import CoreMotion
#endif
import NKMapCoreSwift

public struct NKFusedTelemetrySample: Sendable {
    public let timestamp: TimeInterval
    public let coordinate: CLLocationCoordinate2D
    public let altitudeMeters: Double
    public let relativeClimb8sMeters: Double
    public let deltaPitchDegrees: Double
    public let speedKmh: Double
    public let headingDegrees: Double
    public let hasReliableMovementHeading: Bool
    public let isDeadReckoningInTunnel: Bool
    public let inferredLayerLock: NKRoadLayerLock

    public init(
        timestamp: TimeInterval,
        coordinate: CLLocationCoordinate2D,
        altitudeMeters: Double,
        relativeClimb8sMeters: Double,
        deltaPitchDegrees: Double,
        speedKmh: Double,
        headingDegrees: Double,
        hasReliableMovementHeading: Bool,
        isDeadReckoningInTunnel: Bool,
        inferredLayerLock: NKRoadLayerLock
    ) {
        self.timestamp = timestamp
        self.coordinate = coordinate
        self.altitudeMeters = altitudeMeters
        self.relativeClimb8sMeters = relativeClimb8sMeters
        self.deltaPitchDegrees = deltaPitchDegrees
        self.speedKmh = speedKmh
        self.headingDegrees = headingDegrees
        self.hasReliableMovementHeading = hasReliableMovementHeading
        self.isDeadReckoningInTunnel = isDeadReckoningInTunnel
        self.inferredLayerLock = inferredLayerLock
    }
}

/// Testable sensor fusion interface (`ARCH-01` Seam) so `NavSessionController` & `#Preview`s can run without hardware GPS/IMU.
@MainActor
public protocol NKTelemetryProviding: AnyObject {
    var onTelemetryUpdate: ((NKFusedTelemetrySample) -> Void)? { get set }
    var currentRoadIsTunnel: Bool { get set }
    var tunnelReferenceHeadingDeg: Double? { get set }

    func startBrowseLocation()
    func start()
    func stop()
    func toggleElevatedSurfaceManualLock(currentlyElevated: Bool) -> NKRoadLayerLock
    func notifyParallelOverlapState(_ hasParallelOverlap: Bool)
    func clearManualLayerLock()
}

/// Deterministic preview/unit-test telemetry mock (`#Preview` safe).
@MainActor
public final class NKPreviewTelemetryService: NKTelemetryProviding {
    public var onTelemetryUpdate: ((NKFusedTelemetrySample) -> Void)?
    public var currentRoadIsTunnel: Bool = false
    public var tunnelReferenceHeadingDeg: Double?
    private var layerOverride: NKRoadLayerLock = .automatic

    public init() {}
    public func startBrowseLocation() {}
    public func start() {}
    public func stop() {}

    public func toggleElevatedSurfaceManualLock(currentlyElevated: Bool) -> NKRoadLayerLock {
        layerOverride = currentlyElevated ? .surfaceOnly : .elevatedOnly
        return layerOverride
    }

    public func notifyParallelOverlapState(_ hasParallelOverlap: Bool) {}
    public func clearManualLayerLock() { layerOverride = .automatic }
}

/// Fuses GPS (`CLLocationManager`), Compass (`CLHeading`), Barometer (`CMAltimeter`), and 6-axis IMU (`CMDeviceMotion`).
/// Stage 4 + Stage 5 Hardening:
/// - DEF-05 Fix: Filters low-speed `< 1.5 m/s` GPS Doppler course noise & blends compass heading when stopped at lights!
/// - DEF-07 Fix: Auto-zeros handlebar mount pitch angle via low-pass filter (`deltaPitch`), computes orientation-invariant
///   world vertical yaw rate via gravity projection (`dot(rotationRate, gravity)`), and auto-releases manual layer lock!
/// - CONC-01 Fix: Strict Swift 6 `nonisolated` ObjC delegate bridging + `MainActor.assumeIsolated` main-queue CoreMotion handlers!
@MainActor
public final class SensorFusionService: NSObject, CLLocationManagerDelegate, NKTelemetryProviding {
    public var onTelemetryUpdate: ((NKFusedTelemetrySample) -> Void)?

    private let locationManager = CLLocationManager()
    #if canImport(CoreMotion)
    private let altimeter = CMAltimeter()
    private let motionManager = CMMotionManager()
    #endif

    // Sliding 8-second barometer altitude ring buffer: (timestamp, relAltitudeMeters)
    private var altitudeWindow: [(TimeInterval, Double)] = []
    private var latestRelAltitude: Double = 0.0

    // Mount-calibrated relative pitch & orientation-invariant world yaw rate (DEF-07)
    private var baselineMountPitchDeg: Double?
    private var latestDeltaPitchDeg: Double = 0.0
    private var latestWorldYawRateDegPerSec: Double = 0.0
    private var latestHorizontalAccelMps2: Double = 0.0
    private var latestCompassHeadingDeg: Double?

    // HMM vertical layer state + auto-releasing manual override
    public var manualLayerOverride: NKRoadLayerLock = .automatic
    private var lastParallelOverlapTimestamp: TimeInterval = 0
    private var hmmLockedOnElevated: Bool = false

    // Extended Kalman Filter (EKF) state for Tunnel Dead Reckoning
    private var lastValidAltitudeMeters: Double = 0.0
    private var lastGPSTimestamp: TimeInterval = 0
    private var ekfLat: Double = 25.033964
    private var ekfLon: Double = 121.564468
    private var ekfSpeedMps: Double = 0.0
    private var ekfHeadingDeg: Double = 0.0
    private var deadReckoningTask: Task<Void, Never>?
    public var currentRoadIsTunnel: Bool = false
    public var tunnelReferenceHeadingDeg: Double?

    private var isLocationConfigured: Bool = false

    public override init() {
        super.init()
        // Defer touching CLLocationManager hardware & background flags until the user actually starts Cruise / Navigation!
    }

    /// Foreground-only GPS & compass tracking for Browse mode so the map immediately centers on the user's real position!
    public func startBrowseLocation() {
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 2.0
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()
        locationManager.startUpdatingHeading()
    }

    private func configureLocationManagerIfNeeded() {
        guard !isLocationConfigured else { return }
        isLocationConfigured = true
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.pausesLocationUpdatesAutomatically = false

        // Guard against NSInternalInconsistencyException if Info.plist UIBackgroundModes was stripped by a sideloader (e.g. LiveContainer)
        let bgModes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        if bgModes.contains("location") {
            locationManager.allowsBackgroundLocationUpdates = true
        }
    }

    public func start() {
        configureLocationManagerIfNeeded()
        baselineMountPitchDeg = nil
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.requestWhenInUseAuthorization()
        locationManager.requestAlwaysAuthorization()
        locationManager.startUpdatingLocation()
        locationManager.startUpdatingHeading()

        #if canImport(CoreMotion)
        if CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let rel = data?.relativeAltitude.doubleValue else { return }
                let now = Date().timeIntervalSince1970
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.latestRelAltitude = rel
                    self.altitudeWindow.append((now, rel))
                    self.altitudeWindow.removeAll { now - $0.0 > 8.0 }
                }
            }
        }

        if motionManager.isDeviceMotionAvailable {
            motionManager.deviceMotionUpdateInterval = 0.1 // 10Hz IMU fusion
            motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                guard let m = motion else { return }
                let rawPitch = m.attitude.pitch * (180.0 / .pi)
                let gx = m.gravity.x, gy = m.gravity.y, gz = m.gravity.z
                let ox = m.rotationRate.x, oy = m.rotationRate.y, oz = m.rotationRate.z
                let yawRateDegPerSec = (ox * gx + oy * gy + oz * gz) * (180.0 / .pi)

                let ax = m.userAcceleration.x, ay = m.userAcceleration.y, az = m.userAcceleration.z
                let vertAcc = ax * gx + ay * gy + az * gz
                let hx = ax - vertAcc * gx, hy = ay - vertAcc * gy, hz = az - vertAcc * gz
                let horizMag = sqrt(hx * hx + hy * hy + hz * hz) * 9.80665
                let signedHorizAccel = min(horizMag, 3.0) * (ay < 0 ? 1.0 : -0.5)

                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let base = self.baselineMountPitchDeg {
                        if Swift.abs(self.climbDelta8s) < 1.2 {
                            self.baselineMountPitchDeg = base * 0.995 + rawPitch * 0.005
                        }
                    } else {
                        self.baselineMountPitchDeg = rawPitch
                    }
                    self.latestDeltaPitchDeg = rawPitch - (self.baselineMountPitchDeg ?? rawPitch)
                    self.latestWorldYawRateDegPerSec = yawRateDegPerSec
                    self.latestHorizontalAccelMps2 = signedHorizAccel
                }
            }
        }
        #endif

        deadReckoningTask?.cancel()
        deadReckoningTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { break }
                self?.propagateTunnelEKFIfNeeded()
            }
        }
    }

    public func stop() {
        locationManager.stopUpdatingLocation()
        locationManager.stopUpdatingHeading()
        #if canImport(CoreMotion)
        altimeter.stopRelativeAltitudeUpdates()
        motionManager.stopDeviceMotionUpdates()
        #endif
        deadReckoningTask?.cancel()
        deadReckoningTask = nil
    }

    public func toggleElevatedSurfaceManualLock(currentlyElevated: Bool) -> NKRoadLayerLock {
        let next: NKRoadLayerLock = currentlyElevated ? .surfaceOnly : .elevatedOnly
        manualLayerOverride = next
        lastParallelOverlapTimestamp = Date().timeIntervalSince1970
        hmmLockedOnElevated = (next == .elevatedOnly)
        return next
    }

    /// Auto-releases manual `[高架 ⇅ 平面]` override 10 seconds after leaving the parallel viaduct zone (DEF-07)!
    public func notifyParallelOverlapState(_ hasParallelOverlap: Bool) {
        let now = Date().timeIntervalSince1970
        if hasParallelOverlap {
            lastParallelOverlapTimestamp = now
        } else if manualLayerOverride != .automatic && lastParallelOverlapTimestamp > 0 && (now - lastParallelOverlapTimestamp) > 10.0 {
            manualLayerOverride = .automatic
        }
    }

    public func clearManualLayerLock() {
        manualLayerOverride = .automatic
    }

    private var climbDelta8s: Double {
        guard let oldest = altitudeWindow.first else { return 0.0 }
        return latestRelAltitude - oldest.1
    }

    private func inferEffectiveLayerLock() -> NKRoadLayerLock {
        if manualLayerOverride != .automatic {
            return manualLayerOverride
        }
        let dh = climbDelta8s
        if dh >= 4.2 && latestDeltaPitchDeg >= 1.8 {
            hmmLockedOnElevated = true
        } else if dh <= -4.2 && latestDeltaPitchDeg <= -1.8 {
            hmmLockedOnElevated = false
        }
        return hmmLockedOnElevated ? .elevatedOnly : .automatic
    }

    // MARK: - Strict Swift 6 `nonisolated` CLLocationManagerDelegate Bridging (`CONC-01` Fix)

    nonisolated public func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let accuracy = newHeading.headingAccuracy
        let resolvedHeading = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        guard accuracy >= 0 && accuracy <= 35.0 else { return }

        Task { @MainActor [weak self] in
            self?.latestCompassHeadingDeg = resolvedHeading
        }
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        let coord = loc.coordinate
        let altitude = loc.altitude
        let horizontalAccuracy = loc.horizontalAccuracy
        let speed = loc.speed
        let course = loc.course
        let courseAccuracy = loc.courseAccuracy
        let timestamp = Date().timeIntervalSince1970

        Task { @MainActor [weak self] in
            self?.ingestExtractedLocation(
                coordinate: coord,
                altitude: altitude,
                horizontalAccuracy: horizontalAccuracy,
                speed: speed,
                course: course,
                courseAccuracy: courseAccuracy,
                timestamp: timestamp
            )
        }
    }

    private func ingestExtractedLocation(
        coordinate: CLLocationCoordinate2D,
        altitude: Double,
        horizontalAccuracy: Double,
        speed: Double,
        course: Double,
        courseAccuracy: Double,
        timestamp: TimeInterval
    ) {
        if currentRoadIsTunnel && horizontalAccuracy > 28.0 {
            return
        }

        lastValidAltitudeMeters = altitude
        lastGPSTimestamp = timestamp
        ekfLat = coordinate.latitude
        ekfLon = coordinate.longitude
        ekfSpeedMps = max(0.0, speed)

        // DEF-05 Fix: Reject noisy GPS Doppler course below 1.5 m/s (5.4 km/h) so 3D camera never spins at red lights!
        let reliableCourse = (speed >= 1.5) && (course >= 0) && (courseAccuracy < 0 || courseAccuracy <= 35.0)
        if reliableCourse {
            ekfHeadingDeg = course
        } else if ekfSpeedMps < 0.8, let compass = latestCompassHeadingDeg {
            let diff = fmod(compass - ekfHeadingDeg + 540.0, 360.0) - 180.0
            if Swift.abs(diff) > 15.0 {
                ekfHeadingDeg = fmod(ekfHeadingDeg + diff * 0.15 + 360.0, 360.0)
            }
        }

        let sample = NKFusedTelemetrySample(
            timestamp: timestamp,
            coordinate: coordinate,
            altitudeMeters: altitude,
            relativeClimb8sMeters: climbDelta8s,
            deltaPitchDegrees: latestDeltaPitchDeg,
            speedKmh: ekfSpeedMps * 3.6,
            headingDegrees: ekfHeadingDeg,
            hasReliableMovementHeading: reliableCourse,
            isDeadReckoningInTunnel: false,
            inferredLayerLock: inferEffectiveLayerLock()
        )
        onTelemetryUpdate?(sample)
    }

    private func propagateTunnelEKFIfNeeded() {
        let now = Date().timeIntervalSince1970
        guard lastGPSTimestamp > 0,
              (currentRoadIsTunnel || (now - lastGPSTimestamp) > 2.2),
              (now - lastGPSTimestamp) >= 1.2,
              (now - lastGPSTimestamp) <= 300.0,
              ekfSpeedMps > 1.5 else {
            return
        }

        let dt = 0.5
        let dampedAccel = max(-2.0, min(2.0, latestHorizontalAccelMps2 * 0.25))
        ekfSpeedMps = max(2.5, ekfSpeedMps + dampedAccel * dt)
        ekfHeadingDeg = fmod(ekfHeadingDeg + latestWorldYawRateDegPerSec * dt + 360.0, 360.0)

        if let refHdg = tunnelReferenceHeadingDeg {
            let err = fmod(refHdg - ekfHeadingDeg + 540.0, 360.0) - 180.0
            if Swift.abs(err) < 60.0 {
                ekfHeadingDeg = fmod(ekfHeadingDeg + err * 0.35 + 360.0, 360.0)
            }
        }

        let stepMeters = ekfSpeedMps * dt
        let hdgRad = ekfHeadingDeg * (.pi / 180.0)
        let dNorth = stepMeters * cos(hdgRad)
        let dEast = stepMeters * sin(hdgRad)

        let metersPerDegLat = 111_132.0
        let metersPerDegLon = max(10_000.0, 111_320.0 * cos(ekfLat * .pi / 180.0))
        ekfLat += dNorth / metersPerDegLat
        ekfLon += dEast / metersPerDegLon

        let sample = NKFusedTelemetrySample(
            timestamp: now,
            coordinate: CLLocationCoordinate2D(latitude: ekfLat, longitude: ekfLon),
            altitudeMeters: lastValidAltitudeMeters,
            relativeClimb8sMeters: climbDelta8s,
            deltaPitchDegrees: latestDeltaPitchDeg,
            speedKmh: ekfSpeedMps * 3.6,
            headingDegrees: ekfHeadingDeg,
            hasReliableMovementHeading: true,
            isDeadReckoningInTunnel: true,
            inferredLayerLock: inferEffectiveLayerLock()
        )
        onTelemetryUpdate?(sample)
    }
}
