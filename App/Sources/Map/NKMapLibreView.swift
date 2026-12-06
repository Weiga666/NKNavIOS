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
    public let isSceneActive: Bool
    @Binding public var isFollowingUser: Bool
    public let autoRecenterAfterPan: Bool
    public let activeRouteID: UUID?
    public let activeRouteCoordinates: [CLLocationCoordinate2D]
    public let destinationCoordinate: CLLocationCoordinate2D?
    public let destinationTitle: String?
    public let approachingCameras: [NKSpeedCameraAlert]
    public let theme: ThemeManager
    public var onLongPressCoordinate: ((CLLocationCoordinate2D) -> Void)?

    public init(
        userCoordinate: CLLocationCoordinate2D,
        userHeading: Double,
        speedKmh: Double,
        isSceneActive: Bool = true,
        isFollowingUser: Binding<Bool>,
        autoRecenterAfterPan: Bool = true,
        activeRouteID: UUID? = nil,
        activeRouteCoordinates: [CLLocationCoordinate2D] = [],
        destinationCoordinate: CLLocationCoordinate2D? = nil,
        destinationTitle: String? = nil,
        approachingCameras: [NKSpeedCameraAlert] = [],
        theme: ThemeManager,
        onLongPressCoordinate: ((CLLocationCoordinate2D) -> Void)? = nil
    ) {
        self.userCoordinate = userCoordinate
        self.userHeading = userHeading
        self.speedKmh = speedKmh
        self.isSceneActive = isSceneActive
        self._isFollowingUser = isFollowingUser
        self.autoRecenterAfterPan = autoRecenterAfterPan
        self.activeRouteID = activeRouteID
        self.activeRouteCoordinates = activeRouteCoordinates
        self.destinationCoordinate = destinationCoordinate
        self.destinationTitle = destinationTitle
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
            isSceneActive: isSceneActive,
            isFollowingUser: $isFollowingUser,
            autoRecenterAfterPan: autoRecenterAfterPan,
            activeRouteID: activeRouteID,
            activeRouteCoordinates: activeRouteCoordinates,
            destinationCoordinate: destinationCoordinate,
            destinationTitle: destinationTitle,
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

    public static func adaptiveCamera(forSpeedKmh speed: Double) -> (acrossDistance: CLLocationDistance, zoom: Double, pitch: CGFloat) {
        if speed < 35 {
            return (680.0, 15.8, 45)
        } else if speed < 80 {
            return (1150.0, 15.0, 52)
        } else {
            return (2100.0, 14.1, 58)
        }
    }
}

#if canImport(MapLibre)
private struct NKMapLibreRepresentable: UIViewRepresentable {
    let userCoordinate: CLLocationCoordinate2D
    let userHeading: Double
    let speedKmh: Double
    let isSceneActive: Bool
    @Binding var isFollowingUser: Bool
    let autoRecenterAfterPan: Bool
    let activeRouteID: UUID?
    let activeRouteCoordinates: [CLLocationCoordinate2D]
    let destinationCoordinate: CLLocationCoordinate2D?
    let destinationTitle: String?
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
        context.coordinator.observeSystemLifecycle(for: mapView)

        mapView.compassView.isHidden = true
        mapView.logoView.isHidden = true
        mapView.attributionButton.isHidden = true
        // Bug #6 Fix: Disable MapLibre's raw GPS blue dot so ONLY our single road-snapped vehicle puck renders!
        mapView.showsUserLocation = false
        mapView.showsUserHeadingIndicator = false

