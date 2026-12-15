import Foundation
#if canImport(Darwin)
import Darwin
#endif
import CoreLocation
import CxxStdlib
import NKMapCore

/// Swift 6 Sendable vehicle mode mapped 1:1 to `nkmap::VehicleType`
public enum NKVehicleMode: UInt8, Sendable, CaseIterable, Codable, Identifiable {
    case car = 0        // 汽車 (Bit 0 = 0x001)
    case bigBike = 1    // 大型重機 >=250cc 黃/紅牌 (Bit 1 = 0x002)
    case scooter = 2    // 普通白/綠牌機車 <250cc (Bit 2 = 0x004)

    public var id: UInt8 { rawValue }

    public var displayName: String {
        switch self {
        case .car: return "汽車"
        case .bigBike: return "大型重機"
        case .scooter: return "白牌機車"
        }
    }

    public var sfSymbolName: String {
        switch self {
        case .car: return "car.fill"
        case .bigBike: return "motorcycle.fill"
        case .scooter: return "moped.fill"
        }
    }

    var cxxValue: nkmap.VehicleType {
        switch self {
        case .car: return .Car
        case .bigBike: return .BigBike
        case .scooter: return .Scooter
        }
    }
}

public enum NKRoadLayerLock: UInt8, Sendable, Codable, Equatable, Hashable {
    case automatic = 0
    case elevatedOnly = 1
    case surfaceOnly = 2
    case fastLaneOnly = 3
    case slowLaneOnly = 4

    public var displayBadge: String {
        switch self {
        case .automatic: return "智慧判別"
        case .elevatedOnly: return "鎖定高架"
        case .surfaceOnly: return "鎖定平面"
        case .fastLaneOnly: return "鎖定快車道"
        case .slowLaneOnly: return "鎖定慢車道"
        }
    }

    var cxxValue: nkmap.RoadLayerFilter {
        switch self {
        case .automatic: return .Auto
        case .elevatedOnly: return .ElevatedOnly
        case .surfaceOnly: return .SurfaceOnly
        case .fastLaneOnly: return .FastLaneOnly
        case .slowLaneOnly: return .SlowLaneOnly
        }
    }

    init(cxxValue: nkmap.RoadLayerFilter) {
        if cxxValue == .ElevatedOnly {
            self = .elevatedOnly
        } else if cxxValue == .SurfaceOnly {
            self = .surfaceOnly
        } else if cxxValue == .FastLaneOnly {
            self = .fastLaneOnly
        } else if cxxValue == .SlowLaneOnly {
            self = .slowLaneOnly
        } else {
            self = .automatic
        }
    }
}

public struct NKParallelRoadOption: Identifiable, Sendable, Equatable {
    public let id: UInt8
    public let targetLock: NKRoadLayerLock
    public let globalLinkID: UInt32
    public let label: String
    public let roadName: String
    public let distanceMeters: Double
    public let isCurrent: Bool

    public init(
        targetLock: NKRoadLayerLock,
        globalLinkID: UInt32,
        label: String,
        roadName: String,
        distanceMeters: Double,
        isCurrent: Bool
    ) {
        self.id = targetLock.rawValue
        self.targetLock = targetLock
        self.globalLinkID = globalLinkID
        self.label = label
        self.roadName = roadName
        self.distanceMeters = distanceMeters
        self.isCurrent = isCurrent
    }
}

public enum NKManeuverKind: UInt8, Sendable, Codable {
    case depart = 0
    case straight = 1
    case slightRight = 2
    case turnRight = 3
    case sharpRight = 4
    case slightLeft = 5
    case turnLeft = 6
    case sharpLeft = 7
    case uTurn = 8
    case twoStageLeftTurn = 9   // 台灣白牌機車兩段式左轉
    case enterRamp = 10
    case enterTunnel = 11
    case arrive = 12
    case enterRampLeft = 13     // Bug #28: 左側匝道 / 左出匯流
    case enterRoundabout = 14   // Bug #28: 進入圓環

    public var sfSymbolName: String {
        switch self {
        case .depart: return "location.north.line.fill"
        case .straight: return "arrow.up"
        case .slightRight: return "arrow.up.right"
        case .turnRight: return "arrow.turn.up.right"
        case .sharpRight: return "arrow.uturn.right"
        case .slightLeft: return "arrow.up.left"
        case .turnLeft: return "arrow.turn.up.left"
        case .sharpLeft: return "arrow.uturn.left"
        case .uTurn: return "arrow.uturn.down"
        case .twoStageLeftTurn: return "2.square.fill"
        case .enterRamp: return "arrow.up.right"
        case .enterRampLeft: return "arrow.up.left"
        case .enterRoundabout: return "arrow.triangle.2.circlepath"
        case .enterTunnel: return "road.lanes.curved.right"
        case .arrive: return "flag.checkered"
        }
    }
}

public struct NKRoutePreferences: Sendable, Codable, Equatable {
    public var vehicle: NKVehicleMode = .car
    public var avoidTolls: Bool = false
    public var fewerTrafficLights: Bool = false
    public var avoidNarrowAlleys: Bool = true
    public var unlockBigBikeFreeway: Bool = false
    public var startLayer: NKRoadLayerLock = .automatic
    /// v1.0.29 (Req #67): Integrate offline LocationTb.dat traffic speeds into route calculation & ETA
    public var useOfflineTraffic: Bool = true

    public init(
        vehicle: NKVehicleMode = .car,
        avoidTolls: Bool = false,
        fewerTrafficLights: Bool = false,
        avoidNarrowAlleys: Bool = true,
        unlockBigBikeFreeway: Bool = false,
        startLayer: NKRoadLayerLock = .automatic,
        useOfflineTraffic: Bool = true
    ) {
        self.vehicle = vehicle
        self.avoidTolls = avoidTolls
        self.fewerTrafficLights = fewerTrafficLights
        self.avoidNarrowAlleys = avoidNarrowAlleys
        self.unlockBigBikeFreeway = unlockBigBikeFreeway
        self.startLayer = startLayer
        self.useOfflineTraffic = useOfflineTraffic
    }
}

public struct NKRouteStep: Identifiable, Sendable {
    public let id = UUID()
    public let maneuver: NKManeuverKind
    public let roadName: String
    public let junctionImageName: String?
    public let distanceMeters: Double
    public let durationSeconds: Double
    public let coordinate: CLLocationCoordinate2D
    public let polylineVertexIndex: Int
    public let voiceSemanticCode: UInt32
    public let isElevated: Bool
    public let isTunnel: Bool
    public let junctionEndVertexIndex: Int
    public let hasTrafficLight: Bool
    public let roadFRC: UInt8
    public let laneCount: UInt8
    public let recommendedLaneMask: UInt8
    public let entersFastLane: Bool
    public let entersSlowLane: Bool
    public let isFirstIntersectionAfterSignal: Bool
    public let roundaboutExitNumber: UInt8
    public let isRoundaboutExit: Bool
    // v1.0.22 Integrated MAP datasets:
    public let signpostText: String?
    public let signpostBoardStyle: UInt8
    public let realImageDay: String?
    public let realImageNight: String?
    public let laneArrowMasks: [UInt16]

    public init(
        maneuver: NKManeuverKind,
        roadName: String,
        junctionImageName: String?,
        distanceMeters: Double,
        durationSeconds: Double,
        coordinate: CLLocationCoordinate2D,
        polylineVertexIndex: Int,
        voiceSemanticCode: UInt32,
        isElevated: Bool,
        isTunnel: Bool,
        junctionEndVertexIndex: Int? = nil,
        hasTrafficLight: Bool = false,
        roadFRC: UInt8 = 5,
        laneCount: UInt8 = 0,
        recommendedLaneMask: UInt8 = 0,
        entersFastLane: Bool = false,
        entersSlowLane: Bool = false,
        isFirstIntersectionAfterSignal: Bool = false,
        roundaboutExitNumber: UInt8 = 0,
        isRoundaboutExit: Bool = false,
        signpostText: String? = nil,
        signpostBoardStyle: UInt8 = 0,
        realImageDay: String? = nil,
        realImageNight: String? = nil,
        laneArrowMasks: [UInt16] = []
    ) {
        self.maneuver = maneuver
        self.roadName = roadName
        self.junctionImageName = junctionImageName
        self.distanceMeters = distanceMeters
        self.durationSeconds = durationSeconds
        self.coordinate = coordinate
        self.polylineVertexIndex = polylineVertexIndex
        self.voiceSemanticCode = voiceSemanticCode
        self.isElevated = isElevated
        self.isTunnel = isTunnel
        self.junctionEndVertexIndex = junctionEndVertexIndex ?? polylineVertexIndex
        self.hasTrafficLight = hasTrafficLight
        self.roadFRC = roadFRC
        self.laneCount = laneCount
        self.recommendedLaneMask = recommendedLaneMask
        self.entersFastLane = entersFastLane
        self.entersSlowLane = entersSlowLane
        self.isFirstIntersectionAfterSignal = isFirstIntersectionAfterSignal
        self.roundaboutExitNumber = roundaboutExitNumber
        self.isRoundaboutExit = isRoundaboutExit
        self.signpostText = signpostText
        self.signpostBoardStyle = signpostBoardStyle
        self.realImageDay = realImageDay
        self.realImageNight = realImageNight
        self.laneArrowMasks = laneArrowMasks
    }
}

