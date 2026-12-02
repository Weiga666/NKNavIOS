#include "NKMapCore/Router.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <limits>
#include <queue>

namespace nkmap {

namespace {

constexpr float kInf = std::numeric_limits<float>::infinity();

inline double angleDiffDeg(double a, double b) noexcept {
    return std::abs(std::fmod(a - b + 540.0, 360.0) - 180.0);
}

// Thread-local generation-stamped workspace for Directed-Edge Bidirectional A* (DEF-02):
// State ID `s = (global_link_id << 1) | (forward_se ? 0u : 1u)`.
// Eliminates O(N) zero-fill overhead per route while guaranteeing thread-safe concurrent routing!
struct EdgeAStarWorkspace {
    uint32_t gen = 1;
    std::vector<uint32_t> seen_f;
    std::vector<uint32_t> seen_b;
    std::vector<float> g_f;
    std::vector<float> g_b;
    std::vector<uint32_t> parent_f;
    std::vector<uint32_t> parent_b;
    std::vector<uint8_t> closed_f;
    std::vector<uint8_t> closed_b;

    void prepare(size_t num_states) {
        if (seen_f.size() < num_states) {
            seen_f.assign(num_states, 0);
            seen_b.assign(num_states, 0);
            g_f.resize(num_states, kInf);
            g_b.resize(num_states, kInf);
            parent_f.resize(num_states, UINT32_MAX);
            parent_b.resize(num_states, UINT32_MAX);
            closed_f.resize(num_states, 0);
            closed_b.resize(num_states, 0);
        }
        ++gen;
        if (gen == 0) {
            std::fill(seen_f.begin(), seen_f.end(), 0u);
            std::fill(seen_b.begin(), seen_b.end(), 0u);
            gen = 1;
        }
    }

    inline float getGf(uint32_t s) const noexcept { return (seen_f[s] == gen) ? g_f[s] : kInf; }
    inline float getGb(uint32_t s) const noexcept { return (seen_b[s] == gen) ? g_b[s] : kInf; }
    inline bool isClosedF(uint32_t s) const noexcept { return (seen_f[s] == gen) && (closed_f[s] != 0); }
    inline bool isClosedB(uint32_t s) const noexcept { return (seen_b[s] == gen) && (closed_b[s] != 0); }

    inline void setF(uint32_t s, float cost, uint32_t par) noexcept {
        seen_f[s] = gen;
        g_f[s] = cost;
        parent_f[s] = par;
        closed_f[s] = 0;
    }

