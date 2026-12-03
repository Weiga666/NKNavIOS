import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
import CoreLocation
import NKMapCoreSwift
#if canImport(MapLibre)
import MapLibre
#endif

/// Coloured segment for `TripBlackBox` post-drive speed-gradient route visualization.
public struct NKSpeedColoredSegment: Identifiable, Sendable {
    public let id = UUID()
    public let start: CLLocationCoordinate2D
    public let end: CLLocationCoordinate2D
    public let speedKmh: Double
}

/// 120Hz ProMotion MapLibre Native (Metal Backend) 3D navigation canvas.
/// Stage 4 Hardening:
/// - DEF-10a Fix: Detects user pan/pinch/rotate gestures to pause 3D camera lock (`isFollowingUser = false`),
///   with optional 8-second idle auto-recenter and instant manual `[回到目前位置]` button support!
/// - DEF-10b Fix: Updates `MLNShapeSource.shape` ONLY when `activeRouteID` or camera IDs change (zero per-second layer rebuilds)!
/// - DEF-12b Fix: Automatically throttles frame rate (`120Hz -> 60Hz -> 30Hz`) under `.serious`/`.critical` summer thermal load!
public struct NKMapLibreView: View {
    public let userCoordinate: CLLocationCoordinate2D
    public let userHeading: Double
    public let speedKmh: Double
    @Binding public var isFollowingUser: Bool
    public let autoRecenterAfterPan: Bool
    public let activeRouteID: UUID?
    public let activeRouteCoordinates: [CLLocationCoordinate2D]
    public let approachingCameras: [NKSpeedCameraAlert]
    public let theme: ThemeManager
    public var onLongPressCoordinate: ((CLLocationCoordinate2D) -> Void)?

    public init(
        userCoordinate: CLLocationCoordinate2D,
        userHeading: Double,
        speedKmh: Double,
        isFollowingUser: Binding<Bool>,
        autoRecenterAfterPan: Bool = true,
        activeRouteID: UUID? = nil,
        activeRouteCoordinates: [CLLocationCoordinate2D] = [],
        approachingCameras: [NKSpeedCameraAlert] = [],
        theme: ThemeManager,
        onLongPressCoordinate: ((CLLocationCoordinate2D) -> Void)? = nil
    ) {
        self.userCoordinate = userCoordinate
        self.userHeading = userHeading
        self.speedKmh = speedKmh
        self._isFollowingUser = isFollowingUser
        self.autoRecenterAfterPan = autoRecenterAfterPan
        self.activeRouteID = activeRouteID
        self.activeRouteCoordinates = activeRouteCoordinates
        self.approachingCameras = approachingCameras
        self.theme = theme
        self.onLongPressCoordinate = onLongPressCoordinate
    }

