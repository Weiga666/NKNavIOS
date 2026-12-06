#include "NKMapCore/SpeedCamera.hpp"
#include "NKMapCore/MappedFile.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>

namespace nkmap {

namespace {

inline int64_t packCell(int32_t gx, int32_t gy) noexcept {
    return (static_cast<int64_t>(gx) << 32) | static_cast<uint32_t>(gy);
}

inline double normalizeAngleDiffDeg(double a_deg, double b_deg) noexcept {
    double diff = std::fmod(a_deg - b_deg + 540.0, 360.0) - 180.0;
    return std::abs(diff);
}

#pragma pack(push, 1)
struct RawCpfRecord {
    int32_t id;
    uint16_t gy;
    int16_t gx;
    int16_t dx1;
    int16_t dy1;
    int16_t dx2;
    int16_t dy2;
    uint16_t flags;
    uint8_t dir_code;
    uint8_t speed_limit;
    uint16_t extra;
    uint8_t has_pt2;
    uint8_t category;
};
#pragma pack(pop)
static_assert(sizeof(RawCpfRecord) == 24, "RawCpfRecord must be 24 bytes");

} // namespace

bool SpeedCameraIndex::open(const std::filesystem::path& cpf_path) {
    close();
    MappedFile mf;
    if (!mf.open(cpf_path) || mf.size() < 52) {
        return false;
    }

    const uint8_t* ptr = mf.data();
    if (std::memcmp(ptr, "pNavi_CPF", 9) != 0) {
        return false;
    }

    uint32_t count = 0;
    uint32_t inv_count = 0;
    std::memcpy(&count, ptr + 0x2C, sizeof(uint32_t));
    std::memcpy(&inv_count, ptr + 0x30, sizeof(uint32_t));
    if ((count ^ inv_count) != 0xFFFFFFFFu) {
        return false;
    }
    if (52ull + static_cast<uint64_t>(count) * sizeof(RawCpfRecord) > mf.size()) {
        return false;
    }

    cameras_.reserve(count);
    const auto* recs = reinterpret_cast<const RawCpfRecord*>(ptr + 0x34);
    for (uint32_t i = 0; i < count; ++i) {
        const RawCpfRecord& r = recs[i];
        SpeedCameraRecord cam;
        cam.camera_id = (r.id != 0) ? r.id : static_cast<int32_t>(i + 1);
        cam.x = static_cast<double>(r.gx) * 1000.0 + static_cast<double>(r.dx1);
        cam.y = static_cast<double>(r.gy) * 1000.0 + static_cast<double>(r.dy1);
        cam.wgs84 = GeoProjection::twd97ToWgs84(cam.x, cam.y);
        cam.has_pt2 = (r.has_pt2 != 0);
        cam.x2 = static_cast<double>(r.gx) * 1000.0 + static_cast<double>(r.dx2);
        cam.y2 = static_cast<double>(r.gy) * 1000.0 + static_cast<double>(r.dy2);
        cam.flags = r.flags;
        cam.dir_code = r.dir_code;
        cam.speed_limit_kmh = r.speed_limit;
        cam.extra_length_m = r.extra;
        cam.category = r.category;

        const uint32_t idx = static_cast<uint32_t>(cameras_.size());
        cameras_.push_back(cam);

        const int32_t cell_x = static_cast<int32_t>(std::floor(cam.x / 1000.0));
        const int32_t cell_y = static_cast<int32_t>(std::floor(cam.y / 1000.0));
        grid_[packCell(cell_x, cell_y)].push_back(idx);
    }
    return true;
}

void SpeedCameraIndex::close() {
    cameras_.clear();
    grid_.clear();
}

std::vector<SpeedCameraRecord> SpeedCameraIndex::findNear(Wgs84Coord center, double radius_m) const {
    std::vector<SpeedCameraRecord> out;
    if (cameras_.empty() || radius_m <= 0.0) return out;

    const Twd97Coord c = GeoProjection::wgs84ToTwd97(center.lon, center.lat);
    const int32_t min_gx = static_cast<int32_t>(std::floor((c.x - radius_m) / 1000.0));
    const int32_t max_gx = static_cast<int32_t>(std::floor((c.x + radius_m) / 1000.0));
    const int32_t min_gy = static_cast<int32_t>(std::floor((c.y - radius_m) / 1000.0));
    const int32_t max_gy = static_cast<int32_t>(std::floor((c.y + radius_m) / 1000.0));

    for (int32_t gx = min_gx; gx <= max_gx; ++gx) {
        for (int32_t gy = min_gy; gy <= max_gy; ++gy) {
            auto it = grid_.find(packCell(gx, gy));
            if (it == grid_.end()) continue;
            for (uint32_t idx : it->second) {
                const auto& cam = cameras_[idx];
                if (GeoProjection::planarDistance(c.x, c.y, cam.x, cam.y) <= radius_m) {
                    out.push_back(cam);
                }
            }
        }
    }
    std::sort(out.begin(), out.end(), [&](const SpeedCameraRecord& a, const SpeedCameraRecord& b) {
        return GeoProjection::planarDistance(c.x, c.y, a.x, a.y) <
               GeoProjection::planarDistance(c.x, c.y, b.x, b.y);
    });
    return out;
}

std::vector<SpeedCameraRecord> SpeedCameraIndex::findInTwd97Box(const Twd97Box& box) const {
    std::vector<SpeedCameraRecord> out;
    if (cameras_.empty()) return out;

    const int32_t min_gx = static_cast<int32_t>(std::floor(box.min_x / 1000.0));
    const int32_t max_gx = static_cast<int32_t>(std::floor(box.max_x / 1000.0));
    const int32_t min_gy = static_cast<int32_t>(std::floor(box.min_y / 1000.0));
    const int32_t max_gy = static_cast<int32_t>(std::floor(box.max_y / 1000.0));

    for (int32_t gx = min_gx; gx <= max_gx; ++gx) {
        for (int32_t gy = min_gy; gy <= max_gy; ++gy) {
            auto it = grid_.find(packCell(gx, gy));
            if (it == grid_.end()) continue;
            for (uint32_t idx : it->second) {
                const auto& cam = cameras_[idx];
                if (cam.x >= box.min_x && cam.x <= box.max_x &&
                    cam.y >= box.min_y && cam.y <= box.max_y) {
                    out.push_back(cam);
                }
            }
        }
    }
    return out;
}

std::vector<ApproachingCameraAlert> SpeedCameraIndex::findApproaching(
    Wgs84Coord pos, double heading_deg, double current_speed_kmh, double lookahead_m) const {
    std::vector<ApproachingCameraAlert> alerts;
    if (cameras_.empty()) return alerts;

    const Twd97Coord p = GeoProjection::wgs84ToTwd97(pos.lon, pos.lat);
    const int32_t min_gx = static_cast<int32_t>(std::floor((p.x - lookahead_m) / 1000.0));
    const int32_t max_gx = static_cast<int32_t>(std::floor((p.x + lookahead_m) / 1000.0));
    const int32_t min_gy = static_cast<int32_t>(std::floor((p.y - lookahead_m) / 1000.0));
    const int32_t max_gy = static_cast<int32_t>(std::floor((p.y + lookahead_m) / 1000.0));

    for (int32_t gx = min_gx; gx <= max_gx; ++gx) {
        for (int32_t gy = min_gy; gy <= max_gy; ++gy) {
            auto it = grid_.find(packCell(gx, gy));
            if (it == grid_.end()) continue;
            for (uint32_t idx : it->second) {
                const auto& cam = cameras_[idx];
                const double dist = GeoProjection::planarDistance(p.x, p.y, cam.x, cam.y);
                if (dist > lookahead_m || dist < 1.0) continue;

                const double brg = GeoProjection::planarBearingDeg(p.x, p.y, cam.x, cam.y);
                // 1. Camera pole must lie within forward +/- 45 deg cone ahead of vehicle
                if (normalizeAngleDiffDeg(heading_deg, brg) > 45.0) continue;
                // 2. DEF-09a fix: Camera's enforced travel direction (dir_code * 6 deg) must match
                //    vehicle heading within +/- 55 deg (eliminates opposite-lane & cross-street false alerts!)
                if (normalizeAngleDiffDeg(heading_deg, cam.enforcedHeadingDeg()) > 55.0) continue;

                ApproachingCameraAlert alert;
                alert.camera = cam;
                alert.distance_m = dist;
                alert.bearing_to_camera_deg = brg;
                if (cam.speed_limit_kmh > 0 && current_speed_kmh > static_cast<double>(cam.speed_limit_kmh)) {
                    alert.is_overspeed = true;
                    alert.overspeed_kmh = current_speed_kmh - static_cast<double>(cam.speed_limit_kmh);
                }
                alerts.push_back(alert);
            }
        }
    }

    std::sort(alerts.begin(), alerts.end(), [](const ApproachingCameraAlert& a, const ApproachingCameraAlert& b) {
        return a.distance_m < b.distance_m;
    });
    return alerts;
}

std::vector<VirtualGatePassEvent> SpeedCameraIndex::detectVirtualGateCrossings(
    Wgs84Coord prev_pos, double prev_time_sec, double prev_speed_kmh,
    Wgs84Coord curr_pos, double curr_time_sec, double curr_speed_kmh,
    double gate_half_width_m) const {
    std::vector<VirtualGatePassEvent> events;
    if (cameras_.empty()) return events;

    const Twd97Coord p0 = GeoProjection::wgs84ToTwd97(prev_pos.lon, prev_pos.lat);
    const Twd97Coord p1 = GeoProjection::wgs84ToTwd97(curr_pos.lon, curr_pos.lat);
    const double vx = p1.x - p0.x;
    const double vy = p1.y - p0.y;
    const double seg_len2 = vx * vx + vy * vy;
    if (seg_len2 < 1e-4) return events; // Stationary (< 1 cm movement)
    const double seg_len = std::sqrt(seg_len2);
    const double travel_heading_deg = GeoProjection::planarBearingDeg(p0.x, p0.y, p1.x, p1.y);

    const double pad = gate_half_width_m + 20.0;
    const int32_t min_gx = static_cast<int32_t>(std::floor((std::min(p0.x, p1.x) - pad) / 1000.0));
    const int32_t max_gx = static_cast<int32_t>(std::floor((std::max(p0.x, p1.x) + pad) / 1000.0));
    const int32_t min_gy = static_cast<int32_t>(std::floor((std::min(p0.y, p1.y) - pad) / 1000.0));
    const int32_t max_gy = static_cast<int32_t>(std::floor((std::max(p0.y, p1.y) + pad) / 1000.0));

    // Virtual Gate Geometry:
    // Define the camera's perpendicular gate plane passing through C=(cam.x, cam.y)
    // with unit normal u = (vx, vy) / |v| along the vehicle's motion vector.
    // Signed longitudinal projection of P0->C onto P0->P1:
    //   s_c = ((C - P0) . v) / |v|^2.
    // If s_c is in (0.0, 1.0], the vehicle crossed the exact perpendicular plane of C
    // during (prev_time_sec, curr_time_sec] at fraction alpha = s_c!
    for (int32_t gx = min_gx; gx <= max_gx; ++gx) {
        for (int32_t gy = min_gy; gy <= max_gy; ++gy) {
            auto it = grid_.find(packCell(gx, gy));
            if (it == grid_.end()) continue;
            for (uint32_t idx : it->second) {
                const auto& cam = cameras_[idx];
                const double cx = cam.x - p0.x;
                const double cy = cam.y - p0.y;
                const double alpha = (cx * vx + cy * vy) / seg_len2;
                if (alpha <= 0.0 || alpha > 1.0) continue;

                // Exact perpendicular crossing point Q = P0 + alpha * (P1 - P0)
                const double qx = p0.x + alpha * vx;
                const double qy = p0.y + alpha * vy;
                const double lateral = std::abs((cx * (-vy) + cy * vx) / seg_len);
                if (lateral > gate_half_width_m) continue;
                // DEF-09a fix: Reject opposite-lane / cross-street cameras during Virtual Gate pass logging!
                if (normalizeAngleDiffDeg(travel_heading_deg, cam.enforcedHeadingDeg()) > 55.0) continue;

                VirtualGatePassEvent ev;
                ev.camera_id = cam.camera_id;
                ev.camera_location = cam.wgs84;
                ev.crossing_point = GeoProjection::twd97ToWgs84(qx, qy);
                ev.timestamp_sec = prev_time_sec + alpha * (curr_time_sec - prev_time_sec);
                ev.pass_speed_kmh = prev_speed_kmh + alpha * (curr_speed_kmh - prev_speed_kmh);
                ev.speed_limit_kmh = cam.speed_limit_kmh;
                ev.speed_delta_kmh = (cam.speed_limit_kmh > 0)
                                         ? (ev.pass_speed_kmh - static_cast<double>(cam.speed_limit_kmh))
                                         : 0.0;
                ev.lateral_offset_m = lateral;
                events.push_back(ev);
            }
        }
    }

    std::sort(events.begin(), events.end(), [](const VirtualGatePassEvent& a, const VirtualGatePassEvent& b) {
        return a.timestamp_sec < b.timestamp_sec;
    });
    return events;
}

} // namespace nkmap
