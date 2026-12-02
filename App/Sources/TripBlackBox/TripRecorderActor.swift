import Foundation
import CoreLocation
import SwiftData
import NKMapCoreSwift

/// Records 1Hz vehicle trajectory + exact Virtual Gate pass-through speed at fixed cameras
/// AND closed-loop Section Speed Enforcement (`區間測速`, DEF-09b) average speed across
/// BOTH Active Navigation and Free-Drive Cruise Radar modes.
///
/// Stage 5 Option B Architecture:
/// - Structured trip summaries & camera pass events -> SwiftData `@ModelActor` (`NKTripPersistenceActor`)
/// - High-frequency 1Hz GPS trajectory points & GPX XML generation -> `TripTrackStoreActor` (SQLite3 WAL)
@MainActor
@Observable
public final class TripRecorder {
    private struct ActiveSectionZone {
        let entryCameraID: Int32
        let entryTimestamp: TimeInterval
        let entryDistanceMeters: Double
        let zoneLengthMeters: Double
        let speedLimitKmh: Int
    }

    public let persistenceActor: NKTripPersistenceActor
    public let trackStore: TripTrackStoreActor

    public private(set) var activeTripID: String?
    public private(set) var recentTrips: [NKTripSummary] = []
    public private(set) var activeSectionZoneAverageKmh: Double?

    private var lastLoggedTimestamp: TimeInterval = 0
    private var lastCoordinate: CLLocationCoordinate2D?
    private var accumulatedDistanceMeters: Double = 0
    private var maxSpeedKmh: Double = 0
    private var cameraPassCount: Int = 0
    private var overspeedCount: Int = 0
    private var deduplicatedCameraIDs: Set<Int32> = []
    private var activeSectionZone: ActiveSectionZone?

    public init(
        modelContainer: ModelContainer,
        trackStore: TripTrackStoreActor = TripTrackStoreActor()
    ) {
        self.persistenceActor = NKTripPersistenceActor(modelContainer: modelContainer)
        self.trackStore = trackStore
    }

    public func refreshTrips() async {
        recentTrips = await persistenceActor.fetchRecentTrips()
    }

    public func beginTripIfNeeded(modeLabel: String, vehicle: NKVehicleMode, destinationTitle: String?) {
        guard activeTripID == nil else { return }
        let newID = UUID().uuidString
        let now = Date().timeIntervalSince1970
        activeTripID = newID
        lastLoggedTimestamp = 0
        lastCoordinate = nil
        accumulatedDistanceMeters = 0
        maxSpeedKmh = 0
        cameraPassCount = 0
        overspeedCount = 0
        deduplicatedCameraIDs.removeAll()
        activeSectionZone = nil
        activeSectionZoneAverageKmh = nil

        let actor = persistenceActor
        Task {
            await actor.insertTripHeader(
                id: newID,
                modeLabel: modeLabel,
                vehicle: vehicle,
                destinationTitle: destinationTitle,
                startTime: now
            )
        }
    }

    public func recordSample(
        sample: NKFusedTelemetrySample,
        roadLayer: Int,
        virtualGateEvents: [NKVirtualGateEvent]
    ) {
        guard let tripID = activeTripID else { return }
        let pActor = persistenceActor
        let tActor = trackStore

        if let prev = lastCoordinate {
            let d = CLLocation(latitude: prev.latitude, longitude: prev.longitude)
                .distance(from: CLLocation(latitude: sample.coordinate.latitude, longitude: sample.coordinate.longitude))
            if d < 500 { accumulatedDistanceMeters += d }
        }
        lastCoordinate = sample.coordinate

        // 1. Log Virtual Gate instant pass-through speed & start Section Speed zone if `category == 2` (DEF-09b)
        for ev in virtualGateEvents where !deduplicatedCameraIDs.contains(ev.cameraID) {
            deduplicatedCameraIDs.insert(ev.cameraID)
            cameraPassCount += 1
            if ev.speedDeltaKmh > 0 { overspeedCount += 1 }
            Task {
                await pActor.appendCameraPass(tripID: tripID, event: ev, isSectionAvg: false)
            }

            if ev.category == 2 && ev.zoneLengthMeters >= 250 && activeSectionZone == nil {
                activeSectionZone = ActiveSectionZone(
                    entryCameraID: ev.cameraID,
                    entryTimestamp: ev.crossingTimestamp,
                    entryDistanceMeters: accumulatedDistanceMeters,
                    zoneLengthMeters: Double(ev.zoneLengthMeters),
                    speedLimitKmh: ev.speedLimitKmh
                )
            }
        }

        // 2. DEF-09b Fix: Evaluate live & final Section Speed Enforcement average speed!
        if let zone = activeSectionZone {
            let distInZone = accumulatedDistanceMeters - zone.entryDistanceMeters
            let dt = sample.timestamp - zone.entryTimestamp
            if dt > 2.0 && distInZone > 20.0 {
                let liveAvgKmh = (distInZone / dt) * 3.6
                activeSectionZoneAverageKmh = liveAvgKmh

                if distInZone >= zone.zoneLengthMeters {
                    let delta = zone.speedLimitKmh > 0 ? (liveAvgKmh - Double(zone.speedLimitKmh)) : 0.0
                    let secEvent = NKVirtualGateEvent(
                        id: UUID(),
                        cameraID: zone.entryCameraID,
                        latitude: sample.coordinate.latitude,
                        longitude: sample.coordinate.longitude,
                        crossingTimestamp: sample.timestamp,
                        passSpeedKmh: liveAvgKmh,
                        speedLimitKmh: zone.speedLimitKmh,
                        speedDeltaKmh: delta,
                        lateralOffsetMeters: 0.0,
                        category: 2,
                        zoneLengthMeters: Int(zone.zoneLengthMeters)
                    )
                    cameraPassCount += 1
                    if delta > 0 { overspeedCount += 1 }
                    Task {
                        await pActor.appendCameraPass(tripID: tripID, event: secEvent, isSectionAvg: true)
                    }
                    activeSectionZone = nil
                    activeSectionZoneAverageKmh = nil
                }
            }
        }

        // 3. Throttle trajectory points to ~1Hz and write off-main via TripTrackStoreActor
        guard sample.timestamp - lastLoggedTimestamp >= 0.95 else { return }
        lastLoggedTimestamp = sample.timestamp
        if sample.speedKmh > maxSpeedKmh { maxSpeedKmh = sample.speedKmh }

        let pt = NKTripTrackPoint(
            timestamp: sample.timestamp,
            latitude: sample.coordinate.latitude,
            longitude: sample.coordinate.longitude,
            altitudeMeters: sample.altitudeMeters,
            speedKmh: sample.speedKmh,
            headingDegrees: sample.headingDegrees,
            roadLayer: roadLayer
        )
        Task {
            await tActor.appendTrackPoint(tripID: tripID, point: pt)
        }
    }

    public func finishActiveTrip() {
        guard let tripID = activeTripID else { return }
        let endTs = Date().timeIntervalSince1970
        let totalDist = accumulatedDistanceMeters
        let peakSpd = maxSpeedKmh
        let camCnt = cameraPassCount
        let overCnt = overspeedCount
        let pActor = persistenceActor

        activeTripID = nil
        activeSectionZone = nil
        activeSectionZoneAverageKmh = nil

        Task { [weak self] in
            await pActor.finalizeTripSummary(
                tripID: tripID,
                endTime: endTs,
                totalDistanceMeters: totalDist,
                maxSpeedKmh: peakSpd,
                cameraPassCount: camCnt,
                overspeedCount: overCnt
            )
            await self?.refreshTrips()
        }
    }
}