    public var body: some View {
        #if canImport(MapLibre)
        NKMapLibreRepresentable(
            userCoordinate: userCoordinate,
            userHeading: userHeading,
            speedKmh: speedKmh,
            isFollowingUser: $isFollowingUser,
            autoRecenterAfterPan: autoRecenterAfterPan,
            activeRouteID: activeRouteID,
            activeRouteCoordinates: activeRouteCoordinates,
            approachingCameras: approachingCameras,
            isDarkMap: theme.effectiveDarkMapMode,
            routeGlowHex: theme.effectiveRouteHex,
            highContrast: theme.isSunlightHighContrast,
            onLongPressCoordinate: onLongPressCoordinate
        )
        .ignoresSafeArea()
        #else
        ZStack {
            (theme.effectiveDarkMapMode ? Color(hex: "#0B111E") : Color(hex: "#EEF2F6"))
                .ignoresSafeArea()
            VStack(spacing: 8) {
                Image(systemName: "map.fill")
                    .font(.system(size: 42))
                    .foregroundStyle(theme.routeGlowColor)
                Text("MapLibre Metal 120Hz 3D 向量圖磚視圖")
                    .font(.headline)
                Text(String(format: "%.5f, %.5f • %.0f km/h", userCoordinate.latitude, userCoordinate.longitude, speedKmh))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        #endif
    }

    public static func adaptiveCamera(forSpeedKmh speed: Double) -> (zoom: Double, pitch: CGFloat) {
        if speed < 35 {
            return (17.1, 48)
        } else if speed < 80 {
            return (15.9, 55)
        } else {
            return (14.6, 62)
        }
    }
}

#if canImport(MapLibre)
private struct NKMapLibreRepresentable: UIViewRepresentable {
    let userCoordinate: CLLocationCoordinate2D
    let userHeading: Double
    let speedKmh: Double
    @Binding var isFollowingUser: Bool
    let autoRecenterAfterPan: Bool
    let activeRouteID: UUID?
    let activeRouteCoordinates: [CLLocationCoordinate2D]
    let approachingCameras: [NKSpeedCameraAlert]
    let isDarkMap: Bool
    let routeGlowHex: String
    let highContrast: Bool
    var onLongPressCoordinate: ((CLLocationCoordinate2D) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> MLNMapView {
        NKMapTileURLProtocol.registerProtocol()
        let styleURL = context.coordinator.writeTemporaryStyleFile(
            isDark: isDarkMap,
            accentHex: routeGlowHex,
            highContrast: highContrast
        )
        let initialBounds = UIScreen.main.bounds
        let mapView = MLNMapView(frame: initialBounds, styleURL: styleURL)
        mapView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mapView.delegate = context.coordinator
        context.coordinator.applyThermalAwareFrameRate(to: mapView)
        context.coordinator.observeThermalState(for: mapView)

        mapView.compassView.isHidden = true
        mapView.logoView.isHidden = true
        mapView.attributionButton.isHidden = true

        if CLLocationCoordinate2DIsValid(userCoordinate) {
            let (targetZoom, targetPitch) = NKMapLibreView.adaptiveCamera(forSpeedKmh: speedKmh)
            mapView.setCenter(userCoordinate, zoomLevel: targetZoom, direction: userHeading, animated: false)
            let cam = MLNMapCamera(
                lookingAtCenter: userCoordinate,
                acrossDistance: pow(2.0, 20.0 - targetZoom) * 18.0,
                pitch: targetPitch,
                heading: userHeading
            )
            mapView.setCamera(cam, animated: false)
        }

        let lp = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        mapView.addGestureRecognizer(lp)
        return mapView
    }

    func updateUIView(_ mapView: MLNMapView, context: Context) {
        context.coordinator.parent = self

        if context.coordinator.lastDark != isDarkMap ||
           context.coordinator.lastGlowHex != routeGlowHex ||
           context.coordinator.lastHC != highContrast {
            let url = context.coordinator.writeTemporaryStyleFile(
                isDark: isDarkMap,
                accentHex: routeGlowHex,
                highContrast: highContrast
            )
            context.coordinator.invalidateOverlayCache()
            mapView.styleURL = url
        } else {
            context.coordinator.syncOverlaysIfNeeded(on: mapView)
        }

        // DEF-10a Fix: Only drive 3D camera automatically when `isFollowingUser == true` and bounds are non-zero!
        if isFollowingUser && mapView.bounds.width > 10 && CLLocationCoordinate2DIsValid(userCoordinate) {
            let (targetZoom, targetPitch) = NKMapLibreView.adaptiveCamera(forSpeedKmh: speedKmh)
            let cam = MLNMapCamera(
                lookingAtCenter: userCoordinate,
                acrossDistance: pow(2.0, 20.0 - targetZoom) * 18.0,
                pitch: targetPitch,
                heading: userHeading
            )
            mapView.setCamera(cam, withDuration: 0.35, animationTimingFunction: nil)
        }
    }

    static func dismantleUIView(_ uiView: MLNMapView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    @MainActor
    final class Coordinator: NSObject, MLNMapViewDelegate {
        var parent: NKMapLibreRepresentable
        var lastDark: Bool?
        var lastGlowHex: String?
        var lastHC: Bool?

        private var renderedRouteID: UUID?
        private var renderedCameraIDs: [Int32] = []
        private var recenterTask: Task<Void, Never>?
        private var thermalObserver: NSObjectProtocol?

        init(parent: NKMapLibreRepresentable) {
            self.parent = parent
        }

        func teardown() {
            recenterTask?.cancel()
            recenterTask = nil
            if let obs = thermalObserver {
                NotificationCenter.default.removeObserver(obs)
                thermalObserver = nil
            }
        }

        func invalidateOverlayCache() {
            renderedRouteID = nil
            renderedCameraIDs = []
        }

        // DEF-12b Fix: Thermal-state adaptive frame rate (protects handlebar screen brightness in summer!)
        func observeThermalState(for mapView: MLNMapView) {
            if let obs = thermalObserver {
                NotificationCenter.default.removeObserver(obs)
            }
            thermalObserver = NotificationCenter.default.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self, weak mapView] _ in
                MainActor.assumeIsolated {
                    guard let self, let mapView else { return }
                    self.applyThermalAwareFrameRate(to: mapView)
                }
            }
        }

        func applyThermalAwareFrameRate(to mapView: MLNMapView) {
            switch ProcessInfo.processInfo.thermalState {
            case .nominal, .fair:
                mapView.preferredFramesPerSecond = .maximum // 120Hz ProMotion
            case .serious:
                mapView.preferredFramesPerSecond = .default // 60Hz thermal step-down
            case .critical:
                mapView.preferredFramesPerSecond = .lowPower // 30Hz emergency sun protection
            @unknown default:
                mapView.preferredFramesPerSecond = .default
            }
        }

        func writeTemporaryStyleFile(isDark: Bool, accentHex: String, highContrast: Bool) -> URL {
            lastDark = isDark
            lastGlowHex = accentHex
            lastHC = highContrast
            let data = MapStyleGenerator.makeStyleJSONData(
                isDark: isDark,
                accentHex: accentHex,
                highContrast: highContrast
            )
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("nknav_active_style.json")
            try? data.write(to: url, options: .atomic)
            return url
        }

        nonisolated func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            MainActor.assumeIsolated {
                invalidateOverlayCache()
                syncOverlaysIfNeeded(on: mapView, force: true)
                if parent.isFollowingUser && CLLocationCoordinate2DIsValid(parent.userCoordinate) {
                    let (targetZoom, targetPitch) = NKMapLibreView.adaptiveCamera(forSpeedKmh: parent.speedKmh)
                    let cam = MLNMapCamera(
                        lookingAtCenter: parent.userCoordinate,
                        acrossDistance: pow(2.0, 20.0 - targetZoom) * 18.0,
                        pitch: targetPitch,
                        heading: parent.userHeading
                    )
                    mapView.setCamera(cam, animated: false)
                }
            }
        }

        // DEF-10a Fix: Detect genuine human touch gestures on MLNMapView -> pause auto-follow!
        nonisolated func mapView(_ mapView: MLNMapView, regionWillChangeAnimated animated: Bool) {
            MainActor.assumeIsolated {
                let userTouched = mapView.gestureRecognizers?.contains(where: {
                    $0.state == .began || $0.state == .changed
                }) ?? false
                guard userTouched else { return }

                if parent.isFollowingUser {
                    parent.isFollowingUser = false
                }
                recenterTask?.cancel()
                if parent.autoRecenterAfterPan {
                    recenterTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(8))
                        guard !Task.isCancelled else { return }
                        self?.parent.isFollowingUser = true
                    }
                }
            }
        }

