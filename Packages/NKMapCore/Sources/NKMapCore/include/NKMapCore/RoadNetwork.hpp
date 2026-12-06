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
    Auto = 0,       // 自動依感測器/演算法匹配
    ElevatedOnly = 1,// 強制鎖定高架道路 (一鍵切換高架)
    SurfaceOnly = 2 // 強制鎖定平面道路 (一鍵切換平面)
};

struct MeshMeta {
    int32_t min_x = 0, min_y = 0, max_x = 0, max_y = 0;
    uint32_t link_count = 0;
    uint32_t link_offset = 0;     // Offset within net.r
    uint32_t node_count = 0;
    uint32_t node_offset = 0;     // Offset within net.r
    uint32_t clink_offset = 0;    // Offset within net.r (attr + adj + degree + turn bits)
    uint32_t geom_offset = 0;     // Offset within net.r
    uint32_t global_link_base = 0;
    uint32_t global_node_base = 0;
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
    Twd97Coord projected_pt{};
    Wgs84Coord snapped_wgs84{};
    double distance_m = 0.0;
    double fraction_along_link = 0.0; // [0.0, 1.0] arc-length ratio from u_node to v_node
    bool snapped_forward_se = true;   // Best matching travel direction along link
    double road_heading_deg = 0.0;    // Local road tangent heading in travel direction [0, 360)
    std::string road_name;
    uint8_t speed_limit_kmh = 0;
    bool is_elevated = false;
    bool is_tunnel = false;
    bool has_parallel_elevated_or_surface = false; // Triggers Smart Liquid Glass [高架 ⇅ 平面] capsule!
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
    size_t junctionImageCount() const noexcept { return junction_images_.size(); }

    const CompactLink& link(uint32_t global_link_id) const noexcept { return links_[global_link_id]; }
    const GlobalNode& node(uint32_t node_id) const noexcept { return nodes_[node_id]; }
    const std::vector<DirectedEdge>& adjEdges() const noexcept { return adj_edges_; }

    std::string roadName(uint32_t rname_idx) const;
    std::vector<Twd97Coord> linkPolyline(uint32_t global_link_id) const;

    // Check if leaving (mesh_id, local_link_id, forward_se) requires a Taiwan Scooter Two-Stage Left Turn
    bool hasHookTurn(uint16_t mesh_id, uint16_t local_link_id, bool forward_se) const noexcept;

    // Lookup 800x480 junction view PNG name (in EntryImg800_480.uib) when transitioning in_link -> out_link
    std::string findJunctionImage(uint32_t in_global_link, bool in_forward_se,
                                  uint32_t out_global_link, bool out_forward_se) const;

    // Bug #2 Fix: Exact multi-link sequence matching against Entryinfo.dat at the exact split transition
    // ending at route_links[exit_idx], preventing premature/wrong-branch junction popups!
    std::string findJunctionImageForRoute(const std::vector<uint32_t>& route_links, size_t exit_idx) const;

    // Bug #11 Fix: Collect deduplicated traffic-light intersection TWD97 coordinates inside a bounding box
    std::vector<Twd97Coord> collectTrafficLightsInTwd97Box(const Twd97Box& box) const;

    // Check if a turn from in_global_link -> out_global_link at shared_node is prohibited by net.r turn matrix
    bool isTurnProhibited(uint32_t in_global_link, uint32_t out_global_link, uint32_t via_node) const noexcept;

    // Spatial road snapping with polyline curve projection, heading disambiguation, and layer lock (DEF-01)
    std::optional<RoadSnapResult> snapToRoad(double x_m, double y_m,
                                             VehicleType vt,
                                             RoadLayerFilter layer_filter = RoadLayerFilter::Auto,
                                             double max_search_radius_m = 250.0,
                                             std::optional<double> heading_deg = std::nullopt,
                                             bool unlock_bigbike_freeway = false) const;

private:
    bool loadHookTurns(const std::filesystem::path& path);
    bool loadEntryJunctionImages(const std::filesystem::path& path);
    bool loadTrafficLights(const std::filesystem::path& path, uint32_t total_links,
                           std::vector<uint8_t>& tl_bits);

    FourKzVfs net_vfs_;
    uint32_t net_r_vfs_offset_ = 0;
    std::vector<MeshMeta> meshes_;
    std::vector<CompactLink> links_;
    std::vector<GlobalNode> nodes_;
    std::vector<DirectedEdge> adj_edges_;

    // Packed prohibited turn pairs: ((uint64_t)in_global_link << 32) | out_global_link
    std::unordered_set<uint64_t> prohibited_turns_;

    // HookTurnInfo.dat packed PathId keys: (dir_es << 31) | (mesh_id << 16) | local_link_id
    std::unordered_set<uint32_t> hook_turn_keys_;

    struct EntryJunctionRecord {
        std::string image_name;
        std::vector<uint32_t> pids; // Ordered sequence of (mesh_id << 16 | local_link_id), ending at the split exit link
    };

    // Entryinfo.dat indexed by final transition pair ((uint64_t)pids[n-2] << 32 | pids[n-1]) -> candidate full sequences
    std::unordered_map<uint64_t, std::vector<EntryJunctionRecord>> junction_images_;

    // Spatial 1km hash grid: key = ((int64_t)gx << 32) | (uint32_t)gy -> list of global_link_ids
    std::unordered_map<int64_t, std::vector<uint32_t>> spatial_grid_;

    bool loaded_ = false;
};

} // namespace nkmap
