#pragma once
#include "NKMapCore/FourKzVfs.hpp"
#include "NKMapCore/GeoProjection.hpp"
#include "NKMapCore/MappedFile.hpp"
#include <cstdint>
#include <filesystem>
#include <optional>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace nkmap {

enum class VehicleType : uint8_t {
    Car = 0,        // 汽車 (Bit 0 = 0x001)
    BigBike = 1,    // 大型重機 >=250cc 黃/紅牌 (Bit 1 = 0x002)
    Scooter = 2     // 普通機車 <250cc 白/綠牌 (Bit 2 = 0x004)
};

enum class RoadLayerFilter : uint8_t {
    Auto = 0,        // 自動依感測器/演算法匹配
    ElevatedOnly = 1,// 強制鎖定高架道路
    SurfaceOnly = 2, // 強制鎖定平面道路
    FastLaneOnly = 3,// 強制鎖定快車道
    SlowLaneOnly = 4 // 強制鎖定慢車道
};

// Item #5 Refinement: Available nearby parallel lane/layer target for bottom road-strip switcher
struct ParallelRoadOption {
    RoadLayerFilter target_filter = RoadLayerFilter::Auto;
    uint32_t global_link_id = 0;
    std::string label;      // e.g. "高架道路", "平面道路", "快車道", "慢車道"
    std::string road_name;  // e.g. "仁愛路四段"
    double distance_m = 0.0;
    bool is_current = false;
};

struct MeshMeta {
    int32_t min_x = 0, min_y = 0, max_x = 0, max_y = 0;
    uint32_t link_count = 0;
    uint32_t link_offset = 0;     // Offset within net.r
    uint32_t node_count = 0;
    uint32_t node_offset = 0;     // Offset within net.r
    uint32_t clink_offset = 0;    // Offset within net.r (attr + adj + degree + turn bits)
    uint32_t noturn_se_count = 0; // Total 44-byte TNetNoTurn records (lengths 2..8) in SE table
    uint32_t noturn_se_offset = 0;// Offset within net.r (+0x54)
    uint32_t geom_offset = 0;     // Offset within net.r
    uint32_t global_link_base = 0;
    uint32_t global_node_base = 0;
};

struct TimeDomainRule {
    uint16_t start_mmdd = 101;
    uint16_t end_mmdd = 1231;
    uint16_t start_hhmm = 0;
    uint16_t end_hhmm = 2400;
};

// Bug #4 Fix: Exact 2..8-link TNetNoTurn rule decoded from net.r (+0x54 SE table),
// stored in REAL FORWARD TRAVEL ORDER: states[0] -> states[1] -> ... -> states[length-1],
// where each directed state is `(global_link_id << 1) | (forward_se ? 0u : 1u)`.
struct MultiLinkNoTurnRule {
    uint32_t states[8]{};
    uint16_t td_ids[4]{};
    uint8_t length = 0;                 // 2..8
    uint8_t days_mask = 0x7Fu;          // Bitmask of active weekdays (0x7F = every day)
    uint16_t vehicle_prohibit_mask = 0; // bit0=Car, bit1=BigBike, bit2=Scooter (1 = prohibited)
};

// Bug #16 Fix: Exact road-link-bound and direction-bound enforcement camera from network.dbz -> net.camera
struct NetCameraRecord {
    int32_t camera_id = 0;
    int32_t x = 0;                  // TWD97 Easting (meters)
    int32_t y = 0;                  // TWD97 Northing (meters)
    uint32_t global_link_id = 0;
    uint16_t dist_along_link_m = 0; // Distance from link travel start along link
    uint16_t zone_length_m = 0;     // Traced corridor length for b12==4 Section Speed Start
    uint8_t cam_type = 0;           // 0=Fixed, 1=Mobile, 2=PureRedLight, 3=RedLight+Speed, 4=SectionStart, 5=SectionEnd, 6=AI Tech
    uint8_t speed_limit_kmh = 0;
    bool forward_se = true;         // true: SE (u->v, dir_bit==1), false: ES (v->u, dir_bit==0)
    int32_t end_camera_id = 0;      // Req #18: Matching Section Speed End Gate camera_id (0 if none)
    std::string road_name;          // Req #20: Road name of links_[global_link_id]
    uint64_t tech_flags = 0;        // Bug #61: Exact 64-bit AI tech-enforcement bitmask from net.camera tail
    uint8_t tech_item_count = 0;    // Number of active violation items decoded from net.camera AI dictionary
    std::string tech_items_text;    // Joined official UTF-8 violation names (e.g. "車輛未禮讓行人")
};