public struct NKCalculatedRoute: Identifiable, Sendable {
    public let id = UUID()
    public let strategyLabel: String        // e.g. "最快推薦", "少紅綠燈", "避開收費"
    public let vehicle: NKVehicleMode
    public let totalDistanceMeters: Double
    public let expectedTravelTimeSeconds: Double
    public let trafficLightCount: UInt32
    public let twoStageLeftTurnCount: UInt32
    public let linkIDs: [UInt32]
    public let coordinates: [CLLocationCoordinate2D]
    public let steps: [NKRouteStep]
    public let computeTimeMs: Double
    public let trafficLightVertexIndices: [Int]
    public let unsignalizedLeftTurnVertexIndices: [Int]
    public let unsignalizedRightTurnVertexIndices: [Int]
    /// v1.0.29 (Req #67): Offline Traffic DB route summary
    public let trafficDelaySeconds: Double
    public let trafficModerateMeters: Double
    public let trafficCongestedMeters: Double
    public let usedOfflineTraffic: Bool

    public init(
        strategyLabel: String,
        vehicle: NKVehicleMode,
        totalDistanceMeters: Double,
        expectedTravelTimeSeconds: Double,
        trafficLightCount: UInt32,
        twoStageLeftTurnCount: UInt32,
        linkIDs: [UInt32] = [],
        coordinates: [CLLocationCoordinate2D],
        steps: [NKRouteStep],
        computeTimeMs: Double,
        trafficLightVertexIndices: [Int] = [],
        unsignalizedLeftTurnVertexIndices: [Int] = [],
        unsignalizedRightTurnVertexIndices: [Int] = [],
        trafficDelaySeconds: Double = 0.0,
        trafficModerateMeters: Double = 0.0,
        trafficCongestedMeters: Double = 0.0,
        usedOfflineTraffic: Bool = false
    ) {
        self.strategyLabel = strategyLabel
        self.vehicle = vehicle
        self.totalDistanceMeters = totalDistanceMeters
        self.expectedTravelTimeSeconds = expectedTravelTimeSeconds
        self.trafficLightCount = trafficLightCount
        self.twoStageLeftTurnCount = twoStageLeftTurnCount
        self.linkIDs = linkIDs
        self.coordinates = coordinates
        self.steps = steps
        self.computeTimeMs = computeTimeMs
        self.trafficLightVertexIndices = trafficLightVertexIndices
        self.unsignalizedLeftTurnVertexIndices = unsignalizedLeftTurnVertexIndices
        self.unsignalizedRightTurnVertexIndices = unsignalizedRightTurnVertexIndices
        self.trafficDelaySeconds = trafficDelaySeconds
        self.trafficModerateMeters = trafficModerateMeters
        self.trafficCongestedMeters = trafficCongestedMeters
        self.usedOfflineTraffic = usedOfflineTraffic
    }
}

public struct NKRoadSnapInfo: Sendable {
    public let globalLinkID: UInt32
    public let snappedCoordinate: CLLocationCoordinate2D
    public let distanceMeters: Double
    public let matchScore: Double
    public let fractionAlongLink: Double
    public let snappedForwardSE: Bool
    public let roadHeadingDegrees: Double
    public let roadName: String
    public let laneLabel: String
    public let nearbyDoorplate: String
    public let speedLimitKmh: Int
    public let isElevated: Bool
    public let isRamp: Bool
    public let isTunnel: Bool
    public let hasParallelElevatedOrSurface: Bool
    public let isWrongWay: Bool
    public let routeNumber: String
    public let routeDirection: String
    public let routeMileageKm: Double?
    // v1.0.22 Integrated MAP datasets:
    public let adminDistrict: String
    public let heightLimitMeters: Float
    public let openShoulderActive: Bool
    public let openShoulderSpeedKmh: Int
    public let openShoulderHours: String
    public let roadkillHazardAhead: Bool
    public let roadkillDistanceMeters: Double
    public let nextHighwayFacilityName: String
    public let nextHighwayFacilityDistMeters: Double

    public init(
        globalLinkID: UInt32,
        snappedCoordinate: CLLocationCoordinate2D,
        distanceMeters: Double,
        matchScore: Double = 0.0,
        fractionAlongLink: Double,
        snappedForwardSE: Bool,
        roadHeadingDegrees: Double,
        roadName: String,
        laneLabel: String,
        nearbyDoorplate: String,
        speedLimitKmh: Int,
        isElevated: Bool,
        isRamp: Bool = false,
        isTunnel: Bool,
        hasParallelElevatedOrSurface: Bool,
        isWrongWay: Bool = false,
        routeNumber: String = "",
        routeDirection: String = "",
        routeMileageKm: Double? = nil,
        adminDistrict: String = "",
        heightLimitMeters: Float = 0.0,
        openShoulderActive: Bool = false,
        openShoulderSpeedKmh: Int = 0,
        openShoulderHours: String = "",
        roadkillHazardAhead: Bool = false,
        roadkillDistanceMeters: Double = 0.0,
        nextHighwayFacilityName: String = "",
        nextHighwayFacilityDistMeters: Double = 0.0
    ) {
        self.globalLinkID = globalLinkID
        self.snappedCoordinate = snappedCoordinate
        self.distanceMeters = distanceMeters
        self.matchScore = matchScore
        self.fractionAlongLink = fractionAlongLink
        self.snappedForwardSE = snappedForwardSE
        self.roadHeadingDegrees = roadHeadingDegrees
        self.roadName = roadName
        self.laneLabel = laneLabel
        self.nearbyDoorplate = nearbyDoorplate
        self.speedLimitKmh = speedLimitKmh
        self.isElevated = isElevated
        self.isRamp = isRamp
        self.isTunnel = isTunnel
        self.hasParallelElevatedOrSurface = hasParallelElevatedOrSurface
        self.isWrongWay = isWrongWay
        self.routeNumber = routeNumber
        self.routeDirection = routeDirection
        self.routeMileageKm = routeMileageKm
        self.adminDistrict = adminDistrict
        self.heightLimitMeters = heightLimitMeters
        self.openShoulderActive = openShoulderActive
        self.openShoulderSpeedKmh = openShoulderSpeedKmh
        self.openShoulderHours = openShoulderHours
        self.roadkillHazardAhead = roadkillHazardAhead
        self.roadkillDistanceMeters = roadkillDistanceMeters
        self.nextHighwayFacilityName = nextHighwayFacilityName
        self.nextHighwayFacilityDistMeters = nextHighwayFacilityDistMeters
    }
}

public struct NKAddressItem: Identifiable, Sendable {
    public let id = UUID()
    public let fullAddress: String
    public let county: String
    public let town: String
    public let road: String
    public let doorplate: String
    public let coordinate: CLLocationCoordinate2D
}

public struct NKPoiItem: Identifiable, Sendable {
    public let id: UInt32
    public let name: String
    public let branchName: String
    public let address: String
    public let phone: String
    public let distanceMeters: Double
    public let coordinate: CLLocationCoordinate2D
}

public struct NKIntersectionItem: Identifiable, Sendable {
    public let id = UUID()
    public let description: String
    public let roadA: String
    public let roadB: String
    public let coordinate: CLLocationCoordinate2D
}

public struct NKSpeedCameraAlert: Identifiable, Sendable {
    public let id: Int32
    public let coordinate: CLLocationCoordinate2D
    public let distanceMeters: Double
    public let speedLimitKmh: Int
    public let category: UInt8
    public let extraZoneLengthMeters: Int
    public let isOverspeed: Bool
    public let overspeedDeltaKmh: Double
    public let camType: UInt8
    public let globalLinkID: UInt32
    public let endCameraID: Int32
    public let roadName: String
    public let techFlags: UInt64
    public let techItemCount: UInt8
    public let techItemsText: String

    public init(
        id: Int32,
        coordinate: CLLocationCoordinate2D,
        distanceMeters: Double,
        speedLimitKmh: Int,
        category: UInt8,
        extraZoneLengthMeters: Int,
        isOverspeed: Bool,
        overspeedDeltaKmh: Double,
        camType: UInt8 = 0,
        globalLinkID: UInt32 = 0,
        endCameraID: Int32 = 0,
        roadName: String = "",
        techFlags: UInt64 = 0,
        techItemCount: UInt8 = 0,
        techItemsText: String = ""
    ) {
        self.id = id
        self.coordinate = coordinate
        self.distanceMeters = distanceMeters
        self.speedLimitKmh = speedLimitKmh
        self.category = category
        self.extraZoneLengthMeters = extraZoneLengthMeters
        self.isOverspeed = isOverspeed
        self.overspeedDeltaKmh = overspeedDeltaKmh
        self.camType = camType
        self.globalLinkID = globalLinkID
        self.endCameraID = endCameraID
        self.roadName = roadName
        self.techFlags = techFlags
        self.techItemCount = techItemCount
        self.techItemsText = techItemsText
    }

