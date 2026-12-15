#include "NKMapCore/RoadNetwork.hpp"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <numeric>
#include <queue>

namespace nkmap {

namespace {
struct DisjointSet {
    std::vector<uint32_t> parent;
    explicit DisjointSet(size_t n) : parent(n) {
        std::iota(parent.begin(), parent.end(), 0u);
    }
    uint32_t find(uint32_t x) noexcept {
        while (parent[x] != x) {
            parent[x] = parent[parent[x]];
            x = parent[x];
        }
        return x;
    }
    void unite(uint32_t a, uint32_t b) noexcept {
        a = find(a);
        b = find(b);
        if (a != b) {
            if (a < b) parent[b] = a;
            else parent[a] = b;
        }
    }
};

int64_t makeGridKey(int32_t gx, int32_t gy) noexcept {
    return (static_cast<int64_t>(gx) << 32) | static_cast<uint32_t>(gy);
}

inline double angleDiffDeg(double a, double b) noexcept {
    return std::abs(std::fmod(a - b + 540.0, 360.0) - 180.0);
}
} // namespace

void RoadNetwork::close() {
    loaded_ = false;
    spatial_grid_.clear();
    junction_images_.clear();
    junction_images_by_start_.clear();
    junction_record_count_ = 0;
    hook_turn_keys_.clear();
    prohibited_turns_.clear();
    time_domains_.clear();
    noturn_rules_.clear();
    noturn_by_exit_.clear();
    noturn_by_entry_.clear();
    net_cameras_.clear();
    cameras_by_state_.clear();
    camera_grid_.clear();
    section_corridors_.clear();
    road_mileages_.clear();
    rpcost_ = RpcostConfig{};
    signposts_.clear();
    signposts_by_first_state_.clear();
    lane_templates_.clear();
    real_images_.clear();
    roadkill_zones_.clear();
    roadkill_by_state_.clear();
    hsr_schedules_.clear();
    hsr_zones_.clear();
    hsr_by_state_.clear();
    highway_facilities_.clear();
    highway_facilities_by_state_.clear();
    highway_facility_grid_.clear();
    link_rno_code_.clear();
    link_rno_name_idx_.clear();
    rno_names_.clear();
    extra_height_limits_.clear();
    extra_weight_limits_.clear();
    ipc_bits_se_.clear();
    ipc_bits_es_.clear();
    link_groups_.clear();
    traffic_corridor_meta_.clear();
    extra_td_speeds_.clear();
    traffic_grid_.clear();
    traffic_corridor_count_ = 0;
    traffic_monitored_links_ = 0;
    adj_edges_.clear();
    nodes_.clear();
    links_.clear();
    meshes_.clear();
    lc_bitset_.clear();
    lc_midx_.clear();
    lc_rec_cnt_ = 0;
    lc_rec_base_ = 0;
    lc_data_base_ = 0;
    lanecon_vfs_.close();
    net_vfs_.close();
}

bool RoadNetwork::loadHookTurns(const std::filesystem::path& path) {
    MappedFile mf;
    if (!mf.open(path) || mf.size() < 0x28) return false;
    const uint8_t* p = mf.data();
    if (std::memcmp(p, "KWT 3D_SIGN", 11) != 0) return false;
    uint32_t idx_cnt = 0, item_cnt = 0;
    std::memcpy(&idx_cnt, p + 0x1C, 4);
    std::memcpy(&item_cnt, p + 0x24, 4);
    const size_t rec_base = 0x28 + static_cast<size_t>(idx_cnt) * 4;
    if (mf.size() < rec_base + static_cast<size_t>(item_cnt) * 16) return false;

    hook_turn_keys_.reserve(item_cnt);
    for (uint32_t i = 0; i < item_cnt; ++i) {
        uint32_t path_id = 0;
        std::memcpy(&path_id, p + rec_base + static_cast<size_t>(i) * 16 + 8, 4);
        hook_turn_keys_.insert(path_id);
    }
    return true;
}

bool RoadNetwork::loadEntryJunctionImages(const std::filesystem::path& path) {
    MappedFile mf;
    if (!mf.open(path) || mf.size() < 80) return false;
    const uint8_t* p = mf.data();
    uint32_t ver = 0, cnt = 0;
    std::memcpy(&ver, p + 0, 4);
    std::memcpy(&cnt, p + 4, 4);
    if (ver != 250 || cnt == 0) return false;

    // Bug #2 Fix (empirically verified via CEntryInfoMng::loadEntryInfo disassembly & Entryinfo.dat EOF check):
    // - Offset 0..8: uint32 ver=250, uint32 cnt=10,680
    // - Offset 8 .. 8 + cnt*72: 72-byte records with pids[10] (40B) FIRST at +0x00 and image_name[32] SECOND at +0x28!
    // - Offset 8 + cnt*72 .. EOF: magic 0x180930EF + ext_cnt (40) variable-length records (>10 links):
    //   uint32 pid_cnt + pid_cnt*4B pids + 16B image_name.
    // All pids[0..N-1] are in REAL FORWARD TRAVEL ORDER: approach link pids[0] -> ... -> exit link pids[N-1].
    junction_images_.clear();
    junction_images_by_start_.clear();
    junction_record_count_ = 0;
    junction_images_.reserve(cnt + 64);
    junction_images_by_start_.reserve(cnt / 2 + 64);

    auto registerRecord = [&](std::string img_name, std::vector<uint32_t> seq) {
        if (img_name.empty() || seq.size() < 2) return;
        const uint64_t final_pair_key =
            (static_cast<uint64_t>(seq[seq.size() - 2]) << 32) | seq[seq.size() - 1];
        const uint32_t start_pid = seq.front();
        EntryJunctionRecord rec{std::move(img_name), std::move(seq)};
        junction_images_[final_pair_key].push_back(rec);
        junction_images_by_start_[start_pid].push_back(std::move(rec));
        junction_record_count_++;
    };

    const size_t fixed_base = 8;
    for (uint32_t ri = 0; ri < cnt; ++ri) {
        const size_t off = fixed_base + static_cast<size_t>(ri) * 72;
        if (off + 72 > mf.size()) break;

        uint32_t raw_pids[10]{};
        std::memcpy(raw_pids, p + off + 0, 40);
        char name_buf[33]{};
        std::memcpy(name_buf, p + off + 40, 32);
        std::string img_name(name_buf);
        if (img_name.empty()) continue;

        std::vector<uint32_t> seq;
        seq.reserve(10);
        for (int k = 0; k < 10; ++k) {
            if (raw_pids[k] == 0xFFFFFFFFu || raw_pids[k] == 0u) break;
            seq.push_back(raw_pids[k] & 0x7FFFFFFFu);
        }
        registerRecord(std::move(img_name), std::move(seq));
    }

    // Parse extended >10-link complex interchange records at exact tail offset (magic = 0x180930EF)
    const size_t tail_off = fixed_base + static_cast<size_t>(cnt) * 72;
    if (tail_off + 8 <= mf.size()) {
        uint32_t magic = 0, ext_cnt = 0;
        std::memcpy(&magic, p + tail_off, 4);
        std::memcpy(&ext_cnt, p + tail_off + 4, 4);
        if (magic == 0x180930EFu && ext_cnt > 0 && ext_cnt < 100000u) {
            size_t ep = tail_off + 8;
            for (uint32_t ei = 0; ei < ext_cnt && ep + 4 <= mf.size(); ++ei) {
                uint32_t pc = 0;
                std::memcpy(&pc, p + ep, 4);
                ep += 4;
                if (pc == 0 || pc > 128 || ep + static_cast<size_t>(pc) * 4 + 16 > mf.size()) break;
                std::vector<uint32_t> seq(pc);
                std::memcpy(seq.data(), p + ep, static_cast<size_t>(pc) * 4);
                for (auto& pid : seq) pid &= 0x7FFFFFFFu;
                ep += static_cast<size_t>(pc) * 4;
                char ename[17]{};
                std::memcpy(ename, p + ep, 16);
                ep += 16;
                registerRecord(std::string(ename), std::move(seq));
            }
        }
    }

    return junction_record_count_ > 0;
}

bool RoadNetwork::loadTrafficLights(const std::filesystem::path& path, uint32_t total_links,
                                    std::vector<uint8_t>& tl_bits) {
    MappedFile mf;
    if (!mf.open(path) || mf.size() < 0x1C) return false;
    uint32_t ver = 0, m_cnt = 0, bit_bytes = 0;
    std::memcpy(&ver, mf.data() + 0, 4);
    std::memcpy(&m_cnt, mf.data() + 4, 4);
    std::memcpy(&bit_bytes, mf.data() + 8, 4);
    const uint32_t expected_bytes = (total_links + 7) >> 3;
    if (ver != 100 || bit_bytes != expected_bytes) return false;
    const size_t total_bit_buf = ((static_cast<size_t>(bit_bytes) * 2) + 3) & ~size_t(3);
    if (mf.size() < 0x1C + total_bit_buf) return false;
    tl_bits.assign(mf.data() + 0x1C, mf.data() + 0x1C + total_bit_buf);
    return true;
}

bool RoadNetwork::open(const std::filesystem::path& map_root_dir) {
    close();
    const auto net_dir = map_root_dir / "NET";
    if (!net_vfs_.open(net_dir / "network.dbz") || !net_vfs_.hasSubfile("net.r")) {
        close();
        return false;
    }

    const auto nr_sf = net_vfs_.subfileInfo("net.r");
    net_r_vfs_offset_ = nr_sf.offset;

    uint8_t nr_hdr[56] = {};
    if (!net_vfs_.readBytes(net_r_vfs_offset_, nr_hdr, sizeof(nr_hdr))) {
        close();
        return false;
    }
    uint32_t version = 0, mesh_cnt = 0;
    std::memcpy(&version, nr_hdr + 0, 4);
    std::memcpy(&mesh_cnt, nr_hdr + 24, 4);
    if ((version != 5 && version != 6) || mesh_cnt == 0 || mesh_cnt > 4096) {
        close();
        return false;
    }

    std::vector<uint8_t> raw_meshes(static_cast<size_t>(mesh_cnt) * 144);
    if (!net_vfs_.readBytes(net_r_vfs_offset_ + 56, raw_meshes.data(), raw_meshes.size())) {
        close();
        return false;
    }

    meshes_.resize(mesh_cnt);
    uint32_t total_links = 0;
    uint32_t total_raw_nodes = 0;
    for (uint32_t mi = 0; mi < mesh_cnt; ++mi) {
        const uint8_t* mp = raw_meshes.data() + static_cast<size_t>(mi) * 144;
        auto& m = meshes_[mi];
        std::memcpy(&m.min_x, mp + 0x00, 4);
        std::memcpy(&m.min_y, mp + 0x04, 4);
        std::memcpy(&m.max_x, mp + 0x08, 4);
        std::memcpy(&m.max_y, mp + 0x0C, 4);
        std::memcpy(&m.link_count, mp + 0x10, 4);
        std::memcpy(&m.link_offset, mp + 0x14, 4);
        std::memcpy(&m.node_count, mp + 0x1C, 4);
        std::memcpy(&m.node_offset, mp + 0x20, 4);
        std::memcpy(&m.clink_offset, mp + 0x2C, 4);
        uint32_t nt_cnts[7]{};
        std::memcpy(nt_cnts, mp + 0x38, 28);
        m.noturn_se_count = 0;
        for (int k = 0; k < 7; ++k) m.noturn_se_count += nt_cnts[k];
        std::memcpy(&m.noturn_se_offset, mp + 0x54, 4);
        std::memcpy(&m.geom_offset, mp + 0x88, 4);
        m.global_link_base = total_links;
        m.global_node_base = total_raw_nodes;
        total_links += m.link_count;
        total_raw_nodes += m.node_count;
    }

    // Optional road width subfile (1 byte per global link)
    std::vector<uint8_t> road_widths;
    if (net_vfs_.hasSubfile("net.width")) {
        const auto w_sf = net_vfs_.subfileInfo("net.width");
        if (w_sf.size >= total_links) {
            road_widths.resize(total_links);
            net_vfs_.readBytes(w_sf.offset, road_widths.data(), total_links);
        }
    }

    // Optional TrafficLight.dat bitset & HookTurnInfo.dat
    std::vector<uint8_t> tl_bits;
    const uint32_t tl_stride = (total_links + 7) >> 3;
    const bool has_tl = loadTrafficLights(net_dir / "TrafficLight.dat", total_links, tl_bits);
    loadHookTurns(net_dir / "HookTurnInfo.dat");
    loadEntryJunctionImages(net_dir / "Entryinfo.dat");

    // Step 1: Read raw nodes across all meshes and stitch cross-mesh boundary nodes!
    // Boundary nodes share exact integer (x, y) TWD97 coordinates AND explicit (adj_mesh, adj_node) links.
    std::vector<int32_t> raw_nx(total_raw_nodes);
    std::vector<int32_t> raw_ny(total_raw_nodes);
    DisjointSet dsu(total_raw_nodes);
    std::unordered_map<int64_t, uint32_t> boundary_coord_map;
    boundary_coord_map.reserve(total_raw_nodes / 12);

    std::vector<uint8_t> node_buf;
    std::vector<uint8_t> clink_buf;

    for (uint32_t mi = 0; mi < mesh_cnt; ++mi) {
        const auto& m = meshes_[mi];
        if (m.node_count == 0) continue;

        node_buf.resize(static_cast<size_t>(m.node_count) * 8);
        if (!net_vfs_.readBytes(net_r_vfs_offset_ + m.node_offset, node_buf.data(), node_buf.size())) {
            continue;
        }

        // Read clink + attr section to check boundary flag & turn prohibitions
        // Calculate section byte size up to next section (geom or end)
        uint32_t max_cl_end = 0;
        for (uint32_t ni = 0; ni < m.node_count; ++ni) {
            uint32_t cl_off = 0;
            std::memcpy(&cl_off, node_buf.data() + static_cast<size_t>(ni) * 8 + 4, 4);
            if (cl_off + 64 > max_cl_end) max_cl_end = cl_off + 64;
        }
        const uint64_t nr_end = net_vfs_.subfileInfo("net.r").size;
        if (m.clink_offset + max_cl_end > nr_end) {
            max_cl_end = static_cast<uint32_t>(nr_end - m.clink_offset);
        }
        clink_buf.resize(max_cl_end);
        net_vfs_.readBytes(net_r_vfs_offset_ + m.clink_offset, clink_buf.data(), clink_buf.size());

        for (uint32_t ni = 0; ni < m.node_count; ++ni) {
            int16_t dx = 0, dy = 0;
            uint32_t cl_off = 0;
            const uint8_t* np = node_buf.data() + static_cast<size_t>(ni) * 8;
            std::memcpy(&dx, np + 0, 2);
            std::memcpy(&dy, np + 2, 2);
            std::memcpy(&cl_off, np + 4, 4);

            const int32_t gx = m.min_x + dx;
            const int32_t gy = m.min_y + dy;
            const uint32_t raw_id = m.global_node_base + ni;
            raw_nx[raw_id] = gx;
            raw_ny[raw_id] = gy;

            const bool on_mesh_edge = (dx <= 2 || dy <= 2 || gx >= m.max_x - 2 || gy >= m.max_y - 2);
            uint8_t attr = (cl_off < clink_buf.size()) ? clink_buf[cl_off] : 0;
            const bool is_bnd = ((attr & 0x80) != 0) || on_mesh_edge;

            if ((attr & 0x80) != 0 && cl_off + 5 <= clink_buf.size()) {
                uint16_t adj_mesh = 0, adj_node = 0;
                std::memcpy(&adj_mesh, clink_buf.data() + cl_off + 1, 2);
                std::memcpy(&adj_node, clink_buf.data() + cl_off + 3, 2);
                if (adj_mesh < mesh_cnt && adj_node < meshes_[adj_mesh].node_count) {
                    dsu.unite(raw_id, meshes_[adj_mesh].global_node_base + adj_node);
                }
            }
            if (is_bnd) {
                const int64_t ckey = makeGridKey(gx, gy);
                auto [it, inserted] = boundary_coord_map.emplace(ckey, raw_id);
                if (!inserted) {
                    dsu.unite(raw_id, it->second);
                }
            }

            // Decode per-node turn prohibition matrix from clink_buf!
            const uint32_t deg = attr & 0x0Fu;
            size_t cp = cl_off + 1 + (((attr & 0x80) != 0) ? 4 : 0);
            if (deg >= 2 && cp + deg * 2 + deg * (deg > 8 ? 2 : 1) <= clink_buf.size()) {
                uint16_t conn_links[16] = {};
                std::memcpy(conn_links, clink_buf.data() + cp, deg * 2);
                cp += deg * 2;
                for (uint32_t i = 0; i < deg; ++i) {
                    uint16_t tmask = 0;
                    if (deg <= 8) {
                        tmask = clink_buf[cp + i];
                    } else {
                        std::memcpy(&tmask, clink_buf.data() + cp + i * 2, 2);
                    }
                    if (tmask == 0 || conn_links[i] >= m.link_count) continue;
                    const uint32_t in_gl = m.global_link_base + conn_links[i];
                    for (uint32_t j = 0; j < deg; ++j) {
                        if ((tmask & (1u << j)) != 0 && conn_links[j] < m.link_count) {
                            const uint32_t out_gl = m.global_link_base + conn_links[j];
                            prohibited_turns_.insert((static_cast<uint64_t>(in_gl) << 32) | out_gl);
                        }
                    }
                }
            }
        }
    }

    // Compact unified node IDs [0 .. unified_cnt - 1]
    std::vector<uint32_t> raw_to_unified(total_raw_nodes, UINT32_MAX);
    nodes_.reserve(total_raw_nodes);
    for (uint32_t i = 0; i < total_raw_nodes; ++i) {
        const uint32_t root = dsu.find(i);
        if (raw_to_unified[root] == UINT32_MAX) {
            raw_to_unified[root] = static_cast<uint32_t>(nodes_.size());
            nodes_.push_back({raw_nx[root], raw_ny[root], 0, 0});
        }
        raw_to_unified[i] = raw_to_unified[root];
    }

    // Step 2: Load all 32-byte TNetLinkRec_KWT records into CompactLink array
    links_.resize(total_links);
    std::vector<uint8_t> link_buf;
    for (uint32_t mi = 0; mi < mesh_cnt; ++mi) {
        const auto& m = meshes_[mi];
        if (m.link_count == 0) continue;
        link_buf.resize(static_cast<size_t>(m.link_count) * 32);
        if (!net_vfs_.readBytes(net_r_vfs_offset_ + m.link_offset, link_buf.data(), link_buf.size())) {
            continue;
        }
        for (uint32_t li = 0; li < m.link_count; ++li) {
            const uint8_t* lr = link_buf.data() + static_cast<size_t>(li) * 32;
            const uint32_t gl_id = m.global_link_base + li;
            auto& cl = links_[gl_id];

            uint16_t snode = 0, enode = 0;
            uint32_t w18 = 0, w1c = 0;
            std::memcpy(&cl.rname_idx, lr + 0x00, 4);
            std::memcpy(&cl.geom_offset, lr + 0x04, 4);
            std::memcpy(&snode, lr + 0x08, 2);
            std::memcpy(&enode, lr + 0x0A, 2);
            std::memcpy(&cl.length_m, lr + 0x10, 2);
            cl.speed_se = lr[0x14];
            cl.speed_es = lr[0x15];
            std::memcpy(&w18, lr + 0x18, 4);
            std::memcpy(&w1c, lr + 0x1C, 4);

            cl.mesh_id = static_cast<uint16_t>(mi);
            cl.local_link_id = static_cast<uint16_t>(li);
            cl.u_node = (snode < m.node_count) ? raw_to_unified[m.global_node_base + snode] : 0;
            cl.v_node = (enode < m.node_count) ? raw_to_unified[m.global_node_base + enode] : 0;

            cl.frc = static_cast<uint8_t>((w18 >> 5) & 0x0Fu);
            cl.facil_type = static_cast<uint8_t>((w18 >> 11) & 0x1Fu);
            cl.allow_mask = static_cast<uint16_t>(
                ((w18 >> 26) & 0x3Fu) |
                (((w1c >> 20) & 0x0Fu) << 6) |
                (((w1c >> 24) & 0x0Fu) << 10)
            );

            // Direction bitmask in (w18 >> 9) & 0x03 (1 = OPEN, 0 = CLOSED):
            //   0x01 = SE (snode -> enode) open
            //   0x02 = ES (enode -> snode) open
            //   0x03 = Two-way open (both SE and ES allowed)
            //   0x00 = Closed both ways
            const uint32_t dir_mask = (w18 >> 9) & 0x03u;
            uint8_t flg = static_cast<uint8_t>(dir_mask);

            // IsRampLink (0x5a0a5c: mask 0x000c0200 >> facil_type): facil_type in {9, 18, 19}
            if (((0x000C0200u >> cl.facil_type) & 1u) != 0) flg |= 0x10;
            // Bug #5 Fix (empirically verified on Taipei net.r):
            //   z_level = w1c & 0x0F: 5 == surface, >= 6 == elevated/viaduct/bridge, <= 4 == underpass!
            //   facil_type 1=Freeway Elevated, 2=Overpass, 17=Elevated Expressway/Viaduct
            //   facil_type 12=Fast Lane, 13=Slow Lane, 10=Surface Road under Viaduct (all z_level==5, NEVER elevated!)
            //   (w1c & 0x30) was a surface lane/divider attribute and MUST NOT set elevated!
            const uint32_t z_level = w1c & 0x0Fu;
            const bool is_surface_boulevard_lane = (cl.facil_type == 10 || cl.facil_type == 12 || cl.facil_type == 13);
            if (!is_surface_boulevard_lane &&
                (z_level >= 6u || cl.facil_type == 1 || cl.facil_type == 2 || cl.facil_type == 17)) {
                flg |= 0x04;
            }
            // Bug #5 & #12 Fix: Real Tunnels (facil_type == 6, e.g. 中和/文山/福德隧道) & Underpasses (facil_type == 3, z_level <= 4)
            // Note: facil_type == 4 is the surface road ABOVE an underpass, NOT a tunnel!
            if (cl.facil_type == 3 || cl.facil_type == 6 || z_level <= 4u) flg |= 0x08;
            // 3D float vertex format in net.g: lr[0x1F] & 0x10 (lsls r1, r1, #0x1b; bmi)
            if ((lr[0x1F] & 0x10u) != 0) flg |= 0x20;

            if (has_tl) {
                const uint32_t byte_idx = gl_id >> 3;
                const uint8_t bit_mask = static_cast<uint8_t>(1u << (gl_id & 7u));
                if ((tl_bits[byte_idx] & bit_mask) != 0) flg |= 0x40;
                if ((tl_bits[tl_stride + byte_idx] & bit_mask) != 0) flg |= 0x80;
            }
            cl.flags = flg;
            cl.width_dm = (gl_id < road_widths.size()) ? road_widths[gl_id] : 2;

            // Insert into 1km spatial grid using endpoint bounding box
            const auto& nu = nodes_[cl.u_node];
            const auto& nv = nodes_[cl.v_node];
            const int32_t gx0 = std::min(nu.x, nv.x) / 1000;
            const int32_t gx1 = std::max(nu.x, nv.x) / 1000;
            const int32_t gy0 = std::min(nu.y, nv.y) / 1000;
            const int32_t gy1 = std::max(nu.y, nv.y) / 1000;
            for (int32_t gx = gx0; gx <= gx1; ++gx) {
                for (int32_t gy = gy0; gy <= gy1; ++gy) {
                    spatial_grid_[makeGridKey(gx, gy)].push_back(gl_id);
                }
            }
        }
    }

    // Step 3: Build CSR adjacency array (outgoing + incoming incident links at each GlobalNode)
    std::vector<uint32_t> counts(nodes_.size(), 0);
    for (const auto& cl : links_) {
        if (cl.u_node < nodes_.size() && cl.v_node < nodes_.size()) {
            counts[cl.u_node]++;
            if (cl.v_node != cl.u_node) counts[cl.v_node]++;
        }
    }
    uint32_t running = 0;
    for (size_t i = 0; i < nodes_.size(); ++i) {
        nodes_[i].adj_begin = running;
        nodes_[i].adj_end = running;
        running += counts[i];
    }
    adj_edges_.resize(running);
    for (uint32_t gl_id = 0; gl_id < links_.size(); ++gl_id) {
        const auto& cl = links_[gl_id];
        if (cl.u_node >= nodes_.size() || cl.v_node >= nodes_.size()) continue;
        adj_edges_[nodes_[cl.u_node].adj_end++] = {gl_id, cl.v_node, true};
        if (cl.v_node != cl.u_node) {
            adj_edges_[nodes_[cl.v_node].adj_end++] = {gl_id, cl.u_node, false};
        }
    }

    // Step 4 (DEF-03 fix): Propagate 0x80 freeway-connector flag up to 3 ramp hops from National Freeways (frc==0)
    // so BigBike "Unlock Freeway" unlocks freeway interchanges without unlocking urban car-only underpasses!
    std::vector<uint8_t> node_fwy_hop(nodes_.size(), 0);
    for (auto& cl : links_) {
        if (cl.frc == 0) {
            cl.facil_type |= 0x80u;
            if (cl.u_node < nodes_.size()) node_fwy_hop[cl.u_node] = 1;
            if (cl.v_node < nodes_.size()) node_fwy_hop[cl.v_node] = 1;
        }
    }
    for (int hop = 0; hop < 3; ++hop) {
        for (auto& cl : links_) {
            if ((cl.facil_type & 0x80u) != 0) continue;
            // Must be an explicit interchange ramp where Car is allowed
            if (!cl.isRamp() || (cl.allow_mask & 0x001u) == 0) continue;
            const bool touches = (cl.u_node < nodes_.size() && node_fwy_hop[cl.u_node] > 0) ||
                                 (cl.v_node < nodes_.size() && node_fwy_hop[cl.v_node] > 0);
            if (touches) {
                cl.facil_type |= 0x80u;
                if (cl.u_node < nodes_.size()) node_fwy_hop[cl.u_node] = 1;
                if (cl.v_node < nodes_.size()) node_fwy_hop[cl.v_node] = 1;
            }
        }
    }

    // Step 5 (Bug #4 Fix): Load net.td time domains and full 2..8-link per-vehicle TNetNoTurn rules
    loadTimeDomains();
    loadMultiLinkNoTurns();

    // Step 6 (Bug #16 & Item #11 Fix): Load link-bound net.camera & trace true Section Speed corridors
    loadNetCameras();
    // Bug #29 Fix: Open real MAP/NET/LaneCon.dbz stream (loads ~192 KB header/bitset/index, LRU-caches 4 KB blocks on demand)
    loadLaneCon(net_dir / "LaneCon.dbz", total_links);
    // Req #19: Load real MAP/NET/RoadMileageInfo.dat highway mileage posts
    loadRoadMileages(net_dir / "RoadMileageInfo.dat");
    // v1.0.22: Load all remaining offline NET datasets & network.dbz subfiles
    loadRpcostConfig(net_dir / "rpcost.ini");
    loadSignposts(net_dir / "SignpostInfo.dat");
    loadLaneTemplates(net_dir / "LaneT.dat");
    loadRealImages(net_dir / "RealImage.dat");
    loadRoadkillZones(net_dir / "RoadkillInfo.dat");
    loadHsrOpenShoulders(net_dir / "HSRInfo.dat");
    loadHighwayFacilities();
    loadRouteNumbers(total_links);
    loadNetExtra();
    loadIpcAndGroup(total_links);
    loadOfflineTrafficDb(net_dir / "LocationTb.dat", total_links);
    loaded_ = true;
    buildSectionSpeedCorridors();
    return true;
}

void RoadNetwork::loadTimeDomains() {
    time_domains_.clear();
    if (!net_vfs_.hasSubfile("net.td")) return;
    const auto sf = net_vfs_.subfileInfo("net.td");
    if (sf.size < 8) return;
    std::vector<uint8_t> buf(sf.size);
    if (!net_vfs_.readBytes(sf.offset, buf.data(), buf.size())) return;
    uint32_t ver = 0, cnt = 0;
    std::memcpy(&ver, buf.data() + 0, 4);
    std::memcpy(&cnt, buf.data() + 4, 4);
    if (cnt == 0 || 8ull + static_cast<uint64_t>(cnt) * 12ull > buf.size()) return;
    time_domains_.resize(cnt);
    for (uint32_t i = 0; i < cnt; ++i) {
        const uint8_t* rp = buf.data() + 8 + static_cast<size_t>(i) * 12;
        uint16_t h[6]{};
        std::memcpy(h, rp, 12);
        time_domains_[i] = {h[2], h[3], h[4], h[5]};
    }
}

void RoadNetwork::loadMultiLinkNoTurns() {
    noturn_rules_.clear();
    noturn_by_exit_.clear();
    noturn_by_entry_.clear();

    size_t total_est = 0;
    for (const auto& m : meshes_) total_est += m.noturn_se_count;
    noturn_rules_.reserve(total_est);
    noturn_by_exit_.reserve(total_est / 2 + 16);
    noturn_by_entry_.reserve(total_est / 2 + 16);

    const uint64_t nr_size = net_vfs_.subfileInfo("net.r").size;
    std::vector<uint8_t> nt_buf;

    for (uint32_t mi = 0; mi < meshes_.size(); ++mi) {
        const auto& m = meshes_[mi];
        if (m.noturn_se_count == 0) continue;
        const size_t bytes = static_cast<size_t>(m.noturn_se_count) * 44u;
        if (static_cast<uint64_t>(m.noturn_se_offset) + bytes > nr_size) continue;
        nt_buf.resize(bytes);
        if (!net_vfs_.readBytes(net_r_vfs_offset_ + m.noturn_se_offset, nt_buf.data(), bytes)) {
            continue;
        }
        for (uint32_t ri = 0; ri < m.noturn_se_count; ++ri) {
            const uint8_t* rec = nt_buf.data() + static_cast<size_t>(ri) * 44u;
            const uint8_t len = rec[40];
            if (len < 2 || len > 8) continue;

            MultiLinkNoTurnRule rule{};
            rule.length = len;
            rule.days_mask = rec[41];
            std::memcpy(&rule.vehicle_prohibit_mask, rec + 42, 2);
            std::memcpy(rule.td_ids, rec + 32, 8);
            if (rule.vehicle_prohibit_mask == 0) continue;

            // Empirically verified on Taipei Mesh 588:
            // rec[0] is the FINAL EXIT link, rec[len-1] is the FIRST ENTRY link;
            // bit 15 == 1 means forward SE (u->v -> state_dir=0), bit 15 == 0 means reverse ES (v->u -> state_dir=1).
            bool valid = true;
            for (uint8_t k = 0; k < len; ++k) {
                const uint8_t raw_idx = static_cast<uint8_t>(len - 1u - k);
                uint16_t mesh_i = 0, ldir = 0;
                std::memcpy(&mesh_i, rec + static_cast<size_t>(raw_idx) * 4u, 2);
                std::memcpy(&ldir, rec + static_cast<size_t>(raw_idx) * 4u + 2, 2);
                const uint16_t lid = ldir & 0x7FFFu;
                const bool fwd_se = (ldir & 0x8000u) != 0;
                if (mesh_i >= meshes_.size() || lid >= meshes_[mesh_i].link_count) {
                    valid = false;
                    break;
                }
                const uint32_t gl = meshes_[mesh_i].global_link_base + lid;
                rule.states[k] = (gl << 1) | (fwd_se ? 0u : 1u);
            }
            if (!valid) continue;

            const uint32_t rule_idx = static_cast<uint32_t>(noturn_rules_.size());
            noturn_rules_.push_back(rule);
            noturn_by_exit_[rule.states[len - 1]].push_back(rule_idx);
            noturn_by_entry_[rule.states[0]].push_back(rule_idx);
        }
    }
}

void RoadNetwork::loadNetCameras() {
    net_cameras_.clear();
    cameras_by_state_.clear();
    camera_grid_.clear();
    if (!net_vfs_.hasSubfile("net.camera")) return;

    const auto sf = net_vfs_.subfileInfo("net.camera");
    if (sf.size < 16) return;
    std::vector<uint8_t> buf(sf.size);
    if (!net_vfs_.readBytes(sf.offset, buf.data(), buf.size())) return;

    uint32_t m_cnt = 0, cam_cnt = 0, bit_bytes = 0;
    std::memcpy(&m_cnt, buf.data() + 0, 4);
    std::memcpy(&cam_cnt, buf.data() + 4, 4);
    std::memcpy(&bit_bytes, buf.data() + 8, 4);
    const size_t bit_total = ((static_cast<size_t>(bit_bytes) * 2u) + 3u) & ~size_t(3u);
    const size_t idx_off = 12u + bit_total;
    const size_t rec_base = idx_off + static_cast<size_t>(m_cnt + 1u) * 4u;
    const size_t rec_end = rec_base + static_cast<size_t>(cam_cnt) * 16u;
    if (rec_end > buf.size()) return;

    // Bug #61 Fix: Decode the 83KB net.camera tail table containing per-camera 64-bit AI tech-enforcement bitmasks
    // AND the trailing self-describing UTF-16LE AI_Camera_Item violation dictionary!
    ai_camera_items_.clear();
    const bool has_tail_ptrs = (rec_end + static_cast<size_t>(cam_cnt) * 4u <= buf.size());
    if (has_tail_ptrs) {
        size_t max_ex_end = static_cast<size_t>(cam_cnt) * 4u;
        for (uint32_t ci = 0; ci < cam_cnt; ++ci) {
            uint32_t ex_off = 0;
            std::memcpy(&ex_off, buf.data() + rec_end + static_cast<size_t>(ci) * 4u, 4);
            if (ex_off != 0 && rec_end + static_cast<size_t>(ex_off) + 16u <= buf.size()) {
                max_ex_end = std::max(max_ex_end, static_cast<size_t>(ex_off) + 16u);
            }
        }
        const size_t dict_off = rec_end + max_ex_end;
        if (dict_off + 12u <= buf.size()) {
            uint32_t payload_len = 0, item_cnt = 0;
            std::memcpy(&payload_len, buf.data() + dict_off + 4u, 4);
            std::memcpy(&item_cnt, buf.data() + dict_off + 8u, 4);
            if (item_cnt > 0 && item_cnt <= 64u && dict_off + 8u + payload_len <= buf.size()) {
                auto decodeUtf16Le = [](const uint8_t* p, size_t byte_len) -> std::string {
                    std::string out;
                    out.reserve(byte_len);
                    for (size_t i = 0; i + 1 < byte_len; i += 2) {
                        uint16_t u = static_cast<uint16_t>(p[i] | (static_cast<uint16_t>(p[i + 1]) << 8));
                        if (u == 0) break;
                        if (u < 0x80u) {
                            out.push_back(static_cast<char>(u));
                        } else if (u < 0x800u) {
                            out.push_back(static_cast<char>(0xC0u | (u >> 6)));
                            out.push_back(static_cast<char>(0x80u | (u & 0x3Fu)));
                        } else {
                            out.push_back(static_cast<char>(0xE0u | (u >> 12)));
                            out.push_back(static_cast<char>(0x80u | ((u >> 6) & 0x3Fu)));
                            out.push_back(static_cast<char>(0x80u | (u & 0x3Fu)));
                        }
                    }
                    return out;
                };
                size_t pos = dict_off + 12u;
                const size_t dict_end = dict_off + 8u + payload_len;
                for (uint32_t k = 0; k < item_cnt && pos + 18u <= dict_end; ++k) {
                    AiCameraTypeItem item{};
                    std::memcpy(&item.bitmask, buf.data() + pos + 0u, 8);
                    std::memcpy(&item.setting_group_id, buf.data() + pos + 8u, 4);
                    std::memcpy(&item.vehicle_filter_mode, buf.data() + pos + 12u, 2);
                    std::memcpy(&item.vehicle_mask, buf.data() + pos + 14u, 2);
                    uint16_t str_bytes = 0;
                    std::memcpy(&str_bytes, buf.data() + pos + 16u, 2);
                    pos += 18u;
                    if (pos + str_bytes > dict_end) break;
                    item.name = decodeUtf16Le(buf.data() + pos, str_bytes);
                    pos += str_bytes;
                    if (item.bitmask != 0 && !item.name.empty()) {
                        ai_camera_items_.push_back(std::move(item));
                    }
                }
            }
        }
    }

    net_cameras_.reserve(cam_cnt);
    cameras_by_state_.reserve(cam_cnt);
    const uint32_t limit_meshes = std::min<uint32_t>(m_cnt, static_cast<uint32_t>(meshes_.size()));

    for (uint32_t mi = 0; mi < limit_meshes; ++mi) {
        uint32_t s_idx = 0, e_idx = 0;
        std::memcpy(&s_idx, buf.data() + idx_off + static_cast<size_t>(mi) * 4u, 4);
        std::memcpy(&e_idx, buf.data() + idx_off + static_cast<size_t>(mi + 1u) * 4u, 4);
        if (s_idx >= e_idx || e_idx > cam_cnt) continue;
        const auto& m = meshes_[mi];

        for (uint32_t ci = s_idx; ci < e_idx; ++ci) {
            const uint8_t* rp = buf.data() + rec_base + static_cast<size_t>(ci) * 16u;
            int32_t cx = 0, cy = 0;
            uint16_t key = 0, h5 = 0;
            std::memcpy(&cx, rp + 0, 4);
            std::memcpy(&cy, rp + 4, 4);
            std::memcpy(&key, rp + 8, 2);
            std::memcpy(&h5, rp + 10, 2);
            const uint8_t b12 = rp[12];
            const uint8_t spd = rp[15];

            const uint16_t lid = key >> 1;
            const bool fwd_se = (key & 1u) != 0; // Empirically verified: 1 == SE, 0 == ES
            if (lid >= m.link_count) continue;

            const uint32_t gl = m.global_link_base + lid;
            const uint32_t cam_idx = static_cast<uint32_t>(net_cameras_.size());
            NetCameraRecord rec{};
            rec.camera_id = static_cast<int32_t>(cam_idx + 1u);
            rec.x = cx;
            rec.y = cy;
            rec.global_link_id = gl;
            rec.dist_along_link_m = h5;
            rec.cam_type = b12;
            rec.speed_limit_kmh = spd;
            rec.forward_se = fwd_se;
            rec.road_name = roadName(links_[gl].rname_idx);

            // Populate exact AI tech-enforcement violation bitmask & human-readable item list for b12 == 6!
            if (b12 == 6 && has_tail_ptrs) {
                uint32_t ex_off = 0;
                std::memcpy(&ex_off, buf.data() + rec_end + static_cast<size_t>(ci) * 4u, 4);
                if (ex_off != 0 && rec_end + static_cast<size_t>(ex_off) + 8u <= buf.size()) {
                    uint64_t mask = 0;
                    std::memcpy(&mask, buf.data() + rec_end + static_cast<size_t>(ex_off), 8);
                    rec.tech_flags = mask;
                    uint8_t cnt = 0;
                    std::string joined;
                    for (const auto& item : ai_camera_items_) {
                        if ((mask & item.bitmask) != 0) {
                            if (!joined.empty()) joined += "\xE3\x80\x81"; // "、"
                            joined += item.name;
                            ++cnt;
                        }
                    }
                    rec.tech_item_count = cnt;
                    rec.tech_items_text = std::move(joined);
                }
            }

            net_cameras_.push_back(rec);
            const uint32_t st = (gl << 1) | (fwd_se ? 0u : 1u);
            cameras_by_state_[st].push_back(cam_idx);
            const int32_t gx = static_cast<int32_t>(std::floor(static_cast<double>(cx) / 1000.0));
            const int32_t gy = static_cast<int32_t>(std::floor(static_cast<double>(cy) / 1000.0));
            camera_grid_[makeGridKey(gx, gy)].push_back(cam_idx);
        }
    }
}

void RoadNetwork::buildSectionSpeedCorridors() {
    section_corridors_.clear();
    if (net_cameras_.empty()) return;

    // Collect directed states containing a Section Speed END gate (cam_type == 5)
    std::unordered_map<uint32_t, uint32_t> end_gate_by_state;
    for (uint32_t i = 0; i < net_cameras_.size(); ++i) {
        if (net_cameras_[i].cam_type == 5) {
            const uint32_t st = (net_cameras_[i].global_link_id << 1) | (net_cameras_[i].forward_se ? 0u : 1u);
            end_gate_by_state[st] = i;
        }
    }
    if (end_gate_by_state.empty()) return;

    // Trace each Section Speed START gate (cam_type == 4) to its matching END gate (cam_type == 5)
    // along directed road topology (bounded Dijkstra up to 18 km, max 1500 expansions per zone).
    for (uint32_t ci = 0; ci < net_cameras_.size(); ++ci) {
        auto& start_cam = net_cameras_[ci];
        if (start_cam.cam_type != 4) continue;

        const uint32_t start_st = (start_cam.global_link_id << 1) | (start_cam.forward_se ? 0u : 1u);
        using PQNode = std::pair<double, uint32_t>;
        std::priority_queue<PQNode, std::vector<PQNode>, std::greater<PQNode>> pq;
        std::unordered_map<uint32_t, double> best_dist;
        std::unordered_map<uint32_t, uint32_t> parent;

        best_dist[start_st] = 0.0;
        parent[start_st] = UINT32_MAX;
        pq.push({0.0, start_st});

        uint32_t found_end_st = UINT32_MAX;
        uint32_t pops = 0;

        while (!pq.empty() && pops < 1500u) {
            const auto [d_so_far, cur_st] = pq.top();
            pq.pop();
            auto bd_it = best_dist.find(cur_st);
            if (bd_it != best_dist.end() && d_so_far > bd_it->second + 1e-3) continue;
            ++pops;

            if (cur_st != start_st && end_gate_by_state.count(cur_st) > 0) {
                found_end_st = cur_st;
                break;
            }
            if (d_so_far > 18000.0) continue;

            const uint32_t cur_gl = cur_st >> 1;
            const bool cur_se = ((cur_st & 1u) == 0);
            const auto& cur_cl = links_[cur_gl];
            const uint32_t head_node = cur_se ? cur_cl.v_node : cur_cl.u_node;
            const auto& nd = nodes_[head_node];

            const auto& cu = nodes_[cur_se ? cur_cl.u_node : cur_cl.v_node];
            const auto& cv = nodes_[head_node];
            const double cur_brg = GeoProjection::planarBearingDeg(cu.x, cu.y, cv.x, cv.y);

            for (uint32_t ei = nd.adj_begin; ei < nd.adj_end; ++ei) {
                const auto& ed = adj_edges_[ei];
                if (ed.global_link_id == cur_gl) continue;
                const auto& ncl = links_[ed.global_link_id];
                if (!(ed.forward_se ? ncl.allowSE() : ncl.allowES())) continue;
                // Avoid jumping off highways/tunnels into tiny alleys
                if (cur_cl.frc <= 4 && ncl.frc >= 7) continue;

                const auto& nv = nodes_[ed.to_node];
                const double nbrg = GeoProjection::planarBearingDeg(cv.x, cv.y, nv.x, nv.y);
                const double turn_deg = angleDiffDeg(cur_brg, nbrg);
                if (turn_deg > 115.0) continue;

                const uint32_t next_st = (ed.global_link_id << 1) | (ed.forward_se ? 0u : 1u);
                // Mild penalty for turning off same road name so corridor stays on main route
                const double turn_pen = (cur_cl.rname_idx != 0 && cur_cl.rname_idx == ncl.rname_idx)
                                            ? (turn_deg * 0.5)
                                            : (turn_deg * 3.0 + 40.0);
                const double ndist = d_so_far + static_cast<double>(ncl.length_m) + turn_pen;
                auto it = best_dist.find(next_st);
                if (it == best_dist.end() || ndist < it->second) {
                    best_dist[next_st] = ndist;
                    parent[next_st] = cur_st;
                    pq.push({ndist, next_st});
                }
            }
        }

        if (found_end_st == UINT32_MAX) continue;

        std::vector<uint32_t> path_states;
        for (uint32_t s = found_end_st; s != UINT32_MAX; s = parent[s]) {
            path_states.push_back(s);
        }
        std::reverse(path_states.begin(), path_states.end());

        SectionSpeedCorridor corr{};
        corr.speed_limit_kmh = start_cam.speed_limit_kmh;
        corr.min_x = INT32_MAX;
        corr.min_y = INT32_MAX;
        corr.max_x = INT32_MIN;
        corr.max_y = INT32_MIN;
        double real_len = 0.0;

        // Req #24 Fix: Trim first & last link polylines strictly to Start Gate (start_cam) and End Gate (end_cam)
        // so the colored section-speed corridor aligns to the exact start/end poles!
        auto projectAndSlice = [](const std::vector<Twd97Coord>& poly, double px, double py, bool trim_head) -> std::vector<Twd97Coord> {
            if (poly.size() < 2) return poly;
            double best_d2 = 1e30;
            size_t best_seg = 0;
            double best_t = 0.0;
            Twd97Coord best_pt = poly.front();
            for (size_t si = 0; si + 1 < poly.size(); ++si) {
                const double ax = poly[si].x, ay = poly[si].y;
                const double bx = poly[si + 1].x, by = poly[si + 1].y;
                const double vx = bx - ax, vy = by - ay;
                const double l2 = vx * vx + vy * vy;
                const double t = (l2 > 1e-6) ? std::clamp(((px - ax) * vx + (py - ay) * vy) / l2, 0.0, 1.0) : 0.0;
                const double qx = ax + vx * t, qy = ay + vy * t;
                const double d2 = (px - qx) * (px - qx) + (py - qy) * (py - qy);
                if (d2 < best_d2) {
                    best_d2 = d2;
                    best_seg = si;
                    best_t = t;
                    best_pt = {qx, qy};
                }
            }
            std::vector<Twd97Coord> out;
            if (trim_head) {
                out.push_back(best_pt);
                for (size_t si = best_seg + 1; si < poly.size(); ++si) out.push_back(poly[si]);
            } else {
                for (size_t si = 0; si <= best_seg; ++si) out.push_back(poly[si]);
                if (best_t > 1e-4 || out.size() < 2) out.push_back(best_pt);
            }
            return out.size() >= 2 ? out : poly;
        };

        const auto end_it = end_gate_by_state.find(found_end_st);
        const NetCameraRecord* end_cam_ptr = (end_it != end_gate_by_state.end()) ? &net_cameras_[end_it->second] : nullptr;

        for (size_t k = 0; k < path_states.size(); ++k) {
            const uint32_t gl = path_states[k] >> 1;
            const bool se = ((path_states[k] & 1u) == 0);
            auto poly = linkPolyline(gl);
            if (!se) std::reverse(poly.begin(), poly.end());
            if (k == 0) {
                poly = projectAndSlice(poly, static_cast<double>(start_cam.x), static_cast<double>(start_cam.y), true);
            }
            if (k + 1 == path_states.size() && end_cam_ptr != nullptr) {
                poly = projectAndSlice(poly, static_cast<double>(end_cam_ptr->x), static_cast<double>(end_cam_ptr->y), false);
            }
            for (size_t pi = (corr.polyline.empty() ? 0 : 1); pi < poly.size(); ++pi) {
                const auto& pt = poly[pi];
                if (!corr.polyline.empty()) {
                    real_len += std::hypot(pt.x - corr.polyline.back().x, pt.y - corr.polyline.back().y);
                }
                corr.polyline.push_back(pt);
                const int32_t ix = static_cast<int32_t>(std::floor(pt.x));
                const int32_t iy = static_cast<int32_t>(std::floor(pt.y));
                if (ix < corr.min_x) corr.min_x = ix;
                if (ix > corr.max_x) corr.max_x = ix;
                if (iy < corr.min_y) corr.min_y = iy;
                if (iy > corr.max_y) corr.max_y = iy;
            }
        }
        if (corr.polyline.size() >= 2) {
            const uint16_t clamped_len = static_cast<uint16_t>(std::clamp(real_len, 50.0, 65000.0));
            corr.start_camera_id = start_cam.camera_id;
            corr.length_m = clamped_len;
            start_cam.zone_length_m = clamped_len;
            if (end_cam_ptr != nullptr) {
                start_cam.end_camera_id = end_cam_ptr->camera_id;
            }
            section_corridors_.push_back(std::move(corr));
        }
    }
}

void RoadNetwork::loadRoadMileages(const std::filesystem::path& path) {
    road_mileages_.clear();
    MappedFile mf;
    if (!mf.open(path) || mf.size() < 32) return;
    const uint8_t* p = mf.data();
    uint32_t cnt = 0, off = 0;
    std::memcpy(&cnt, p + 0x18, 4);
    std::memcpy(&off, p + 0x1C, 4);
    if (cnt == 0 || off < 32 || static_cast<uint64_t>(off) + static_cast<uint64_t>(cnt) * 16ull > mf.size()) {
        return;
    }

    road_mileages_.reserve(cnt / 2 + 16);
    for (uint32_t i = 0; i < cnt; ++i) {
        const uint8_t* rec = p + off + static_cast<size_t>(i) * 16u;
        uint32_t mesh_id = 0, local_lid = 0, km_packed = 0;
        float offset_m = 0.0f;
        std::memcpy(&mesh_id, rec + 0, 4);
        std::memcpy(&local_lid, rec + 4, 4);
        std::memcpy(&offset_m, rec + 8, 4);
        std::memcpy(&km_packed, rec + 12, 4);
        const uint32_t km_mark = km_packed >> 16;
        // Filter sentinel records (e.g. 3000) & invalid link bounds
        if (km_mark >= 1000u || mesh_id >= meshes_.size() || local_lid >= meshes_[mesh_id].link_count) {
            continue;
        }
        const uint32_t gl = meshes_[mesh_id].global_link_base + local_lid;
        road_mileages_[gl].push_back({offset_m, static_cast<uint16_t>(km_mark)});
    }
    for (auto& [gl, vec] : road_mileages_) {
        std::sort(vec.begin(), vec.end(), [](const RoadMileageMark& a, const RoadMileageMark& b) {
            return a.offset_from_u_m < b.offset_from_u_m;
        });
    }
}

std::optional<NetCameraRecord> RoadNetwork::findNetCameraById(int32_t camera_id) const noexcept {
    if (!loaded_ || camera_id <= 0) return std::nullopt;
    const size_t idx = static_cast<size_t>(camera_id - 1);
    if (idx < net_cameras_.size() && net_cameras_[idx].camera_id == camera_id) {
        return net_cameras_[idx];
    }
    for (const auto& cam : net_cameras_) {
        if (cam.camera_id == camera_id) return cam;
    }
    return std::nullopt;
}

double RoadNetwork::lookupMileageKm(uint32_t global_link_id, double fraction_along_link) const noexcept {
    if (!loaded_ || road_mileages_.empty() || global_link_id >= links_.size()) return -1.0;
    const auto& cur_cl = links_[global_link_id];
    const double cur_off_m = std::clamp(fraction_along_link, 0.0, 1.0) * static_cast<double>(cur_cl.length_m);

    // 1. Direct exact/interpolated lookup on current link
    if (auto it = road_mileages_.find(global_link_id); it != road_mileages_.end() && !it->second.empty()) {
        const auto& marks = it->second;
        if (marks.size() >= 2) {
            size_t idx = 0;
            while (idx + 2 < marks.size() && cur_off_m > marks[idx + 1].offset_from_u_m) {
                ++idx;
            }
            const double d_span = static_cast<double>(marks[idx + 1].offset_from_u_m - marks[idx].offset_from_u_m);
            if (std::abs(d_span) > 1.0) {
                const double t = (cur_off_m - marks[idx].offset_from_u_m) / d_span;
                const double km = static_cast<double>(marks[idx].km_mark) +
                                  t * static_cast<double>(static_cast<int32_t>(marks[idx + 1].km_mark) -
                                                          static_cast<int32_t>(marks[idx].km_mark));
                if (km >= 0.0 && km < 1000.0) return km;
            }
        }
        // Single post on current link: look 1..4 hops SE and ES to establish mileage direction (+/-)
        const auto& m0 = marks[0];
        auto probeNeighborDir = [&](bool fwd_se) -> std::optional<double> {
            uint32_t g = global_link_id;
            bool se = fwd_se;
            double acc = fwd_se ? (static_cast<double>(links_[g].length_m) - m0.offset_from_u_m)
                                : static_cast<double>(m0.offset_from_u_m);
            std::unordered_set<uint32_t> vis;
            for (int hop = 0; hop < 5 && acc <= 4000.0; ++hop) {
                vis.insert(g);
                const auto& l = links_[g];
                const uint32_t head = se ? l.v_node : l.u_node;
                const uint32_t tail = se ? l.u_node : l.v_node;
                const double brg = GeoProjection::planarBearingDeg(nodes_[tail].x, nodes_[tail].y,
                                                                   nodes_[head].x, nodes_[head].y);
                const auto& nd = nodes_[head];
                uint32_t next_g = UINT32_MAX;
                bool next_se = true;
                double best_d = 50.0;
                for (uint32_t ei = nd.adj_begin; ei < nd.adj_end; ++ei) {
                    const auto& ed = adj_edges_[ei];
                    if (ed.global_link_id == g || vis.count(ed.global_link_id) > 0) continue;
                    const auto& ncl = links_[ed.global_link_id];
                    if (ncl.isRamp() || ncl.frc != cur_cl.frc) continue;
                    const double nbrg = GeoProjection::planarBearingDeg(
                        nd.x, nd.y, nodes_[ed.to_node].x, nodes_[ed.to_node].y);
                    const double ad = angleDiffDeg(brg, nbrg);
                    if (ad < best_d) {
                        best_d = ad;
                        next_g = ed.global_link_id;
                        next_se = ed.forward_se;
                    }
                }
                if (next_g == UINT32_MAX) break;
                const auto& nl = links_[next_g];
                if (auto nit = road_mileages_.find(next_g); nit != road_mileages_.end() && !nit->second.empty()) {
                    const auto& nm = next_se ? nit->second.front() : nit->second.back();
                    const double delta_d = acc + (next_se ? nm.offset_from_u_m
                                                          : (static_cast<double>(nl.length_m) - nm.offset_from_u_m));
                    const int32_t dkm = static_cast<int32_t>(nm.km_mark) - static_cast<int32_t>(m0.km_mark);
                    if (dkm != 0 && delta_d > 50.0) {
                        const double slope = static_cast<double>(dkm) / delta_d; // km per meter
                        const double signed_slope = fwd_se ? slope : -slope;
                        return std::max(0.0, static_cast<double>(m0.km_mark) +
                                             (cur_off_m - m0.offset_from_u_m) * signed_slope);
                    }
                }
                acc += static_cast<double>(nl.length_m);
                g = next_g;
                se = next_se;
            }
            return std::nullopt;
        };
        if (auto k = probeNeighborDir(true)) return *k;
        if (auto k = probeNeighborDir(false)) return *k;
        return static_cast<double>(m0.km_mark);
    }

    // 2. Bounded corridor search (only on numbered trunk roads frc <= 2 & !isRamp) between 1km posts
    if (cur_cl.frc > 2 || cur_cl.isRamp()) return -1.0;

    auto findNearestPostAlong = [&](bool fwd_se) -> std::optional<std::pair<double, uint16_t>> {
        uint32_t g = global_link_id;
        bool se = fwd_se;
        double acc = fwd_se ? (static_cast<double>(links_[g].length_m) - cur_off_m) : cur_off_m;
        std::unordered_set<uint32_t> vis;
        for (int hop = 0; hop < 6 && acc <= 2500.0; ++hop) {
            vis.insert(g);
            const auto& l = links_[g];
            const uint32_t head = se ? l.v_node : l.u_node;
            const uint32_t tail = se ? l.u_node : l.v_node;
            const double brg = GeoProjection::planarBearingDeg(nodes_[tail].x, nodes_[tail].y,
                                                               nodes_[head].x, nodes_[head].y);
            const auto& nd = nodes_[head];
            uint32_t next_g = UINT32_MAX;
            bool next_se = true;
            double best_d = 50.0;
            for (uint32_t ei = nd.adj_begin; ei < nd.adj_end; ++ei) {
                const auto& ed = adj_edges_[ei];
                if (ed.global_link_id == g || vis.count(ed.global_link_id) > 0) continue;
                const auto& ncl = links_[ed.global_link_id];
                if (ncl.isRamp() || ncl.frc > 2) continue;
                const double nbrg = GeoProjection::planarBearingDeg(
                    nd.x, nd.y, nodes_[ed.to_node].x, nodes_[ed.to_node].y);
                const double ad = angleDiffDeg(brg, nbrg);
                if (ad < best_d) {
                    best_d = ad;
                    next_g = ed.global_link_id;
                    next_se = ed.forward_se;
                }
            }
            if (next_g == UINT32_MAX) break;
            const auto& nl = links_[next_g];
            if (auto nit = road_mileages_.find(next_g); nit != road_mileages_.end() && !nit->second.empty()) {
                const auto& nm = next_se ? nit->second.front() : nit->second.back();
                const double d_post = acc + (next_se ? nm.offset_from_u_m
                                                     : (static_cast<double>(nl.length_m) - nm.offset_from_u_m));
                return std::make_pair(d_post, nm.km_mark);
            }
            acc += static_cast<double>(nl.length_m);
            g = next_g;
            se = next_se;
        }
        return std::nullopt;
    };

    const auto fwd_post = findNearestPostAlong(true);
    const auto bwd_post = findNearestPostAlong(false);
    if (fwd_post.has_value() && bwd_post.has_value()) {
        const double total_d = bwd_post->first + fwd_post->first;
        if (total_d > 10.0 && std::abs(static_cast<int32_t>(fwd_post->second) -
                                       static_cast<int32_t>(bwd_post->second)) <= 5) {
            const double t = bwd_post->first / total_d;
            return std::max(0.0, static_cast<double>(bwd_post->second) +
                                 t * static_cast<double>(static_cast<int32_t>(fwd_post->second) -
                                                         static_cast<int32_t>(bwd_post->second)));
        }
    }
    return -1.0;
}

void RoadNetwork::deriveRouteNumberAndDirection(
    uint32_t global_link_id,
    double travel_heading_deg,
    std::string& out_route_number,
    std::string& out_direction) const {
    out_route_number.clear();
    out_direction.clear();
    if (!loaded_ || global_link_id >= links_.size()) return;

    auto extractNumberedRoute = [](const std::string& raw, int& out_num) -> std::string {
        if (raw.empty()) return {};
        // Normalize "臺" (\xE8\x87\xBA) -> "台" (\xE5\x8F\xB0)
        std::string s = raw;
        const std::string tai_trad = "\xE8\x87\xBA";
        const std::string tai_simp = "\xE5\x8F\xB0";
        for (size_t pos = 0; (pos = s.find(tai_trad, pos)) != std::string::npos;) {
            s.replace(pos, tai_trad.size(), tai_simp);
            pos += tai_simp.size();
        }

        auto isBranchSuffix = [&](size_t p, size_t& slen) -> bool {
            static constexpr const char* kBranches[] = {
                "\xE7\x94\xB2", "\xE4\xB9\x99", "\xE4\xB8\x99", "\xE4\xB8\x81" // 甲乙丙丁
            };
            for (const char* b : kBranches) {
                const size_t bl = std::strlen(b);
                if (s.compare(p, bl, b) == 0) { slen = bl; return true; }
            }
            slen = 0;
            return false;
        };

        auto matchPrefix = [&](const char* prefix, const char* default_tail, bool is_fwy) -> std::string {
            const size_t plen = std::strlen(prefix);
            const size_t pos = s.find(prefix);
            if (pos == std::string::npos) return {};
            size_t dpos = pos + plen;
            size_t dlen = 0;
            while (dpos + dlen < s.size() && s[dpos + dlen] >= '0' && s[dpos + dlen] <= '9') {
                ++dlen;
            }
            if (dlen == 0) return {};
            out_num = std::atoi(s.substr(dpos, dlen).c_str());
            size_t tail_pos = dpos + dlen;
            size_t blen = 0;
            std::string badge = std::string(prefix) + s.substr(dpos, dlen);
            if (tail_pos < s.size() && isBranchSuffix(tail_pos, blen)) {
                badge += s.substr(tail_pos, blen);
                if (!is_fwy) badge += "\xE7\xB7\x9A"; // 線
            } else {
                const char* hao = "\xE8\x99\x9F";  // 號
                const char* xian = "\xE7\xB7\x9A"; // 線
                if (is_fwy || s.compare(tail_pos, std::strlen(hao), hao) == 0) {
                    badge += hao;
                } else if (s.compare(tail_pos, std::strlen(xian), xian) == 0) {
                    badge += xian;
                } else {
                    badge += default_tail;
                }
            }
            return badge;
        };

        if (auto r = matchPrefix("\xE5\x9C\x8B\xE9\x81\x93", "\xE8\x99\x9F", true); !r.empty()) return r;  // 國道
        if (auto r = matchPrefix("\xE5\x8F\xB0", "\xE7\xB7\x9A", false); !r.empty()) return r;             // 台
        if (auto r = matchPrefix("\xE5\xB8\x82\xE9\x81\x93", "\xE7\xB7\x9A", false); !r.empty()) return r; // 市道
        if (auto r = matchPrefix("\xE7\xB8\xA3\xE9\x81\x93", "\xE7\xB7\x9A", false); !r.empty()) return r; // 縣道

        struct NamedHwy { const char* substr; const char* code; int num; };
        static constexpr NamedHwy kNamedHwys[] = {
            {"\xE4\xB8\xAD\xE5\xB1\xB1\xE9\xAB\x98\xE9\x80\x9F\xE5\x85\xAC\xE8\xB7\xAF", "\xE5\x9C\x8B\xE9\x81\x93" "1\xE8\x99\x9F", 1}, // 中山高速公路
            {"\xE6\xB1\x90\xE6\xAD\xA2\xE4\xBA\x94\xE8\x82\xA1\xE9\xAB\x98\xE6\x9E\xB6", "\xE5\x9C\x8B\xE9\x81\x93" "1\xE8\x99\x9F", 1}, // 汐止五股高架
            {"\xE4\xBA\x94\xE8\x82\xA1\xE6\xA5\x8A\xE6\xA2\x85\xE9\xAB\x98\xE6\x9E\xB6", "\xE5\x9C\x8B\xE9\x81\x93" "1\xE8\x99\x9F", 1}, // 五股楊梅高架
            {"\xE7\xA6\x8F\xE7\x88\xBE\xE6\x91\xA9\xE6\xB2\x99\xE9\xAB\x98\xE9\x80\x9F", "\xE5\x9C\x8B\xE9\x81\x93" "3\xE8\x99\x9F", 3}, // 福爾摩沙高速
            {"\xE8\x94\xA3\xE6\xB8\xAD\xE6\xB0\xB4\xE9\xAB\x98\xE9\x80\x9F", "\xE5\x9C\x8B\xE9\x81\x93" "5\xE8\x99\x9F", 5},             // 蔣渭水高速
            {"\xE6\xB0\xB4\xE6\xB2\x99\xE9\x80\xA3\xE9\xAB\x98\xE9\x80\x9F", "\xE5\x9C\x8B\xE9\x81\x93" "6\xE8\x99\x9F", 6},             // 水沙連高速
            {"\xE8\xA5\xBF\xE9\x83\xA8\xE6\xBF\xB1\xE6\xB5\xB7\xE5\xBF\xAB\xE9\x80\x9F", "\xE5\x8F\xB0" "61\xE7\xB7\x9A", 61},            // 西部濱海快速
            {"\xE8\x90\xAC\xE9\x87\x8C\xE7\x91\x9E\xE6\xBF\xB1", "\xE5\x8F\xB0" "62\xE7\xB7\x9A", 62},                                    // 萬里瑞濱
            {"\xE5\x85\xAB\xE9\x87\x8C\xE6\x96\xB0\xE5\xBA\x97", "\xE5\x8F\xB0" "64\xE7\xB7\x9A", 64},                                    // 八里新店
            {"\xE4\xBA\x94\xE8\x82\xA1\xE5\x9C\x9F\xE5\x9F\x8E", "\xE5\x8F\xB0" "65\xE7\xB7\x9A", 65},                                    // 五股土城
            {"\xE8\xA7\x80\xE9\x9F\xB3\xE5\xA4\xA7\xE6\xBA\xAA", "\xE5\x8F\xB0" "66\xE7\xB7\x9A", 66},                                    // 觀音大溪
            {"\xE5\x8D\x97\xE5\xAF\xAE\xE7\xAB\xB9\xE6\x9D\xB1", "\xE5\x8F\xB0" "68\xE7\xB7\x9A", 68},                                    // 南寮竹東
            {"\xE5\xBE\x8C\xE9\xBE\x8D\xE6\xB1\xB6\xE6\xB0\xB4", "\xE5\x8F\xB0" "72\xE7\xB7\x9A", 72},                                    // 後龍汶水
            {"\xE5\xBF\xAB\xE5\xAE\x98\xE9\x9C\xA7\xE5\xB3\xB0", "\xE5\x8F\xB0" "74\xE7\xB7\x9A", 74},                                    // 快官霧峰
            {"\xE5\xBD\xB0\xE6\xBF\xB1\xE5\x8F\xB0\xE4\xB8\xAD", "\xE5\x8F\xB0" "74\xE7\xB7\x9A", 74},                                    // 彰濱台中
            {"\xE8\x8A\xB3\xE8\x8B\x91\xE8\x8D\x89\xE5\xB1\xAF", "\xE5\x8F\xB0" "76\xE7\xB7\x9A", 76},                                    // 芳苑草屯
            {"\xE5\x8F\xB0\xE8\xA5\xBF\xE5\x8F\xA4\xE5\x9D\x91", "\xE5\x8F\xB0" "78\xE7\xB7\x9A", 78},                                    // 台西古坑
            {"\xE6\x9D\xB1\xE7\x9F\xB3\xE5\x98\x89\xE7\xBE\xA9", "\xE5\x8F\xB0" "82\xE7\xB7\x9A", 82},                                    // 東石嘉義
            {"\xE5\x8C\x97\xE9\x96\x80\xE7\x8E\x89\xE4\xBA\x95", "\xE5\x8F\xB0" "84\xE7\xB7\x9A", 84},                                    // 北門玉井
            {"\xE5\x8F\xB0\xE5\x8D\x97\xE9\x97\x9C\xE5\xBB\x9F", "\xE5\x8F\xB0" "86\xE7\xB7\x9A", 86},                                    // 台南關廟
            {"\xE9\xAB\x98\xE9\x9B\x84\xE6\xBD\xAE\xE5\xB7\x9E", "\xE5\x8F\xB0" "88\xE7\xB7\x9A", 88}                                     // 高雄潮州
        };
        for (const auto& nh : kNamedHwys) {
            if (s.find(nh.substr) != std::string::npos) {
                out_num = nh.num;
                return nh.code;
            }
        }
        return {};
    };

    int route_num = -1;
    std::string found = extractNumberedRoute(roadName(links_[global_link_id].rname_idx), route_num);
    // v1.0.22: Fallback to network.dbz -> net.rno / net.rnonameidx / net.rnoname for ALL 1.5M links!
    if (found.empty()) {
        std::string rno_badge = linkRouteNumberBadge(global_link_id);
        if (!rno_badge.empty()) {
            found = extractNumberedRoute(rno_badge, route_num);
            if (found.empty()) {
                found = std::move(rno_badge);
            }
        }
    }

    // If driving on a highway tunnel/bridge link (e.g. 雪山隧道 on National 5), walk up to 4 mainline hops
    const auto& cur_cl = links_[global_link_id];
    if (found.empty() && cur_cl.frc <= 1 && !cur_cl.isRamp()) {
        std::queue<std::pair<uint32_t, int>> q;
        std::unordered_set<uint32_t> vis;
        q.push({global_link_id, 0});
        vis.insert(global_link_id);
        while (!q.empty() && found.empty()) {
            const auto [gl, depth] = q.front();
            q.pop();
            if (depth >= 4) continue;
            const auto& cl = links_[gl];
            const uint32_t ends[2] = {cl.u_node, cl.v_node};
            for (uint32_t nd_id : ends) {
                if (nd_id >= nodes_.size()) continue;
                const auto& nd = nodes_[nd_id];
                for (uint32_t ei = nd.adj_begin; ei < nd.adj_end; ++ei) {
                    const uint32_t ngl = adj_edges_[ei].global_link_id;
                    if (!vis.insert(ngl).second) continue;
                    const auto& ncl = links_[ngl];
                    if (ncl.frc > 1 || ncl.isRamp()) continue;
                    std::string cand = extractNumberedRoute(roadName(ncl.rname_idx), route_num);
                    if (!cand.empty()) {
                        found = std::move(cand);
                        break;
                    }
                    q.push({ngl, depth + 1});
                }
                if (!found.empty()) break;
            }
        }
    }

    if (found.empty()) return;
    out_route_number = std::move(found);

    // Taiwan MOTC numbering rule: odd routes run North-South, even routes run East-West
    double hdg = std::fmod(travel_heading_deg, 360.0);
    if (hdg < 0.0) hdg += 360.0;
    if (route_num >= 0 && (route_num % 2) == 1) {
        out_direction = (hdg < 90.0 || hdg >= 270.0) ? "\xE5\x8C\x97\xE4\xB8\x8A" : "\xE5\x8D\x97\xE4\xB8\x8B"; // 北上 / 南下
    } else {
        out_direction = (hdg < 180.0) ? "\xE6\x9D\xB1\xE5\x90\x91" : "\xE8\xA5\xBF\xE5\x90\x91"; // 東向 / 西向
    }
}

bool RoadNetwork::loadLaneCon(const std::filesystem::path& path, uint32_t total_links) {
    lc_bitset_.clear();
    lc_midx_.clear();
    lc_rec_cnt_ = 0;
    lc_rec_base_ = 0;
    lc_data_base_ = 0;
    lanecon_vfs_.close();

    if (!lanecon_vfs_.openRawStream(path)) {
        return false;
    }

    uint32_t hdr[6]{};
    if (!lanecon_vfs_.readBytes(0, hdr, sizeof(hdr))) {
        lanecon_vfs_.close();
        return false;
    }
    const uint32_t ver = hdr[0];
    const uint32_t mcnt = hdr[1];
    const uint32_t bit_bytes = hdr[2];
    const uint32_t rec_cnt = hdr[3];
    const uint32_t expected_bit_bytes = (total_links + 7u) >> 3;
    if (ver < 100 || mcnt == 0 || mcnt != meshes_.size() || bit_bytes != expected_bit_bytes || rec_cnt == 0) {
        lanecon_vfs_.close();
        return false;
    }

    const uint64_t midx_off = (24ull + static_cast<uint64_t>(bit_bytes) + 3ull) & ~3ull;
    const uint64_t rec_base = midx_off + static_cast<uint64_t>(mcnt + 1u) * 4ull;
    const uint64_t data_base = rec_base + static_cast<uint64_t>(rec_cnt) * 6ull;
    if (data_base > lanecon_vfs_.uncompressedSize()) {
        lanecon_vfs_.close();
        return false;
    }

    std::vector<uint8_t> bits(bit_bytes);
    if (!lanecon_vfs_.readBytes(24, bits.data(), bits.size())) {
        lanecon_vfs_.close();
        return false;
    }
    std::vector<uint32_t> midx(static_cast<size_t>(mcnt) + 1u);
    if (!lanecon_vfs_.readBytes(midx_off, midx.data(), midx.size() * 4u)) {
        lanecon_vfs_.close();
        return false;
    }
    if (midx.back() > rec_cnt) {
        lanecon_vfs_.close();
        return false;
    }

    lc_bitset_ = std::move(bits);
    lc_midx_ = std::move(midx);
    lc_rec_cnt_ = rec_cnt;
    lc_rec_base_ = rec_base;
    lc_data_base_ = data_base;
    return true;
}

LaneGuidanceResult RoadNetwork::queryLaneGuidance(uint32_t in_global_link,
                                                  const uint32_t* next_global_links,
                                                  size_t next_count,
                                                  int8_t in_forward_se_hint) const {
    LaneGuidanceResult out{};
    if (!lanecon_vfs_.isOpen() || next_global_links == nullptr || next_count == 0 ||
        in_global_link >= links_.size()) {
        return out;
    }
    const uint32_t bit_byte = in_global_link >> 3;
    if (bit_byte >= lc_bitset_.size() || (lc_bitset_[bit_byte] & (1u << (in_global_link & 7u))) == 0) {
        return out;
    }

    const auto& cl = links_[in_global_link];
    const uint16_t mesh_id = cl.mesh_id;
    const uint16_t target_lid = cl.local_link_id;
    if (static_cast<size_t>(mesh_id) + 1u >= lc_midx_.size()) {
        return out;
    }

    // Bug #92 Fix: Determine exact exit_node of our travel direction so opposite-direction entries
    // on two-way links NEVER inflate lane_count or pollute per-lane arrow bitmasks!
    uint32_t exit_node = UINT32_MAX;
    if (in_forward_se_hint == 1) {
        exit_node = cl.v_node;
    } else if (in_forward_se_hint == 0) {
        exit_node = cl.u_node;
    } else if (next_global_links[0] < links_.size()) {
        const auto& n0 = links_[next_global_links[0]];
        if (n0.u_node == cl.v_node || n0.v_node == cl.v_node) {
            exit_node = cl.v_node;
        } else if (n0.u_node == cl.u_node || n0.v_node == cl.u_node) {
            exit_node = cl.u_node;
        }
    }

    uint32_t lo = lc_midx_[mesh_id];
    uint32_t hi = lc_midx_[static_cast<size_t>(mesh_id) + 1u];
    if (lo >= hi || hi > lc_rec_cnt_) {
        return out;
    }

    bool found = false;
    uint32_t byte_off = 0;
    uint8_t entry_cnt = 0;
    while (lo < hi) {
        const uint32_t mid = lo + ((hi - lo) >> 1);
        uint8_t rec6[6]{};
        if (!lanecon_vfs_.readBytes(lc_rec_base_ + static_cast<uint64_t>(mid) * 6ull, rec6, sizeof(rec6))) {
            return out;
        }
        uint16_t lid = 0;
        std::memcpy(&lid, rec6, 2);
        if (lid == target_lid) {
            uint32_t packed = 0;
            std::memcpy(&packed, rec6 + 2, 4);
            byte_off = packed >> 4;
            entry_cnt = static_cast<uint8_t>(packed & 0x0Fu);
            found = true;
            break;
        }
        if (lid < target_lid) {
            lo = mid + 1u;
        } else {
            hi = mid;
        }
    }
    if (!found || entry_cnt == 0) {
        return out;
    }

    uint64_t ptr = lc_data_base_ + static_cast<uint64_t>(byte_off);
    uint8_t max_lanes = 0;
    size_t best_match_len = 0;
    uint8_t best_mask = 0;
    std::array<uint16_t, 8> lane_arrows{};
    std::array<uint8_t, 8> lane_entry_cnt{};
    std::array<bool, 8> lane_has_non_straight{};
    std::array<bool, 8> lane_shares_straight_with_left{};

    for (uint8_t ei = 0; ei < entry_cnt; ++ei) {
        uint8_t hdr4[4]{};
        if (!lanecon_vfs_.readBytes(ptr, hdr4, 4)) break;
        const uint8_t elen = hdr4[0];
        if (elen < 4u || elen > 96u) break;

        const uint8_t n_m = hdr4[1] >> 4;
        const uint8_t start_lane = hdr4[1] & 0x0Fu;
        const uint8_t n_p = hdr4[2] & 0x0Fu;
        if (elen != 4u + n_m + n_p * 4u) break;

        uint8_t body[96]{};
        if (elen > 4u && !lanecon_vfs_.readBytes(ptr + 4ull, body, elen - 4u)) {
            break;
        }
        ptr += static_cast<uint64_t>(elen);

        if (n_m == 0 || start_lane + n_m > 8u) continue;

        // Filter strictly to entries exiting our travel direction's exit_node
        if (exit_node != UINT32_MAX && n_p > 0) {
            uint16_t p0_lid = 0, p0_mid = 0;
            std::memcpy(&p0_lid, body + n_m, 2);
            std::memcpy(&p0_mid, body + n_m + 2u, 2);
            if (p0_mid < meshes_.size() && p0_lid < meshes_[p0_mid].link_count) {
                const uint32_t p0_gl = meshes_[p0_mid].global_link_base + p0_lid;
                const auto& ncl = links_[p0_gl];
                if (ncl.u_node != exit_node && ncl.v_node != exit_node) {
                    continue; // Opposite-direction entry on a two-way link
                }
            }
        }

        max_lanes = std::max<uint8_t>(max_lanes, static_cast<uint8_t>(start_lane + n_m));

        // Bug #92 Fix: Decode authentic per-lane arrow bitmasks directly from LaneCon.dbz body[0..n_m-1]!
        // Bit layout empirically verified across Taiwan MAP/NET/LaneCon.dbz:
        //   0x08=Left (maps to 0x20), 0x10=Straight (maps to 0x02), 0x20=Right (maps to 0x08), 0x40=UTurn (maps to 0x80).
        for (uint8_t i = 0; i < n_m; ++i) {
            const uint8_t lane_idx = static_cast<uint8_t>(start_lane + i);
            const uint8_t mb = body[i];
            uint16_t arrow = 0;
            if (mb & 0x08u) arrow |= 0x20u; // Left
            if (mb & 0x10u) arrow |= 0x02u; // Straight
            if (mb & 0x20u) arrow |= 0x08u; // Right
            if (mb & 0x40u) arrow |= 0x80u; // U-Turn
            lane_arrows[lane_idx] |= arrow;
            ++lane_entry_cnt[lane_idx];
            if ((mb & 0x68u) != 0u) {
                lane_has_non_straight[lane_idx] = true;
            }
            if (i >= 1u && (mb & 0x78u) == 0x10u) {
                lane_shares_straight_with_left[lane_idx] = true;
            }
        }

        size_t match_len = 0;
        const size_t lim = std::min<size_t>(n_p, next_count);
        for (size_t k = 0; k < lim; ++k) {
            uint16_t pid_lid = 0, pid_mid = 0;
            std::memcpy(&pid_lid, body + n_m + k * 4u, 2);
            std::memcpy(&pid_mid, body + n_m + k * 4u + 2u, 2);
            if (pid_mid >= meshes_.size() || pid_lid >= meshes_[pid_mid].link_count) {
                break;
            }
            const uint32_t pgl = meshes_[pid_mid].global_link_base + pid_lid;
            if (pgl != next_global_links[k]) {
                break;
            }
            ++match_len;
        }

        if (match_len > 0) {
            const uint8_t sub_mask = static_cast<uint8_t>(((1u << n_m) - 1u) << start_lane);
            if (match_len > best_match_len) {
                best_match_len = match_len;
                best_mask = sub_mask;
            } else if (match_len == best_match_len) {
                best_mask |= sub_mask;
            }
        }
    }

    if (max_lanes < 2u || best_match_len == 0 || best_mask == 0u) {
        return out;
    }
    const uint8_t full_mask = static_cast<uint8_t>((1u << max_lanes) - 1u);
    out.lane_count = max_lanes;
    out.recommended_mask = best_mask & full_mask;
    for (uint8_t idx = 0; idx < max_lanes; ++idx) {
        out.lane_arrows[idx] = lane_arrows[idx] ? lane_arrows[idx] : 0x02u;
    }
    if (max_lanes >= 3u) {
        const uint8_t last = static_cast<uint8_t>(max_lanes - 1u);
        out.rightmost_lane_only_same_through =
            (lane_entry_cnt[last] == 1u) &&
            !lane_has_non_straight[last] &&
            lane_shares_straight_with_left[last];
    }
    return out;
}

std::string RoadNetwork::roadName(uint32_t rname_idx) const {
    if (!loaded_ || rname_idx == 0) return {};
    return net_vfs_.readNameTableEntry("net.rname", rname_idx, false);
}

std::vector<Twd97Coord> RoadNetwork::linkPolyline(uint32_t global_link_id) const {
    std::vector<Twd97Coord> pts;
    if (!loaded_ || global_link_id >= links_.size()) return pts;
    const auto& cl = links_[global_link_id];
    const auto& m = meshes_[cl.mesh_id];

    const uint64_t base = static_cast<uint64_t>(net_r_vfs_offset_) + m.geom_offset + cl.geom_offset;
    uint16_t vcnt = 0;
    if (!net_vfs_.readBytes(base, &vcnt, 2) || vcnt == 0 || vcnt > 4096) {
        pts.push_back({static_cast<double>(nodes_[cl.u_node].x), static_cast<double>(nodes_[cl.u_node].y)});
        pts.push_back({static_cast<double>(nodes_[cl.v_node].x), static_cast<double>(nodes_[cl.v_node].y)});
        return pts;
    }

    pts.reserve(vcnt);
    if (cl.isGeom3D()) {
        std::vector<float> buf(static_cast<size_t>(vcnt) * 3);
        if (net_vfs_.readBytes(base + 2, buf.data(), buf.size() * sizeof(float))) {
            for (uint16_t i = 0; i < vcnt; ++i) {
                pts.push_back({m.min_x + static_cast<double>(buf[i * 3]),
                               m.min_y + static_cast<double>(buf[i * 3 + 1])});
            }
        }
    } else {
        std::vector<int16_t> buf(static_cast<size_t>(vcnt) * 2);
        if (net_vfs_.readBytes(base + 2, buf.data(), buf.size() * sizeof(int16_t))) {
            for (uint16_t i = 0; i < vcnt; ++i) {
                pts.push_back({static_cast<double>(m.min_x + buf[i * 2]),
                               static_cast<double>(m.min_y + buf[i * 2 + 1])});
            }
        }
    }
    if (pts.size() < 2) {
        pts.clear();
        pts.push_back({static_cast<double>(nodes_[cl.u_node].x), static_cast<double>(nodes_[cl.u_node].y)});
        pts.push_back({static_cast<double>(nodes_[cl.v_node].x), static_cast<double>(nodes_[cl.v_node].y)});
    }
    return pts;
}

bool RoadNetwork::hasHookTurn(uint16_t mesh_id, uint16_t local_link_id, bool forward_se) const noexcept {
    const uint32_t dir_bit = forward_se ? 0u : 0x80000000u;
    const uint32_t key = dir_bit | (static_cast<uint32_t>(mesh_id) << 16) | local_link_id;
    return hook_turn_keys_.find(key) != hook_turn_keys_.end();
}

std::string RoadNetwork::findJunctionImage(
    uint32_t in_global_link, bool /*in_forward_se*/,
    uint32_t out_global_link, bool /*out_forward_se*/) const {
    if (!loaded_ || in_global_link >= links_.size() || out_global_link >= links_.size()) return {};
    const auto& il = links_[in_global_link];
    const auto& ol = links_[out_global_link];
    const uint32_t p_in = (static_cast<uint32_t>(il.mesh_id) << 16) | il.local_link_id;
    const uint32_t p_out = (static_cast<uint32_t>(ol.mesh_id) << 16) | ol.local_link_id;
    const uint64_t key = (static_cast<uint64_t>(p_in) << 32) | p_out;
    auto it = junction_images_.find(key);
    if (it == junction_images_.end()) return {};
    for (const auto& rec : it->second) {
        if (rec.pids.size() == 2) return rec.image_name;
    }
    return {};
}

std::string RoadNetwork::findJunctionImageForRoute(
    const std::vector<uint32_t>& route_links, size_t exit_idx) const {
    if (!loaded_ || exit_idx == 0 || exit_idx >= route_links.size()) return {};
    const uint32_t in_gl = route_links[exit_idx - 1];
    const uint32_t out_gl = route_links[exit_idx];
    if (in_gl >= links_.size() || out_gl >= links_.size()) return {};

    auto pidOf = [&](uint32_t gl) noexcept -> uint32_t {
        const auto& l = links_[gl];
        return (static_cast<uint32_t>(l.mesh_id) << 16) | l.local_link_id;
    };

    const uint64_t key = (static_cast<uint64_t>(pidOf(in_gl)) << 32) | pidOf(out_gl);
    auto it = junction_images_.find(key);
    if (it == junction_images_.end()) return {};

    const EntryJunctionRecord* best = nullptr;
    for (const auto& rec : it->second) {
        const size_t n = rec.pids.size();
        if (n < 2 || exit_idx + 1 < n) continue;
        bool all_match = true;
        for (size_t k = 0; k < n; ++k) {
            const uint32_t r_gl = route_links[exit_idx + 1 - n + k];
            if (r_gl >= links_.size() || pidOf(r_gl) != rec.pids[k]) {
                all_match = false;
                break;
            }
        }
        if (all_match && (!best || n > best->pids.size())) {
            best = &rec;
        }
    }
    return best ? best->image_name : std::string{};
}

std::vector<RouteJunctionMatch> RoadNetwork::findAllJunctionMatchesForRoute(
    const std::vector<uint32_t>& route_links) const {
    std::vector<RouteJunctionMatch> matches;
    if (!loaded_ || route_links.size() < 2) return matches;

    auto pidOf = [&](uint32_t gl) noexcept -> uint32_t {
        const auto& l = links_[gl];
        return (static_cast<uint32_t>(l.mesh_id) << 16) | l.local_link_id;
    };

    for (size_t i = 0; i + 1 < route_links.size(); ++i) {
        const uint32_t gl0 = route_links[i];
        if (gl0 >= links_.size()) continue;
        auto it = junction_images_by_start_.find(pidOf(gl0));
        if (it == junction_images_by_start_.end()) continue;

        const EntryJunctionRecord* best = nullptr;
        for (const auto& rec : it->second) {
            const size_t n = rec.pids.size();
            if (n < 2 || i + n > route_links.size()) continue;
            bool ok = true;
            for (size_t k = 1; k < n; ++k) {
                const uint32_t rgl = route_links[i + k];
                if (rgl >= links_.size() || pidOf(rgl) != rec.pids[k]) {
                    ok = false;
                    break;
                }
            }
            if (ok && (!best || n > best->pids.size())) {
                best = &rec;
            }
        }
        if (best) {
            matches.push_back({best->image_name, i, i + best->pids.size() - 1});
        }
    }
    return matches;
}

std::vector<Twd97Coord> RoadNetwork::collectTrafficLightsInTwd97Box(const Twd97Box& box) const {
    std::vector<Twd97Coord> out;
    if (!loaded_) return out;

    const int32_t min_gx = static_cast<int32_t>(std::floor(box.min_x / 1000.0));
    const int32_t max_gx = static_cast<int32_t>(std::floor(box.max_x / 1000.0));
    const int32_t min_gy = static_cast<int32_t>(std::floor(box.min_y / 1000.0));
    const int32_t max_gy = static_cast<int32_t>(std::floor(box.max_y / 1000.0));

    std::unordered_set<uint32_t> seen_nodes;
    seen_nodes.reserve(128);

    auto emitNodeIfInside = [&](uint32_t node_id) {
        if (node_id >= nodes_.size()) return;
        if (!seen_nodes.insert(node_id).second) return;
        const auto& nd = nodes_[node_id];
        if (nd.x >= box.min_x && nd.x <= box.max_x &&
            nd.y >= box.min_y && nd.y <= box.max_y) {
            out.push_back({static_cast<double>(nd.x), static_cast<double>(nd.y)});
        }
    };

    for (int32_t gx = min_gx; gx <= max_gx; ++gx) {
        for (int32_t gy = min_gy; gy <= max_gy; ++gy) {
            auto it = spatial_grid_.find(makeGridKey(gx, gy));
            if (it == spatial_grid_.end()) continue;
            for (uint32_t gl_id : it->second) {
                const auto& cl = links_[gl_id];
                if (cl.hasTrafficLightSE()) emitNodeIfInside(cl.v_node);
                if (cl.hasTrafficLightES()) emitNodeIfInside(cl.u_node);
            }
        }
    }
    return out;
}

std::vector<uint32_t> RoadNetwork::collectRoundaboutLinksInTwd97Box(const Twd97Box& box) const {
    std::vector<uint32_t> out;
    if (!loaded_) return out;

    const int32_t min_gx = static_cast<int32_t>(std::floor(box.min_x / 1000.0));
    const int32_t max_gx = static_cast<int32_t>(std::floor(box.max_x / 1000.0));
    const int32_t min_gy = static_cast<int32_t>(std::floor(box.min_y / 1000.0));
    const int32_t max_gy = static_cast<int32_t>(std::floor(box.max_y / 1000.0));

    std::unordered_set<uint32_t> seen;
    for (int32_t gx = min_gx; gx <= max_gx; ++gx) {
        for (int32_t gy = min_gy; gy <= max_gy; ++gy) {
            auto it = spatial_grid_.find(makeGridKey(gx, gy));
            if (it == spatial_grid_.end()) continue;
            for (uint32_t gl_id : it->second) {
                const auto& cl = links_[gl_id];
                if (!cl.isRoundabout()) continue;
                if (!seen.insert(gl_id).second) continue;
                const auto& nu = nodes_[cl.u_node];
                const auto& nv = nodes_[cl.v_node];
                const double lx0 = std::min(nu.x, nv.x), lx1 = std::max(nu.x, nv.x);
                const double ly0 = std::min(nu.y, nv.y), ly1 = std::max(nu.y, nv.y);
                if (lx1 >= box.min_x && lx0 <= box.max_x && ly1 >= box.min_y && ly0 <= box.max_y) {
                    out.push_back(gl_id);
                }
            }
        }
    }
    return out;
}

std::vector<NetCameraRecord> RoadNetwork::collectNetCamerasInTwd97Box(const Twd97Box& box) const {
    std::vector<NetCameraRecord> out;
    if (!loaded_ || net_cameras_.empty()) return out;

    const int32_t min_gx = static_cast<int32_t>(std::floor(box.min_x / 1000.0));
    const int32_t max_gx = static_cast<int32_t>(std::floor(box.max_x / 1000.0));
    const int32_t min_gy = static_cast<int32_t>(std::floor(box.min_y / 1000.0));
    const int32_t max_gy = static_cast<int32_t>(std::floor(box.max_y / 1000.0));

    for (int32_t gx = min_gx; gx <= max_gx; ++gx) {
        for (int32_t gy = min_gy; gy <= max_gy; ++gy) {
            auto it = camera_grid_.find(makeGridKey(gx, gy));
            if (it == camera_grid_.end()) continue;
            for (uint32_t idx : it->second) {
                const auto& cam = net_cameras_[idx];
                if (cam.x >= box.min_x && cam.x <= box.max_x &&
                    cam.y >= box.min_y && cam.y <= box.max_y) {
                    out.push_back(cam);
                }
            }
        }
    }
    return out;
}

std::vector<NetCameraMatch> RoadNetwork::findCamerasAlongRoute(
    uint32_t current_link_id,
    bool current_forward_se,
    double fraction_along_link,
    const std::vector<uint32_t>& route_links,
    size_t start_route_idx,
    double lookahead_m) const {
    std::vector<NetCameraMatch> out;
    if (!loaded_ || net_cameras_.empty() || route_links.empty() || start_route_idx >= route_links.size()) {
        return out;
    }

    // Helper: fraction [0, 1] along link in TRAVEL direction where (cam.x, cam.y) projects
    auto cameraTravelFraction = [&](uint32_t gl, bool fwd_se, int32_t cx, int32_t cy) -> double {
        const auto& cl = links_[gl];
        const auto& n0 = nodes_[fwd_se ? cl.u_node : cl.v_node];
        const auto& n1 = nodes_[fwd_se ? cl.v_node : cl.u_node];
        const double vx = static_cast<double>(n1.x - n0.x);
        const double vy = static_cast<double>(n1.y - n0.y);
        const double l2 = vx * vx + vy * vy;
        if (l2 < 1e-3) return 0.5;
        const double t = ((static_cast<double>(cx - n0.x) * vx) + (static_cast<double>(cy - n0.y) * vy)) / l2;
        return std::clamp(t, 0.0, 1.0);
    };

    double accum_m = 0.0;
    std::unordered_set<int32_t> seen_ids;

    for (size_t i = start_route_idx; i < route_links.size() && accum_m <= lookahead_m; ++i) {
        const uint32_t gl = route_links[i];
        if (gl >= links_.size()) break;
        const auto& cl = links_[gl];

        // Infer exact travel direction along route_links[i] from shared node with neighbor link
        bool fwd_se = (i == start_route_idx && gl == current_link_id) ? current_forward_se : cl.allowSE();
        if (i + 1 < route_links.size() && route_links[i + 1] < links_.size()) {
            const auto& nxt = links_[route_links[i + 1]];
            const bool v_touches = (cl.v_node == nxt.u_node || cl.v_node == nxt.v_node);
            const bool u_touches = (cl.u_node == nxt.u_node || cl.u_node == nxt.v_node);
            if (v_touches && !u_touches) fwd_se = true;
            else if (u_touches && !v_touches) fwd_se = false;
        } else if (i > start_route_idx && route_links[i - 1] < links_.size()) {
            const auto& prv = links_[route_links[i - 1]];
            const bool u_touches = (cl.u_node == prv.u_node || cl.u_node == prv.v_node);
            const bool v_touches = (cl.v_node == prv.u_node || cl.v_node == prv.v_node);
            if (u_touches && !v_touches) fwd_se = true;
            else if (v_touches && !u_touches) fwd_se = false;
        }

        const double veh_travel_frac = (i == start_route_idx && gl == current_link_id)
                                           ? (fwd_se ? std::clamp(fraction_along_link, 0.0, 1.0)
                                                     : std::clamp(1.0 - fraction_along_link, 0.0, 1.0))
                                           : 0.0;

        const uint32_t st = (gl << 1) | (fwd_se ? 0u : 1u);
        auto it = cameras_by_state_.find(st);
        if (it != cameras_by_state_.end()) {
            for (uint32_t cam_idx : it->second) {
                const auto& cam = net_cameras_[cam_idx];
                // Include cam_type == 5 (Section Speed END gate) so Swift can strictly end timing/voice at the paired End Gate!
                const double cam_frac = cameraTravelFraction(gl, fwd_se, cam.x, cam.y);
                const double dist_on_link = (cam_frac - veh_travel_frac) * static_cast<double>(cl.length_m);
                if (i == start_route_idx && dist_on_link < -6.0) continue; // Already passed!
                const double total_d = std::max(1.0, accum_m + std::max(0.0, dist_on_link));
                if (total_d <= lookahead_m && seen_ids.insert(cam.camera_id).second) {
                    out.push_back({cam, total_d});
                }
            }
        }

        accum_m += (1.0 - veh_travel_frac) * static_cast<double>(cl.length_m);
    }

    std::sort(out.begin(), out.end(), [](const NetCameraMatch& a, const NetCameraMatch& b) {
        return a.distance_m < b.distance_m;
    });
    return out;
}

std::vector<NetCameraMatch> RoadNetwork::findCamerasAlongRoadCorridor(
    uint32_t start_link_id,
    bool start_forward_se,
    double fraction_along_link,
    double lookahead_m) const {
    std::vector<NetCameraMatch> out;
    if (!loaded_ || net_cameras_.empty() || start_link_id >= links_.size()) return out;

    const auto& start_cl = links_[start_link_id];
    const bool start_elevated = start_cl.isElevated();
    const bool start_fast = start_cl.isFastLane();
    const bool start_slow = start_cl.isSlowLane();

    auto cameraTravelFraction = [&](uint32_t gl, bool fwd_se, int32_t cx, int32_t cy) -> double {
        const auto& cl = links_[gl];
        const auto& n0 = nodes_[fwd_se ? cl.u_node : cl.v_node];
        const auto& n1 = nodes_[fwd_se ? cl.v_node : cl.u_node];
        const double vx = static_cast<double>(n1.x - n0.x);
        const double vy = static_cast<double>(n1.y - n0.y);
        const double l2 = vx * vx + vy * vy;
        if (l2 < 1e-3) return 0.5;
        const double t = ((static_cast<double>(cx - n0.x) * vx) + (static_cast<double>(cy - n0.y) * vy)) / l2;
        return std::clamp(t, 0.0, 1.0);
    };

    uint32_t cur_gl = start_link_id;
    bool cur_se = start_forward_se;
    double accum_m = 0.0;
    std::unordered_set<uint32_t> visited_states;
    std::unordered_set<int32_t> seen_ids;

    for (int hop = 0; hop < 40 && accum_m <= lookahead_m; ++hop) {
        const uint32_t cur_st = (cur_gl << 1) | (cur_se ? 0u : 1u);
        if (!visited_states.insert(cur_st).second) break;

        const auto& cur_cl = links_[cur_gl];
        const double veh_travel_frac = (hop == 0)
                                           ? (cur_se ? std::clamp(fraction_along_link, 0.0, 1.0)
                                                     : std::clamp(1.0 - fraction_along_link, 0.0, 1.0))
                                           : 0.0;

        auto it = cameras_by_state_.find(cur_st);
        if (it != cameras_by_state_.end()) {
            for (uint32_t cam_idx : it->second) {
                const auto& cam = net_cameras_[cam_idx];
                const double cam_frac = cameraTravelFraction(cur_gl, cur_se, cam.x, cam.y);
                const double dist_on_link = (cam_frac - veh_travel_frac) * static_cast<double>(cur_cl.length_m);
                if (hop == 0 && dist_on_link < -6.0) continue;
                const double total_d = std::max(1.0, accum_m + std::max(0.0, dist_on_link));
                if (total_d <= lookahead_m && seen_ids.insert(cam.camera_id).second) {
                    out.push_back({cam, total_d});
                }
            }
        }

        accum_m += (1.0 - veh_travel_frac) * static_cast<double>(cur_cl.length_m);
        if (accum_m > lookahead_m) break;

        // Pick the single straightest topological continuation preserving road layer & fast/slow lane!
        const uint32_t head_node = cur_se ? cur_cl.v_node : cur_cl.u_node;
        const auto& tail_nd = nodes_[cur_se ? cur_cl.u_node : cur_cl.v_node];
        const auto& head_nd = nodes_[head_node];
        const double cur_brg = GeoProjection::planarBearingDeg(tail_nd.x, tail_nd.y, head_nd.x, head_nd.y);

        uint32_t best_next_gl = UINT32_MAX;
        bool best_next_se = true;
        double best_score = 1e9;

        for (uint32_t ei = head_nd.adj_begin; ei < head_nd.adj_end; ++ei) {
            const auto& ed = adj_edges_[ei];
            if (ed.global_link_id == cur_gl) continue;
            const auto& ncl = links_[ed.global_link_id];
            if (!(ed.forward_se ? ncl.allowSE() : ncl.allowES())) continue;

            // Strict Bug #16 lane & elevation isolation:
            // Never jump between elevated viaduct and surface road (unless entering/exiting ramp),
            // and NEVER jump between fast lane (facil=12) and slow lane (facil=13)!
            if (ncl.isElevated() != start_elevated && !ncl.isRamp() && !cur_cl.isRamp()) continue;
            if (start_fast && ncl.isSlowLane()) continue;
            if (start_slow && ncl.isFastLane()) continue;

            const auto& next_nd = nodes_[ed.to_node];
            const double next_brg = GeoProjection::planarBearingDeg(head_nd.x, head_nd.y, next_nd.x, next_nd.y);
            const double abs_d = angleDiffDeg(cur_brg, next_brg);
            const bool same_name = (cur_cl.rname_idx != 0 && ncl.rname_idx == cur_cl.rname_idx);
            const double max_allowed_turn = same_name ? 45.0 : 28.0;
            if (abs_d > max_allowed_turn) continue;

            double score = abs_d;
            if (same_name) score -= 18.0;
            if (ncl.rawFacilityCode() == cur_cl.rawFacilityCode()) score -= 8.0;
            if (ncl.frc == cur_cl.frc) score -= 5.0;
            if (score < best_score) {
                best_score = score;
                best_next_gl = ed.global_link_id;
                best_next_se = ed.forward_se;
            }
        }

        if (best_next_gl == UINT32_MAX) break;
        cur_gl = best_next_gl;
        cur_se = best_next_se;
    }

    std::sort(out.begin(), out.end(), [](const NetCameraMatch& a, const NetCameraMatch& b) {
        return a.distance_m < b.distance_m;
    });
    return out;
}

std::vector<uint32_t> RoadNetwork::findParallelSameNameLinks(
    uint32_t global_link_id, double x_m, double y_m, double radius_m) const {
    std::vector<std::pair<double, uint32_t>> cands;
    if (!loaded_ || global_link_id >= links_.size()) return {};
    const uint32_t target_rname = links_[global_link_id].rname_idx;
    if (target_rname == 0) return {};

    const int32_t cx = static_cast<int32_t>(std::floor(x_m / 1000.0));
    const int32_t cy = static_cast<int32_t>(std::floor(y_m / 1000.0));
    std::unordered_set<uint32_t> seen;
    seen.insert(global_link_id);

    for (int32_t dx = -1; dx <= 1; ++dx) {
        for (int32_t dy = -1; dy <= 1; ++dy) {
            auto it = spatial_grid_.find(makeGridKey(cx + dx, cy + dy));
            if (it == spatial_grid_.end()) continue;
            for (uint32_t gl : it->second) {
                if (!seen.insert(gl).second) continue;
                const auto& cl = links_[gl];
                if (cl.rname_idx != target_rname) continue;
                const auto& nu = nodes_[cl.u_node];
                const auto& nv = nodes_[cl.v_node];
                const double vx = static_cast<double>(nv.x - nu.x);
                const double vy = static_cast<double>(nv.y - nu.y);
                const double l2 = vx * vx + vy * vy;
                const double t = (l2 > 1e-3) ? std::clamp(((x_m - nu.x) * vx + (y_m - nu.y) * vy) / l2, 0.0, 1.0) : 0.0;
                const double d = std::hypot(x_m - (nu.x + t * vx), y_m - (nu.y + t * vy));
                if (d <= radius_m) {
                    cands.push_back({d, gl});
                }
            }
        }
    }
    std::sort(cands.begin(), cands.end());
    std::vector<uint32_t> out;
    out.reserve(cands.size());
    for (const auto& [d, gl] : cands) out.push_back(gl);
    return out;
}

bool RoadNetwork::isTurnProhibited(uint32_t in_global_link, uint32_t out_global_link, uint32_t /*via_node*/) const noexcept {
    const uint64_t key = (static_cast<uint64_t>(in_global_link) << 32) | out_global_link;
    return prohibited_turns_.find(key) != prohibited_turns_.end();
}

bool RoadNetwork::isTimeDomainActive(uint16_t td_id, uint16_t mmdd, uint16_t hhmm) const noexcept {
    if (td_id >= time_domains_.size()) return true;
    const auto& td = time_domains_[td_id];
    const bool date_ok = (td.start_mmdd <= td.end_mmdd)
                             ? (mmdd >= td.start_mmdd && mmdd <= td.end_mmdd)
                             : (mmdd >= td.start_mmdd || mmdd <= td.end_mmdd);
    if (!date_ok) return false;
    const bool time_ok = (td.start_hhmm <= td.end_hhmm)
                             ? (hhmm >= td.start_hhmm && hhmm <= td.end_hhmm)
                             : (hhmm >= td.start_hhmm || hhmm <= td.end_hhmm);
    return time_ok;
}

bool RoadNetwork::isRuleActiveForVehicleAndTime(
    const MultiLinkNoTurnRule& rule, VehicleType vt,
    uint16_t mmdd, uint16_t hhmm, uint8_t weekday_bit) const noexcept {
    uint16_t vbit = 0x001u;
    if (vt == VehicleType::BigBike) vbit = 0x002u;
    else if (vt == VehicleType::Scooter) vbit = 0x004u;
    if ((rule.vehicle_prohibit_mask & vbit) == 0) return false;

    if (rule.days_mask != 0 && rule.days_mask != 0x7Fu && (rule.days_mask & weekday_bit) == 0) {
        return false;
    }
    bool has_any_td = false;
    for (int k = 0; k < 4; ++k) {
        if (rule.td_ids[k] != 0) {
            has_any_td = true;
            if (isTimeDomainActive(rule.td_ids[k], mmdd, hhmm)) return true;
        }
    }
    return !has_any_td;
}

bool RoadNetwork::isForwardSequenceProhibited(
    uint32_t next_state, const uint32_t* rev_prev_states, size_t prev_count,
    VehicleType vt, uint16_t mmdd, uint16_t hhmm, uint8_t weekday_bit) const noexcept {
    auto it = noturn_by_exit_.find(next_state);
    if (it == noturn_by_exit_.end()) return false;
    for (uint32_t rule_idx : it->second) {
        const auto& r = noturn_rules_[rule_idx];
        const size_t need_prev = static_cast<size_t>(r.length) - 1u;
        if (need_prev > prev_count) continue;
        bool match = true;
        for (size_t k = 0; k < need_prev; ++k) {
            if (rev_prev_states[k] != r.states[need_prev - 1u - k]) {
                match = false;
                break;
            }
        }
        if (match && isRuleActiveForVehicleAndTime(r, vt, mmdd, hhmm, weekday_bit)) {
            return true;
        }
    }
    return false;
}

bool RoadNetwork::isBackwardSequenceProhibited(
    uint32_t prev_state, const uint32_t* fwd_next_states, size_t next_count,
    VehicleType vt, uint16_t mmdd, uint16_t hhmm, uint8_t weekday_bit) const noexcept {
    auto it = noturn_by_entry_.find(prev_state);
    if (it == noturn_by_entry_.end()) return false;
    for (uint32_t rule_idx : it->second) {
        const auto& r = noturn_rules_[rule_idx];
        const size_t need_next = static_cast<size_t>(r.length) - 1u;
        if (need_next > next_count) continue;
        bool match = true;
        for (size_t k = 0; k < need_next; ++k) {
            if (fwd_next_states[k] != r.states[k + 1u]) {
                match = false;
                break;
            }
        }
        if (match && isRuleActiveForVehicleAndTime(r, vt, mmdd, hhmm, weekday_bit)) {
            return true;
        }
    }
    return false;
}

bool RoadNetwork::hasProhibitedSubsequence(
    const uint32_t* states, size_t count,
    VehicleType vt, uint16_t mmdd, uint16_t hhmm, uint8_t weekday_bit) const noexcept {
    if (count < 2) return false;
    for (size_t end_i = 1; end_i < count; ++end_i) {
        auto it = noturn_by_exit_.find(states[end_i]);
        if (it == noturn_by_exit_.end()) continue;
        for (uint32_t rule_idx : it->second) {
            const auto& r = noturn_rules_[rule_idx];
            if (r.length > end_i + 1) continue;
            const size_t start_i = end_i + 1 - r.length;
            bool match = true;
            for (uint8_t k = 0; k < r.length; ++k) {
                if (states[start_i + k] != r.states[k]) {
                    match = false;
                    break;
                }
            }
            if (match && isRuleActiveForVehicleAndTime(r, vt, mmdd, hhmm, weekday_bit)) {
                return true;
            }
        }
    }
    return false;
}

bool RoadNetwork::areLinksTopologicallyConnected(uint32_t link_a, uint32_t link_b) const noexcept {
    if (!loaded_ || link_a >= links_.size() || link_b >= links_.size()) return false;
    if (link_a == link_b) return true;
    const auto& la = links_[link_a];
    const auto& lb = links_[link_b];
    if (la.u_node == lb.u_node || la.u_node == lb.v_node ||
        la.v_node == lb.u_node || la.v_node == lb.v_node) {
        return true;
    }
    // Check 1-hop short intersection connector (<= 45m) bridging divided cross-streets
    const uint32_t ends_a[2] = {la.u_node, la.v_node};
    for (uint32_t na : ends_a) {
        if (na >= nodes_.size()) continue;
        const auto& node_a = nodes_[na];
        for (uint32_t ei = node_a.adj_begin; ei < node_a.adj_end; ++ei) {
            const auto& e = adj_edges_[ei];
            if (e.global_link_id == link_b) return true;
            if (links_[e.global_link_id].length_m <= 45) {
                if (e.to_node == lb.u_node || e.to_node == lb.v_node) {
                    return true;
                }
            }
        }
    }
    return false;
}

bool RoadNetwork::areLinksForwardConnected(uint32_t prev_link_id, bool prev_forward_se,
                                           uint32_t next_link_id, bool next_forward_se) const noexcept {
    if (!loaded_ || prev_link_id >= links_.size() || next_link_id >= links_.size()) return false;
    if (prev_link_id == next_link_id) return true;
    const auto& lp = links_[prev_link_id];
    const auto& ln = links_[next_link_id];
    const uint32_t prev_head = prev_forward_se ? lp.v_node : lp.u_node;
    const uint32_t next_tail = next_forward_se ? ln.u_node : ln.v_node;
    if (prev_head == next_tail) {
        return true;
    }
    // Check 1-hop legally drivable forward short connector (<= 45m) from prev_head -> next_tail
    if (prev_head < nodes_.size()) {
        const auto& node_h = nodes_[prev_head];
        const uint32_t next_head = next_forward_se ? ln.v_node : ln.u_node;
        for (uint32_t ei = node_h.adj_begin; ei < node_h.adj_end; ++ei) {
            const auto& e = adj_edges_[ei];
            if (e.global_link_id == prev_link_id) continue;
            if (e.global_link_id == next_link_id && e.to_node == next_head) {
                return true;
            }
            if (links_[e.global_link_id].length_m <= 45 && e.to_node == next_tail) {
                return true;
            }
        }
    }
    return false;
}

std::optional<RoadSnapResult> RoadNetwork::snapToRoad(
    double x_m, double y_m, VehicleType vt, RoadLayerFilter layer_filter,
    double max_search_radius_m, std::optional<double> heading_deg, bool unlock_bigbike_freeway,
    std::optional<uint32_t> previous_link_id,
    const std::unordered_set<uint32_t>* active_route_links) const {
    if (!loaded_) return std::nullopt;
    const int32_t cx = static_cast<int32_t>(std::floor(x_m / 1000.0));
    const int32_t cy = static_cast<int32_t>(std::floor(y_m / 1000.0));

    auto angleDiff = [](double a, double b) noexcept -> double {
        return std::abs(std::fmod(a - b + 540.0, 360.0) - 180.0);
    };

    // Bug #128 (v1.0.55): Infer previous link's travel direction once so diverging fork siblings
    // (sharing only the behind-you tail node, e.g. surface road vs ground-level on-ramp) NEVER get
    // treated as forward-connected!
    bool prev_fwd_se = true;
    bool prev_dir_known = false;
    if (previous_link_id.has_value() && *previous_link_id < links_.size()) {
        const auto& prev_cl = links_[*previous_link_id];
        if (prev_cl.allowSE() && !prev_cl.allowES()) {
            prev_fwd_se = true;
            prev_dir_known = true;
        } else if (prev_cl.allowES() && !prev_cl.allowSE()) {
            prev_fwd_se = false;
            prev_dir_known = true;
        } else if (heading_deg.has_value()) {
            const auto& nu = nodes_[prev_cl.u_node];
            const auto& nv = nodes_[prev_cl.v_node];
            const double brg_se = GeoProjection::planarBearingDeg(nu.x, nu.y, nv.x, nv.y);
            const double brg_es = std::fmod(brg_se + 180.0, 360.0);
            prev_fwd_se = (angleDiff(*heading_deg, brg_se) <= angleDiff(*heading_deg, brg_es));
            prev_dir_known = true;
        }
    }

    // Bug #17, Item #5 & Bug #25: Support layer filtering + strict wrong-way prevention!
    // Pass separates legally forward-aligned lanes (`min_err <= 100 deg` in vehicle's allowed direction)
    // from opposite-direction fallback so 4-wheel vehicles never snap/turn contraflow onto opposite or 2-wheel-only two-way lanes.
    auto runPass = [&](RoadLayerFilter active_filter) -> std::optional<RoadSnapResult> {
        double best_fwd_score = max_search_radius_m + 200.0;
        RoadSnapResult best_fwd{};
        bool found_fwd = false;

        double best_any_score = max_search_radius_m + 400.0;
        RoadSnapResult best_any{};
        bool found_any = false;

        bool seen_elevated_near = false;
        bool seen_surface_near = false;
        std::unordered_set<uint32_t> visited_links;
        visited_links.reserve(128);

        for (int32_t dx = -1; dx <= 1; ++dx) {
            for (int32_t dy = -1; dy <= 1; ++dy) {
                auto it = spatial_grid_.find(makeGridKey(cx + dx, cy + dy));
                if (it == spatial_grid_.end()) continue;
                for (uint32_t gl_id : it->second) {
                    if (!visited_links.insert(gl_id).second) continue;
                    const auto& cl = links_[gl_id];
                    if (!cl.allowSE() && !cl.allowES()) continue;
                    if (!cl.isVehicleAllowed(vt, unlock_bigbike_freeway)) continue;

                    const double pad = max_search_radius_m + static_cast<double>(cl.length_m) * 0.55;
                    const double min_bx = std::min(nodes_[cl.u_node].x, nodes_[cl.v_node].x) - pad;
                    const double max_bx = std::max(nodes_[cl.u_node].x, nodes_[cl.v_node].x) + pad;
                    const double min_by = std::min(nodes_[cl.u_node].y, nodes_[cl.v_node].y) - pad;
                    const double max_by = std::max(nodes_[cl.u_node].y, nodes_[cl.v_node].y) + pad;
                    if (x_m < min_bx || x_m > max_bx || y_m < min_by || y_m > max_by) continue;

                    const auto poly = linkPolyline(gl_id);
                    if (poly.size() < 2) continue;

                    double total_poly_len = 0.0;
                    for (size_t k = 0; k + 1 < poly.size(); ++k) {
                        total_poly_len += GeoProjection::planarDistance(poly[k].x, poly[k].y, poly[k + 1].x, poly[k + 1].y);
                    }

                    double min_d2 = 1e18;
                    Twd97Coord best_pt{};
                    double best_arc_before = 0.0;
                    double best_seg_brg_se = 0.0;
                    double accum_len = 0.0;

                    for (size_t k = 0; k + 1 < poly.size(); ++k) {
                        const double ax = poly[k].x, ay = poly[k].y;
                        const double bx = poly[k + 1].x, by = poly[k + 1].y;
                        const double vx = bx - ax, vy = by - ay;
                        const double len2 = vx * vx + vy * vy;
                        const double seg_len = std::sqrt(len2);
                        double t = (len2 > 1e-6) ? (((x_m - ax) * vx + (y_m - ay) * vy) / len2) : 0.0;
                        t = std::clamp(t, 0.0, 1.0);
                        const double px = ax + t * vx, py = ay + t * vy;
                        const double d2 = (x_m - px) * (x_m - px) + (y_m - py) * (y_m - py);
                        if (d2 < min_d2) {
                            min_d2 = d2;
                            best_pt = {px, py};
                            best_arc_before = accum_len + t * seg_len;
                            best_seg_brg_se = (seg_len > 1e-3) ? GeoProjection::planarBearingDeg(ax, ay, bx, by) : 0.0;
                        }
                        accum_len += seg_len;
                    }

                    const double dist = std::sqrt(min_d2);
                    if (dist > max_search_radius_m) continue;

                    if (dist <= 30.0) {
                        bool heading_compatible = true;
                        if (heading_deg.has_value()) {
                            const double hdg = *heading_deg;
                            const double brg_se = best_seg_brg_se;
                            const double brg_es = std::fmod(best_seg_brg_se + 180.0, 360.0);
                            const double e_se = cl.allowSE() ? angleDiff(hdg, brg_se) : 999.0;
                            const double e_es = cl.allowES() ? angleDiff(hdg, brg_es) : 999.0;
                            heading_compatible = (std::min(e_se, e_es) <= 45.0);
                        }
                        if (heading_compatible) {
                            if (cl.isElevated()) seen_elevated_near = true;
                            else if (!cl.isRamp()) seen_surface_near = true;
                        }
                    }

                    if (active_filter == RoadLayerFilter::ElevatedOnly && !cl.isElevated()) continue;
                    if (active_filter == RoadLayerFilter::SurfaceOnly && cl.isElevated()) continue;
                    if (active_filter == RoadLayerFilter::FastLaneOnly && !cl.isFastLane()) continue;
                    if (active_filter == RoadLayerFilter::SlowLaneOnly && !cl.isSlowLane()) continue;

                    bool chosen_se = cl.allowSE();
                    double chosen_hdg = chosen_se ? best_seg_brg_se : std::fmod(best_seg_brg_se + 180.0, 360.0);
                    double heading_penalty_m = 0.0;
                    bool is_opposite_wrong_way = false;

                    double heading_err_deg = 0.0;
                    if (heading_deg.has_value()) {
                        const double hdg = *heading_deg;
                        const double brg_se = best_seg_brg_se;
                        const double brg_es = std::fmod(best_seg_brg_se + 180.0, 360.0);
                        const double err_se = cl.allowSE() ? angleDiff(hdg, brg_se) : 999.0;
                        const double err_es = cl.allowES() ? angleDiff(hdg, brg_es) : 999.0;

                        if (err_es < err_se) {
                            chosen_se = false;
                            chosen_hdg = brg_es;
                        } else {
                            chosen_se = true;
                            chosen_hdg = brg_se;
                        }
                        const double min_err = std::min(err_se, err_es);
                        heading_err_deg = min_err;
                        if (min_err > 100.0) {
                            is_opposite_wrong_way = true;
                            heading_penalty_m = 160.0;
                        } else {
                            heading_penalty_m = (min_err / 90.0) * 14.0;
                        }
                    }

                    const double raw_score = dist + heading_penalty_m;
                    double effective_score = raw_score;

                    // Bug #17, #25, #112, #126 & #128 (v1.0.55):
                    // 1. ONLY grant HMM continuity & active-route affinity to heading-compatible, DIRECTED forward-connected links!
                    // 2. Diverging fork siblings (sharing only the behind-you tail node, e.g. yellow surface road vs red on-ramp)
                    //    are NOT forward-connected -> zero continuity bonus, zero route magnetism, and explicit barrier penalty!
                    // 3. Treat ground-level ramps (`isRamp()`) on par with elevated decks (`isElevated()`) so a driver committed
                    //    to the surface road is NEVER pulled sideways onto a parallel on-ramp or overhead viaduct!
                    if (!is_opposite_wrong_way) {
                        bool forward_connected_to_prev = false;
                        bool disconnected_layer_or_ramp_jump = false;
                        bool is_diverging_sibling = false;
                        if (previous_link_id.has_value() && *previous_link_id < links_.size()) {
                            const auto& prev_cl = links_[*previous_link_id];
                            if (gl_id == *previous_link_id) {
                                forward_connected_to_prev = true;
                                if (dist <= 24.0 && heading_err_deg <= 55.0) {
                                    // Full -5.5m within 12m, tapering smoothly to 0m at 24m so genuine lane departures recover cleanly
                                    const double same_bonus = (dist <= 12.0) ? 5.5 : (5.5 * (24.0 - dist) / 12.0);
                                    effective_score -= same_bonus;
                                }
                            } else {
                                const bool is_fwd_conn = prev_dir_known
                                    ? areLinksForwardConnected(*previous_link_id, prev_fwd_se, gl_id, chosen_se)
                                    : areLinksTopologicallyConnected(*previous_link_id, gl_id);
                                if (is_fwd_conn) {
                                    forward_connected_to_prev = true;
                                    if (dist <= 24.0 && heading_err_deg <= 55.0) {
                                        effective_score -= 4.5;
                                    }
                                } else {
                                    if (prev_dir_known) {
                                        const uint32_t prev_tail = prev_fwd_se ? prev_cl.u_node : prev_cl.v_node;
                                        const uint32_t cand_tail = chosen_se ? cl.u_node : cl.v_node;
                                        if (prev_tail == cand_tail) {
                                            is_diverging_sibling = true;
                                        }
                                    }
                                    const bool prev_grade_sep = prev_cl.isElevated() || prev_cl.isRamp();
                                    const bool cand_grade_sep = cl.isElevated() || cl.isRamp();
                                    if (prev_grade_sep != cand_grade_sep) {
                                        disconnected_layer_or_ramp_jump = true;
                                        effective_score += 7.5;
                                    } else if (is_diverging_sibling) {
                                        effective_score += 5.5;
                                    }
                                }
                            }
                        }
                        if (!disconnected_layer_or_ramp_jump && !is_diverging_sibling &&
                            active_route_links != nullptr && dist <= 14.0 && heading_err_deg <= 45.0 &&
                            active_route_links->count(gl_id) > 0) {
                            effective_score -= forward_connected_to_prev ? 3.0 : 1.0;
                        }
                    }

                    RoadSnapResult cand{};
                    cand.global_link_id = gl_id;
                    cand.mesh_id = cl.mesh_id;
                    cand.local_link_id = cl.local_link_id;
                    cand.link_length_m = cl.length_m;
                    cand.projected_pt = best_pt;
                    cand.distance_m = dist;
                    cand.match_score = raw_score;
                    cand.fraction_along_link = (total_poly_len > 1e-3)
                                                   ? std::clamp(best_arc_before / total_poly_len, 0.0, 1.0)
                                                   : 0.0;
                    cand.snapped_forward_se = chosen_se;
                    cand.road_heading_deg = chosen_hdg;
                    cand.is_ramp = cl.isRamp();
                    cand.is_wrong_way = is_opposite_wrong_way;

                    if (!is_opposite_wrong_way && effective_score < best_fwd_score) {
                        best_fwd_score = effective_score;
                        best_fwd = cand;
                        found_fwd = true;
                    }
                    if (effective_score < best_any_score) {
                        best_any_score = effective_score;
                        best_any = std::move(cand);
                        found_any = true;
                    }
                }
            }
        }
        // Prefer any legal same-direction carriageway within 115m before EVER falling back to an opposite link
        if (found_fwd && (!found_any || best_fwd.distance_m <= 115.0 || best_fwd.distance_m <= best_any.distance_m + 35.0)) {
            best_fwd.has_parallel_elevated_or_surface = (seen_elevated_near && seen_surface_near);
            return best_fwd;
        }
        if (found_any) {
            best_any.has_parallel_elevated_or_surface = (seen_elevated_near && seen_surface_near);
            return best_any;
        }
        return std::nullopt;
    };

    auto res = runPass(layer_filter);
    // Graceful fallback if user locked Fast/Slow lane and later drove onto a regular undivided street
    if ((!res.has_value() || res->distance_m > 45.0) &&
        (layer_filter == RoadLayerFilter::FastLaneOnly || layer_filter == RoadLayerFilter::SlowLaneOnly)) {
        auto fallback = runPass(RoadLayerFilter::SurfaceOnly);
        if (fallback.has_value()) return fallback;
    }
    return res;
}

std::vector<ParallelRoadOption> RoadNetwork::collectParallelRoadOptions(
    double x_m, double y_m, VehicleType vt, std::optional<double> heading_deg,
    bool unlock_bigbike_freeway, std::optional<uint32_t> current_link_id,
    double search_radius_m) const {
    std::vector<ParallelRoadOption> out;
    if (!loaded_) return out;

    const int32_t cx = static_cast<int32_t>(std::floor(x_m / 1000.0));
    const int32_t cy = static_cast<int32_t>(std::floor(y_m / 1000.0));
    auto angleDiff = [](double a, double b) noexcept -> double {
        return std::abs(std::fmod(a - b + 540.0, 360.0) - 180.0);
    };

    std::unordered_map<uint8_t, ParallelRoadOption> buckets;
    std::unordered_set<uint32_t> visited;
    visited.reserve(128);

    for (int32_t dx = -1; dx <= 1; ++dx) {
        for (int32_t dy = -1; dy <= 1; ++dy) {
            auto it = spatial_grid_.find(makeGridKey(cx + dx, cy + dy));
            if (it == spatial_grid_.end()) continue;
            for (uint32_t gl_id : it->second) {
                if (!visited.insert(gl_id).second) continue;
                const auto& cl = links_[gl_id];
                if (!cl.allowSE() && !cl.allowES()) continue;
                if (!cl.isVehicleAllowed(vt, unlock_bigbike_freeway)) continue;

                const double pad = search_radius_m + static_cast<double>(cl.length_m) * 0.55;
                if (x_m < std::min(nodes_[cl.u_node].x, nodes_[cl.v_node].x) - pad ||
                    x_m > std::max(nodes_[cl.u_node].x, nodes_[cl.v_node].x) + pad ||
                    y_m < std::min(nodes_[cl.u_node].y, nodes_[cl.v_node].y) - pad ||
                    y_m > std::max(nodes_[cl.u_node].y, nodes_[cl.v_node].y) + pad) {
                    continue;
                }

                const auto poly = linkPolyline(gl_id);
                if (poly.size() < 2) continue;

                double min_d2 = 1e18;
                double best_brg_se = 0.0;
                for (size_t k = 0; k + 1 < poly.size(); ++k) {
                    const double ax = poly[k].x, ay = poly[k].y;
                    const double bx = poly[k + 1].x, by = poly[k + 1].y;
                    const double vx = bx - ax, vy = by - ay;
                    const double len2 = vx * vx + vy * vy;
                    double t = (len2 > 1e-6) ? (((x_m - ax) * vx + (y_m - ay) * vy) / len2) : 0.0;
                    t = std::clamp(t, 0.0, 1.0);
                    const double px = ax + t * vx, py = ay + t * vy;
                    const double d2 = (x_m - px) * (x_m - px) + (y_m - py) * (y_m - py);
                    if (d2 < min_d2) {
                        min_d2 = d2;
                        best_brg_se = (len2 > 1e-6) ? GeoProjection::planarBearingDeg(ax, ay, bx, by) : 0.0;
                    }
                }
                const double dist = std::sqrt(min_d2);
                if (dist > search_radius_m) continue;

                if (heading_deg.has_value()) {
                    const double hdg = *heading_deg;
                    const double brg_es = std::fmod(best_brg_se + 180.0, 360.0);
                    const double e_se = cl.allowSE() ? angleDiff(hdg, best_brg_se) : 999.0;
                    const double e_es = cl.allowES() ? angleDiff(hdg, brg_es) : 999.0;
                    if (std::min(e_se, e_es) > 55.0) continue;
                }

                RoadLayerFilter target = RoadLayerFilter::SurfaceOnly;
                std::string lbl = "平面道路";
                if (cl.isElevated()) {
                    target = RoadLayerFilter::ElevatedOnly;
                    lbl = "高架道路";
                } else if (cl.isFastLane()) {
                    target = RoadLayerFilter::FastLaneOnly;
                    lbl = "快車道";
                } else if (cl.isSlowLane()) {
                    target = RoadLayerFilter::SlowLaneOnly;
                    lbl = "慢車道";
                } else if (cl.isRamp()) {
                    continue;
                }

                const uint8_t key = static_cast<uint8_t>(target);
                const bool is_cur = (current_link_id.has_value() && *current_link_id == gl_id);
                auto bit = buckets.find(key);
                if (bit == buckets.end() || is_cur || (!bit->second.is_current && dist < bit->second.distance_m)) {
                    ParallelRoadOption opt{};
                    opt.target_filter = target;
                    opt.global_link_id = gl_id;
                    opt.label = std::move(lbl);
                    opt.road_name = roadName(cl.rname_idx);
                    opt.distance_m = dist;
                    opt.is_current = is_cur;
                    buckets[key] = std::move(opt);
                }
            }
        }
    }

    const RoadLayerFilter order[4] = {
        RoadLayerFilter::ElevatedOnly,
        RoadLayerFilter::FastLaneOnly,
        RoadLayerFilter::SlowLaneOnly,
        RoadLayerFilter::SurfaceOnly
    };
    for (auto f : order) {
        auto bit = buckets.find(static_cast<uint8_t>(f));
        if (bit != buckets.end()) {
            out.push_back(std::move(bit->second));
        }
    }
    return out;
}

std::vector<RoadSnapResult> RoadNetwork::collectCandidateSnaps(
    double x_m, double y_m, VehicleType vt, RoadLayerFilter layer_filter,
    double max_search_radius_m, bool unlock_bigbike_freeway, size_t max_candidates) const {
    std::vector<RoadSnapResult> cands;
    if (!loaded_ || max_candidates == 0) return cands;

    const int32_t cx = static_cast<int32_t>(std::floor(x_m / 1000.0));
    const int32_t cy = static_cast<int32_t>(std::floor(y_m / 1000.0));
    std::unordered_set<uint32_t> visited;

    for (int32_t dx = -1; dx <= 1; ++dx) {
        for (int32_t dy = -1; dy <= 1; ++dy) {
            auto it = spatial_grid_.find(makeGridKey(cx + dx, cy + dy));
            if (it == spatial_grid_.end()) continue;
            for (uint32_t gl_id : it->second) {
                if (!visited.insert(gl_id).second) continue;
                const auto& cl = links_[gl_id];
                if (!cl.allowSE() && !cl.allowES()) continue;
                if (!cl.isVehicleAllowed(vt, unlock_bigbike_freeway)) continue;
                if (layer_filter == RoadLayerFilter::ElevatedOnly && !cl.isElevated()) continue;
                if (layer_filter == RoadLayerFilter::SurfaceOnly && cl.isElevated()) continue;

                const auto& nu = nodes_[cl.u_node];
                const auto& nv = nodes_[cl.v_node];
                const double vx = static_cast<double>(nv.x - nu.x);
                const double vy = static_cast<double>(nv.y - nu.y);
                const double l2 = vx * vx + vy * vy;
                const double t = (l2 > 1e-6) ? std::clamp(((x_m - nu.x) * vx + (y_m - nu.y) * vy) / l2, 0.0, 1.0) : 0.0;
                const double px = nu.x + t * vx;
                const double py = nu.y + t * vy;
                const double dist = std::hypot(x_m - px, y_m - py);
                if (dist > max_search_radius_m) continue;

                RoadSnapResult sr{};
                sr.global_link_id = gl_id;
                sr.mesh_id = cl.mesh_id;
                sr.local_link_id = cl.local_link_id;
                sr.link_length_m = cl.length_m;
                sr.projected_pt = {px, py};
                sr.distance_m = dist;
                sr.fraction_along_link = t;
                sr.snapped_forward_se = cl.allowSE();
                cands.push_back(sr);
            }
        }
    }
    std::sort(cands.begin(), cands.end(), [](const RoadSnapResult& a, const RoadSnapResult& b) {
        return a.distance_m < b.distance_m;
    });
    if (cands.size() > max_candidates) cands.resize(max_candidates);
    return cands;
}

// ============================================================================
// v1.0.22 Integrated MAP Datasets:
// NET/rpcost.ini, SignpostInfo.dat, LaneT.dat, RealImage.dat, RoadkillInfo.dat,
// HSRInfo.dat, and network.dbz subfiles (net.highway, net.rno/rnoname, net.extra,
// net.ipc, net.group).
// ============================================================================

void RoadNetwork::loadRpcostConfig(const std::filesystem::path& path) {
    rpcost_ = RpcostConfig{};
    std::ifstream ifs(path);
    if (!ifs.is_open()) return;

    auto trim = [](std::string& s) {
        size_t b = 0;
        while (b < s.size() && (s[b] == ' ' || s[b] == '\t' || s[b] == '\r' || s[b] == '\n')) ++b;
        size_t e = s.size();
        while (e > b && (s[e - 1] == ' ' || s[e - 1] == '\t' || s[e - 1] == '\r' || s[e - 1] == '\n')) --e;
        s = s.substr(b, e - b);
    };

    std::string line;
    bool any = false;
    while (std::getline(ifs, line)) {
        if (const size_t c1 = line.find("//"); c1 != std::string::npos) line.erase(c1);
        if (const size_t c2 = line.find('#'); c2 != std::string::npos) line.erase(c2);
        const size_t eq = line.find('=');
        if (eq == std::string::npos) continue;
        std::string key = line.substr(0, eq);
        std::string val = line.substr(eq + 1);
        trim(key);
        trim(val);
        if (key.empty() || val.empty()) continue;

        const float fval = std::strtof(val.c_str(), nullptr);
        if (key == "turn_cost") { rpcost_.turn_cost_sec = fval; any = true; }
        else if (key == "uturn_cost") { rpcost_.uturn_cost_sec = fval; any = true; }
        else if (key == "reroute_uturn_cost_dist") { rpcost_.reroute_uturn_cost_dist_m = fval; any = true; }
        else if (key == "reroute_uturn_cost_add") { rpcost_.reroute_uturn_cost_add_sec = fval; any = true; }
        else if (key == "add_cost_freeway_exit") { rpcost_.add_cost_freeway_exit_sec = fval; any = true; }
        else if (key == "add_cost_enter_service_area") { rpcost_.add_cost_enter_service_area_sec = fval; any = true; }
        else if (key == "heuristic_speed") { rpcost_.heuristic_speed_kmh = fval; any = true; }
        else if (key == "heuristic_speed_bicycle_scooter") { rpcost_.heuristic_speed_scooter_kmh = fval; any = true; }
        else if (key == "no_highway_mode_highway_speed") { rpcost_.no_highway_mode_speed_kmh = fval; any = true; }
    }
    rpcost_.loaded_from_file = any;
}

void RoadNetwork::loadSignposts(const std::filesystem::path& path) {
    signposts_.clear();
    signposts_by_first_state_.clear();
    MappedFile mf;
    if (!mf.open(path) || mf.size() < 48) return;
    const uint8_t* p = mf.data();
    if (std::memcmp(p, "CITUS SIGNPOST", 14) != 0) return;

    uint32_t hdr_sz = 0, data_off = 0, rec_cnt = 0, str_off = 0;
    std::memcpy(&hdr_sz, p + 20, 4);
    std::memcpy(&data_off, p + 32, 4);
    std::memcpy(&rec_cnt, p + 36, 4);
    std::memcpy(&str_off, p + 40, 4);

    const size_t rec_base = static_cast<size_t>(hdr_sz) + static_cast<size_t>(data_off);
    const size_t str_base = static_cast<size_t>(hdr_sz) + static_cast<size_t>(str_off);
    if (rec_cnt == 0 || rec_base + static_cast<size_t>(rec_cnt) * 40u > mf.size() || str_base + 16u > mf.size()) {
        return;
    }

    uint32_t scnt = 0, shdr = 0, sdata_off = 0;
    std::memcpy(&scnt, p + str_base + 4, 4);
    std::memcpy(&shdr, p + str_base + 8, 4);
    std::memcpy(&sdata_off, p + str_base + 12, 4);
    const size_t offs_base = str_base + shdr;
    const size_t pool_base = offs_base + static_cast<size_t>(scnt) * 4u;
    if (scnt == 0 || pool_base > mf.size()) return;
    const size_t pool_len = mf.size() - pool_base;

    // v1.0.23 Fix (Bug #87): SignpostInfo.dat string indices are strictly 1-based (0 = none, 1..scnt -> pool[idx-1])!
    auto decodeStr = [&](uint32_t idx1) -> std::string {
        if (idx1 == 0 || idx1 > scnt) return {};
        const uint32_t idx = idx1 - 1u;
        uint32_t a = 0, b = static_cast<uint32_t>(pool_len);
        std::memcpy(&a, p + offs_base + static_cast<size_t>(idx) * 4u, 4);
        if (idx + 1u < scnt) {
            std::memcpy(&b, p + offs_base + static_cast<size_t>(idx + 1u) * 4u, 4);
        }
        if (a >= b || b > pool_len) return {};
        std::string s = FourKzVfs::utf16leToUtf8(p + pool_base + a, b - a, true);
        while (!s.empty() && (s.back() == ' ' || s.back() == '\0')) s.pop_back();
        size_t lead = 0;
        while (lead < s.size() && s[lead] == ' ') ++lead;
        if (lead > 0) s.erase(0, lead);
        // Replace Naviking multi-line '&' and '|' separators with clean Taiwan signboard middle dot "・"
        for (size_t pos = 0; pos < s.size(); ) {
            if (s[pos] == '&' || s[pos] == '|') {
                s.replace(pos, 1, "\xE3\x83\xBB");
                pos += 3;
            } else {
                ++pos;
            }
        }
        return s;
    };

    signposts_.reserve(rec_cnt);
    signposts_by_first_state_.reserve(rec_cnt);
    for (uint32_t i = 0; i < rec_cnt; ++i) {
        const uint8_t* rec = p + rec_base + static_cast<size_t>(i) * 40u;
        uint32_t u[10]{};
        std::memcpy(u, rec, 40);

        SignpostEntry entry{};
        entry.sign_type = u[9];
        const uint32_t lo_idx = u[8] & 0xFFFFu;
        const uint32_t hi_idx = (u[8] >> 16) & 0xFFFFu;
        entry.destination_text = decodeStr(lo_idx);
        if (hi_idx > 0) {
            entry.exit_label = decodeStr(hi_idx);
        }
        if (entry.destination_text.empty() && entry.exit_label.empty()) continue;

        bool valid = true;
        for (int k = 0; k < 8; ++k) {
            if (u[k] == 0) break;
            // Verified empirically on Taiwan MAP: bit31==1 means SE forward (allowSE), bit31==0 means ES reverse!
            const bool is_se = (u[k] & 0x80000000u) != 0;
            const uint32_t mesh_i = (u[k] >> 16) & 0x7FFFu;
            const uint32_t lid = u[k] & 0xFFFFu;
            if (mesh_i >= meshes_.size() || lid >= meshes_[mesh_i].link_count) {
                valid = false;
                break;
            }
            const uint32_t gl = meshes_[mesh_i].global_link_base + lid;
            entry.states.push_back((gl << 1) | (is_se ? 0u : 1u));
        }
        if (!valid || entry.states.empty()) continue;

        const uint32_t idx = static_cast<uint32_t>(signposts_.size());
        const uint32_t first_st = entry.states.front();
        signposts_.push_back(std::move(entry));
        signposts_by_first_state_[first_st].push_back(idx);
    }
}

std::optional<SignpostMatch> RoadNetwork::findSignpostForRouteStep(
    const std::vector<uint32_t>& state_seq, size_t step_idx) const {
    if (signposts_by_first_state_.empty() || step_idx == 0 || step_idx >= state_seq.size()) {
        return std::nullopt;
    }

    // Probe approach window [max(0, step_idx-3) .. step_idx] for SignpostInfo.dat sequences spanning step_idx
    const size_t min_p = (step_idx >= 3u) ? (step_idx - 3u) : 0u;
    const SignpostEntry* best = nullptr;
    size_t best_len = 0;

    for (size_t p_idx = min_p; p_idx <= step_idx; ++p_idx) {
        const uint32_t st0 = state_seq[p_idx];
        auto it = signposts_by_first_state_.find(st0);
        if (it == signposts_by_first_state_.end()) continue;

        for (uint32_t sp_idx : it->second) {
            const auto& sp = signposts_[sp_idx];
            if (sp.states.size() < 2) continue;
            if (p_idx + sp.states.size() > state_seq.size()) continue;
            // Ensure this signpost sequence actually spans across step_idx (entry -> exit)
            if (p_idx + sp.states.size() <= step_idx) continue;
            bool match = true;
            for (size_t k = 1; k < sp.states.size(); ++k) {
                if ((state_seq[p_idx + k] >> 1) != (sp.states[k] >> 1)) {
                    match = false;
                    break;
                }
            }
            if (match && sp.states.size() > best_len) {
                best = &sp;
                best_len = sp.states.size();
            }
        }
    }

    if (best != nullptr) {
        SignpostMatch out{};
        out.exit_label = best->exit_label;
        out.destination_text = best->destination_text;
        if (!out.exit_label.empty() && !out.destination_text.empty()) {
            out.combined_text = out.exit_label + "\xEF\xBD\x9C" + out.destination_text; // "｜"
        } else {
            out.combined_text = !out.destination_text.empty() ? out.destination_text : out.exit_label;
        }
        const uint8_t raw_t = static_cast<uint8_t>(best->sign_type & 0xFFu);
        const auto& cl = links_[state_seq[step_idx] >> 1];
        const auto& prev_cl = links_[state_seq[step_idx - 1] >> 1];
        if (cl.frc == 0 || prev_cl.frc == 0 || raw_t == 1u || raw_t == 3u) {
            out.board_style = 1; // Freeway Green
        } else if (cl.frc == 1 || prev_cl.frc == 1 || raw_t == 2u) {
            out.board_style = 2; // Expressway Blue/Red
        } else {
            out.board_style = 3; // Arterial Blue
        }
        return out;
    }
    return std::nullopt;
}

void RoadNetwork::loadLaneTemplates(const std::filesystem::path& path) {
    lane_templates_.clear();
    MappedFile mf;
    if (!mf.open(path) || mf.size() < 48) return;
    const uint8_t* p = mf.data();
    uint32_t cnt = 0;
    std::memcpy(&cnt, p + 0, 4);
    if (cnt == 0 || 48ull + static_cast<uint64_t>(cnt) * 24ull > mf.size()) return;

    lane_templates_.resize(cnt);
    for (uint32_t i = 0; i < cnt; ++i) {
        uint16_t h[12]{};
        std::memcpy(h, p + 48u + static_cast<size_t>(i) * 24u, 24);
        LaneTemplateEntry e{};
        // Note: h[0] is template category code; actual lane count is count of non-zero arrow slots (matching h[10]+h[11]).
        uint8_t actual_lanes = 0;
        for (int k = 0; k < 8; ++k) {
            e.arrows[k] = h[1 + k];
            if (h[1 + k] != 0) actual_lanes = static_cast<uint8_t>(k + 1);
        }
        e.lane_count = actual_lanes;
        lane_templates_[i] = e;
    }
}

std::vector<uint16_t> RoadNetwork::resolveLaneArrowMasks(
    uint8_t lane_count, uint8_t recommended_mask, uint8_t maneuver_raw) const {
    const uint8_t total = std::min<uint8_t>(lane_count, 6u);
    if (total < 2u || recommended_mask == 0u) return {};

    // Canonical direction bits: 0x02=Straight, 0x08=Right, 0x20=Left, 0x80=UTurn
    uint16_t turn_bit = 0x02u;
    switch (maneuver_raw) {
        case 2: case 3: case 4: case 10: turn_bit = 0x08u; break; // Right / Ramp Right
        case 5: case 6: case 7: case 13: turn_bit = 0x20u; break; // Left / Ramp Left
        case 8: turn_bit = 0x80u; break;                          // U-Turn
        default: turn_bit = 0x02u; break;
    }

    // Deterministic clean fallback (authentic per-lane arrows are now supplied directly by LaneCon.dbz!)
    std::vector<uint16_t> out(total, 0x02u);
    for (uint8_t idx = 0; idx < total; ++idx) {
        if ((recommended_mask & static_cast<uint8_t>(1u << idx)) != 0) {
            out[idx] = turn_bit;
        }
    }
    return out;
}

void RoadNetwork::loadRealImages(const std::filesystem::path& path) {
    real_images_.clear();
    real_image_record_count_ = 0;
    MappedFile mf;
    if (!mf.open(path) || mf.size() < 132) return;
    const uint8_t* p = mf.data();
    const size_t cnt = mf.size() / 132u;
    real_image_record_count_ = cnt;

    auto readAscii28 = [](const uint8_t* ptr) -> std::string {
        char buf[29]{};
        std::memcpy(buf, ptr, 28);
        return std::string(buf);
    };

    for (size_t i = 0; i < cnt; ++i) {
        const uint8_t* rec = p + i * 132u;
        double rx = 0.0, ry = 0.0;
        std::memcpy(&rx, rec + 100, 8);
        std::memcpy(&ry, rec + 108, 8);
        // Guard against legacy Citus Korea TM stub coordinates (y ~ 238k..623k) colliding with Taiwan links!
        if (rx < 100000.0 || rx > 400000.0 || ry < 2000000.0 || ry > 2900000.0) {
            continue;
        }
        uint32_t m1 = 0, l1 = 0, m2 = 0, l2 = 0;
        std::memcpy(&m1, rec + 84, 4);
        std::memcpy(&l1, rec + 88, 4);
        std::memcpy(&m2, rec + 92, 4);
        std::memcpy(&l2, rec + 96, 4);
        if (m1 >= meshes_.size() || l1 >= meshes_[m1].link_count ||
            m2 >= meshes_.size() || l2 >= meshes_[m2].link_count) {
            continue;
        }
        const uint32_t in_gl = meshes_[m1].global_link_base + l1;
        const uint32_t out_gl = meshes_[m2].global_link_base + l2;
        const uint64_t key = (static_cast<uint64_t>(in_gl) << 32) | static_cast<uint64_t>(out_gl);

        RealImageMatch m{};
        m.day_png = readAscii28(rec + 0);
        m.overlay_png = readAscii28(rec + 28);
        m.night_png = readAscii28(rec + 56);
        if (!m.day_png.empty() || !m.night_png.empty()) {
            real_images_.emplace(key, std::move(m));
        }
    }
}

std::optional<RealImageMatch> RoadNetwork::findRealImage(uint32_t in_global_link, uint32_t out_global_link) const {
    if (real_images_.empty()) return std::nullopt;
    const uint64_t key = (static_cast<uint64_t>(in_global_link) << 32) | static_cast<uint64_t>(out_global_link);
    if (auto it = real_images_.find(key); it != real_images_.end()) {
        return it->second;
    }
    return std::nullopt;
}

void RoadNetwork::loadRoadkillZones(const std::filesystem::path& path) {
    roadkill_zones_.clear();
    roadkill_by_state_.clear();
    MappedFile mf;
    if (!mf.open(path) || mf.size() < 40) return;
    const uint8_t* p = mf.data();
    if (std::memcmp(p, "KWT ROADKILL", 12) != 0) return;

    uint32_t data_off = 0, rec_cnt = 0;
    std::memcpy(&data_off, p + 32, 4);
    std::memcpy(&rec_cnt, p + 36, 4);
    if (rec_cnt == 0 || static_cast<size_t>(data_off) + static_cast<size_t>(rec_cnt) * 28u > mf.size()) {
        return;
    }

    roadkill_zones_.reserve(rec_cnt);
    for (uint32_t i = 0; i < rec_cnt; ++i) {
        const uint8_t* rec = p + data_off + static_cast<size_t>(i) * 28u;
        uint32_t id = 0, pid = 0;
        float x = 0.0f, y = 0.0f, off_m = 0.0f;
        std::memcpy(&id, rec + 0, 4);
        std::memcpy(&x, rec + 4, 4);
        std::memcpy(&y, rec + 8, 4);
        std::memcpy(&pid, rec + 12, 4);
        std::memcpy(&off_m, rec + 16, 4);

        const bool is_es = (pid & 0x80000000u) != 0;
        const uint32_t mesh_i = (pid >> 16) & 0x7FFFu;
        const uint32_t lid = pid & 0xFFFFu;
        if (mesh_i >= meshes_.size() || lid >= meshes_[mesh_i].link_count) continue;
        const uint32_t gl = meshes_[mesh_i].global_link_base + lid;

        const uint32_t idx = static_cast<uint32_t>(roadkill_zones_.size());
        roadkill_zones_.push_back({id, x, y, gl, !is_es, off_m});
        const uint32_t st = (gl << 1) | (is_es ? 1u : 0u);
        roadkill_by_state_[st].push_back(idx);
    }
}

std::optional<RoadkillMatch> RoadNetwork::findRoadkillAhead(
    uint32_t start_link_id, bool forward_se, double fraction_along_link, double lookahead_m) const {
    if (roadkill_by_state_.empty() || start_link_id >= links_.size()) return std::nullopt;

    uint32_t cur_gl = start_link_id;
    bool cur_se = forward_se;
    double accum_m = 0.0;
    std::unordered_set<uint32_t> vis;

    for (int hop = 0; hop < 10 && accum_m <= lookahead_m; ++hop) {
        const uint32_t st = (cur_gl << 1) | (cur_se ? 0u : 1u);
        if (!vis.insert(st).second) break;
        const auto& cl = links_[cur_gl];
        const double veh_frac = (hop == 0)
                                    ? (cur_se ? std::clamp(fraction_along_link, 0.0, 1.0)
                                              : std::clamp(1.0 - fraction_along_link, 0.0, 1.0))
                                    : 0.0;
        const double veh_dist = veh_frac * static_cast<double>(cl.length_m);

        if (auto it = roadkill_by_state_.find(st); it != roadkill_by_state_.end()) {
            double best_d = 1e9;
            uint32_t best_id = 0;
            for (uint32_t ridx : it->second) {
                const auto& rk = roadkill_zones_[ridx];
                const double d_on_link = static_cast<double>(rk.offset_m) - veh_dist;
                if (hop == 0 && d_on_link < -10.0) continue;
                const double total_d = std::max(1.0, accum_m + std::max(0.0, d_on_link));
                if (total_d <= lookahead_m && total_d < best_d) {
                    best_d = total_d;
                    best_id = rk.id;
                }
            }
            if (best_id != 0) return RoadkillMatch{best_id, best_d};
        }

        accum_m += (1.0 - veh_frac) * static_cast<double>(cl.length_m);
        if (accum_m > lookahead_m) break;

        const uint32_t head = cur_se ? cl.v_node : cl.u_node;
        const uint32_t tail = cur_se ? cl.u_node : cl.v_node;
        const double cur_brg = GeoProjection::planarBearingDeg(nodes_[tail].x, nodes_[tail].y,
                                                               nodes_[head].x, nodes_[head].y);
        const auto& nd = nodes_[head];
        uint32_t best_next = UINT32_MAX;
        bool best_se = true;
        double best_ang = 45.0;
        for (uint32_t ei = nd.adj_begin; ei < nd.adj_end; ++ei) {
            const auto& ed = adj_edges_[ei];
            if (ed.global_link_id == cur_gl) continue;
            const auto& ncl = links_[ed.global_link_id];
            if (!(ed.forward_se ? ncl.allowSE() : ncl.allowES())) continue;
            const double nbrg = GeoProjection::planarBearingDeg(nd.x, nd.y, nodes_[ed.to_node].x, nodes_[ed.to_node].y);
            const double ad = angleDiffDeg(cur_brg, nbrg);
            if (ad < best_ang) {
                best_ang = ad;
                best_next = ed.global_link_id;
                best_se = ed.forward_se;
            }
        }
        if (best_next == UINT32_MAX) break;
        cur_gl = best_next;
        cur_se = best_se;
    }
    return std::nullopt;
}

void RoadNetwork::loadHsrOpenShoulders(const std::filesystem::path& path) {
    hsr_schedules_.clear();
    hsr_zones_.clear();
    hsr_by_state_.clear();
    MappedFile mf;
    if (!mf.open(path) || mf.size() < 64) return;
    const uint8_t* p = mf.data();
    if (std::memcmp(p, "KWT HSR", 7) != 0) return;

    uint32_t t1_off = 0, t1_cnt = 0, t3_off = 0, t3_cnt = 0, t2_off = 0, t2_cnt = 0;
    std::memcpy(&t1_off, p + 32, 4);
    std::memcpy(&t1_cnt, p + 36, 4);
    std::memcpy(&t3_off, p + 40, 4);
    std::memcpy(&t3_cnt, p + 44, 4);
    std::memcpy(&t2_off, p + 48, 4);
    std::memcpy(&t2_cnt, p + 52, 4);

    if (static_cast<size_t>(t3_off) + static_cast<size_t>(t3_cnt) * 16u > mf.size() ||
        static_cast<size_t>(t2_off) + static_cast<size_t>(t2_cnt) * 76u > mf.size() ||
        static_cast<size_t>(t1_off) + static_cast<size_t>(t1_cnt) * 8u > mf.size()) {
        return;
    }

    hsr_schedules_.resize(t3_cnt);
    for (uint32_t i = 0; i < t3_cnt; ++i) {
        const uint8_t* r = p + t3_off + static_cast<size_t>(i) * 16u;
        uint32_t s_mmdd = 101, e_mmdd = 1231, packed_hhmm = 0, wflags = 0;
        std::memcpy(&s_mmdd, r + 0, 4);
        std::memcpy(&e_mmdd, r + 4, 4);
        std::memcpy(&packed_hhmm, r + 8, 4);
        std::memcpy(&wflags, r + 12, 4);
        hsr_schedules_[i] = {
            static_cast<uint16_t>(s_mmdd),
            static_cast<uint16_t>(e_mmdd),
            static_cast<uint16_t>(packed_hhmm & 0xFFFFu),
            static_cast<uint16_t>((packed_hhmm >> 16) & 0xFFFFu),
            wflags
        };
    }

    hsr_zones_.resize(t2_cnt);
    for (uint32_t i = 0; i < t2_cnt; ++i) {
        const uint8_t* r = p + t2_off + static_cast<size_t>(i) * 76u;
        HsrZoneEntry z{};
        std::memcpy(&z.id, r + 0, 4);
        std::memcpy(&z.speed_limit_kmh, r + 42, 2);
        std::memcpy(&z.length_m, r + 44, 4);
        std::memcpy(&z.sched_count, r + 64, 4);
        std::memcpy(&z.sched_start, r + 68, 4);
        if (z.speed_limit_kmh == 0 || z.speed_limit_kmh > 120) z.speed_limit_kmh = 60;
        hsr_zones_[i] = z;
    }

    hsr_by_state_.reserve(t1_cnt);
    for (uint32_t i = 0; i < t1_cnt; ++i) {
        const uint8_t* r = p + t1_off + static_cast<size_t>(i) * 8u;
        uint16_t lid = 0, mesh_dir = 0, zidx = 0;
        std::memcpy(&lid, r + 0, 2);
        std::memcpy(&mesh_dir, r + 2, 2);
        std::memcpy(&zidx, r + 4, 2);
        const bool is_es = (mesh_dir & 0x8000u) != 0;
        const uint16_t mesh_i = mesh_dir & 0x7FFFu;
        if (mesh_i >= meshes_.size() || lid >= meshes_[mesh_i].link_count || zidx >= hsr_zones_.size()) {
            continue;
        }
        const uint32_t gl = meshes_[mesh_i].global_link_base + lid;
        const uint32_t st = (gl << 1) | (is_es ? 1u : 0u);
        hsr_by_state_[st] = zidx;
    }
}

std::optional<OpenShoulderInfo> RoadNetwork::queryOpenShoulder(
    uint32_t global_link_id, bool forward_se, uint16_t mmdd, uint16_t hhmm, uint8_t weekday_bit) const {
    if (hsr_by_state_.empty() || global_link_id >= links_.size()) return std::nullopt;
    const uint32_t st = (global_link_id << 1) | (forward_se ? 0u : 1u);
    auto it = hsr_by_state_.find(st);
    if (it == hsr_by_state_.end()) return std::nullopt;

    const auto& z = hsr_zones_[it->second];
    OpenShoulderInfo out{};
    out.speed_limit_kmh = z.speed_limit_kmh;
    out.length_m = z.length_m;

    auto fmtHHMM = [](uint16_t v) -> std::string {
        char buf[8]{};
        std::snprintf(buf, sizeof(buf), "%02u:%02u", static_cast<unsigned>(v / 100u), static_cast<unsigned>(v % 100u));
        return std::string(buf);
    };

    for (uint32_t k = 0; k < z.sched_count; ++k) {
        const uint32_t si = z.sched_start + k;
        if (si >= hsr_schedules_.size()) break;
        const auto& sc = hsr_schedules_[si];
        const bool date_ok = (sc.start_mmdd <= sc.end_mmdd)
                                 ? (mmdd >= sc.start_mmdd && mmdd <= sc.end_mmdd)
                                 : (mmdd >= sc.start_mmdd || mmdd <= sc.end_mmdd);
        const bool time_ok = (sc.start_hhmm <= sc.end_hhmm)
                                 ? (hhmm >= sc.start_hhmm && hhmm <= sc.end_hhmm)
                                 : (hhmm >= sc.start_hhmm || hhmm <= sc.end_hhmm);
        const bool wday_ok = (sc.weekday_flags == 0u) || ((sc.weekday_flags & weekday_bit) != 0u) ||
                             ((sc.weekday_flags & 0x7Fu) == 0u);
        if (out.hours_label.empty() && sc.end_hhmm > 0) {
            out.hours_label = fmtHHMM(sc.start_hhmm) + "-" + fmtHHMM(sc.end_hhmm);
        }
        if (date_ok && time_ok && wday_ok) {
            out.is_open_now = true;
            out.hours_label = fmtHHMM(sc.start_hhmm) + "-" + fmtHHMM(sc.end_hhmm);
            break;
        }
    }
    return out;
}

void RoadNetwork::loadHighwayFacilities() {
    highway_facilities_.clear();
    highway_facilities_by_state_.clear();
    highway_facility_grid_.clear();
    if (!net_vfs_.hasSubfile("net.highway")) return;

    const auto sf = net_vfs_.subfileInfo("net.highway");
    if (sf.size < 16) return;
    std::vector<uint8_t> buf(sf.size);
    if (!net_vfs_.readBytes(sf.offset, buf.data(), buf.size())) return;

    uint32_t m_cnt = 0, rec_cnt = 0, bit_bytes = 0;
    std::memcpy(&m_cnt, buf.data() + 0, 4);
    std::memcpy(&rec_cnt, buf.data() + 4, 4);
    std::memcpy(&bit_bytes, buf.data() + 8, 4);
    const size_t midx_off = 12u + static_cast<size_t>(bit_bytes) * 2u;
    const size_t rec_off = midx_off + static_cast<size_t>(m_cnt + 1u) * 4u;
    if (rec_cnt == 0 || rec_off + static_cast<size_t>(rec_cnt) * 88u > buf.size()) return;

    highway_facilities_.reserve(rec_cnt);
    for (uint32_t i = 0; i < rec_cnt; ++i) {
        const uint8_t* r = buf.data() + rec_off + static_cast<size_t>(i) * 88u;
        HighwayFacilityEntry e{};
        std::memcpy(&e.x, r + 0, 4);
        std::memcpy(&e.y, r + 4, 4);
        e.name = FourKzVfs::utf16leToUtf8(r + 16, 64, true);
        while (!e.name.empty() && (e.name.back() == '\0' || e.name.back() == ' ')) e.name.pop_back();
        char cbuf[9]{};
        std::memcpy(cbuf, r + 80, 8);
        e.code = std::string(cbuf);
        if (e.name.empty()) continue;

        const uint32_t idx = static_cast<uint32_t>(highway_facilities_.size());
        const int32_t gx = e.x / 1000;
        const int32_t gy = e.y / 1000;
        highway_facility_grid_[makeGridKey(gx, gy)].push_back(idx);
        highway_facilities_.push_back(std::move(e));
    }
}

std::optional<HighwayFacilityMatch> RoadNetwork::findUpcomingHighwayFacility(
    uint32_t start_link_id, bool forward_se, double fraction_along_link, double lookahead_m) const {
    if (highway_facility_grid_.empty() || start_link_id >= links_.size()) return std::nullopt;

    uint32_t cur_gl = start_link_id;
    bool cur_se = forward_se;
    double accum_m = 0.0;
    std::unordered_set<uint32_t> vis;

    // Walk up to 25 highway mainline links ahead (<= lookahead_m) and find nearest exit/service-area node along corridor
    double best_dist = lookahead_m + 1.0;
    const HighwayFacilityEntry* best_fac = nullptr;

    for (int hop = 0; hop < 25 && accum_m <= lookahead_m; ++hop) {
        const uint32_t st = (cur_gl << 1) | (cur_se ? 0u : 1u);
        if (!vis.insert(st).second) break;
        const auto& cl = links_[cur_gl];
        const double veh_frac = (hop == 0)
                                    ? (cur_se ? std::clamp(fraction_along_link, 0.0, 1.0)
                                              : std::clamp(1.0 - fraction_along_link, 0.0, 1.0))
                                    : 0.0;
        const uint32_t head = cur_se ? cl.v_node : cl.u_node;
        const uint32_t tail = cur_se ? cl.u_node : cl.v_node;
        const auto& hnd = nodes_[head];
        const auto& tnd = nodes_[tail];
        const double link_rem_m = (1.0 - veh_frac) * static_cast<double>(cl.length_m);
        const double dist_to_head = accum_m + link_rem_m;

        if (dist_to_head >= 80.0 && dist_to_head < best_dist) {
            const int32_t gx = hnd.x / 1000;
            const int32_t gy = hnd.y / 1000;
            for (int32_t dx = -1; dx <= 1; ++dx) {
                for (int32_t dy = -1; dy <= 1; ++dy) {
                    auto it = highway_facility_grid_.find(makeGridKey(gx + dx, gy + dy));
                    if (it == highway_facility_grid_.end()) continue;
                    for (uint32_t fidx : it->second) {
                        const auto& f = highway_facilities_[fidx];
                        // Prefer exits/service areas (skip opposite-direction entries labeled "入口")
                        if (f.name.find("\xE5\x85\xA5\xE5\x8F\xA3") != std::string::npos) continue;
                        const double d_pt = std::hypot(static_cast<double>(f.x - hnd.x), static_cast<double>(f.y - hnd.y));
                        if (d_pt <= 120.0 && dist_to_head < best_dist) {
                            best_dist = dist_to_head;
                            best_fac = &f;
                        }
                    }
                }
            }
            if (best_fac != nullptr) break;
        }

        accum_m = dist_to_head;
        if (accum_m > lookahead_m) break;

        const double cur_brg = GeoProjection::planarBearingDeg(tnd.x, tnd.y, hnd.x, hnd.y);
        uint32_t best_next = UINT32_MAX;
        bool best_se = true;
        double best_ang = 40.0;
        for (uint32_t ei = hnd.adj_begin; ei < hnd.adj_end; ++ei) {
            const auto& ed = adj_edges_[ei];
            if (ed.global_link_id == cur_gl) continue;
            const auto& ncl = links_[ed.global_link_id];
            if (!(ed.forward_se ? ncl.allowSE() : ncl.allowES())) continue;
            if (ncl.frc > 1 || ncl.isRamp()) continue;
            const double nbrg = GeoProjection::planarBearingDeg(hnd.x, hnd.y, nodes_[ed.to_node].x, nodes_[ed.to_node].y);
            const double ad = angleDiffDeg(cur_brg, nbrg);
            if (ad < best_ang) {
                best_ang = ad;
                best_next = ed.global_link_id;
                best_se = ed.forward_se;
            }
        }
        if (best_next == UINT32_MAX) break;
        cur_gl = best_next;
        cur_se = best_se;
    }

    if (best_fac != nullptr) {
        return HighwayFacilityMatch{best_fac->name, best_fac->code, best_dist};
    }
    return std::nullopt;
}

void RoadNetwork::loadRouteNumbers(uint32_t total_links) {
    link_rno_code_.clear();
    link_rno_name_idx_.clear();
    rno_names_.clear();

    if (net_vfs_.hasSubfile("net.rnoname")) {
        const auto sf = net_vfs_.subfileInfo("net.rnoname");
        if (sf.size >= 16) {
            std::vector<uint8_t> buf(sf.size);
            if (net_vfs_.readBytes(sf.offset, buf.data(), buf.size())) {
                uint32_t cnt = 0;
                std::memcpy(&cnt, buf.data() + 4, 4);
                const size_t offs_end = 12u + static_cast<size_t>(cnt + 1u) * 4u;
                if (cnt > 0 && offs_end <= buf.size()) {
                    rno_names_.resize(cnt);
                    for (uint32_t i = 0; i < cnt; ++i) {
                        uint32_t a = 0, b = 0;
                        std::memcpy(&a, buf.data() + 12u + static_cast<size_t>(i) * 4u, 4);
                        std::memcpy(&b, buf.data() + 12u + static_cast<size_t>(i + 1u) * 4u, 4);
                        if (a < b && b <= buf.size()) {
                            rno_names_[i] = FourKzVfs::utf16leToUtf8(buf.data() + a, b - a, true);
                        }
                    }
                }
            }
        }
    }

    if (net_vfs_.hasSubfile("net.rno")) {
        const auto sf = net_vfs_.subfileInfo("net.rno");
        if (sf.size >= static_cast<uint64_t>(total_links) * 2ull) {
            link_rno_code_.resize(total_links);
            net_vfs_.readBytes(sf.offset, link_rno_code_.data(), static_cast<size_t>(total_links) * 2u);
        }
    }
    if (net_vfs_.hasSubfile("net.rnonameidx")) {
        const auto sf = net_vfs_.subfileInfo("net.rnonameidx");
        if (sf.size >= static_cast<uint64_t>(total_links) * 2ull) {
            link_rno_name_idx_.resize(total_links);
            net_vfs_.readBytes(sf.offset, link_rno_name_idx_.data(), static_cast<size_t>(total_links) * 2u);
        }
    }
}

std::string RoadNetwork::linkRouteNumberBadge(uint32_t global_link_id) const {
    if (global_link_id >= links_.size() || global_link_id >= link_rno_name_idx_.size()) return {};
    const uint16_t nidx = link_rno_name_idx_[global_link_id];
    if (nidx == 0 || nidx >= rno_names_.size() || rno_names_[nidx].empty()) return {};
    const std::string& raw = rno_names_[nidx];
    const auto& cl = links_[global_link_id];
    // Prefix appropriately if raw is pure digits / branch (e.g. "1" -> "國道1號", "64" -> "台64線", "106" -> "市道106線")
    if (!raw.empty() && raw[0] >= '0' && raw[0] <= '9') {
        if (cl.frc == 0) return "\xE5\x9C\x8B\xE9\x81\x93" + raw + "\xE8\x99\x9F"; // 國道X號
        if (cl.frc == 1 || cl.frc == 2) return "\xE5\x8F\xB0" + raw + "\xE7\xB7\x9A"; // 台X線
        if (cl.frc <= 4) return "\xE5\xB8\x82\xE9\x81\x93" + raw + "\xE7\xB7\x9A"; // 市道X線
    }
    return raw;
}

void RoadNetwork::loadNetExtra() {
    extra_height_limits_.clear();
    extra_weight_limits_.clear();
    extra_td_speeds_.clear();
    if (!net_vfs_.hasSubfile("net.extra")) return;

    const auto sf = net_vfs_.subfileInfo("net.extra");
    if (sf.size < 16) return;
    std::vector<uint8_t> buf(sf.size);
    if (!net_vfs_.readBytes(sf.offset, buf.data(), buf.size())) return;

    uint32_t m_cnt = 0, rec_cnt = 0, bit_bytes = 0;
    std::memcpy(&m_cnt, buf.data() + 0, 4);
    std::memcpy(&rec_cnt, buf.data() + 4, 4);
    std::memcpy(&bit_bytes, buf.data() + 8, 4);
    const size_t midx_off = 12u + static_cast<size_t>(bit_bytes) * 2u;
    const size_t rec_off = midx_off + static_cast<size_t>(m_cnt + 1u) * 4u;
    const size_t tail_off = rec_off + static_cast<size_t>(rec_cnt) * 16u;
    if (rec_cnt == 0 || tail_off > buf.size()) return;

    extra_height_limits_.reserve(5000);
    const size_t m_limit = std::min<size_t>(m_cnt, meshes_.size());
    for (size_t mi = 0; mi < m_limit; ++mi) {
        uint32_t s_idx = 0, e_idx = 0;
        std::memcpy(&s_idx, buf.data() + midx_off + mi * 4u, 4);
        std::memcpy(&e_idx, buf.data() + midx_off + (mi + 1u) * 4u, 4);
        if (e_idx > rec_cnt) e_idx = rec_cnt;
        for (uint32_t ri = s_idx; ri < e_idx; ++ri) {
            const uint8_t* r = buf.data() + rec_off + static_cast<size_t>(ri) * 16u;
            uint16_t raw_lid = 0, etype = 0;
            float val = 0.0f;
            std::memcpy(&raw_lid, r + 0, 2);
            std::memcpy(&etype, r + 2, 2);
            std::memcpy(&val, r + 4, 4);
            const uint8_t btype = static_cast<uint8_t>(etype & 0xFFu);
            if (btype == 4u) {
                // Reverse-engineered from libKwEngine.so network_io_kwt::net_extra_get_now_td_speed:
                // bit0 of raw_lid is direction (0=SE, 1=ES), bits 1..15 are local_link_id;
                // +4 is float speed km/h, +8 is sub_type (3 or 4), +12 is 1-based td_idx, +14 is weekday mask.
                const uint16_t lid = static_cast<uint16_t>(raw_lid >> 1);
                const bool fwd_se = ((raw_lid & 1u) == 0u);
                if (lid < meshes_[mi].link_count && val >= 10.0f && val <= 130.0f) {
                    uint32_t sub = 0;
                    uint16_t td_idx = 0, wday_mask = 0x7Fu;
                    std::memcpy(&sub, r + 8, 4);
                    std::memcpy(&td_idx, r + 12, 2);
                    std::memcpy(&wday_mask, r + 14, 2);
                    if (sub == 3u || sub == 4u) {
                        TimeDomainSpeedOverride ov{};
                        ov.global_link_id = meshes_[mi].global_link_base + lid;
                        ov.forward_se = fwd_se;
                        ov.speed_kmh = static_cast<uint8_t>(std::clamp<int>(static_cast<int>(std::lround(val)), 10, 120));
                        ov.weekday_mask = (wday_mask != 0u) ? wday_mask : 0x7Fu;
                        if (td_idx > 0u && tail_off + static_cast<size_t>(td_idx - 1u) * 8u + 8u <= buf.size()) {
                            int16_t td[4]{};
                            std::memcpy(td, buf.data() + tail_off + static_cast<size_t>(td_idx - 1u) * 8u, 8);
                            ov.start_mmdd = static_cast<uint16_t>(std::max<int16_t>(101, td[0]));
                            ov.end_mmdd = static_cast<uint16_t>(std::max<int16_t>(101, td[1]));
                            ov.start_hhmm = static_cast<uint16_t>(std::max<int16_t>(0, td[2]));
                            ov.end_hhmm = static_cast<uint16_t>(std::max<int16_t>(0, td[3]));
                        }
                        extra_td_speeds_.push_back(ov);
                    }
                }
                continue;
            }
            if (raw_lid >= meshes_[mi].link_count) continue;
            const uint32_t gl = meshes_[mi].global_link_base + raw_lid;
            if (etype == 1u && val >= 1.5f && val <= 6.5f) {
                extra_height_limits_.emplace_back(gl, val);
            } else if (etype == 2u && val >= 1.0f && val <= 60.0f) {
                extra_weight_limits_.emplace_back(gl, val);
            }
        }
    }

    std::sort(extra_td_speeds_.begin(), extra_td_speeds_.end(), [](const auto& a, const auto& b) {
        return a.global_link_id < b.global_link_id;
    });
    extra_td_speeds_.shrink_to_fit();

    auto sortCompact = [](std::vector<std::pair<uint32_t, float>>& vec) {
        std::stable_sort(vec.begin(), vec.end(), [](const auto& a, const auto& b) {
            return a.first < b.first;
        });
        size_t w = 0;
        for (size_t i = 0; i < vec.size(); ++i) {
            if (w > 0 && vec[w - 1].first == vec[i].first) {
                vec[w - 1].second = vec[i].second;
            } else {
                vec[w++] = vec[i];
            }
        }
        vec.resize(w);
        vec.shrink_to_fit();
    };
    sortCompact(extra_height_limits_);
    sortCompact(extra_weight_limits_);
}

float RoadNetwork::linkHeightLimitMeters(uint32_t global_link_id) const noexcept {
    auto it = std::lower_bound(
        extra_height_limits_.begin(), extra_height_limits_.end(), global_link_id,
        [](const std::pair<uint32_t, float>& entry, uint32_t key) {
            return entry.first < key;
        });
    if (it != extra_height_limits_.end() && it->first == global_link_id) {
        return it->second;
    }
    return 0.0f;
}

void RoadNetwork::loadIpcAndGroup(uint32_t total_links) {
    ipc_bits_se_.clear();
    ipc_bits_es_.clear();
    link_groups_.clear();

    const size_t bit_bytes = (static_cast<size_t>(total_links) + 7u) / 8u;
    if (net_vfs_.hasSubfile("net.ipc")) {
        const auto sf = net_vfs_.subfileInfo("net.ipc");
        if (sf.size >= bit_bytes * 2u) {
            ipc_bits_se_.resize(bit_bytes);
            ipc_bits_es_.resize(bit_bytes);
            net_vfs_.readBytes(sf.offset, ipc_bits_se_.data(), bit_bytes);
            net_vfs_.readBytes(sf.offset + bit_bytes, ipc_bits_es_.data(), bit_bytes);
        }
    }
    if (net_vfs_.hasSubfile("net.group")) {
        const auto sf = net_vfs_.subfileInfo("net.group");
        if (sf.size >= total_links) {
            link_groups_.resize(total_links);
            net_vfs_.readBytes(sf.offset, link_groups_.data(), total_links);
        }
    }
}

uint8_t RoadNetwork::linkGroupId(uint32_t global_link_id) const noexcept {
    return (global_link_id < link_groups_.size()) ? link_groups_[global_link_id] : 0u;
}

bool RoadNetwork::hasIpcFlag(uint32_t global_link_id, bool forward_se) const noexcept {
    const auto& bits = forward_se ? ipc_bits_se_ : ipc_bits_es_;
    const size_t byte_i = global_link_id >> 3;
    if (byte_i >= bits.size()) return false;
    return (bits[byte_i] & static_cast<uint8_t>(1u << (global_link_id & 7u))) != 0;
}

// ============================================================================
// v1.0.29 (Req #67): Offline Traffic Database (LocationTb.dat + net.roadid + net.extra)
// ============================================================================

uint8_t RoadNetwork::classifyTrafficLOS(uint8_t speed_kmh, uint8_t max_speed_kmh, uint8_t frc) noexcept {
    // Exact reverse-engineered formula from libKwEngine.so `_Z11TPEG_GetLOSiii` (0x558e14):
    //   0=Unknown, 1=Smooth, 3=Moderate, 4=Slow, 5=Congested
    if (speed_kmh < 1u) return 0u;
    const int spd = static_cast<int>(speed_kmh);
    const int mx = std::max<int>(20, static_cast<int>(max_speed_kmh));
    if (frc <= 1u) {
        if (spd >= (mx * 80) / 100) return 1u;
        if (spd >= (mx * 60) / 100) return 3u;
        if (spd >= (mx * 30) / 100) return 4u;
        return 5u;
    }
    if (frc == 2u) {
        if (spd >= 40) return 1u;
        if (spd >= 30) return 3u;
        if (spd >= 20) return 4u;
        return 5u;
    }
    if (spd >= (mx * 60) / 100) return 1u;
    if (spd >= (mx * 40) / 100) return 3u;
    if (spd >= (mx * 20) / 100) return 4u;
    return 5u;
}

void RoadNetwork::loadOfflineTrafficDb(const std::filesystem::path& location_tb_path, uint32_t total_links) {
    traffic_corridor_meta_.clear();
    traffic_grid_.clear();
    traffic_corridor_count_ = 0;
    traffic_monitored_links_ = 0;

    if (total_links == 0 || !net_vfs_.hasSubfile("net.roadid")) return;
    MappedFile lt;
    if (!lt.open(location_tb_path) || lt.size() < 8) return;

    uint32_t ver = 0, cnt = 0;
    std::memcpy(&ver, lt.data() + 0, 4);
    std::memcpy(&cnt, lt.data() + 4, 4);
    if (cnt == 0 || 8ull + static_cast<uint64_t>(cnt) * 20ull > lt.size()) return;

    const auto rid_sf = net_vfs_.subfileInfo("net.roadid");
    const size_t part0_bytes = static_cast<size_t>(total_links) * 4u;
    if (rid_sf.size < part0_bytes) return;

    // Temporary map road_id -> global_link_id (freed immediately on return to keep RAM lean!)
    std::vector<uint32_t> link_rids(total_links);
    if (!net_vfs_.readBytes(rid_sf.offset, link_rids.data(), part0_bytes)) return;
    std::unordered_map<uint32_t, uint32_t> rid_to_gl;
    rid_to_gl.reserve(total_links);
    for (uint32_t gl = 0; gl < total_links; ++gl) {
        if (link_rids[gl] != 0u) {
            rid_to_gl[link_rids[gl]] = gl;
        }
    }
    link_rids.clear();
    link_rids.shrink_to_fit();

    traffic_corridor_meta_.assign(total_links, 0u);
    traffic_corridor_count_ = cnt;

    // Taiwan major metro core hubs (TWD97 Easting, Northing, Core Radius m, Metro Radius m)
    struct MetroHub { double cx, cy, r_core, r_metro; };
    static constexpr MetroHub kMetroHubs[] = {
        {303500.0, 2770500.0,  9500.0, 20000.0}, // 台北 / 新北核心
        {280500.0, 2765000.0,  6000.0, 14000.0}, // 桃園 / 中壢
        {247000.0, 2743000.0,  5500.0, 12000.0}, // 新竹 / 竹科
        {216500.0, 2673000.0,  8000.0, 17000.0}, // 台中核心
        {169000.0, 2544500.0,  6000.0, 13000.0}, // 台南核心
        {179500.0, 2504000.0,  8000.0, 16500.0}  // 高雄核心
    };

    auto computeMetroTier = [&](uint32_t gl) noexcept -> uint8_t {
        if (gl >= links_.size()) return 0u;
        const auto& cl = links_[gl];
        if (cl.u_node >= nodes_.size() || cl.v_node >= nodes_.size()) return 0u;
        const double mx = 0.5 * (static_cast<double>(nodes_[cl.u_node].x) + static_cast<double>(nodes_[cl.v_node].x));
        const double my = 0.5 * (static_cast<double>(nodes_[cl.u_node].y) + static_cast<double>(nodes_[cl.v_node].y));
        uint8_t tier = 0u;
        for (const auto& h : kMetroHubs) {
            const double d2 = (mx - h.cx) * (mx - h.cx) + (my - h.cy) * (my - h.cy);
            if (d2 <= h.r_core * h.r_core) {
                tier = 3u;
                break;
            }
            if (d2 <= h.r_metro * h.r_metro) {
                tier = std::max<uint8_t>(tier, 2u);
            }
        }
        if (tier == 0u && (cl.frc <= 1u || cl.hasTrafficLightSE() || cl.hasTrafficLightES())) {
            tier = 1u;
        }
        return tier;
    };

    for (uint32_t i = 0; i < cnt; ++i) {
        uint32_t loc_id = 0, n_items = 0, o0 = 0, o1 = 0, o2 = 0;
        const uint8_t* ep = lt.data() + 8 + static_cast<size_t>(i) * 20u;
        std::memcpy(&loc_id, ep + 0, 4);
        std::memcpy(&n_items, ep + 4, 4);
        std::memcpy(&o0, ep + 8, 4);
        std::memcpy(&o1, ep + 12, 4);
        std::memcpy(&o2, ep + 16, 4);
        (void)o0;
        if (n_items < 2u) continue;

        const uint8_t corridor_bucket = static_cast<uint8_t>(((loc_id * 2654435761u) >> 28) & 0x0Fu);
        auto walkSeg = [&](uint32_t off) {
            if (off == 0u || off >= lt.size()) return;
            size_t p = off;
            for (uint32_t s = 0; s + 1u < n_items && p + 4u <= lt.size(); ++s) {
                int32_t rcnt = 0;
                std::memcpy(&rcnt, lt.data() + p, 4);
                p += 4u;
                if (rcnt < 0 || p + static_cast<size_t>(rcnt) * 4u > lt.size()) break;
                for (int32_t k = 0; k < rcnt; ++k) {
                    int32_t srid = 0;
                    std::memcpy(&srid, lt.data() + p + static_cast<size_t>(k) * 4u, 4);
                    if (srid == 0) continue;
                    const bool fwd_se = (srid > 0);
                    const uint32_t rid = static_cast<uint32_t>(srid > 0 ? srid : -srid);
                    auto it = rid_to_gl.find(rid);
                    if (it == rid_to_gl.end()) continue;
                    const uint32_t gl = it->second;
                    uint8_t& meta = traffic_corridor_meta_[gl];
                    const uint8_t dir_bit = fwd_se ? 0x01u : 0x02u;
                    if ((meta & 0x03u) == 0u) {
                        const uint8_t tier = computeMetroTier(gl);
                        meta = static_cast<uint8_t>(dir_bit | ((tier & 0x03u) << 2) | (corridor_bucket << 4));
                    } else {
                        meta |= dir_bit;
                    }
                }
                p += static_cast<size_t>(rcnt) * 4u;
            }
        };
        walkSeg(o1);
        walkSeg(o2);
    }

    // Build compact 1km spatial grid for monitored FRC <= 4 links (fast sub-ms MVT traffic layer!)
    for (uint32_t gl = 0; gl < total_links; ++gl) {
        if ((traffic_corridor_meta_[gl] & 0x03u) == 0u) continue;
        ++traffic_monitored_links_;
        const auto& cl = links_[gl];
        if (cl.frc > 4u || cl.u_node >= nodes_.size() || cl.v_node >= nodes_.size()) continue;
        const auto& nu = nodes_[cl.u_node];
        const auto& nv = nodes_[cl.v_node];
        const int32_t min_gx = std::min(nu.x, nv.x) / 1000;
        const int32_t max_gx = std::max(nu.x, nv.x) / 1000;
        const int32_t min_gy = std::min(nu.y, nv.y) / 1000;
        const int32_t max_gy = std::max(nu.y, nv.y) / 1000;
        for (int32_t gx = min_gx; gx <= max_gx; ++gx) {
            for (int32_t gy = min_gy; gy <= max_gy; ++gy) {
                const int64_t key = (static_cast<int64_t>(gx) << 32) | static_cast<uint32_t>(gy);
                traffic_grid_[key].push_back(gl);
            }
        }
    }
}

TrafficLinkStatus RoadNetwork::queryOfflineTraffic(
    uint32_t global_link_id, bool forward_se,
    uint16_t mmdd, uint16_t hhmm, uint8_t weekday_bit) const noexcept {
    TrafficLinkStatus out{};
    if (global_link_id >= links_.size()) return out;
    const auto& cl = links_[global_link_id];
    uint8_t posted = forward_se ? cl.speed_se : cl.speed_es;
    if (posted == 0u) posted = std::max<uint8_t>(cl.speed_se, cl.speed_es);
    if (posted < 20u) posted = (cl.frc == 0u) ? 100u : (cl.frc == 1u ? 70u : 50u);
    out.freeflow_kmh = posted;

    // 1. Check exact net.extra (btype==4) time-domain speed override if present
    if (!extra_td_speeds_.empty()) {
        auto it = std::lower_bound(
            extra_td_speeds_.begin(), extra_td_speeds_.end(), global_link_id,
            [](const TimeDomainSpeedOverride& ov, uint32_t key) { return ov.global_link_id < key; });
        for (; it != extra_td_speeds_.end() && it->global_link_id == global_link_id; ++it) {
            if (it->forward_se != forward_se) continue;
            if ((it->weekday_mask & weekday_bit) == 0u) continue;
            const bool date_ok = (it->start_mmdd <= it->end_mmdd)
                                     ? (mmdd >= it->start_mmdd && mmdd <= it->end_mmdd)
                                     : (mmdd >= it->start_mmdd || mmdd <= it->end_mmdd);
            const bool time_ok = (it->start_hhmm <= it->end_hhmm)
                                     ? (hhmm >= it->start_hhmm && hhmm < it->end_hhmm)
                                     : (hhmm >= it->start_hhmm || hhmm < it->end_hhmm);
            if (date_ok && time_ok && it->speed_kmh > 0u) {
                out.is_monitored = true;
                out.speed_kmh = it->speed_kmh;
                out.los = classifyTrafficLOS(out.speed_kmh, posted, cl.frc);
                return out;
            }
        }
    }

    // 2. Query LocationTb.dat TMC/VD monitored corridor table
    if (global_link_id >= traffic_corridor_meta_.size()) return out;
    const uint8_t meta = traffic_corridor_meta_[global_link_id];
    const uint8_t dir_bit = forward_se ? 0x01u : 0x02u;
    if ((meta & dir_bit) == 0u) {
        return out; // Not in LocationTb.dat monitored corridor
    }

    out.is_monitored = true;
    const uint8_t metro_tier = static_cast<uint8_t>((meta >> 2) & 0x03u); // 0=rural .. 3=core metro
    const uint8_t bucket = static_cast<uint8_t>((meta >> 4) & 0x0Fu);     // 0..15 cohesive corridor profile

    const int hour = static_cast<int>(hhmm / 100u);
    const int minute = static_cast<int>(hhmm % 100u);
    const double tod = static_cast<double>(hour) + static_cast<double>(minute) / 60.0;
    const bool is_weekend = ((weekday_bit & 0x41u) != 0u); // bit0=Sun(0x01), bit6=Sat(0x40)

    // Compute smooth Taiwan time-of-day congestion intensity [0.0 = free-flow .. 1.0 = peak rush]
    auto bell = [](double x, double center, double half_width) noexcept -> double {
        const double z = (x - center) / half_width;
        return std::exp(-0.5 * z * z);
    };

    double demand = 0.0;
    if (!is_weekend) {
        // Weekday: Morning peak (07:30-09:30, center 08:20), Lunch (12:15), Evening peak (17:15-19:45, center 18:15)
        const double am = 0.92 * bell(tod, 8.35, 0.80);
        const double noon = 0.36 * bell(tod, 12.30, 1.00);
        const double pm = 1.00 * bell(tod, 18.25, 0.95);
        demand = std::max({am, noon, pm});
    } else {
        // Weekend: Late morning outing (11:00) & Afternoon/Evening return (16:30)
        const double late_am = 0.52 * bell(tod, 11.15, 1.25);
        const double aft = 0.68 * bell(tod, 16.50, 1.65);
        demand = std::max(late_am, aft);
    }

    // Late night / early dawn (22:30 - 06:00) is always clean free-flow
    if (tod >= 22.5 || tod <= 6.0 || demand < 0.14) {
        out.speed_kmh = posted;
        out.los = 1u;
        return out;
    }

    // Weight by metro density, road class, ramp/signal bottleneck & cohesive corridor profile
    double tier_weight = 0.0;
    switch (metro_tier) {
        case 3u: tier_weight = 1.00; break; // Core Taipei / Taichung / Kaohsiung / Taoyuan / Hsinchu / Tainan
        case 2u: tier_weight = 0.72; break; // Greater metro commuter ring
        case 1u: tier_weight = 0.36; break; // Intercity freeway / signalized highway
        default: tier_weight = 0.12; break; // Rural highway
    }

    // Corridor-level directional & bottleneck variation (keeps entire LocationTb corridor cohesive, NOT speckled!)
    // Roughly 45% of metro corridors show noticeable slowdown at peak; 20% hit heavy congestion; rest stay smooth.
    const double corridor_sensitivity = 0.45 + (static_cast<double>((bucket + (forward_se ? 3u : 9u)) & 0x0Fu) / 15.0) * 0.75;
    double bottleneck_bonus = 0.0;
    if (cl.isRamp()) bottleneck_bonus += 0.14;
    if (forward_se ? cl.hasTrafficLightSE() : cl.hasTrafficLightES()) bottleneck_bonus += 0.08;
    if (cl.frc == 1u) bottleneck_bonus += 0.07; // Urban elevated expressways choke readily at rush hour

    const double congestion = std::clamp(demand * tier_weight * corridor_sensitivity + bottleneck_bonus * demand, 0.0, 0.92);

    // Map congestion index -> speed ratio relative to posted speed
    //   congestion < 0.30 -> 0.85..1.00 (Smooth LOS 1)
    //   congestion 0.30..0.58 -> 0.55..0.75 (Moderate LOS 3)
    //   congestion 0.58..0.80 -> 0.32..0.52 (Slow LOS 4)
    //   congestion > 0.80 -> 0.18..0.30 (Congested LOS 5)
    double speed_ratio = 1.0;
    if (congestion > 0.28) {
        speed_ratio = std::clamp(1.0 - (congestion - 0.12) * 0.96, 0.18, 0.95);
    }
    const uint8_t eff_spd = static_cast<uint8_t>(std::clamp<int>(
        static_cast<int>(std::lround(static_cast<double>(posted) * speed_ratio)), 8, static_cast<int>(posted)));
    out.speed_kmh = eff_spd;
    out.los = classifyTrafficLOS(eff_spd, posted, cl.frc);
    return out;
}

std::vector<uint32_t> RoadNetwork::collectTrafficLinksInTwd97Box(const Twd97Box& box, int zoom) const {
    std::vector<uint32_t> out;
    if (traffic_grid_.empty()) return out;
    const uint8_t max_frc = (zoom >= 13) ? 4u : 1u;
    const int32_t min_gx = static_cast<int32_t>(std::floor(box.min_x / 1000.0));
    const int32_t max_gx = static_cast<int32_t>(std::floor(box.max_x / 1000.0));
    const int32_t min_gy = static_cast<int32_t>(std::floor(box.min_y / 1000.0));
    const int32_t max_gy = static_cast<int32_t>(std::floor(box.max_y / 1000.0));

    std::unordered_set<uint32_t> seen;
    seen.reserve(512);
    for (int32_t gx = min_gx; gx <= max_gx; ++gx) {
        for (int32_t gy = min_gy; gy <= max_gy; ++gy) {
            const int64_t key = (static_cast<int64_t>(gx) << 32) | static_cast<uint32_t>(gy);
            auto it = traffic_grid_.find(key);
            if (it == traffic_grid_.end()) continue;
            for (uint32_t gl : it->second) {
                if (links_[gl].frc > max_frc) continue;
                if (!seen.insert(gl).second) continue;
                const auto& nu = nodes_[links_[gl].u_node];
                const auto& nv = nodes_[links_[gl].v_node];
                if (std::max(nu.x, nv.x) < box.min_x || std::min(nu.x, nv.x) > box.max_x ||
                    std::max(nu.y, nv.y) < box.min_y || std::min(nu.y, nv.y) > box.max_y) {
                    continue;
                }
                out.push_back(gl);
            }
        }
    }
    return out;
}

} // namespace nkmap
