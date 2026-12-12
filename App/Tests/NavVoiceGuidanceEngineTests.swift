import XCTest
import CoreLocation
import NKMapCoreSwift
@testable import NKNavIOS

final class NavVoiceGuidanceEngineTests: XCTestCase {

    private func makeStep(
        routeIdx: Int,
        distFromPrev: Double,
        category: NKManeuverCategory = .intersectionTurn,
        isDestination: Bool = false,
        destSide: NKDestinationSide = .ahead,
        atSignal: Bool = false,
        firstAfterSignal: Bool = false,
        roundaboutExitNumber: UInt8 = 0,
        isRoundaboutExit: Bool = false,
        roadFRC: UInt8 = 4,
        actionSlot: UInt32 = 900001,
        actionText: String = "右轉",
        laneSlot: UInt32? = nil,
        laneText: String? = nil,
        laneEntrySlot: UInt32? = nil,
        laneEntryText: String? = nil
    ) -> NKVoiceGuidanceStep {
        NKVoiceGuidanceStep(
            routeStepIndex: routeIdx,
            polylineVertexIndex: routeIdx * 10,
            distanceFromPrevMeters: distFromPrev,
            category: category,
            isDestination: isDestination,
            destinationSide: destSide,
            atSignal: atSignal,
            isFirstIntersectionAfterSignal: firstAfterSignal,
            roundaboutExitNumber: roundaboutExitNumber,
            isRoundaboutExit: isRoundaboutExit,
            roadFRC: roadFRC,
            actionSlotID: actionSlot,
            actionText: actionText,
            laneSlotID: laneSlot,
            laneText: laneText,
            laneEntrySlotID: laneEntrySlot,
            laneEntryText: laneEntryText
        )
    }

    /// Verifies dynamic speed threshold clamping (Section 4).
    func testDynamicDistanceThresholds() {
        // <= 30 km/h (8.33 m/s)
        XCTAssertEqual(NavVoiceGuidanceEngine.dClose(speedMps: 30.0 / 3.6), 50.0, accuracy: 0.1)
        XCTAssertEqual(NavVoiceGuidanceEngine.dPre(speedMps: 30.0 / 3.6), 60.0, accuracy: 0.1)
        XCTAssertEqual(NavVoiceGuidanceEngine.dPreview(speedMps: 30.0 / 3.6), 200.0, accuracy: 0.1)

        // 50 km/h (13.89 m/s)
        XCTAssertEqual(NavVoiceGuidanceEngine.dClose(speedMps: 50.0 / 3.6), 69.44, accuracy: 0.2)
        XCTAssertEqual(NavVoiceGuidanceEngine.dPre(speedMps: 50.0 / 3.6), 97.22, accuracy: 0.2)
        XCTAssertEqual(NavVoiceGuidanceEngine.dPreview(speedMps: 50.0 / 3.6), 250.0, accuracy: 0.2)

        // 100 km/h (27.78 m/s)
        XCTAssertEqual(NavVoiceGuidanceEngine.dClose(speedMps: 100.0 / 3.6), 138.89, accuracy: 0.2)
        XCTAssertEqual(NavVoiceGuidanceEngine.dPre(speedMps: 100.0 / 3.6), 194.44, accuracy: 0.2)
        XCTAssertEqual(NavVoiceGuidanceEngine.dPreview(speedMps: 100.0 / 3.6), 500.0, accuracy: 0.2)
    }

