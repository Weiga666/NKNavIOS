import Foundation

/// Builds a MapLibre Native v8 JSON Style dynamically synchronized with `ThemeManager`
/// (Daylight / Sunlight High-Contrast / Night & Tunnel OLED Dark + 3D Extruded Buildings from `city.tzip`).
///
/// Bugs #8, #11, #15 Fixed:
/// - Hierarchical 6-tier road rendering using normalized MVT `rank` (`0=Freeway`, `1-2=Expressway/Highway`,
///   `3-5=Arterial`, `6=Urban Main`, `7=Local`, `8+=Alley`) combining both `ltype==1` and `ltype==29 (VD0..VD8)`.
/// - Proper road-width scaling & `minzoom` so Zoom-Out highlights Taiwan's freeways/arterials while narrow alleys
///   only appear zoomed in at hairline width (never highway width!).
/// - Visible road-surface polygon styling (`ROAD_0`, `HROAD`), parks (`25GR`, `25PA`), and rivers (`RIV`, `LAK`).
/// - Dedicated MVT symbol layers for all `pNavi_sl.cpf` speed cameras (`z >= 12`) and `TrafficLight.dat` signals (`z >= 15`).
public enum MapStyleGenerator {
    public static func makeStyleJSONData(isDark: Bool, accentHex: String, highContrast: Bool) -> Data {
        let bg = isDark ? "#0B111E" : (highContrast ? "#F8FAFC" : "#EEF2F6")
        let landTown = isDark ? "#0F172A" : "#F1F5F9"
        let water = isDark ? "#0E345A" : "#93C5FD"
        let park = isDark ? "#12352A" : "#BBF7D0"
        let roadSurface = isDark ? "#233552" : "#DCE3EC"
        let boundaryColor = isDark ? "#334155" : "#94A3B8"
        let sectionZoneTint = isDark ? "#4C1D7A" : "#581C87"
        let sectionZoneCasing = isDark ? "#2B0F47" : "#3B0764"

        let roadAlley = isDark ? "#26354D" : (highContrast ? "#CBD5E1" : "#FFFFFF")
        let roadLocal = isDark ? "#314563" : (highContrast ? "#E2E8F0" : "#FFFFFF")
        let roadUrban = isDark ? "#435D85" : "#FEF3C7"
        let roadArterial = isDark ? "#5C7EAD" : "#FDE68A"
        let roadExpress = isDark ? "#17397A" : "#1D448A"
        let roadExpressCasing = isDark ? "#0B1E42" : "#102854"
        let roadFreeway = isDark ? "#153B2C" : "#1A4535"
        let roadFreewayCasing = isDark ? "#081912" : "#0E291E"
        let roadCasing = isDark ? "#0E1729" : "#64748B"

        let bldColor = isDark ? "#1D2E4A" : "#CBD5E1"
        let textColor = isDark ? "#F8FAFC" : "#0F172A"
        let textHalo = isDark ? "#0B111E" : "#FFFFFF"

        let layers: [[String: Any]] = [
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
                        "RIV", water,
                        "SEA", water,
                        "LAKE", water,
                        "LAK", water,
                        "PARK", park,
                        "GRN", park,
                        "25GR", park,
                        "25PA", park,
                        "ROAD_0", roadSurface,
                        "HROAD", roadSurface,
                        "TUNNEL", isDark ? "#172554" : "#E2E8F0",
                        "town", landTown,
                        "BORDER", landTown,
                        isDark ? "#131F34" : "#E5E7EB"
                    ],
                    "fill-opacity": 0.94
                ]
            ],
            [
                "id": "admin-boundaries",
                "type": "line",
                "source": "nkmap",
                "source-layer": "boundaries",
                "paint": [
                    "line-color": boundaryColor,
                    "line-width": 1.0,
                    "line-dasharray": [4, 3],
                    "line-opacity": 0.45
                ]
            ],

            // --- Tier 6: Narrow Alleys (rank >= 8) — ONLY zoomed in (z >= 15), thin width! ---
            [
                "id": "roads-alley-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 15,
                "filter": [">=", ["get", "rank"], 8],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadCasing,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 15, 1.8, 16, 3.2, 17, 5.2]
                ]
            ],
            [
                "id": "roads-alley-core",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 15,
                "filter": [">=", ["get", "rank"], 8],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadAlley,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 15, 1.1, 16, 2.2, 17, 3.8]
                ]
            ],

            // --- Tier 5: Local Streets (rank == 7) ---
            [
                "id": "roads-local-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 14,
                "filter": ["==", ["get", "rank"], 7],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadCasing,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 14, 2.2, 15, 4.2, 17, 7.2]
                ]
            ],
            [
                "id": "roads-local-core",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 14,
                "filter": ["==", ["get", "rank"], 7],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadLocal,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 14, 1.4, 15, 3.0, 17, 5.4]
                ]
            ],

            // --- Tier 4: Urban Main Streets (rank == 6) — aligned with rank 3..5 arterials (minzoom 10, #15) ---
            [
                "id": "roads-urban-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 10,
                "filter": ["==", ["get", "rank"], 6],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadCasing,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 10, 1.6, 12, 2.4, 14, 4.8, 15, 6.8, 17, 10.5]
                ]
            ],
            [
                "id": "roads-urban-core",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 10,
                "filter": ["==", ["get", "rank"], 6],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadUrban,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 10, 1.0, 12, 1.5, 14, 3.4, 15, 5.0, 17, 8.2]
                ]
            ],

            // --- Tier 3: Major Arterials & Provincial/County Highways (rank 3..5) — Bug #64: stay visible when zoomed out (minzoom 7) ---
            [
                "id": "roads-arterial-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 7,
                "filter": ["all", [">=", ["get", "rank"], 3], ["<=", ["get", "rank"], 5]],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadCasing,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 7, 1.2, 10, 2.4, 12, 4.4, 14, 7.6, 17, 13.0]
                ]
            ],
            [
                "id": "roads-arterial-core",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 7,
                "filter": ["all", [">=", ["get", "rank"], 3], ["<=", ["get", "rank"], 5]],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadArterial,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 7, 0.8, 10, 1.6, 12, 3.0, 14, 5.8, 17, 10.4]
                ]
            ],

            // --- Tier 2: Expressways, Viaducts & Interchanges (rank 1..2) — v1.0.21: Solid road mode in Deep Navy Blue ---
            [
                "id": "roads-expressway-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 6,
                "filter": ["all", [">=", ["get", "rank"], 1], ["<=", ["get", "rank"], 2]],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadExpressCasing,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 6, 2.2, 10, 4.2, 14, 8.6, 17, 14.0]
                ]
            ],
            [
                "id": "roads-expressway-core",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 6,
                "filter": ["all", [">=", ["get", "rank"], 1], ["<=", ["get", "rank"], 2]],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadExpress,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 6, 1.4, 10, 2.8, 14, 6.4, 17, 11.2]
                ]
            ],

            // --- Tier 1: National Freeways (rank == 0) — v1.0.21: Solid road mode in Dark Ink-Green (墨綠色偏黑) ---
            [
                "id": "roads-freeway-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 5,
                "filter": ["==", ["get", "rank"], 0],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadFreewayCasing,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 5, 2.8, 9, 5.0, 13, 9.0, 17, 15.6]
                ]
            ],
            [
                "id": "roads-freeway-core",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 5,
                "filter": ["==", ["get", "rank"], 0],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadFreeway,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 5, 1.8, 9, 3.6, 13, 6.8, 17, 12.6]
                ]
            ],

            // --- 3D Extruded Buildings (z >= 15) ---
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
                    "fill-extrusion-opacity": isDark ? 0.72 : 0.62
                ]
            ],

            // --- Req #24 + v1.0.21: Directly recolor exact Start-to-End section speed corridor in Deep Purple ---
            [
                "id": "section-zones-road-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "section_zones",
                "minzoom": 11,
                "layout": ["line-cap": "butt", "line-join": "round"],
                "paint": [
                    "line-color": sectionZoneCasing,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 11, 4.4, 14, 8.2, 17, 13.6]
                ]
            ],
            [
                "id": "section-zones-road-color",
                "type": "line",
                "source": "nkmap",
                "source-layer": "section_zones",
                "minzoom": 11,
                "layout": ["line-cap": "butt", "line-join": "round"],
                "paint": [
                    "line-color": sectionZoneTint,
                    "line-width": ["interpolate", ["linear"], ["zoom"], 11, 3.2, 14, 6.4, 17, 11.4]
                ]
            ],

            // --- Road Names (Bug #15 Fix: generous text-padding & strict non-overlap!) ---
            [
                "id": "road-labels",
                "type": "symbol",
                "source": "nkmap",
                "source-layer": "road_labels",
                "minzoom": 13,
                "layout": [
                    "text-field": ["get", "name"],
                    "text-font": ["Noto Sans Regular"],
                    "text-size": highContrast ? 14.0 : 12.0,
                    "text-rotation-alignment": "map",
                    "text-rotate": ["coalesce", ["get", "angle_deg"], 0],
                    "text-padding": 18,
                    "text-allow-overlap": false,
                    "text-ignore-placement": false
                ],
                "paint": [
                    "text-color": textColor,
                    "text-halo-color": textHalo,
                    "text-halo-width": 1.6
                ]
            ],

            // --- Bug #11: Traffic Lights from TrafficLight.dat (z >= 15) ---
            [
                "id": "traffic-lights-symbol",
                "type": "symbol",
                "source": "nkmap",
                "source-layer": "traffic_lights",
                "minzoom": 15,
                "layout": [
                    "icon-image": "nk-icon-traffic-light",
                    "icon-size": ["interpolate", ["linear"], ["zoom"], 15, 0.58, 17, 0.85],
                    "icon-allow-overlap": false,
                    "icon-padding": 4
                ]
            ],

            // --- Bug #11 (v1.0.6): Speed Cameras & Enforcement POIs aligned with alleys (z >= 15) ---
            [
                "id": "speed-cameras-symbol",
                "type": "symbol",
                "source": "nkmap",
                "source-layer": "cameras",
                "minzoom": 15,
                "layout": [
                    "icon-image": [
                        "match", ["get", "category"],
                        2, "nk-icon-camera-section",
                        [3, 6, 7], "nk-icon-camera-redlight",
                        "nk-icon-camera-fixed"
                    ],
                    "icon-size": ["interpolate", ["linear"], ["zoom"], 15, 0.78, 17, 1.0],
                    "icon-anchor": "center",
                    "icon-offset": [0, 0],
                    "icon-pitch-alignment": "viewport",
                    "icon-rotation-alignment": "viewport",
                    "icon-allow-overlap": true,
                    "text-field": ["get", "label"],
                    "text-font": ["Noto Sans Regular"],
                    "text-size": ["interpolate", ["linear"], ["zoom"], 15, 11.0, 17, 12.0],
                    "text-offset": [0, 1.45],
                    "text-anchor": "top",
                    "text-optional": true
                ],
                "paint": [
                    "text-color": "#FFFFFF",
                    "text-halo-color": "#991B1B",
                    "text-halo-width": 1.8
                ]
            ]
        ]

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
            "layers": layers
        ]

        return (try? JSONSerialization.data(withJSONObject: json, options: [])) ?? Data()
    }
}