struct AiCameraTypeItem {
    uint64_t bitmask = 0;
    uint32_t setting_group_id = 0;
    uint16_t vehicle_filter_mode = 0;
    uint16_t vehicle_mask = 0;
    std::string name;
};

// Item #11 Enhancement + v1.0.30 (Req #70): Traced road-network corridor for a real Section Speed Enforcement zone (b12==4 -> b12==5)
struct SectionSpeedCorridor {
    int32_t start_camera_id = 0;
    uint8_t speed_limit_kmh = 0;
    uint16_t length_m = 0;
    int32_t min_x = 0, min_y = 0, max_x = 0, max_y = 0;
    std::vector<Twd97Coord> polyline;
};

struct NetCameraMatch {
    NetCameraRecord camera;
    double distance_m = 0.0;
};

struct RouteJunctionMatch {
    std::string image_name;
    size_t start_link_idx = 0;
    size_t end_link_idx = 0;
};

struct LaneGuidanceResult {
    uint8_t lane_count = 0;                 // Total approach lanes (>=2 when multi-lane data exists)
    uint8_t recommended_mask = 0;           // Bit 0 = leftmost lane .. bit (lane_count-1) = rightmost lane
    std::array<uint16_t, 8> lane_arrows{};  // Bug #92: Authentic per-lane arrow bitmasks directly from LaneCon.dbz (0x02=Straight, 0x08=Right, 0x20=Left, 0x80=UTurn)
    bool rightmost_lane_only_same_through = false; // True when rightmost lane only connects straight to the same link as (lane_count-2)
};

// v1.0.22: Parsed NET/rpcost.ini official Naviking routing cost tuning parameters
struct RpcostConfig {
    float turn_cost_sec = 10.0f;
    float uturn_cost_sec = 60.0f;
    float reroute_uturn_cost_dist_m = 100.0f;
    float reroute_uturn_cost_add_sec = 115.0f;
    float add_cost_freeway_exit_sec = 120.0f;
    float add_cost_enter_service_area_sec = 300.0f;
    float heuristic_speed_kmh = 200.0f;
    float heuristic_speed_scooter_kmh = 120.0f;
    float no_highway_mode_speed_kmh = 10.0f;
    bool loaded_from_file = false;
};

// v1.0.22: NET/SignpostInfo.dat matched highway/arterial overhead direction signpost
struct SignpostMatch {
    std::string exit_label;       // e.g. "288 新營" (high 16-bit string index if present)
    std::string destination_text; // e.g. "北門 學甲" / "國3 新化"
    std::string combined_text;    // Formatted single-line display string
    uint8_t board_style = 0;      // 1=freeway_green, 2=expressway_red_blue, 3=arterial_blue
};

// v1.0.22: NET/RealImage.dat Day/Night/Overlay complex junction photo record
struct RealImageMatch {
    std::string day_png;
    std::string overlay_png;
    std::string night_png;
};

// v1.0.22: NET/HSRInfo.dat active freeway open-shoulder status
struct OpenShoulderInfo {
    bool is_open_now = false;
    uint16_t speed_limit_kmh = 60;
    float length_m = 0.0f;
    std::string hours_label; // e.g. "06:00-20:00"
};

// v1.0.22: NET/RoadkillInfo.dat approaching wildlife/roadkill hazard
struct RoadkillMatch {
    uint32_t id = 0;
    double distance_m = 0.0;
};

// v1.0.22: network.dbz -> net.highway upcoming interchange / service area
struct HighwayFacilityMatch {
    std::string name; // e.g. "國1-下營系統交流道-北上出口"
    std::string code;
    double distance_m = 0.0;
};

// v1.0.29 (Req #67): Offline Traffic Database (MAP/NET/LocationTb.dat + net.roadid + net.extra + TPEG_GetLOS)
struct TrafficLinkStatus {
    uint8_t speed_kmh = 0;     // Estimated / time-domain traffic speed (km/h)
    uint8_t freeflow_kmh = 0;  // Reference posted / free-flow speed (km/h)
    uint8_t los = 0;           // 0=unknown, 1=Smooth, 3=Moderate, 4=Slow, 5=Congested (exact libKwEngine TPEG_GetLOS)
    bool is_monitored = false; // True if link belongs to one of the 6,874 LocationTb.dat TMC/VD corridors
};