        if CLLocationCoordinate2DIsValid(userCoordinate) {
            let (acrossDist, targetZoom, targetPitch) = NKMapLibreView.adaptiveCamera(forSpeedKmh: speedKmh)
            mapView.setCenter(userCoordinate, zoomLevel: targetZoom, direction: userHeading, animated: false)
            let cam = MLNMapCamera(
                lookingAtCenter: userCoordinate,
                acrossDistance: acrossDist,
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

        // Bug #7 Fix: NEVER submit Metal GPU camera animations or style mutations while app is backgrounded/inactive!
        guard isSceneActive,
              UIApplication.shared.applicationState == .active,
              !context.coordinator.isPausedForBackground else {
            return
        }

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
            let (acrossDist, _, targetPitch) = NKMapLibreView.adaptiveCamera(forSpeedKmh: speedKmh)
            let cam = MLNMapCamera(
                lookingAtCenter: userCoordinate,
                acrossDistance: acrossDist,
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
        var isPausedForBackground: Bool = false

        private var renderedRouteID: UUID?
        private var renderedDestinationLat: Double?
        private var renderedDestinationLon: Double?
        private var renderedCameraIDs: [Int32] = []
        private var recenterTask: Task<Void, Never>?
        private var observers: [NSObjectProtocol] = []

        init(parent: NKMapLibreRepresentable) {
            self.parent = parent
        }

        func teardown() {
            recenterTask?.cancel()
            recenterTask = nil
            for obs in observers {
                NotificationCenter.default.removeObserver(obs)
            }
            observers.removeAll()
        }

        func invalidateOverlayCache() {
            renderedRouteID = nil
            renderedDestinationLat = nil
            renderedDestinationLon = nil
            renderedCameraIDs = []
        }

        // DEF-12b + Bug #7 Fix: Observe Thermal state AND App background/foreground lifecycle cleanly off ObjC blocks!
        func observeSystemLifecycle(for mapView: MLNMapView) {
            for obs in observers {
                NotificationCenter.default.removeObserver(obs)
            }
            observers.removeAll()

            let nc = NotificationCenter.default
            observers.append(nc.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self, weak mapView] _ in
                Task { @MainActor [weak self, weak mapView] in
                    guard let self, let mapView, !self.isPausedForBackground else { return }
                    self.applyThermalAwareFrameRate(to: mapView)
                }
            })

            observers.append(nc.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self, weak mapView] _ in
                Task { @MainActor [weak self, weak mapView] in
                    guard let self, let mapView else { return }
                    self.isPausedForBackground = true
                    mapView.layer.removeAllAnimations()
                    mapView.preferredFramesPerSecond = .lowPower
                }
            })