    public var techItemsList: [String] {
        guard !techItemsText.isEmpty else { return [] }
        return techItemsText.split(separator: "、").map(String.init)
    }

    public var categoryLabel: String {
        switch category {
        case 2: return camType == 5 ? "區間終點" : "區間測速"
        case 3: return "闖紅燈測速"
        case 7: return "闖紅燈照相"
        case 6:
            if techItemCount == 1 && !techItemsText.isEmpty {
                return techItemsText
            }
            return techItemCount >= 2 ? "多種科技執法" : "科技執法"
        case 1: return "常有取締"
        default: return speedLimitKmh > 0 ? "固定測速" : "科技執法"
        }
    }
}

/// Req #18: Active Section Speed Enforcement live tracking state.
public struct NKSectionSpeedZoneState: Sendable, Equatable {
    public let startCameraID: Int32
    public let endCameraID: Int32
    public let speedLimitKmh: Int
    public let zoneLengthMeters: Int
    public let roadName: String
    public var traveledMeters: Double
    public var elapsedSeconds: Double
    public var averageSpeedKmh: Double
    public var remainingMeters: Double
    /// v1.0.24 (Req #53) + v1.0.30 (Req #68): When average speed exceeds limit + tolerance, floored multiple-of-10 km/h
    /// target speed (capped at `speedLimitKmh`) used for voice TTS overspeed recovery alerts.
    public var recommendedTargetSpeedKmh: Int?
    /// v1.0.30 (Req #69): Exact integer recommended speed (km/h, capped at `speedLimitKmh`) shown as `均速/建議` on HUD.
    public var recommendedExactSpeedKmh: Int?
    public let latitude: Double
    public let longitude: Double

    public var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    public init(
        startCameraID: Int32,
        endCameraID: Int32,
        speedLimitKmh: Int,
        zoneLengthMeters: Int,
        roadName: String,
        traveledMeters: Double,
        elapsedSeconds: Double,
        averageSpeedKmh: Double,
        remainingMeters: Double,
        recommendedTargetSpeedKmh: Int? = nil,
        recommendedExactSpeedKmh: Int? = nil,
        coordinate: CLLocationCoordinate2D
    ) {
        self.startCameraID = startCameraID
        self.endCameraID = endCameraID
        self.speedLimitKmh = speedLimitKmh
        self.zoneLengthMeters = zoneLengthMeters
        self.roadName = roadName
        self.traveledMeters = traveledMeters
        self.elapsedSeconds = elapsedSeconds
        self.averageSpeedKmh = averageSpeedKmh
        self.remainingMeters = remainingMeters
        self.recommendedTargetSpeedKmh = recommendedTargetSpeedKmh
        self.recommendedExactSpeedKmh = recommendedExactSpeedKmh
        self.latitude = coordinate.latitude
        self.longitude = coordinate.longitude
    }
}

/// Req #20: Detailed Speed Camera / Tech Enforcement info card shown when tapping map or HUD enforcement icon.
public struct NKEnforcementDetailItem: Identifiable, Sendable, Equatable {
    public let id: Int32
    public let cameraID: Int32
    public let category: UInt8
    public let camType: UInt8
    public let speedLimitKmh: Int
    public let zoneLengthMeters: Int
    public let roadName: String
    public let distanceMeters: Double?
    public let latitude: Double
    public let longitude: Double
    public let techFlags: UInt64
    public let techItemCount: UInt8
    public let techItemsText: String
    public let descriptionText: String

    public var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    public var techItemsList: [String] {
        guard !techItemsText.isEmpty else { return [] }
        return techItemsText.split(separator: "、").map(String.init)
    }

    public var title: String {
        switch category {
        case 2: return camType == 5 ? "區間測速終點門架" : "區間測速起點門架"
        case 3: return "闖紅燈兼測速照相"
        case 7: return "闖紅燈照相"
        case 6:
            if techItemCount == 1 && !techItemsText.isEmpty {
                return "科技執法・\(techItemsText)"
            }
            return techItemCount >= 2 ? "多功能科技執法（\(techItemCount) 項取締）" : Self.inferredTechEnforcementTitle(roadName: roadName)
        case 1: return "常有流動測速取締"
        default: return speedLimitKmh > 0 ? "固定式測速照相" : "科技執法監測點"
        }
    }

    private static func inferredTechEnforcementTitle(roadName: String) -> String {
        if roadName.contains("國道") || roadName.contains("快速") || roadName.contains("高架") || roadName.contains("交流道") || roadName.contains("匝道") {
            return "高快速道路科技執法"
        }
        if roadName.contains("隧道") || roadName.contains("橋") {
            return "橋梁／隧道科技執法"
        }
        return "路口科技執法"
    }

    public init(
        cameraID: Int32,
        category: UInt8,
        camType: UInt8 = 0,
        speedLimitKmh: Int,
        zoneLengthMeters: Int = 0,
        roadName: String = "",
        distanceMeters: Double? = nil,
        coordinate: CLLocationCoordinate2D,
        techFlags: UInt64 = 0,
        techItemCount: UInt8 = 0,
        techItemsText: String = "",
        descriptionText: String? = nil
    ) {
        self.id = cameraID != 0 ? cameraID : Int32(clamping: Int((coordinate.latitude * 100_000).rounded()) ^ Int((coordinate.longitude * 100_000).rounded()))
        self.cameraID = cameraID
        self.category = category
        self.camType = camType
        self.speedLimitKmh = speedLimitKmh
        self.zoneLengthMeters = zoneLengthMeters
        self.roadName = roadName
        self.distanceMeters = distanceMeters
        self.latitude = coordinate.latitude
        self.longitude = coordinate.longitude
        self.techFlags = techFlags
        self.techItemCount = techItemCount
        self.techItemsText = techItemsText
        self.descriptionText = descriptionText ?? Self.defaultDescription(
            category: category,
            camType: camType,
            speedLimitKmh: speedLimitKmh,
            zoneLengthMeters: zoneLengthMeters,
            roadName: roadName,
            techItemsText: techItemsText
        )
    }

    public static func defaultDescription(
        category: UInt8,
        camType: UInt8,
        speedLimitKmh: Int,
        zoneLengthMeters: Int,
        roadName: String = "",
        techItemsText: String = ""
    ) -> String {
        if category == 2 || camType == 4 || camType == 5 {
            if zoneLengthMeters > 0 {
                return "偵測路段平均車速（區間全長約 \(zoneLengthMeters) 公尺），請控制定速避免均速超標。"
            }
            return "區間平均車速執法起訖門架，計算通過起迄點之平均時速。"
        }
        if category == 7 || camType == 2 {
            return "固定式闖紅燈與越線停等自動化照相取締點（無測速功能），路口切勿搶黃燈與超越停止線。"
        }
        if category == 3 || camType == 3 {
            return speedLimitKmh > 0
                ? "固定式闖紅燈兼測速照相（速限 \(speedLimitKmh) km/h），同時偵測超速、闖紅燈與越線。"
                : "路口闖紅燈、越線停等自動化照相取締點。"
        }
        if category == 6 || camType == 6 || speedLimitKmh == 0 {
            if !techItemsText.isEmpty {
                return "本點位 AI 科技執法自動錄影舉發項目：\(techItemsText)。請務必遵守標誌標線與路口停讓規定。"
            }
            if roadName.contains("國道") || roadName.contains("快速") || roadName.contains("高架") || roadName.contains("交流道") || roadName.contains("匝道") {
                return "高快速道路／匝道 AI 科技執法：自動偵測違規跨線、插隊或禁行違規行為。"
            }
            return "市區路口 AI 科技執法監測點，請依標誌標線與號誌行駛並禮讓行人。"
        }
        if category == 1 {
            return "常有警政移動式三腳架或巡邏測速取締熱區，請依速限平穩行駛。"
        }
        return speedLimitKmh > 0
            ? "固定式測速桿，偵測行經車輛瞬時車速是否超過速限 \(speedLimitKmh) km/h。"
            : "固定式執法攝影監測點，請依道路標線行駛。"
    }
}

public struct NKVirtualGateEvent: Identifiable, Sendable, Codable {
    public let id: UUID
    public let cameraID: Int32
    public let latitude: Double
    public let longitude: Double
    public let crossingTimestamp: TimeInterval
    public let passSpeedKmh: Double
    public let speedLimitKmh: Int
    public let speedDeltaKmh: Double
    public let lateralOffsetMeters: Double
    public let category: UInt8
    public let zoneLengthMeters: Int

