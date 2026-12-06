#include "NKMapCore/NKMapCore.h"
#include <filesystem>

namespace nkmap {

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
    const Twd97Coord pt = GeoProjection::wgs84ToTwd97(pos.lon, pos.lat);
    const std::optional<double> hdg_opt = has_heading ? std::optional<double>(heading_deg) : std::nullopt;
    auto snap = impl_->network.snapToRoad(pt.x, pt.y, vehicle, layer_filter, 250.0, hdg_opt, unlock_bigbike_freeway);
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
            res.is_tunnel = lnk.isTunnel();
        }
        return res;
    }
    RoadSnapResult empty{};
    empty.distance_m = -1.0;
    return empty;
}

std::vector<uint8_t> NKMapContext::getVectorTileMvt(int z, int tile_x, int tile_y) const {
    return impl_->tiles.encodeTile(z, tile_x, tile_y, nullptr, 4096, &impl_->cameras, &impl_->network);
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

std::vector<ApproachingCameraAlert> NKMapContext::getApproachingCameras(
    Wgs84Coord pos, double heading_deg, double speed_kmh, double lookahead_m) const {
    return impl_->cameras.findApproaching(pos, heading_deg, speed_kmh, lookahead_m);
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
