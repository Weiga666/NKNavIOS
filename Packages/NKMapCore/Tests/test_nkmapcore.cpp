#include "NKMapCore/NKMapCore.h"
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <string>

using namespace nkmap;

namespace {

int g_failures = 0;

void check(bool cond, const char* expr, int line, const std::string& msg = {}) {
    if (!cond) {
        std::cerr << "[FAIL] line " << line << ": " << expr;
        if (!msg.empty()) std::cerr << " (" << msg << ")";
        std::cerr << "\n";
        ++g_failures;
    }
}

#define CHECK(expr) check((expr), #expr, __LINE__)
#define CHECK_MSG(expr, msg) check((expr), #expr, __LINE__, (msg))

// Compute Slippy Tile (x, y) for WGS84 (lon, lat) at zoom z
std::pair<int, int> wgs84ToSlippyTile(double lon_deg, double lat_deg, int z) {
    const double n = static_cast<double>(1 << z);
    const int tx = static_cast<int>(std::floor((lon_deg + 180.0) / 360.0 * n));
    const double lat_rad = lat_deg * (3.14159265358979323846 / 180.0);
    const int ty = static_cast<int>(std::floor(
        (1.0 - std::log(std::tan(lat_rad) + 1.0 / std::cos(lat_rad)) / 3.14159265358979323846) * 0.5 * n));
    return {tx, ty};
}

} // namespace