struct TimeDomainSpeedOverride {
    uint32_t global_link_id = 0;
    bool forward_se = true;
    uint8_t speed_kmh = 0;
    uint16_t start_mmdd = 101;
    uint16_t end_mmdd = 1231;
    uint16_t start_hhmm = 0;
    uint16_t end_hhmm = 2400;
    uint16_t weekday_mask = 0x7Fu;
};

// Compact 28-byte in-memory road edge for sub-40ms full-Taiwan Bidirectional A*
struct CompactLink {
    uint32_t u_node = 0;          // Unified global start node ID
    uint32_t v_node = 0;          // Unified global end node ID
    uint32_t rname_idx = 0;       // Road name index in net.rname
    uint32_t geom_offset = 0;     // Byte offset within mesh geom section
    uint16_t mesh_id = 0;
    uint16_t local_link_id = 0;
    uint16_t length_m = 0;
    uint16_t allow_mask = 0;      // 14-bit vehicle allow mask (bit0=Car, bit1=BigBike, bit2=Scooter)
    uint8_t speed_se = 0;         // Forward speed limit (km/h)
    uint8_t speed_es = 0;         // Reverse speed limit (km/h)
    uint8_t frc = 0;              // Functional road class (0=Freeway, 1=Expressway, 2=Provincial...)
    uint8_t flags = 0;            // bit0=allow_se, bit1=allow_es, bit2=elevated, bit3=tunnel, bit4=ramp, bit5=geom3d, bit6=tl_se, bit7=tl_es
    uint8_t width_dm = 0;         // Road width class from net.width
    uint8_t facil_type = 0;       // Bits 0..4: raw 5-bit facility code; Bit 7 (0x80): touches National Freeway (frc==0)

    bool allowSE() const noexcept { return (flags & 0x01) != 0; }
    bool allowES() const noexcept { return (flags & 0x02) != 0; }
    bool isElevated() const noexcept { return (flags & 0x04) != 0; }
    bool isTunnel() const noexcept { return (flags & 0x08) != 0; }
    bool isRamp() const noexcept { return (flags & 0x10) != 0; }
    bool isGeom3D() const noexcept { return (flags & 0x20) != 0; }
    bool hasTrafficLightSE() const noexcept { return (flags & 0x40) != 0; }
    bool hasTrafficLightES() const noexcept { return (flags & 0x80) != 0; }
    uint8_t rawFacilityCode() const noexcept { return facil_type & 0x1Fu; }
    bool isFastLane() const noexcept { return rawFacilityCode() == 12; }
    bool isSlowLane() const noexcept { return rawFacilityCode() == 13; }
    bool isRoundabout() const noexcept { return rawFacilityCode() == 7; }
    bool isUnderpass() const noexcept { return rawFacilityCode() == 3; }
    bool isTrueTunnel() const noexcept { return rawFacilityCode() == 6; }
    bool isFreewayOrFreewayRamp() const noexcept { return frc == 0 || (facil_type & 0x80u) != 0; }

    bool isVehicleAllowed(VehicleType vt, bool unlock_bigbike_freeway = false) const noexcept {
        switch (vt) {
            case VehicleType::Car:
                return (allow_mask & 0x001) != 0;
            case VehicleType::BigBike:
                if ((allow_mask & 0x002) != 0) return true;
                // DEF-03 fix: ONLY unlock National Freeway (frc==0) and true freeway interchange ramps,
                // never urban car-only underpasses or bus-only lanes!
                if (unlock_bigbike_freeway && isFreewayOrFreewayRamp() && (allow_mask & 0x001) != 0) return true;
                return false;
            case VehicleType::Scooter:
                return (allow_mask & 0x004) != 0;
        }
        return false;
    }
};

struct GlobalNode {
    int32_t x = 0;
    int32_t y = 0;
    uint32_t adj_begin = 0;
    uint32_t adj_end = 0;
};

struct DirectedEdge {
    uint32_t global_link_id = 0;
    uint32_t to_node = 0;
    bool forward_se = true; // true: u->v (SE), false: v->u (ES)
};