    /// S1, S2, S3, S5: Signalized, Dual-Signal, First-After-Signal, and Lane Guidance Previews.
    func testPreviewScenariosS1ToS5() {
        let s1 = makeStep(routeIdx: 1, distFromPrev: 800, atSignal: true, actionSlot: 900002, actionText: "左轉")
        let e1 = NKVoiceGuidanceEmission(
            priority: .p3Preview,
            tokens: NavVoiceGuidanceEngine.buildPreviewAnnouncement(
                step: s1, nextStep: nil, remainingMeters: 500, nearPreviousSignal: false, dCloseMeters: 70
            )
        )
        XCTAssertEqual(e1.renderedDefaultText, "前方 500 公尺，在紅綠燈左轉")

        // S2: Dual signal
        let s2 = makeStep(routeIdx: 1, distFromPrev: 300, atSignal: true, actionSlot: 900001, actionText: "右轉")
        let e2 = NKVoiceGuidanceEmission(
            priority: .p3Preview,
            tokens: NavVoiceGuidanceEngine.buildPreviewAnnouncement(
                step: s2, nextStep: nil, remainingMeters: 220, nearPreviousSignal: true, dCloseMeters: 70
            )
        )
        XCTAssertEqual(e2.renderedDefaultText, "過下個紅綠燈後，在第二個紅綠燈右轉")

        // S3: First unsignalized intersection after signal
        let s3 = makeStep(routeIdx: 1, distFromPrev: 260, atSignal: false, firstAfterSignal: true, actionSlot: 900001, actionText: "右轉")
        let e3 = NKVoiceGuidanceEmission(
            priority: .p3Preview,
            tokens: NavVoiceGuidanceEngine.buildPreviewAnnouncement(
                step: s3, nextStep: nil, remainingMeters: 220, nearPreviousSignal: false, dCloseMeters: 70
            )
        )
        XCTAssertEqual(e3.renderedDefaultText, "過紅綠燈後的下個路口右轉")

        // S5: With lane guidance
        let s5 = makeStep(
            routeIdx: 1, distFromPrev: 700, atSignal: true,
            actionSlot: 900002, actionText: "左轉",
            laneSlot: 800202, laneText: "請行駛左側兩車道"
        )
        let e5Prev = NKVoiceGuidanceEmission(
            priority: .p3Preview,
            tokens: NavVoiceGuidanceEngine.buildPreviewAnnouncement(
                step: s5, nextStep: nil, remainingMeters: 500, nearPreviousSignal: false, dCloseMeters: 70
            )
        )
        let e5Pre = NKVoiceGuidanceEmission(
            priority: .p2PreManeuver,
            tokens: NavVoiceGuidanceEngine.buildPreAnnouncement(step: s5, nextStep: nil, dCloseMeters: 70)
        )
        XCTAssertEqual(e5Prev.renderedDefaultText, "前方 500 公尺，請行駛左側兩車道，在紅綠燈左轉")
        XCTAssertEqual(e5Pre.renderedDefaultText, "請行駛左側兩車道，在紅綠燈左轉")
    }

