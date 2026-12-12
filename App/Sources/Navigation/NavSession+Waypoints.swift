import Foundation
import CoreLocation
import NKMapCoreSwift

// MARK: - Req #50 (v1.0.24): Multi-Stop Waypoints (`中途點`) Management & Leg Chaining

extension NavSessionController {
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

    func recalculateActiveRouteWithWaypoints() async {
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

    func computeMultiLegRoute(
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
}