struct RoadSnapResult {
    uint32_t global_link_id = 0;
    uint16_t mesh_id = 0;
    uint16_t local_link_id = 0;
    uint16_t link_length_m = 0;
    Twd97Coord projected_pt{};
    Wgs84Coord snapped_wgs84{};
    double distance_m = 0.0;
    double match_score = 0.0;         // Bug #17: Raw geometric + heading score before hysteresis bonus
    double fraction_along_link = 0.0; // [0.0, 1.0] arc-length ratio from u_node to v_node
    bool snapped_forward_se = true;   // Best matching travel direction along link
    double road_heading_deg = 0.0;    // Local road tangent heading in travel direction [0, 360)
    std::string road_name;
    std::string lane_label;           // Item #5: "快車道", "慢車道", "高架道路", "地下道", "隧道", "橋下平面", or ""
    std::string nearby_doorplate;     // Item #5: Nearest real doorplate from addr.dbz net2hn (e.g. "112號")
    uint8_t speed_limit_kmh = 0;
    bool is_elevated = false;
    bool is_ramp = false; // Bug #128 (v1.0.55): Ground-level on/off ramp flag so surface <-> ramp barriers match elevated barriers
    bool is_tunnel = false;
    bool has_parallel_elevated_or_surface = false; // Triggers Smart Liquid Glass [高架 ⇅ 平面] capsule!
    bool is_wrong_way = false; // Bug #25: True only if fallback snapped to an opposite-direction one-way carriageway
    std::string route_number;      // Req #19: Numbered Taiwan highway/provincial/city route (e.g. "國道1號", "台61線") or ""
    std::string route_direction;   // Req #19: Travel direction on numbered route ("北上", "南下", "東向", "西向") or ""
    double route_mileage_km = -1.0; // Req #19: Interpolated RoadMileageInfo.dat km post (< 0 if unavailable)
    // v1.0.22 Integrated MAP datasets:
    std::string admin_district;             // DB/pNavi.adm: Exact county + district (e.g. "台北市信義區")
    float height_limit_m = 0.0f;            // net.extra (type==1): Overhead clearance limit in meters (0 = none)
    bool open_shoulder_active = false;      // NET/HSRInfo.dat: True if currently inside an active freeway open-shoulder window
    uint16_t open_shoulder_speed_kmh = 0;   // NET/HSRInfo.dat: Open-shoulder speed limit (typically 60 km/h)
    std::string open_shoulder_hours;        // NET/HSRInfo.dat: Active schedule window (e.g. "06:00-20:00")
    bool roadkill_hazard_ahead = false;     // NET/RoadkillInfo.dat: Wildlife hazard within 350m ahead
    double roadkill_distance_m = 0.0;       // NET/RoadkillInfo.dat: Distance to hazard point
    std::string next_highway_facility_name; // net.highway: Next interchange / service area ahead
    double next_highway_facility_dist_m = 0.0;
};

class RoadNetwork {
public:
    bool open(const std::filesystem::path& map_root_dir);
    void close();

    bool isOpen() const noexcept { return loaded_; }
    size_t meshCount() const noexcept { return meshes_.size(); }
    size_t linkCount() const noexcept { return links_.size(); }
    size_t nodeCount() const noexcept { return nodes_.size(); }
    size_t hookTurnCount() const noexcept { return hook_turn_keys_.size(); }
    size_t junctionImageCount() const noexcept { return junction_record_count_; }
    size_t multiLinkNoTurnCount() const noexcept { return noturn_rules_.size(); }
    size_t netCameraCount() const noexcept { return net_cameras_.size(); }
    size_t sectionSpeedCorridorCount() const noexcept { return section_corridors_.size(); }
    // v1.0.22 Diagnostics for newly integrated datasets
    size_t signpostCount() const noexcept { return signposts_.size(); }
    size_t laneTemplateCount() const noexcept { return lane_templates_.size(); }
    size_t realImageCount() const noexcept { return real_image_record_count_; }
    size_t roadkillCount() const noexcept { return roadkill_zones_.size(); }
    size_t hsrZoneCount() const noexcept { return hsr_zones_.size(); }
    size_t highwayFacilityCount() const noexcept { return highway_facilities_.size(); }
    size_t extraAttrCount() const noexcept { return extra_height_limits_.size() + extra_weight_limits_.size(); }
    size_t routeNumberNameCount() const noexcept { return rno_names_.size(); }
    size_t ipcBitsetBytes() const noexcept { return ipc_bits_se_.size() + ipc_bits_es_.size(); }
    size_t linkGroupCount() const noexcept { return link_groups_.size(); }
    size_t trafficCorridorCount() const noexcept { return traffic_corridor_count_; }
    size_t trafficMonitoredLinkCount() const noexcept { return traffic_monitored_links_; }
    size_t extraTdSpeedCount() const noexcept { return extra_td_speeds_.size(); }
    const RpcostConfig& rpcost() const noexcept { return rpcost_; }

