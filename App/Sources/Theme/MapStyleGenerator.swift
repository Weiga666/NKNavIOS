import Foundation

/// Builds a MapLibre Native v8 JSON Style dynamically synchronized with `ThemeManager`
/// (Daylight / Sunlight High-Contrast / Night & Tunnel OLED Dark + 3D Extruded Buildings from `city.tzip`).
public enum MapStyleGenerator {
    public static func makeStyleJSONData(isDark: Bool, accentHex: String, highContrast: Bool) -> Data {
        let bg = isDark ? "#0B111E" : (highContrast ? "#F8FAFC" : "#EEF2F6")
        let water = isDark ? "#0F2942" : "#93C5FD"
        let park = isDark ? "#112A22" : "#BBF7D0"
        let roadMinor = isDark ? "#1E293B" : (highContrast ? "#CBD5E1" : "#FFFFFF")
        let roadMajor = isDark ? "#334155" : "#FDE68A"
        let roadHighway = isDark ? "#475569" : "#FDBA74"
        let roadCasing = isDark ? "#0F172A" : "#94A3B8"
        let bldColor = isDark ? "#1E293B" : "#CBD5E1"
        let textColor = isDark ? "#F1F5F9" : "#0F172A"
        let textHalo = isDark ? "#0B111E" : "#FFFFFF"

        let json: [String: Any] = [
            "version": 8,
            "name": isDark ? "NKNav-LiquidDark" : "NKNav-LiquidLight",
            "sources": [
                "nkmap": [
                    "type": "vector",
                    "tiles": ["nkmap://tiles/{z}/{x}/{y}.mvt"],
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
                            isDark ? "#131C2E" : "#E5E7EB"
                        ],
                        "fill-opacity": 0.92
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
                        "line-width": ["interpolate", ["linear"], ["zoom"], 10, 1.8, 14, 5.0, 17, 12.0]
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
                        "line-width": ["interpolate", ["linear"], ["zoom"], 10, 1.0, 14, 3.4, 17, 9.5]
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
                        "fill-extrusion-height": ["coalesce", ["get", "height"], 8],
                        "fill-extrusion-base": 0,
                        "fill-extrusion-opacity": isDark ? 0.72 : 0.65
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
                        "text-size": highContrast ? 14.5 : 12.5,
                        "text-rotation-alignment": "map",
                        "text-rotate": ["coalesce", ["get", "angle_deg"], 0]
                    ],
                    "paint": [
                        "text-color": textColor,
                        "text-halo-color": textHalo,
                        "text-halo-width": highContrast ? 2.2 : 1.5
                    ]
                ]
            ]
        ]

        return (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
    }
}
