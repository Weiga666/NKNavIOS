import SwiftUI
import WebKit
import CoreLocation
import NKMapCoreSwift

/// Displays nearby live government freeway/expressway ramp CCTV streams (`MAP/CCTV/ENTRY.txt` & `EXIT.txt`)
/// so drivers and BigBike riders can inspect ramp queues or mountain rain before entering!
public struct CctvPlayerSheet: View {
    public let centerCoordinate: CLLocationCoordinate2D
    @Environment(\.dismiss) private var dismiss

    @State private var stations: [NKCctvStationItem] = []
    @State private var activeStation: NKCctvStationItem?

    public init(centerCoordinate: CLLocationCoordinate2D) {
        self.centerCoordinate = centerCoordinate
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let st = activeStation,
                   let streamURL = URL(string: "https://1968.freeway.gov.tw/ftraffic/cctv/\(st.streamCode)") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(st.name).font(.headline)
                        CctvWebStreamView(url: streamURL)
                            .frame(height: 230)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                    .padding(.horizontal)
                }

                List(stations) { st in
                    Button {
                        activeStation = st
                    } label: {
                        HStack {
                            Image(systemName: st.isExit ? "arrow.up.right.video.fill" : "video.fill")
                                .foregroundStyle(.cyan)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(st.name).font(.subheadline.bold())
                                Text("編號 \(st.streamCode) • 里程 \(String(format: "%.1fK", Double(st.mileageMeters) / 1000.0))")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("周邊交流道即時 CCTV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { dismiss() }
                }
            }
            .task {
                stations = await NKMapEngine.shared.nearbyCctvStations(at: centerCoordinate, radiusMeters: 15_000)
                activeStation = stations.first
            }
        }
    }
}

private struct CctvWebStreamView: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> WKWebView {
        let wv = WKWebView()
        wv.load(URLRequest(url: url))
        return wv
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {
        if uiView.url != url {
            uiView.load(URLRequest(url: url))
        }
    }
}

#Preview("Nearby Freeway CCTV") {
    CctvPlayerSheet(centerCoordinate: CLLocationCoordinate2D(latitude: 25.033964, longitude: 121.564468))
}