    const CompactLink& link(uint32_t global_link_id) const noexcept { return links_[global_link_id]; }
    const GlobalNode& node(uint32_t node_id) const noexcept { return nodes_[node_id]; }
    const std::vector<DirectedEdge>& adjEdges() const noexcept { return adj_edges_; }
    const std::vector<NetCameraRecord>& netCameras() const noexcept { return net_cameras_; }
    const std::vector<AiCameraTypeItem>& aiCameraTypeItems() const noexcept { return ai_camera_items_; }
    const std::vector<SectionSpeedCorridor>& sectionCorridors() const noexcept { return section_corridors_; }

    std::string roadName(uint32_t rname_idx) const;
    std::vector<Twd97Coord> linkPolyline(uint32_t global_link_id) const;

    // Check if leaving (mesh_id, local_link_id, forward_se) requires a Taiwan Scooter Two-Stage Left Turn
    bool hasHookTurn(uint16_t mesh_id, uint16_t local_link_id, bool forward_se) const noexcept;

    // Lookup 800x480 junction view PNG name (in EntryImg800_480.uib) when transitioning in_link -> out_link
    std::string findJunctionImage(uint32_t in_global_link, bool in_forward_se,
                                  uint32_t out_global_link, bool out_forward_se) const;

    // Bug #2 Fix: Exact Entryinfo.dat full-sequence matching (10,680 fixed + 40 extended records,
    // verified pids[0..N-1] approach-to-exit order at offset 8).
    std::string findJunctionImageForRoute(const std::vector<uint32_t>& route_links, size_t exit_idx) const;
    std::vector<RouteJunctionMatch> findAllJunctionMatchesForRoute(const std::vector<uint32_t>& route_links) const;

    // Bug #29 + Bug #92 Fix: Real exit-node-filtered LaneCon.dbz lane-connectivity & per-lane arrow query
    LaneGuidanceResult queryLaneGuidance(uint32_t in_global_link,
                                         const uint32_t* next_global_links,
                                         size_t next_count,
                                         int8_t in_forward_se_hint = -1) const;

    // Bug #11 Fix: Collect deduplicated traffic-light intersection TWD97 coordinates inside a bounding box
    std::vector<Twd97Coord> collectTrafficLightsInTwd97Box(const Twd97Box& box) const;

    // Bug #8 Fix: Collect roundabout links (facil_type == 7) inside a TWD97 box for seamless MVT rendering
    std::vector<uint32_t> collectRoundaboutLinksInTwd97Box(const Twd97Box& box) const;

    // Bug #16 Fix: Collect net.camera records inside a TWD97 box for MVT camera layer
    std::vector<NetCameraRecord> collectNetCamerasInTwd97Box(const Twd97Box& box) const;
    std::optional<NetCameraRecord> findNetCameraById(int32_t camera_id) const noexcept;

    // Req #19: Highway mileage marker lookup & numbered route badge/direction helpers
    double lookupMileageKm(uint32_t global_link_id, double fraction_along_link) const noexcept;
    void deriveRouteNumberAndDirection(uint32_t global_link_id,
                                       double travel_heading_deg,
                                       std::string& out_route_number,
                                       std::string& out_direction) const;

    // v1.0.22 Integrated MAP dataset queries:
    std::optional<SignpostMatch> findSignpostForRouteStep(const std::vector<uint32_t>& state_seq, size_t step_idx) const;
    std::vector<uint16_t> resolveLaneArrowMasks(uint8_t lane_count, uint8_t recommended_mask, uint8_t maneuver_raw) const;
    std::optional<RealImageMatch> findRealImage(uint32_t in_global_link, uint32_t out_global_link) const;
    std::optional<RoadkillMatch> findRoadkillAhead(uint32_t start_link_id, bool forward_se,
                                                   double fraction_along_link, double lookahead_m = 350.0) const;
    std::optional<OpenShoulderInfo> queryOpenShoulder(uint32_t global_link_id, bool forward_se,
                                                      uint16_t mmdd, uint16_t hhmm, uint8_t weekday_bit) const;
    std::optional<HighwayFacilityMatch> findUpcomingHighwayFacility(uint32_t start_link_id, bool forward_se,
                                                                    double fraction_along_link,
                                                                    double lookahead_m = 3500.0) const;
    float linkHeightLimitMeters(uint32_t global_link_id) const noexcept;
    std::string linkRouteNumberBadge(uint32_t global_link_id) const;
    uint8_t linkGroupId(uint32_t global_link_id) const noexcept;
    bool hasIpcFlag(uint32_t global_link_id, bool forward_se) const noexcept;

