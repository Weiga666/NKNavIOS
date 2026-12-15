#pragma once
#include "NKMapCore/RoadNetwork.hpp"
#include <cstdint>
#include <string>
#include <vector>

namespace nkmap {

struct RouteOptions {
    VehicleType vehicle = VehicleType::Car;
    bool avoid_tolls = false;             // 避開收費道路
    bool fewer_traffic_lights = false;    // 少紅綠燈優先 (整合 TrafficLight.dat)
    bool avoid_narrow_alleys = false;     // 避開極窄小巷 (整合 net.width)
    bool unlock_bigbike_freeway = false;  // 大型重機國道路權解鎖開關
    RoadLayerFilter start_layer = RoadLayerFilter::Auto;
    bool has_origin_heading = false;      // 若提供車頭方向，避免逆向出發或違規迴轉 (DEF-02)
    double origin_heading_deg = 0.0;
    // Bug #23 Fix: Reroute mode adds reaction runway buffer and strongly deters U-turns unless detour delta is large
    bool is_reroute = false;
    double reroute_buffer_m = 0.0;
    // Optional explicit evaluation time for time-windowed TNetNoTurn / net.td & Offline Traffic rules (defaults to local wall clock)
    bool has_eval_time = false;
    uint16_t eval_mmdd = 101;
    uint16_t eval_hhmm = 1200;
    uint8_t eval_weekday_bit = 0x7Fu;
    // v1.0.29 (Req #67): Integrate offline LocationTb.dat traffic speeds into A* cost & ETA calculation
    bool use_offline_traffic = true;
};

enum class ManeuverType : uint8_t {
    Depart = 0,
    Continue = 1,
    SlightRight = 2,
    TurnRight = 3,
    SharpRight = 4,
    SlightLeft = 5,
    TurnLeft = 6,
    SharpLeft = 7,
    UTurn = 8,
    TwoStageLeftTurn = 9, // 台灣白牌機車兩段式左轉 (HookTurnInfo.dat)
    EnterRamp = 10,
    EnterTunnel = 11,
    Arrive = 12,
    EnterRampLeft = 13,   // Bug #28: 左側匝道 / 左出匯流
    EnterRoundabout = 14  // Bug #28: 進入圓環
};

struct RouteStep {
    ManeuverType maneuver = ManeuverType::Continue;
    std::string road_name;
    std::string junction_image_name;      // Matches EntryImg800_480.uib (from Entryinfo.dat)
    double distance_m = 0.0;
    double duration_sec = 0.0;
    Wgs84Coord location{};
    uint32_t polyline_vertex_index = 0;   // Exact index in RouteResult.geometry (DEF-04)
    uint32_t voice_semantic_code = 0;     // Maps directly to SOUND.GSD / 41-slot VoicePackKit!
    bool is_elevated = false;
    bool is_tunnel = false;
    uint32_t junction_end_vertex_index = 0; // Bug #2B: Clear compound Entryinfo.dat popup after final fork vertex
    bool has_traffic_light = false;         // New Req #10: True if turn intersection is signalized (TrafficLight.dat)
    uint8_t road_frc = 5;                   // Bug #19: Outgoing road FRC (0=Freeway, 1=Expressway, >=2 local)
    uint8_t lane_count = 0;                 // New Req #11: Approach lane count (>=2 for multi-lane guidance)
    uint8_t recommended_lane_mask = 0;      // New Req #11: Bit 0 = leftmost lane .. bit (lane_count-1) = rightmost
    bool enters_fast_lane = false;          // New Req #17: True if maneuver turns/merges into a fast lane (facil_type == 12)
    bool enters_slow_lane = false;          // New Req #17: True if maneuver turns/merges into a slow lane (facil_type == 13)
    bool is_first_intersection_after_signal = false; // Voice Spec S3: True if non-signalized turn is first intersection after a signal
    uint8_t roundabout_exit_number = 0;     // Bug #69: 1-based distinct road-name exit index when entering a roundabout
    bool is_roundabout_exit = false;        // Bug #69: True for the explicit exit-roundabout maneuver step
    // v1.0.22 Integrated MAP datasets:
    std::string signpost_text;              // NET/SignpostInfo.dat: Official overhead highway/arterial signpost (e.g. "288 新營｜北門 學甲")
    uint8_t signpost_board_style = 0;       // 0=none, 1=freeway_green, 2=expressway_blue_red, 3=arterial_blue
    std::string real_image_day;             // NET/RealImage.dat: Day junction photo filename (_D_)
    std::string real_image_night;           // NET/RealImage.dat: Night junction photo filename (_N_)
    std::vector<uint16_t> lane_arrow_masks; // NET/LaneT.dat + LaneCon.dbz: Per-lane arrow direction bitmasks (0x02=straight, 0x08=right, 0x20=left)
};

struct RouteResult {
    bool success = false;
    VehicleType vehicle = VehicleType::Car;
    double total_distance_m = 0.0;
    double total_duration_sec = 0.0;
    uint32_t traffic_light_count = 0;
    uint32_t hook_turn_count = 0;
    std::vector<uint32_t> link_ids;
    std::vector<Wgs84Coord> geometry;
    std::vector<RouteStep> steps;
    double compute_time_ms = 0.0;
    std::vector<uint32_t> traffic_light_vertex_indices; // New Req #10: Sorted deduplicated traffic-light vertices along route
    // Req #99 (v1.0.54 — Option A): Deduplicated vertices of unsignalized intersections having a legally turnable
    // left or right cross-street, so P2 holds until clearing an intervening same-side unsignalized intersection!
    std::vector<uint32_t> unsignalized_left_turn_vertex_indices;
    std::vector<uint32_t> unsignalized_right_turn_vertex_indices;
    // v1.0.29 (Req #67): Offline Traffic DB route summary
    double traffic_delay_sec = 0.0;
    double traffic_moderate_m = 0.0;
    double traffic_congested_m = 0.0;
    bool used_offline_traffic = false;
};

class Router {
public:
    explicit Router(const RoadNetwork& network) noexcept : net_(network) {}

    RouteResult computeRoute(Wgs84Coord origin, Wgs84Coord destination, const RouteOptions& opts) const;

private:
    double edgeCostSeconds(uint32_t global_link_id, const CompactLink& cl, bool forward_se,
                           const RouteOptions& opts,
                           uint16_t eval_mmdd, uint16_t eval_hhmm, uint8_t eval_wday_bit) const noexcept;

    const RoadNetwork& net_;
};

} // namespace nkmap