    inline void setB(uint32_t s, float cost, uint32_t par) noexcept {
        seen_b[s] = gen;
        g_b[s] = cost;
        parent_b[s] = par;
        closed_b[s] = 0;
    }
};

// Slices a TWD97 polyline between arc-length fractions [f0, f1] (where 0 <= f0 <= f1 <= 1)
std::vector<Twd97Coord> slicePolylineSubrange(const std::vector<Twd97Coord>& poly, double f0, double f1) {
    if (poly.size() < 2) return poly;
    double total = 0.0;
    std::vector<double> cum(poly.size(), 0.0);
    for (size_t i = 0; i + 1 < poly.size(); ++i) {
        total += GeoProjection::planarDistance(poly[i].x, poly[i].y, poly[i + 1].x, poly[i + 1].y);
        cum[i + 1] = total;
    }
    if (total < 1e-3) return {poly.front(), poly.back()};

    const double d0 = std::clamp(f0, 0.0, 1.0) * total;
    const double d1 = std::clamp(f1, 0.0, 1.0) * total;
    auto interpAt = [&](double target_d) -> Twd97Coord {
        for (size_t i = 0; i + 1 < poly.size(); ++i) {
            if (target_d <= cum[i + 1] || i + 2 == poly.size()) {
                const double seg = cum[i + 1] - cum[i];
                const double t = (seg > 1e-6) ? std::clamp((target_d - cum[i]) / seg, 0.0, 1.0) : 0.0;
                return {poly[i].x + t * (poly[i + 1].x - poly[i].x),
                        poly[i].y + t * (poly[i + 1].y - poly[i].y)};
            }
        }
        return poly.back();
    };

    std::vector<Twd97Coord> out;
    out.push_back(interpAt(d0));
    for (size_t i = 1; i + 1 < poly.size(); ++i) {
        if (cum[i] > d0 + 0.05 && cum[i] < d1 - 0.05) {
            out.push_back(poly[i]);
        }
    }
    out.push_back(interpAt(d1));
    return out;
}

} // namespace

double Router::edgeCostSeconds(const CompactLink& cl, bool forward_se, const RouteOptions& opts) const noexcept {
    uint8_t spd = forward_se ? cl.speed_se : cl.speed_es;
    if (spd == 0) spd = std::max<uint8_t>(cl.speed_se, cl.speed_es);
    if (spd < 15) spd = 30;
    if (opts.vehicle == VehicleType::Scooter && spd > 70) {
        spd = 65; // Realistic white-plate scooter cruise cap
    }

    const double speed_mps = static_cast<double>(spd) * (1000.0 / 3600.0);
    double cost = static_cast<double>(cl.length_m) / speed_mps;

    if (opts.avoid_tolls && cl.frc == 0) {
        cost *= 6.0;
    }
    if (opts.avoid_narrow_alleys && cl.width_dm <= 1 && cl.frc >= 5) {
        cost *= 2.8;
    }

    const bool has_tl = forward_se ? cl.hasTrafficLightSE() : cl.hasTrafficLightES();
    if (has_tl) {
        cost += opts.fewer_traffic_lights ? 28.0 : 8.0;
    }
    return cost;
}

RouteResult Router::computeRoute(Wgs84Coord origin, Wgs84Coord destination, const RouteOptions& opts) const {
    const auto t0 = std::chrono::steady_clock::now();
    RouteResult res;
    res.vehicle = opts.vehicle;
    if (!net_.isOpen()) return res;

    const auto orig_twd = GeoProjection::wgs84ToTwd97(origin.lon, origin.lat);
    const auto dest_twd = GeoProjection::wgs84ToTwd97(destination.lon, destination.lat);

    const std::optional<double> hdg_opt = opts.has_origin_heading
                                              ? std::optional<double>(opts.origin_heading_deg)
                                              : std::nullopt;
    const auto s_snap = net_.snapToRoad(
        orig_twd.x, orig_twd.y, opts.vehicle, opts.start_layer, 500.0, hdg_opt, opts.unlock_bigbike_freeway);
    // For short-hop destinations (< 800m), propagate start_layer & heading hint if very close to same corridor
    const bool short_hop = GeoProjection::planarDistance(orig_twd.x, orig_twd.y, dest_twd.x, dest_twd.y) < 800.0;
    auto e_snap = net_.snapToRoad(
        dest_twd.x, dest_twd.y, opts.vehicle,
        short_hop ? opts.start_layer : RoadLayerFilter::Auto,
        500.0,
        short_hop ? hdg_opt : std::nullopt,
        opts.unlock_bigbike_freeway);
    if (!s_snap || !e_snap) return res;

    // Stacked double-deck freeway guard (e.g. 汐五高架 above 國道1號): if destination also lies within 12m
    // ahead along `s_snap->global_link_id`, stay on `s_snap->global_link_id` instead of jumping decks!
    if (short_hop && e_snap->global_link_id != s_snap->global_link_id) {
        const auto spoly = net_.linkPolyline(s_snap->global_link_id);
        double total_l = 0.0, best_d2 = 1e18, best_arc = 0.0, acc = 0.0;
        for (size_t k = 0; k + 1 < spoly.size(); ++k) {
            const double vx = spoly[k + 1].x - spoly[k].x, vy = spoly[k + 1].y - spoly[k].y;
            const double l2 = vx * vx + vy * vy, sl = std::sqrt(l2);
            const double t = (l2 > 1e-6) ? std::clamp(((dest_twd.x - spoly[k].x) * vx + (dest_twd.y - spoly[k].y) * vy) / l2, 0.0, 1.0) : 0.0;
            const double dx = dest_twd.x - (spoly[k].x + t * vx), dy = dest_twd.y - (spoly[k].y + t * vy);
            if (dx * dx + dy * dy < best_d2) { best_d2 = dx * dx + dy * dy; best_arc = acc + t * sl; }
            acc += sl;
            total_l += sl;
        }
        if (best_d2 <= 12.0 * 12.0 && total_l > 1e-3) {
            e_snap->global_link_id = s_snap->global_link_id;
            e_snap->fraction_along_link = std::clamp(best_arc / total_l, 0.0, 1.0);
        }
    }

    const uint32_t s_gl = s_snap->global_link_id;
    const uint32_t e_gl = e_snap->global_link_id;
    const auto& s_link = net_.link(s_gl);
    const auto& e_link = net_.link(e_gl);

    // ------------------------------------------------------------------------
    // DEF-02 Fix Part 1: Direct Same-Link Origin & Destination Fast Path
    // ------------------------------------------------------------------------
    if (s_gl == e_gl) {
        const double sf = s_snap->fraction_along_link;
        const double ef = e_snap->fraction_along_link;
        const bool can_direct_se = s_link.allowSE() && (sf <= ef + 1e-4);
        const bool can_direct_es = s_link.allowES() && (sf >= ef - 1e-4);

        if (can_direct_se || can_direct_es) {
            const bool go_se = can_direct_se && (!can_direct_es || (ef - sf) >= (sf - ef));
            auto poly = net_.linkPolyline(s_gl);
            std::vector<Twd97Coord> sub;
            if (go_se) {
                sub = slicePolylineSubrange(poly, sf, std::max(sf, ef));
            } else {
                std::reverse(poly.begin(), poly.end());
                sub = slicePolylineSubrange(poly, 1.0 - sf, std::max(1.0 - sf, 1.0 - ef));
            }

            const double frac_span = std::abs(ef - sf);
            res.link_ids.push_back(s_gl);
            for (const auto& p : sub) {
                res.geometry.push_back(GeoProjection::twd97ToWgs84(p.x, p.y));
            }
            res.total_distance_m = static_cast<double>(s_link.length_m) * frac_span;
            res.total_duration_sec = edgeCostSeconds(s_link, go_se, opts) * frac_span;
            const std::string rname = net_.roadName(s_link.rname_idx);
            res.steps.push_back({ManeuverType::Depart, rname, {}, res.total_distance_m, res.total_duration_sec,
                                 res.geometry.front(), 0u, 900001u, s_link.isElevated(), s_link.isTunnel()});
            res.steps.push_back({ManeuverType::Arrive, rname, {}, 0.0, 0.0,
                                 res.geometry.back(), static_cast<uint32_t>(res.geometry.size() - 1),
                                 900016u, false, false});
            res.success = true;
            const auto t1 = std::chrono::steady_clock::now();
            res.compute_time_ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
            return res;
        }
    }

    // ------------------------------------------------------------------------
    // DEF-02 Fix Part 2: Directed-Edge State Bidirectional A*
    // Resolves all No-Left-Turn P-Turn / Jug-Handle loops & reverse-start bugs!
    // ------------------------------------------------------------------------
    const size_t num_links = net_.linkCount();
    const size_t num_states = num_links * 2;
    static thread_local EdgeAStarWorkspace ws;
    ws.prepare(num_states);

    const double max_mps = (opts.vehicle == VehicleType::Scooter) ? (80.0 / 3.6) : (115.0 / 3.6);
    auto h_fwd = [&](uint32_t node_id) -> float {
        const auto& nd = net_.node(node_id);
        return static_cast<float>(std::hypot(nd.x - dest_twd.x, nd.y - dest_twd.y) / max_mps);
    };
    auto h_bwd = [&](uint32_t node_id) -> float {
        const auto& nd = net_.node(node_id);
        return static_cast<float>(std::hypot(nd.x - orig_twd.x, nd.y - orig_twd.y) / max_mps);
    };

    auto fullStateCost = [&](uint32_t state) noexcept -> float {
        const uint32_t gl = state >> 1;
        const bool se = ((state & 1u) == 0);
        const auto& cl = net_.link(gl);
        float c = static_cast<float>(edgeCostSeconds(cl, se, opts));
        if (opts.vehicle == VehicleType::Scooter && net_.hasHookTurn(cl.mesh_id, cl.local_link_id, se)) {
            c += 25.0f;
        }
        return c;
    };

    using PQItem = std::pair<float, uint32_t>;
    std::priority_queue<PQItem, std::vector<PQItem>, std::greater<PQItem>> pq_f, pq_b;

    // Seed forward directed edges on s_link with exact fractional distance + heading alignment
    const auto s_poly = net_.linkPolyline(s_gl);
    const double s_brg_se = (s_poly.size() >= 2)
        ? GeoProjection::planarBearingDeg(s_poly.front().x, s_poly.front().y, s_poly.back().x, s_poly.back().y)
        : 0.0;

    if (s_link.allowSE()) {
        const uint32_t st_se = (s_gl << 1) | 0u;
        float init_cost = static_cast<float>((1.0 - s_snap->fraction_along_link) * edgeCostSeconds(s_link, true, opts));
        if (opts.has_origin_heading && angleDiffDeg(opts.origin_heading_deg, s_brg_se) > 105.0) {
            init_cost += 45.0f; // U-turn penalty against vehicle heading
        }
        ws.setF(st_se, init_cost, UINT32_MAX);
        pq_f.push({init_cost + h_fwd(s_link.v_node), st_se});
    }
    if (s_link.allowES()) {
        const uint32_t st_es = (s_gl << 1) | 1u;
        const double s_brg_es = std::fmod(s_brg_se + 180.0, 360.0);
        float init_cost = static_cast<float>(s_snap->fraction_along_link * edgeCostSeconds(s_link, false, opts));
        if (opts.has_origin_heading && angleDiffDeg(opts.origin_heading_deg, s_brg_es) > 105.0) {
            init_cost += 45.0f;
        }
        ws.setF(st_es, init_cost, UINT32_MAX);
        pq_f.push({init_cost + h_fwd(s_link.u_node), st_es});
    }

    // Seed backward directed edges on e_link (only if s_gl != e_gl; if s_gl == e_gl on one-way wraparound,
    // seed predecessors of e_link so forward must genuinely loop around the block!)
    const auto& adj = net_.adjEdges();
    auto seedBackwardEdge = [&](uint32_t st, float cost_to_dest, uint32_t tail_node) {
        ws.setB(st, cost_to_dest, UINT32_MAX);
        pq_b.push({cost_to_dest + h_bwd(tail_node), st});
    };

    if (s_gl != e_gl) {
        if (e_link.allowSE()) {
            const uint32_t et_se = (e_gl << 1) | 0u;
            const float c = static_cast<float>(e_snap->fraction_along_link * edgeCostSeconds(e_link, true, opts));
            seedBackwardEdge(et_se, c, e_link.u_node);
        }
        if (e_link.allowES()) {
            const uint32_t et_es = (e_gl << 1) | 1u;
            const float c = static_cast<float>((1.0 - e_snap->fraction_along_link) * edgeCostSeconds(e_link, false, opts));
            seedBackwardEdge(et_es, c, e_link.v_node);
        }
    } else {
        // Same-link wraparound on a one-way street (destination is behind us on a one-way link):
        // expand one hop backward from e_link's entry node
        const bool se_only = e_link.allowSE();
        const uint32_t entry_node = se_only ? e_link.u_node : e_link.v_node;
        const float tail_rem = static_cast<float>(
            (se_only ? e_snap->fraction_along_link : (1.0 - e_snap->fraction_along_link)) *
            edgeCostSeconds(e_link, se_only, opts));
        const auto& nd = net_.node(entry_node);
        for (uint32_t ei = nd.adj_begin; ei < nd.adj_end; ++ei) {
            const auto& ed = adj[ei];
            if (ed.global_link_id == e_gl) continue;
            const auto& pcl = net_.link(ed.global_link_id);
            const bool real_se = !ed.forward_se;
            if (!(real_se ? pcl.allowSE() : pcl.allowES())) continue;
            if (!pcl.isVehicleAllowed(opts.vehicle, opts.unlock_bigbike_freeway)) continue;
            if (net_.isTurnProhibited(ed.global_link_id, e_gl, entry_node)) continue;
            const uint32_t pst = (ed.global_link_id << 1) | (real_se ? 0u : 1u);
            seedBackwardEdge(pst, fullStateCost(pst) + tail_rem, ed.to_node);
        }
    }

    float best_total = kInf;
    uint32_t meet_state = UINT32_MAX;

    auto tryUpdateMeet = [&](uint32_t st) noexcept {
        const float gf = ws.getGf(st);
        const float gb = ws.getGb(st);
        if (gf < kInf && gb < kInf) {
            // Both gf and gb include traversing directed state `st` once -> subtract fullStateCost(st)
            const float total = std::max(0.0f, gf + gb - fullStateCost(st));
            if (total < best_total) {
                best_total = total;
                meet_state = st;
            }
        }
    };

    while (!pq_f.empty() && !pq_b.empty()) {
        if (meet_state != UINT32_MAX && pq_f.top().first + pq_b.top().first >= best_total + 20.0f) {
            break;
        }

        // 1. Expand Forward Directed Edge `st_u`
        {
            const auto [f_est, st_u] = pq_f.top();
            pq_f.pop();
            if (!ws.isClosedF(st_u)) {
                ws.closed_f[st_u] = 1;
                tryUpdateMeet(st_u);

                const uint32_t in_gl = st_u >> 1;
                const bool in_se = ((st_u & 1u) == 0);
                const auto& in_cl = net_.link(in_gl);
                const uint32_t head_node = in_se ? in_cl.v_node : in_cl.u_node;
                const float base_g = ws.getGf(st_u);
                const auto& nd = net_.node(head_node);

                for (uint32_t ei = nd.adj_begin; ei < nd.adj_end; ++ei) {
                    const auto& ed = adj[ei];
                    const uint32_t out_gl = ed.global_link_id;
                    if (out_gl == in_gl) continue; // Disallow immediate mid-node U-turn bounce
                    const auto& out_cl = net_.link(out_gl);
                    if (!(ed.forward_se ? out_cl.allowSE() : out_cl.allowES())) continue;
                    if (!out_cl.isVehicleAllowed(opts.vehicle, opts.unlock_bigbike_freeway)) continue;
                    if (net_.isTurnProhibited(in_gl, out_gl, head_node)) continue;

                    const uint32_t st_next = (out_gl << 1) | (ed.forward_se ? 0u : 1u);
                    const float cand = base_g + fullStateCost(st_next);
                    if (cand < ws.getGf(st_next)) {
                        ws.setF(st_next, cand, st_u);
                        pq_f.push({cand + h_fwd(ed.to_node), st_next});
                        tryUpdateMeet(st_next);
                    }
                }
            }
        }

        // 2. Expand Backward Directed Edge `st_v`
        if (!pq_b.empty()) {
            const auto [b_est, st_v] = pq_b.top();
            pq_b.pop();
            if (!ws.isClosedB(st_v)) {
                ws.closed_b[st_v] = 1;
                tryUpdateMeet(st_v);

                const uint32_t out_gl = st_v >> 1;
                const bool out_se = ((st_v & 1u) == 0);
                const auto& out_cl = net_.link(out_gl);
                const uint32_t tail_node = out_se ? out_cl.u_node : out_cl.v_node;
                const float base_gb = ws.getGb(st_v);
                const auto& nd = net_.node(tail_node);

                for (uint32_t ei = nd.adj_begin; ei < nd.adj_end; ++ei) {
                    const auto& ed = adj[ei];
                    const uint32_t in_gl = ed.global_link_id;
                    if (in_gl == out_gl) continue;
                    const auto& in_cl = net_.link(in_gl);
                    const bool real_in_se = !ed.forward_se; // Incoming edge traverses ed.to_node -> tail_node
                    if (!(real_in_se ? in_cl.allowSE() : in_cl.allowES())) continue;
                    if (!in_cl.isVehicleAllowed(opts.vehicle, opts.unlock_bigbike_freeway)) continue;
                    if (net_.isTurnProhibited(in_gl, out_gl, tail_node)) continue;

                    const uint32_t st_prev = (in_gl << 1) | (real_in_se ? 0u : 1u);
                    const float cand = base_gb + fullStateCost(st_prev);
                    if (cand < ws.getGb(st_prev)) {
                        ws.setB(st_prev, cand, st_v);
                        pq_b.push({cand + h_bwd(ed.to_node), st_prev});
                        tryUpdateMeet(st_prev);
                    }
                }
            }
        }
    }

    if (meet_state == UINT32_MAX) {
        const auto t1 = std::chrono::steady_clock::now();
        res.compute_time_ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
        return res;
    }

    // Reconstruct ordered sequence of directed states from Origin -> meet_state -> Destination
    std::vector<uint32_t> state_seq;
    for (uint32_t cur = meet_state; cur != UINT32_MAX; cur = ws.parent_f[cur]) {
        state_seq.push_back(cur);
    }
    std::reverse(state_seq.begin(), state_seq.end());
    for (uint32_t cur = ws.parent_b[meet_state]; cur != UINT32_MAX; cur = ws.parent_b[cur]) {
        state_seq.push_back(cur);
    }
    if (s_gl == e_gl) {
        state_seq.push_back((e_gl << 1) | (e_link.allowSE() ? 0u : 1u));
    }

    // Assemble geometry, stats, traffic lights, hook turns, junction images & vertex-indexed steps
    std::string cur_rname;
    double prev_bearing = -1.0;

    for (size_t i = 0; i < state_seq.size(); ++i) {
        const uint32_t st = state_seq[i];
        const uint32_t gl_id = st >> 1;
        const bool forward_se = ((st & 1u) == 0);
        const auto& cl = net_.link(gl_id);
        res.link_ids.push_back(gl_id);

        auto poly = net_.linkPolyline(gl_id);
        if (!forward_se) std::reverse(poly.begin(), poly.end());

        // Trim origin fractional start and destination fractional end for exact pin-to-pin polyline!
        double seg_frac = 1.0;
        if (i == 0) {
            const double start_f = forward_se ? s_snap->fraction_along_link : (1.0 - s_snap->fraction_along_link);
            poly = slicePolylineSubrange(poly, start_f, 1.0);
            seg_frac = 1.0 - start_f;
        }
        if (i + 1 == state_seq.size()) {
            const double end_f = forward_se ? e_snap->fraction_along_link : (1.0 - e_snap->fraction_along_link);
            if (i > 0) {
                poly = slicePolylineSubrange(poly, 0.0, end_f);
                seg_frac = end_f;
            }
        }

        const uint32_t step_vtx_idx = static_cast<uint32_t>(res.geometry.empty() ? 0 : (res.geometry.size() - 1));
        for (size_t pi = (res.geometry.empty() ? 0 : 1); pi < poly.size(); ++pi) {
            res.geometry.push_back(GeoProjection::twd97ToWgs84(poly[pi].x, poly[pi].y));
        }

        const double seg_dist = static_cast<double>(cl.length_m) * std::clamp(seg_frac, 0.05, 1.0);
        const double seg_dur = edgeCostSeconds(cl, forward_se, opts) * std::clamp(seg_frac, 0.05, 1.0);
        res.total_distance_m += seg_dist;
        res.total_duration_sec += seg_dur;

        if (forward_se ? cl.hasTrafficLightSE() : cl.hasTrafficLightES()) {
            res.traffic_light_count++;
        }
        const bool is_hook = (opts.vehicle == VehicleType::Scooter) &&
                             net_.hasHookTurn(cl.mesh_id, cl.local_link_id, forward_se);
        if (is_hook) res.hook_turn_count++;

        std::string junc_img;
        if (i > 0) {
            const uint32_t prev_st = state_seq[i - 1];
            junc_img = net_.findJunctionImage(prev_st >> 1, (prev_st & 1u) == 0, gl_id, forward_se);
        }

        const std::string rname = net_.roadName(cl.rname_idx);
        const double cur_bearing = (poly.size() >= 2)
            ? GeoProjection::planarBearingDeg(poly.front().x, poly.front().y, poly[1].x, poly[1].y)
            : prev_bearing;

        if (i == 0) {
            cur_rname = rname;
            res.steps.push_back({ManeuverType::Depart, rname, junc_img, seg_dist, seg_dur,
                                 GeoProjection::twd97ToWgs84(poly.front().x, poly.front().y),
                                 step_vtx_idx, 900001u, cl.isElevated(), cl.isTunnel()});
        } else if ((!rname.empty() && rname != cur_rname) || is_hook || cl.isRamp() || !junc_img.empty()) {
            double delta = (prev_bearing >= 0.0 && cur_bearing >= 0.0) ? (cur_bearing - prev_bearing) : 0.0;
            while (delta > 180.0) delta -= 360.0;
            while (delta < -180.0) delta += 360.0;

            ManeuverType mtype = ManeuverType::Continue;
            uint32_t vcode = 500500u;
            if (is_hook) {
                mtype = ManeuverType::TwoStageLeftTurn;
                vcode = 500528u;
            } else if (cl.isTunnel() && !res.steps.back().is_tunnel) {
                mtype = ManeuverType::EnterTunnel;
                vcode = 500530u;
            } else if (cl.isRamp()) {
                mtype = ManeuverType::EnterRamp;
                vcode = 500520u;
            } else if (delta > 120.0) {
                mtype = ManeuverType::SharpRight;
                vcode = 500506u;
            } else if (delta > 35.0) {
                mtype = ManeuverType::TurnRight;
                vcode = 500502u;
            } else if (delta > 12.0) {
                mtype = ManeuverType::SlightRight;
                vcode = 500504u;
            } else if (delta < -120.0) {
                mtype = ManeuverType::SharpLeft;
                vcode = 500505u;
            } else if (delta < -35.0) {
                mtype = ManeuverType::TurnLeft;
                vcode = 500501u;
            } else if (delta < -12.0) {
                mtype = ManeuverType::SlightLeft;
                vcode = 500503u;
            }
            cur_rname = rname;
            res.steps.push_back({mtype, rname, junc_img, seg_dist, seg_dur,
                                 GeoProjection::twd97ToWgs84(poly.front().x, poly.front().y),
                                 step_vtx_idx, vcode, cl.isElevated(), cl.isTunnel()});
        } else {
            res.steps.back().distance_m += seg_dist;
            res.steps.back().duration_sec += seg_dur;
            if (res.steps.back().junction_image_name.empty() && !junc_img.empty()) {
                res.steps.back().junction_image_name = junc_img;
            }
        }
        if (poly.size() >= 2) {
            prev_bearing = GeoProjection::planarBearingDeg(
                poly[poly.size() - 2].x, poly[poly.size() - 2].y, poly.back().x, poly.back().y);
        }
    }

    if (!res.geometry.empty()) {
        res.steps.push_back({ManeuverType::Arrive, cur_rname, {}, 0.0, 0.0, res.geometry.back(),
                             static_cast<uint32_t>(res.geometry.size() - 1), 900016u, false, false});
    }

    res.success = true;
    const auto t1 = std::chrono::steady_clock::now();
    res.compute_time_ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
    return res;
}

} // namespace nkmap