        // DEF-10b Fix: Update MLNShapeSource.shape in-place ONLY when route UUID or camera IDs change!
        func syncOverlaysIfNeeded(on mapView: MLNMapView, force: Bool = false) {
            guard let style = mapView.style else { return }

            // 1. Active Route Polyline Source & Dual-Layer Glow
            if force || renderedRouteID != parent.activeRouteID {
                renderedRouteID = parent.activeRouteID
                let polyShape: MLNShape?
                if parent.activeRouteCoordinates.count >= 2 {
                    var coords = parent.activeRouteCoordinates
                    polyShape = MLNPolylineFeature(coordinates: &coords, count: UInt(coords.count))
                } else {
                    polyShape = nil
                }

                if let existingSrc = style.source(withIdentifier: "nk-route-src") as? MLNShapeSource {
                    existingSrc.shape = polyShape
                } else if let shape = polyShape {
                    let src = MLNShapeSource(identifier: "nk-route-src", shape: shape, options: nil)
                    style.addSource(src)

                    let glow = MLNLineStyleLayer(identifier: "nk-route-glow", source: src)
                    glow.lineColor = NSExpression(forConstantValue: UIColor(Color(hex: parent.routeGlowHex)).withAlphaComponent(0.38))
                    glow.lineWidth = NSExpression(forConstantValue: 15)
                    glow.lineCap = NSExpression(forConstantValue: "round")
                    glow.lineJoin = NSExpression(forConstantValue: "round")
                    style.addLayer(glow)

                    let core = MLNLineStyleLayer(identifier: "nk-route-core", source: src)
                    core.lineColor = NSExpression(forConstantValue: UIColor(Color(hex: parent.routeGlowHex)))
                    core.lineWidth = NSExpression(forConstantValue: 7.5)
                    core.lineCap = NSExpression(forConstantValue: "round")
                    core.lineJoin = NSExpression(forConstantValue: "round")
                    style.addLayer(core)
                }
            }

            // 2. Approaching Speed Camera Map Markers
            let camIDs = parent.approachingCameras.map(\.id)
            if force || camIDs != renderedCameraIDs {
                renderedCameraIDs = camIDs
                let features: [MLNPointFeature] = parent.approachingCameras.map { alert in
                    let f = MLNPointFeature()
                    f.coordinate = alert.coordinate
                    return f
                }
                let collection = MLNShapeCollectionFeature(shapes: features)
                if let camSrc = style.source(withIdentifier: "nk-cam-src") as? MLNShapeSource {
                    camSrc.shape = collection
                } else {
                    let camSrc = MLNShapeSource(identifier: "nk-cam-src", shape: collection, options: nil)
                    style.addSource(camSrc)
                    let circle = MLNCircleStyleLayer(identifier: "nk-cam-layer", source: camSrc)
                    circle.circleRadius = NSExpression(forConstantValue: 8)
                    circle.circleColor = NSExpression(forConstantValue: UIColor.systemRed)
                    circle.circleStrokeWidth = NSExpression(forConstantValue: 2.5)
                    circle.circleStrokeColor = NSExpression(forConstantValue: UIColor.white)
                    style.addLayer(circle)
                }
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began,
                  let mapView = recognizer.view as? MLNMapView else { return }
            let pt = recognizer.location(in: mapView)
            let coord = mapView.convert(pt, toCoordinateFrom: mapView)
            parent.onLongPressCoordinate?(coord)
        }
    }
}
#endif
