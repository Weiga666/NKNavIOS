import Foundation

/// Builds a MapLibre Native v8 JSON Style dynamically synchronized with `ThemeManager`
/// (Daylight / Sunlight High-Contrast / Night & Tunnel OLED Dark + 3D Extruded Buildings from `city.tzip`).
///
/// Stage 5 Live Device Fix:
/// - Uses `https://nkmap.local/tiles/{z}/{x}/{y}.mvt` intercepted by `NKMapTileURLProtocol` on `MLNNetworkConfiguration`.
/// - Provides valid `"glyphs": "https://nkmap.local/glyphs/{fontstack}/{range}.pbf"` required by MapLibre v8 symbol layers!
/// - Sets default Taiwan initial `"center"` & `"zoom"` + crisp high-visibility OLED night road palette.
public enum MapStyleGenerator {
    public static func makeStyleJSONData(isDark: Bool, accentHex: String, highContrast: Bool) -> Data {
        let bg = isDark ? "#0B111E" : (highContrast ? "#F8FAFC" : "#EEF2F6")
        let water = isDark ? "#0E345A" : "#93C5FD"
        let park = isDark ? "#12352A" : "#BBF7D0"
        let roadMinor = isDark ? "#2C3E5A" : (highContrast ? "#CBD5E1" : "#FFFFFF")
        let roadMajor = isDark ? "#4A6996" : "#FDE68A"
        let roadHighway = isDark ? "#38BDF8" : "#FB923C"
        let roadCasing = isDark ? "#131E32" : "#94A3B8"
        let bldColor = isDark ? "#1D2E4A" : "#CBD5E1"
        let textColor = isDark ? "#F8FAFC" : "#0F172A"
        let textHalo = isDark ? "#0B111E" : "#FFFFFF"

        let json: [String: Any] = [
            "version": 8,
            "name": isDark ? "NKNav-LiquidDark" : "NKNav-LiquidLight",
            "center": [121.564468, 25.033964],
            "zoom": 16.0,
            "pitch": 48,
            "glyphs": "https://nkmap.local/glyphs/{fontstack}/{range}.pbf",
            "sources": [
                "nkmap": [
                    "type": "vector",
                    "tiles": ["https://nkmap.local/tiles/{z}/{x}/{y}.mvt"],
                    "minzoom": 5,
                    "maxzoom": 17
                ]
            ],
            "layers": [
                [
                    "id": "background",
                    "type": "background",
                    "paint": ["background-color": bg]
                ],
                [
                    "id": "polygons-landuse",
                    "type": "fill",
                    "source": "nkmap",
                    "source-layer": "polygons",
                    "paint": [
                        "fill-color": [
                            "match", ["get", "class"],
                            "RIVER", water,
                            "SEA", water,
                            "LAKE", water,
                            "PARK", park,
                            "GRN", park,
                            "TUNNEL", isDark ? "#172554" : "#E2E8F0",
                            isDark ? "#111A2C" : "#E5E7EB"
                        ],
                        "fill-opacity": 0.94
                    ]
                ],
                [
                    "id": "roads-casing",
                    "type": "line",
                    "source": "nkmap",
                    "source-layer": "roads",
                    "layout": ["line-cap": "round", "line-join": "round"],
                    "paint": [
                        "line-color": roadCasing,
                        "line-width": ["interpolate", ["linear"], ["zoom"], 8, 1.2, 12, 3.0, 15, 6.5, 17, 13.5]
                    ]
                ],
                [
                    "id": "roads-core",
                    "type": "line",
                    "source": "nkmap",
                    "source-layer": "roads",
                    "layout": ["line-cap": "round", "line-join": "round"],
                    "paint": [
                        "line-color": [
                            "match", ["get", "class"],
                            "ROAD0", roadHighway,
                            "ROAD1", roadHighway,
                            "ROAD2", roadMajor,
                            "ROAD3", roadMajor,
                            "SROAD", accentHex,
                            roadMinor
                        ],
                        "line-width": ["interpolate", ["linear"], ["zoom"], 8, 0.8, 12, 2.0, 15, 4.6, 17, 10.5]
                    ]
                ],
                [
                    "id": "buildings-3d",
                    "type": "fill-extrusion",
                    "source": "nkmap",
                    "source-layer": "buildings",
                    "minzoom": 15,
                    "paint": [
                        "fill-extrusion-color": bldColor,
                        "fill-extrusion-height": ["coalesce", ["get", "height"], 10],
                        "fill-extrusion-base": 0,
                        "fill-extrusion-opacity": isDark ? 0.78 : 0.68
                    ]
                ],
                [
                    "id": "road-labels",
                    "type": "symbol",
                    "source": "nkmap",
                    "source-layer": "road_labels",
                    "minzoom": 13,
                    "layout": [
                        "text-field": ["get", "name"],
                        "text-font": ["Noto Sans Regular"],
                        "text-size": highContrast ? 14.5 : 12.5,
                        "text-rotation-alignment": "map",
                        "text-rotate": ["coalesce", ["get", "angle_deg"], 0]
                    ],
                    "paint": [
                        "text-color": textColor,
                        "text-halo-color": textHalo,
                        "text-halo-width": highContrast ? 2.2 : 1.6
                    ]
                ]
            ]
        ]

        return (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
    }
}