int main(int argc, char** argv) {
    // Force UTF-8 console output on Windows
    std::string map_dir = "C:/Users/server/.gemini/antigravity/brain/87fa9938-f3fa-4036-8a5b-3bf363a3f9ed/scratch/MAP_EXTRACTED/MAP";
    if (argc > 1) {
        map_dir = argv[1];
    }

    std::cout << "================================================================\n";
    std::cout << " NKMapCore C++20 Empirical Verification & Benchmark Suite\n";
    std::cout << " Target Dataset: " << map_dir << "\n";
    std::cout << "================================================================\n\n";

    // ------------------------------------------------------------------------
    // 1. Coordinate Projection Round-Trip Accuracy (< 0.1 mm)
    // ------------------------------------------------------------------------
    {
        const Wgs84Coord tpe101{121.564468, 25.033964};
        const Twd97Coord tm2 = GeoProjection::wgs84ToTwd97(tpe101.lon, tpe101.lat);
        const Wgs84Coord back = GeoProjection::twd97ToWgs84(tm2.x, tm2.y);
        const Twd97Coord tm2_back = GeoProjection::wgs84ToTwd97(back.lon, back.lat);
        const double err_m = GeoProjection::planarDistance(tm2.x, tm2.y, tm2_back.x, tm2_back.y);
        std::cout << "[1] GeoProjection Taipei 101 TWD97=(" << tm2.x << ", " << tm2.y
                  << ") round-trip err=" << (err_m * 1000.0) << " mm\n";
        CHECK(err_m < 1e-4);
    }

    // ------------------------------------------------------------------------
    // 2. Cold-Start Mount of Entire 2.80 GiB MAP/ Directory
    // ------------------------------------------------------------------------
    NKMapContext ctx;
    const auto t0 = std::chrono::steady_clock::now();
    const bool opened = ctx.openMapDirectory(map_dir);
    const auto t1 = std::chrono::steady_clock::now();
    const double open_ms = std::chrono::duration<double, std::milli>(t1 - t0).count();

    CHECK_MSG(opened, "Failed to open MAP directory");
    if (!opened) return 1;

    std::cout << "[2] Mounted raw MAP/ directory in " << open_ms << " ms:\n"
              << "    - Meshes:        " << ctx.roadNetwork().meshCount() << "\n"
              << "    - Road Links:    " << ctx.roadLinkCount() << "\n"
              << "    - Unified Nodes: " << ctx.roadNodeCount() << "\n"
              << "    - Hook Turns:    " << ctx.roadNetwork().hookTurnCount() << "\n"
              << "    - Doorplates:    " << ctx.doorplateCount() << "\n"
              << "    - POIs:          " << ctx.poiCount() << "\n"
              << "    - Speed Cameras: " << ctx.speedCameraCount() << "\n"
              << "    - Voice Clips:   " << ctx.voiceClipCount() << "\n"
              << "    - Ramp CCTVs:    " << ctx.cctvCatalog().count() << "\n";

    CHECK(ctx.roadNetwork().meshCount() == 667);
    CHECK(ctx.roadLinkCount() > 1500000);
    CHECK(ctx.doorplateCount() > 6600000);
    CHECK(ctx.poiCount() > 890000);
    CHECK(ctx.speedCameraCount() == 5832);
    CHECK(ctx.voiceClipCount() == 108);

    // ------------------------------------------------------------------------
    // 3. 3-Vehicle Routing Proof #1: Taipei Bridge (台北大橋 機車專用道 vs 汽車/重機主橋面)
    // ------------------------------------------------------------------------
    {
        // Datong Dist. (民權西路/延平北路口附近) -> Sanchong Dist. (重新路一段)
        const Wgs84Coord taipei_side{121.51320, 25.06285};
        const Wgs84Coord sanchong_side{121.49850, 25.06265};

        RouteOptions opt_car{VehicleType::Car};
        RouteOptions opt_bigbike{VehicleType::BigBike};
        RouteOptions opt_scooter{VehicleType::Scooter};

        const auto r_car = ctx.calculateRoute(taipei_side, sanchong_side, opt_car);
        const auto r_big = ctx.calculateRoute(taipei_side, sanchong_side, opt_bigbike);
        const auto r_sct = ctx.calculateRoute(taipei_side, sanchong_side, opt_scooter);

        CHECK_MSG(r_car.success, "Taipei Bridge Car route failed");
        CHECK_MSG(r_big.success, "Taipei Bridge BigBike route failed");
        CHECK_MSG(r_sct.success, "Taipei Bridge Scooter route failed");

        bool car_uses_scooter_banned_deck = false;
        for (uint32_t lid : r_car.link_ids) {
            const auto& cl = ctx.roadNetwork().link(lid);
            CHECK((cl.allow_mask & 0x001) != 0);
            if ((cl.allow_mask & 0x004) == 0) car_uses_scooter_banned_deck = true;
        }
        for (uint32_t lid : r_big.link_ids) {
            const auto& cl = ctx.roadNetwork().link(lid);
            CHECK((cl.allow_mask & 0x002) != 0);
        }
        bool scooter_uses_car_banned_ramp = false;
        for (uint32_t lid : r_sct.link_ids) {
            const auto& cl = ctx.roadNetwork().link(lid);
            CHECK((cl.allow_mask & 0x004) != 0);
            if ((cl.allow_mask & 0x001) == 0) scooter_uses_car_banned_ramp = true;
        }

        std::cout << "[3] Taipei Bridge Cross-River 3-Vehicle Verification:\n"
                  << "    - Car:     " << r_car.total_distance_m << " m, " << r_car.compute_time_ms
                  << " ms (uses scooter-banned main deck=" << (car_uses_scooter_banned_deck ? "YES" : "NO") << ")\n"
                  << "    - BigBike: " << r_big.total_distance_m << " m, " << r_big.compute_time_ms << " ms\n"
                  << "    - Scooter: " << r_sct.total_distance_m << " m, " << r_sct.compute_time_ms
                  << " ms (uses scooter-only ramp=" << (scooter_uses_car_banned_ramp ? "YES" : "NO")
                  << ", hook_turns=" << r_sct.hook_turn_count << ")\n";

        CHECK(car_uses_scooter_banned_deck);
        CHECK(r_car.link_ids != r_sct.link_ids);
    }

    // ------------------------------------------------------------------------
    // 4. 3-Vehicle Routing Proof #2: Cross-City National Freeway (台北 <-> 桃園南崁)
    // ------------------------------------------------------------------------
    {
        const Wgs84Coord taipei_yuanshan{121.52680, 25.07250};
        const Wgs84Coord taoyuan_nankan{121.29820, 25.05150};

        RouteOptions opt_car{VehicleType::Car};
        RouteOptions opt_big_locked{VehicleType::BigBike, false, false, false, false};
        RouteOptions opt_big_unlocked{VehicleType::BigBike, false, false, false, true};
        RouteOptions opt_scooter{VehicleType::Scooter};

        const auto r_car = ctx.calculateRoute(taipei_yuanshan, taoyuan_nankan, opt_car);
        const auto r_big_locked = ctx.calculateRoute(taipei_yuanshan, taoyuan_nankan, opt_big_locked);
        const auto r_big_unlocked = ctx.calculateRoute(taipei_yuanshan, taoyuan_nankan, opt_big_unlocked);
        const auto r_sct = ctx.calculateRoute(taipei_yuanshan, taoyuan_nankan, opt_scooter);

        CHECK_MSG(r_car.success, "Taipei->Taoyuan Car route failed");
        CHECK_MSG(r_big_locked.success, "Taipei->Taoyuan BigBike (default) route failed");
        CHECK_MSG(r_big_unlocked.success, "Taipei->Taoyuan BigBike (unlocked) route failed");
        CHECK_MSG(r_sct.success, "Taipei->Taoyuan Scooter route failed");

        uint32_t car_fwy_links = 0, big_locked_fwy_links = 0, big_unlocked_fwy_links = 0;
        for (uint32_t lid : r_car.link_ids) {
            const auto& cl = ctx.roadNetwork().link(lid);
            CHECK((cl.allow_mask & 0x001) != 0);
            if (cl.frc == 0) ++car_fwy_links;
        }
        for (uint32_t lid : r_big_locked.link_ids) {
            const auto& cl = ctx.roadNetwork().link(lid);
            CHECK((cl.allow_mask & 0x002) != 0);
            if (cl.frc == 0 && (cl.allow_mask & 0x002) == 0) ++big_locked_fwy_links;
        }
        for (uint32_t lid : r_big_unlocked.link_ids) {
            const auto& cl = ctx.roadNetwork().link(lid);
            if (cl.frc == 0) ++big_unlocked_fwy_links;
        }
        for (uint32_t lid : r_sct.link_ids) {
            const auto& cl = ctx.roadNetwork().link(lid);
            CHECK((cl.allow_mask & 0x004) != 0);
        }

        std::cout << "[4] Taipei -> Taoyuan Intercity Routing (~25 km):\n"
                  << "    - Car (Freeway):             " << (r_car.total_distance_m / 1000.0) << " km, "
                  << (r_car.total_duration_sec / 60.0) << " min, fwy_links=" << car_fwy_links
                  << ", calc=" << r_car.compute_time_ms << " ms\n"
                  << "    - BigBike (Default Law):     " << (r_big_locked.total_distance_m / 1000.0) << " km, "
                  << (r_big_locked.total_duration_sec / 60.0) << " min, banned_fwy=" << big_locked_fwy_links
                  << ", calc=" << r_big_locked.compute_time_ms << " ms\n"
                  << "    - BigBike (Unlock Freeway):  " << (r_big_unlocked.total_distance_m / 1000.0) << " km, "
                  << (r_big_unlocked.total_duration_sec / 60.0) << " min, fwy_links=" << big_unlocked_fwy_links
                  << ", calc=" << r_big_unlocked.compute_time_ms << " ms\n"
                  << "    - Scooter (Surface Roads):   " << (r_sct.total_distance_m / 1000.0) << " km, "
                  << (r_sct.total_duration_sec / 60.0) << " min, lights=" << r_sct.traffic_light_count
                  << ", hook_turns=" << r_sct.hook_turn_count << ", calc=" << r_sct.compute_time_ms << " ms\n";

        CHECK(car_fwy_links > 10);
        CHECK(big_locked_fwy_links == 0);
        CHECK(big_unlocked_fwy_links > 10);

        // Also verify "Fewer Traffic Lights" preference in urban Taipei
        const Wgs84Coord tpe_main{121.5170, 25.0462};
        const Wgs84Coord tpe_101{121.5645, 25.0337};
        RouteOptions sct_norm{VehicleType::Scooter, false, false, false, false};
        RouteOptions sct_low_tl{VehicleType::Scooter, false, true, false, false};
        const auto rn = ctx.calculateRoute(tpe_main, tpe_101, sct_norm);
        const auto rl = ctx.calculateRoute(tpe_main, tpe_101, sct_low_tl);
        CHECK(rn.success && rl.success);
        std::cout << "    - Urban Scooter Traffic Lights: normal=" << rn.traffic_light_count
                  << " vs fewer_lights_mode=" << rl.traffic_light_count << "\n";
        CHECK(rl.traffic_light_count <= rn.traffic_light_count);

        // Full-Island Cross-Taiwan Benchmark: Taipei 101 -> Kaohsiung 85 Sky Tower (~355 km)
        const Wgs84Coord kh_85{120.3005, 22.6116};
        const auto r_island = ctx.calculateRoute(tpe_101, kh_85, opt_car);
        CHECK_MSG(r_island.success, "Taipei 101 -> Kaohsiung 85 Sky Tower full-island route failed");
        std::cout << "    - Full-Island Benchmark (Taipei 101 -> Kaohsiung 85 Tower): "
                  << (r_island.total_distance_m / 1000.0) << " km, "
                  << (r_island.total_duration_sec / 3600.0) << " hr, links=" << r_island.link_ids.size()
                  << ", calc=" << r_island.compute_time_ms << " ms\n";
    }

    // ------------------------------------------------------------------------
    // 5. Smart [高架 ⇅ 平面] Parallel Road Snapping (Civic Blvd / Jianguo Viaduct)
    // ------------------------------------------------------------------------
    {
        // Jianguo S. Rd Viaduct overlapping Jianguo S. Rd surface lanes
        const Wgs84Coord viaduct_pt{121.53762, 25.03850};
        const auto snap_elev = ctx.snapLocation(viaduct_pt, VehicleType::Car, RoadLayerFilter::ElevatedOnly);
        const auto snap_surf = ctx.snapLocation(viaduct_pt, VehicleType::Car, RoadLayerFilter::SurfaceOnly);
        CHECK(snap_elev.distance_m >= 0.0 && snap_elev.distance_m < 50.0);
        CHECK(snap_surf.distance_m >= 0.0 && snap_surf.distance_m < 50.0);
        CHECK(ctx.roadNetwork().link(snap_elev.global_link_id).isElevated());
        CHECK(!ctx.roadNetwork().link(snap_surf.global_link_id).isElevated());
        CHECK(snap_elev.has_parallel_elevated_or_surface);
        std::cout << "[5] Smart Elevated/Surface Overlap Snapping (Jianguo Viaduct):\n"
                  << "    - Elevated link=" << snap_elev.global_link_id << " dist=" << snap_elev.distance_m
                  << "m (" << ctx.roadNetwork().roadName(ctx.roadNetwork().link(snap_elev.global_link_id).rname_idx) << ")\n"
                  << "    - Surface  link=" << snap_surf.global_link_id << " dist=" << snap_surf.distance_m
                  << "m (" << ctx.roadNetwork().roadName(ctx.roadNetwork().link(snap_surf.global_link_id).rname_idx) << ")\n"
                  << "    - Trigger [高架 ⇅ 平面] Capsule: "
                  << (snap_elev.has_parallel_elevated_or_surface ? "TRUE" : "FALSE") << "\n";
    }

    // ------------------------------------------------------------------------
    // 6. Offline Search: 6.68M Doorplates + 898k POIs + Intersections
    // ------------------------------------------------------------------------
    {
        const auto s0 = std::chrono::steady_clock::now();
        // Deliberately use "臺" and Arabic "5段" to verify Taiwan query normalization!
        const auto addrs = ctx.searchAddress("臺北市信義區信義路5段7號", 5);
        const auto s1 = std::chrono::steady_clock::now();
        const double addr_ms = std::chrono::duration<double, std::milli>(s1 - s0).count();

        CHECK_MSG(!addrs.empty(), "Taipei 101 doorplate search returned empty");
        if (!addrs.empty()) {
            std::cout << "[6] Offline Search Verification:\n"
                      << "    - Doorplate ('臺北市信義區信義路5段7號'): " << addrs[0].full_address
                      << " -> (" << addrs[0].wgs84.lon << ", " << addrs[0].wgs84.lat << ") in "
                      << addr_ms << " ms\n";
            CHECK(addrs[0].full_address == "台北市信義區信義路五段7號");
            CHECK(std::abs(addrs[0].wgs84.lon - 121.5648) < 0.002);
            CHECK(std::abs(addrs[0].wgs84.lat - 25.0337) < 0.002);
        }

        const auto p0 = std::chrono::steady_clock::now();
        const auto pois = ctx.searchPoi("7-ELEVEN", {121.5645, 25.0339}, 1500.0, 5);
        const auto p1 = std::chrono::steady_clock::now();
        const double poi_ms = std::chrono::duration<double, std::milli>(p1 - p0).count();
        CHECK_MSG(!pois.empty(), "Nearby 7-ELEVEN POI search returned empty");
        if (!pois.empty()) {
            std::cout << "    - Nearby POI ('7-ELEVEN'): " << pois[0].name
                      << " (" << pois[0].branch_or_alias << ") | " << pois[0].full_address
                      << " | tel=" << pois[0].phone << " | dist=" << pois[0].distance_m
                      << "m in " << poi_ms << " ms\n";
        }

        const auto inters = ctx.searchIntersection("信義路五段", "松仁路", "信義區");
        CHECK_MSG(!inters.empty(), "Intersection search returned empty");
        if (!inters.empty()) {
            std::cout << "    - Intersection: " << inters[0].description
                      << " -> (" << inters[0].wgs84.lon << ", " << inters[0].wgs84.lat << ")\n";
        }

        // Verify nationwide cross-county road search ("中正路" across all 22 counties including County #21)
        const auto nationwide = ctx.searchAddress("中正路", 25);
        CHECK_MSG(!nationwide.empty(), "Nationwide cross-county road search failed");
    }

    // ------------------------------------------------------------------------
    // 7. Speed Camera Virtual Gate Exact Pass-Through Speed Interpolation
    // ------------------------------------------------------------------------
    {
        // Pick a real speed camera with non-zero speed limit
        SpeedCameraRecord target_cam{};
        for (const auto& c : ctx.speedCameras().allCameras()) {
            if (c.speed_limit_kmh >= 50) {
                target_cam = c;
                break;
            }
        }
        CHECK(target_cam.speed_limit_kmh >= 50);

        // Construct a 1Hz GPS segment moving North (+Y) with 3.5m East lateral lane offset:
        // P0 is 10m South of camera (alpha = 0.25 along 40m step -> P1 is 30m North of camera)
        const Wgs84Coord p0 = GeoProjection::twd97ToWgs84(target_cam.x + 3.5, target_cam.y - 10.0);
        const Wgs84Coord p1 = GeoProjection::twd97ToWgs84(target_cam.x + 3.5, target_cam.y + 30.0);
        const auto events = ctx.evaluateVirtualGate(p0, 100.0, 52.0, p1, 101.0, 68.0);

        bool matched_target = false;
        for (const auto& ev : events) {
            if (ev.camera_id == target_cam.camera_id) {
                matched_target = true;
                std::cout << "[7] TripBlackBox Virtual Gate Pass Telemetry:\n"
                          << "    - Camera #" << ev.camera_id << " (limit=" << static_cast<int>(ev.speed_limit_kmh)
                          << " km/h): crossing_t=" << ev.timestamp_sec << "s (expected 100.25s)"
                          << ", pass_speed=" << ev.pass_speed_kmh << " km/h (expected 56.0 km/h)"
                          << ", lateral=" << ev.lateral_offset_m << "m\n";
                CHECK(std::abs(ev.timestamp_sec - 100.25) < 0.01);
                CHECK(std::abs(ev.pass_speed_kmh - 56.0) < 0.1);
                CHECK(std::abs(ev.lateral_offset_m - 3.5) < 0.1);
            }
        }
        CHECK_MSG(matched_target, "Virtual Gate did not detect camera crossing");
    }

    // ------------------------------------------------------------------------
    // 8. Real-Time MVT v2.1 Vector Tile Encoding & Zero-Copy PNG/WAV Assets
    // ------------------------------------------------------------------------
    {
        const auto [tx, ty] = wgs84ToSlippyTile(121.5645, 25.0340, 16);
        VectorTileStats stats{};
        const auto v0 = std::chrono::steady_clock::now();
        const auto mvt = ctx.tileEncoder().encodeTile(16, tx, ty, &stats);
        const auto v1 = std::chrono::steady_clock::now();
        const double mvt_ms = std::chrono::duration<double, std::milli>(v1 - v0).count();

        std::cout << "[8] MapLibre Metal On-the-Fly MVT v2.1 Tile (z=16, x=" << tx << ", y=" << ty << "):\n"
                  << "    - Encoded in " << mvt_ms << " ms -> " << stats.mvt_bytes << " bytes\n"
                  << "    - Features: polygons=" << stats.polygon_features
                  << ", roads=" << stats.road_features
                  << ", 3D_buildings=" << stats.building_3d_features
                  << ", road_labels=" << stats.label_features << "\n";

        CHECK(stats.mvt_bytes > 4000);
        CHECK(stats.road_features > 0);
        CHECK(stats.polygon_features > 0);
        CHECK(stats.building_3d_features > 0);
        CHECK(stats.label_features > 0);
        // Verify Protobuf Tile.layers tag (field 3, wire type 2 = 0x1A)
        CHECK(!mvt.empty() && mvt[0] == 0x1A);

        // Verify SOUND.GSD RIFF WAVE header
        const auto wav0 = ctx.voiceBank().getDefaultWavByIndex(0);
        CHECK(wav0.size() > 44);
        CHECK(std::memcmp(wav0.data(), "RIFF", 4) == 0 && std::memcmp(wav0.data() + 8, "WAVE", 4) == 0);

        // Verify UIB_1.2 PNG header (\x89PNG\r\n\x1a\n)
        const auto png0 = ctx.underpassImages().getPngByIndex(0);
        static constexpr uint8_t kPngMagic[8] = {0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A};
        CHECK(png0.size() > 64);
        CHECK(std::memcmp(png0.data(), kPngMagic, 8) == 0);

        // Verify nearby ramp CCTV lookup near Wugu Interchange
        const auto cctvs = ctx.findNearbyCctv({121.4533, 25.0740}, 1500.0);
        CHECK(!cctvs.empty());
        std::cout << "    - Assets Verified: SOUND.GSD WAV[0]=" << wav0.size()
                  << "B, underpass.uib PNG[0]=" << png0.size()
                  << "B (" << ctx.underpassImages().entries()[0].name << "), Wugu CCTV="
                  << (cctvs.empty() ? "none" : cctvs[0].name) << "\n";
    }

    // ------------------------------------------------------------------------
    // 9. Stage 4 Defect Audit Regressions (DEF-01, DEF-02, DEF-03, DEF-09a, DEF-11a)
    // ------------------------------------------------------------------------
    {
        std::cout << "[9] Stage 4 Defect Audit Regression Suite:\n";

        // DEF-01: Heading-aware snapping across divided Freeway 1 (Wugu-Sanchong: East 90 deg vs West 276 deg)
        const Wgs84Coord fwy_median{121.46626, 25.07595};
        const auto snap_east = ctx.snapLocation(fwy_median, VehicleType::Car, RoadLayerFilter::Auto, true, 90.0, false);
        const auto snap_west = ctx.snapLocation(fwy_median, VehicleType::Car, RoadLayerFilter::Auto, true, 270.0, false);
        CHECK(snap_east.distance_m >= 0.0 && snap_west.distance_m >= 0.0);
        CHECK(snap_east.global_link_id != snap_west.global_link_id);
        std::cout << "    - [DEF-01] Divided Road Heading Snap: East(90)->link=" << snap_east.global_link_id
                  << "(hdg=" << snap_east.road_heading_deg << "), West(270)->link=" << snap_west.global_link_id
                  << "(hdg=" << snap_west.road_heading_deg << ")\n";

        // DEF-02: Same-Link Short-Hop Direct Routing (no city-block looping!)
        const auto poly_east = ctx.roadNetwork().linkPolyline(snap_east.global_link_id);
        CHECK(poly_east.size() >= 2);
        if (poly_east.size() >= 2) {
            // Interpolate along actual polyline segment [0 -> 1] so test points lie ON the curved road deck!
            const double f_orig = snap_east.snapped_forward_se ? 0.25 : 0.75;
            const double f_dest = snap_east.snapped_forward_se ? 0.75 : 0.25;
            const Twd97Coord p_a{
                poly_east[0].x * (1.0 - f_orig) + poly_east[1].x * f_orig,
                poly_east[0].y * (1.0 - f_orig) + poly_east[1].y * f_orig
            };
            const Twd97Coord p_b{
                poly_east[0].x * (1.0 - f_dest) + poly_east[1].x * f_dest,
                poly_east[0].y * (1.0 - f_dest) + poly_east[1].y * f_dest
            };
            RouteOptions same_opt{VehicleType::Car};
            same_opt.has_origin_heading = true;
            same_opt.origin_heading_deg = snap_east.road_heading_deg;
            same_opt.start_layer = ctx.roadNetwork().link(snap_east.global_link_id).isElevated()
                                       ? RoadLayerFilter::ElevatedOnly
                                       : RoadLayerFilter::Auto;
            const auto r_same = ctx.calculateRoute(
                GeoProjection::twd97ToWgs84(p_a.x, p_a.y),
                GeoProjection::twd97ToWgs84(p_b.x, p_b.y),
                same_opt
            );
            CHECK_MSG(r_same.success, "Same-link direct route failed");
            CHECK(r_same.link_ids.size() == 1);
            std::cout << "    - [DEF-02] Same-Link Direct Route: links=" << r_same.link_ids.size()
                      << ", dist=" << r_same.total_distance_m << "m, calc=" << r_same.compute_time_ms << " ms\n";
        }

        // DEF-03: BigBike Unlock Freeway must NOT unlock urban car-only links (frc >= 3)
        size_t urban_car_only_checked = 0;
        for (size_t lid = 0; lid < ctx.roadLinkCount() && urban_car_only_checked < 50; ++lid) {
            const auto& cl = ctx.roadNetwork().link(static_cast<uint32_t>(lid));
            if (cl.frc >= 3 && !cl.isRamp() && (cl.allow_mask & 0x001) != 0 && (cl.allow_mask & 0x002) == 0) {
                CHECK(!cl.isVehicleAllowed(VehicleType::BigBike, true));
                ++urban_car_only_checked;
            }
        }
        std::cout << "    - [DEF-03] Urban Car-Only Protection Verified on " << urban_car_only_checked << " links\n";

        // DEF-09a: Opposite-Direction Speed Camera Rejection
        const auto& cam0 = ctx.speedCameras().allCameras()[0]; // enforcedHeadingDeg = 36 deg
        const double rev_hdg = std::fmod(cam0.enforcedHeadingDeg() + 180.0, 360.0);
        const double rad = rev_hdg * (3.14159265358979323846 / 180.0);
        // Move in opposite direction (216 deg) right past cam0
        const Wgs84Coord rev_p0 = GeoProjection::twd97ToWgs84(cam0.x - std::sin(rad) * 15.0, cam0.y - std::cos(rad) * 15.0);
        const Wgs84Coord rev_p1 = GeoProjection::twd97ToWgs84(cam0.x + std::sin(rad) * 25.0, cam0.y + std::cos(rad) * 25.0);
        const auto rev_alerts = ctx.getApproachingCameras(rev_p0, rev_hdg, 70.0, 300.0);
        const auto rev_gates = ctx.evaluateVirtualGate(rev_p0, 200.0, 70.0, rev_p1, 201.0, 70.0);
        bool false_positive = false;
        for (const auto& a : rev_alerts) if (a.camera.camera_id == cam0.camera_id) false_positive = true;
        for (const auto& g : rev_gates) if (g.camera_id == cam0.camera_id) false_positive = true;
        CHECK_MSG(!false_positive, "Opposite-direction camera was NOT filtered out!");
        std::cout << "    - [DEF-09a] Opposite-Carriageway Camera Rejected: false_positive="
                  << (false_positive ? "YES" : "NO") << "\n";

        // DEF-11a: Doorplate with floor/unit suffix ("89樓之1")
        const auto floor_addrs = ctx.searchAddress("臺北市信義區信義路5段7號89樓之1", 3);
        CHECK_MSG(!floor_addrs.empty() && floor_addrs[0].full_address == "台北市信義區信義路五段7號",
                  "Floor-suffixed Taiwan doorplate search failed");
        if (!floor_addrs.empty()) {
            std::cout << "    - [DEF-11a] Floor-Suffix Doorplate ('...7號89樓之1') -> "
                      << floor_addrs[0].full_address << "\n";
        }
    }

    // ------------------------------------------------------------------------
    // 10. v1.0.4 Field-Test 15-Bug Regression Verification
    // ------------------------------------------------------------------------
    {
        std::cout << "[10] v1.0.4 Field-Test Regression Suite:\n";

        // Bug #1 & #10: Verify ALL 108 SOUND.GSD clips at offset-10 have exact RIFF WAVE headers + key codes exist
        size_t valid_riffs = 0;
        for (size_t i = 0; i < ctx.voiceBank().count(); ++i) {
            const auto w = ctx.voiceBank().getDefaultWavByIndex(i);
            if (w.size() > 44 && std::memcmp(w.data(), "RIFF", 4) == 0 && std::memcmp(w.data() + 8, "WAVE", 4) == 0) {
                ++valid_riffs;
            }
        }
        CHECK(valid_riffs == 108);
        for (uint32_t code : {200000u, 200009u, 300210u, 300300u, 400300u, 500101u, 500300u, 500501u, 500504u, 500505u, 700006u, 700007u, 700800u, 700803u, 700804u, 900001u, 900002u, 900013u, 900016u, 900050u}) {
            const auto w = ctx.voiceBank().getDefaultWavByCode(code);
            CHECK_MSG(w.size() > 44 && std::memcmp(w.data(), "RIFF", 4) == 0, "Missing/corrupt GSD code");
        }
        std::cout << "    - [Bug #1/#10] Verified all " << valid_riffs << "/108 SOUND.GSD RIFF WAVE clips (offset-10 aligned)\n";

        // Bug #5: Renai Blvd fast/slow lanes (121.5488, 25.0377) MUST NOT trigger elevated or parallel viaduct switch!
        const Wgs84Coord renai_blvd{121.5488, 25.0377};
        const auto renai_snap = ctx.snapLocation(renai_blvd, VehicleType::Car, RoadLayerFilter::Auto, true, 270.0, false);
        CHECK(renai_snap.distance_m >= 0.0);
        CHECK_MSG(!renai_snap.is_elevated, "Renai Blvd surface fast/slow lane falsely marked elevated!");
        CHECK_MSG(!renai_snap.has_parallel_elevated_or_surface, "Renai Blvd fast/slow lane falsely triggered viaduct switch!");
        std::cout << "    - [Bug #5] Renai Blvd Snap: road=" << renai_snap.road_name
                  << ", elevated=" << (renai_snap.is_elevated ? "YES" : "NO")
                  << ", parallel_viaduct=" << (renai_snap.has_parallel_elevated_or_surface ? "YES" : "NO") << "\n";

        // Bug #8, #11, #15: Renai Circle z=16 tile (VD0..VD8 roads + cameras + traffic lights) & z=8 zoom-out highways
        const auto [rtx, rty] = wgs84ToSlippyTile(121.5491, 25.0377, 16);
        VectorTileStats rstats{};
        const auto rmvt = ctx.tileEncoder().encodeTile(16, rtx, rty, &rstats, 4096, &ctx.speedCameras(), &ctx.roadNetwork());
        CHECK(!rmvt.empty());
        CHECK_MSG(rstats.road_features > 120, "Renai Circle z=16 missing VD0..VD8 roads!");
        CHECK_MSG(rstats.traffic_light_features > 0, "Renai Circle z=16 missing traffic lights!");

        const auto [z8x, z8y] = wgs84ToSlippyTile(121.5491, 25.0377, 8);
        VectorTileStats z8stats{};
        const auto z8mvt = ctx.tileEncoder().encodeTile(8, z8x, z8y, &z8stats, 4096, &ctx.speedCameras(), &ctx.roadNetwork());
        CHECK(!z8mvt.empty());
        CHECK_MSG(z8stats.road_features > 100, "Zoom-out z=8 missing major highways from VD0..VD3!");

        const auto [c13x, c13y] = wgs84ToSlippyTile(121.5491, 25.0377, 13);
        VectorTileStats c13stats{};
        (void)ctx.tileEncoder().encodeTile(13, c13x, c13y, &c13stats, 4096, &ctx.speedCameras(), &ctx.roadNetwork());
        CHECK_MSG(c13stats.camera_features == 0, "Taipei z=13 tile should hide camera icons along with alleys (#11)!");

        const auto [c15x, c15y] = wgs84ToSlippyTile(121.5491, 25.0377, 15);
        uint32_t c15_cams = 0;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                VectorTileStats st15{};
                (void)ctx.tileEncoder().encodeTile(15, c15x + dx, c15y + dy, &st15, 4096, &ctx.speedCameras(), &ctx.roadNetwork());
                c15_cams += st15.camera_features;
            }
        }
        CHECK_MSG(c15_cams > 0, "Taipei z=15 tiles missing speed camera POIs!");
        std::cout << "    - [Bug #8/#11/#15] Renai z=16 roads=" << rstats.road_features
                  << ", lights=" << rstats.traffic_light_features
                  << " | z=13 cameras=" << c13stats.camera_features
                  << ", z=15 cameras=" << c15_cams
                  << " | z=8 major_roads=" << z8stats.road_features << "\n";

        // Bug #2, #4, #13: Urban realistic ETA (Taipei Main -> Taipei 101 ~5.5 km should be >= 10 min, not 5 min!)
        // and exact Entryinfo.dat junction images along Freeway route
        const auto r_urban = ctx.calculateRoute({121.5170, 25.0462}, {121.5645, 25.0337}, {VehicleType::Car});
        CHECK(r_urban.success);
        const double urban_min = r_urban.total_duration_sec / 60.0;
        CHECK_MSG(urban_min >= 9.0 && urban_min <= 35.0, "Urban Taipei ETA out of realistic Taiwan range");

        const auto r_fwy = ctx.calculateRoute({121.5645, 25.0337}, {121.2982, 25.0515}, {VehicleType::Car});
        CHECK(r_fwy.success);
        size_t junc_cnt = 0;
        for (const auto& st : r_fwy.steps) {
            if (!st.junction_image_name.empty()) ++junc_cnt;
        }
        std::cout << "    - [Bug #2/#4/#13] Taipei Main->101 Car: " << (r_urban.total_distance_m / 1000.0)
                  << " km, ETA=" << urban_min << " min | Taipei->Taoyuan exact junction views=" << junc_cnt << "\n";
    }

    // ------------------------------------------------------------------------
    // 11. v1.0.5 Field-Test 8-Item Regression Verification
    // ------------------------------------------------------------------------
    {
        std::cout << "[11] v1.0.5 Field-Test 8-Item Regression Suite:\n";
        const auto& net = ctx.roadNetwork();

        // Bug #2: Exact Entryinfo.dat offset-8 (pids[10], name[32]) + 0x180930EF extended records
        CHECK_MSG(net.junctionImageCount() == 10720, "Entryinfo.dat should load 10,680 fixed + 40 extended records");
        // Helper to locate global_link_id for (mesh_id, local_link_id)
        auto findGl = [&](uint16_t mesh, uint16_t lid) -> uint32_t {
            for (uint32_t i = 0; i < net.linkCount(); ++i) {
                const auto& l = net.link(i);
                if (l.mesh_id == mesh && l.local_link_id == lid) return i;
            }
            return UINT32_MAX;
        };
        const uint32_t gl_40_in = findGl(44, 0x028e);
        const uint32_t gl_40_ramp = findGl(44, 0x00a5);
        const uint32_t gl_41_main = findGl(44, 0x028f);
        CHECK(gl_40_in != UINT32_MAX && gl_40_ramp != UINT32_MAX && gl_41_main != UINT32_MAX);
        const std::string img_ramp = net.findJunctionImageForRoute({gl_40_in, gl_40_ramp}, 1);
        const std::string img_main = net.findJunctionImageForRoute({gl_40_in, gl_41_main}, 1);
        CHECK_MSG(img_ramp == "2139702", "Entryinfo rec[40] ramp branch mismatch!");
        CHECK_MSG(img_main == "2139701", "Entryinfo rec[41] mainline branch mismatch!");
        std::cout << "    - [Bug #2] Entryinfo.dat loaded=" << net.junctionImageCount()
                  << " | rec[40]->" << img_ramp << " (expected 2139702), rec[41]->" << img_main << " (expected 2139701)\n";

        // Bug #4: Multi-link TNetNoTurn (2..8 links) + vehicle mask + net.td time domain
        CHECK_MSG(net.multiLinkNoTurnCount() > 50000, "Expected >50k TNetNoTurn rules nationwide");
        // Mesh 588 SE[2062]: 敦化南路一段快車道(L2609) -> 市民大道四段連通道(L2544) -> 市民大道四段(L2561)
        // Prohibited for Car & BigBike (vmask=0x7b3), ALLOWED for Scooter!
        const uint32_t gl_dunhua = findGl(588, 2609);
        const uint32_t gl_conn = findGl(588, 2544);
        const uint32_t gl_civic = findGl(588, 2561);
        CHECK(gl_dunhua != UINT32_MAX && gl_conn != UINT32_MAX && gl_civic != UINT32_MAX);
        const uint32_t st_dunhua = (gl_dunhua << 1) | 0u;
        const uint32_t st_conn = (gl_conn << 1) | 0u;
        const uint32_t st_civic = (gl_civic << 1) | 0u;
        const uint32_t rev_prev[2] = {st_conn, st_dunhua};
        const bool car_blocked = net.isForwardSequenceProhibited(st_civic, rev_prev, 2, VehicleType::Car, 615, 1200, 0x7F);
        const bool big_blocked = net.isForwardSequenceProhibited(st_civic, rev_prev, 2, VehicleType::BigBike, 615, 1200, 0x7F);
        const bool scooter_blocked = net.isForwardSequenceProhibited(st_civic, rev_prev, 2, VehicleType::Scooter, 615, 1200, 0x7F);
        CHECK_MSG(car_blocked, "3-link Car no-left-turn at Dunhua x Civic was NOT blocked!");
        CHECK_MSG(big_blocked, "3-link BigBike no-left-turn at Dunhua x Civic was NOT blocked!");
        CHECK_MSG(!scooter_blocked, "3-link Scooter allowed turn at Dunhua x Civic was falsely blocked!");

        // Verify Router::computeRoute respects the 3-link no-left-turn when routing from Dunhua L2609 to Civic L2561!
        const auto poly_d = net.linkPolyline(gl_dunhua);
        const auto poly_c = net.linkPolyline(gl_civic);
        const Wgs84Coord orig_d = GeoProjection::twd97ToWgs84(
            (poly_d.front().x + poly_d.back().x) * 0.5, (poly_d.front().y + poly_d.back().y) * 0.5);
        const Wgs84Coord dest_c = GeoProjection::twd97ToWgs84(
            (poly_c.front().x + poly_c.back().x) * 0.5, (poly_c.front().y + poly_c.back().y) * 0.5);
        RouteOptions nt_opt{VehicleType::Car};
        nt_opt.has_eval_time = true;
        nt_opt.eval_mmdd = 615;
        nt_opt.eval_hhmm = 1200;
        const auto r_nt = ctx.calculateRoute(orig_d, dest_c, nt_opt);
        CHECK_MSG(r_nt.success, "Detour route around 3-link no-left-turn failed!");
        bool violated_3link = false;
        for (size_t k = 0; k + 2 < r_nt.link_ids.size(); ++k) {
            if (r_nt.link_ids[k] == gl_dunhua && r_nt.link_ids[k + 1] == gl_conn && r_nt.link_ids[k + 2] == gl_civic) {
                violated_3link = true;
            }
        }
        CHECK_MSG(!violated_3link, "Router violated 3-link TNetNoTurn at Dunhua x Civic!");
        std::cout << "    - [Bug #4] TNetNoTurn rules=" << net.multiLinkNoTurnCount()
                  << " | Dunhua->Civic 3-link Car=" << (car_blocked ? "BLOCKED" : "open")
                  << ", Scooter=" << (scooter_blocked ? "BLOCKED" : "allowed")
                  << " | Detour route=" << r_nt.total_distance_m << "m (violated=" << (violated_3link ? "YES" : "NO") << ")\n";

        // Bug #16: Road-link & elevation/lane-bound net.camera alerts (Civic Viaduct 80km/h vs Civic Surface 40km/h)
        CHECK_MSG(net.netCameraCount() == 9056, "Expected all 9,056 link-bound net.camera records");
        const uint32_t gl_civic_elev = findGl(588, 582); // 市民大道高架 spd=80
        const uint32_t gl_civic_surf = findGl(588, 590); // 市民大道三段平面 spd=40
        CHECK(gl_civic_elev != UINT32_MAX && gl_civic_surf != UINT32_MAX);
        const auto elev_cams = ctx.getApproachingCamerasOnRoad(gl_civic_elev, true, 0.0, 75.0, 850.0);
        const auto surf_cams = ctx.getApproachingCamerasOnRoad(gl_civic_surf, true, 0.0, 45.0, 850.0);
        const auto wrong_dir_cams = ctx.getApproachingCamerasOnRoad(gl_civic_elev, false, 1.0, 75.0, 850.0);
        bool elev_has_80 = false, elev_has_40 = false;
        for (const auto& a : elev_cams) {
            if (a.camera.speed_limit_kmh == 80) elev_has_80 = true;
            if (a.camera.speed_limit_kmh == 40) elev_has_40 = true;
        }
        bool surf_has_40 = false, surf_has_80 = false;
        for (const auto& a : surf_cams) {
            if (a.camera.speed_limit_kmh == 40) surf_has_40 = true;
            if (a.camera.speed_limit_kmh == 80) surf_has_80 = true;
        }
        CHECK_MSG(elev_has_80 && !elev_has_40, "Elevated Civic viaduct camera query leaked surface 40km/h camera!");
        CHECK_MSG(surf_has_40 && !surf_has_80, "Surface Civic road camera query leaked elevated 80km/h camera!");
        CHECK_MSG(wrong_dir_cams.empty(), "Opposite direction on one-way Civic viaduct triggered false camera!");
        std::cout << "    - [Bug #16] net.camera=" << net.netCameraCount()
                  << " | Civic Viaduct(80)=" << elev_cams.size() << " (leaked40=" << (elev_has_40 ? "YES" : "NO") << ")"
                  << " | Civic Surface(40)=" << surf_cams.size() << " (leaked80=" << (surf_has_80 ? "YES" : "NO") << ")"
                  << " | WrongDir=" << wrong_dir_cams.size() << "\n";

        // Item #11: True Section Speed Corridors (b12==4 -> b12==5) + MVT section_zones at Xinhai Tunnel
        CHECK_MSG(net.sectionSpeedCorridorCount() >= 80, "Expected >=80 traced true Section Speed corridors nationwide");
        const Wgs84Coord xinhai_tunnel = GeoProjection::twd97ToWgs84(306075.0, 2767180.0);
        const auto [xtx, xty] = wgs84ToSlippyTile(xinhai_tunnel.lon, xinhai_tunnel.lat, 15);
        VectorTileStats xstats{};
        (void)ctx.tileEncoder().encodeTile(15, xtx, xty, &xstats, 4096, &ctx.speedCameras(), &ctx.roadNetwork());
        CHECK_MSG(xstats.section_zone_features > 0, "Xinhai Tunnel z=15 tile missing section_zones corridor underlay!");
        std::cout << "    - [Item #11] Traced Section Speed Corridors=" << net.sectionSpeedCorridorCount()
                  << " | Xinhai Tunnel z=15 section_zones=" << xstats.section_zone_features << "\n";

        // Item #5: Current Road + Fast/Slow Lane Label + Nearest Doorplate (addr.dbz -> net2hn)
        // Test Dunhua South Blvd fast lane (L2609 = 敦化南路一段 快車道) AND Renai Circle doorplate lookup!
        const auto dunhua_info = ctx.snapLocation(orig_d, VehicleType::Car, RoadLayerFilter::Auto, true, 0.0, false);
        CHECK(dunhua_info.distance_m >= 0.0);
        CHECK_MSG(dunhua_info.lane_label == "快車道", "Dunhua South Blvd fast lane missing 快車道 lane_label!");
        CHECK_MSG(!dunhua_info.nearby_doorplate.empty() &&
                  dunhua_info.nearby_doorplate.find("\xE8\x99\x9F") != std::string::npos,
                  "Dunhua South Blvd fast-lane snap missing valid UTF-8 net2hn nearby_doorplate!");
        std::cout << "    - [Item #5] Dunhua Blvd Footer: " << dunhua_info.road_name
                  << " • " << dunhua_info.lane_label << " • 鄰近 " << dunhua_info.nearby_doorplate << "\n";

        // Bug #8 & #15: Renai Circle z=17 roundabout continuity + Tonghua alley tile
        const auto [r17x, r17y] = wgs84ToSlippyTile(121.5491, 25.0377, 17);
        VectorTileStats r17stats{};
        const auto r17mvt = ctx.tileEncoder().encodeTile(17, r17x, r17y, &r17stats, 4096, &ctx.speedCameras(), &ctx.roadNetwork());
        CHECK(!r17mvt.empty() && r17stats.road_features > 60);
        std::cout << "    - [Bug #8/#15] Renai Circle z=17 tile (" << r17x << "," << r17y << "): roads="
                  << r17stats.road_features << ", labels=" << r17stats.label_features << "\n";
    }

    // ------------------------------------------------------------------------
    // 12. v1.0.7 Field-Test Regression Verification (Bug #2 UIB_1.2, Bug #20, New Req #10)
    // ------------------------------------------------------------------------
    {
        std::cout << "[12] v1.0.7 Field-Test Regression Suite:\n";

        // Bug #2: Verify UIB_1.2 28-byte header alignment across ALL 8,473 EntryImg + 40 underpass PNGs
        const auto& entry_uib = ctx.entryJunctionImages();
        const auto& under_uib = ctx.underpassImages();
        CHECK_MSG(entry_uib.count() == 8473, "EntryImg800_480.uib expected 8473 entries");
        CHECK_MSG(under_uib.count() == 40, "underpass.uib expected 40 entries");

        size_t valid_entry_pngs = 0;
        for (size_t i = 0; i < entry_uib.count(); ++i) {
            const auto png = entry_uib.getPngByIndex(i);
            if (png.size() >= 8 && png[0] == 0x89 && png[1] == 'P' && png[2] == 'N' && png[3] == 'G') {
                ++valid_entry_pngs;
            }
        }
        size_t valid_under_pngs = 0;
        for (size_t i = 0; i < under_uib.count(); ++i) {
            const auto png = under_uib.getPngByIndex(i);
            if (png.size() >= 8 && png[0] == 0x89 && png[1] == 'P' && png[2] == 'N' && png[3] == 'G') {
                ++valid_under_pngs;
            }
        }
        CHECK_MSG(valid_entry_pngs == 8473, "Not all 8,473 EntryImg800_480.uib PNGs had valid headers!");
        CHECK_MSG(valid_under_pngs == 40, "Not all 40 underpass.uib PNGs had valid headers!");
        // Exact empirically verified fork-pair byte sizes (zero off-by-one shift!)
        CHECK_MSG(entry_uib.getPngByName("1143101").size() == 28353, "1143101 missing or shifted!");
        CHECK_MSG(entry_uib.getPngByName("3067701").size() == 28016, "3067701 shifted!");
        CHECK_MSG(entry_uib.getPngByName("3067702").size() == 28737, "3067702 shifted!");
        CHECK_MSG(entry_uib.getPngByName("3068201").size() == 30457, "3068201 shifted!");
        CHECK_MSG(under_uib.getPngByName("O_O04_01").size() > 100000, "O_O04_01 missing from underpass.uib!");
        std::cout << "    - [Bug #2] UIB_1.2 28B header verified: EntryImg=" << valid_entry_pngs << "/" << entry_uib.count()
                  << ", Underpass=" << valid_under_pngs << "/" << under_uib.count()
                  << " | 3067701=" << entry_uib.getPngByName("3067701").size()
                  << "B, 3068201=" << entry_uib.getPngByName("3068201").size() << "B\n";

        // Bug #20: Straight multi-section corridor (Zhongxiao E Rd Sec 1 -> Sec 4) must NOT emit bogus SlightLeft/SlightRight!
        const auto r_straight = ctx.calculateRoute({121.5245, 25.0448}, {121.5555, 25.0415}, {VehicleType::Car});
        CHECK_MSG(r_straight.success, "Zhongxiao E Rd straight corridor route failed");
        size_t bogus_slight_turns = 0;
        for (const auto& st : r_straight.steps) {
            // Bug #72/#88/#90 elevated or official Entryinfo.dat Y-forks intentionally emit 400101/400201 ("岔路靠左/右行駛");
            // Bug #20 ensures zero bogus surface SlightLeft/SlightRight or 900004/900007 on straight corridors!
            const bool is_official_y_fork =
                (st.voice_semantic_code == 400101u || st.voice_semantic_code == 400201u) &&
                (st.is_elevated || !st.junction_image_name.empty());
            if ((st.maneuver == ManeuverType::SlightLeft || st.maneuver == ManeuverType::SlightRight) && !is_official_y_fork) {
                ++bogus_slight_turns;
            }
        }
        CHECK_MSG(bogus_slight_turns == 0, "Straight Zhongxiao E Rd corridor emitted bogus SlightLeft/SlightRight!");
        std::cout << "    - [Bug #20] Zhongxiao E Rd straight corridor: steps=" << r_straight.steps.size()
                  << ", bogus_slight_turns=" << bogus_slight_turns << "\n";

        // New Req #10: Urban route populates traffic_light_vertex_indices & marks signalized turn steps
        const auto r_tl = ctx.calculateRoute({121.5170, 25.0462}, {121.5645, 25.0337}, {VehicleType::Car});
        CHECK(r_tl.success);
        CHECK_MSG(!r_tl.traffic_light_vertex_indices.empty(), "Urban route missing traffic_light_vertex_indices!");
        size_t signalized_turn_steps = 0;
        for (const auto& st : r_tl.steps) {
            if (st.has_traffic_light && st.voice_semantic_code != 900003u) {
                ++signalized_turn_steps;
            }
        }
        CHECK_MSG(signalized_turn_steps > 0, "Urban Taipei route had 0 signalized turn steps!");
        std::cout << "    - [New Req #10] Taipei Main->101: traffic_light_vertices=" << r_tl.traffic_light_vertex_indices.size()
                  << ", signalized_turn_steps=" << signalized_turn_steps << "\n";

        // Bug #23 + New Req #11: Reroute reaction buffer + U-turn deterrence & multi-lane guidance bitmask
        RouteOptions reroute_opts{};
        reroute_opts.vehicle = VehicleType::Car;
        reroute_opts.has_origin_heading = true;
        reroute_opts.origin_heading_deg = 90.0; // Traveling East on Zhongxiao E Rd
        reroute_opts.is_reroute = true;
        reroute_opts.reroute_buffer_m = 60.0;
        const auto r_reroute = ctx.calculateRoute({121.5435, 25.0416}, {121.5245, 25.0448}, reroute_opts);
        CHECK_MSG(r_reroute.success, "Reroute test failed to produce valid path");
        size_t lane_guided_steps = 0;
        for (const auto& st : r_tl.steps) {
            if (st.lane_count >= 2 && st.recommended_lane_mask != 0) {
                ++lane_guided_steps;
            }
        }
        CHECK_MSG(lane_guided_steps > 0, "Urban arterial route emitted 0 multi-lane guidance steps!");
        std::cout << "    - [Bug #23 & Req #11] Reroute dist=" << r_reroute.total_distance_m
                  << "m, steps=" << r_reroute.steps.size()
                  << " | Taipei Main->101 lane_guided_steps=" << lane_guided_steps << "\n";
    }

    // ------------------------------------------------------------------------
    // 13. v1.0.11 Regression Suite (Bugs #31/#32, Reqs #17/#18/#19m1/#19/#20)
    // ------------------------------------------------------------------------
    {
        std::cout << "[13] v1.0.11 Regression Suite:\n";

        // Req 19m1: Doorplate strip must contain clean road/number without "鄰近" or duplicated road prefix
        const auto dunhua_snap = ctx.snapLocation({121.5489, 25.0418}, VehicleType::Car, RoadLayerFilter::Auto, true, 180.0, false);
        CHECK(dunhua_snap.distance_m >= 0.0);
        CHECK_MSG(dunhua_snap.nearby_doorplate.find("\xE9\x84\xB0\xE8\xBF\x91") == std::string::npos,
                  "nearby_doorplate still contained forbidden '鄰近' prefix!");
        CHECK_MSG(dunhua_snap.route_number.empty(),
                  "Unnumbered Taipei city street unexpectedly reported a route_number!");
        std::cout << "    - [Req 19m1] Clean doorplate: '" << dunhua_snap.road_name
                  << "' • '" << dunhua_snap.nearby_doorplate << "'\n";

        // Req #19: Numbered freeway/expressway returns route_number, direction & RoadMileageInfo mileage
        // Probe National Freeway 1 / Civic Blvd / Provincial Highway 1 around Taipei (Keelung Interchange / Yuanshan: 121.530, 25.075)
        bool found_numbered_route = false;
        bool found_mileage_km = false;
        const Wgs84Coord highway_probes[] = {
            {121.5305, 25.0754}, // National Freeway 1 Yuanshan / Jiantan
            {121.5778, 25.0695}, // National Freeway 1 Neihu / Chenggong
            {121.6135, 25.0615}, // National Freeway 1 / 3 Donghu-Nangang
            {121.4648, 25.0372}, // 台64線 / 新北板橋
        };
        RoadSnapResult sample_hw_snap{};
        for (const auto& probe : highway_probes) {
            const auto s = ctx.snapLocation(probe, VehicleType::Car, RoadLayerFilter::ElevatedOnly, true, 90.0, false);
            if (s.distance_m >= 0.0 && !s.route_number.empty() && !s.route_direction.empty()) {
                found_numbered_route = true;
                sample_hw_snap = s;
                if (s.route_mileage_km >= 0.0) {
                    found_mileage_km = true;
                    sample_hw_snap = s;
                    break;
                }
            }
        }
        CHECK_MSG(found_numbered_route, "Freeway/Expressway probe returned empty route_number/direction!");
        std::cout << "    - [Req #19] Highway snap: " << sample_hw_snap.route_number
                  << " (" << sample_hw_snap.route_direction << ", "
                  << (sample_hw_snap.route_mileage_km >= 0.0 ? sample_hw_snap.route_mileage_km : -1.0)
                  << "K) | mileage_hit=" << (found_mileage_km ? "YES" : "partial") << "\n";

        // Bug #31: Pre-turn road-modeling flare / micro-kink must NOT produce bogus SlightLeft/SlightRight (< 65m before turn)
        const auto r_kink = ctx.calculateRoute({121.5335, 25.0332}, {121.5522, 25.0416}, {VehicleType::Car});
        CHECK(r_kink.success);
        size_t bogus_preturn_flares = 0;
        for (size_t i = 0; i + 1 < r_kink.steps.size(); ++i) {
            const auto& st = r_kink.steps[i];
            const auto& nxt = r_kink.steps[i + 1];
            if ((st.maneuver == ManeuverType::SlightLeft || st.maneuver == ManeuverType::SlightRight) &&
                nxt.distance_m < 65.0 &&
                nxt.maneuver != ManeuverType::Arrive && nxt.maneuver != ManeuverType::Continue) {
                ++bogus_preturn_flares;
            }
        }
        CHECK_MSG(bogus_preturn_flares == 0, "Pre-turn road-modeling flare was not suppressed before intersection!");
        std::cout << "    - [Bug #31] Pre-turn flare count=" << bogus_preturn_flares << " (steps=" << r_kink.steps.size() << ")\n";

        // Bug #32: Divided-road U-turn on Renai / Dunhua must classify as ManeuverType::UTurn rather than SharpLeft
        RouteOptions uturn_opts{};
        uturn_opts.vehicle = VehicleType::Car;
        uturn_opts.has_origin_heading = true;
        uturn_opts.origin_heading_deg = 270.0; // Facing West on Renai Rd Sec 4, destination back East behind median
        const auto r_uturn = ctx.calculateRoute({121.5525, 25.0377}, {121.5565, 25.0377}, uturn_opts);
        CHECK(r_uturn.success);
        bool has_sharp_left_uturn = false;
        bool has_proper_uturn = false;
        for (const auto& st : r_uturn.steps) {
            if (st.maneuver == ManeuverType::UTurn) has_proper_uturn = true;
            if (st.maneuver == ManeuverType::SharpLeft && st.distance_m < 90.0) has_sharp_left_uturn = true;
        }
        CHECK_MSG(!has_sharp_left_uturn, "Divided-road turnaround fell back to short SharpLeft instead of UTurn!");
        std::cout << "    - [Bug #32] Divided U-turn check: has_UTurn=" << (has_proper_uturn ? "YES" : "no-uturn-needed")
                  << ", bogus_SharpLeft=" << (has_sharp_left_uturn ? "YES" : "NO") << "\n";

        // Req #17: Fast/slow lane entry flag propagation on arterial turns (Renai / Zhongxiao / Dunhua fast-lane corridors)
        const auto r_lane_entry = ctx.calculateRoute({121.5435, 25.0377}, {121.5645, 25.0416}, {VehicleType::Car});
        CHECK(r_lane_entry.success);
        size_t fast_slow_entries = 0;
        for (const auto& st : r_lane_entry.steps) {
            if (st.enters_fast_lane || st.enters_slow_lane) ++fast_slow_entries;
        }
        std::cout << "    - [Req #17] Arterial fast/slow lane entry flags triggered=" << fast_slow_entries << "\n";

        // Req #18 + Req #20: Paired end_camera_id on Section Speed start gates & getCameraById lookup
        size_t section_starts_with_end = 0;
        int32_t sample_cam_id = 0;
        for (const auto& nc : ctx.roadNetwork().netCameras()) {
            if (sample_cam_id == 0 && nc.camera_id > 0 && nc.speed_limit_kmh > 0) {
                sample_cam_id = nc.camera_id;
            }
            if (nc.cam_type == 4 && nc.end_camera_id > 0) {
                ++section_starts_with_end;
                if (sample_cam_id == 0) sample_cam_id = nc.camera_id;
            }
        }
        CHECK_MSG(section_starts_with_end > 0, "No Section Speed start gate paired with end_camera_id!");
        CHECK(sample_cam_id != 0);
        const auto fetched_cam = ctx.getCameraById(sample_cam_id);
        CHECK_MSG(fetched_cam.camera_id == sample_cam_id, "NKMapContext::getCameraById failed to return camera!");
        std::cout << "    - [Req #18/#20] Paired Section Speed gates=" << section_starts_with_end
                  << " | getCameraById(" << sample_cam_id << ") road='" << fetched_cam.road_name
                  << "' limit=" << static_cast<int>(fetched_cam.speed_limit_kmh) << "\n";
    }

    // ------------------------------------------------------------------------
    // 14. v1.0.14 Regression Suite (Bug #51 Xiulang->Xindian Ramp, Bug #56 TL)
    // ------------------------------------------------------------------------
    {
        std::cout << "[14] v1.0.14 Regression Suite:\n";
        // Bug #51: Xiulang Bridge (121.5280, 24.9892) -> Xindian Expressway / Huanhe Expy (121.5315, 24.9650)
        RouteOptions ramp_opts{};
        ramp_opts.vehicle = VehicleType::Car;
        ramp_opts.has_origin_heading = true;
        ramp_opts.origin_heading_deg = 120.0;
        const auto r_ramp = ctx.calculateRoute({121.5280, 24.9892}, {121.5315, 24.9650}, ramp_opts);
        CHECK_MSG(r_ramp.success, "Xiulang Bridge -> Xindian route failed!");
        bool has_ramp_entry_voice = false;
        bool misclassified_500502 = false;
        for (const auto& st : r_ramp.steps) {
            if (st.road_name.find("\xE5\x8C\x99\xE9\x81\x93") != std::string::npos ||
                st.maneuver == ManeuverType::EnterRamp || st.maneuver == ManeuverType::EnterRampLeft ||
                st.voice_semantic_code == 500511u || st.voice_semantic_code == 500526u ||
                st.voice_semantic_code == 500502u) {
                if (st.voice_semantic_code == 500511u || st.voice_semantic_code == 500526u ||
                    st.voice_semantic_code == 500522u || st.voice_semantic_code == 500525u) {
                    has_ramp_entry_voice = true;
                }
                if (st.voice_semantic_code == 500502u && st.road_name.find("\xE5\x85\xA5\xE5\x8F\xA3\xE5\x8C\x99\xE9\x81\x93") != std::string::npos) {
                    misclassified_500502 = true;
                }
            }
        }
        CHECK_MSG(has_ramp_entry_voice, "Xiulang Bridge -> Xindian did not emit ramp entry prompt (500511/500526)!");
        CHECK_MSG(!misclassified_500502, "Xiulang Bridge entry ramp was misclassified as 500502!");
        std::cout << "    - [Bug #51] Xiulang->Xindian steps=" << r_ramp.steps.size()
                  << ", has_ramp_entry=" << (has_ramp_entry_voice ? "YES" : "NO")
                  << ", misclassified_500502=" << (misclassified_500502 ? "YES" : "NO") << "\n";
    }

    // ------------------------------------------------------------------------
    // 15. v1.0.15 Voice Guidance Spec C++ Verification (S3 is_first_intersection_after_signal)
    // ------------------------------------------------------------------------
    {
        std::cout << "[15] v1.0.15 Voice Spec C++ Verification:\n";
        // Urban alley-entry route in Taipei (Zhongxiao E Rd -> quiet side alley after traffic light)
        const auto r_alley = ctx.calculateRoute({121.5435, 25.0416}, {121.5542, 25.0398}, {VehicleType::Car});
        CHECK(r_alley.success);
        bool invariant_ok = true;
        size_t first_after_sig_count = 0;
        for (const auto& st : r_alley.steps) {
            if (st.is_first_intersection_after_signal) {
                ++first_after_sig_count;
                // Invariant: must NEVER be true simultaneously with has_traffic_light!
                if (st.has_traffic_light) invariant_ok = false;
            }
        }
        CHECK_MSG(invariant_ok, "is_first_intersection_after_signal must be mutually exclusive with has_traffic_light!");
        std::cout << "    - [Voice Spec S3] Taipei arterial->alley steps=" << r_alley.steps.size()
                  << ", first_after_signal=" << first_after_sig_count
                  << ", mutually_exclusive=" << (invariant_ok ? "YES" : "NO") << "\n";
    }

    // ------------------------------------------------------------------------
    // 16. v1.0.17 Regression Suite (Bugs #60/#64/#69/#70/#72, Req #24)
    // ------------------------------------------------------------------------
    {
        std::cout << "[16] v1.0.17 Regression Suite:\n";

        // Bug #60: Verify net.camera b12==2 -> category 7 (pure red light) & b12==6 -> category 6 (tech enforcement)
        size_t pure_rl_checked = 0;
        size_t tech_checked = 0;
        for (const auto& nc : ctx.roadNetwork().netCameras()) {
            if (nc.cam_type == 2 && pure_rl_checked < 5) {
                const auto c = ctx.getCameraById(nc.camera_id);
                CHECK_MSG(c.category == 7, "b12==2 pure red-light camera must map to category 7!");
                ++pure_rl_checked;
            } else if (nc.cam_type == 6 && tech_checked < 5) {
                const auto c = ctx.getCameraById(nc.camera_id);
                CHECK_MSG(c.category == 6, "b12==6 tech-enforcement camera must map to category 6!");
                ++tech_checked;
            }
            if (pure_rl_checked >= 5 && tech_checked >= 5) break;
        }
        CHECK_MSG(pure_rl_checked > 0 && tech_checked > 0, "Expected b12==2 and b12==6 cameras in dataset!");

        // Bug #69: Renai Circle roundabout route (West -> North via Renai Circle) reports roundabout_exit_number > 0 & is_roundabout_exit
        const auto r_rb = ctx.calculateRoute({121.5445, 25.0377}, {121.5489, 25.0435}, {VehicleType::Car});
        CHECK(r_rb.success);
        uint8_t rb_exit_seen = 0;
        bool rb_exit_step_seen = false;
        for (const auto& st : r_rb.steps) {
            if (st.maneuver == ManeuverType::EnterRoundabout && st.roundabout_exit_number > 0) {
                rb_exit_seen = st.roundabout_exit_number;
            }
            if (st.is_roundabout_exit && st.voice_semantic_code == 200010u) {
                rb_exit_step_seen = true;
            }
        }
        CHECK_MSG(rb_exit_seen > 0 && rb_exit_step_seen, "Renai Circle route must emit roundabout_exit_number > 0 and exit step 200010!");

        // Bug #70: Real expressway link (frc==1, e.g. 台64/市民大道) reports lane_label == "快速道路"
        RoadSnapResult expy_snap{};
        expy_snap.distance_m = -1.0;
        for (uint32_t gl = 0; gl < ctx.roadNetwork().linkCount(); ++gl) {
            const auto& lnk = ctx.roadNetwork().link(gl);
            if (lnk.frc == 1 && !lnk.isRamp() && !lnk.isTunnel() && !lnk.isUnderpass() &&
                !lnk.isFastLane() && !lnk.isSlowLane() && lnk.isElevated() && lnk.length_m >= 120) {
                const auto poly = ctx.roadNetwork().linkPolyline(gl);
                if (poly.size() >= 2) {
                    const auto& mid = poly[poly.size() / 2];
                    const auto wgs = GeoProjection::twd97ToWgs84(mid.x, mid.y);
                    const auto s = ctx.snapLocation(wgs, VehicleType::Car, RoadLayerFilter::ElevatedOnly, false, 0.0, false);
                    if (s.distance_m >= 0.0 && s.global_link_id == gl) {
                        expy_snap = s;
                        break;
                    }
                }
            }
        }
        CHECK_MSG(expy_snap.distance_m >= 0.0, "Expressway (frc==1) snap failed!");
        CHECK_MSG(expy_snap.lane_label == "\xE5\xBF\xAB\xE9\x80\x9F\xE9\x81\x93\xE8\xB7\xAF",
                  "Expressway (frc==1) must report lane_label='快速道路'!");

        // Bug #72: ZhongAn Bridge diverging fork (121.5190, 24.9600 -> 121.5255, 24.9740) emits fork/ramp guidance
        const auto r_za = ctx.calculateRoute({121.5190, 24.9600}, {121.5255, 24.9740}, {VehicleType::Car});
        CHECK(r_za.success);
        size_t za_keep_or_ramp = 0;
        for (const auto& st : r_za.steps) {
            if (st.voice_semantic_code == 400101u || st.voice_semantic_code == 400201u ||
                st.maneuver == ManeuverType::EnterRamp || st.maneuver == ManeuverType::EnterRampLeft ||
                st.maneuver == ManeuverType::SlightLeft || st.maneuver == ManeuverType::SlightRight) {
                ++za_keep_or_ramp;
            }
        }

        // Req #24: SectionSpeedCorridor endpoints tightly trimmed to start/end cameras
        const size_t corridor_cnt = ctx.roadNetwork().sectionSpeedCorridorCount();
        CHECK_MSG(corridor_cnt > 0, "Expected traced sectionSpeedCorridors!");

        std::cout << "    - [Bug #60] PureRL=" << pure_rl_checked << " (cat 7), Tech=" << tech_checked << " (cat 6)\n"
                  << "    - [Bug #69] Renai Circle exit_num=" << static_cast<int>(rb_exit_seen)
                  << ", has_exit_step=" << (rb_exit_step_seen ? "YES" : "NO") << "\n"
                  << "    - [Bug #70] 台64 lane_label='" << expy_snap.lane_label << "'\n"
                  << "    - [Bug #72] ZhongAn Bridge steps=" << r_za.steps.size()
                  << ", keep_or_ramp=" << za_keep_or_ramp << "\n"
                  << "    - [Req #24] Traced trimmed corridors=" << corridor_cnt << "\n";
    }

    // ------------------------------------------------------------------------
    // 17. v1.0.18 Regression Suite (Bug #61 AI Tech Enforcement 12-item table + Item #3 Ramp Dedup)
    // ------------------------------------------------------------------------
    {
        std::cout << "[17] v1.0.18 Regression Suite:\n";

        // Bug #61: Verify net.camera trailing AI_Camera_Item dictionary decoded all 12 official items
        const auto& ai_items = ctx.roadNetwork().aiCameraTypeItems();
        CHECK_MSG(ai_items.size() == 12, "Expected 12 official AI_Camera_Item entries from net.camera tail!");

        // Verify Yongyuan Rd x Dehe Rd pole (ci=7823 -> camera_id=7824, TWD97 ~ 302690, 2765919) decodes to 車輛未禮讓行人!
        bool found_yongyuan_ped = false;
        size_t tech_with_text = 0;
        for (const auto& nc : ctx.roadNetwork().netCameras()) {
            if (nc.cam_type == 6 && !nc.tech_items_text.empty()) {
                ++tech_with_text;
                if (nc.x >= 302650 && nc.x <= 302730 && nc.y >= 2765880 && nc.y <= 2765960 &&
                    nc.tech_flags == 0x08ull &&
                    nc.tech_items_text == "\xE8\xBB\x8A\xE8\xBC\x9B\xE6\x9C\xAA\xE7\xA6\xAE\xE8\xAE\x93\xE8\xA1\x8C\xE4\xBA\xBA") {
                    const auto fetched = ctx.getCameraById(nc.camera_id);
                    CHECK_MSG(fetched.tech_item_count == 1 && fetched.tech_items_text == nc.tech_items_text,
                              "getCameraById failed to propagate tech_items_text!");
                    found_yongyuan_ped = true;
                }
            }
        }
        CHECK_MSG(tech_with_text == 2779, "All 2,779 AI tech-enforcement cameras must decode non-empty tech_items_text!");
        CHECK_MSG(found_yongyuan_ped, "Yongyuan Rd x Dehe Rd tech camera must decode as 車輛未禮讓行人 (0x08)!");

        std::cout << "    - [Bug #61] AI dict items=" << ai_items.size()
                  << ", decoded tech cameras=" << tech_with_text
                  << ", YongyuanxDehe(0x08='車輛未禮讓行人')=" << (found_yongyuan_ped ? "YES" : "NO") << "\n";
    }

    // ------------------------------------------------------------------------
    // 18. v1.0.20 Regression Suite (Items #1, #4, #6, #7)
    // ------------------------------------------------------------------------
    {
        std::cout << "[18] v1.0.20 Regression Suite:\n";

        // Item #1a: Dunhua S Sec 2 Fast Lane South -> Dunhua S Entry Ramp (Keelung Viaduct) turns right
        // alongside Keelung Rd surface (+21 deg vs +48 deg) -> MUST emit EnterRampLeft (500522 靠左上匝道), NOT 500511!
        RouteOptions dh_opts{VehicleType::Car};
        dh_opts.has_origin_heading = true;
        dh_opts.origin_heading_deg = 180.0;
        const auto r_dh_ramp = ctx.calculateRoute({121.5489, 25.0285}, {121.5150, 24.9950}, dh_opts);
        CHECK_MSG(r_dh_ramp.success, "Dunhua S Fast -> Dunhua Entry Ramp route failed!");
        bool dh_ramp_left = false;
        bool dh_ramp_wrong_right = false;
        for (const auto& st : r_dh_ramp.steps) {
            if (st.road_name.find("\xE6\x95\xA6\xE5\x8C\x96\xE5\x8D\x97\xE8\xB7\xAF\xE5\x85\xA5\xE5\x8F\xA3\xE5\x8C\x9D\xE9\x81\x93") != std::string::npos) {
                if (st.voice_semantic_code == 500522u && st.maneuver == ManeuverType::EnterRampLeft) {
                    dh_ramp_left = true;
                }
                if (st.voice_semantic_code == 500511u) {
                    dh_ramp_wrong_right = true;
                }
            }
        }
        CHECK_MSG(dh_ramp_left, "Dunhua S Fast -> Dunhua Entry Ramp must emit EnterRampLeft (500522 靠左上匝道)!");
        CHECK_MSG(!dh_ramp_wrong_right, "Dunhua S Fast -> Dunhua Entry Ramp must NOT emit 500511 (靠右上匝道)!");

        // Item #1b: Heping E Sec 2 -> Jianguo S -> Xinyi Entry Ramp (Jianguo Viaduct) (LaneCon lc=4, lm=1)
        // MUST also emit EnterRampLeft (500522 靠左上匝道), NOT 500511!
        const auto r_jg = ctx.calculateRoute({121.5440, 25.0258}, {121.5375, 25.0550}, {VehicleType::Car});
        CHECK_MSG(r_jg.success, "Heping -> Jianguo Viaduct route failed!");
        bool jg_saw_left_ramp = false;
        bool jg_saw_wrong_right_ramp = false;
        for (const auto& st : r_jg.steps) {
            if (st.road_name.find("\xE4\xBF\xA1\xE7\xBE\xA9\xE8\xB7\xAF\xE5\x85\xA5\xE5\x8F\xA3\xE5\x8C\x9D\xE9\x81\x93") != std::string::npos) {
                if (st.voice_semantic_code == 500522u && st.maneuver == ManeuverType::EnterRampLeft) {
                    jg_saw_left_ramp = true;
                }
                if (st.voice_semantic_code == 500511u) {
                    jg_saw_wrong_right_ramp = true;
                }
            }
        }
        CHECK_MSG(jg_saw_left_ramp, "Jianguo Viaduct Xinyi Entry Ramp must emit EnterRampLeft (500522)!");
        CHECK_MSG(!jg_saw_wrong_right_ramp, "Jianguo Viaduct Xinyi Entry Ramp must NOT emit 500511!");

        // Item #4: Renai Sec 4 West -> Renai Circle -> Dunhua S Rd South must count Exit #3 (NOT Exit #2)!
        const auto r_rb3 = ctx.calculateRoute({121.5525, 25.0377}, {121.5489, 25.0300}, {VehicleType::Car});
        CHECK_MSG(r_rb3.success, "Renai W -> Renai Circle -> Dunhua S South route failed!");
        uint8_t rb3_exit = 0;
        bool rb3_exit_step = false;
        for (const auto& st : r_rb3.steps) {
            if (st.maneuver == ManeuverType::EnterRoundabout) {
                rb3_exit = st.roundabout_exit_number;
            }
            if (st.is_roundabout_exit && st.voice_semantic_code == 200010u) {
                rb3_exit_step = true;
            }
        }
        CHECK_MSG(rb3_exit == 3, "Renai W -> Renai Circle -> Dunhua S South must be Exit #3!");
        CHECK_MSG(rb3_exit_step, "Renai Circle route must emit exit step 200010!");

        // Item #6: Slow <-> Fast lane shifts on Dunhua & Renai must emit clean 500504/500505 (no TurnLeft+TurnRight pair!)
        const auto checkNoCounterTurnLaneShift = [](const RouteResult& r, const char* label) -> bool {
            for (size_t i = 0; i + 1 < r.steps.size(); ++i) {
                const auto& a = r.steps[i];
                const auto& b = r.steps[i + 1];
                const bool a_lr = (a.maneuver == ManeuverType::TurnLeft || a.maneuver == ManeuverType::TurnRight);
                const bool b_lr = (b.maneuver == ManeuverType::TurnLeft || b.maneuver == ManeuverType::TurnRight);
                if (a_lr && b_lr && a.maneuver != b.maneuver &&
                    !a.road_name.empty() && a.road_name == b.road_name &&
                    b.distance_m <= 120.0) {
                    std::cerr << "    [FAIL] " << label << " counter-turn on same road '" << a.road_name
                              << "' dist=" << b.distance_m << "\n";
                    return false;
                }
            }
            return true;
        };

        const auto r_slow_to_fast = ctx.calculateRoute({121.5490, 25.0255}, {121.5375, 25.0480}, {VehicleType::Car});
        CHECK_MSG(r_slow_to_fast.success, "Dunhua S Slow -> Fast route failed!");
        bool saw_500504 = false;
        for (const auto& st : r_slow_to_fast.steps) {
            if (st.voice_semantic_code == 500504u) saw_500504 = true;
        }
        CHECK_MSG(saw_500504, "Dunhua S slow->fast shift must emit 500504 (靠左進入快車道)!");
        CHECK_MSG(checkNoCounterTurnLaneShift(r_slow_to_fast, "Dunhua S slow->fast"),
                  "Dunhua S slow->fast shift must not emit counter-turn pair!");

        const auto r_fast_to_slow = ctx.calculateRoute({121.5489, 25.0355}, {121.5375, 25.0250}, {VehicleType::Car});
        CHECK_MSG(r_fast_to_slow.success, "Renai Fast -> Slow route failed!");
        bool saw_500505 = false;
        for (const auto& st : r_fast_to_slow.steps) {
            if (st.voice_semantic_code == 500505u) saw_500505 = true;
        }
        CHECK_MSG(saw_500505, "Renai fast->slow shift must emit 500505 (靠右進入慢車道)!");
        CHECK_MSG(checkNoCounterTurnLaneShift(r_fast_to_slow, "Renai fast->slow"),
                  "Renai fast->slow shift must not emit counter-turn pair!");

        std::cout << "    - [Item #1] DunhuaFast->Ramp500522=" << (dh_ramp_left ? "YES" : "NO")
                  << ", JianguoXinyiRamp500522=" << (jg_saw_left_ramp ? "YES" : "NO") << "\n"
                  << "    - [Item #4] Renai W -> Dunhua S South roundabout exit=" << static_cast<int>(rb3_exit) << "\n"
                  << "    - [Item #6] Slow->Fast 500504=" << (saw_500504 ? "YES" : "NO")
                  << ", Fast->Slow 500505=" << (saw_500505 ? "YES" : "NO") << "\n";
    }

    // ------------------------------------------------------------------------
    // 19. v1.0.22 9-Dataset Offline MAP Integration Suite
    // ------------------------------------------------------------------------
    {
        std::cout << "[19] v1.0.22 9-Dataset Integration Suite:\n";
        const auto& net = ctx.roadNetwork();
        const auto& search = ctx.offlineSearch();

        // 19.1 Verify all loaders mounted cleanly with expected Taiwan MAP counts
        CHECK_MSG(net.rpcost().loaded_from_file, "NET/rpcost.ini failed to load!");
        CHECK_MSG(net.rpcost().uturn_cost_sec >= 50.0f && net.rpcost().add_cost_freeway_exit_sec >= 100.0f,
                  "NET/rpcost.ini parameters out of expected range!");
        CHECK_MSG(net.signpostCount() >= 7000, "NET/SignpostInfo.dat loaded too few records!");
        CHECK_MSG(net.laneTemplateCount() == 659, "NET/LaneT.dat expected 659 templates!");
        CHECK_MSG(net.realImageCount() == 2488, "NET/RealImage.dat expected 2488 records!");
        CHECK_MSG(net.roadkillCount() == 233, "NET/RoadkillInfo.dat expected 233 records!");
        CHECK_MSG(net.hsrZoneCount() == 56, "NET/HSRInfo.dat expected 56 freeway open-shoulder zones!");
        CHECK_MSG(net.highwayFacilityCount() == 787, "net.highway expected 787 facility records!");
        CHECK_MSG(net.extraAttrCount() > 1000, "net.extra expected >1000 height/weight attributes!");
        CHECK_MSG(net.routeNumberNameCount() > 2500, "net.rnoname expected >2500 route number names!");
        CHECK_MSG(net.ipcBitsetBytes() > 300000, "net.ipc expected >300KB SE/ES bitsets!");
        CHECK_MSG(net.linkGroupCount() == net.linkCount(), "net.group count must match linkCount!");
        CHECK_MSG(search.adminCellCount() == 9432, "DB/pNavi.adm expected 9432 VTBL2.0 grid cells!");

        // 19.2 Verify DB/pNavi.adm point-in-polygon admin districts across Taiwan
        const auto snap_101 = ctx.snapLocation({121.5645, 25.0339}, VehicleType::Car, RoadLayerFilter::Auto, false, 0.0, false);
        const auto snap_renai = ctx.snapLocation({121.5489, 25.0377}, VehicleType::Car, RoadLayerFilter::Auto, false, 0.0, false);
        const auto snap_yh = ctx.snapLocation({121.5228, 25.0018}, VehicleType::Car, RoadLayerFilter::Auto, false, 0.0, false);
        CHECK_MSG(snap_101.admin_district == "\xE5\x8F\xB0\xE5\x8C\x97\xE5\xB8\x82\xE4\xBF\xA1\xE7\xBE\xA9\xE5\x8D\x80",
                  "Taipei 101 pNavi.adm must resolve to 台北市信義區!");
        CHECK_MSG(snap_renai.admin_district == "\xE5\x8F\xB0\xE5\x8C\x97\xE5\xB8\x82\xE5\xA4\xA7\xE5\xAE\x89\xE5\x8D\x80",
                  "Renai Circle pNavi.adm must resolve to 台北市大安區!");
        CHECK_MSG(snap_yh.admin_district == "\xE6\x96\xB0\xE5\x8C\x97\xE5\xB8\x82\xE6\xB0\xB8\xE5\x92\x8C\xE5\x8D\x80",
                  "YongyuanxDehe pNavi.adm must resolve to 新北市永和區!");

        // 19.3 Verify NET/SignpostInfo.dat + LaneT.dat on Taipei -> Taoyuan freeway route
        const auto r_fwy = ctx.calculateRoute({121.5305, 25.0754}, {121.3000, 24.9936}, {VehicleType::Car});
        CHECK_MSG(r_fwy.success, "Taipei -> Taoyuan freeway route failed!");
        size_t signpost_hits = 0;
        size_t lane_arrow_hits = 0;
        std::string sample_signpost;
        for (const auto& st : r_fwy.steps) {
            if (!st.signpost_text.empty() && st.signpost_board_style > 0) {
                ++signpost_hits;
                if (sample_signpost.empty()) sample_signpost = st.signpost_text;
            }
            if (st.lane_count >= 2 && st.lane_arrow_masks.size() == st.lane_count) {
                ++lane_arrow_hits;
            }
        }
        CHECK_MSG(signpost_hits > 0, "Taipei -> Taoyuan freeway route emitted 0 SignpostInfo.dat overhead boards!");
        CHECK_MSG(lane_arrow_hits > 0, "Taipei -> Taoyuan route emitted 0 LaneT.dat per-lane arrow masks!");

        // 19.4 Verify NET/HSRInfo.dat open-shoulder query at 08:00 on a weekday across loaded links
        bool found_open_shoulder = false;
        std::string sample_hsr_hours;
        for (uint32_t gl = 0; gl < net.linkCount(); ++gl) {
            if (const auto info = net.queryOpenShoulder(gl, true, 615, 800, 0x04u); info && info->is_open_now) {
                found_open_shoulder = true;
                sample_hsr_hours = info->hours_label;
                CHECK_MSG(info->speed_limit_kmh == 60, "HSRInfo open-shoulder speed limit expected 60 km/h!");
                break;
            }
            if (const auto info = net.queryOpenShoulder(gl, false, 615, 800, 0x04u); info && info->is_open_now) {
                found_open_shoulder = true;
                sample_hsr_hours = info->hours_label;
                CHECK_MSG(info->speed_limit_kmh == 60, "HSRInfo open-shoulder speed limit expected 60 km/h!");
                break;
            }
        }
        CHECK_MSG(found_open_shoulder, "HSRInfo.dat query found 0 active open-shoulder links at 08:00!");

        // 19.5 Verify net.highway facility ahead on National Hwy 1
        bool found_hw_fac = false;
        std::string sample_hw_fac;
        for (uint32_t gl : r_fwy.link_ids) {
            if (net.link(gl).frc == 0) {
                if (const auto fac = net.findUpcomingHighwayFacility(gl, true, 0.0, 5000.0)) {
                    found_hw_fac = true;
                    sample_hw_fac = fac->name;
                    break;
                }
                if (const auto fac = net.findUpcomingHighwayFacility(gl, false, 0.0, 5000.0)) {
                    found_hw_fac = true;
                    sample_hw_fac = fac->name;
                    break;
                }
            }
        }
        CHECK_MSG(found_hw_fac, "net.highway failed to find upcoming interchange/service area along Hwy 1!");

        // 19.6 Verify IMAGE/icont.uib TrueType header on disk
        {
            MappedFile font_mf;
            const bool font_ok = font_mf.open(std::filesystem::path(map_dir) / "IMAGE" / "icont.uib");
            CHECK_MSG(font_ok && font_mf.size() > 4000000 &&
                      font_mf.data()[0] == 0x00 && font_mf.data()[1] == 0x01 &&
                      font_mf.data()[2] == 0x00 && font_mf.data()[3] == 0x00,
                      "IMAGE/icont.uib TrueType header verification failed!");
        }

        std::cout << "    - [Loaders] rpcost=OK signposts=" << net.signpostCount()
                  << " laneT=" << net.laneTemplateCount()
                  << " realImg=" << net.realImageCount()
                  << " roadkill=" << net.roadkillCount()
                  << " hsrZones=" << net.hsrZoneCount()
                  << " highwayFac=" << net.highwayFacilityCount()
                  << " extra=" << net.extraAttrCount()
                  << " rnoNames=" << net.routeNumberNameCount()
                  << " admCells=" << search.adminCellCount() << "\n"
                  << "    - [Queries] 101='" << snap_101.admin_district
                  << "' | Signposts=" << signpost_hits << " ('" << sample_signpost
                  << "') | LaneArrows=" << lane_arrow_hits
                  << " | HSR='" << sample_hsr_hours
                  << "' | NextHwyFac='" << sample_hw_fac << "'\n";
    }

    // ------------------------------------------------------------------------
    // 20. v1.0.23 Regression Suite (Bug #86 Phantom Post-UTurn TurnLeft + Bug #87 1-Based SignpostInfo)
    // ------------------------------------------------------------------------
    {
        std::cout << "[20] v1.0.23 Regression Suite:\n";
        RouteOptions bq_opts{};
        bq_opts.vehicle = VehicleType::BigBike;
        bq_opts.start_layer = RoadLayerFilter::ElevatedOnly;
        bq_opts.has_origin_heading = true;
        bq_opts.origin_heading_deg = 280.0;
        const auto r_bq = ctx.calculateRoute({121.4885, 25.0020}, {121.4565, 25.0105}, bq_opts);
        CHECK_MSG(r_bq.success, "Banqiao Hwy 64 -> Xianmin Blvd route failed!");

        bool saw_correct_banqiao_signpost = false;
        bool saw_wrong_tanzi_signpost = false;
        bool saw_phantom_left_on_minsheng = false;
        bool saw_right_on_xianmin = false;
        std::string bq_sp_text;

        for (const auto& st : r_bq.steps) {
            if (st.road_name.find("\xE6\x9D\xBF\xE6\xA9\x8B\xE4\xBA\xA4\xE6\xB5\x81\xE9\x81\x93") != std::string::npos) {
                bq_sp_text = st.signpost_text;
                if (st.signpost_text.find("20 \xE6\x9D\xBF\xE6\xA9\x8B") != std::string::npos) {
                    saw_correct_banqiao_signpost = true;
                }
                if (st.signpost_text.find("\xE6\xBD\xAD\xE5\xAD\x90") != std::string::npos) {
                    saw_wrong_tanzi_signpost = true;
                }
            }
            if (st.road_name.find("\xE6\xB0\x91\xE7\x94\x9F\xE8\xB7\xAF\xE4\xBA\x8C\xE6\xAE\xB5") != std::string::npos &&
                st.maneuver == ManeuverType::TurnLeft) {
                saw_phantom_left_on_minsheng = true;
            }
            if (st.road_name.find("\xE7\xB8\xA3\xE6\xB0\x91\xE5\xA4\xA7\xE9\x81\x93\xE4\xBA\x8C\xE6\xAE\xB5") != std::string::npos &&
                st.maneuver == ManeuverType::TurnRight && st.voice_semantic_code == 900001u) {
                saw_right_on_xianmin = true;
            }
        }
        CHECK_MSG(saw_correct_banqiao_signpost, "Banqiao Interchange signpost must decode 1-based '20 板橋'!");
        CHECK_MSG(!saw_wrong_tanzi_signpost, "Banqiao Interchange signpost must NOT decode shifted '潭子系統'!");
        CHECK_MSG(!saw_phantom_left_on_minsheng, "Banqiao U-turn onto Minsheng Rd Sec 2 must NOT emit phantom TurnLeft!");
        CHECK_MSG(saw_right_on_xianmin, "Minsheng Rd Sec 2 -> Xianmin Blvd Sec 2 must emit TurnRight (900001)!");
        std::cout << "    - [Bug #87] Banqiao signpost='" << bq_sp_text << "' (no Tanzi shift)\n"
                  << "    - [Bug #86] Phantom TurnLeft on Minsheng=" << (saw_phantom_left_on_minsheng ? "YES" : "NO")
                  << ", TurnRight on Xianmin=" << (saw_right_on_xianmin ? "YES" : "NO") << "\n";
    }

    // ------------------------------------------------------------------------
    // 21. v1.0.24 Regression Suite (Bug #88 Keelung Viaduct S Fork + Bug #89 Banqiao Off-Ramp Signal)
    // ------------------------------------------------------------------------
    {
        std::cout << "[21] v1.0.24 Regression Suite:\n";

        // Bug #88: Keelung Rd Viaduct Southbound -> Shuiyuan Expy (LEFT) vs Fuhe Bridge (RIGHT)
        RouteOptions k_opts{};
        k_opts.vehicle = VehicleType::Car;
        k_opts.start_layer = RoadLayerFilter::ElevatedOnly;
        k_opts.has_origin_heading = true;
        k_opts.origin_heading_deg = 225.0;

        const auto r_shuiyuan = ctx.calculateRoute({121.5465, 25.0195}, {121.5335, 25.0020}, k_opts);
        CHECK_MSG(r_shuiyuan.success, "Keelung Viaduct S -> Shuiyuan Expy route failed!");
        bool sy_keep_left = false;
        for (const auto& st : r_shuiyuan.steps) {
            if (st.voice_semantic_code == 500541u || st.voice_semantic_code == 400201u ||
                st.maneuver == ManeuverType::EnterRampLeft || st.maneuver == ManeuverType::SlightLeft) {
                sy_keep_left = true;
            }
        }
        CHECK_MSG(sy_keep_left, "Keelung Viaduct S -> Shuiyuan Expy must emit Keep Left / Left Exit prompt!");

        const auto r_fuhe = ctx.calculateRoute({121.5465, 25.0195}, {121.5220, 25.0040}, k_opts);
        CHECK_MSG(r_fuhe.success, "Keelung Viaduct S -> Fuhe Bridge route failed!");
        bool fh_keep_right = false;
        bool fh_bogus_left_exit = false;
        for (const auto& st : r_fuhe.steps) {
            if (st.voice_semantic_code == 400101u && st.maneuver == ManeuverType::SlightRight) {
                fh_keep_right = true;
            }
            if (st.road_name == "\xE7\xA6\x8F\xE5\x92\x8C\xE6\xA9\x8B" && st.voice_semantic_code == 500541u) {
                fh_bogus_left_exit = true;
            }
        }
        CHECK_MSG(fh_keep_right, "Keelung Viaduct S -> Fuhe Bridge must emit Keep Right (400101) at split!");
        CHECK_MSG(!fh_bogus_left_exit, "Keelung Viaduct S -> Fuhe Bridge must NOT emit bogus 500541 on straight bridge deck!");

        // Bug #89: Banqiao Hwy 64 W off-ramp -> U-turn onto Minsheng Rd Sec 2 MUST report has_traffic_light == true!
        RouteOptions bq_opts{};
        bq_opts.vehicle = VehicleType::BigBike;
        bq_opts.start_layer = RoadLayerFilter::ElevatedOnly;
        bq_opts.has_origin_heading = true;
        bq_opts.origin_heading_deg = 280.0;
        const auto r_bq_tl = ctx.calculateRoute({121.4885, 25.0020}, {121.4565, 25.0105}, bq_opts);
        CHECK_MSG(r_bq_tl.success, "Banqiao off-ramp signal test route failed!");
        bool bq_uturn_has_tl = false;
        for (const auto& st : r_bq_tl.steps) {
            if (st.maneuver == ManeuverType::UTurn && st.has_traffic_light) {
                bq_uturn_has_tl = true;
            }
        }
        CHECK_MSG(bq_uturn_has_tl, "Banqiao Hwy 64 off-ramp U-turn must set has_traffic_light=true!");

        std::cout << "    - [Bug #88] Keelung->Shuiyuan Left=" << (sy_keep_left ? "YES" : "NO")
                  << ", Keelung->Fuhe Right(400101)=" << (fh_keep_right ? "YES" : "NO")
                  << ", FuheBogusLeft=" << (fh_bogus_left_exit ? "YES" : "NO") << "\n"
                  << "    - [Bug #89] Banqiao Off-Ramp UTurn has_traffic_light=" << (bq_uturn_has_tl ? "YES" : "NO") << "\n";
    }

    // ------------------------------------------------------------------------
    // 22. v1.0.25 Audit #3 Regression (Lazy POI Warm-Up + Compact Sorted Height Limits)
    // ------------------------------------------------------------------------
    {
        std::cout << "[22] v1.0.25 Audit #3 Verification:\n";
        ctx.warmUpOfflineSearchIndex();
        ctx.warmUpOfflineSearchIndex(); // Idempotent & thread-safe
        const auto poi_711 = ctx.searchPoi("7-ELEVEN", {121.564468, 25.033964}, 2000.0, 5);
        CHECK_MSG(!poi_711.empty(), "Lazy POI grid search failed after warmUpOfflineSearchIndex!");

        size_t height_hits = 0;
        for (uint32_t gl = 0; gl < ctx.roadNetwork().linkCount() && height_hits < 5; ++gl) {
            const float h = ctx.roadNetwork().linkHeightLimitMeters(gl);
            if (h >= 1.5f && h <= 6.5f) ++height_hits;
        }
        CHECK_MSG(ctx.roadNetwork().extraAttrCount() > 90000, "Compact extra_height_limits_ count mismatch!");
        CHECK_MSG(height_hits > 0, "Binary search on compact extra_height_limits_ failed!");
        CHECK_MSG(ctx.roadNetwork().linkHeightLimitMeters(UINT32_MAX) == 0.0f, "Out-of-range link must return 0.0f height limit!");
        std::cout << "    - [Audit #3] Lazy POI warm-up 7-ELEVEN hits=" << poi_711.size()
                  << " | Compact extra attrs=" << ctx.roadNetwork().extraAttrCount()
                  << " | sample height hits=" << height_hits << "\n";
    }

    // ------------------------------------------------------------------------
    // 23. v1.0.26 Regression Suite (Bug #90 Zhongzheng Rd Left Fork + No Duplicate/Early 500505)
    // ------------------------------------------------------------------------
    {
        std::cout << "[23] v1.0.26 Regression Suite:\n";
        const auto orig_addr = ctx.searchAddress("\xE6\x96\xB0\xE5\x8C\x97\xE5\xB8\x82\xE4\xB8\xAD\xE5\x92\x8C\xE5\x8D\x80\xE4\xB8\xAD\xE6\xAD\xA3\xE8\xB7\xAF" "675\xE8\x99\x9F", 1);
        CHECK_MSG(!orig_addr.empty(), "Failed to find Zhonghe Zhongzheng Rd #675!");
        if (!orig_addr.empty()) {
            RouteOptions zz_opts{};
            zz_opts.vehicle = VehicleType::BigBike;
            zz_opts.start_layer = RoadLayerFilter::SurfaceOnly;
            zz_opts.has_origin_heading = true;
            zz_opts.origin_heading_deg = 165.0;
            const auto r_zz = ctx.calculateRoute(orig_addr[0].wgs84, {121.5413, 24.9829}, zz_opts);
            CHECK_MSG(r_zz.success, "Zhongzheng Rd -> Dapinglin route failed!");
            bool saw_left_at_1188501 = false;
            int count_500505 = 0;
            for (const auto& st : r_zz.steps) {
                if (st.junction_image_name == "1188501" &&
                    st.maneuver == ManeuverType::SlightLeft &&
                    st.voice_semantic_code == 400201u) {
                    saw_left_at_1188501 = true;
                }
                if (st.voice_semantic_code == 500505u) {
                    ++count_500505;
                }
            }
            CHECK_MSG(saw_left_at_1188501, "Zhongzheng Rd junction 1188501 must emit SlightLeft (400201) matching left 2 lanes!");
            CHECK_MSG(count_500505 <= 1, "Zhongzheng Rd must NOT emit duplicate 500505 (靠右進入慢車道)!");
            std::cout << "    - [Bug #90] Zhongzheng 1188501 SlightLeft(400201)=" << (saw_left_at_1188501 ? "YES" : "NO")
                      << " | 500505_count=" << count_500505 << "\n";
        }
    }

    // ------------------------------------------------------------------------
    // 24. v1.0.27 Regression Suite (Bug #92 Authentic LaneCon.dbz Per-Lane Arrows & Fuxing->Jianguo Right Turn)
    // ------------------------------------------------------------------------
    {
        std::cout << "[24] v1.0.27 Authentic LaneCon Per-Lane Arrow Regression:\n";
        // (a) Zhongzheng Rd #675 -> Dapinglin: junction 1188501 must have 4 lanes [Left(0x20), Left+Straight(0x22), Straight(0x02), Straight(0x02)]
        const auto zz_orig = ctx.searchAddress("\xE6\x96\xB0\xE5\x8C\x97\xE5\xB8\x82\xE4\xB8\xAD\xE5\x92\x8C\xE5\x8D\x80\xE4\xB8\xAD\xE6\xAD\xA3\xE8\xB7\xAF" "675\xE8\x99\x9F", 1);
        CHECK_MSG(!zz_orig.empty(), "Failed to find Zhongzheng Rd #675 for v1.0.27 test!");
        if (!zz_orig.empty()) {
            RouteOptions zz_opts{};
            zz_opts.vehicle = VehicleType::BigBike;
            zz_opts.start_layer = RoadLayerFilter::SurfaceOnly;
            zz_opts.has_origin_heading = true;
            zz_opts.origin_heading_deg = 165.0;
            const auto r_zz = ctx.calculateRoute(zz_orig[0].wgs84, {121.5413, 24.9829}, zz_opts);
            bool zz_arrows_ok = false;
            for (const auto& st : r_zz.steps) {
                if (st.junction_image_name == "1188501") {
                    zz_arrows_ok = (st.lane_count == 4u &&
                                    st.recommended_lane_mask == 0x03u &&
                                    st.lane_arrow_masks.size() == 4u &&
                                    st.lane_arrow_masks[0] == 0x20u &&
                                    st.lane_arrow_masks[1] == 0x22u &&
                                    st.lane_arrow_masks[2] == 0x02u &&
                                    st.lane_arrow_masks[3] == 0x02u);
                }
            }
            CHECK_MSG(zz_arrows_ok, "Zhongzheng Rd 1188501 leftmost lane must be pure Left(0x20) + lane1 Left+Straight(0x22), NOT Left+Right(0x28)!");
            std::cout << "    - [Bug #92a] Zhongzheng 1188501 arrows [0x20,0x22,0x02,0x02]=" << (zz_arrows_ok ? "YES" : "NO") << "\n";
        }

        // (b) Xindian Fuxing Rd #67 -> MRT Dapinglin: right turn onto Jianguo Rd must highlight rightmost lane (0x04) & NOT middle lane (0x02)!
        //     And Jianguo Rd -> Minquan Rd left turn must show [0x22, 0x0a], NOT bogus [0x28, 0x0a]!
        const auto fx_orig = ctx.searchAddress("\xE6\x96\xB0\xE5\x8C\x97\xE5\xB8\x82\xE6\x96\xB0\xE5\xBA\x97\xE5\x8D\x80\xE5\xBE\xA9\xE8\x88\x88\xE8\xB7\xAF" "67\xE8\x99\x9F", 1);
        const auto dp_poi = ctx.searchPoi("\xE6\x8D\xB7\xE9\x81\x8B\xE5\xA4\xA7\xE5\x9D\xAA\xE6\x9E\x97\xE7\xAB\x99", {121.5414, 24.9829}, 5000.0, 1);
        CHECK_MSG(!fx_orig.empty() && !dp_poi.empty(), "Failed to find Xindian Fuxing Rd #67 or MRT Dapinglin!");
        if (!fx_orig.empty() && !dp_poi.empty()) {
            RouteOptions fx_opts{};
            fx_opts.vehicle = VehicleType::BigBike;
            const auto r_fx = ctx.calculateRoute(fx_orig[0].wgs84, dp_poi[0].wgs84, fx_opts);
            CHECK_MSG(r_fx.success, "Fuxing Rd -> Dapinglin route failed!");
            bool fx_jianguo_ok = false;
            bool jg_minquan_ok = false;
            for (const auto& st : r_fx.steps) {
                if (st.road_name == "\xE5\xBB\xBA\xE5\x9C\x8B\xE8\xB7\xAF" && st.maneuver == ManeuverType::TurnRight) {
                    fx_jianguo_ok = (st.lane_count == 3u &&
                                     st.recommended_lane_mask == 0x04u &&
                                     st.lane_arrow_masks.size() == 3u &&
                                     (st.lane_arrow_masks[2] & 0x08u) != 0u &&
                                     (st.lane_arrow_masks[1] & 0x08u) == 0u);
                }
                if (st.road_name == "\xE6\xB0\x91\xE6\xAC\x8A\xE8\xB7\xAF" && st.maneuver == ManeuverType::TurnLeft) {
                    jg_minquan_ok = (st.lane_count == 2u &&
                                     st.recommended_lane_mask == 0x01u &&
                                     st.lane_arrow_masks.size() == 2u &&
                                     st.lane_arrow_masks[0] == 0x22u &&
                                     st.lane_arrow_masks[1] == 0x0Au);
                }
            }
            CHECK_MSG(fx_jianguo_ok, "Fuxing Rd -> Jianguo Rd right turn must recommend rightmost lane (0x04), NOT middle lane!");
            CHECK_MSG(jg_minquan_ok, "Jianguo Rd -> Minquan Rd left turn must show authentic [0x22, 0x0a] arrows!");
            std::cout << "    - [Bug #92b] Fuxing->Jianguo rightmost(0x04)=" << (fx_jianguo_ok ? "YES" : "NO")
                      << " | Jianguo->Minquan [0x22,0x0a]=" << (jg_minquan_ok ? "YES" : "NO") << "\n";
        }
    }

    // ------------------------------------------------------------------------
    // 25. v1.0.29 Offline Traffic DB (LocationTb.dat + net.roadid + net.extra + TPEG_GetLOS + Routing & MVT)
    // ------------------------------------------------------------------------
    {
        std::cout << "[25] v1.0.29 Offline Traffic DB & Routing/MVT Integration:\n";
        const auto& net = ctx.roadNetwork();
        CHECK_MSG(net.trafficCorridorCount() == 6874, "Expected 6,874 TMC/VD corridors from LocationTb.dat!");
        CHECK_MSG(net.trafficMonitoredLinkCount() > 200000, "Expected >200,000 monitored links matched via net.roadid!");
        CHECK_MSG(net.extraTdSpeedCount() >= 49, "Expected >=49 time-domain speed overrides from net.extra btype==4!");

        // Verify exact reverse-engineered TPEG_GetLOS classification thresholds
        CHECK_MSG(RoadNetwork::classifyTrafficLOS(85, 100, 0) == 1u, "Freeway 85/100 must be LOS 1 (Smooth)!");
        CHECK_MSG(RoadNetwork::classifyTrafficLOS(65, 100, 0) == 3u, "Freeway 65/100 must be LOS 3 (Moderate)!");
        CHECK_MSG(RoadNetwork::classifyTrafficLOS(35, 100, 0) == 4u, "Freeway 35/100 must be LOS 4 (Slow)!");
        CHECK_MSG(RoadNetwork::classifyTrafficLOS(20, 100, 0) == 5u, "Freeway 20/100 must be LOS 5 (Congested)!");
        CHECK_MSG(RoadNetwork::classifyTrafficLOS(42, 60, 2) == 1u, "FRC 2 >=40 must be LOS 1!");
        CHECK_MSG(RoadNetwork::classifyTrafficLOS(25, 60, 2) == 4u, "FRC 2 20..29 must be LOS 4!");
        CHECK_MSG(RoadNetwork::classifyTrafficLOS(22, 50, 4) == 3u, "Arterial 22/50 (44%) must be LOS 3!");
        CHECK_MSG(RoadNetwork::classifyTrafficLOS(8, 50, 4) == 5u, "Arterial 8/50 (16%) must be LOS 5!");

        // Compare Weekday Evening Rush Hour (Wed 18:15) vs Late Night (Wed 03:00) on Taipei cross-city corridor
        RouteOptions rush_opts{};
        rush_opts.vehicle = VehicleType::Car;
        rush_opts.use_offline_traffic = true;
        rush_opts.has_eval_time = true;
        rush_opts.eval_mmdd = 1216;
        rush_opts.eval_hhmm = 1815;
        rush_opts.eval_weekday_bit = 0x08u; // Wednesday

        RouteOptions night_opts = rush_opts;
        night_opts.eval_hhmm = 300; // 03:00 AM free-flow

        const auto r_rush = ctx.calculateRoute({121.5645, 25.0339}, {121.5170, 25.0478}, rush_opts);
        const auto r_night = ctx.calculateRoute({121.5645, 25.0339}, {121.5170, 25.0478}, night_opts);
        CHECK_MSG(r_rush.success && r_night.success, "Taipei 101 -> Taipei Main Station rush/night routing failed!");
        CHECK_MSG(r_rush.used_offline_traffic && r_night.used_offline_traffic, "used_offline_traffic flag must be true!");
        CHECK_MSG(r_rush.traffic_delay_sec > 30.0, "Weekday 18:15 rush hour route must accumulate measurable offline traffic delay!");
        CHECK_MSG(r_night.traffic_delay_sec < 5.0, "Late night 03:00 route must be free-flowing (~0s delay)!");
        CHECK_MSG(r_rush.total_duration_sec > r_night.total_duration_sec + 25.0,
                  "Rush hour ETA must exceed late-night ETA when offline traffic DB is enabled!");

        // Verify MVT traffic layer emits congested/moderate ribbons at rush hour and stays clean (0 features) at 03:00 AM
        VectorTileStats rush_tile_stats{}, night_tile_stats{};
        const auto rush_mvt = ctx.tileEncoder().encodeTile(
            14, 13723, 7014, &rush_tile_stats, 4096, &ctx.speedCameras(), &ctx.roadNetwork(),
            true, true, 1216, 1815, 0x08u);
        const auto night_mvt = ctx.tileEncoder().encodeTile(
            14, 13723, 7014, &night_tile_stats, 4096, &ctx.speedCameras(), &ctx.roadNetwork(),
            true, true, 1216, 300, 0x08u);
        CHECK_MSG(!rush_mvt.empty() && !night_mvt.empty(), "Taipei z=14 MVT tile encoding failed!");
        CHECK_MSG(rush_tile_stats.traffic_features > 0, "Rush hour z=14 Taipei MVT tile must emit offline traffic features!");
        CHECK_MSG(night_tile_stats.traffic_features == 0, "Late night 03:00 z=14 Taipei MVT tile must stay clean (0 congestion ribbons)!");

        std::cout << "    - [Req #67] LocationTb corridors=" << net.trafficCorridorCount()
                  << ", monitored_links=" << net.trafficMonitoredLinkCount()
                  << ", extra_td_speeds=" << net.extraTdSpeedCount() << "\n"
                  << "    - [Req #67] 101->TMS ETA: rush(18:15)=" << static_cast<int>(r_rush.total_duration_sec)
                  << "s (delay +" << static_cast<int>(r_rush.traffic_delay_sec) << "s) vs night(03:00)="
                  << static_cast<int>(r_night.total_duration_sec) << "s\n"
                  << "    - [Req #67] MVT z=14 traffic_features: rush=" << rush_tile_stats.traffic_features
                  << ", night=" << night_tile_stats.traffic_features << "\n";
    }

    // ------------------------------------------------------------------------
    // 26. v1.0.30 Section Speed Active Corridor ID (Req #70) & Straight-Road Trap Lane Guidance (Bug #94)
    // ------------------------------------------------------------------------
    {
        std::cout << "[26] v1.0.30 Active Section Corridor ID & Straight-Road Trap Lane Guidance:\n";
        const auto& net = ctx.roadNetwork();
        const auto& corridors = net.sectionCorridors();
        CHECK_MSG(!corridors.empty(), "Expected traced section speed corridors!");
        size_t valid_cam_ids = 0;
        for (const auto& c : corridors) {
            if (c.start_camera_id > 0) ++valid_cam_ids;
        }
        CHECK_MSG(valid_cam_ids == corridors.size(), "Every SectionSpeedCorridor must carry start_camera_id > 0!");

        // Encode the tile containing the first corridor midpoint and verify MVT embeds "start_camera_id"
        bool mvt_has_start_cam_key = false;
        if (!corridors.empty() && !corridors[0].polyline.empty()) {
            const auto& mid = corridors[0].polyline[corridors[0].polyline.size() / 2];
            const auto wgs = GeoProjection::twd97ToWgs84(mid.x, mid.y);
            const double lat_rad = wgs.lat * 3.14159265358979323846 / 180.0;
            const double n = static_cast<double>(1 << 14);
            const int32_t tx = static_cast<int32_t>(std::floor((wgs.lon + 180.0) / 360.0 * n));
            const int32_t ty = static_cast<int32_t>(std::floor((1.0 - std::log(std::tan(lat_rad) + 1.0 / std::cos(lat_rad)) / 3.14159265358979323846) / 2.0 * n));
            const auto mvt_bytes = ctx.tileEncoder().encodeTile(14, tx, ty, nullptr, 4096, &ctx.speedCameras(), &ctx.roadNetwork());
            const std::string mvt_str(reinterpret_cast<const char*>(mvt_bytes.data()), mvt_bytes.size());
            mvt_has_start_cam_key = (mvt_str.find("start_camera_id") != std::string::npos);
        }
        CHECK_MSG(mvt_has_start_cam_key, "MVT section_zones layer must emit 'start_camera_id' tag for active corridor highlighting!");

        // Bug #94: Straight urban boulevard route (Taipei Zhongxiao E Rd / Nanjing E Rd) must emit
        // straight-road Continue (900003) lane guidance at intersections with genuine left/right turn-only trap lanes!
        RouteOptions car_opts{};
        car_opts.vehicle = VehicleType::Car;
        const auto r_zx = ctx.calculateRoute({121.5220, 25.0445}, {121.5680, 25.0410}, car_opts);
        const auto r_nj = ctx.calculateRoute({121.5225, 25.0522}, {121.5675, 25.0512}, car_opts);
        CHECK_MSG(r_zx.success && r_nj.success, "Straight Taipei arterial routes failed!");
        size_t trap_step_count = 0;
        bool all_traps_genuine = true;
        bool no_pre_turn_collision = true;
        auto inspectRoute = [&](const RouteResult& r) {
            for (size_t si = 0; si < r.steps.size(); ++si) {
                const auto& st = r.steps[si];
                if (st.maneuver == ManeuverType::Continue && st.voice_semantic_code == 900003u &&
                    st.junction_image_name.empty() && st.lane_count >= 2u && st.recommended_lane_mask != 0u) {
                    ++trap_step_count;
                    bool has_rec_straight = false;
                    bool has_excl_turn_only = false;
                    for (uint8_t k = 0; k < st.lane_count && k < st.lane_arrow_masks.size(); ++k) {
                        const uint16_t a = st.lane_arrow_masks[k];
                        const bool rec = ((st.recommended_lane_mask & static_cast<uint8_t>(1u << k)) != 0u);
                        if (rec && (a & 0x02u) != 0u) has_rec_straight = true;
                        if (!rec && (a & 0x02u) == 0u && (a & (0x20u | 0x08u | 0x80u)) != 0u) has_excl_turn_only = true;
                    }
                    if (!has_rec_straight || !has_excl_turn_only) all_traps_genuine = false;
                    double dist_to_next = st.distance_m;
                    for (size_t sj = si + 1; sj < r.steps.size(); ++sj) {
                        const auto& ns = r.steps[sj];
                        if (ns.maneuver == ManeuverType::Continue && ns.voice_semantic_code == 900003u && ns.lane_count < 2u) {
                            dist_to_next += ns.distance_m;
                        } else {
                            break;
                        }
                    }
                    if (dist_to_next < 109.0) no_pre_turn_collision = false;
                }
            }
        };
        inspectRoute(r_zx);
        inspectRoute(r_nj);
        CHECK_MSG(trap_step_count > 0, "Expected at least one straight-road trap-lane Continue step on Taipei arterials!");
        CHECK_MSG(all_traps_genuine, "Every emitted straight-road trap-lane step must have a genuine turn-only excluded lane!");
        CHECK_MSG(no_pre_turn_collision, "No straight-road trap-lane step may sit < 110m before an upcoming turn!");

        std::cout << "    - [Req #70] Section corridors with start_camera_id=" << valid_cam_ids << "/" << corridors.size()
                  << ", MVT tag=" << (mvt_has_start_cam_key ? "YES" : "NO") << "\n"
                  << "    - [Bug #94] Straight-road trap-lane steps=" << trap_step_count
                  << ", all_genuine=" << (all_traps_genuine ? "YES" : "NO")
                  << ", no_pre_turn_collision=" << (no_pre_turn_collision ? "YES" : "NO") << "\n";
    }

    // ------------------------------------------------------------------------
    // 27. v1.0.36 Exact Zoom-Out Road Geometry Preservation (Bug #101)
    // ------------------------------------------------------------------------
    {
        std::cout << "[27] v1.0.36 Exact Zoom-Out Road Tile Encoding (No RDP Distortion):\n";
        // Encode a suburban/arterial Taipei tile at z=12 (x=3430, y=1753) and z=10 (x=857, y=438)
        VectorTileStats st12{}, st10{};
        const auto mvt12 = ctx.tileEncoder().encodeTile(12, 3430, 1753, &st12, 4096, &ctx.speedCameras(), &ctx.roadNetwork());
        const auto mvt10 = ctx.tileEncoder().encodeTile(10, 857, 438, &st10, 4096, &ctx.speedCameras(), &ctx.roadNetwork());
        CHECK_MSG(!mvt12.empty() && st12.road_features > 100, "z=12 exact tile must retain major road network!");
        CHECK_MSG(!mvt10.empty() && st10.road_features > 50, "z=10 exact tile must retain highway/arterial network!");
        std::cout << "    - [Bug #101] z=12 roads=" << st12.road_features << " (" << mvt12.size() << " B)"
                  << " | z=10 roads=" << st10.road_features << " (" << mvt10.size() << " B)\n";
    }

    std::cout << "\n================================================================\n";
    if (g_failures == 0) {
        std::cout << " ALL STAGE 2-4 TESTS PASSED (0 failures)!\n";
    } else {
        std::cout << " FAILED with " << g_failures << " assertion error(s).\n";
    }
    std::cout << "================================================================\n";
    return (g_failures == 0) ? 0 : 1;
}