    // v1.0.29 (Req #67): Offline Traffic Database queries (LocationTb.dat + net.roadid + net.extra + TPEG_GetLOS)
    static uint8_t classifyTrafficLOS(uint8_t speed_kmh, uint8_t max_speed_kmh, uint8_t frc) noexcept;
    TrafficLinkStatus queryOfflineTraffic(uint32_t global_link_id, bool forward_se,
                                          uint16_t mmdd, uint16_t hhmm, uint8_t weekday_bit) const noexcept;
    std::vector<uint32_t> collectTrafficLinksInTwd97Box(const Twd97Box& box, int zoom) const;

    // Bug #16 Fix: Strictly road-link & direction-bound approaching cameras along an active route
    std::vector<NetCameraMatch> findCamerasAlongRoute(
        uint32_t current_link_id,
        bool current_forward_se,
        double fraction_along_link,
        const std::vector<uint32_t>& route_links,
        size_t start_route_idx,
        double lookahead_m = 850.0) const;

    // Bug #16 Fix: Strictly road-link, lane-class (快/慢車道, 高架/平面), & direction-bound approaching cameras in Cruise mode
    std::vector<NetCameraMatch> findCamerasAlongRoadCorridor(
        uint32_t start_link_id,
        bool start_forward_se,
        double fraction_along_link,
        double lookahead_m = 850.0) const;

    // Item #5 Helper: Find nearby parallel links sharing the same road name (so fast-lane snapping finds adjacent slow-lane doorplates)
    std::vector<uint32_t> findParallelSameNameLinks(uint32_t global_link_id, double x_m, double y_m, double radius_m = 55.0) const;

    // Check if a turn from in_global_link -> out_global_link at shared_node is prohibited by net.r clink static matrix
    bool isTurnProhibited(uint32_t in_global_link, uint32_t out_global_link, uint32_t via_node) const noexcept;

    // Bug #4 Fix: Exact multi-link (2..8 links), vehicle-type, and net.td time-domain turn prohibition checks
    bool isTimeDomainActive(uint16_t td_id, uint16_t mmdd, uint16_t hhmm) const noexcept;
    bool isRuleActiveForVehicleAndTime(const MultiLinkNoTurnRule& rule, VehicleType vt,
                                       uint16_t mmdd, uint16_t hhmm, uint8_t weekday_bit) const noexcept;
    bool isForwardSequenceProhibited(uint32_t next_state,
                                     const uint32_t* rev_prev_states, size_t prev_count,
                                     VehicleType vt, uint16_t mmdd, uint16_t hhmm, uint8_t weekday_bit) const noexcept;
    bool isBackwardSequenceProhibited(uint32_t prev_state,
                                      const uint32_t* fwd_next_states, size_t next_count,
                                      VehicleType vt, uint16_t mmdd, uint16_t hhmm, uint8_t weekday_bit) const noexcept;
    bool hasProhibitedSubsequence(const uint32_t* states, size_t count,
                                  VehicleType vt, uint16_t mmdd, uint16_t hhmm, uint8_t weekday_bit) const noexcept;

    // Bug #17 Fix: Check whether two links are identical, share a node, or connect through a short <=45m intersection link
    bool areLinksTopologicallyConnected(uint32_t link_a, uint32_t link_b) const noexcept;

    // Bug #128 (v1.0.55): Directed forward connectivity (prev_head -> next_tail, or 1-hop legally drivable <=45m forward link).
    // Prevents diverging fork siblings sharing only the behind-you tail node (e.g. surface road vs adjacent on-ramp)
    // from receiving fake topological continuity or active-route magnetism!
    bool areLinksForwardConnected(uint32_t prev_link_id, bool prev_forward_se,
                                  uint32_t next_link_id, bool next_forward_se) const noexcept;

    // Spatial road snapping with polyline curve projection, heading disambiguation, HMM hysteresis & layer lock (DEF-01 & Bug #17)
    std::optional<RoadSnapResult> snapToRoad(double x_m, double y_m,
                                             VehicleType vt,
                                             RoadLayerFilter layer_filter = RoadLayerFilter::Auto,
                                             double max_search_radius_m = 250.0,
                                             std::optional<double> heading_deg = std::nullopt,
                                             bool unlock_bigbike_freeway = false,
                                             std::optional<uint32_t> previous_link_id = std::nullopt,
                                             const std::unordered_set<uint32_t>* active_route_links = nullptr) const;

