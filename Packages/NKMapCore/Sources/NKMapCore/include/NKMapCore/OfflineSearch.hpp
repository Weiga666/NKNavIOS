#pragma once
#include "NKMapCore/FourKzVfs.hpp"
#include "NKMapCore/GeoProjection.hpp"
#include "NKMapCore/MappedFile.hpp"
#include <atomic>
#include <cstdint>
#include <filesystem>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace nkmap {

struct AddressResult {
    std::string county;
    std::string town;
    std::string road;
    std::string doorplate;      // e.g. "7號", "8巷7號"
    std::string full_address;   // e.g. "台北市信義區信義路五段7號"
    Twd97Coord twd97{};
    Wgs84Coord wgs84{};
};

struct PoiResult {
    uint32_t poi_id = 0;
    std::string name;
    std::string branch_or_alias;
    std::string full_address;
    std::string phone;
    uint32_t kind_code = 0;
    double distance_m = 0.0;
    Twd97Coord twd97{};
    Wgs84Coord wgs84{};
};

struct IntersectionResult {
    std::string county;
    std::string town;
    std::string road_a;
    std::string road_b;
    std::string description;    // e.g. "台北市信義區 信義路五段 × 松智路"
    Twd97Coord twd97{};
    Wgs84Coord wgs84{};
};

// Zero-conversion offline search engine over addr.dbz (6.68M Taiwan doorplates),
// poi.dbz (898,580 POIs), and inters.dbz (road intersections).
class OfflineSearch {
public:
    bool open(const std::filesystem::path& map_root_dir);
    void close();

    bool isOpen() const noexcept { return loaded_; }
    size_t roadCount() const noexcept { return addr_roads_.size(); }
    uint32_t doorplateCount() const noexcept { return total_doorplates_; }
    uint32_t poiCount() const noexcept { return total_pois_; }
    uint32_t adminCellCount() const noexcept { return adm_cell_count_; }

    // v1.0.22: Zero-copy point-in-polygon district lookup from DB/pNavi.adm (e.g. "台北市信義區", "新北市永和區")
    std::string lookupAdminDistrict(double twd97_x, double twd97_y) const;

    // Normalize Taiwan address text: "臺"->"台", fullwidth digits/letters -> ASCII,
    // Arabic section numbers "5段"->"五段" for road matching.
    static std::string normalizeTaiwanQuery(std::string_view input);

    // Offline Taiwan doorplate search (e.g. "臺北市信義區信義路5段7號", "台北市信義路五段7號")
    std::vector<AddressResult> searchAddress(std::string_view query, size_t max_results = 20) const;

    // Audit #3 (v1.0.25): Thread-safe lazy/background builder for the 898k POI 2km spatial grid so cold start skips ~500ms I/O.
    void ensurePoiGridBuilt() const;

    // Spatial + keyword POI search over poi.dbz (898k POIs)
    std::vector<PoiResult> searchPoi(std::string_view keyword,
                                     Wgs84Coord center,
                                     double max_radius_m = 5000.0,
                                     size_t max_results = 30) const;

    // Offline road intersection search (e.g. "信義路五段", "松仁路")
    std::vector<IntersectionResult> searchIntersection(std::string_view road_a,
                                                       std::string_view road_b,
                                                       std::string_view county_or_town_hint = "",
                                                       size_t max_results = 20) const;

    // Item #5 Enhancement: Sub-millisecond nearest doorplate lookup via addr.dbz -> net2hn + hn (e.g. "112號")
    std::string findNearestDoorplateForLink(uint16_t mesh_id,
                                            uint16_t local_link_id,
                                            double dist_along_link_m) const;

private:
    struct AdminEntry {
        uint16_t parent_idx = 0;
        uint16_t sub_start = 0;
        std::string name; // Normalized ("臺"->"台")
        int32_t x = 0;
        int32_t y = 0;
    };

    struct AddrRoadEntry {
        uint16_t town_idx = 0;
        uint32_t road_name_idx = 0;
        uint32_t hn_start = 0;
        uint32_t hn_end = 0;
        int32_t x = 0;
        int32_t y = 0;
        std::string road_name; // Preloaded UTF-8 (70,390 entries ~ 1.5 MiB RAM for instant <1ms scan)
    };

    struct PoiSpatialItem {
        uint32_t poi_id = 0;
        uint32_t name_idx = 0;
        int32_t x = 0;
        int32_t y = 0;
    };

    FourKzVfs addr_vfs_;
    FourKzVfs poi_vfs_;
    FourKzVfs inters_vfs_;

    std::vector<AdminEntry> admins_;
    std::vector<AddrRoadEntry> addr_roads_;
    uint32_t addr_hn_vfs_offset_ = 0;
    uint32_t total_doorplates_ = 0;

    // Item #5: addr.dbz -> net2hn index (667 meshes -> 5.52M 8-byte (local_link_id, dist_side, hn_idx) records)
    uint32_t net2hn_rec_base_vfs_offset_ = 0;
    uint32_t net2hn_total_entries_ = 0;
    std::vector<uint32_t> net2hn_mesh_offsets_;

    uint32_t poi_body_vfs_offset_ = 0;
    uint32_t total_pois_ = 0;
    // Audit #3 (v1.0.25): Lazy 2km spatial grid built on background warm-up or first POI query
    mutable std::atomic<bool> poi_grid_ready_{false};
    mutable std::mutex poi_grid_mutex_;
    mutable std::unordered_map<int64_t, std::vector<PoiSpatialItem>> poi_grid_;

    // v1.0.22: DB/pNavi.adm VTBL2.0 zero-copy administrative polygon grid
    MappedFile adm_file_;
    double adm_origin_x_ = 0.0;
    double adm_origin_y_ = 0.0;
    double adm_cell_w_ = 2032.0;
    double adm_cell_h_ = 2032.0;
    uint16_t adm_nx_ = 0;
    uint16_t adm_ny_ = 0;
    uint32_t adm_cell_count_ = 0;

    bool loaded_ = false;
};

} // namespace nkmap