    /// S9: Triple close turns (A signal left -> 60m B unsignalized right -> 50m C signal left) enforcing depth <= 1
    /// and direct P2 substitution in POST_MANEUVER without duplicate PRE_MANEUVER!
    func testTripleCloseTurnsS9() {
        let stepA = makeStep(routeIdx: 1, distFromPrev: 500, atSignal: true, actionSlot: 900002, actionText: "左轉")
        let stepB = makeStep(routeIdx: 2, distFromPrev: 60, atSignal: false, actionSlot: 900001, actionText: "右轉")
        let stepC = makeStep(routeIdx: 3, distFromPrev: 50, atSignal: true, actionSlot: 900002, actionText: "左轉")

        var engine = NavVoiceGuidanceEngine()
        engine.reset(steps: [stepA, stepB, stepC], initialSpeedKmh: 50.0) // D_close ≈ 69.4m, D_pre ≈ 97.2m, D_preview = 250m

        // At 90m before A: triggers P2 chaining A -> B only (never C!)
        let emA = engine.evaluateWithCurrentSpeed(
            remainingDistanceToStep: { _ in 90.0 },
            currentRouteStepIndex: 1,
            trafficLightsAheadCount: { _ in 1 }
        )
        XCTAssertEqual(emA?.priority, .p2PreManeuver)
        XCTAssertEqual(emA?.renderedDefaultText, "在紅綠燈左轉，然後，前方路口右轉")
        XCTAssertEqual(engine.state, .waitComplete)

        // Complete A -> advances to B (60m < D_close): POST_MANEUVER substitutes P2 chaining B -> C and skips PRE_MANEUVER!
        let emB = engine.evaluateWithCurrentSpeed(
            remainingDistanceToStep: { _ in 58.0 },
            currentRouteStepIndex: 2,
            trafficLightsAheadCount: { _ in 0 }
        )
        XCTAssertEqual(emB?.priority, .p2PreManeuver)
        XCTAssertEqual(emB?.renderedDefaultText, "前方路口右轉，然後，在紅綠燈左轉")
        XCTAssertEqual(engine.state, .waitComplete)
        XCTAssertTrue(engine.steps[1].preAnnounced)

        // Still approaching B at 20m -> must NOT re-announce B!
        let dupB = engine.evaluateWithCurrentSpeed(
            remainingDistanceToStep: { _ in 20.0 },
            currentRouteStepIndex: 2,
            trafficLightsAheadCount: { _ in 0 }
        )
        XCTAssertNil(dupB)

        // Complete B -> advances to C (50m < D_close): POST_MANEUVER substitutes P2 for C alone
        let emC = engine.evaluateWithCurrentSpeed(
            remainingDistanceToStep: { _ in 48.0 },
            currentRouteStepIndex: 3,
            trafficLightsAheadCount: { _ in 1 }
        )
        XCTAssertEqual(emC?.priority, .p2PreManeuver)
        XCTAssertEqual(emC?.renderedDefaultText, "在紅綠燈左轉")
        XCTAssertEqual(engine.state, .waitComplete)
    }

    /// S11: Sudden acceleration causes remaining distance to enter <= D_pre while in PREVIEW -> skips P3 and fires P2 directly.
    func testAccelerationStalenessSkipS11() {
        let stepA = makeStep(routeIdx: 1, distFromPrev: 600, atSignal: true, actionSlot: 900002, actionText: "左轉")
        var engine = NavVoiceGuidanceEngine()
        engine.reset(steps: [stepA], initialSpeedKmh: 50.0)

        // First tick at 400m -> Bug #71 / Req #25: emits departure P4 immediately, then enters PREVIEW!
        let tick1 = engine.evaluateWithCurrentSpeed(
            remainingDistanceToStep: { _ in 400.0 },
            currentRouteStepIndex: 1,
            trafficLightsAheadCount: { _ in 1 }
        )
        XCTAssertEqual(tick1?.priority, .p4PostManeuver)
        XCTAssertEqual(tick1?.renderedDefaultText, "繼續行駛 400 公尺後，左轉")
        XCTAssertEqual(engine.state, .preview)

        // Accelerate to 90 km/h (D_pre = 175m) and arrive at 170m -> P3 must be skipped, P2 fires directly!
        engine.setSmoothedSpeedKmh(90.0)
        let tick2 = engine.evaluateWithCurrentSpeed(
            remainingDistanceToStep: { _ in 170.0 },
            currentRouteStepIndex: 1,
            trafficLightsAheadCount: { _ in 1 }
        )
        XCTAssertEqual(tick2?.priority, .p2PreManeuver)
        XCTAssertEqual(tick2?.renderedDefaultText, "在紅綠燈左轉")
        XCTAssertTrue(engine.steps[0].previewAnnounced)
        XCTAssertTrue(engine.steps[0].preAnnounced)
        XCTAssertEqual(engine.state, .waitComplete)
    }

