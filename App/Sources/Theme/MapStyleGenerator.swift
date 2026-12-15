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
    public static func makeStyleJSONData(
        isDark: Bool,
        accentHex: String,
        highContrast: Bool,
        showTrafficOverlay: Bool = true
    ) -> Data {
        let bg = isDark ? "#0B111E" : (highContrast ? "#F8FAFC" : "#EDF1F6")
        let landTown = isDark ? "#0F172A" : "#F3F6FA"
        let water = isDark ? "#0D3254" : "#9EC8FA"
        let park = isDark ? "#123428" : "#C5F2D2"
        let roadSurface = isDark ? "#1D2C44" : "#DDE4EE"
        let boundaryColor = isDark ? "#334155" : "#94A3B8"
        let sectionZoneTint = isDark ? "#5B21B6" : "#6D28D9"
        let sectionZoneCasing = isDark ? "#2E1065" : "#4C1D95"

        // Refined Google Maps-inspired Taiwan Road Hierarchy Palette (v1.0.29, Req #63 & #64):
        // - Distinct Freeway (國道 Emerald Pine) & Expressway (快速道路 Royal Steel Blue)
        // - Harmonious intermediate Ramp/Interchange tone (rank == 2) bridging surface arterials to highways smoothly!
        let roadAlley = isDark ? "#24334B" : (highContrast ? "#CBD5E1" : "#FFFFFF")
        let roadLocal = isDark ? "#2F4361" : (highContrast ? "#E2E8F0" : "#FFFFFF")
        let roadUrban = isDark ? "#415A82" : "#FDF4D7"
        let roadArterial = isDark ? "#597BA8" : "#F9DF9B"
        let roadRamp = isDark ? "#3E628E" : "#89ACD4"
        let roadRampCasing = isDark ? "#172740" : "#567496"
        let roadExpress = isDark ? "#245496" : "#3A72C4"
        let roadExpressCasing = isDark ? "#122B52" : "#224885"
        let roadFreeway = isDark ? "#1E634A" : "#2D8B66"
        let roadFreewayCasing = isDark ? "#0E3326" : "#1A5C42"
        let roadCasing = isDark ? "#0D1626" : "#94A3B8"

        let bldColor = isDark ? "#1D2E4A" : "#CBD5E1"
        let textColor = isDark ? "#F8FAFC" : "#0F172A"
        let textHalo = isDark ? "#0B111E" : "#FFFFFF"

        // Tasteful Apple Maps / Google Dark-style offline traffic colors (LOS 3/4/5 only; smooth stays clean!)
        let trafficModerate = isDark ? "#E5A93C" : "#D99B1E"
        let trafficSlow = isDark ? "#EA6A32" : "#EA580C"
        let trafficCongested = isDark ? "#DC3545" : "#DC2626"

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
                    "line-width": ["interpolate", ["exponential", 1.4], ["zoom"], 6, 0.7, 12, 1.1, 16, 1.5],
                    "line-dasharray": [4, 3],
                    "line-opacity": 0.42
                ]
            ],

            // =========================================================================
            // PASS 1: ALL ROAD CASINGS BELOW ALL ROAD CORES (Req #63 & #64)
            // Eliminates jarring dark casing slices cutting across intersections & ramp gores!
            // Every road width uses Google Maps-style exponential (base 1.55) zoom scaling + smooth opacity fade-in.
            // =========================================================================

            [
                "id": "roads-alley-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 14,
                "filter": [">=", ["get", "rank"], 8],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadCasing,
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 14.2, 0.0, 15.2, 0.92],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 14, 1.2, 15, 2.2, 16, 3.8, 17, 6.2, 18, 9.6]
                ]
            ],
            [
                "id": "roads-local-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 12,
                "filter": ["==", ["get", "rank"], 7],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadCasing,
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 12.4, 0.0, 13.8, 0.95],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 12, 1.0, 13, 1.5, 14, 2.6, 15, 4.4, 16, 6.8, 17, 10.2, 18, 14.8]
                ]
            ],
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
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 10.3, 0.0, 11.8, 0.96],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 10, 1.1, 12, 2.3, 14, 4.8, 15, 7.2, 16, 10.4, 17, 14.8, 18, 20.5]
                ]
            ],
            [
                "id": "roads-arterial-secondary-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 7,
                "filter": ["all", [">=", ["get", "rank"], 4], ["<=", ["get", "rank"], 5]],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadCasing,
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 7.3, 0.0, 9.2, 1.0],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 7, 1.0, 10, 2.2, 12, 4.0, 14, 7.2, 15, 9.8, 16, 13.4, 17, 18.2, 18, 24.5]
                ]
            ],
            [
                "id": "roads-arterial-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 5,
                "filter": ["==", ["get", "rank"], 3],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadCasing,
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 5.6, 0.0, 7.6, 1.0],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 5, 0.8, 7, 1.2, 10, 2.3, 12, 4.2, 14, 7.4, 15, 10.0, 16, 13.6, 17, 18.4, 18, 24.8]
                ]
            ],
            [
                "id": "roads-ramp-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 9,
                "filter": ["==", ["get", "rank"], 2],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadRampCasing,
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 9.4, 0.0, 11.2, 0.95],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 9, 1.4, 12, 3.4, 14, 6.4, 15, 8.8, 16, 12.0, 17, 16.4, 18, 22.0]
                ]
            ],
            [
                "id": "roads-expressway-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 5,
                "filter": ["==", ["get", "rank"], 1],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadExpressCasing,
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 5.6, 0.0, 7.6, 1.0],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 5, 1.3, 6, 1.6, 9, 2.8, 12, 5.2, 14, 8.6, 15, 11.4, 16, 15.2, 17, 20.4, 18, 27.0]
                ]
            ],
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
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 5.2, 0.25, 6.8, 1.0],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 5, 1.9, 8, 3.2, 11, 5.4, 14, 9.8, 15, 12.8, 16, 17.0, 17, 22.8, 18, 30.0]
                ]
            ],

            // =========================================================================
            // PASS 2: ALL ROAD CORES (clean seamless fade-out on zoom-out across EVERY road tier!)
            // =========================================================================

            [
                "id": "roads-alley-core",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 14,
                "filter": [">=", ["get", "rank"], 8],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadAlley,
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 14.2, 0.0, 15.2, 1.0],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 14, 0.7, 15, 1.4, 16, 2.6, 17, 4.6, 18, 7.4]
                ]
            ],
            [
                "id": "roads-local-core",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 12,
                "filter": ["==", ["get", "rank"], 7],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadLocal,
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 12.4, 0.0, 13.8, 1.0],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 12, 0.6, 13, 0.9, 14, 1.7, 15, 3.1, 16, 5.2, 17, 8.2, 18, 12.2]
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
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 10.3, 0.0, 11.8, 1.0],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 10, 0.7, 12, 1.5, 14, 3.5, 15, 5.5, 16, 8.4, 17, 12.4, 18, 17.6]
                ]
            ],
            [
                "id": "roads-arterial-secondary-core",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 7,
                "filter": ["all", [">=", ["get", "rank"], 4], ["<=", ["get", "rank"], 5]],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadArterial,
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 7.3, 0.0, 9.2, 1.0],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 7, 0.7, 10, 1.5, 12, 2.9, 14, 5.6, 15, 8.0, 16, 11.2, 17, 15.6, 18, 21.4]
                ]
            ],
            [
                "id": "roads-arterial-core",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 5,
                "filter": ["==", ["get", "rank"], 3],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadArterial,
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 5.6, 0.0, 7.6, 1.0],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 5, 0.5, 7, 0.8, 10, 1.6, 12, 3.0, 14, 5.8, 15, 8.2, 16, 11.4, 17, 15.8, 18, 21.6]
                ]
            ],
            // Dedicated Interchange / Ramp Transition Layer (rank == 2) — smooth color & width bridge between surface & highway!
            [
                "id": "roads-ramp-core",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 9,
                "filter": ["==", ["get", "rank"], 2],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadRamp,
                    "line-blur": 0.25,
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 9.4, 0.0, 11.2, 0.96],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 9, 0.9, 12, 2.3, 14, 4.8, 15, 6.8, 16, 9.6, 17, 13.4, 18, 18.6]
                ]
            ],
            // Expressway / Viaduct Main Deck (rank == 1) — Clean Distinct Royal Steel Blue
            [
                "id": "roads-expressway-core",
                "type": "line",
                "source": "nkmap",
                "source-layer": "roads",
                "minzoom": 5,
                "filter": ["==", ["get", "rank"], 1],
                "layout": ["line-cap": "round", "line-join": "round"],
                "paint": [
                    "line-color": roadExpress,
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 5.6, 0.0, 7.6, 1.0],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 5, 0.8, 6, 1.1, 9, 2.0, 12, 3.8, 14, 6.6, 15, 9.0, 16, 12.4, 17, 17.0, 18, 23.0]
                ]
            ],
            // National Freeway Main Deck (rank == 0) — Clean Distinct Highway Emerald-Pine Green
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
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 5.2, 0.30, 6.8, 1.0],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 5, 1.3, 8, 2.3, 11, 4.0, 14, 7.6, 15, 10.2, 16, 14.0, 17, 19.0, 18, 25.5]
                ]
            ],

            // =========================================================================
            // PASS 3: TASTEFUL OFFLINE TRAFFIC RIBBONS (Req #67 — LocationTb.dat + TPEG_GetLOS)
            // Renders slim, refined inner ribbons ONLY for moderate/slow/congested corridors (no green clutter!).
            // =========================================================================
            [
                "id": "traffic-condition-overlay",
                "type": "line",
                "source": "nkmap",
                "source-layer": "traffic",
                "minzoom": 11,
                "layout": [
                    "visibility": showTrafficOverlay ? "visible" : "none",
                    "line-cap": "round",
                    "line-join": "round"
                ],
                "paint": [
                    "line-color": [
                        "match", ["get", "los"],
                        3, trafficModerate,
                        4, trafficSlow,
                        5, trafficCongested,
                        trafficModerate
                    ],
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 11.2, 0.0, 12.4, 0.74],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 11, 1.4, 13, 2.2, 15, 3.6, 17, 6.0, 18, 8.2]
                ]
            ],

            // --- 3D Extruded Buildings (z >= 15, smooth fade-in) ---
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
                    "fill-extrusion-opacity": ["interpolate", ["linear"], ["zoom"], 15.0, 0.0, 15.7, isDark ? 0.70 : 0.58]
                ]
            ],

            // --- Req #24 + v1.0.29 + Req #102: Section speed corridor in Deep Purple with smooth zoom-out fade ---
            [
                "id": "section-zones-road-casing",
                "type": "line",
                "source": "nkmap",
                "source-layer": "section_zones",
                "minzoom": 11,
                "layout": ["line-cap": "butt", "line-join": "round"],
                "paint": [
                    "line-color": sectionZoneCasing,
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 11.2, 0.0, 12.4, 0.95],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 11, 3.8, 14, 7.6, 16, 12.2, 17, 16.2]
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
                    "line-opacity": ["interpolate", ["linear"], ["zoom"], 11.2, 0.0, 12.4, 0.95],
                    "line-width": ["interpolate", ["exponential", 1.55], ["zoom"], 11, 2.6, 14, 5.8, 16, 9.8, 17, 13.4]
                ]
            ],

            // --- Road Names (smooth zoom scaling & non-overlap) ---
            [
                "id": "road-labels",
                "type": "symbol",
                "source": "nkmap",
                "source-layer": "road_labels",
                "minzoom": 13,
                "layout": [
                    "text-field": ["get", "name"],
                    "text-font": ["Noto Sans Regular"],
                    "text-size": ["interpolate", ["linear"], ["zoom"], 13, highContrast ? 12.0 : 10.5, 16, highContrast ? 14.5 : 12.5, 18, highContrast ? 16.0 : 14.0],
                    "text-rotation-alignment": "map",
                    "text-rotate": ["coalesce", ["get", "angle_deg"], 0],
                    "text-padding": 18,
                    "text-allow-overlap": false,
                    "text-ignore-placement": false
                ],
                "paint": [
                    "text-color": textColor,
                    "text-halo-color": textHalo,
                    "text-halo-width": 1.6,
                    "text-opacity": ["interpolate", ["linear"], ["zoom"], 13.2, 0.0, 14.2, 1.0]
                ]
            ],

            // --- Bug #11: Traffic Lights from TrafficLight.dat (z >= 15, smooth fade-in) ---
            [
                "id": "traffic-lights-symbol",
                "type": "symbol",
                "source": "nkmap",
                "source-layer": "traffic_lights",
                "minzoom": 15,
                "layout": [
                    "icon-image": "nk-icon-traffic-light",
                    "icon-size": ["interpolate", ["exponential", 1.4], ["zoom"], 15, 0.54, 16, 0.70, 17, 0.86],
                    "icon-allow-overlap": false,
                    "icon-padding": 4
                ],
                "paint": [
                    "icon-opacity": ["interpolate", ["linear"], ["zoom"], 15.0, 0.0, 15.5, 1.0]
                ]
            ],

            // --- Bug #11: Speed Cameras & Enforcement POIs (z >= 15, smooth fade-in) ---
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
                    "icon-size": ["interpolate", ["exponential", 1.4], ["zoom"], 15, 0.74, 16, 0.88, 17, 1.0],
                    "icon-anchor": "center",
                    "icon-offset": [0, 0],
                    "icon-pitch-alignment": "viewport",
                    "icon-rotation-alignment": "viewport",
                    "icon-allow-overlap": true,
                    "text-field": ["get", "label"],
                    "text-font": ["Noto Sans Regular"],
                    "text-size": ["interpolate", ["linear"], ["zoom"], 15, 10.5, 17, 12.0],
                    "text-offset": [0, 1.45],
                    "text-anchor": "top",
                    "text-optional": true
                ],
                "paint": [
                    "icon-opacity": ["interpolate", ["linear"], ["zoom"], 15.0, 0.0, 15.5, 1.0],
                    "text-opacity": ["interpolate", ["linear"], ["zoom"], 15.0, 0.0, 15.5, 1.0],
                    "text-color": "#FFFFFF",
                    "text-halo-color": "#991B1B",
                    "text-halo-width": 1.8
                ]
            ]
        ]

        // Bug #103 (v1.0.38): Version-stamp offline MVT tile URLs with CFBundleVersion so upgrading the app
        // NEVER serves stale tiles from MapLibre's persistent on-disk SQLite ambient cache (`cache.db`)!
        let tileBuildVer = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "40"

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
                    "tiles": ["https://nkmap.local/tiles/{z}/{x}/{y}.mvt?v=\(tileBuildVer)"],
                    "minzoom": 5,
                    "maxzoom": 17
                ]
            ],
            "layers": layers
        ]

        return (try? JSONSerialization.data(withJSONObject: json, options: [])) ?? Data()
    }
}
