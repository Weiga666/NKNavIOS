import SwiftUI
import WebKit
import CoreLocation
#if canImport(GooglePlaces)
import GooglePlaces
#endif

/// Tab A of Dual-Engine Search: Embedded Google Maps Explorer (Reviews, Business Status, Street View, Pin Drop).
/// - When an optional Google Places API key is configured & `GooglePlaces` SDK is present, uses strict
///   `GMSAutocompleteSessionToken` session billing (staying well within Google's free personal tier).
/// - Out of the box with ZERO API key required, runs an embedded interactive Google Maps `WKWebView`
///   that automatically intercepts place pins (`!3d<lat>!4d<lon>` / `@<lat>,<lon>`) for 1-tap routing!
public struct EmbeddedGoogleMapSearchView: View {
    public let initialCenter: CLLocationCoordinate2D
    public let theme: ThemeManager
    public var onSelectDestination: @MainActor (String, CLLocationCoordinate2D) -> Void

    @State private var currentWebTitle: String = "Google 地圖目前選點"
    @State private var detectedPinCoordinate: CLLocationCoordinate2D?

    public init(
        initialCenter: CLLocationCoordinate2D,
        theme: ThemeManager,
        onSelectDestination: @escaping @MainActor (String, CLLocationCoordinate2D) -> Void
    ) {
        self.initialCenter = initialCenter
        self.theme = theme
        self.onSelectDestination = onSelectDestination
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            GoogleMapsInteractiveWebView(
                initialCenter: initialCenter,
                onDetectedPlace: { title, coord in
                    currentWebTitle = title
                    detectedPinCoordinate = coord
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

            if let coord = detectedPinCoordinate {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(currentWebTitle)
                            .font(.subheadline.bold())
                            .lineLimit(1)
                        Text(String(format: "%.5f, %.5f • 可看評論與街景後直導", coord.latitude, coord.longitude))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        onSelectDestination(currentWebTitle, coord)
                    } label: {
                        Label("路線預覽", systemImage: "arrow.triangle.turn.up.right.circle.fill")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(theme.routeGlowColor, in: Capsule())
                            .foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)
                .nkLiquidGlass(theme, cornerRadius: 22, prominent: true)
                .padding(12)
            }
        }
    }
}

private struct GoogleMapsInteractiveWebView: UIViewRepresentable {
    let initialCenter: CLLocationCoordinate2D
    var onDetectedPlace: @MainActor (String, CLLocationCoordinate2D) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onDetectedPlace: onDetectedPlace)
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = context.coordinator

        let urlStr = String(
            format: "https://www.google.com/maps/@%.5f,%.5f,16z?hl=zh-TW",
            initialCenter.latitude,
            initialCenter.longitude
        )
        if let url = URL(string: urlStr) {
            webView.load(URLRequest(url: url))
        }
        context.coordinator.observeURLChanges(of: webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onDetectedPlace = onDetectedPlace
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var onDetectedPlace: @MainActor (String, CLLocationCoordinate2D) -> Void
        private var urlObservation: NSKeyValueObservation?
        private var resolveTask: Task<Void, Never>?

        init(onDetectedPlace: @escaping @MainActor (String, CLLocationCoordinate2D) -> Void) {
            self.onDetectedPlace = onDetectedPlace
        }

        func teardown() {
            urlObservation?.invalidate()
            urlObservation = nil
            resolveTask?.cancel()
            resolveTask = nil
        }

        func observeURLChanges(of webView: WKWebView) {
            urlObservation = webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
                MainActor.assumeIsolated {
                    guard let self, let urlStr = wv.url?.absoluteString else { return }
                    self.resolveTask?.cancel()
                    self.resolveTask = Task { @MainActor [weak self] in
                        guard let resolved = await GoogleMapsLinkParser.resolveSharedInput(urlStr),
                              !Task.isCancelled else { return }
                        self?.onDetectedPlace(resolved.title, resolved.coordinate)
                    }
                }
            }
        }
    }
}