    /// S14, S15, S16: Non-intersection events (ramps, expressways, tunnels) MUST omit 「路口」.
    func testNonIntersectionEventsS14ToS16() {
        // S14: Exit ramp + lane guidance
        let rampStep = makeStep(
            routeIdx: 1, distFromPrev: 1200,
            category: .rampOrHighway, atSignal: false, roadFRC: 1,
            actionSlot: 500502, actionText: "靠右出匝道",
            laneSlot: 400100, laneText: "請行駛右側車道"
        )
        let s14Pre = NKVoiceGuidanceEmission(
            priority: .p2PreManeuver,
            tokens: NavVoiceGuidanceEngine.buildPreAnnouncement(step: rampStep, nextStep: nil, dCloseMeters: 140)
        )
        XCTAssertEqual(s14Pre.renderedDefaultText, "請行駛右側車道，前方靠右出匝道")
        XCTAssertFalse(s14Pre.renderedDefaultText.contains("路口"))

        // S15: Enter expressway / tunnel
        let tunnelStep = makeStep(
            routeIdx: 2, distFromPrev: 2000,
            category: .facilityOrSpecial, atSignal: false, roadFRC: 2,
            actionSlot: 500300, actionText: "進入隧道"
        )
        let s15Pre = NKVoiceGuidanceEmission(
            priority: .p2PreManeuver,
            tokens: NavVoiceGuidanceEngine.buildPreAnnouncement(step: tunnelStep, nextStep: nil, dCloseMeters: 100)
        )
        let s15Post = NKVoiceGuidanceEmission(
            priority: .p4PostManeuver,
            tokens: NavVoiceGuidanceEngine.buildPostDistanceAnnouncement(step: tunnelStep, remainingMeters: 2000)
        )
        XCTAssertEqual(s15Pre.renderedDefaultText, "前方進入隧道")
        XCTAssertFalse(s15Pre.renderedDefaultText.contains("路口"))
        XCTAssertEqual(s15Post.renderedDefaultText, "繼續行駛 2 公里後，進入隧道")

        // S16: Signalized right turn -> 70m -> enter expressway
        let turnRight = makeStep(routeIdx: 1, distFromPrev: 500, atSignal: true, actionSlot: 900001, actionText: "右轉")
        let enterExpy = makeStep(
            routeIdx: 2, distFromPrev: 70,
            category: .rampOrHighway, atSignal: false, roadFRC: 1,
            actionSlot: 500503, actionText: "進入快速道路"
        )
        let s16Pre = NKVoiceGuidanceEmission(
            priority: .p2PreManeuver,
            tokens: NavVoiceGuidanceEngine.buildPreAnnouncement(step: turnRight, nextStep: enterExpy, dCloseMeters: 100)
        )
        XCTAssertEqual(s16Pre.renderedDefaultText, "在紅綠燈右轉，然後，前方進入快速道路")
    }

    /// S12 & S13: Destination side prompt + arrival P1.
    func testDestinationArrivalS13() {
        let turnRight = makeStep(routeIdx: 1, distFromPrev: 400, atSignal: true, actionSlot: 900001, actionText: "右轉")
        let destRight = makeStep(
            routeIdx: 2, distFromPrev: 45,
            category: .destination, isDestination: true, destSide: .right,
            actionSlot: 800301, actionText: "抵達目的地"
        )
        var engine = NavVoiceGuidanceEngine()
        engine.reset(steps: [turnRight, destRight], initialSpeedKmh: 50.0) // D_close ≈ 69.4m

        let emTurn = engine.evaluateWithCurrentSpeed(
            remainingDistanceToStep: { _ in 85.0 },
            currentRouteStepIndex: 1,
            trafficLightsAheadCount: { _ in 1 }
        )
        XCTAssertEqual(emTurn?.renderedDefaultText, "在紅綠燈右轉，然後，抵達目的地")

        // Complete turn -> 45m to destination (< D_close, > 30m): P1 approaching side prompt
        let emApproach = engine.evaluateWithCurrentSpeed(
            remainingDistanceToStep: { _ in 45.0 },
            currentRouteStepIndex: 2,
            trafficLightsAheadCount: { _ in 0 }
        )
        XCTAssertEqual(emApproach?.priority, .p1Arrival)
        XCTAssertEqual(emApproach?.renderedDefaultText, "目的地就在您的右側")

        // Reach <= 30m: P1 arrival prompt -> ARRIVED
        let emArrive = engine.evaluateWithCurrentSpeed(
            remainingDistanceToStep: { _ in 18.0 },
            currentRouteStepIndex: 2,
            trafficLightsAheadCount: { _ in 0 }
        )
        XCTAssertEqual(emArrive?.priority, .p1Arrival)
        XCTAssertEqual(emArrive?.renderedDefaultText, "已抵達目的地，位於您的右側")
        XCTAssertEqual(engine.state, .arrived)
    }