    public init(
        id: UUID,
        cameraID: Int32,
        latitude: Double,
        longitude: Double,
        crossingTimestamp: TimeInterval,
        passSpeedKmh: Double,
        speedLimitKmh: Int,
        speedDeltaKmh: Double,
        lateralOffsetMeters: Double,
        category: UInt8,
        zoneLengthMeters: Int
    ) {
        self.id = id
        self.cameraID = cameraID
        self.latitude = latitude
        self.longitude = longitude
        self.crossingTimestamp = crossingTimestamp
        self.passSpeedKmh = passSpeedKmh
        self.speedLimitKmh = speedLimitKmh
        self.speedDeltaKmh = speedDeltaKmh
        self.lateralOffsetMeters = lateralOffsetMeters
        self.category = category
        self.zoneLengthMeters = zoneLengthMeters
    }
}

public struct NKCctvStationItem: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let streamCode: String
    public let coordinate: CLLocationCoordinate2D
    public let mileageMeters: Int32
    public let isExit: Bool
}

public struct NKMapDiagnostics: Sendable {
    public let roadLinks: Int
    public let roadNodes: Int
    public let doorplates: UInt32
    public let pois: UInt32
    public let speedCameras: Int
    public let voiceClips: Int
    public let trafficCorridors: Int

    public init(
        roadLinks: Int,
        roadNodes: Int,
        doorplates: UInt32,
        pois: UInt32,
        speedCameras: Int,
        voiceClips: Int,
        trafficCorridors: Int = 0
    ) {
        self.roadLinks = roadLinks
        self.roadNodes = roadNodes
        self.doorplates = doorplates
        self.pois = pois
        self.speedCameras = speedCameras
        self.voiceClips = voiceClips
        self.trafficCorridors = trafficCorridors
    }
}

// MARK: - Testable Routing & Map Engine Seam (`ARCH-01` & `#Preview` Isolation)

public protocol NKMapRoutingClient: Sendable {
    func calculateRoute(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        originHeadingDegrees: Double?,
        preferences: NKRoutePreferences,
        strategyLabel: String,
        isReroute: Bool,
        rerouteBufferMeters: Double
    ) async -> NKCalculatedRoute?

    func calculateRouteAlternatives(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        originHeadingDegrees: Double?,
        basePreferences: NKRoutePreferences
    ) async -> [NKCalculatedRoute]

    func snapLocation(
        _ coordinate: CLLocationCoordinate2D,
        headingDegrees: Double?,
        vehicle: NKVehicleMode,
        layerLock: NKRoadLayerLock,
        unlockBigBikeFreeway: Bool,
        previousLinkID: UInt32?,
        activeRouteLinkIDs: [UInt32]
    ) async -> NKRoadSnapInfo?

    func areLinksConnected(_ linkA: UInt32, _ linkB: UInt32) async -> Bool
    func areLinksForwardConnected(
        _ prevLinkID: UInt32,
        prevForwardSE: Bool,
        to nextLinkID: UInt32,
        nextForwardSE: Bool
    ) async -> Bool

    func parallelRoadOptions(
        at coordinate: CLLocationCoordinate2D,
        headingDegrees: Double?,
        vehicle: NKVehicleMode,
        unlockBigBikeFreeway: Bool,
        currentLinkID: UInt32?
    ) async -> [NKParallelRoadOption]

    func approachingCameras(
        at coordinate: CLLocationCoordinate2D,
        headingDegrees: Double,
        speedKmh: Double,
        lookaheadMeters: Double
    ) async -> [NKSpeedCameraAlert]

    func approachingCamerasOnRoad(
        snappedLinkID: UInt32,
        snappedForwardSE: Bool,
        fractionAlongLink: Double,
        speedKmh: Double,
        lookaheadMeters: Double
    ) async -> [NKSpeedCameraAlert]

    func approachingCamerasAlongRoute(
        snappedLinkID: UInt32,
        snappedForwardSE: Bool,
        fractionAlongLink: Double,
        routeLinkIDs: [UInt32],
        startRouteIndex: Int,
        speedKmh: Double,
        lookaheadMeters: Double
    ) async -> [NKSpeedCameraAlert]

    func evaluateVirtualGate(
        from prevCoord: CLLocationCoordinate2D,
        prevTime: TimeInterval,
        prevSpeedKmh: Double,
        to currCoord: CLLocationCoordinate2D,
        currTime: TimeInterval,
        currSpeedKmh: Double
    ) async -> [NKVirtualGateEvent]

    func junctionImagePngData(named name: String, underpass: Bool) async -> Data?

    func realImagePngData(named name: String) async -> Data?

    func cameraDetails(id: Int32) async -> NKEnforcementDetailItem?
}

public extension NKMapRoutingClient {
    func realImagePngData(named name: String) async -> Data? {
        nil
    }
    func calculateRoute(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        originHeadingDegrees: Double? = nil,
        preferences: NKRoutePreferences,
        strategyLabel: String = "推薦路線"
    ) async -> NKCalculatedRoute? {
        await calculateRoute(
            from: origin,
            to: destination,
            originHeadingDegrees: originHeadingDegrees,
            preferences: preferences,
            strategyLabel: strategyLabel,
            isReroute: false,
            rerouteBufferMeters: 0.0
        )
    }
}

/// Deterministic in-memory mock engine for Xcode `#Preview`s and unit tests without mounting a 2.8 GB `MAP` folder.
public struct NKPreviewMapRoutingClient: NKMapRoutingClient {
    public init() {}

    public func calculateRoute(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        originHeadingDegrees: Double?,
        preferences: NKRoutePreferences,
        strategyLabel: String,
        isReroute: Bool,
        rerouteBufferMeters: Double
    ) async -> NKCalculatedRoute? {
        let mid = CLLocationCoordinate2D(
            latitude: (origin.latitude + destination.latitude) * 0.5,
            longitude: (origin.longitude + destination.longitude) * 0.5
        )
        let steps = [
            NKRouteStep(
                maneuver: .depart,
                roadName: "信義路五段",
                junctionImageName: nil,
                distanceMeters: 0,
                durationSeconds: 0,
                coordinate: origin,
                polylineVertexIndex: 0,
                voiceSemanticCode: 900001,
                isElevated: false,
                isTunnel: false
            ),
            NKRouteStep(
                maneuver: preferences.vehicle == .scooter ? .twoStageLeftTurn : .turnLeft,
                roadName: "松仁路",
                junctionImageName: nil,
                distanceMeters: 420,
                durationSeconds: 45,
                coordinate: mid,
                polylineVertexIndex: 1,
                voiceSemanticCode: 500528,
                isElevated: false,
                isTunnel: false
            ),
            NKRouteStep(
                maneuver: .arrive,
                roadName: "目的地",
                junctionImageName: nil,
                distanceMeters: 850,
                durationSeconds: 95,
                coordinate: destination,
                polylineVertexIndex: 2,
                voiceSemanticCode: 900016,
                isElevated: false,
                isTunnel: false
            )
        ]
        return NKCalculatedRoute(
            strategyLabel: strategyLabel,
            vehicle: preferences.vehicle,
            totalDistanceMeters: 1270,
            expectedTravelTimeSeconds: 140,
            trafficLightCount: 3,
            twoStageLeftTurnCount: preferences.vehicle == .scooter ? 1 : 0,
            coordinates: [origin, mid, destination],
            steps: steps,
            computeTimeMs: 4.2
        )
    }

    public func calculateRouteAlternatives(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        originHeadingDegrees: Double?,
        basePreferences: NKRoutePreferences
    ) async -> [NKCalculatedRoute] {
        guard let r1 = await calculateRoute(
            from: origin,
            to: destination,
            originHeadingDegrees: originHeadingDegrees,
            preferences: basePreferences,
            strategyLabel: "最快推薦"
        ) else { return [] }
        return [r1]
    }

    public func snapLocation(
        _ coordinate: CLLocationCoordinate2D,
        headingDegrees: Double?,
        vehicle: NKVehicleMode,
        layerLock: NKRoadLayerLock,
        unlockBigBikeFreeway: Bool,
        previousLinkID: UInt32? = nil,
        activeRouteLinkIDs: [UInt32] = []
    ) async -> NKRoadSnapInfo? {
        NKRoadSnapInfo(
            globalLinkID: 1,
            snappedCoordinate: coordinate,
            distanceMeters: 1.5,
            matchScore: 1.5,
            fractionAlongLink: 0.35,
            snappedForwardSE: true,
            roadHeadingDegrees: headingDegrees ?? 90.0,
            roadName: "仁愛路四段",
            laneLabel: layerLock == .slowLaneOnly ? "慢車道" : (layerLock == .elevatedOnly ? "高架道路" : "快車道"),
            nearbyDoorplate: "110號",
            speedLimitKmh: 50,
            isElevated: layerLock == .elevatedOnly,
            isTunnel: false,
            hasParallelElevatedOrSurface: true
        )
    }