    // Item #5 Refinement: Collect nearby parallel lane/layer switch options (快車道/慢車道/高架道路/平面道路)
    std::vector<ParallelRoadOption> collectParallelRoadOptions(double x_m, double y_m,
                                                               VehicleType vt,
                                                               std::optional<double> heading_deg = std::nullopt,
                                                               bool unlock_bigbike_freeway = false,
                                                               std::optional<uint32_t> current_link_id = std::nullopt,
                                                               double search_radius_m = 40.0) const;

    // Collect top-K nearest valid links within radius (fallback when primary snap hits a one-way / time-restricted dead-end)
    std::vector<RoadSnapResult> collectCandidateSnaps(double x_m, double y_m,
                                                      VehicleType vt,
                                                      RoadLayerFilter layer_filter = RoadLayerFilter::Auto,
                                                      double max_search_radius_m = 160.0,
                                                      bool unlock_bigbike_freeway = false,
                                                      size_t max_candidates = 8) const;

private:
    bool loadHookTurns(const std::filesystem::path& path);
    bool loadEntryJunctionImages(const std::filesystem::path& path);
    bool loadTrafficLights(const std::filesystem::path& path, uint32_t total_links,
                           std::vector<uint8_t>& tl_bits);
    void loadTimeDomains();
    void loadMultiLinkNoTurns();
    void loadNetCameras();
    void loadRoadMileages(const std::filesystem::path& path);
    void buildSectionSpeedCorridors();
    bool loadLaneCon(const std::filesystem::path& path, uint32_t total_links);
    // v1.0.22 Integrated loaders:
    void loadRpcostConfig(const std::filesystem::path& path);
    void loadSignposts(const std::filesystem::path& path);
    void loadLaneTemplates(const std::filesystem::path& path);
    void loadRealImages(const std::filesystem::path& path);
    void loadRoadkillZones(const std::filesystem::path& path);
    void loadHsrOpenShoulders(const std::filesystem::path& path);
    void loadHighwayFacilities();
    void loadRouteNumbers(uint32_t total_links);
    void loadNetExtra();
    void loadIpcAndGroup(uint32_t total_links);
    void loadOfflineTrafficDb(const std::filesystem::path& location_tb_path, uint32_t total_links);

    FourKzVfs net_vfs_;
    FourKzVfs lanecon_vfs_{64};
    uint32_t net_r_vfs_offset_ = 0;
    std::vector<uint8_t> lc_bitset_;
    std::vector<uint32_t> lc_midx_;
    uint32_t lc_rec_cnt_ = 0;
    uint64_t lc_rec_base_ = 0;
    uint64_t lc_data_base_ = 0;
    std::vector<MeshMeta> meshes_;
    std::vector<CompactLink> links_;
    std::vector<GlobalNode> nodes_;
    std::vector<DirectedEdge> adj_edges_;

    // Packed static clink prohibited turn pairs: ((uint64_t)in_global_link << 32) | out_global_link
    std::unordered_set<uint64_t> prohibited_turns_;

    // Bug #4 Fix: net.td time-domain rules & full 2..8-link TNetNoTurn rules indexed by exit & entry directed states
    std::vector<TimeDomainRule> time_domains_;
    std::vector<MultiLinkNoTurnRule> noturn_rules_;
    std::unordered_map<uint32_t, std::vector<uint32_t>> noturn_by_exit_;
    std::unordered_map<uint32_t, std::vector<uint32_t>> noturn_by_entry_;

    // Bug #16 & #11 Fix: Link-bound net.camera records, directed-state index, 1km spatial grid & traced section corridors
    std::vector<NetCameraRecord> net_cameras_;
    std::vector<AiCameraTypeItem> ai_camera_items_;
    std::unordered_map<uint32_t, std::vector<uint32_t>> cameras_by_state_;
    std::unordered_map<int64_t, std::vector<uint32_t>> camera_grid_;
    std::vector<SectionSpeedCorridor> section_corridors_;

    // HookTurnInfo.dat packed PathId keys: (dir_es << 31) | (mesh_id << 16) | local_link_id
    std::unordered_set<uint32_t> hook_turn_keys_;

    struct EntryJunctionRecord {
        std::string image_name;
        std::vector<uint32_t> pids; // Ordered sequence of (mesh_id << 16 | local_link_id): approach pids[0] -> ... -> exit pids[N-1]
    };