    /// Bug #69 & Req #22: Roundabout exit numbering + exit announcement & dual-signal spacing gating.
    func testRoundaboutAndDualSignalSpacingV17() {
        // Bug #69: Enter roundabout -> 2nd exit -> slow lane
        let enterRb = makeStep(
            routeIdx: 1, distFromPrev: 350,
            category: .facilityOrSpecial, atSignal: false,
            roundaboutExitNumber: 2, isRoundaboutExit: false,
            actionSlot: 200009, actionText: "進入圓環",
            laneEntrySlot: 500505, laneEntryText: "進入慢車道"
        )
        let rbPreview = NKVoiceGuidanceEmission(
            priority: .p3Preview,
            tokens: NavVoiceGuidanceEngine.buildPreviewAnnouncement(
                step: enterRb, nextStep: nil, remainingMeters: 200, nearPreviousSignal: false, dCloseMeters: 70
            )
        )
        XCTAssertEqual(rbPreview.renderedDefaultText, "前方 200 公尺，進入圓環，在第 2 個出口駛離，然後，進入慢車道")

        // Bug #69: Approaching exit inside roundabout
        let exitRb = makeStep(
            routeIdx: 2, distFromPrev: 110,
            category: .facilityOrSpecial, atSignal: false,
            roundaboutExitNumber: 2, isRoundaboutExit: true,
            actionSlot: 200010, actionText: "請離開圓環",
            laneEntrySlot: 500505, laneEntryText: "進入慢車道"
        )
        let rbExitPre = NKVoiceGuidanceEmission(
            priority: .p2PreManeuver,
            tokens: NavVoiceGuidanceEngine.buildPreAnnouncement(step: exitRb, nextStep: nil, dCloseMeters: 70)
        )
        XCTAssertEqual(rbExitPre.renderedDefaultText, "請離開圓環，然後，進入慢車道")

        // Req #22: Dual-signal when too close (< 35m) to 1st light switches to direct signal prompt
        let sigStep = makeStep(routeIdx: 1, distFromPrev: 320, atSignal: true, actionSlot: 900001, actionText: "右轉")
        var eng = NavVoiceGuidanceEngine()
        eng.reset(steps: [sigStep], initialSpeedKmh: 50.0)
        let em = eng.evaluateWithCurrentSpeed(
            remainingDistanceToStep: { _ in 210.0 },
            currentRouteStepIndex: 1,
            signalContextForStep: { _ in
                NKSignalAheadContext(countAhead: 2, distToFirstLightMeters: 22.0, spacingBetweenLastTwoLightsMeters: 185.0)
            }
        )
        XCTAssertEqual(em?.priority, .p3Preview)
        XCTAssertEqual(em?.renderedDefaultText, "在紅綠燈右轉")

        // Item #2: Consecutive urban turns 85m apart while slowing to 25 km/h MUST still chain with 「然後」!
        let c1 = makeStep(routeIdx: 1, distFromPrev: 300, atSignal: true, actionSlot: 900001, actionText: "右轉")
        let c2 = makeStep(routeIdx: 2, distFromPrev: 85, atSignal: false, actionSlot: 900002, actionText: "左轉")
        var eng2 = NavVoiceGuidanceEngine()
        eng2.reset(steps: [c1, c2], initialSpeedKmh: 25.0)
        let emChain = eng2.evaluateWithCurrentSpeed(
            remainingDistanceToStep: { _ in 55.0 },
            currentRouteStepIndex: 1,
            trafficLightsAheadCount: { _ in 1 }
        )
        XCTAssertEqual(emChain?.priority, .p2PreManeuver)
        XCTAssertEqual(emChain?.renderedDefaultText, "在紅綠燈右轉，然後，前方路口左轉")
    }
}
