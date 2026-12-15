#pragma once
// Unified umbrella header for NKMapCore (C++20 / Swift 6 C++ Interoperability)
#include "NKMapCore/Assets.hpp"
#include "NKMapCore/FourKzVfs.hpp"
#include "NKMapCore/GeoProjection.hpp"
#include "NKMapCore/MappedFile.hpp"
#include "NKMapCore/OfflineSearch.hpp"
#include "NKMapCore/RoadNetwork.hpp"
#include "NKMapCore/Router.hpp"
#include "NKMapCore/SpeedCamera.hpp"
#include "NKMapCore/VectorTileEncoder.hpp"

#include <cstring>
#include <memory>
#include <string>
#include <vector>

namespace nkmap {

using ByteVector = std::vector<uint8_t>;
using LinkIdVector = std::vector<uint32_t>;

// Safe Swift 6 C++ Interop bulk byte copy without exposing an interior pointer (`SWIFT_RETURNS_INDEPENDENT_VALUE` safe)
inline void copyBytesOut(const ByteVector& src, uint8_t* dst, size_t count) noexcept {
    if (dst != nullptr && count > 0 && count <= src.size()) {
        std::memcpy(dst, src.data(), count);
    }
}

// Swift 6 C++ Interop friendly engine facade (copyable PIMPL handle + POD/std::string/std::vector value APIs)
class NKMapContext {
public:
    NKMapContext();
    ~NKMapContext();

    NKMapContext(const NKMapContext&) noexcept = default;
    NKMapContext& operator=(const NKMapContext&) noexcept = default;
    NKMapContext(NKMapContext&&) noexcept = default;
    NKMapContext& operator=(NKMapContext&&) noexcept = default;

    // Open extracted MAP/ root directory directly on iOS sandbox / desktop without conversion
    bool openMapDirectory(const std::string& map_root_utf8);
    // Audit #3 (v1.0.25): Optional background warm-up for lazy POI 2km spatial grid after map mount
    void warmUpOfflineSearchIndex() const;
    void close();
    bool isOpen() const noexcept;

    // Diagnostics
    size_t roadLinkCount() const noexcept;
    size_t roadNodeCount() const noexcept;
    uint32_t doorplateCount() const noexcept;
    uint32_t poiCount() const noexcept;
    size_t speedCameraCount() const noexcept;
    size_t voiceClipCount() const noexcept;
    size_t trafficCorridorCount() const noexcept;

    // 3-Vehicle Taiwan Routing (Car / BigBike / Scooter)
    RouteResult calculateRoute(Wgs84Coord origin, Wgs84Coord destination, const RouteOptions& options) const;

    // Map-Matching & Smart Parallel Road Detection (DEF-01, DEF-03, Bug #17 & Item #5)
    RoadSnapResult snapLocation(Wgs84Coord pos,
                                VehicleType vehicle,
                                RoadLayerFilter layer_filter,
                                bool has_heading = false,
                                double heading_deg = 0.0,
                                bool unlock_bigbike_freeway = false) const;

    RoadSnapResult snapLocationWithContext(Wgs84Coord pos,
                                           VehicleType vehicle,
                                           RoadLayerFilter layer_filter,
                                           bool has_heading,
                                           double heading_deg,
                                           bool unlock_bigbike_freeway,
                                           bool has_prev_link,
                                           uint32_t prev_link_id,
                                           const LinkIdVector& active_route_links) const;

    bool areLinksConnected(uint32_t link_a, uint32_t link_b) const noexcept;
    bool areLinksForwardConnected(uint32_t prev_link_id, bool prev_forward_se,
                                  uint32_t next_link_id, bool next_forward_se) const noexcept;

    std::vector<ParallelRoadOption> collectParallelRoadOptions(Wgs84Coord pos,
                                                               VehicleType vehicle,
                                                               bool has_heading,
                                                               double heading_deg,
                                                               bool unlock_bigbike_freeway,
                                                               bool has_current_link,
                                                               uint32_t current_link_id) const;

    // On-the-fly Mapbox Vector Tile v2.1 (.mvt) generation for MapLibre Native (Metal)
    std::vector<uint8_t> getVectorTileMvt(int z, int tile_x, int tile_y) const;
    std::vector<uint8_t> getVectorTileMvtWithTraffic(int z, int tile_x, int tile_y, bool include_traffic) const;

    // Offline Taiwan Doorplate / POI / Intersection Search
    std::vector<AddressResult> searchAddress(const std::string& query, size_t max_results = 20) const;
    std::vector<PoiResult> searchPoi(const std::string& keyword, Wgs84Coord center,
                                     double radius_m = 5000.0, size_t max_results = 30) const;
    std::vector<IntersectionResult> searchIntersection(const std::string& road_a,
                                                       const std::string& road_b,
                                                       const std::string& area_hint = "") const;

    // Speed Camera Alerts & TripBlackBox Virtual Gate Pass-Through Speed Telemetry
    std::vector<ApproachingCameraAlert> getApproachingCameras(Wgs84Coord pos, double heading_deg,
                                                              double speed_kmh, double lookahead_m = 800.0) const;
    // Bug #16 Fix: Strictly road-link, lane-class (快/慢車道, 高架/平面) & direction-bound camera alerts from net.camera
    std::vector<ApproachingCameraAlert> getApproachingCamerasOnRoad(uint32_t snapped_link_id,
                                                                    bool snapped_forward_se,
                                                                    double fraction_along_link,
                                                                    double speed_kmh,
                                                                    double lookahead_m = 850.0) const;
    std::vector<ApproachingCameraAlert> getApproachingCamerasAlongRoute(uint32_t snapped_link_id,
                                                                        bool snapped_forward_se,
                                                                        double fraction_along_link,
                                                                        const LinkIdVector& route_links,
                                                                        size_t start_route_idx,
                                                                        double speed_kmh,
                                                                        double lookahead_m = 850.0) const;
    // Req #20: Detailed enforcement lookup by camera_id (camera_id == 0 if not found)
    SpeedCameraRecord getCameraById(int32_t camera_id) const;
    std::vector<VirtualGatePassEvent> evaluateVirtualGate(
        Wgs84Coord prev_pos, double prev_time_sec, double prev_speed_kmh,
        Wgs84Coord curr_pos, double curr_time_sec, double curr_speed_kmh) const;

    // Assets: Junction View PNGs, Default SOUND.GSD WAVs, and Live Ramp CCTV
    std::vector<uint8_t> copyJunctionPng(const std::string& image_name, bool underpass = false) const;
    std::vector<uint8_t> copyDefaultVoiceWav(uint32_t semantic_code) const;
    std::vector<CctvStation> findNearbyCctv(Wgs84Coord center, double radius_m = 2000.0) const;

#ifndef __swift__
    // Direct move-only subsystem access for C++ callers & unit tests
    const RoadNetwork& roadNetwork() const noexcept;
    const OfflineSearch& offlineSearch() const noexcept;
    const SpeedCameraIndex& speedCameras() const noexcept;
    const VectorTileEncoder& tileEncoder() const noexcept;
    const UibArchive& entryJunctionImages() const noexcept;
    const UibArchive& underpassImages() const noexcept;
    const GsdVoiceBank& voiceBank() const noexcept;
    const CctvCatalog& cctvCatalog() const noexcept;
#endif

private:
    struct Impl;
    std::shared_ptr<Impl> impl_;
};

} // namespace nkmap
