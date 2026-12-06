#include "NKMapCore/Router.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <ctime>
#include <limits>
#include <queue>
#include <unordered_map>

namespace nkmap {

namespace {

constexpr float kInf = std::numeric_limits<float>::infinity();

void resolveEvalTime(const RouteOptions& opts, uint16_t& out_mmdd, uint16_t& out_hhmm, uint8_t& out_wday_bit) noexcept {
    if (opts.has_eval_time) {
        out_mmdd = opts.eval_mmdd;
        out_hhmm = opts.eval_hhmm;
        out_wday_bit = opts.eval_weekday_bit;
        return;
    }
    const std::time_t now = std::time(nullptr);
    std::tm local_tm{};
#if defined(_WIN32)
    localtime_s(&local_tm, &now);
#else
    localtime_r(&now, &local_tm);
#endif
    out_mmdd = static_cast<uint16_t>((local_tm.tm_mon + 1) * 100 + local_tm.tm_mday);
    out_hhmm = static_cast<uint16_t>(local_tm.tm_hour * 100 + local_tm.tm_min);
    out_wday_bit = static_cast<uint8_t>(1u << (local_tm.tm_wday % 7));
}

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

// Realistic Taiwan travel time (seconds) for accurate ETA (Bug #13).
// Accounts for urban traffic density by road class (FRC) and realistic average signal delay.
double realisticEdgeTravelSeconds(const CompactLink& cl, bool forward_se, const RouteOptions& opts) noexcept {
    uint8_t posted = forward_se ? cl.speed_se : cl.speed_es;
    if (posted == 0) posted = std::max<uint8_t>(cl.speed_se, cl.speed_es);
    if (posted < 15) posted = (cl.frc >= 7) ? 25 : 40;

    // Empirical Taiwan moving cruise-to-posted speed factor by FRC
    // (Paired with explicit per-signal wait + turn delay below so urban stops are NOT double-counted!)
    double factor = 0.62;
    if (cl.frc == 0) {
        factor = 0.90; // National Freeway (~90-100 km/h on 100-110 limit)
    } else if (cl.frc == 1) {
        factor = 0.84; // Urban Elevated Expressway / Provincial Expressway
    } else if (cl.frc == 2) {
        factor = 0.74; // Highway / Ramp / Major Interchange
    } else if (cl.frc <= 4) {
        factor = 0.68; // Primary Arterial / County Road
    } else if (cl.frc <= 6) {
        factor = 0.62; // Urban Main Street
    } else if (cl.frc == 7) {
        factor = 0.54; // Local Street
    } else {
        factor = 0.45; // Narrow Alley
    }

    double eff_kmh = static_cast<double>(posted) * factor;
    if (cl.isRamp()) eff_kmh = std::min(eff_kmh, 42.0);
    if (cl.isRoundabout()) eff_kmh = std::min(eff_kmh, 28.0);
    if (opts.vehicle == VehicleType::Scooter) {
        eff_kmh = std::min(eff_kmh, (cl.frc <= 2) ? 58.0 : 42.0);
    }
    eff_kmh = std::max(eff_kmh, 12.0);

    double sec = static_cast<double>(cl.length_m) / (eff_kmh * (1000.0 / 3600.0));
    const bool has_tl = forward_se ? cl.hasTrafficLightSE() : cl.hasTrafficLightES();
    if (has_tl && cl.frc >= 2) {
        // Expected average signal delay (~11s per signalized intersection, matching Google Maps Taiwan urban ETAs!)
        sec += 11.0;
    }
    return sec;
}

// Fast O(1) planar bearing of a directed link using endpoint nodes (zero net.g decompression in A* loop!)
inline double linkChordBearingDeg(const RoadNetwork& net, const CompactLink& cl, bool forward_se) noexcept {
    const auto& n0 = net.node(forward_se ? cl.u_node : cl.v_node);
    const auto& n1 = net.node(forward_se ? cl.v_node : cl.u_node);
    return GeoProjection::planarBearingDeg(n0.x, n0.y, n1.x, n1.y);
}

// Bug #4 Fix: Turn & road-hierarchy transition penalty between consecutive directed edges
// Prevents zig-zagging through side alleys and models Taiwan left-turn / U-turn intersection cost!
inline float turnTransitionPenaltySec(const RoadNetwork& net,
                                      const CompactLink& in_cl, bool in_se,
                                      const CompactLink& out_cl, bool out_se,
                                      const RouteOptions& opts,
                                      float* out_real_turn_sec = nullptr) noexcept {
    const double b_in = linkChordBearingDeg(net, in_cl, in_se);
    const double b_out = linkChordBearingDeg(net, out_cl, out_se);
    double delta = b_out - b_in;
    while (delta > 180.0) delta -= 360.0;
    while (delta < -180.0) delta += 360.0;
    const double abs_d = std::abs(delta);

    float real_turn = 0.0f;
    float routing_extra = 0.0f;
    if (abs_d >= 135.0) {
        real_turn = 14.0f;
        routing_extra = 18.0f; // U-turn deterrence
    } else if (delta <= -55.0) {
        real_turn = 8.0f;  // Left turn across oncoming traffic
        routing_extra = (opts.vehicle == VehicleType::Scooter) ? 8.0f : 5.0f;
    } else if (delta >= 55.0) {
        real_turn = 4.0f;  // Right turn yielding to crosswalk/scooters
        routing_extra = 2.0f;
    } else if (abs_d >= 25.0) {
        real_turn = 1.5f;
        routing_extra = 0.5f;
    }

    // Deter dipping off a major arterial into narrow alleys just to shortcut one block
    if (in_cl.frc <= 4 && out_cl.frc >= 7) {
        routing_extra += 16.0f;
    }
    // Slight continuity bonus when staying on the same road name
    if (in_cl.rname_idx != 0 && in_cl.rname_idx != out_cl.rname_idx && abs_d >= 20.0) {
        routing_extra += 3.0f;
    }

    if (out_real_turn_sec) *out_real_turn_sec = real_turn;
    return real_turn + routing_extra;
}

} // namespace

double Router::edgeCostSeconds(const CompactLink& cl, bool forward_se, const RouteOptions& opts) const noexcept {
    double cost = realisticEdgeTravelSeconds(cl, forward_se, opts);

    // Bug #4 Fix: Road-hierarchy preference (FRC weighting) so routes prefer highways & major boulevards
    // instead of cutting through narrow residential alleys!
    double frc_weight = 1.0;
    if (cl.frc == 0) {
        frc_weight = 0.92;
    } else if (cl.frc == 1) {
        frc_weight = 0.96;
    } else if (cl.frc <= 3) {
        frc_weight = 1.02;
    } else if (cl.frc <= 6) {
        frc_weight = 1.12;
    } else if (cl.frc == 7) {
        frc_weight = 1.45;
    } else {
        frc_weight = 2.15;
    }
    cost *= frc_weight;

    // Penalize dead-end/narrow alley facility code (27)
    if (cl.rawFacilityCode() == 27) {
        cost *= 1.6;
    }
    if (opts.avoid_tolls && cl.frc == 0) {
        cost *= 6.5;
    }
    if (opts.avoid_narrow_alleys && (cl.width_dm <= 1 || cl.frc >= 7)) {
        cost *= 2.8;
    }

    const bool has_tl = forward_se ? cl.hasTrafficLightSE() : cl.hasTrafficLightES();
    if (has_tl && opts.fewer_traffic_lights && cl.frc >= 2) {
        cost += 24.0;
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
            res.total_duration_sec = realisticEdgeTravelSeconds(s_link, go_se, opts) * frac_span;
            const std::string rname = net_.roadName(s_link.rname_idx);
            res.steps.push_back({ManeuverType::Depart, rname, {}, res.total_distance_m, res.total_duration_sec,
                                 res.geometry.front(), 0u, 900003u, s_link.isElevated(), s_link.isTunnel()});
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

    uint16_t eval_mmdd = 101, eval_hhmm = 1200;
    uint8_t eval_wday_bit = 0x7Fu;
    resolveEvalTime(opts, eval_mmdd, eval_hhmm, eval_wday_bit);

    auto tryUpdateMeet = [&](uint32_t st) noexcept {
        const float gf = ws.getGf(st);
        const float gb = ws.getGb(st);
        if (gf < kInf && gb < kInf) {
            // Both gf and gb include traversing directed state `st` once -> subtract fullStateCost(st)
            const float total = std::max(0.0f, gf + gb - fullStateCost(st));
            if (total < best_total) {
                // Bug #4 Fix: Verify no 2..8-link TNetNoTurn sequence straddles the forward/backward meet state!
                uint32_t window[15]{};
                uint32_t fwd_rev[7]{};
                size_t nf = 0;
                for (uint32_t cur = ws.parent_f[st]; cur != UINT32_MAX && nf < 7; cur = ws.parent_f[cur]) {
                    fwd_rev[nf++] = cur;
                }
                size_t wlen = 0;
                for (size_t k = 0; k < nf; ++k) {
                    window[wlen++] = fwd_rev[nf - 1 - k];
                }
                window[wlen++] = st;
                for (uint32_t cur = ws.parent_b[st]; cur != UINT32_MAX && wlen < 15; cur = ws.parent_b[cur]) {
                    window[wlen++] = cur;
                }
                if (net_.hasProhibitedSubsequence(window, wlen, opts.vehicle, eval_mmdd, eval_hhmm, eval_wday_bit)) {
                    return;
                }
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

                // Collect up to 7 ancestor states [st_u, parent_f[st_u], ...] for 2..8-link TNetNoTurn validation
                uint32_t rev_prev[7]{};
                size_t prev_cnt = 0;
                for (uint32_t cur = st_u; cur != UINT32_MAX && prev_cnt < 7; cur = ws.parent_f[cur]) {
                    rev_prev[prev_cnt++] = cur;
                }

                for (uint32_t ei = nd.adj_begin; ei < nd.adj_end; ++ei) {
                    const auto& ed = adj[ei];
                    const uint32_t out_gl = ed.global_link_id;
                    if (out_gl == in_gl) continue; // Disallow immediate mid-node U-turn bounce
                    const auto& out_cl = net_.link(out_gl);
                    if (!(ed.forward_se ? out_cl.allowSE() : out_cl.allowES())) continue;
                    if (!out_cl.isVehicleAllowed(opts.vehicle, opts.unlock_bigbike_freeway)) continue;
                    if (net_.isTurnProhibited(in_gl, out_gl, head_node)) continue;

                    const uint32_t st_next = (out_gl << 1) | (ed.forward_se ? 0u : 1u);
                    if (net_.isForwardSequenceProhibited(
                            st_next, rev_prev, prev_cnt, opts.vehicle, eval_mmdd, eval_hhmm, eval_wday_bit)) {
                        continue;
                    }
                    const float turn_pen = turnTransitionPenaltySec(net_, in_cl, in_se, out_cl, ed.forward_se, opts);
                    const float cand = base_g + turn_pen + fullStateCost(st_next);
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

                // Collect up to 7 successor states [st_v, parent_b[st_v], ...] for 2..8-link TNetNoTurn validation
                uint32_t fwd_next[7]{};
                size_t next_cnt = 0;
                for (uint32_t cur = st_v; cur != UINT32_MAX && next_cnt < 7; cur = ws.parent_b[cur]) {
                    fwd_next[next_cnt++] = cur;
                }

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
                    if (net_.isBackwardSequenceProhibited(
                            st_prev, fwd_next, next_cnt, opts.vehicle, eval_mmdd, eval_hhmm, eval_wday_bit)) {
                        continue;
                    }
                    const float turn_pen = turnTransitionPenaltySec(net_, in_cl, real_in_se, out_cl, out_se, opts);
                    const float cand = base_gb + turn_pen + fullStateCost(st_prev);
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
        // Fallback for pins dropped on a one-way / time-restricted trap (e.g. Taipei Main Station
        // daytime scooter-banned 忠孝西路一段): re-run Bidirectional A* seeded with top nearby candidate links!
        ws.prepare(num_states);
        pq_f = {};
        pq_b = {};
        const auto start_cands = net_.collectCandidateSnaps(
            orig_twd.x, orig_twd.y, opts.vehicle, opts.start_layer, 180.0, opts.unlock_bigbike_freeway, 12);
        const auto end_cands = net_.collectCandidateSnaps(
            dest_twd.x, dest_twd.y, opts.vehicle, RoadLayerFilter::Auto, 180.0, opts.unlock_bigbike_freeway, 12);

        for (const auto& sc : start_cands) {
            const auto& cl = net_.link(sc.global_link_id);
            const float walk_pen = static_cast<float>(sc.distance_m * 0.4);
            if (cl.allowSE()) {
                const uint32_t st = (sc.global_link_id << 1) | 0u;
                const float c = walk_pen + static_cast<float>((1.0 - sc.fraction_along_link) * edgeCostSeconds(cl, true, opts));
                if (c < ws.getGf(st)) {
                    ws.setF(st, c, UINT32_MAX);
                    pq_f.push({c + h_fwd(cl.v_node), st});
                }
            }
            if (cl.allowES()) {
                const uint32_t st = (sc.global_link_id << 1) | 1u;
                const float c = walk_pen + static_cast<float>(sc.fraction_along_link * edgeCostSeconds(cl, false, opts));
                if (c < ws.getGf(st)) {
                    ws.setF(st, c, UINT32_MAX);
                    pq_f.push({c + h_fwd(cl.u_node), st});
                }
            }
        }
        for (const auto& ec : end_cands) {
            const auto& cl = net_.link(ec.global_link_id);
            const float walk_pen = static_cast<float>(ec.distance_m * 0.4);
            if (cl.allowSE()) {
                const uint32_t st = (ec.global_link_id << 1) | 0u;
                const float c = walk_pen + static_cast<float>(ec.fraction_along_link * edgeCostSeconds(cl, true, opts));
                if (c < ws.getGb(st)) {
                    ws.setB(st, c, UINT32_MAX);
                    pq_b.push({c + h_bwd(cl.u_node), st});
                }
            }
            if (cl.allowES()) {
                const uint32_t st = (ec.global_link_id << 1) | 1u;
                const float c = walk_pen + static_cast<float>((1.0 - ec.fraction_along_link) * edgeCostSeconds(cl, false, opts));
                if (c < ws.getGb(st)) {
                    ws.setB(st, c, UINT32_MAX);
                    pq_b.push({c + h_bwd(cl.v_node), st});
                }
            }
        }

        best_total = kInf;
        while (!pq_f.empty() && !pq_b.empty()) {
            if (meet_state != UINT32_MAX && pq_f.top().first + pq_b.top().first >= best_total + 20.0f) {
                break;
            }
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
                    uint32_t rev_prev[7]{};
                    size_t prev_cnt = 0;
                    for (uint32_t cur = st_u; cur != UINT32_MAX && prev_cnt < 7; cur = ws.parent_f[cur]) {
                        rev_prev[prev_cnt++] = cur;
                    }
                    for (uint32_t ei = nd.adj_begin; ei < nd.adj_end; ++ei) {
                        const auto& ed = adj[ei];
                        const uint32_t out_gl = ed.global_link_id;
                        if (out_gl == in_gl) continue;
                        const auto& out_cl = net_.link(out_gl);
                        if (!(ed.forward_se ? out_cl.allowSE() : out_cl.allowES())) continue;
                        if (!out_cl.isVehicleAllowed(opts.vehicle, opts.unlock_bigbike_freeway)) continue;
                        if (net_.isTurnProhibited(in_gl, out_gl, head_node)) continue;
                        const uint32_t st_next = (out_gl << 1) | (ed.forward_se ? 0u : 1u);
                        if (net_.isForwardSequenceProhibited(
                                st_next, rev_prev, prev_cnt, opts.vehicle, eval_mmdd, eval_hhmm, eval_wday_bit)) {
                            continue;
                        }
                        const float turn_pen = turnTransitionPenaltySec(net_, in_cl, in_se, out_cl, ed.forward_se, opts);
                        const float cand = base_g + turn_pen + fullStateCost(st_next);
                        if (cand < ws.getGf(st_next)) {
                            ws.setF(st_next, cand, st_u);
                            pq_f.push({cand + h_fwd(ed.to_node), st_next});
                            tryUpdateMeet(st_next);
                        }
                    }
                }
            }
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
                    uint32_t fwd_next[7]{};
                    size_t next_cnt = 0;
                    for (uint32_t cur = st_v; cur != UINT32_MAX && next_cnt < 7; cur = ws.parent_b[cur]) {
                        fwd_next[next_cnt++] = cur;
                    }
                    for (uint32_t ei = nd.adj_begin; ei < nd.adj_end; ++ei) {
                        const auto& ed = adj[ei];
                        const uint32_t in_gl = ed.global_link_id;
                        if (in_gl == out_gl) continue;
                        const auto& in_cl = net_.link(in_gl);
                        const bool real_in_se = !ed.forward_se;
                        if (!(real_in_se ? in_cl.allowSE() : in_cl.allowES())) continue;
                        if (!in_cl.isVehicleAllowed(opts.vehicle, opts.unlock_bigbike_freeway)) continue;
                        if (net_.isTurnProhibited(in_gl, out_gl, tail_node)) continue;
                        const uint32_t st_prev = (in_gl << 1) | (real_in_se ? 0u : 1u);
                        if (net_.isBackwardSequenceProhibited(
                                st_prev, fwd_next, next_cnt, opts.vehicle, eval_mmdd, eval_hhmm, eval_wday_bit)) {
                            continue;
                        }
                        const float turn_pen = turnTransitionPenaltySec(net_, in_cl, real_in_se, out_cl, out_se, opts);
                        const float cand = base_gb + turn_pen + fullStateCost(st_prev);
                        if (cand < ws.getGb(st_prev)) {
                            ws.setB(st_prev, cand, st_v);
                            pq_b.push({cand + h_bwd(ed.to_node), st_prev});
                            tryUpdateMeet(st_prev);
                        }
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

    // Pre-extract full ordered link_id sequence and match all Entryinfo.dat junction views (Bug #2 Fix)
    res.link_ids.reserve(state_seq.size());
    for (uint32_t st : state_seq) {
        res.link_ids.push_back(st >> 1);
    }

    // Bug #2 Fix: Match full Entryinfo.dat approach->exit sequences once and attach each image
    // to its exact divergence link index (preferring longest/most-specific match).
    std::unordered_map<size_t, std::string> junction_img_at_idx;
    const auto junc_matches = net_.findAllJunctionMatchesForRoute(res.link_ids);
    for (const auto& jm : junc_matches) {
        // Attach at jm.end_link_idx (entry into the chosen exit branch pids[N-1]), so the popup appears
        // 400m ahead of the divergence (covering approach link pids[0]) and clears cleanly after the fork!
        if (jm.end_link_idx > 0 && jm.end_link_idx < res.link_ids.size()) {
            junction_img_at_idx[jm.end_link_idx] = jm.image_name;
        }
    }

    // Assemble geometry, realistic ETA, traffic lights, hook turns, exact junction images & verified voice codes
    std::string cur_rname;
    double prev_bearing = -1.0;

    for (size_t i = 0; i < state_seq.size(); ++i) {
        const uint32_t st = state_seq[i];
        const uint32_t gl_id = st >> 1;
        const bool forward_se = ((st & 1u) == 0);
        const auto& cl = net_.link(gl_id);

        auto poly = net_.linkPolyline(gl_id);
        if (!forward_se) std::reverse(poly.begin(), poly.end());

        // Trim origin fractional start and destination fractional end for exact pin-to-pin polyline!
        double seg_frac = 1.0;
        if (i == 0 && gl_id == s_gl) {
            const double start_f = forward_se ? s_snap->fraction_along_link : (1.0 - s_snap->fraction_along_link);
            poly = slicePolylineSubrange(poly, start_f, 1.0);
            seg_frac = 1.0 - start_f;
        }
        if (i + 1 == state_seq.size() && gl_id == e_gl) {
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
        // Bug #13 Fix: Sum unweighted realistic Taiwan travel time + realistic turn wait time for accurate ETA!
        double seg_dur = realisticEdgeTravelSeconds(cl, forward_se, opts) * std::clamp(seg_frac, 0.05, 1.0);
        if (i > 0) {
            const uint32_t prev_st = state_seq[i - 1];
            const auto& prev_cl = net_.link(prev_st >> 1);
            float real_turn_sec = 0.0f;
            (void)turnTransitionPenaltySec(net_, prev_cl, (prev_st & 1u) == 0, cl, forward_se, opts, &real_turn_sec);
            seg_dur += static_cast<double>(real_turn_sec);
        }
        res.total_distance_m += seg_dist;
        res.total_duration_sec += seg_dur;

        if (forward_se ? cl.hasTrafficLightSE() : cl.hasTrafficLightES()) {
            res.traffic_light_count++;
        }
        const bool is_hook = (opts.vehicle == VehicleType::Scooter) &&
                             net_.hasHookTurn(cl.mesh_id, cl.local_link_id, forward_se);
        if (is_hook) res.hook_turn_count++;

        // Bug #2 Fix: Exact full-sequence Entryinfo.dat matching ONLY at the actual divergence link `i`!
        std::string junc_img;
        if (auto jit = junction_img_at_idx.find(i); jit != junction_img_at_idx.end()) {
            junc_img = jit->second;
        }

        const std::string rname = net_.roadName(cl.rname_idx);
        const double cur_bearing = (poly.size() >= 2)
            ? GeoProjection::planarBearingDeg(poly.front().x, poly.front().y, poly[1].x, poly[1].y)
            : prev_bearing;

        double delta = (prev_bearing >= 0.0 && cur_bearing >= 0.0) ? (cur_bearing - prev_bearing) : 0.0;
        while (delta > 180.0) delta -= 360.0;
        while (delta < -180.0) delta += 360.0;

        const bool prev_exists = (i > 0);
        const auto& prev_cl = prev_exists ? net_.link(state_seq[i - 1] >> 1) : cl;
        const bool significant_turn = std::abs(delta) >= 35.0;
        const bool entered_tunnel = cl.isTunnel() && !prev_cl.isTunnel();
        const bool entered_ramp = cl.isRamp() && !prev_cl.isRamp();
        const bool entered_roundabout = cl.isRoundabout() && !prev_cl.isRoundabout();
        const bool entered_freeway = (cl.frc == 0 && prev_cl.frc != 0);
        const bool exited_freeway = (cl.frc != 0 && prev_cl.frc == 0);
        const bool entered_expressway = (cl.frc == 1 && prev_cl.frc > 1);
        const bool switched_fast_slow = (cl.isFastLane() && prev_cl.isSlowLane()) ||
                                        (cl.isSlowLane() && prev_cl.isFastLane());
        const bool name_changed = (!rname.empty() && rname != cur_rname && (std::abs(delta) >= 18.0 || cl.frc != prev_cl.frc));

        if (i == 0) {
            cur_rname = rname;
            res.steps.push_back({ManeuverType::Depart, rname, {}, seg_dist, seg_dur,
                                 GeoProjection::twd97ToWgs84(poly.front().x, poly.front().y),
                                 step_vtx_idx, 900003u, cl.isElevated(), cl.isTunnel()});
        } else if (significant_turn || is_hook || entered_tunnel || entered_ramp ||
                   entered_roundabout || entered_freeway || exited_freeway ||
                   entered_expressway || switched_fast_slow || !junc_img.empty() || name_changed) {
            // Bug #1 & #10 Fix: Use 100% empirically verified SOUND.GSD semantic codes!
            ManeuverType mtype = ManeuverType::Continue;
            uint32_t vcode = 900003u; // 請直行
            if (is_hook) {
                mtype = ManeuverType::TwoStageLeftTurn;
                vcode = 900050u; // 請兩段式左轉
            } else if (entered_tunnel) {
                mtype = ManeuverType::EnterTunnel;
                vcode = cl.isUnderpass() ? 500201u : 500300u; // 請進入地下道 / 請進入隧道
            } else if (entered_roundabout) {
                mtype = ManeuverType::Continue;
                vcode = 200009u; // 請進入圓環
            } else if (entered_freeway) {
                mtype = ManeuverType::EnterRamp;
                vcode = (delta < -35.0) ? 500533u : ((delta > 35.0) ? 500534u : 500501u); // 請進入高速公路
            } else if (exited_freeway) {
                mtype = ManeuverType::EnterRamp;
                vcode = (delta < -12.0) ? 500518u : ((delta > 12.0) ? 500519u : 500500u); // 請離開高速公路
            } else if (entered_expressway) {
                mtype = ManeuverType::EnterRamp;
                vcode = (delta < -35.0) ? 500529u : ((delta > 35.0) ? 500530u : 500503u); // 請進入快速道路
            } else if (entered_ramp) {
                mtype = ManeuverType::EnterRamp;
                if (delta > 35.0) vcode = 500526u;       // 請右轉進匝道
                else if (delta < -35.0) vcode = 500525u; // 請左轉進匝道
                else if (delta > 8.0) vcode = 500511u;   // 請靠右進匝道
                else if (delta < -8.0) vcode = 500522u;  // 請靠左進匝道
                else vcode = 500502u;                    // 請出匝道
            } else if (switched_fast_slow) {
                mtype = delta >= 0.0 ? ManeuverType::SlightRight : ManeuverType::SlightLeft;
                vcode = cl.isFastLane() ? 500504u : 500505u; // 請進入快車道 / 請進入慢車道
            } else if (std::abs(delta) >= 150.0) {
                mtype = ManeuverType::UTurn;
                vcode = 400300u; // 請迴轉
            } else if (delta > 120.0) {
                mtype = ManeuverType::SharpRight;
                vcode = 900006u; // 請轉右後方行駛
            } else if (delta > 35.0) {
                mtype = ManeuverType::TurnRight;
                vcode = 900001u; // 請右轉
            } else if (delta > 15.0) {
                mtype = ManeuverType::SlightRight;
                vcode = 900004u; // 請往右前方行駛
            } else if (delta < -120.0) {
                mtype = ManeuverType::SharpLeft;
                vcode = 900009u; // 請轉左後方行駛
            } else if (delta < -35.0) {
                mtype = ManeuverType::TurnLeft;
                vcode = 900002u; // 請左轉
            } else if (delta < -15.0) {
                mtype = ManeuverType::SlightLeft;
                vcode = 900007u; // 請往左前方行駛
            }

            if (!rname.empty()) cur_rname = rname;
            res.steps.push_back({mtype, rname.empty() ? cur_rname : rname, junc_img, seg_dist, seg_dur,
                                 GeoProjection::twd97ToWgs84(poly.front().x, poly.front().y),
                                 step_vtx_idx, vcode, cl.isElevated(), cl.isTunnel()});
        } else {
            res.steps.back().distance_m += seg_dist;
            res.steps.back().duration_sec += seg_dur;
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