    // Entryinfo.dat indexed by final transition pair ((uint64_t)pids[n-2] << 32 | pids[n-1]) -> candidate full sequences
    std::unordered_map<uint64_t, std::vector<EntryJunctionRecord>> junction_images_;
    // Also indexed by approach pids[0] for O(1) route scanning in exact CEntryInfoMng order
    std::unordered_map<uint32_t, std::vector<EntryJunctionRecord>> junction_images_by_start_;
    size_t junction_record_count_ = 0;

    // Spatial 1km hash grid: key = ((int64_t)gx << 32) | (uint32_t)gy -> list of global_link_ids
    std::unordered_map<int64_t, std::vector<uint32_t>> spatial_grid_;

    // Req #19: RoadMileageInfo.dat km posts keyed by global_link_id
    struct RoadMileageMark {
        float offset_from_u_m = 0.0f;
        uint16_t km_mark = 0;
    };
    std::unordered_map<uint32_t, std::vector<RoadMileageMark>> road_mileages_;

    // v1.0.22 Integrated MAP datasets storage:
    RpcostConfig rpcost_{};

    struct SignpostEntry {
        std::vector<uint32_t> states; // directed states (gl << 1) | (es ? 1 : 0)
        std::string exit_label;
        std::string destination_text;
        uint32_t sign_type = 0;
    };
    std::vector<SignpostEntry> signposts_;
    std::unordered_map<uint32_t, std::vector<uint32_t>> signposts_by_first_state_;

    struct LaneTemplateEntry {
        uint8_t lane_count = 0;
        uint16_t arrows[8]{};
    };
    std::vector<LaneTemplateEntry> lane_templates_;

    size_t real_image_record_count_ = 0;
    std::unordered_map<uint64_t, RealImageMatch> real_images_;

    struct RoadkillEntry {
        uint32_t id = 0;
        float x = 0.0f, y = 0.0f;
        uint32_t global_link_id = 0;
        bool forward_se = true;
        float offset_m = 0.0f;
    };
    std::vector<RoadkillEntry> roadkill_zones_;
    std::unordered_map<uint32_t, std::vector<uint32_t>> roadkill_by_state_;

    struct HsrSchedule {
        uint16_t start_mmdd = 101;
        uint16_t end_mmdd = 1231;
        uint16_t start_hhmm = 0;
        uint16_t end_hhmm = 2400;
        uint32_t weekday_flags = 0;
    };
    struct HsrZoneEntry {
        uint32_t id = 0;
        uint16_t speed_limit_kmh = 60;
        float length_m = 0.0f;
        uint32_t sched_start = 0;
        uint32_t sched_count = 0;
    };
    std::vector<HsrSchedule> hsr_schedules_;
    std::vector<HsrZoneEntry> hsr_zones_;
    std::unordered_map<uint32_t, uint32_t> hsr_by_state_; // directed state -> hsr_zones_ index

    struct HighwayFacilityEntry {
        int32_t x = 0, y = 0;
        uint32_t global_link_id = 0;
        bool forward_se = true;
        std::string name;
        std::string code;
    };
    std::vector<HighwayFacilityEntry> highway_facilities_;
    std::unordered_map<uint32_t, std::vector<uint32_t>> highway_facilities_by_state_;
    std::unordered_map<int64_t, std::vector<uint32_t>> highway_facility_grid_;

    std::vector<uint16_t> link_rno_code_;
    std::vector<uint16_t> link_rno_name_idx_;
    std::vector<std::string> rno_names_;

    // Audit #3 (v1.0.25): Compact sorted vectors + binary search (~770 KB vs ~4.5 MB unordered_map)
    std::vector<std::pair<uint32_t, float>> extra_height_limits_; // sorted by global_link_id -> meters
    std::vector<std::pair<uint32_t, float>> extra_weight_limits_; // sorted by global_link_id -> tons/val

    std::vector<uint8_t> ipc_bits_se_;
    std::vector<uint8_t> ipc_bits_es_;
    std::vector<uint8_t> link_groups_;

    // v1.0.29 (Req #67): Compact Offline Traffic Database (LocationTb.dat + net.roadid + net.extra btype==4)
    // Per-link byte: bit0=SE monitored, bit1=ES monitored, bits2..3=metro congestion tier (0..3), bits4..7=corridor hash (0..15)
    std::vector<uint8_t> traffic_corridor_meta_;
    std::vector<TimeDomainSpeedOverride> extra_td_speeds_;
    std::unordered_map<int64_t, std::vector<uint32_t>> traffic_grid_;
    size_t traffic_corridor_count_ = 0;
    size_t traffic_monitored_links_ = 0;

    bool loaded_ = false;
};

} // namespace nkmap
