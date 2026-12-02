import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

#if canImport(ActivityKit)
public struct NKNavActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var nextRoad: String
        public var maneuverSymbol: String
        public var distanceMeters: Int
        public var etaMinutes: Int
    }

    public var destinationName: String
}
#endif

/// Manages Dynamic Island & Lock Screen Live Activities using standard `NSSupportsLiveActivities`
/// (100% compatible with Free Personal Apple ID signing — requires no Push Notification entitlement).
@MainActor
public final class NavLiveActivityController {
    public static let shared = NavLiveActivityController()

    #if canImport(ActivityKit)
    private var currentActivity: Activity<NKNavActivityAttributes>?
    #endif

    private init() {}

    public func startOrUpdate(
        destination: String,
        nextRoad: String,
        maneuverSymbol: String,
        distanceMeters: Int,
        etaMinutes: Int
    ) {
        #if canImport(ActivityKit)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = NKNavActivityAttributes.ContentState(
            nextRoad: nextRoad.isEmpty ? "直行" : nextRoad,
            maneuverSymbol: maneuverSymbol,
            distanceMeters: distanceMeters,
            etaMinutes: etaMinutes
        )

        if let activity = currentActivity {
            Task {
                await activity.update(ActivityContent(state: state, staleDate: nil))
            }
        } else {
            let attrs = NKNavActivityAttributes(destinationName: destination)
            currentActivity = try? Activity.request(
                attributes: attrs,
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil // Local-only updates: zero paid Push Notification entitlement needed!
            )
        }
        #endif
    }

    public func end() {
        #if canImport(ActivityKit)
        guard let activity = currentActivity else { return }
        currentActivity = nil
        Task {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        #endif
    }
}
