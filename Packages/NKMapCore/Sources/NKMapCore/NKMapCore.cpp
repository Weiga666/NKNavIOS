#include "NKMapCore/NKMapCore.h"
#include <algorithm>
#include <cstring>
#include <ctime>
#include <filesystem>

namespace nkmap {

namespace {
// Req 19m1: Clean doorplate format ("6號", "68之10號") by stripping "鄰近" and any duplicated
// road base name / section / overlapping lane/alley prefix already shown in road_name.
std::string formatCleanDoorplate(const std::string& road_name, const std::string& raw_dp) {
    if (raw_dp.empty()) return {};
    std::string s = raw_dp;

    auto trim = [](std::string& str) {
        size_t b = 0;
        while (b < str.size() && (str[b] == ' ' || str[b] == '\t' || str[b] == '\r' || str[b] == '\n')) ++b;
        size_t e = str.size();
        while (e > b && (str[e - 1] == ' ' || str[e - 1] == '\t' || str[e - 1] == '\r' || str[e - 1] == '\n')) --e;
        str = str.substr(b, e - b);
    };
    trim(s);

    const std::string near_prefix = "\xE9\x84\xB0\xE8\xBF\x91"; // 鄰近
    if (s.rfind(near_prefix, 0) == 0) {
        s.erase(0, near_prefix.size());
        trim(s);
    }

    if (!road_name.empty()) {
        std::string rclean = road_name;
        for (const char* suf : {"(\xE5\xBF\xAB\xE8\xBB\x8A\xE9\x81\x93)", "(\xE6\x85\xA2\xE8\xBB\x8A\xE9\x81\x93)",
                                "\xE5\xBF\xAB\xE8\xBB\x8A\xE9\x81\x93", "\xE6\x85\xA2\xE8\xBB\x8A\xE9\x81\x93"}) {
            const size_t pos = rclean.find(suf);
            if (pos != std::string::npos) rclean.erase(pos, std::strlen(suf));
        }
        trim(rclean);

        if (!rclean.empty() && s.rfind(rclean, 0) == 0 && s.size() > rclean.size()) {
            s.erase(0, rclean.size());
        } else {
            // Strip matching base road + optional 一段..十段 if duplicated in s
            const char* sec_suf = "\xE6\xAE\xB5"; // 段
            if (rclean.size() > 6 && s.rfind(rclean.substr(0, rclean.size() - 6), 0) == 0) {
                const size_t sec_pos = s.find(sec_suf);
                if (sec_pos != std::string::npos && sec_pos < 24) {
                    s.erase(0, sec_pos + std::strlen(sec_suf));
                }
            }
            // Strip leading duplicated X巷 or Y弄 if road_name already includes that exact X巷 / Y弄
            for (const char* unit : {"\xE5\xB7\xB7", "\xE5\xBC\x84"}) { // 巷, 弄
                const size_t ulen = std::strlen(unit);
                const size_t p = s.find(unit);
                if (p != std::string::npos && p > 0) {
                    const std::string sub = s.substr(0, p + ulen);
                    if (rclean.find(sub) != std::string::npos && s.size() > sub.size()) {
                        s.erase(0, sub.size());
                    }
                }
            }
        }
    }
    trim(s);
    return s;
}
} // namespace

struct NKMapContext::Impl {
    RoadNetwork network;
    OfflineSearch search;
    SpeedCameraIndex cameras;
    VectorTileEncoder tiles;
    UibArchive entry_uib;
    UibArchive underpass_uib;
    GsdVoiceBank voice_bank;
    CctvCatalog cctv;
    bool open = false;
};

NKMapContext::NKMapContext() : impl_(std::make_shared<Impl>()) {}
NKMapContext::~NKMapContext() = default;

bool NKMapContext::openMapDirectory(const std::string& map_root_utf8) {
    close();
    const std::u8string u8root(reinterpret_cast<const char8_t*>(map_root_utf8.data()), map_root_utf8.size());
    const std::filesystem::path root(u8root);
    if (!impl_->network.open(root)) return false;
    if (!impl_->search.open(root)) return false;
    impl_->cameras.open(root / "CAMERA" / "pNavi_sl.cpf");
    if (!impl_->tiles.open(root / "MAP3D")) return false;
    impl_->entry_uib.open(root / "IMAGE" / "EntryImg800_480.uib");
    impl_->underpass_uib.open(root / "NET" / "underpass.uib");
    impl_->voice_bank.open(root / "SND" / "SOUND.GSD");
    impl_->cctv.open(root / "CCTV");
    impl_->open = true;
    return true;
}

void NKMapContext::warmUpOfflineSearchIndex() const {
    if (!impl_ || !impl_->open) return;
    impl_->search.ensurePoiGridBuilt();
}

void NKMapContext::close() {
    if (!impl_) return;
    impl_->open = false;
    impl_->tiles.close();
    impl_->cameras.close();
    impl_->search.close();
    impl_->network.close();
    impl_->entry_uib.close();
    impl_->underpass_uib.close();
    impl_->voice_bank.close();
}

bool NKMapContext::isOpen() const noexcept { return impl_ && impl_->open; }
size_t NKMapContext::roadLinkCount() const noexcept { return impl_->network.linkCount(); }
size_t NKMapContext::roadNodeCount() const noexcept { return impl_->network.nodeCount(); }
uint32_t NKMapContext::doorplateCount() const noexcept { return impl_->search.doorplateCount(); }
uint32_t NKMapContext::poiCount() const noexcept { return impl_->search.poiCount(); }
size_t NKMapContext::speedCameraCount() const noexcept { return impl_->cameras.count(); }
size_t NKMapContext::voiceClipCount() const noexcept { return impl_->voice_bank.count(); }
size_t NKMapContext::trafficCorridorCount() const noexcept { return impl_->network.trafficCorridorCount(); }

RouteResult NKMapContext::calculateRoute(Wgs84Coord origin, Wgs84Coord destination, const RouteOptions& options) const {
    Router router(impl_->network);
    return router.computeRoute(origin, destination, options);
}

RoadSnapResult NKMapContext::snapLocation(
    Wgs84Coord pos,
    VehicleType vehicle,
    RoadLayerFilter layer_filter,
    bool has_heading,
    double heading_deg,
    bool unlock_bigbike_freeway) const {
    const LinkIdVector empty_route;
    return snapLocationWithContext(
        pos, vehicle, layer_filter, has_heading, heading_deg, unlock_bigbike_freeway,
        false, 0u, empty_route);
}

RoadSnapResult NKMapContext::snapLocationWithContext(
    Wgs84Coord pos,
    VehicleType vehicle,
    RoadLayerFilter layer_filter,
    bool has_heading,
    double heading_deg,
    bool unlock_bigbike_freeway,
    bool has_prev_link,
    uint32_t prev_link_id,
    const LinkIdVector& active_route_links) const {
    const Twd97Coord pt = GeoProjection::wgs84ToTwd97(pos.lon, pos.lat);
    const std::optional<double> hdg_opt = has_heading ? std::optional<double>(heading_deg) : std::nullopt;
    const std::optional<uint32_t> prev_opt = has_prev_link ? std::optional<uint32_t>(prev_link_id) : std::nullopt;
    std::unordered_set<uint32_t> route_set;
    const std::unordered_set<uint32_t>* route_ptr = nullptr;
    if (!active_route_links.empty()) {
        route_set.reserve(active_route_links.size());
        for (uint32_t lid : active_route_links) route_set.insert(lid);
        route_ptr = &route_set;
    }
    auto snap = impl_->network.snapToRoad(
        pt.x, pt.y, vehicle, layer_filter, 250.0, hdg_opt, unlock_bigbike_freeway, prev_opt, route_ptr);
    if (snap.has_value()) {
        RoadSnapResult res = *snap;
        res.snapped_wgs84 = GeoProjection::twd97ToWgs84(res.projected_pt.x, res.projected_pt.y);
        if (res.global_link_id < impl_->network.linkCount()) {
            const auto& lnk = impl_->network.link(res.global_link_id);
            res.road_name = std::string(impl_->network.roadName(lnk.rname_idx));
            const uint8_t dir_spd = res.snapped_forward_se ? lnk.speed_se : lnk.speed_es;
            const uint8_t max_spd = lnk.speed_se > lnk.speed_es ? lnk.speed_se : lnk.speed_es;
            res.speed_limit_kmh = dir_spd > 0 ? dir_spd : max_spd;
            res.is_elevated = lnk.isElevated();
            res.is_ramp = lnk.isRamp();
            res.is_tunnel = lnk.isTunnel();

            // Item #5 + Bug #70 Fix: Distinguish Expressway (frc==1 快速道路) vs Urban Viaduct (frc>=2 && elevated 高架道路)
            if (lnk.isFastLane()) {
                res.lane_label = "快車道";
            } else if (lnk.isSlowLane()) {
                res.lane_label = "慢車道";
            } else if (lnk.isTrueTunnel()) {
                res.lane_label = "隧道";
            } else if (lnk.isUnderpass()) {
                res.lane_label = "地下道";
            } else if (lnk.frc == 1) {
                res.lane_label = "快速道路";
            } else if (lnk.frc >= 2 && lnk.isElevated()) {
                res.lane_label = "高架道路";
            } else if (lnk.rawFacilityCode() == 10) {
                res.lane_label = "橋下平面";
            }

            // Item #5 Enhancement: Sub-millisecond nearest doorplate lookup via addr.dbz -> net2hn + hn
            const double dist_from_u = res.fraction_along_link * static_cast<double>(lnk.length_m);
            std::string raw_dp = impl_->search.findNearestDoorplateForLink(
                lnk.mesh_id, lnk.local_link_id, dist_from_u);

            // Fast-lane fallback: On Taiwan divided boulevards (仁愛路/敦化南路/羅斯福路), doorplates are
            // frequently attached to the parallel slow lane -> probe closest parallel same-name link within 55m!
            if (raw_dp.empty() && lnk.rname_idx != 0 && !lnk.isElevated()) {
                const auto parallels = impl_->network.findParallelSameNameLinks(
                    res.global_link_id, res.projected_pt.x, res.projected_pt.y, 55.0);
                for (uint32_t pgl : parallels) {
                    const auto& plnk = impl_->network.link(pgl);
                    const auto& nu = impl_->network.node(plnk.u_node);
                    const auto& nv = impl_->network.node(plnk.v_node);
                    const double vx = static_cast<double>(nv.x - nu.x);
                    const double vy = static_cast<double>(nv.y - nu.y);
                    const double l2 = vx * vx + vy * vy;
                    const double frac = (l2 > 1e-3)
                                            ? std::clamp(((res.projected_pt.x - nu.x) * vx +
                                                          (res.projected_pt.y - nu.y) * vy) / l2, 0.0, 1.0)
                                            : 0.5;
                    std::string cand_dp = impl_->search.findNearestDoorplateForLink(
                        plnk.mesh_id, plnk.local_link_id, frac * static_cast<double>(plnk.length_m));
                    if (!cand_dp.empty()) {
                        raw_dp = std::move(cand_dp);
                        break;
                    }
                }
            }
            res.nearby_doorplate = formatCleanDoorplate(res.road_name, raw_dp);

            // Req #19: Populate numbered route badge, travel direction (北上/南下/東向/西向), & RoadMileageInfo km post
            impl_->network.deriveRouteNumberAndDirection(
                res.global_link_id, res.road_heading_deg, res.route_number, res.route_direction);
            if (!res.route_number.empty()) {
                res.route_mileage_km = impl_->network.lookupMileageKm(res.global_link_id, res.fraction_along_link);
            }

            // v1.0.22: Populate DB/pNavi.adm district, net.extra height limit, HSRInfo open shoulder,
            // RoadkillInfo wildlife hazard, and net.highway upcoming interchange/service area!
            res.admin_district = impl_->search.lookupAdminDistrict(res.projected_pt.x, res.projected_pt.y);
            res.height_limit_m = impl_->network.linkHeightLimitMeters(res.global_link_id);

            const std::time_t now_t = std::time(nullptr);
            std::tm local_tm{};
#ifdef _WIN32
            localtime_s(&local_tm, &now_t);
#else
            localtime_r(&now_t, &local_tm);
#endif
            const uint16_t cur_mmdd = static_cast<uint16_t>((local_tm.tm_mon + 1) * 100 + local_tm.tm_mday);
            const uint16_t cur_hhmm = static_cast<uint16_t>(local_tm.tm_hour * 100 + local_tm.tm_min);
            const uint8_t cur_wday_bit = static_cast<uint8_t>(1u << (local_tm.tm_wday % 7));
            if (const auto hsr = impl_->network.queryOpenShoulder(
                    res.global_link_id, res.snapped_forward_se, cur_mmdd, cur_hhmm, cur_wday_bit)) {
                res.open_shoulder_active = hsr->is_open_now;
                res.open_shoulder_speed_kmh = hsr->speed_limit_kmh;
                res.open_shoulder_hours = hsr->hours_label;
            }
            if (const auto rk = impl_->network.findRoadkillAhead(
                    res.global_link_id, res.snapped_forward_se, res.fraction_along_link, 350.0)) {
                res.roadkill_hazard_ahead = true;
                res.roadkill_distance_m = rk->distance_m;
            }
            if (lnk.frc <= 1) {
                if (const auto hwf = impl_->network.findUpcomingHighwayFacility(
                        res.global_link_id, res.snapped_forward_se, res.fraction_along_link, 3500.0)) {
                    res.next_highway_facility_name = hwf->name;
                    res.next_highway_facility_dist_m = hwf->distance_m;
                }
            }
        }
        return res;
    }
    RoadSnapResult empty{};
    empty.distance_m = -1.0;
    return empty;
}

bool NKMapContext::areLinksConnected(uint32_t link_a, uint32_t link_b) const noexcept {
    return impl_->network.areLinksTopologicallyConnected(link_a, link_b);
}

bool NKMapContext::areLinksForwardConnected(uint32_t prev_link_id, bool prev_forward_se,
                                            uint32_t next_link_id, bool next_forward_se) const noexcept {
    return impl_->network.areLinksForwardConnected(prev_link_id, prev_forward_se, next_link_id, next_forward_se);
}

std::vector<ParallelRoadOption> NKMapContext::collectParallelRoadOptions(
    Wgs84Coord pos,
    VehicleType vehicle,
    bool has_heading,
    double heading_deg,
    bool unlock_bigbike_freeway,
    bool has_current_link,
    uint32_t current_link_id) const {
    const Twd97Coord pt = GeoProjection::wgs84ToTwd97(pos.lon, pos.lat);
    const std::optional<double> hdg_opt = has_heading ? std::optional<double>(heading_deg) : std::nullopt;
    const std::optional<uint32_t> cur_opt = has_current_link ? std::optional<uint32_t>(current_link_id) : std::nullopt;
    return impl_->network.collectParallelRoadOptions(
        pt.x, pt.y, vehicle, hdg_opt, unlock_bigbike_freeway, cur_opt, 40.0);
}

std::vector<uint8_t> NKMapContext::getVectorTileMvt(int z, int tile_x, int tile_y) const {
    return impl_->tiles.encodeTile(z, tile_x, tile_y, nullptr, 4096, &impl_->cameras, &impl_->network, true);
}

std::vector<uint8_t> NKMapContext::getVectorTileMvtWithTraffic(int z, int tile_x, int tile_y, bool include_traffic) const {
    return impl_->tiles.encodeTile(z, tile_x, tile_y, nullptr, 4096, &impl_->cameras, &impl_->network, include_traffic);
}

std::vector<AddressResult> NKMapContext::searchAddress(const std::string& query, size_t max_results) const {
    return impl_->search.searchAddress(query, max_results);
}

std::vector<PoiResult> NKMapContext::searchPoi(const std::string& keyword, Wgs84Coord center,
                                               double radius_m, size_t max_results) const {
    return impl_->search.searchPoi(keyword, center, radius_m, max_results);
}

std::vector<IntersectionResult> NKMapContext::searchIntersection(
    const std::string& road_a, const std::string& road_b, const std::string& area_hint) const {
    return impl_->search.searchIntersection(road_a, road_b, area_hint);
}

namespace {
std::vector<ApproachingCameraAlert> convertNetCamerasToAlerts(
    const std::vector<NetCameraMatch>& matches, double speed_kmh) {
    std::vector<ApproachingCameraAlert> alerts;
    alerts.reserve(matches.size());
    for (const auto& m : matches) {
        SpeedCameraRecord rec{};
        rec.camera_id = m.camera.camera_id;
        rec.x = static_cast<double>(m.camera.x);
        rec.y = static_cast<double>(m.camera.y);
        rec.wgs84 = GeoProjection::twd97ToWgs84(rec.x, rec.y);
        rec.speed_limit_kmh = m.camera.speed_limit_kmh;
        rec.extra_length_m = m.camera.zone_length_m;
        rec.cam_type = m.camera.cam_type;
        rec.global_link_id = m.camera.global_link_id;
        rec.end_camera_id = m.camera.end_camera_id;
        rec.road_name = m.camera.road_name;
        rec.tech_flags = m.camera.tech_flags;
        rec.tech_item_count = m.camera.tech_item_count;
        rec.tech_items_text = m.camera.tech_items_text;
        // Bug #60 Fix: Map net.camera cam_type (b12) cleanly to unified NKNav camera categories:
        //   b12==4,5 -> category 2 (True Section Speed Start/End 區間測速起訖)
        //   b12==3   -> category 3 (Red-Light + Speed 闖紅燈兼測速)
        //   b12==2   -> category 7 (Pure Red-Light Camera 闖紅燈照相, spd==0)
        //   b12==6   -> category 6 (AI Tech Enforcement 科技執法)
        //   b12==1   -> category 1 (Frequent / Mobile Speed Trap 常有流動測速)
        //   b12==0   -> category 5 (Fixed Speed Camera 固定式測速)
        switch (m.camera.cam_type) {
            case 4: case 5: rec.category = 2; break;
            case 3: rec.category = 3; break;
            case 2: rec.category = 7; break;
            case 6: rec.category = 6; break;
            case 1: rec.category = 1; break;
            default: rec.category = 5; break;
        }

        ApproachingCameraAlert alert{};
        alert.camera = rec;
        alert.distance_m = m.distance_m;
        if (rec.speed_limit_kmh > 0 && speed_kmh > static_cast<double>(rec.speed_limit_kmh)) {
            alert.is_overspeed = true;
            alert.overspeed_kmh = speed_kmh - static_cast<double>(rec.speed_limit_kmh);
        }
        alerts.push_back(alert);
    }
    return alerts;
}
} // namespace

std::vector<ApproachingCameraAlert> NKMapContext::getApproachingCameras(
    Wgs84Coord pos, double heading_deg, double speed_kmh, double lookahead_m) const {
    return impl_->cameras.findApproaching(pos, heading_deg, speed_kmh, lookahead_m);
}

std::vector<ApproachingCameraAlert> NKMapContext::getApproachingCamerasOnRoad(
    uint32_t snapped_link_id, bool snapped_forward_se, double fraction_along_link,
    double speed_kmh, double lookahead_m) const {
    const auto matches = impl_->network.findCamerasAlongRoadCorridor(
        snapped_link_id, snapped_forward_se, fraction_along_link, lookahead_m);
    return convertNetCamerasToAlerts(matches, speed_kmh);
}

std::vector<ApproachingCameraAlert> NKMapContext::getApproachingCamerasAlongRoute(
    uint32_t snapped_link_id, bool snapped_forward_se, double fraction_along_link,
    const LinkIdVector& route_links, size_t start_route_idx,
    double speed_kmh, double lookahead_m) const {
    const auto matches = impl_->network.findCamerasAlongRoute(
        snapped_link_id, snapped_forward_se, fraction_along_link, route_links, start_route_idx, lookahead_m);
    return convertNetCamerasToAlerts(matches, speed_kmh);
}

SpeedCameraRecord NKMapContext::getCameraById(int32_t camera_id) const {
    SpeedCameraRecord out{};
    if (!impl_ || !impl_->open || camera_id <= 0) return out;
    if (auto net_cam = impl_->network.findNetCameraById(camera_id)) {
        out.camera_id = net_cam->camera_id;
        out.x = static_cast<double>(net_cam->x);
        out.y = static_cast<double>(net_cam->y);
        out.wgs84 = GeoProjection::twd97ToWgs84(out.x, out.y);
        out.speed_limit_kmh = net_cam->speed_limit_kmh;
        out.extra_length_m = net_cam->zone_length_m;
        out.cam_type = net_cam->cam_type;
        out.global_link_id = net_cam->global_link_id;
        out.end_camera_id = net_cam->end_camera_id;
        out.road_name = net_cam->road_name;
        out.tech_flags = net_cam->tech_flags;
        out.tech_item_count = net_cam->tech_item_count;
        out.tech_items_text = net_cam->tech_items_text;
        switch (net_cam->cam_type) {
            case 4:
            case 5:
                out.category = 2;
                break;
            case 3:
                out.category = 3;
                break;
            case 2:
                out.category = 7;
                break;
            case 6:
                out.category = 6;
                break;
            case 1:
                out.category = 1;
                break;
            default:
                out.category = 5;
                break;
        }
        return out;
    }
    const auto& cpf = impl_->cameras.allCameras();
    const size_t idx = static_cast<size_t>(camera_id - 1);
    if (idx < cpf.size() && cpf[idx].camera_id == camera_id) {
        return cpf[idx];
    }
    return out;
}

std::vector<VirtualGatePassEvent> NKMapContext::evaluateVirtualGate(
    Wgs84Coord prev_pos, double prev_time_sec, double prev_speed_kmh,
    Wgs84Coord curr_pos, double curr_time_sec, double curr_speed_kmh) const {
    auto events = impl_->cameras.detectVirtualGateCrossings(
        prev_pos, prev_time_sec, prev_speed_kmh,
        curr_pos, curr_time_sec, curr_speed_kmh);
    const auto& all_cams = impl_->cameras.allCameras();
    for (auto& ev : events) {
        if (ev.camera_id >= 1) {
            const size_t idx = static_cast<size_t>(ev.camera_id - 1);
            if (idx < all_cams.size() && all_cams[idx].camera_id == ev.camera_id) {
                ev.category = all_cams[idx].category;
                ev.extra_length_m = all_cams[idx].extra_length_m;
            }
        }
    }
    return events;
}

std::vector<uint8_t> NKMapContext::copyJunctionPng(const std::string& image_name, bool underpass) const {
    const UibArchive& arch = underpass ? impl_->underpass_uib : impl_->entry_uib;
    const auto sp = arch.getPngByName(image_name);
    return std::vector<uint8_t>(sp.begin(), sp.end());
}

std::vector<uint8_t> NKMapContext::copyDefaultVoiceWav(uint32_t semantic_code) const {
    const auto sp = impl_->voice_bank.getDefaultWavByCode(semantic_code);
    return std::vector<uint8_t>(sp.begin(), sp.end());
}

std::vector<CctvStation> NKMapContext::findNearbyCctv(Wgs84Coord center, double radius_m) const {
    return impl_->cctv.findNear(center, radius_m);
}

const RoadNetwork& NKMapContext::roadNetwork() const noexcept { return impl_->network; }
const OfflineSearch& NKMapContext::offlineSearch() const noexcept { return impl_->search; }
const SpeedCameraIndex& NKMapContext::speedCameras() const noexcept { return impl_->cameras; }
const VectorTileEncoder& NKMapContext::tileEncoder() const noexcept { return impl_->tiles; }
const UibArchive& NKMapContext::entryJunctionImages() const noexcept { return impl_->entry_uib; }
const UibArchive& NKMapContext::underpassImages() const noexcept { return impl_->underpass_uib; }
const GsdVoiceBank& NKMapContext::voiceBank() const noexcept { return impl_->voice_bank; }
const CctvCatalog& NKMapContext::cctvCatalog() const noexcept { return impl_->cctv; }

} // namespace nkmap
