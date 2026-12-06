#include "NKMapCore/RoadNetwork.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <numeric>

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
} // namespace

void RoadNetwork::close() {
    loaded_ = false;
    spatial_grid_.clear();
    junction_images_.clear();
    hook_turn_keys_.clear();
    prohibited_turns_.clear();
    adj_edges_.clear();
    nodes_.clear();
    links_.clear();
    meshes_.clear();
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
    if (!mf.open(path) || mf.size() < 2928) return false;
    const uint8_t* p = mf.data();
    uint32_t ver = 0, cnt = 0;
    std::memcpy(&ver, p + 0, 4);
    std::memcpy(&cnt, p + 4, 4);
    if (ver != 250 || cnt == 0) return false;

    // Bug #2 Fix: Verified Entryinfo.dat record table starts at offset 2856 (10,680 x 72-byte records).
    // Each record holds a full ordered sequence pids[0..N-1] (NO 0x80000000 direction bit!) ending at the split exit link.
    size_t rec_base = 2856;
    if (rec_base + static_cast<size_t>(cnt) * 72 > mf.size()) {
        size_t probe = (mf.size() > static_cast<size_t>(cnt) * 72) ? (mf.size() - static_cast<size_t>(cnt) * 72) : 2856;
        while (probe < mf.size() && (p[probe] == 0xFF || p[probe] == 0x00)) ++probe;
        rec_base = probe;
    }

    junction_images_.reserve(cnt);
    for (uint32_t ri = 0; ri < cnt; ++ri) {
        const size_t off = rec_base + static_cast<size_t>(ri) * 72;
        if (off + 72 > mf.size()) break;

        char name_buf[33]{};
        std::memcpy(name_buf, p + off, 32);
        std::string img_name(name_buf);
        if (img_name.empty()) continue;

        uint32_t raw_pids[10]{};
        std::memcpy(raw_pids, p + off + 32, 40);
        std::vector<uint32_t> seq;
        seq.reserve(10);
        for (int k = 0; k < 10; ++k) {
            if (raw_pids[k] == 0xFFFFFFFFu || raw_pids[k] == 0u) break;
            seq.push_back(raw_pids[k] & 0x7FFFFFFFu);
        }
        if (seq.size() < 2) continue;

        // Index ONLY by the final split transition (pids[N-2] -> pids[N-1]), NEVER by shared approach prefixes!
        const uint64_t final_pair_key =
            (static_cast<uint64_t>(seq[seq.size() - 2]) << 32) | seq[seq.size() - 1];
        junction_images_[final_pair_key].push_back({std::move(img_name), std::move(seq)});
    }
    return !junction_images_.empty();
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

    loaded_ = true;
    return true;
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

bool RoadNetwork::isTurnProhibited(uint32_t in_global_link, uint32_t out_global_link, uint32_t /*via_node*/) const noexcept {
    const uint64_t key = (static_cast<uint64_t>(in_global_link) << 32) | out_global_link;
    return prohibited_turns_.find(key) != prohibited_turns_.end();
}

std::optional<RoadSnapResult> RoadNetwork::snapToRoad(
    double x_m, double y_m, VehicleType vt, RoadLayerFilter layer_filter,
    double max_search_radius_m, std::optional<double> heading_deg, bool unlock_bigbike_freeway) const {
    if (!loaded_) return std::nullopt;
    const int32_t cx = static_cast<int32_t>(std::floor(x_m / 1000.0));
    const int32_t cy = static_cast<int32_t>(std::floor(y_m / 1000.0));

    auto angleDiff = [](double a, double b) noexcept -> double {
        return std::abs(std::fmod(a - b + 540.0, 360.0) - 180.0);
    };

    double best_score = max_search_radius_m + 200.0;
    RoadSnapResult best{};
    bool found = false;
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

                // Generous bounding box pre-check (accounts for curved mountain hairpins up to half link length)
                const double pad = max_search_radius_m + static_cast<double>(cl.length_m) * 0.55;
                const double min_bx = std::min(nodes_[cl.u_node].x, nodes_[cl.v_node].x) - pad;
                const double max_bx = std::max(nodes_[cl.u_node].x, nodes_[cl.v_node].x) + pad;
                const double min_by = std::min(nodes_[cl.u_node].y, nodes_[cl.v_node].y) - pad;
                const double max_by = std::max(nodes_[cl.u_node].y, nodes_[cl.v_node].y) + pad;
                if (x_m < min_bx || x_m > max_bx || y_m < min_by || y_m > max_by) continue;

                // DEF-01 fix: Project onto actual multi-vertex road polyline (net.g) instead of straight chord!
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

                // Bug #5 Fix: Detect genuine parallel elevated + surface roads within 30m:
                // Must be aligned with travel heading (<= 45 deg when heading is known) so crossing under a
                // perpendicular bridge or driving on a surface fast/slow boulevard NEVER falsely triggers [高架 ⇅ 平面]!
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

                if (layer_filter == RoadLayerFilter::ElevatedOnly && !cl.isElevated()) continue;
                if (layer_filter == RoadLayerFilter::SurfaceOnly && cl.isElevated()) continue;

                // Heading disambiguation across divided boulevards & one-way carriageways
                bool chosen_se = cl.allowSE();
                double chosen_hdg = chosen_se ? best_seg_brg_se : std::fmod(best_seg_brg_se + 180.0, 360.0);
                double heading_penalty_m = 0.0;

                if (heading_deg.has_value()) {
                    const double hdg = *heading_deg;
                    const double brg_se = best_seg_brg_se;
                    const double brg_es = std::fmod(best_seg_brg_se + 180.0, 360.0);
                    double err_se = cl.allowSE() ? angleDiff(hdg, brg_se) : 999.0;
                    double err_es = cl.allowES() ? angleDiff(hdg, brg_es) : 999.0;

                    if (err_es < err_se) {
                        chosen_se = false;
                        chosen_hdg = brg_es;
                    } else {
                        chosen_se = true;
                        chosen_hdg = brg_se;
                    }
                    const double min_err = std::min(err_se, err_es);
                    if (min_err > 95.0) {
                        // Opposite-direction one-way carriageway: heavy 85m penalty prevents median jump!
                        heading_penalty_m = 85.0;
                    } else {
                        // Mild tie-breaker favoring aligned road over perpendicular cross-street at intersections
                        heading_penalty_m = (min_err / 90.0) * 14.0;
                    }
                }

                const double score = dist + heading_penalty_m;
                if (score < best_score) {
                    best_score = score;
                    best.global_link_id = gl_id;
                    best.projected_pt = best_pt;
                    best.distance_m = dist;
                    best.fraction_along_link = (total_poly_len > 1e-3)
                                                   ? std::clamp(best_arc_before / total_poly_len, 0.0, 1.0)
                                                   : 0.0;
                    best.snapped_forward_se = chosen_se;
                    best.road_heading_deg = chosen_hdg;
                    found = true;
                }
            }
        }
    }
    if (!found) return std::nullopt;
    best.has_parallel_elevated_or_surface = (seen_elevated_near && seen_surface_near);
    return best;
}

} // namespace nkmap