            observers.append(nc.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self, weak mapView] _ in
                Task { @MainActor [weak self, weak mapView] in
                    guard let self, let mapView else { return }
                    self.isPausedForBackground = true
                    mapView.layer.removeAllAnimations()
                }
            })

            observers.append(nc.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self, weak mapView] _ in
                Task { @MainActor [weak self, weak mapView] in
                    guard let self, let mapView else { return }
                    self.isPausedForBackground = false
                    self.applyThermalAwareFrameRate(to: mapView)
                    self.syncOverlaysIfNeeded(on: mapView, force: false)
                }
            })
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

        nonisolated func mapView(_ mapView: MLNMapView, didFinishLoading _: MLNStyle) {
            MainActor.assumeIsolated {
                if let loadedStyle = mapView.style {
                    registerBuiltinMapIcons(on: loadedStyle)
                }
                invalidateOverlayCache()
                syncOverlaysIfNeeded(on: mapView, force: true)
                if parent.isFollowingUser && !isPausedForBackground && CLLocationCoordinate2DIsValid(parent.userCoordinate) {
                    let (acrossDist, _, targetPitch) = NKMapLibreView.adaptiveCamera(forSpeedKmh: parent.speedKmh)
                    let cam = MLNMapCamera(
                        lookingAtCenter: parent.userCoordinate,
                        acrossDistance: acrossDist,
                        pitch: targetPitch,
                        heading: parent.userHeading
                    )
                    mapView.setCamera(cam, animated: false)
                }
            }
        }

        /// Bug #11 Fix: Registers crisp Retina vector-drawn icons directly on `MLNStyle` (100% offline, zero external assets)
        /// for `TrafficLight.dat` signals and `pNavi_sl.cpf` fixed/section/red-light enforcement cameras!
        private func registerBuiltinMapIcons(on style: MLNStyle) {
            style.setImage(Self.makeTrafficLightIcon(), forName: "nk-icon-traffic-light")
            style.setImage(Self.makeCameraBadgeIcon(ringColor: .systemRed, glyph: "camera.metering.spot"), forName: "nk-icon-camera-fixed")
            style.setImage(Self.makeCameraBadgeIcon(ringColor: .systemPurple, glyph: "gauge.with.dots.needle.67percent"), forName: "nk-icon-camera-section")
            style.setImage(Self.makeCameraBadgeIcon(ringColor: .systemOrange, glyph: "exclamationmark.triangle.fill"), forName: "nk-icon-camera-redlight")
            style.setImage(Self.makeDestinationPinIcon(), forName: "nk-icon-destination")
        }

        /// New Req #2: Crisp Retina destination teardrop pin + checkered flag icon for active navigation!
        private static func makeDestinationPinIcon() -> UIImage {
            let size = CGSize(width: 44, height: 54)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { _ in
                // Drop shadow ellipse at pin tip
                let shadowRect = CGRect(x: 14, y: 46, width: 16, height: 6)
                UIColor.black.withAlphaComponent(0.32).setFill()
                UIBezierPath(ovalIn: shadowRect).fill()

                // Teardrop pin path
                let pin = UIBezierPath()
                let cx: CGFloat = 22
                let cy: CGFloat = 20
                let r: CGFloat = 17
                pin.addArc(withCenter: CGPoint(x: cx, y: cy), radius: r, startAngle: .pi * 0.80, endAngle: .pi * 0.20, clockwise: true)
                pin.addLine(to: CGPoint(x: cx, y: 49))
                pin.close()

                UIColor(red: 0.94, green: 0.22, blue: 0.26, alpha: 1.0).setFill()
                pin.fill()
                UIColor.white.setStroke()
                pin.lineWidth = 3.0
                pin.stroke()

                // Inner white circle + checkered flag glyph
                let inner = UIBezierPath(ovalIn: CGRect(x: cx - 10.5, y: cy - 10.5, width: 21, height: 21))
                UIColor.white.setFill()
                inner.fill()

                let cfg = UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
                if let flag = UIImage(systemName: "flag.checkered", withConfiguration: cfg)?
                    .withTintColor(UIColor(red: 0.86, green: 0.14, blue: 0.18, alpha: 1.0), renderingMode: .alwaysOriginal) {
                    let fs = flag.size
                    flag.draw(in: CGRect(x: cx - fs.width / 2, y: cy - fs.height / 2, width: fs.width, height: fs.height))
                }
            }
        }

        private static func makeTrafficLightIcon() -> UIImage {
            let size = CGSize(width: 22, height: 34)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { ctx in
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
                let housing = UIBezierPath(roundedRect: rect, cornerRadius: 6)
                UIColor(white: 0.10, alpha: 0.96).setFill()
                housing.fill()
                UIColor.white.withAlphaComponent(0.85).setStroke()
                housing.lineWidth = 1.6
                housing.stroke()

                let colors: [UIColor] = [.systemRed, .systemYellow, .systemGreen]
                for (i, c) in colors.enumerated() {
                    let cy = 7.5 + CGFloat(i) * 9.0
                    let dot = CGRect(x: size.width / 2 - 3.3, y: cy - 3.3, width: 6.6, height: 6.6)
                    c.setFill()
                    UIBezierPath(ovalIn: dot).fill()
                }
            }
        }

        private static func makeCameraBadgeIcon(ringColor: UIColor, glyph: String) -> UIImage {
            let size = CGSize(width: 30, height: 30)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { _ in
                let outer = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
                let circle = UIBezierPath(ovalIn: outer)
                UIColor.white.setFill()
                circle.fill()
                ringColor.setStroke()
                circle.lineWidth = 3.2
                circle.stroke()

                let cfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)
                if let sym = UIImage(systemName: glyph, withConfiguration: cfg)?
                    .withTintColor(ringColor, renderingMode: .alwaysOriginal) {
                    let s = sym.size
                    sym.draw(in: CGRect(
                        x: (size.width - s.width) / 2,
                        y: (size.height - s.height) / 2,
                        width: s.width,
                        height: s.height
                    ))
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

            // 1b. New Req #2: Navigation Destination Pin Icon on MapLibre
            let effectiveDest: CLLocationCoordinate2D? = {
                if let d = parent.destinationCoordinate, CLLocationCoordinate2DIsValid(d) {
                    return d
                }
                if parent.activeRouteID != nil, let last = parent.activeRouteCoordinates.last, CLLocationCoordinate2DIsValid(last) {
                    return last
                }
                return nil
            }()
            let destChanged = (renderedDestinationLat != effectiveDest?.latitude) ||
                              (renderedDestinationLon != effectiveDest?.longitude)
            if force || destChanged {
                renderedDestinationLat = effectiveDest?.latitude
                renderedDestinationLon = effectiveDest?.longitude

                let destShape: MLNShape? = effectiveDest.map { coord in
                    let f = MLNPointFeature()
                    f.coordinate = coord
                    if let t = parent.destinationTitle, !t.isEmpty {
                        f.attributes = ["title": t]
                    }
                    return f
                }

                if let existingDestSrc = style.source(withIdentifier: "nk-dest-src") as? MLNShapeSource {
                    existingDestSrc.shape = destShape
                } else if let shape = destShape {
                    let destSrc = MLNShapeSource(identifier: "nk-dest-src", shape: shape, options: nil)
                    style.addSource(destSrc)

                    let destLayer = MLNSymbolStyleLayer(identifier: "nk-dest-layer", source: destSrc)
                    destLayer.iconImageName = NSExpression(forConstantValue: "nk-icon-destination")
                    destLayer.iconAnchor = NSExpression(forConstantValue: "bottom")
                    destLayer.iconAllowsOverlap = NSExpression(forConstantValue: true)
                    destLayer.iconIgnoresPlacement = NSExpression(forConstantValue: true)
                    style.addLayer(destLayer)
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

            // 3. Snapped Vehicle Location Puck (always visible in Browse, Real GPS Navigation, AND 2x Simulation!)
            if CLLocationCoordinate2DIsValid(parent.userCoordinate) {
                let puckFeature = MLNPointFeature()
                puckFeature.coordinate = parent.userCoordinate

                if let existingPuckSrc = style.source(withIdentifier: "nk-user-puck-src") as? MLNShapeSource {
                    existingPuckSrc.shape = puckFeature
                } else {
                    let puckSrc = MLNShapeSource(identifier: "nk-user-puck-src", shape: puckFeature, options: nil)
                    style.addSource(puckSrc)

                    let halo = MLNCircleStyleLayer(identifier: "nk-user-puck-halo", source: puckSrc)
                    halo.circleRadius = NSExpression(forConstantValue: 18)
                    halo.circleColor = NSExpression(forConstantValue: UIColor(Color(hex: parent.routeGlowHex)).withAlphaComponent(0.28))
                    style.addLayer(halo)

                    let dot = MLNCircleStyleLayer(identifier: "nk-user-puck-dot", source: puckSrc)
                    dot.circleRadius = NSExpression(forConstantValue: 9.5)
                    dot.circleColor = NSExpression(forConstantValue: UIColor(Color(hex: parent.routeGlowHex)))
                    dot.circleStrokeWidth = NSExpression(forConstantValue: 3.0)
                    dot.circleStrokeColor = NSExpression(forConstantValue: UIColor.white)
                    style.addLayer(dot)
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