    public func areLinksConnected(_ linkA: UInt32, _ linkB: UInt32) async -> Bool {
        linkA == linkB
    }

    public func areLinksForwardConnected(
        _ prevLinkID: UInt32,
        prevForwardSE: Bool,
        to nextLinkID: UInt32,
        nextForwardSE: Bool
    ) async -> Bool {
        prevLinkID == nextLinkID
    }

    public func parallelRoadOptions(
        at coordinate: CLLocationCoordinate2D,
        headingDegrees: Double?,
        vehicle: NKVehicleMode,
        unlockBigBikeFreeway: Bool,
        currentLinkID: UInt32?
    ) async -> [NKParallelRoadOption] {
        [
            NKParallelRoadOption(targetLock: .fastLaneOnly, globalLinkID: 1, label: "快車道", roadName: "仁愛路四段", distanceMeters: 1.5, isCurrent: true),
            NKParallelRoadOption(targetLock: .slowLaneOnly, globalLinkID: 2, label: "慢車道", roadName: "仁愛路四段", distanceMeters: 8.2, isCurrent: false)
        ]
    }

    public func approachingCameras(
        at coordinate: CLLocationCoordinate2D,
        headingDegrees: Double,
        speedKmh: Double,
        lookaheadMeters: Double
    ) async -> [NKSpeedCameraAlert] {
        []
    }

    public func approachingCamerasOnRoad(
        snappedLinkID: UInt32,
        snappedForwardSE: Bool,
        fractionAlongLink: Double,
        speedKmh: Double,
        lookaheadMeters: Double
    ) async -> [NKSpeedCameraAlert] {
        []
    }

    public func approachingCamerasAlongRoute(
        snappedLinkID: UInt32,
        snappedForwardSE: Bool,
        fractionAlongLink: Double,
        routeLinkIDs: [UInt32],
        startRouteIndex: Int,
        speedKmh: Double,
        lookaheadMeters: Double
    ) async -> [NKSpeedCameraAlert] {
        []
    }

    public func evaluateVirtualGate(
        from prevCoord: CLLocationCoordinate2D,
        prevTime: TimeInterval,
        prevSpeedKmh: Double,
        to currCoord: CLLocationCoordinate2D,
        currTime: TimeInterval,
        currSpeedKmh: Double
    ) async -> [NKVirtualGateEvent] {
        []
    }

    public func junctionImagePngData(named name: String, underpass: Bool) async -> Data? {
        nil
    }

    public func cameraDetails(id: Int32) async -> NKEnforcementDetailItem? {
        NKEnforcementDetailItem(
            cameraID: id,
            category: 5,
            camType: 1,
            speedLimitKmh: 50,
            zoneLengthMeters: 0,
            roadName: "仁愛路四段",
            distanceMeters: nil,
            coordinate: CLLocationCoordinate2D(latitude: 25.0375, longitude: 121.5498)
        )
    }
}

// MARK: - Production Multi-Reader Concurrent C++20 Engine (`CONC-02` & `DEF-10c` Hardened)

/// Multi-reader concurrent engine backed by `pthread_rwlock_t` + dedicated concurrent GCD queue (`engineQueue`).
///
/// `@unchecked Sendable` Safety Invariants (`swift-concurrency` Specification):
/// 1. **Mutable State**: `ctx` (`nkmap.NKMapContext`), `activeMapRootURL` (`URL?`), and `rwLock` (`pthread_rwlock_t`).
/// 2. **Synchronization Primitive**: `rwLock` (`pthread_rwlock_rdlock` for concurrent read-only queries;
///    `pthread_rwlock_wrlock` for exclusive `openMapDirectory` / `close` lifecycle mutations).
/// 3. **Executor Offloading (`SE-0461` & Pool Starvation Safe)**: Every `async` entry point dispatches onto
///    `engineQueue` via `withCheckedContinuation`, guaranteeing C++ `mmap` / zlib / A* work NEVER inherits `@MainActor`
///    and NEVER blocks Swift's limited cooperative thread pool.
/// 4. **Zero Escaping Pointers**: All C++ `std::vector` / `std::string` buffers are copied into owned `Sendable`
///    Swift value types (`Data`, `String`, `[CLLocationCoordinate2D]`) before releasing `rwLock`.
public final class NKMapEngine: NKMapRoutingClient, @unchecked Sendable {
    public static let shared = NKMapEngine()

    private var rwLock = pthread_rwlock_t()
    private var ctx = nkmap.NKMapContext()
    private var storedMapRootURL: URL?
    // v1.0.21 Thermal Fix: Thread-safe 24MB in-memory LRU cache of encoded MVT tiles so panning/rotating
    // does not repeatedly zlib-decompress map.tzip + city.tzip + re-encode Protobuf on CPU!
    private let mvtTileCache: NSCache<NSNumber, NSData> = {
        let c = NSCache<NSNumber, NSData>()
        c.countLimit = 256
        c.totalCostLimit = 24 * 1024 * 1024
        return c
    }()
    private let engineQueue = DispatchQueue(
        label: "com.personal.nknav.mapengine",
        qos: .userInitiated,
        attributes: .concurrent
    )

    public init() {
        pthread_rwlock_init(&rwLock, nil)
    }

    deinit {
        pthread_rwlock_destroy(&rwLock)
    }

    @inline(__always)
    private func withReadLock<T>(_ body: () -> T) -> T {
        pthread_rwlock_rdlock(&rwLock)
        defer { pthread_rwlock_unlock(&rwLock) }
        return body()
    }

    @inline(__always)
    private func withWriteLock<T>(_ body: () -> T) -> T {
        pthread_rwlock_wrlock(&rwLock)
        defer { pthread_rwlock_unlock(&rwLock) }
        return body()
    }

