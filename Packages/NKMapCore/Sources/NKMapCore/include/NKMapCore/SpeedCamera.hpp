#pragma once
#include "NKMapCore/GeoProjection.hpp"
#include <cstdint>
#include <filesystem>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

namespace nkmap {

struct SpeedCameraRecord {
    int32_t camera_id = 0;
    double x = 0.0;                 // TWD97 Easting (meters)
    double y = 0.0;                 // TWD97 Northing (meters)
    Wgs84Coord wgs84{};
    bool has_pt2 = false;
    double x2 = 0.0;                // Secondary trigger point Easting
    double y2 = 0.0;                // Secondary trigger point Northing
    uint16_t flags = 0;
    uint8_t dir_code = 0;           // 0..59 sector -> enforced vehicle travel heading = dir_code * 6.0 deg
    uint8_t speed_limit_kmh = 0;    // Speed limit in km/h (0 = non-speed tech enforcement, e.g. red light)
    uint16_t extra_length_m = 0;    // Warning / section zone length hint from pNavi_sl.cpf +0x14
    uint8_t category = 0;           // 5=Fixed/Tech, 1=Mobile, 2=Section/Highway enforcement
    uint8_t cam_type = 0;           // Raw net.camera cam_type (4=SectionStart, 5=SectionEnd, 6=Tech, 3=RedLight+Speed)
    uint32_t global_link_id = 0;    // Link-bound road ID from net.camera (0 if legacy pNavi_sl.cpf)
    int32_t end_camera_id = 0;      // Req #18: Matching Section Speed End Gate camera_id (0 if none)
    std::string road_name;          // Req #20: Street or highway name for detail view
    uint64_t tech_flags = 0;        // Bug #61: Exact 64-bit AI tech-enforcement bitmask from net.camera tail
    uint8_t tech_item_count = 0;    // Number of active AI tech-enforcement violation items
    std::string tech_items_text;    // Joined official UTF-8 violation names (e.g. "車輛未禮讓行人")

    double enforcedHeadingDeg() const noexcept {
        return static_cast<double>(dir_code % 60u) * 6.0;
    }
};

struct ApproachingCameraAlert {
    SpeedCameraRecord camera;
    double distance_m = 0.0;
    double bearing_to_camera_deg = 0.0;
    bool is_overspeed = false;
    double overspeed_kmh = 0.0;
};

// Exact TripBlackBox Virtual Gate crossing telemetry when vehicle trajectory
// crosses a speed camera's perpendicular enforcement gate line.
struct VirtualGatePassEvent {
    int32_t camera_id = 0;
    Wgs84Coord camera_location{};
    Wgs84Coord crossing_point{};
    double timestamp_sec = 0.0;             // Linearly interpolated exact crossing timestamp
    double pass_speed_kmh = 0.0;            // Linearly interpolated exact vehicle speed at gate
    uint8_t speed_limit_kmh = 0;
    double speed_delta_kmh = 0.0;           // pass_speed_kmh - speed_limit_kmh (>0 means overspeed)
    double lateral_offset_m = 0.0;          // Perpendicular distance to camera pole at gate crossing
    uint8_t category = 5;                   // 5=Fixed/Tech, 1=Mobile, 2=Section speed zone
    uint16_t extra_length_m = 0;            // Section speed enforcement zone length in meters
};

class SpeedCameraIndex {
public:
    bool open(const std::filesystem::path& cpf_path);
    void close();

    bool isOpen() const noexcept { return !cameras_.empty(); }
    size_t count() const noexcept { return cameras_.size(); }
    const std::vector<SpeedCameraRecord>& allCameras() const noexcept { return cameras_; }

    // Spatial lookup within radius
    std::vector<SpeedCameraRecord> findNear(Wgs84Coord center, double radius_m = 1000.0) const;

    // Fast TWD97 bounding-box lookup for VectorTileEncoder MVT camera layer (Bug #11)
    std::vector<SpeedCameraRecord> findInTwd97Box(const Twd97Box& box) const;

    // Active Navigation & Free-Drive Cruise forward cone camera alert
    std::vector<ApproachingCameraAlert> findApproaching(Wgs84Coord pos,
                                                        double heading_deg,
                                                        double current_speed_kmh,
                                                        double lookahead_m = 800.0) const;

    // TripBlackBox Virtual Gate linear interpolation between consecutive 1Hz-10Hz GPS samples:
    // Checks if segment P0(t0, v0) -> P1(t1, v1) crosses the perpendicular gate line of any nearby camera!
    std::vector<VirtualGatePassEvent> detectVirtualGateCrossings(
        Wgs84Coord prev_pos, double prev_time_sec, double prev_speed_kmh,
        Wgs84Coord curr_pos, double curr_time_sec, double curr_speed_kmh,
        double gate_half_width_m = 35.0) const;

private:
    std::vector<SpeedCameraRecord> cameras_;
    // 1km spatial grid: key = ((int64_t)gx << 32) | (uint32_t)gy
    std::unordered_map<int64_t, std::vector<uint32_t>> grid_;
};

} // namespace nkmap
