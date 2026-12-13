#pragma once
#include "NKMapCore/GeoProjection.hpp"
#include "NKMapCore/MappedFile.hpp"
#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

namespace nkmap {

class SpeedCameraIndex;
class RoadNetwork;

struct VectorTileStats {
    uint32_t source_tiles_decoded = 0;
    uint32_t road_features = 0;
    uint32_t polygon_features = 0;
    uint32_t building_3d_features = 0;
    uint32_t label_features = 0;
    uint32_t camera_features = 0;
    uint32_t traffic_light_features = 0;
    uint32_t section_zone_features = 0;
    uint32_t traffic_features = 0;
    size_t mvt_bytes = 0;
};

// On-the-fly decoder for Naviking MAP3D (map.tidx/map.tzip + city.tidx/city.tzip)
// that transcodes TWD97 CtsLayer vector meshes (including ltype==29 VD0..VD8 major roads)
// plus live camera & traffic-light POIs directly into standard Mapbox Vector Tile v2.1 (.mvt)
// Protobuf buffers for 120Hz MapLibre Native (Metal) rendering.
class VectorTileEncoder {
public:
    bool open(const std::filesystem::path& map3d_dir);
    void close();

    bool isOpen() const noexcept { return loaded_; }

    // Generate MVT v2.1 Protobuf payload for Web Mercator Slippy Tile (z, x, y).
    // Emits layers: "polygons", "boundaries", "roads" (with normalized "class" & integer "rank"),
    // "buildings" (with "height" in meters), "road_labels", "cameras", and "traffic_lights".
    std::vector<uint8_t> encodeTile(int z, int tile_x, int tile_y,
                                    VectorTileStats* out_stats = nullptr,
                                    uint32_t extent = 4096,
                                    const SpeedCameraIndex* cameras = nullptr,
                                    const RoadNetwork* network = nullptr,
                                    bool include_traffic = true,
                                    bool has_traffic_time = false,
                                    uint16_t traffic_mmdd = 101,
                                    uint16_t traffic_hhmm = 1200,
                                    uint8_t traffic_wday_bit = 0x7Fu) const;

private:
    struct TidxLevel {
        int32_t min_tx = 0;
        int32_t count_tx = 0;
        int32_t min_ty = 0;
        int32_t count_ty = 0;
        uint32_t tile_size_m = 500;
        uint32_t table_offset = 0;
    };

    struct TidxArchive {
        MappedFile tidx;
        MappedFile tzip;
        int32_t origin_x = 0;
        int32_t origin_y = 0;
        std::vector<TidxLevel> levels;

        bool openPair(const std::filesystem::path& tidx_path, const std::filesystem::path& tzip_path);
        void close();
        bool decompressTile(size_t level_idx, int32_t tx, int32_t ty, std::vector<uint8_t>& out_buf) const;
    };

    static size_t selectMapLevelForZoom(int z, size_t num_levels) noexcept;

    TidxArchive map_archive_;
    TidxArchive city_archive_;
    bool loaded_ = false;
};

} // namespace nkmap