    private func runConcurrentRead<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
            engineQueue.async { [self] in
                pthread_rwlock_rdlock(&rwLock)
                let result = work()
                pthread_rwlock_unlock(&rwLock)
                continuation.resume(returning: result)
            }
        }
    }

    private func runExclusiveWrite<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
            engineQueue.async(flags: .barrier) { [self] in
                pthread_rwlock_wrlock(&rwLock)
                let result = work()
                pthread_rwlock_unlock(&rwLock)
                continuation.resume(returning: result)
            }
        }
    }

    public var activeMapRootURL: URL? {
        withReadLock { storedMapRootURL }
    }

    public func openMapDirectory(at directoryURL: URL) async -> Bool {
        await runExclusiveWrite { [self] () -> Bool in
            mvtTileCache.removeAllObjects()
            let pathStr = std.string(directoryURL.path(percentEncoded: false))
            let ok = ctx.openMapDirectory(pathStr)
            storedMapRootURL = ok ? directoryURL : nil
            return ok
        }
    }

    /// Audit #3 (v1.0.25): Builds the 898k POI spatial grid off-main on a low-priority utility queue
    /// under a shared read lock so cold-start map rendering and routing never wait for POI indexing!
    public func warmUpOfflineSearchIndex() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async { [self] in
                pthread_rwlock_rdlock(&rwLock)
                ctx.warmUpOfflineSearchIndex()
                pthread_rwlock_unlock(&rwLock)
                continuation.resume()
            }
        }
    }

    public func close() async {
        await runExclusiveWrite { [self] () -> Void in
            mvtTileCache.removeAllObjects()
            ctx.close()
            storedMapRootURL = nil
        }
    }

    public var isLoaded: Bool {
        withReadLock { ctx.isOpen() }
    }

    public func diagnostics() async -> NKMapDiagnostics {
        await runConcurrentRead { [self] () -> NKMapDiagnostics in
            NKMapDiagnostics(
                roadLinks: Int(ctx.roadLinkCount()),
                roadNodes: Int(ctx.roadNodeCount()),
                doorplates: ctx.doorplateCount(),
                pois: ctx.poiCount(),
                speedCameras: Int(ctx.speedCameraCount()),
                voiceClips: Int(ctx.voiceClipCount()),
                trafficCorridors: Int(ctx.trafficCorridorCount())
            )
        }
    }

    @inline(__always)
    private static func makeWgs(_ coord: CLLocationCoordinate2D) -> nkmap.Wgs84Coord {
        var c = nkmap.Wgs84Coord()
        c.lon = coord.longitude
        c.lat = coord.latitude
        return c
    }

    @inline(__always)
    private static func copyByteVector(_ vec: nkmap.ByteVector) -> Data? {
        let count = Int(vec.size())
        guard count > 0 else { return nil }
        var out = Data(count: count)
        out.withUnsafeMutableBytes { rawBuf in
            if let dst = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) {
                nkmap.copyBytesOut(vec, dst, vec.size())
            }
        }
        return out
    }

    // MARK: - Parallel On-the-Fly MapLibre Metal MVT v2.1 Tile Generation (with 24MB LRU Tile Cache)

    public func clearVectorTileCache() {
        mvtTileCache.removeAllObjects()
    }

    public func vectorTileMvtData(z: Int32, x: Int32, y: Int32) async -> Data {
        // Include 15-minute local time bucket in cache key so offline LocationTb.dat traffic shading refreshes naturally!
        let timeBucket = UInt64(Int(Date().timeIntervalSince1970 / 900.0) & 0xFF)
        let packedKey = (timeBucket << 52)
            | ((UInt64(UInt32(bitPattern: z)) & 0x3F) << 44)
            | ((UInt64(UInt32(bitPattern: x)) & 0x3FFFFF) << 22)
            | (UInt64(UInt32(bitPattern: y)) & 0x3FFFFF)
        let cacheKey = NSNumber(value: packedKey)
        if let cached = mvtTileCache.object(forKey: cacheKey) {
            return cached as Data
        }
        let encoded = await runConcurrentRead { [self] () -> Data in
            guard ctx.isOpen() else { return Data() }
            let vec = ctx.getVectorTileMvt(z, x, y)
            return Self.copyByteVector(vec) ?? Data()
        }
        if !encoded.isEmpty {
            mvtTileCache.setObject(encoded as NSData, forKey: cacheKey, cost: encoded.count)
        }
        return encoded
    }

    // MARK: - 3-Vehicle Taiwan Routing & Multi-Option Comparison

    public func calculateRoute(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        originHeadingDegrees: Double?,
        preferences: NKRoutePreferences,
        strategyLabel: String,
        isReroute: Bool,
        rerouteBufferMeters: Double
    ) async -> NKCalculatedRoute? {
        await runConcurrentRead { [self] () -> NKCalculatedRoute? in
            calculateRouteSync(
                from: origin,
                to: destination,
                originHeadingDegrees: originHeadingDegrees,
                preferences: preferences,
                strategyLabel: strategyLabel,
                isReroute: isReroute,
                rerouteBufferMeters: rerouteBufferMeters
            )
        }
    }

    private func calculateRouteSync(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        originHeadingDegrees: Double?,
        preferences: NKRoutePreferences,
        strategyLabel: String,
        isReroute: Bool = false,
        rerouteBufferMeters: Double = 0.0
    ) -> NKCalculatedRoute? {
        guard ctx.isOpen() else { return nil }
        var opts = nkmap.RouteOptions()
        opts.vehicle = preferences.vehicle.cxxValue
        opts.avoid_tolls = preferences.avoidTolls
        opts.fewer_traffic_lights = preferences.fewerTrafficLights
        opts.avoid_narrow_alleys = preferences.avoidNarrowAlleys
        opts.unlock_bigbike_freeway = preferences.unlockBigBikeFreeway
        opts.start_layer = preferences.startLayer.cxxValue
        opts.use_offline_traffic = preferences.useOfflineTraffic
        opts.is_reroute = isReroute
        opts.reroute_buffer_m = rerouteBufferMeters
        if let hdg = originHeadingDegrees, hdg >= 0 {
            opts.has_origin_heading = true
            opts.origin_heading_deg = hdg
        }

        let orig = Self.makeWgs(origin)
        let dest = Self.makeWgs(destination)
        let res = ctx.calculateRoute(orig, dest, opts)
        guard res.success else { return nil }

        var coords: [CLLocationCoordinate2D] = []
        coords.reserveCapacity(res.geometry.size())
        for i in 0..<res.geometry.size() {
            let pt = res.geometry[i]
            coords.append(CLLocationCoordinate2D(latitude: pt.lat, longitude: pt.lon))
        }

        var steps: [NKRouteStep] = []
        steps.reserveCapacity(res.steps.size())
        for i in 0..<res.steps.size() {
            let st = res.steps[i]
            let junc = String(st.junction_image_name)
            let spText = String(st.signpost_text)
            let riDay = String(st.real_image_day)
            let riNight = String(st.real_image_night)
            var arrowMasks: [UInt16] = []
            arrowMasks.reserveCapacity(st.lane_arrow_masks.size())
            for k in 0..<st.lane_arrow_masks.size() {
                arrowMasks.append(st.lane_arrow_masks[k])
            }
            steps.append(NKRouteStep(
                maneuver: NKManeuverKind(rawValue: st.maneuver.rawValue) ?? .straight,
                roadName: String(st.road_name),
                junctionImageName: junc.isEmpty ? nil : junc,
                distanceMeters: st.distance_m,
                durationSeconds: st.duration_sec,
                coordinate: CLLocationCoordinate2D(latitude: st.location.lat, longitude: st.location.lon),
                polylineVertexIndex: Int(st.polyline_vertex_index),
                voiceSemanticCode: st.voice_semantic_code,
                isElevated: st.is_elevated,
                isTunnel: st.is_tunnel,
                junctionEndVertexIndex: Int(st.junction_end_vertex_index),
                hasTrafficLight: st.has_traffic_light,
                roadFRC: st.road_frc,
                laneCount: st.lane_count,
                recommendedLaneMask: st.recommended_lane_mask,
                entersFastLane: st.enters_fast_lane,
                entersSlowLane: st.enters_slow_lane,
                isFirstIntersectionAfterSignal: st.is_first_intersection_after_signal,
                roundaboutExitNumber: st.roundabout_exit_number,
                isRoundaboutExit: st.is_roundabout_exit,
                signpostText: spText.isEmpty ? nil : spText,
                signpostBoardStyle: st.signpost_board_style,
                realImageDay: riDay.isEmpty ? nil : riDay,
                realImageNight: riNight.isEmpty ? nil : riNight,
                laneArrowMasks: arrowMasks
            ))
        }

        var linkIDs: [UInt32] = []
        linkIDs.reserveCapacity(res.link_ids.size())
        for i in 0..<res.link_ids.size() {
            linkIDs.append(res.link_ids[i])
        }

        var tlVertexIndices: [Int] = []
        tlVertexIndices.reserveCapacity(res.traffic_light_vertex_indices.size())
        for i in 0..<res.traffic_light_vertex_indices.size() {
            tlVertexIndices.append(Int(res.traffic_light_vertex_indices[i]))
        }

        var unsigLeftIndices: [Int] = []
        unsigLeftIndices.reserveCapacity(res.unsignalized_left_turn_vertex_indices.size())
        for i in 0..<res.unsignalized_left_turn_vertex_indices.size() {
            unsigLeftIndices.append(Int(res.unsignalized_left_turn_vertex_indices[i]))
        }

        var unsigRightIndices: [Int] = []
        unsigRightIndices.reserveCapacity(res.unsignalized_right_turn_vertex_indices.size())
        for i in 0..<res.unsignalized_right_turn_vertex_indices.size() {
            unsigRightIndices.append(Int(res.unsignalized_right_turn_vertex_indices[i]))
        }

        return NKCalculatedRoute(
            strategyLabel: strategyLabel,
            vehicle: preferences.vehicle,
            totalDistanceMeters: res.total_distance_m,
            expectedTravelTimeSeconds: res.total_duration_sec,
            trafficLightCount: res.traffic_light_count,
            twoStageLeftTurnCount: res.hook_turn_count,
            linkIDs: linkIDs,
            coordinates: coords,
            steps: steps,
            computeTimeMs: res.compute_time_ms,
            trafficLightVertexIndices: tlVertexIndices,
            unsignalizedLeftTurnVertexIndices: unsigLeftIndices,
            unsignalizedRightTurnVertexIndices: unsigRightIndices,
            trafficDelaySeconds: res.traffic_delay_sec,
            trafficModerateMeters: res.traffic_moderate_m,
            trafficCongestedMeters: res.traffic_congested_m,
            usedOfflineTraffic: res.used_offline_traffic
        )
    }

    public func calculateRouteAlternatives(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        originHeadingDegrees: Double? = nil,
        basePreferences: NKRoutePreferences
    ) async -> [NKCalculatedRoute] {
        await runConcurrentRead { [self] () -> [NKCalculatedRoute] in
            calculateRouteAlternativesSync(
                from: origin,
                to: destination,
                originHeadingDegrees: originHeadingDegrees,
                basePreferences: basePreferences
            )
        }
    }

    private func calculateRouteAlternativesSync(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        originHeadingDegrees: Double?,
        basePreferences: NKRoutePreferences
    ) -> [NKCalculatedRoute] {
        var candidates: [NKCalculatedRoute] = []
        if let primary = calculateRouteSync(
            from: origin,
            to: destination,
            originHeadingDegrees: originHeadingDegrees,
            preferences: basePreferences,
            strategyLabel: "最快推薦"
        ) {
            candidates.append(primary)
        }

        let baseDistMeters: Double = candidates.first?.totalDistanceMeters ?? 0.0
        let baseLightCount: UInt32? = candidates.first?.trafficLightCount

        if !basePreferences.fewerTrafficLights {
            var lowLight = basePreferences
            lowLight.fewerTrafficLights = true
            if let r2 = calculateRouteSync(
                from: origin,
                to: destination,
                originHeadingDegrees: originHeadingDegrees,
                preferences: lowLight,
                strategyLabel: "少紅綠燈"
            ) {
                let distDiff: Double = Swift.abs(baseDistMeters - r2.totalDistanceMeters)
                if baseLightCount != r2.trafficLightCount || distDiff > 120.0 {
                    candidates.append(r2)
                }
            }
        }

        if basePreferences.vehicle == .car && !basePreferences.avoidTolls {
            var noToll = basePreferences
            noToll.avoidTolls = true
            if let r3 = calculateRouteSync(
                from: origin,
                to: destination,
                originHeadingDegrees: originHeadingDegrees,
                preferences: noToll,
                strategyLabel: "避開收費"
            ) {
                let distDiff: Double = Swift.abs(baseDistMeters - r3.totalDistanceMeters)
                if distDiff > 250.0 {
                    candidates.append(r3)
                }
            }
        }
        return candidates
    }

    // MARK: - Heading & Curve-Aware Map-Matching (DEF-01 & DEF-03)

    public func snapLocation(
        _ coordinate: CLLocationCoordinate2D,
        headingDegrees: Double? = nil,
        vehicle: NKVehicleMode,
        layerLock: NKRoadLayerLock,
        unlockBigBikeFreeway: Bool = false,
        previousLinkID: UInt32? = nil,
        activeRouteLinkIDs: [UInt32] = []
    ) async -> NKRoadSnapInfo? {
        await runConcurrentRead { [self] () -> NKRoadSnapInfo? in
            guard ctx.isOpen() else { return nil }
            let pos = Self.makeWgs(coordinate)
            let hasHdg = (headingDegrees != nil && headingDegrees! >= 0)
            var cxxRoute = nkmap.LinkIdVector()
            cxxRoute.reserve(activeRouteLinkIDs.count)
            for lid in activeRouteLinkIDs {
                cxxRoute.push_back(lid)
            }
            let snap = ctx.snapLocationWithContext(
                pos,
                vehicle.cxxValue,
                layerLock.cxxValue,
                hasHdg,
                headingDegrees ?? 0.0,
                unlockBigBikeFreeway,
                previousLinkID != nil,
                previousLinkID ?? 0,
                cxxRoute
            )
            guard snap.distance_m >= 0 else { return nil }

            return NKRoadSnapInfo(
                globalLinkID: snap.global_link_id,
                snappedCoordinate: CLLocationCoordinate2D(
                    latitude: snap.snapped_wgs84.lat,
                    longitude: snap.snapped_wgs84.lon
                ),
                distanceMeters: snap.distance_m,
                matchScore: snap.match_score,
                fractionAlongLink: snap.fraction_along_link,
                snappedForwardSE: snap.snapped_forward_se,
                roadHeadingDegrees: snap.road_heading_deg,
                roadName: String(snap.road_name),
                laneLabel: String(snap.lane_label),
                nearbyDoorplate: String(snap.nearby_doorplate),
                speedLimitKmh: Int(snap.speed_limit_kmh),
                isElevated: snap.is_elevated,
                isRamp: snap.is_ramp,
                isTunnel: snap.is_tunnel,
                hasParallelElevatedOrSurface: snap.has_parallel_elevated_or_surface,
                isWrongWay: snap.is_wrong_way,
                routeNumber: String(snap.route_number),
                routeDirection: String(snap.route_direction),
                routeMileageKm: snap.route_mileage_km >= 0.0 ? snap.route_mileage_km : nil,
                adminDistrict: String(snap.admin_district),
                heightLimitMeters: snap.height_limit_m,
                openShoulderActive: snap.open_shoulder_active,
                openShoulderSpeedKmh: Int(snap.open_shoulder_speed_kmh),
                openShoulderHours: String(snap.open_shoulder_hours),
                roadkillHazardAhead: snap.roadkill_hazard_ahead,
                roadkillDistanceMeters: snap.roadkill_distance_m,
                nextHighwayFacilityName: String(snap.next_highway_facility_name),
                nextHighwayFacilityDistMeters: snap.next_highway_facility_dist_m
            )
        }
    }

    public func areLinksConnected(_ linkA: UInt32, _ linkB: UInt32) async -> Bool {
        await runConcurrentRead { [self] () -> Bool in
            guard ctx.isOpen() else { return false }
            return ctx.areLinksConnected(linkA, linkB)
        }
    }

    public func areLinksForwardConnected(
        _ prevLinkID: UInt32,
        prevForwardSE: Bool,
        to nextLinkID: UInt32,
        nextForwardSE: Bool
    ) async -> Bool {
        await runConcurrentRead { [self] () -> Bool in
            guard ctx.isOpen() else { return false }
            return ctx.areLinksForwardConnected(prevLinkID, prevForwardSE, nextLinkID, nextForwardSE)
        }
    }

    public func parallelRoadOptions(
        at coordinate: CLLocationCoordinate2D,
        headingDegrees: Double?,
        vehicle: NKVehicleMode,
        unlockBigBikeFreeway: Bool,
        currentLinkID: UInt32?
    ) async -> [NKParallelRoadOption] {
        await runConcurrentRead { [self] () -> [NKParallelRoadOption] in
            guard ctx.isOpen() else { return [] }
            let pos = Self.makeWgs(coordinate)
            let hasHdg = (headingDegrees != nil && headingDegrees! >= 0)
            let vec = ctx.collectParallelRoadOptions(
                pos,
                vehicle.cxxValue,
                hasHdg,
                headingDegrees ?? 0.0,
                unlockBigBikeFreeway,
                currentLinkID != nil,
                currentLinkID ?? 0
            )
            var out: [NKParallelRoadOption] = []
            out.reserveCapacity(vec.size())
            for i in 0..<vec.size() {
                let item = vec[i]
                out.append(NKParallelRoadOption(
                    targetLock: NKRoadLayerLock(cxxValue: item.target_filter),
                    globalLinkID: item.global_link_id,
                    label: String(item.label),
                    roadName: String(item.road_name),
                    distanceMeters: item.distance_m,
                    isCurrent: item.is_current
                ))
            }
            return out
        }
    }

    // MARK: - Offline Taiwan Doorplate / POI / Intersection Search

    public func searchAddress(_ query: String, limit: Int = 25) async -> [NKAddressItem] {
        await runConcurrentRead { [self] () -> [NKAddressItem] in
            guard ctx.isOpen() else { return [] }
            let vec = ctx.searchAddress(std.string(query), limit)
            var out: [NKAddressItem] = []
            out.reserveCapacity(vec.size())
            for i in 0..<vec.size() {
                let item = vec[i]
                out.append(NKAddressItem(
                    fullAddress: String(item.full_address),
                    county: String(item.county),
                    town: String(item.town),
                    road: String(item.road),
                    doorplate: String(item.doorplate),
                    coordinate: CLLocationCoordinate2D(latitude: item.wgs84.lat, longitude: item.wgs84.lon)
                ))
            }
            return out
        }
    }

    public func searchPoi(
        keyword: String,
        near center: CLLocationCoordinate2D,
        radiusMeters: Double = 5000,
        limit: Int = 30
    ) async -> [NKPoiItem] {
        await runConcurrentRead { [self] () -> [NKPoiItem] in
            guard ctx.isOpen() else { return [] }
            let c = Self.makeWgs(center)
            let vec = ctx.searchPoi(std.string(keyword), c, radiusMeters, limit)
            var out: [NKPoiItem] = []
            out.reserveCapacity(vec.size())
            for i in 0..<vec.size() {
                let p = vec[i]
                out.append(NKPoiItem(
                    id: p.poi_id,
                    name: String(p.name),
                    branchName: String(p.branch_or_alias),
                    address: String(p.full_address),
                    phone: String(p.phone),
                    distanceMeters: p.distance_m,
                    coordinate: CLLocationCoordinate2D(latitude: p.wgs84.lat, longitude: p.wgs84.lon)
                ))
            }
            return out
        }
    }

    public func searchIntersection(
        roadA: String,
        roadB: String,
        areaHint: String = ""
    ) async -> [NKIntersectionItem] {
        await runConcurrentRead { [self] () -> [NKIntersectionItem] in
            guard ctx.isOpen() else { return [] }
            let vec = ctx.searchIntersection(std.string(roadA), std.string(roadB), std.string(areaHint))
            var out: [NKIntersectionItem] = []
            out.reserveCapacity(vec.size())
            for i in 0..<vec.size() {
                let it = vec[i]
                out.append(NKIntersectionItem(
                    description: String(it.description),
                    roadA: String(it.road_a),
                    roadB: String(it.road_b),
                    coordinate: CLLocationCoordinate2D(latitude: it.wgs84.lat, longitude: it.wgs84.lon)
                ))
            }
            return out
        }
    }

    // MARK: - Direction-Filtered Speed Cameras & Virtual Gate (DEF-09)

    private static func mapCameraAlert(_ a: nkmap.ApproachingCameraAlert) -> NKSpeedCameraAlert {
        NKSpeedCameraAlert(
            id: a.camera.camera_id,
            coordinate: CLLocationCoordinate2D(latitude: a.camera.wgs84.lat, longitude: a.camera.wgs84.lon),
            distanceMeters: a.distance_m,
            speedLimitKmh: Int(a.camera.speed_limit_kmh),
            category: a.camera.category,
            extraZoneLengthMeters: Int(a.camera.extra_length_m),
            isOverspeed: a.is_overspeed,
            overspeedDeltaKmh: a.overspeed_kmh,
            camType: a.camera.cam_type,
            globalLinkID: a.camera.global_link_id,
            endCameraID: a.camera.end_camera_id,
            roadName: String(a.camera.road_name),
            techFlags: a.camera.tech_flags,
            techItemCount: a.camera.tech_item_count,
            techItemsText: String(a.camera.tech_items_text)
        )
    }

    public func cameraDetails(id: Int32) async -> NKEnforcementDetailItem? {
        await runConcurrentRead { [self] () -> NKEnforcementDetailItem? in
            guard ctx.isOpen(), id != 0 else { return nil }
            let cam = ctx.getCameraById(id)
            guard cam.camera_id != 0 else { return nil }
            return NKEnforcementDetailItem(
                cameraID: cam.camera_id,
                category: cam.category,
                camType: cam.cam_type,
                speedLimitKmh: Int(cam.speed_limit_kmh),
                zoneLengthMeters: Int(cam.extra_length_m),
                roadName: String(cam.road_name),
                distanceMeters: nil,
                coordinate: CLLocationCoordinate2D(latitude: cam.wgs84.lat, longitude: cam.wgs84.lon),
                techFlags: cam.tech_flags,
                techItemCount: cam.tech_item_count,
                techItemsText: String(cam.tech_items_text)
            )
        }
    }

    public func approachingCameras(
        at coordinate: CLLocationCoordinate2D,
        headingDegrees: Double,
        speedKmh: Double,
        lookaheadMeters: Double = 850
    ) async -> [NKSpeedCameraAlert] {
        await runConcurrentRead { [self] () -> [NKSpeedCameraAlert] in
            guard ctx.isOpen() else { return [] }
            let p = Self.makeWgs(coordinate)
            let vec = ctx.getApproachingCameras(p, headingDegrees, speedKmh, lookaheadMeters)
            var out: [NKSpeedCameraAlert] = []
            out.reserveCapacity(vec.size())
            for i in 0..<vec.size() {
                out.append(Self.mapCameraAlert(vec[i]))
            }
            return out
        }
    }

    public func approachingCamerasOnRoad(
        snappedLinkID: UInt32,
        snappedForwardSE: Bool,
        fractionAlongLink: Double,
        speedKmh: Double,
        lookaheadMeters: Double = 850
    ) async -> [NKSpeedCameraAlert] {
        await runConcurrentRead { [self] () -> [NKSpeedCameraAlert] in
            guard ctx.isOpen() else { return [] }
            let vec = ctx.getApproachingCamerasOnRoad(
                snappedLinkID, snappedForwardSE, fractionAlongLink, speedKmh, lookaheadMeters
            )
            var out: [NKSpeedCameraAlert] = []
            out.reserveCapacity(vec.size())
            for i in 0..<vec.size() {
                out.append(Self.mapCameraAlert(vec[i]))
            }
            return out
        }
    }

    public func approachingCamerasAlongRoute(
        snappedLinkID: UInt32,
        snappedForwardSE: Bool,
        fractionAlongLink: Double,
        routeLinkIDs: [UInt32],
        startRouteIndex: Int,
        speedKmh: Double,
        lookaheadMeters: Double = 850
    ) async -> [NKSpeedCameraAlert] {
        await runConcurrentRead { [self] () -> [NKSpeedCameraAlert] in
            guard ctx.isOpen(), !routeLinkIDs.isEmpty, startRouteIndex >= 0, startRouteIndex < routeLinkIDs.count else {
                return []
            }
            var cxxLinks = nkmap.LinkIdVector()
            cxxLinks.reserve(routeLinkIDs.count)
            for gl in routeLinkIDs {
                cxxLinks.push_back(gl)
            }
            let vec = ctx.getApproachingCamerasAlongRoute(
                snappedLinkID, snappedForwardSE, fractionAlongLink, cxxLinks, startRouteIndex, speedKmh, lookaheadMeters
            )
            var out: [NKSpeedCameraAlert] = []
            out.reserveCapacity(vec.size())
            for i in 0..<vec.size() {
                out.append(Self.mapCameraAlert(vec[i]))
            }
            return out
        }
    }

    public func evaluateVirtualGate(
        from prevCoord: CLLocationCoordinate2D,
        prevTime: TimeInterval,
        prevSpeedKmh: Double,
        to currCoord: CLLocationCoordinate2D,
        currTime: TimeInterval,
        currSpeedKmh: Double
    ) async -> [NKVirtualGateEvent] {
        await runConcurrentRead { [self] () -> [NKVirtualGateEvent] in
            guard ctx.isOpen() else { return [] }
            let p0 = Self.makeWgs(prevCoord)
            let p1 = Self.makeWgs(currCoord)
            let vec = ctx.evaluateVirtualGate(p0, prevTime, prevSpeedKmh, p1, currTime, currSpeedKmh)
            var out: [NKVirtualGateEvent] = []
            out.reserveCapacity(vec.size())
            for i in 0..<vec.size() {
                let ev = vec[i]
                out.append(NKVirtualGateEvent(
                    id: UUID(),
                    cameraID: ev.camera_id,
                    latitude: ev.camera_location.lat,
                    longitude: ev.camera_location.lon,
                    crossingTimestamp: ev.timestamp_sec,
                    passSpeedKmh: ev.pass_speed_kmh,
                    speedLimitKmh: Int(ev.speed_limit_kmh),
                    speedDeltaKmh: ev.speed_delta_kmh,
                    lateralOffsetMeters: ev.lateral_offset_m,
                    category: ev.category,
                    zoneLengthMeters: Int(ev.extra_length_m)
                ))
            }
            return out
        }
    }

    // MARK: - Zero-Copy PNG / WAV / Live CCTV Assets

    public func junctionImagePngData(named name: String, underpass: Bool = false) async -> Data? {
        await runConcurrentRead { [self] () -> Data? in
            guard ctx.isOpen() else { return nil }
            let vec = ctx.copyJunctionPng(std.string(name), underpass)
            return Self.copyByteVector(vec)
        }
    }

    /// v1.0.22: Loads a NET/RealImage.dat Day/Night complex junction image from `MAP/IMAGE/RealImage/`
    /// when present on disk, with automatic fallback to `EntryImg800_480.uib`.
    public func realImagePngData(named name: String) async -> Data? {
        await runConcurrentRead { [self] () -> Data? in
            guard ctx.isOpen(), !name.isEmpty else { return nil }
            if let root = storedMapRootURL {
                let realDir = root.appendingPathComponent("IMAGE/RealImage", isDirectory: true)
                let candidates = name.lowercased().hasSuffix(".png")
                    ? [name]
                    : [name, "\(name).png", "\(name).PNG"]
                for file in candidates {
                    let url = realDir.appendingPathComponent(file)
                    if let data = try? Data(contentsOf: url), !data.isEmpty {
                        return data
                    }
                }
            }
            let vec = ctx.copyJunctionPng(std.string(name), false)
            return Self.copyByteVector(vec)
        }
    }

    public func defaultVoiceWavData(semanticCode: UInt32) async -> Data? {
        await runConcurrentRead { [self] () -> Data? in
            guard ctx.isOpen() else { return nil }
            let resolved = NKVoiceSlotCatalog.gsdFallbackCode(for: semanticCode)
            let vec = ctx.copyDefaultVoiceWav(resolved)
            return Self.copyByteVector(vec)
        }
    }

    public func nearbyCctvStations(
        at center: CLLocationCoordinate2D,
        radiusMeters: Double = 2500
    ) async -> [NKCctvStationItem] {
        await runConcurrentRead { [self] () -> [NKCctvStationItem] in
            guard ctx.isOpen() else { return [] }
            let c = Self.makeWgs(center)
            let vec = ctx.findNearbyCctv(c, radiusMeters)
            var out: [NKCctvStationItem] = []
            out.reserveCapacity(vec.size())
            for i in 0..<vec.size() {
                let st = vec[i]
                let code = String(st.stream_id)
                out.append(NKCctvStationItem(
                    id: "\(code)-\(i)",
                    name: String(st.name),
                    streamCode: code,
                    coordinate: CLLocationCoordinate2D(latitude: st.wgs84.lat, longitude: st.wgs84.lon),
                    mileageMeters: st.mileage_m,
                    isExit: st.is_exit
                ))
            }
            return out
        }
    }
}
