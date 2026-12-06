import Foundation
import NKLiveActivityShared
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Manages Dynamic Island & Lock Screen Live Activities using `NKLiveActivityShared.NKNavActivityAttributes`
/// backed by `NKLiveActivityExtension` (WidgetKit Extension).
/// 100% compatible with Free Personal Apple ID & SideStore (`pushType: nil` — zero Push Notification entitlement!).
@MainActor
public final class NavLiveActivityController {
    public static let shared = NavLiveActivityController()

    #if canImport(ActivityKit)
    private var currentActivity: Activity<NKNavActivityAttributes>?
    private var lastUpdateTimestamp: TimeInterval = 0
    private var lastSignature: String = ""
    #endif

    private init() {}

    public func startOrUpdate(
        destination: String,
        modeLabel: String = "導航中",
        nextRoad: String,
        maneuverSymbol: String,
        distanceMeters: Int,
        etaMinutes: Int,
        speedKmh: Int = 0,
        speedLimitKmh: Int = 0,
        cameraAlertText: String? = nil
    ) {
        #if canImport(ActivityKit)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        let state = NKNavActivityAttributes.ContentState(
            modeLabel: modeLabel,
            nextRoad: nextRoad.isEmpty ? "繼續行駛" : nextRoad,
            maneuverSymbol: maneuverSymbol,
            distanceMeters: max(0, distanceMeters),
            etaMinutes: max(0, etaMinutes),
            speedKmh: max(0, speedKmh),
            speedLimitKmh: max(0, speedLimitKmh),
            cameraAlertText: cameraAlertText
        )

        let now = Date().timeIntervalSince1970
        let importantSig = "\(modeLabel)|\(state.nextRoad)|\(maneuverSymbol)|\(cameraAlertText ?? "")"

        if let activity = currentActivity {
            // Throttle routine 10Hz updates to ~1.2s unless road/maneuver/camera alert changes immediately!
            if importantSig == lastSignature && (now - lastUpdateTimestamp) < 1.2 {
                return
            }
            lastSignature = importantSig
            lastUpdateTimestamp = now
            Task {
                await activity.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(300)))
            }
        } else {
            // Clean up any stale activities left over from a prior terminated session
            for stale in Activity<NKNavActivityAttributes>.activities {
                Task { await stale.end(nil, dismissalPolicy: .immediate) }
            }
            let attrs = NKNavActivityAttributes(destinationName: destination.isEmpty ? modeLabel : destination)
            currentActivity = try? Activity.request(
                attributes: attrs,
                content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(300)),
                pushType: nil // Local-only updates: zero paid Push Notification entitlement needed!
            )
            lastSignature = importantSig
            lastUpdateTimestamp = now
        }
        #endif
    }

    public func end() {
        #if canImport(ActivityKit)
        let active = currentActivity
        currentActivity = nil
        lastSignature = ""
        lastUpdateTimestamp = 0
        if let active {
            Task {
                await active.end(nil, dismissalPolicy: .immediate)
            }
        }
        for stale in Activity<NKNavActivityAttributes>.activities {
            Task { await stale.end(nil, dismissalPolicy: .immediate) }
        }
        #endif
    }
}
