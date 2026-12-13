#include "NKMapCore/VectorTileEncoder.hpp"
#include "NKMapCore/FourKzVfs.hpp"
#include "NKMapCore/RoadNetwork.hpp"
#include "NKMapCore/SpeedCamera.hpp"
#include "NKMapCore/ZlibCompat.hpp"
#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <map>
#include <unordered_map>

namespace nkmap {

namespace {

// ============================================================================
// Zero-Dependency Mapbox Vector Tile v2.1 Protobuf Wire Writer
// ============================================================================

inline void writeVarint(std::vector<uint8_t>& buf, uint64_t val) {
    while (val >= 0x80u) {
        buf.push_back(static_cast<uint8_t>((val & 0x7Fu) | 0x80u));
        val >>= 7;
    }
    buf.push_back(static_cast<uint8_t>(val));
}

inline uint32_t zigZag32(int32_t n) noexcept {
    return (static_cast<uint32_t>(n) << 1) ^ static_cast<uint32_t>(n >> 31);
}

inline void writeTagAndBytes(std::vector<uint8_t>& buf, uint32_t field_num, const void* data, size_t len) {
    writeVarint(buf, (static_cast<uint64_t>(field_num) << 3) | 2u);
    writeVarint(buf, len);
    const auto* bytes = static_cast<const uint8_t*>(data);
    buf.insert(buf.end(), bytes, bytes + len);
}

struct MvtValue {
    enum class Kind : uint8_t { String, Float, Int } kind = Kind::String;
    std::string str_val;
    float flt_val = 0.0f;
    int64_t int_val = 0;

    bool operator<(const MvtValue& o) const {
        if (kind != o.kind) return kind < o.kind;
        switch (kind) {
            case Kind::String: return str_val < o.str_val;
            case Kind::Float: return flt_val < o.flt_val;
            case Kind::Int: return int_val < o.int_val;
        }
        return false;
    }
};

class MvtLayerBuilder {
public:
    MvtLayerBuilder(std::string name, uint32_t extent)
        : name_(std::move(name)), extent_(extent) {}

    bool empty() const noexcept { return features_.empty(); }
    size_t featureCount() const noexcept { return features_.size(); }

    uint32_t internKey(const std::string& k) {
        auto it = key_index_.find(k);
        if (it != key_index_.end()) return it->second;
        const uint32_t idx = static_cast<uint32_t>(keys_.size());
        keys_.push_back(k);
        key_index_.emplace(k, idx);
        return idx;
    }

    uint32_t internString(const std::string& s) {
        MvtValue v{MvtValue::Kind::String, s, 0.0f, 0};
        return internVal(v);
    }

    uint32_t internFloat(float f) {
        // Round to 0.1m precision to deduplicate building heights cleanly
        const float rounded = std::round(f * 10.0f) / 10.0f;
        MvtValue v{MvtValue::Kind::Float, {}, rounded, 0};
        return internVal(v);
    }

    uint32_t internInt(int64_t n) {
        MvtValue v{MvtValue::Kind::Int, {}, 0.0f, n};
        return internVal(v);
    }

    void addPointFeature(int32_t px, int32_t py, const std::vector<uint32_t>& kv_tags) {
        std::vector<uint32_t> geom;
        geom.reserve(3);
        geom.push_back(1u | (1u << 3)); // MoveTo(1)
        geom.push_back(zigZag32(px));
        geom.push_back(zigZag32(py));
        emitFeature(1 /* POINT */, geom, kv_tags);
    }

    void addLineStringFeature(const std::vector<std::pair<int32_t, int32_t>>& pts,
                              const std::vector<uint32_t>& kv_tags) {
        std::vector<std::pair<int32_t, int32_t>> clean;
        clean.reserve(pts.size());
        for (const auto& p : pts) {
            if (clean.empty() || clean.back() != p) {
                clean.push_back(p);
            }
        }
        if (clean.size() < 2) return;

        std::vector<uint32_t> geom;
        geom.reserve(2 + clean.size() * 2);
        geom.push_back(1u | (1u << 3)); // MoveTo(1)
        geom.push_back(zigZag32(clean[0].first));
        geom.push_back(zigZag32(clean[0].second));
        geom.push_back(2u | (static_cast<uint32_t>(clean.size() - 1) << 3)); // LineTo(N-1)
        int32_t cx = clean[0].first;
        int32_t cy = clean[0].second;
        for (size_t i = 1; i < clean.size(); ++i) {
            const int32_t dx = clean[i].first - cx;
            const int32_t dy = clean[i].second - cy;
            geom.push_back(zigZag32(dx));
            geom.push_back(zigZag32(dy));
            cx = clean[i].first;
            cy = clean[i].second;
        }
        emitFeature(2 /* LINESTRING */, geom, kv_tags);
    }

    // Bug #8 Fix: Exact Cohen-Sutherland polyline clipping to [cmin, cmax] so MapLibre Native's
    // int16_t LineBucket vertex packing (mvt_coord * 4) NEVER overflows at z=16..17!
    static std::vector<std::vector<std::pair<int32_t, int32_t>>> clipPolylineToBox(
        const std::vector<std::pair<int32_t, int32_t>>& pts, int32_t cmin, int32_t cmax) {
        std::vector<std::vector<std::pair<int32_t, int32_t>>> out;
        if (pts.size() < 2) return out;

        const double xmin = static_cast<double>(cmin);
        const double xmax = static_cast<double>(cmax);
        const double ymin = static_cast<double>(cmin);
        const double ymax = static_cast<double>(cmax);

        auto outcode = [&](double x, double y) noexcept -> uint8_t {
            uint8_t code = 0;
            if (x < xmin) code |= 1u;
            else if (x > xmax) code |= 2u;
            if (y < ymin) code |= 4u;
            else if (y > ymax) code |= 8u;
            return code;
        };

        std::vector<std::pair<int32_t, int32_t>> current;
        for (size_t i = 0; i + 1 < pts.size(); ++i) {
            double x0 = static_cast<double>(pts[i].first);
            double y0 = static_cast<double>(pts[i].second);
            double x1 = static_cast<double>(pts[i + 1].first);
            double y1 = static_cast<double>(pts[i + 1].second);

            uint8_t c0 = outcode(x0, y0);
            uint8_t c1 = outcode(x1, y1);
            bool accept = false;

            while (true) {
                if ((c0 | c1) == 0u) {
                    accept = true;
                    break;
                }
                if ((c0 & c1) != 0u) {
                    break;
                }
                const uint8_t co = (c0 != 0u) ? c0 : c1;
                double x = 0.0, y = 0.0;
                if (co & 8u) {
                    x = x0 + (x1 - x0) * (ymax - y0) / (y1 - y0);
                    y = ymax;
                } else if (co & 4u) {
                    x = x0 + (x1 - x0) * (ymin - y0) / (y1 - y0);
                    y = ymin;
                } else if (co & 2u) {
                    y = y0 + (y1 - y0) * (xmax - x0) / (x1 - x0);
                    x = xmax;
                } else {
                    y = y0 + (y1 - y0) * (xmin - x0) / (x1 - x0);
                    x = xmin;
                }
                if (co == c0) {
                    x0 = x; y0 = y; c0 = outcode(x0, y0);
                } else {
                    x1 = x; y1 = y; c1 = outcode(x1, y1);
                }
            }

            if (accept) {
                const std::pair<int32_t, int32_t> p0{
                    std::clamp<int32_t>(static_cast<int32_t>(std::llround(x0)), cmin, cmax),
                    std::clamp<int32_t>(static_cast<int32_t>(std::llround(y0)), cmin, cmax)
                };
                const std::pair<int32_t, int32_t> p1{
                    std::clamp<int32_t>(static_cast<int32_t>(std::llround(x1)), cmin, cmax),
                    std::clamp<int32_t>(static_cast<int32_t>(std::llround(y1)), cmin, cmax)
                };
                if (p0 == p1) continue;

                if (!current.empty() && current.back() != p0) {
                    if (current.size() >= 2) out.push_back(std::move(current));
                    current.clear();
                }
                if (current.empty()) current.push_back(p0);
                current.push_back(p1);
            } else if (!current.empty()) {
                if (current.size() >= 2) out.push_back(std::move(current));
                current.clear();
            }
        }
        if (current.size() >= 2) {
            out.push_back(std::move(current));
        }
        return out;
    }

    // Req #73 (v1.0.31): Iterative Ramer-Douglas-Peucker simplification + endpoint-preserving corner smoothing
    // for low/mid zoom levels so winding mountain roads & curved ramps render as clean Google Maps-style curves!
    static std::vector<std::pair<int32_t, int32_t>> simplifyAndSmoothPolyline(
        const std::vector<std::pair<int32_t, int32_t>>& pts,
        double tol_px,
        bool smooth_corners) {
        if (pts.size() <= 2 || tol_px <= 0.0) return pts;

        const double tol_sq = tol_px * tol_px;
        std::vector<uint8_t> keep(pts.size(), 0);
        keep.front() = 1;
        keep.back() = 1;

        std::vector<std::pair<size_t, size_t>> stack;
        stack.reserve(32);
        stack.push_back({0, pts.size() - 1});

        while (!stack.empty()) {
            const auto [a, b] = stack.back();
            stack.pop_back();
            if (b <= a + 1) continue;

            const double ax = static_cast<double>(pts[a].first);
            const double ay = static_cast<double>(pts[a].second);
            const double bx = static_cast<double>(pts[b].first);
            const double by = static_cast<double>(pts[b].second);
            const double dx = bx - ax;
            const double dy = by - ay;
            const double seg_len_sq = dx * dx + dy * dy;

            double max_dist_sq = -1.0;
            size_t max_idx = a;
            for (size_t i = a + 1; i < b; ++i) {
                const double px = static_cast<double>(pts[i].first);
                const double py = static_cast<double>(pts[i].second);
                double dist_sq = 0.0;
                if (seg_len_sq <= 1e-9) {
                    const double ex = px - ax;
                    const double ey = py - ay;
                    dist_sq = ex * ex + ey * ey;
                } else {
                    const double t = std::clamp(((px - ax) * dx + (py - ay) * dy) / seg_len_sq, 0.0, 1.0);
                    const double proj_x = ax + t * dx;
                    const double proj_y = ay + t * dy;
                    const double ex = px - proj_x;
                    const double ey = py - proj_y;
                    dist_sq = ex * ex + ey * ey;
                }
                if (dist_sq > max_dist_sq) {
                    max_dist_sq = dist_sq;
                    max_idx = i;
                }
            }
            if (max_dist_sq > tol_sq && max_idx > a && max_idx < b) {
                keep[max_idx] = 1;
                stack.push_back({a, max_idx});
                stack.push_back({max_idx, b});
            }
        }

        std::vector<std::pair<int32_t, int32_t>> out;
        out.reserve(pts.size());
        for (size_t i = 0; i < pts.size(); ++i) {
            if (keep[i]) out.push_back(pts[i]);
        }

        // Endpoint-preserving gentle corner smoothing (keeps front & back pinned so junctions stay 100% joined!)
        if (smooth_corners && out.size() >= 3) {
            std::vector<std::pair<int32_t, int32_t>> sm = out;
            for (size_t i = 1; i + 1 < out.size(); ++i) {
                const double sx = 0.22 * out[i - 1].first + 0.56 * out[i].first + 0.22 * out[i + 1].first;
                const double sy = 0.22 * out[i - 1].second + 0.56 * out[i].second + 0.22 * out[i + 1].second;
                sm[i] = {static_cast<int32_t>(std::llround(sx)), static_cast<int32_t>(std::llround(sy))};
            }
            return sm;
        }
        return out;
    }

    void addClippedLineStringFeature(const std::vector<std::pair<int32_t, int32_t>>& pts,
                                     int32_t clip_min, int32_t clip_max,
                                     const std::vector<uint32_t>& kv_tags,
                                     double simplify_tol_px = 0.0,
                                     bool smooth_corners = false) {
        auto pieces = clipPolylineToBox(pts, clip_min, clip_max);
        for (const auto& piece : pieces) {
            if (simplify_tol_px > 0.0 && piece.size() > 2) {
                const auto simplified = simplifyAndSmoothPolyline(piece, simplify_tol_px, smooth_corners);
                addLineStringFeature(simplified, kv_tags);
            } else {
                addLineStringFeature(piece, kv_tags);
            }
        }
    }

    // Bug #8 Fix: Exact 4-edge Sutherland-Hodgman polygon clipping to [cmin, cmax]
    static std::vector<std::pair<int32_t, int32_t>> clipPolygonToBox(
        const std::vector<std::pair<int32_t, int32_t>>& poly, int32_t cmin, int32_t cmax) {
        if (poly.size() < 3) return {};

        struct DPt { double x; double y; };
        std::vector<DPt> cur;
        cur.reserve(poly.size() + 4);
        for (const auto& p : poly) {
            cur.push_back({static_cast<double>(p.first), static_cast<double>(p.second)});
        }

        const double dmin = static_cast<double>(cmin);
        const double dmax = static_cast<double>(cmax);

        auto clipEdge = [](const std::vector<DPt>& in, int edge, double bound) -> std::vector<DPt> {
            std::vector<DPt> res;
            if (in.empty()) return res;
            res.reserve(in.size() + 2);

            auto inside = [&](const DPt& p) noexcept -> bool {
                switch (edge) {
                    case 0: return p.x >= bound; // left
                    case 1: return p.x <= bound; // right
                    case 2: return p.y >= bound; // top
                    default: return p.y <= bound; // bottom
                }
            };
            auto intersect = [&](const DPt& s, const DPt& e) noexcept -> DPt {
                if (edge == 0 || edge == 1) {
                    const double dx = e.x - s.x;
                    const double t = (std::abs(dx) > 1e-9) ? ((bound - s.x) / dx) : 0.0;
                    return {bound, s.y + t * (e.y - s.y)};
                } else {
                    const double dy = e.y - s.y;
                    const double t = (std::abs(dy) > 1e-9) ? ((bound - s.y) / dy) : 0.0;
                    return {s.x + t * (e.x - s.x), bound};
                }
            };

            DPt s = in.back();
            bool s_in = inside(s);
            for (const DPt& e : in) {
                const bool e_in = inside(e);
                if (e_in) {
                    if (!s_in) res.push_back(intersect(s, e));
                    res.push_back(e);
                } else if (s_in) {
                    res.push_back(intersect(s, e));
                }
                s = e;
                s_in = e_in;
            }
            return res;
        };

        cur = clipEdge(cur, 0, dmin);
        if (cur.size() < 3) return {};
        cur = clipEdge(cur, 1, dmax);
        if (cur.size() < 3) return {};
        cur = clipEdge(cur, 2, dmin);
        if (cur.size() < 3) return {};
        cur = clipEdge(cur, 3, dmax);
        if (cur.size() < 3) return {};

        std::vector<std::pair<int32_t, int32_t>> out;
        out.reserve(cur.size());
        for (const auto& dp : cur) {
            const std::pair<int32_t, int32_t> ip{
                std::clamp<int32_t>(static_cast<int32_t>(std::llround(dp.x)), cmin, cmax),
                std::clamp<int32_t>(static_cast<int32_t>(std::llround(dp.y)), cmin, cmax)
            };
            if (out.empty() || out.back() != ip) {
                out.push_back(ip);
            }
        }
        if (out.size() >= 2 && out.front() == out.back()) {
            out.pop_back();
        }
        return (out.size() >= 3) ? out : std::vector<std::pair<int32_t, int32_t>>{};
    }

    static int64_t signedRingArea2(const std::vector<std::pair<int32_t, int32_t>>& ring) noexcept {
        int64_t area2 = 0;
        for (size_t i = 0; i < ring.size(); ++i) {
            const auto& p0 = ring[i];
            const auto& p1 = ring[(i + 1) % ring.size()];
            area2 += static_cast<int64_t>(p0.first) * p1.second -
                     static_cast<int64_t>(p1.first) * p0.second;
        }
        return area2;
    }

    static bool pointInRing(const std::pair<int32_t, int32_t>& pt,
                            const std::vector<std::pair<int32_t, int32_t>>& ring) noexcept {
        bool inside = false;
        const size_t n = ring.size();
        for (size_t i = 0, j = n - 1; i < n; j = i++) {
            const double xi = static_cast<double>(ring[i].first);
            const double yi = static_cast<double>(ring[i].second);
            const double xj = static_cast<double>(ring[j].first);
            const double yj = static_cast<double>(ring[j].second);
            const double px = static_cast<double>(pt.first);
            const double py = static_cast<double>(pt.second);
            const bool intersect = ((yi > py) != (yj > py)) &&
                                   (px < (xj - xi) * (py - yi) / ((yj - yi) + 1e-12) + xi);
            if (intersect) inside = !inside;
        }
        return inside;
    }

    static void appendRingCommands(std::vector<uint32_t>& geom, int32_t& cx, int32_t& cy,
                                   const std::vector<std::pair<int32_t, int32_t>>& ring) {
        geom.push_back(1u | (1u << 3)); // MoveTo(1)
        geom.push_back(zigZag32(ring[0].first - cx));
        geom.push_back(zigZag32(ring[0].second - cy));
        cx = ring[0].first;
        cy = ring[0].second;

        geom.push_back(2u | (static_cast<uint32_t>(ring.size() - 1) << 3)); // LineTo(N-1)
        for (size_t i = 1; i < ring.size(); ++i) {
            geom.push_back(zigZag32(ring[i].first - cx));
            geom.push_back(zigZag32(ring[i].second - cy));
            cx = ring[i].first;
            cy = ring[i].second;
        }
        geom.push_back(7u | (1u << 3)); // ClosePath(1)
    }

    // Bug #8 Fix: For 2D triangulated surface meshes (ROAD_0, parks, water, town), clip each triangle
    // directly to [clip_min, clip_max] via Sutherland-Hodgman. Preserves true roundabout central island
    // holes and eliminates both int16_t overflow and seam-stitching artifacts!
    void addClippedTriangulatedMeshFeature(const std::vector<std::pair<int32_t, int32_t>>& verts,
                                           const std::vector<uint16_t>& indices,
                                           int32_t clip_min, int32_t clip_max,
                                           const std::vector<uint32_t>& kv_tags) {
        if (verts.size() < 3 || indices.size() < 3) return;
        std::vector<uint32_t> geom;
        int32_t cx = 0, cy = 0;

        for (size_t i = 0; i + 2 < indices.size(); i += 3) {
            const uint16_t a = indices[i];
            const uint16_t b = indices[i + 1];
            const uint16_t c = indices[i + 2];
            if (a >= verts.size() || b >= verts.size() || c >= verts.size()) continue;
            if (a == b || b == c || c == a) continue;
            const auto& va = verts[a];
            const auto& vb = verts[b];
            const auto& vc = verts[c];
            const int32_t tmin_x = std::min({va.first, vb.first, vc.first});
            const int32_t tmax_x = std::max({va.first, vb.first, vc.first});
            const int32_t tmin_y = std::min({va.second, vb.second, vc.second});
            const int32_t tmax_y = std::max({va.second, vb.second, vc.second});
            if (tmax_x < clip_min || tmin_x > clip_max || tmax_y < clip_min || tmin_y > clip_max) {
                continue;
            }
            auto clipped = clipPolygonToBox({va, vb, vc}, clip_min, clip_max);
            if (clipped.size() < 3) continue;
            const int64_t area2 = signedRingArea2(clipped);
            if (area2 == 0) continue;
            if (area2 < 0) std::reverse(clipped.begin(), clipped.end());
            appendRingCommands(geom, cx, cy, clipped);
        }

        if (!geom.empty()) {
            emitFeature(3 /* POLYGON */, geom, kv_tags);
        }
    }

    // Bug #8 Fix: Encode 3D building footprints with boundary ring extraction + Sutherland-Hodgman clipping
    // and proper CW exterior / CCW interior hole winding (no internal diagonal extrusion walls!).
    void addClippedBuildingPolygonFeature(const std::vector<std::pair<int32_t, int32_t>>& verts,
                                          const std::vector<uint16_t>& indices,
                                          int32_t clip_min, int32_t clip_max,
                                          const std::vector<uint32_t>& kv_tags) {
        if (verts.size() < 3 || indices.size() < 3) return;

        // Extract outer & hole boundary half-edges (edges whose reverse is not present)
        std::map<std::pair<uint16_t, uint16_t>, int> edge_counts;
        for (size_t i = 0; i + 2 < indices.size(); i += 3) {
            const uint16_t a = indices[i];
            const uint16_t b = indices[i + 1];
            const uint16_t c = indices[i + 2];
            if (a >= verts.size() || b >= verts.size() || c >= verts.size()) continue;
            if (a == b || b == c || c == a) continue;
            edge_counts[{a, b}]++;
            edge_counts[{b, c}]++;
            edge_counts[{c, a}]++;
        }

        std::unordered_map<uint16_t, uint16_t> next_v;
        bool simple_boundary = true;
        for (const auto& [e, cnt] : edge_counts) {
            auto rev = edge_counts.find({e.second, e.first});
            const int rev_cnt = (rev != edge_counts.end()) ? rev->second : 0;
            if (cnt > rev_cnt) {
                if (next_v.find(e.first) != next_v.end()) {
                    simple_boundary = false;
                    break;
                }
                next_v[e.first] = e.second;
            }
        }

        std::vector<std::vector<std::pair<int32_t, int32_t>>> rings;
        if (simple_boundary && next_v.size() >= 3) {
            while (!next_v.empty()) {
                const uint16_t start = next_v.begin()->first;
                uint16_t cur = start;
                std::vector<std::pair<int32_t, int32_t>> ring;
                while (true) {
                    auto it = next_v.find(cur);
                    if (it == next_v.end()) break;
                    const uint16_t nxt = it->second;
                    next_v.erase(it);
                    if (ring.empty() || ring.back() != verts[cur]) {
                        ring.push_back(verts[cur]);
                    }
                    cur = nxt;
                    if (cur == start) break;
                }
                if (ring.size() >= 3 && ring.front() == ring.back()) {
                    ring.pop_back();
                }
                if (ring.size() >= 3) {
                    auto clipped = clipPolygonToBox(ring, clip_min, clip_max);
                    if (clipped.size() >= 3 && signedRingArea2(clipped) != 0) {
                        rings.push_back(std::move(clipped));
                    }
                }
            }
        }

        // Fallback to clipped triangles if boundary has pinched vertices
        if (rings.empty()) {
            addClippedTriangulatedMeshFeature(verts, indices, clip_min, clip_max, kv_tags);
            return;
        }

        // Sort largest exterior ring first so any nested interior courtyard stays CCW (hole), not filled!
        std::sort(rings.begin(), rings.end(), [](const auto& a, const auto& b) {
            return std::abs(signedRingArea2(a)) > std::abs(signedRingArea2(b));
        });

        std::vector<uint32_t> geom;
        int32_t cx = 0, cy = 0;
        for (size_t ri = 0; ri < rings.size(); ++ri) {
            auto& ring = rings[ri];
            const int64_t area2 = signedRingArea2(ring);
            if (area2 == 0) continue;

            bool is_hole = false;
            if (ri > 0 && pointInRing(ring[0], rings[0])) {
                is_hole = true;
            }
            if (!is_hole && area2 < 0) {
                std::reverse(ring.begin(), ring.end());
            } else if (is_hole && area2 > 0) {
                std::reverse(ring.begin(), ring.end());
            }
            appendRingCommands(geom, cx, cy, ring);
        }

        if (!geom.empty()) {
            emitFeature(3 /* POLYGON */, geom, kv_tags);
        }
    }

    void appendToTileBuffer(std::vector<uint8_t>& tile_buf) const {
        if (features_.empty()) return;

        std::vector<uint8_t> layer_buf;
        layer_buf.reserve(256 + features_.size() * 48);

        // required uint32 version = 15 (tag 0x78) -> 2
        layer_buf.push_back(0x78);
        layer_buf.push_back(0x02);

        // required string name = 1
        writeTagAndBytes(layer_buf, 1, name_.data(), name_.size());

        // repeated Feature features = 2
        for (const auto& f : features_) {
            writeTagAndBytes(layer_buf, 2, f.data(), f.size());
        }

        // repeated string keys = 3
        for (const auto& k : keys_) {
            writeTagAndBytes(layer_buf, 3, k.data(), k.size());
        }

        // repeated Value values = 4
        std::vector<uint8_t> val_buf;
        for (const auto& v : values_) {
            val_buf.clear();
            switch (v.kind) {
                case MvtValue::Kind::String:
                    writeTagAndBytes(val_buf, 1, v.str_val.data(), v.str_val.size());
                    break;
                case MvtValue::Kind::Float:
                    val_buf.push_back((2u << 3) | 5u);
                    val_buf.resize(val_buf.size() + 4);
                    std::memcpy(val_buf.data() + val_buf.size() - 4, &v.flt_val, 4);
                    break;
                case MvtValue::Kind::Int:
                    val_buf.push_back((4u << 3) | 0u);
                    writeVarint(val_buf, static_cast<uint64_t>(v.int_val));
                    break;
            }
            writeTagAndBytes(layer_buf, 4, val_buf.data(), val_buf.size());
        }

        // optional uint32 extent = 5
        layer_buf.push_back((5u << 3) | 0u);
        writeVarint(layer_buf, extent_);

        // Tile.layers = 3
        writeTagAndBytes(tile_buf, 3, layer_buf.data(), layer_buf.size());
    }

private:
    uint32_t internVal(const MvtValue& v) {
        auto it = val_index_.find(v);
        if (it != val_index_.end()) return it->second;
        const uint32_t idx = static_cast<uint32_t>(values_.size());
        values_.push_back(v);
        val_index_.emplace(v, idx);
        return idx;
    }

    void emitFeature(uint32_t geom_type,
                     const std::vector<uint32_t>& geom_cmds,
                     const std::vector<uint32_t>& kv_tags) {
        std::vector<uint8_t> f;
        f.reserve(16 + geom_cmds.size() * 2 + kv_tags.size() * 2);

        // id = 1
        f.push_back(0x08);
        writeVarint(f, next_id_++);

        // tags = 2 [packed]
        if (!kv_tags.empty()) {
            std::vector<uint8_t> packed_tags;
            for (uint32_t t : kv_tags) writeVarint(packed_tags, t);
            writeTagAndBytes(f, 2, packed_tags.data(), packed_tags.size());
        }

        // type = 3
        f.push_back(0x18);
        writeVarint(f, geom_type);

        // geometry = 4 [packed]
        std::vector<uint8_t> packed_geom;
        packed_geom.reserve(geom_cmds.size() * 2);
        for (uint32_t g : geom_cmds) writeVarint(packed_geom, g);
        writeTagAndBytes(f, 4, packed_geom.data(), packed_geom.size());

        features_.push_back(std::move(f));
    }

    std::string name_;
    uint32_t extent_ = 4096;
    uint64_t next_id_ = 1;
    std::vector<std::vector<uint8_t>> features_;
    std::vector<std::string> keys_;
    std::unordered_map<std::string, uint32_t> key_index_;
    std::vector<MvtValue> values_;
    std::map<MvtValue, uint32_t> val_index_;
};

} // namespace

// ============================================================================
// VectorTileEncoder::TidxArchive
// ============================================================================

bool VectorTileEncoder::TidxArchive::openPair(
    const std::filesystem::path& tidx_path, const std::filesystem::path& tzip_path) {
    close();
    if (!tidx.open(tidx_path) || !tzip.open(tzip_path) || tidx.size() < 0x3C) {
        close();
        return false;
    }

    const uint8_t* p = tidx.data();
    uint32_t lvl_cnt = 0;
    std::memcpy(&origin_x, p + 0x30, 4);
    std::memcpy(&origin_y, p + 0x34, 4);
    std::memcpy(&lvl_cnt, p + 0x38, 4);
    if (lvl_cnt == 0 || lvl_cnt > 16 || 0x3Cull + static_cast<uint64_t>(lvl_cnt) * 24ull > tidx.size()) {
        close();
        return false;
    }

    levels.resize(lvl_cnt);
    for (uint32_t i = 0; i < lvl_cnt; ++i) {
        const uint8_t* lp = p + 0x3C + static_cast<size_t>(i) * 24;
        std::memcpy(&levels[i].min_tx, lp + 0, 4);
        std::memcpy(&levels[i].count_tx, lp + 4, 4);
        std::memcpy(&levels[i].min_ty, lp + 8, 4);
        std::memcpy(&levels[i].count_ty, lp + 12, 4);
        std::memcpy(&levels[i].tile_size_m, lp + 16, 4);
        std::memcpy(&levels[i].table_offset, lp + 20, 4);
    }
    return true;
}

void VectorTileEncoder::TidxArchive::close() {
    levels.clear();
    tidx.close();
    tzip.close();
}

bool VectorTileEncoder::TidxArchive::decompressTile(
    size_t level_idx, int32_t tx, int32_t ty, std::vector<uint8_t>& out_buf) const {
    if (level_idx >= levels.size()) return false;
    const auto& lv = levels[level_idx];
    if (tx < lv.min_tx || tx >= lv.min_tx + lv.count_tx ||
        ty < lv.min_ty || ty >= lv.min_ty + lv.count_ty) {
        return false;
    }

    const uint64_t idx = static_cast<uint64_t>(tx - lv.min_tx) * static_cast<uint64_t>(lv.count_ty) +
                         static_cast<uint64_t>(ty - lv.min_ty);
    const uint64_t entry_off = static_cast<uint64_t>(lv.table_offset) + idx * 12ull;
    if (entry_off + 12ull > tidx.size()) return false;

    uint32_t zoff = 0, uncomp_sz = 0, comp_sz = 0;
    std::memcpy(&zoff, tidx.data() + entry_off + 0, 4);
    std::memcpy(&uncomp_sz, tidx.data() + entry_off + 4, 4);
    std::memcpy(&comp_sz, tidx.data() + entry_off + 8, 4);
    if (comp_sz == 0 || uncomp_sz == 0 ||
        static_cast<uint64_t>(zoff) + static_cast<uint64_t>(comp_sz) > tzip.size()) {
        return false;
    }

    out_buf.resize(uncomp_sz);
    uLongf dest_len = static_cast<uLongf>(uncomp_sz);
    const int zrc = ::uncompress(out_buf.data(), &dest_len, tzip.data() + zoff, static_cast<uLong>(comp_sz));
    if (zrc != Z_OK) {
        out_buf.clear();
        return false;
    }
    out_buf.resize(static_cast<size_t>(dest_len));
    return true;
}

// ============================================================================
// VectorTileEncoder
// ============================================================================

bool VectorTileEncoder::open(const std::filesystem::path& map3d_dir) {
    close();
    if (!map_archive_.openPair(map3d_dir / "map.tidx", map3d_dir / "map.tzip")) {
        return false;
    }
    // city.tidx/city.tzip holds 3D building footprints + heights (optional on minimal maps, present in MAP.zip)
    city_archive_.openPair(map3d_dir / "city.tidx", map3d_dir / "city.tzip");
    loaded_ = true;
    return true;
}

void VectorTileEncoder::close() {
    loaded_ = false;
    map_archive_.close();
    city_archive_.close();
}

size_t VectorTileEncoder::selectMapLevelForZoom(int z, size_t num_levels) noexcept {
    size_t lvl = 0;
    if (z >= 14) lvl = 0;      // 500m tiles
    else if (z >= 12) lvl = 1; // 2,000m tiles
    else if (z >= 10) lvl = 2; // 8,000m tiles
    else if (z >= 8) lvl = 3;  // 32,000m tiles
    else lvl = 4;              // 128,000m tiles
    return (lvl < num_levels) ? lvl : (num_levels - 1);
}

std::vector<uint8_t> VectorTileEncoder::encodeTile(
    int z, int tile_x, int tile_y, VectorTileStats* out_stats, uint32_t extent,
    const SpeedCameraIndex* cameras, const RoadNetwork* network,
    bool include_traffic, bool has_traffic_time,
    uint16_t traffic_mmdd, uint16_t traffic_hhmm, uint8_t traffic_wday_bit) const {
    VectorTileStats stats{};
    if (!loaded_) {
        if (out_stats) *out_stats = stats;
        return {};
    }

    const Twd97Box bbox = GeoProjection::webMercatorTileToTwd97Box(z, tile_x, tile_y);
    // Clip guard buffer: [-256, extent + 256] in tile pixels
    const int32_t clip_min = -256;
    const int32_t clip_max = static_cast<int32_t>(extent) + 256;

    MvtLayerBuilder polygons_layer("polygons", extent);
    MvtLayerBuilder boundaries_layer("boundaries", extent);
    MvtLayerBuilder section_zones_layer("section_zones", extent);
    MvtLayerBuilder roads_layer("roads", extent);
    MvtLayerBuilder traffic_layer("traffic", extent);
    MvtLayerBuilder buildings_layer("buildings", extent);
    MvtLayerBuilder labels_layer("road_labels", extent);
    MvtLayerBuilder cameras_layer("cameras", extent);
    MvtLayerBuilder lights_layer("traffic_lights", extent);

    const uint32_t poly_k_class = polygons_layer.internKey("class");
    const uint32_t poly_k_style = polygons_layer.internKey("style");
    const uint32_t bnd_k_class = boundaries_layer.internKey("class");
    const uint32_t sec_k_spd = section_zones_layer.internKey("speed_limit");
    const uint32_t sec_k_start_id = section_zones_layer.internKey("start_camera_id");
    const uint32_t road_k_class = roads_layer.internKey("class");
    const uint32_t road_k_style = roads_layer.internKey("style");
    const uint32_t road_k_rank = roads_layer.internKey("rank");
    const uint32_t trf_k_los = traffic_layer.internKey("los");
    const uint32_t trf_k_rank = traffic_layer.internKey("rank");
    const uint32_t trf_k_spd = traffic_layer.internKey("speed");
    const uint32_t bld_k_class = buildings_layer.internKey("class");
    const uint32_t bld_k_height = buildings_layer.internKey("height");
    const uint32_t lbl_k_name = labels_layer.internKey("name");
    const uint32_t lbl_k_angle = labels_layer.internKey("angle_deg");
    const uint32_t cam_k_cat = cameras_layer.internKey("category");
    const uint32_t cam_k_spd = cameras_layer.internKey("speed_limit");
    const uint32_t cam_k_lbl = cameras_layer.internKey("label");
    const uint32_t cam_k_id = cameras_layer.internKey("camera_id");
    const uint32_t cam_k_type = cameras_layer.internKey("cam_type");
    const uint32_t cam_k_extra = cameras_layer.internKey("extra_length");
    const uint32_t cam_k_road = cameras_layer.internKey("road_name");
    const uint32_t tl_k_kind = lights_layer.internKey("kind");

    // Bug #8 Fix: Expand query bounding box by the exact 256px MVT guard-band ratio in TWD97 meters
    // so thick road arcs & roundabouts crossing 500m map.tzip tile borders are NEVER clipped at seams!
    const double guard_ratio = 256.0 / static_cast<double>(extent);
    const double pad_x_m = std::max(40.0, (bbox.max_x - bbox.min_x) * guard_ratio);
    const double pad_y_m = std::max(40.0, (bbox.max_y - bbox.min_y) * guard_ratio);
    const Twd97Box query_bbox{
        bbox.min_x - pad_x_m,
        bbox.min_y - pad_y_m,
        bbox.max_x + pad_x_m,
        bbox.max_y + pad_y_m
    };

    auto toTilePx = [&](float rel_x, float rel_y, int32_t ox, int32_t oy) -> std::pair<int32_t, int32_t> {
        const double tx_m = static_cast<double>(ox) + static_cast<double>(rel_x);
        const double ty_m = static_cast<double>(oy) + static_cast<double>(rel_y);
        const Wgs84Coord ll = GeoProjection::twd97ToWgs84(tx_m, ty_m);
        int32_t px = 0, py = 0;
        GeoProjection::wgs84ToTileLocal(ll.lon, ll.lat, z, tile_x, tile_y, extent, px, py);
        return {px, py};
    };

    // Bug #8 & #15 Fix: Normalize ROAD* and ltype==29 VD* layer names into unified road rank (0..11)
    // and separate administrative borders (TOWNB / CITYB) out of the roads layer!
    auto classifyRoadLayer = [&](const std::string& raw, std::string& norm_cls, int64_t& rank, bool& is_bnd) {
        is_bnd = false;
        if (raw == "TOWNB" || raw == "CITYB") {
            is_bnd = true;
            norm_cls = raw;
            rank = 99;
            return;
        }
        if (raw.size() >= 3 && raw[0] == 'V' && raw[1] == 'D' && std::isdigit(static_cast<unsigned char>(raw[2]))) {
            int n = std::atoi(raw.c_str() + 2);
            rank = std::clamp(n, 0, 11);
            norm_cls = "ROAD" + std::to_string(rank);
            return;
        }
        if (raw.size() >= 5 && raw.compare(0, 4, "ROAD") == 0 && std::isdigit(static_cast<unsigned char>(raw[4]))) {
            int n = std::atoi(raw.c_str() + 4);
            rank = std::clamp(n, 0, 11);
            norm_cls = "ROAD" + std::to_string(rank);
            return;
        }
        if (raw == "SROAD") {
            // Bug #15 Fix: SROAD in map.tzip is service alley / narrow lane (e.g. 通化街/文昌街 side alleys),
            // NOT a rank-6 urban boulevard! Assigning rank = 9 renders it cleanly at hairline alley tier (z >= 15).
            norm_cls = "SROAD";
            rank = 9;
            return;
        }
        norm_cls = raw;
        rank = 8;
    };

    // Bug #64 + Req #63 (v1.0.29): Feed local streets at z==13 & alleys at z>=14 so MapLibre
    // can perform silky Google Maps-style opacity fade-in without sudden pop-in!
    const int64_t max_rank_for_zoom =
        (z >= 14) ? 9 :
        (z == 13) ? 7 :
        (z >= 10) ? 6 :
        (z >= 7)  ? 5 : 3;

    // Req #73 (v1.0.31): Zoom-dependent polyline simplification & gentle curve smoothing in 4096-extent tile px
    // (1 screen pt ≈ 8 tile px). Keeps z >= 15 100% exact while smoothing jagged mountain/winding roads on zoom-out!
    const double road_simplify_tol_px =
        (z >= 15) ? 0.0 :
        (z == 14) ? 6.0 :
        (z == 13) ? 12.0 :
        (z == 12) ? 22.0 :
        (z == 11) ? 36.0 : 52.0;
    const bool road_smooth_corners = (z <= 13);

    // Bug #15 Fix: Per-tile road label deduplication grid (prevents dense stacked duplicate road names!)
    std::unordered_map<std::string, std::vector<std::pair<int32_t, int32_t>>> emitted_label_positions;

    // 1. Decode intersecting map.tzip tiles at the matching zoom LOD (using guard-band expanded query_bbox!)
    const size_t map_lvl = selectMapLevelForZoom(z, map_archive_.levels.size());
    const double map_tsz = static_cast<double>(map_archive_.levels[map_lvl].tile_size_m);
    const int32_t min_mtx = static_cast<int32_t>(std::floor((query_bbox.min_x - map_archive_.origin_x) / map_tsz));
    const int32_t max_mtx = static_cast<int32_t>(std::floor((query_bbox.max_x - map_archive_.origin_x) / map_tsz));
    const int32_t min_mty = static_cast<int32_t>(std::floor((query_bbox.min_y - map_archive_.origin_y) / map_tsz));
    const int32_t max_mty = static_cast<int32_t>(std::floor((query_bbox.max_y - map_archive_.origin_y) / map_tsz));

    std::vector<uint8_t> raw_tile;
    for (int32_t mtx = min_mtx; mtx <= max_mtx; ++mtx) {
        for (int32_t mty = min_mty; mty <= max_mty; ++mty) {
            if (!map_archive_.decompressTile(map_lvl, mtx, mty, raw_tile) || raw_tile.size() < 4) {
                continue;
            }
            stats.source_tiles_decoded++;
            uint32_t layer_cnt = 0;
            std::memcpy(&layer_cnt, raw_tile.data(), 4);
            size_t pos = 4;

            for (uint32_t li = 0; li < layer_cnt && pos + 36 <= raw_tile.size(); ++li) {
                char lname_raw[9]{};
                std::memcpy(lname_raw, raw_tile.data() + pos, 8);
                int32_t ltype = 0, style_id = 0, fcnt = 0;
                std::memcpy(&ltype, raw_tile.data() + pos + 8, 4);
                std::memcpy(&style_id, raw_tile.data() + pos + 12, 4);
                std::memcpy(&fcnt, raw_tile.data() + pos + 32, 4);
                pos += 36;
                if (fcnt <= 0) continue;
                if (pos + 4 > raw_tile.size()) break;

                uint32_t blen = 0;
                std::memcpy(&blen, raw_tile.data() + pos, 4);
                pos += 4;
                if (pos + blen > raw_tile.size()) break;

                const uint8_t* payload = raw_tile.data() + pos;
                pos += blen;
                const std::string lname(lname_raw);

                if (ltype == 1 || ltype == 29) {
                    // Polyline road layers:
                    //   ltype == 1 : standard polylines (16-byte feature hdr: cx, cy, rad, uint32 vcnt)
                    //   ltype == 29: VD0..VD8 traffic-capable major roads & roundabouts (20-byte feature hdr: cx, cy, rad, vd_id, spd1, spd2, uint16 vcnt)
                    // Bug #8 Secondary Fix: Exclude non-vehicle footpaths (ROAD11, style 50) & railways (style 3)
                    // per Naviking styleNew.cidx so park trails never cut through blocks as phantom streets.
                    if (style_id == 50 || style_id == 3) continue;

                    std::string norm_cls;
                    int64_t road_rank = 8;
                    bool is_bnd = false;
                    classifyRoadLayer(lname, norm_cls, road_rank, is_bnd);
                    if (!is_bnd && road_rank > max_rank_for_zoom) continue;

                    std::vector<uint32_t> tags;
                    if (is_bnd) {
                        tags = {bnd_k_class, boundaries_layer.internString(norm_cls)};
                    } else {
                        const uint32_t v_cls = roads_layer.internString(norm_cls);
                        const uint32_t v_sty = roads_layer.internInt(style_id);
                        const uint32_t v_rnk = roads_layer.internInt(road_rank);
                        tags = {road_k_class, v_cls, road_k_style, v_sty, road_k_rank, v_rnk};
                    }

                    const size_t feat_hdr_sz = (ltype == 29) ? 20u : 16u;
                    size_t p = 0;
                    for (int32_t fi = 0; fi < fcnt && p + feat_hdr_sz <= blen; ++fi) {
                        uint32_t vcnt = 0;
                        if (ltype == 29) {
                            uint16_t vcnt16 = 0;
                            std::memcpy(&vcnt16, payload + p + 18, 2);
                            vcnt = vcnt16;
                        } else {
                            std::memcpy(&vcnt, payload + p + 12, 4);
                        }
                        p += feat_hdr_sz;
                        if (p + static_cast<size_t>(vcnt) * 8 > blen) break;

                        std::vector<std::pair<int32_t, int32_t>> pts;
                        pts.reserve(vcnt);
                        int32_t f_min_x = INT32_MAX, f_max_x = INT32_MIN;
                        int32_t f_min_y = INT32_MAX, f_max_y = INT32_MIN;
                        for (uint32_t vi = 0; vi < vcnt; ++vi) {
                            float vx = 0.0f, vy = 0.0f;
                            std::memcpy(&vx, payload + p + vi * 8, 4);
                            std::memcpy(&vy, payload + p + vi * 8 + 4, 4);
                            auto pt = toTilePx(vx, vy, map_archive_.origin_x, map_archive_.origin_y);
                            if (pt.first < f_min_x) f_min_x = pt.first;
                            if (pt.first > f_max_x) f_max_x = pt.first;
                            if (pt.second < f_min_y) f_min_y = pt.second;
                            if (pt.second > f_max_y) f_max_y = pt.second;
                            pts.push_back(pt);
                        }
                        p += static_cast<size_t>(vcnt) * 8;
                        // Bug #8 Fix: Clip every polyline strictly to [clip_min, clip_max] before MVT emission
                        // so MapLibre's int16_t(mvt_coord * 4) GPU vertex buffer NEVER overflows at z=16..17!
                        const bool intersects = (f_max_x >= clip_min && f_min_x <= clip_max &&
                                                 f_max_y >= clip_min && f_min_y <= clip_max);
                        if (intersects) {
                            if (is_bnd) {
                                boundaries_layer.addClippedLineStringFeature(pts, clip_min, clip_max, tags, road_simplify_tol_px, road_smooth_corners);
                            } else {
                                roads_layer.addClippedLineStringFeature(pts, clip_min, clip_max, tags, road_simplify_tol_px, road_smooth_corners);
                            }
                        }
                    }
                } else if (ltype == 2) {
                    // Triangulated 2D polygon layer (water, parks, wide road surfaces, tunnels)
                    const uint32_t v_cls = polygons_layer.internString(lname);
                    const uint32_t v_sty = polygons_layer.internInt(style_id);
                    const std::vector<uint32_t> tags = {poly_k_class, v_cls, poly_k_style, v_sty};

                    size_t p = 0;
                    for (int32_t fi = 0; fi < fcnt && p + 20 <= blen; ++fi) {
                        uint32_t vcnt = 0, icnt = 0;
                        std::memcpy(&vcnt, payload + p + 12, 4);
                        std::memcpy(&icnt, payload + p + 16, 4);
                        p += 20;
                        const size_t need = static_cast<size_t>(vcnt) * 8 + static_cast<size_t>(icnt) * 2;
                        if (p + need > blen) break;

                        std::vector<std::pair<int32_t, int32_t>> verts;
                        verts.reserve(vcnt);
                        int32_t f_min_x = INT32_MAX, f_max_x = INT32_MIN;
                        int32_t f_min_y = INT32_MAX, f_max_y = INT32_MIN;
                        for (uint32_t vi = 0; vi < vcnt; ++vi) {
                            float vx = 0.0f, vy = 0.0f;
                            std::memcpy(&vx, payload + p + vi * 8, 4);
                            std::memcpy(&vy, payload + p + vi * 8 + 4, 4);
                            auto pt = toTilePx(vx, vy, map_archive_.origin_x, map_archive_.origin_y);
                            if (pt.first < f_min_x) f_min_x = pt.first;
                            if (pt.first > f_max_x) f_max_x = pt.first;
                            if (pt.second < f_min_y) f_min_y = pt.second;
                            if (pt.second > f_max_y) f_max_y = pt.second;
                            verts.push_back(pt);
                        }
                        p += static_cast<size_t>(vcnt) * 8;

                        std::vector<uint16_t> idx(icnt);
                        if (icnt > 0) {
                            std::memcpy(idx.data(), payload + p, static_cast<size_t>(icnt) * 2);
                        }
                        p += static_cast<size_t>(icnt) * 2;

                        if (f_max_x >= clip_min && f_min_x <= clip_max &&
                            f_max_y >= clip_min && f_min_y <= clip_max) {
                            polygons_layer.addClippedTriangulatedMeshFeature(verts, idx, clip_min, clip_max, tags);
                        }
                    }
                } else if (ltype == 10) {
                    // UTF-16LE road/area label layer (RNAME*, ANAME*)
                    size_t p = 0;
                    for (int32_t fi = 0; fi < fcnt && p + 14 <= blen; ++fi) {
                        float lx = 0.0f, ly = 0.0f;
                        uint16_t char_len = 0;
                        std::memcpy(&lx, payload + p + 0, 4);
                        std::memcpy(&ly, payload + p + 4, 4);
                        std::memcpy(&char_len, payload + p + 12, 2);
                        p += 14;
                        const size_t str_bytes = static_cast<size_t>(char_len + 1) * 2;
                        if (p + str_bytes + 12 > blen) break;

                        std::string text = FourKzVfs::utf16leToUtf8(payload + p, static_cast<size_t>(char_len) * 2, true);
                        p += str_bytes;

                        float dir_x = 1.0f, dir_y = 0.0f;
                        std::memcpy(&dir_x, payload + p + 0, 4);
                        std::memcpy(&dir_y, payload + p + 4, 4);
                        p += 12; // dir_x, dir_y, seg_len

                        auto pt = toTilePx(lx, ly, map_archive_.origin_x, map_archive_.origin_y);
                        if (!text.empty() && pt.first >= 120 && pt.first <= static_cast<int32_t>(extent) - 120 &&
                            pt.second >= 120 && pt.second <= static_cast<int32_t>(extent) - 120) {
                            // Suppress noisy alley labels ("巷" / "弄") when zoomed out (z <= 14)
                            if (z <= 14 && (text.find("\xE5\xB7\xB7") != std::string::npos ||
                                            text.find("\xE5\xBC\x84") != std::string::npos)) {
                                continue;
                            }
                            // Deduplicate repeated identical road names within minimum pixel spacing
                            const int32_t min_sep = (z >= 16) ? 900 : 1450;
                            auto& prev_pts = emitted_label_positions[text];
                            bool too_close = false;
                            for (const auto& pp : prev_pts) {
                                const int32_t ddx = pt.first - pp.first;
                                const int32_t ddy = pt.second - pp.second;
                                if (ddx * ddx + ddy * ddy < min_sep * min_sep) {
                                    too_close = true;
                                    break;
                                }
                            }
                            if (too_close) continue;
                            prev_pts.push_back(pt);

                            // Convert TWD97 (X-right, Y-up) tangent vector to screen clockwise angle
                            const float angle_deg = static_cast<float>(std::atan2(-dir_y, dir_x) * (180.0 / 3.14159265358979323846));
                            const std::vector<uint32_t> tags = {
                                lbl_k_name, labels_layer.internString(text),
                                lbl_k_angle, labels_layer.internFloat(angle_deg)
                            };
                            labels_layer.addPointFeature(pt.first, pt.second, tags);
                        }
                    }
                }
            }
        }
    }

    // 1b. Bug #8 Fix: Overlay complete net.r roundabout links (facil_type == 7, e.g. 仁愛圓環) at z >= 14
    // so every traffic circle forms a 100% closed ring even where map.tzip splits outer arcs across ROAD_0/VD8!
    if (z >= 14 && network != nullptr && network->isOpen()) {
        const auto rb_links = network->collectRoundaboutLinksInTwd97Box(query_bbox);
        for (uint32_t gl_id : rb_links) {
            const auto& cl = network->link(gl_id);
            const auto poly = network->linkPolyline(gl_id);
            if (poly.size() < 2) continue;

            std::vector<std::pair<int32_t, int32_t>> pts;
            pts.reserve(poly.size());
            int32_t f_min_x = INT32_MAX, f_max_x = INT32_MIN;
            int32_t f_min_y = INT32_MAX, f_max_y = INT32_MIN;
            for (const auto& c : poly) {
                const Wgs84Coord ll = GeoProjection::twd97ToWgs84(c.x, c.y);
                int32_t px = 0, py = 0;
                GeoProjection::wgs84ToTileLocal(ll.lon, ll.lat, z, tile_x, tile_y, extent, px, py);
                if (px < f_min_x) f_min_x = px;
                if (px > f_max_x) f_max_x = px;
                if (py < f_min_y) f_min_y = py;
                if (py > f_max_y) f_max_y = py;
                pts.push_back({px, py});
            }
            if (f_max_x >= clip_min && f_min_x <= clip_max &&
                f_max_y >= clip_min && f_min_y <= clip_max) {
                const int64_t rb_rank = std::clamp<int64_t>(cl.frc, 0, 6);
                const std::string cls = "ROAD" + std::to_string(rb_rank);
                const std::vector<uint32_t> tags = {
                    road_k_class, roads_layer.internString(cls),
                    road_k_style, roads_layer.internInt(0),
                    road_k_rank, roads_layer.internInt(rb_rank)
                };
                roads_layer.addClippedLineStringFeature(pts, clip_min, clip_max, tags);
            }
        }
    }

    // 1c. Item #11 Enhancement: Emit subtle Section Speed Enforcement corridors ("section_zones", z >= 11)
    if (z >= 11 && network != nullptr && network->isOpen()) {
        for (const auto& corr : network->sectionCorridors()) {
            if (corr.max_x < query_bbox.min_x || corr.min_x > query_bbox.max_x ||
                corr.max_y < query_bbox.min_y || corr.min_y > query_bbox.max_y) {
                continue;
            }
            std::vector<std::pair<int32_t, int32_t>> pts;
            pts.reserve(corr.polyline.size());
            int32_t f_min_x = INT32_MAX, f_max_x = INT32_MIN;
            int32_t f_min_y = INT32_MAX, f_max_y = INT32_MIN;
            for (const auto& c : corr.polyline) {
                const Wgs84Coord ll = GeoProjection::twd97ToWgs84(c.x, c.y);
                int32_t px = 0, py = 0;
                GeoProjection::wgs84ToTileLocal(ll.lon, ll.lat, z, tile_x, tile_y, extent, px, py);
                if (px < f_min_x) f_min_x = px;
                if (px > f_max_x) f_max_x = px;
                if (py < f_min_y) f_min_y = py;
                if (py > f_max_y) f_max_y = py;
                pts.push_back({px, py});
            }
            if (pts.size() >= 2 &&
                f_max_x >= clip_min && f_min_x <= clip_max &&
                f_max_y >= clip_min && f_min_y <= clip_max) {
                const std::vector<uint32_t> tags = {
                    sec_k_spd, section_zones_layer.internInt(static_cast<int64_t>(corr.speed_limit_kmh)),
                    sec_k_start_id, section_zones_layer.internInt(static_cast<int64_t>(corr.start_camera_id))
                };
                section_zones_layer.addClippedLineStringFeature(pts, clip_min, clip_max, tags, road_simplify_tol_px, road_smooth_corners);
            }
        }
    }

    // 1d. v1.0.29 (Req #67): Emit tasteful Offline Traffic Condition layer ("traffic", z >= 11)
    // sourced from LocationTb.dat + net.roadid + net.extra. Emits ONLY moderate/slow/congested (LOS >= 3)
    // segments so smooth roads stay clean without garish neon-green visual noise!
    if (include_traffic && z >= 11 && network != nullptr && network->isOpen() && network->trafficCorridorCount() > 0) {
        uint16_t eval_mmdd = traffic_mmdd;
        uint16_t eval_hhmm = traffic_hhmm;
        uint8_t eval_wday = traffic_wday_bit;
        if (!has_traffic_time) {
            const std::time_t now_t = std::time(nullptr);
            std::tm local_tm{};
#if defined(_WIN32)
            localtime_s(&local_tm, &now_t);
#else
            localtime_r(&now_t, &local_tm);
#endif
            eval_mmdd = static_cast<uint16_t>((local_tm.tm_mon + 1) * 100 + local_tm.tm_mday);
            eval_hhmm = static_cast<uint16_t>(local_tm.tm_hour * 100 + local_tm.tm_min);
            eval_wday = static_cast<uint8_t>(1u << (local_tm.tm_wday % 7));
        }

        const auto trf_links = network->collectTrafficLinksInTwd97Box(query_bbox, z);
        for (uint32_t gl : trf_links) {
            const auto& cl = network->link(gl);
            uint8_t worst_los = 0u;
            uint8_t worst_spd = 0u;
            if (cl.allowSE()) {
                const auto st = network->queryOfflineTraffic(gl, true, eval_mmdd, eval_hhmm, eval_wday);
                if (st.los > worst_los) { worst_los = st.los; worst_spd = st.speed_kmh; }
            }
            if (cl.allowES()) {
                const auto st = network->queryOfflineTraffic(gl, false, eval_mmdd, eval_hhmm, eval_wday);
                if (st.los > worst_los) { worst_los = st.los; worst_spd = st.speed_kmh; }
            }
            if (worst_los < 3u) continue; // Keep smooth roads visually clean!

            const auto poly = network->linkPolyline(gl);
            if (poly.size() < 2) continue;
            std::vector<std::pair<int32_t, int32_t>> pts;
            pts.reserve(poly.size());
            int32_t f_min_x = INT32_MAX, f_max_x = INT32_MIN;
            int32_t f_min_y = INT32_MAX, f_max_y = INT32_MIN;
            for (const auto& c : poly) {
                const Wgs84Coord ll = GeoProjection::twd97ToWgs84(c.x, c.y);
                int32_t px = 0, py = 0;
                GeoProjection::wgs84ToTileLocal(ll.lon, ll.lat, z, tile_x, tile_y, extent, px, py);
                if (px < f_min_x) f_min_x = px;
                if (px > f_max_x) f_max_x = px;
                if (py < f_min_y) f_min_y = py;
                if (py > f_max_y) f_max_y = py;
                pts.push_back({px, py});
            }
            if (f_max_x >= clip_min && f_min_x <= clip_max &&
                f_max_y >= clip_min && f_min_y <= clip_max) {
                const std::vector<uint32_t> tags = {
                    trf_k_los, traffic_layer.internInt(static_cast<int64_t>(worst_los)),
                    trf_k_rank, traffic_layer.internInt(static_cast<int64_t>(cl.frc)),
                    trf_k_spd, traffic_layer.internInt(static_cast<int64_t>(worst_spd))
                };
                traffic_layer.addClippedLineStringFeature(pts, clip_min, clip_max, tags, road_simplify_tol_px, road_smooth_corners);
            }
        }
    }

    // 2. Decode 3D Extruded Buildings from city.tzip (lvl 0 = 500m) when z >= 15
    if (z >= 15 && !city_archive_.levels.empty()) {
        const double c_tsz = static_cast<double>(city_archive_.levels[0].tile_size_m);
        const int32_t min_ctx = static_cast<int32_t>(std::floor((query_bbox.min_x - city_archive_.origin_x) / c_tsz));
        const int32_t max_ctx = static_cast<int32_t>(std::floor((query_bbox.max_x - city_archive_.origin_x) / c_tsz));
        const int32_t min_cty = static_cast<int32_t>(std::floor((query_bbox.min_y - city_archive_.origin_y) / c_tsz));
        const int32_t max_cty = static_cast<int32_t>(std::floor((query_bbox.max_y - city_archive_.origin_y) / c_tsz));

        for (int32_t ctx = min_ctx; ctx <= max_ctx; ++ctx) {
            for (int32_t cty = min_cty; cty <= max_cty; ++cty) {
                if (!city_archive_.decompressTile(0, ctx, cty, raw_tile) || raw_tile.size() < 4) {
                    continue;
                }
                stats.source_tiles_decoded++;
                uint32_t layer_cnt = 0;
                std::memcpy(&layer_cnt, raw_tile.data(), 4);
                size_t pos = 4;

                for (uint32_t li = 0; li < layer_cnt && pos + 36 <= raw_tile.size(); ++li) {
                    char lname_raw[9]{};
                    std::memcpy(lname_raw, raw_tile.data() + pos, 8);
                    int32_t ltype = 0, fcnt = 0;
                    std::memcpy(&ltype, raw_tile.data() + pos + 8, 4);
                    std::memcpy(&fcnt, raw_tile.data() + pos + 32, 4);
                    pos += 36;
                    if (fcnt <= 0) continue;
                    if (pos + 4 > raw_tile.size()) break;

                    uint32_t blen = 0;
                    std::memcpy(&blen, raw_tile.data() + pos, 4);
                    pos += 4;
                    if (pos + blen > raw_tile.size()) break;

                    const uint8_t* payload = raw_tile.data() + pos;
                    pos += blen;
                    if (ltype != 3) continue;

                    const uint32_t v_cls = buildings_layer.internString(std::string(lname_raw));
                    size_t p = 0;
                    for (int32_t fi = 0; fi < fcnt && p + 16 <= blen; ++fi) {
                        uint16_t vcnt = 0, icnt = 0;
                        std::memcpy(&vcnt, payload + p + 12, 2);
                        std::memcpy(&icnt, payload + p + 14, 2);
                        p += 16;
                        const size_t need = static_cast<size_t>(vcnt) * 12 + static_cast<size_t>(icnt) * 2;
                        if (p + need > blen) break;

                        std::vector<std::pair<int32_t, int32_t>> verts;
                        verts.reserve(vcnt);
                        float max_height_m = 4.0f;
                        int32_t f_min_x = INT32_MAX, f_max_x = INT32_MIN;
                        int32_t f_min_y = INT32_MAX, f_max_y = INT32_MIN;
                        for (uint16_t vi = 0; vi < vcnt; ++vi) {
                            float vx = 0.0f, vy = 0.0f, vh = 0.0f;
                            std::memcpy(&vx, payload + p + vi * 12 + 0, 4);
                            std::memcpy(&vy, payload + p + vi * 12 + 4, 4);
                            std::memcpy(&vh, payload + p + vi * 12 + 8, 4);
                            if (vh > max_height_m) max_height_m = vh;
                            auto pt = toTilePx(vx, vy, city_archive_.origin_x, city_archive_.origin_y);
                            if (pt.first < f_min_x) f_min_x = pt.first;
                            if (pt.first > f_max_x) f_max_x = pt.first;
                            if (pt.second < f_min_y) f_min_y = pt.second;
                            if (pt.second > f_max_y) f_max_y = pt.second;
                            verts.push_back(pt);
                        }
                        p += static_cast<size_t>(vcnt) * 12;

                        std::vector<uint16_t> idx(icnt);
                        if (icnt > 0) {
                            std::memcpy(idx.data(), payload + p, static_cast<size_t>(icnt) * 2);
                        }
                        p += static_cast<size_t>(icnt) * 2;

                        if (f_max_x >= clip_min && f_min_x <= clip_max &&
                            f_max_y >= clip_min && f_min_y <= clip_max) {
                            const std::vector<uint32_t> tags = {
                                bld_k_class, v_cls,
                                bld_k_height, buildings_layer.internFloat(max_height_m)
                            };
                            buildings_layer.addClippedBuildingPolygonFeature(verts, idx, clip_min, clip_max, tags);
                        }
                    }
                }
            }
        }
    }

    // 3. Bug #11 & #16 Fix (v1.0.6 Refinement): Emit verified link-bound Speed Cameras / Tech Enforcement
    // at z >= 15 so camera icons hide cleanly at the exact same zoom threshold as narrow alleys!
    if (z >= 15) {
        if (network != nullptr && network->isOpen() && network->netCameraCount() > 0) {
            const auto net_cams = network->collectNetCamerasInTwd97Box(bbox);
            std::unordered_map<int64_t, uint8_t> dedup_spots;
            for (const auto& cam : net_cams) {
                const Wgs84Coord ll = GeoProjection::twd97ToWgs84(static_cast<double>(cam.x), static_cast<double>(cam.y));
                int32_t px = 0, py = 0;
                GeoProjection::wgs84ToTileLocal(ll.lon, ll.lat, z, tile_x, tile_y, extent, px, py);
                if (px < 0 || px > static_cast<int32_t>(extent) ||
                    py < 0 || py > static_cast<int32_t>(extent)) {
                    continue;
                }
                // Deduplicate bidirectional poles at the same 16m spot so map icons don't stack
                const int64_t spot_key = (static_cast<int64_t>(cam.x / 16) << 32) |
                                         static_cast<uint32_t>(cam.y / 16);
                if (dedup_spots.count(spot_key) > 0 && cam.cam_type != 4 && cam.cam_type != 5) {
                    continue;
                }
                dedup_spots[spot_key] = cam.cam_type;

                // Bug #60 Fix: Emit exact unified category IDs matching NKMapCore & Swift HUD/Detail Sheet!
                int64_t cat = 5;
                std::string lbl;
                if (cam.cam_type == 4) {
                    cat = 2; // Section Speed START
                    lbl = cam.speed_limit_kmh > 0 ? ("區間" + std::to_string(cam.speed_limit_kmh)) : "區間起點";
                } else if (cam.cam_type == 5) {
                    cat = 2; // Section Speed END
                    lbl = "區間終";
                } else if (cam.cam_type == 6) {
                    cat = 6; // AI Tech Enforcement
                    if (cam.tech_item_count == 1 && !cam.tech_items_text.empty()) {
                        // Compact label for single-purpose AI tech enforcement poles (e.g. 未禮讓行人 / 噪音 / 跨雙白線)
                        if (cam.tech_flags == 0x08ull) lbl = "未禮讓行人";
                        else if (cam.tech_flags == 0x01ull) lbl = "闖紅燈";
                        else if (cam.tech_flags == 0x10ull) lbl = "跨雙白線";
                        else if (cam.tech_flags == 0x20ull) lbl = "違規轉彎";
                        else if (cam.tech_flags == 0x40ull) lbl = "兩段左轉";
                        else if (cam.tech_flags == 0x100ull) lbl = "佔停等區";
                        else if (cam.tech_flags == 0x1000ull) lbl = "路口淨空";
                        else if (cam.tech_flags == 0x8000ull) lbl = "違規迴轉";
                        else if (cam.tech_flags == 0x20000ull) lbl = "噪音取締";
                        else if (cam.tech_flags == 0x80000ull) lbl = "跨雙黃線";
                        else if (cam.tech_flags == 0x1000000ull) lbl = "跨槽化線";
                        else lbl = "科技執法";
                    } else {
                        lbl = "科技執法";
                    }
                } else if (cam.cam_type == 3) {
                    cat = 3; // Red-Light + Speed
                    lbl = cam.speed_limit_kmh > 0 ? std::to_string(cam.speed_limit_kmh) : "闖紅燈";
                } else if (cam.cam_type == 2) {
                    cat = 7; // Pure Red-Light Camera
                    lbl = "闖紅燈";
                } else if (cam.cam_type == 1) {
                    cat = 1; // Mobile / Frequent Speed Trap
                    lbl = cam.speed_limit_kmh > 0 ? std::to_string(cam.speed_limit_kmh) : "流動測速";
                } else {
                    cat = 5; // Fixed Speed Camera
                    lbl = cam.speed_limit_kmh > 0 ? std::to_string(cam.speed_limit_kmh) : "固定測速";
                }
                const std::vector<uint32_t> tags = {
                    cam_k_cat, cameras_layer.internInt(cat),
                    cam_k_spd, cameras_layer.internInt(static_cast<int64_t>(cam.speed_limit_kmh)),
                    cam_k_lbl, cameras_layer.internString(lbl),
                    cam_k_id, cameras_layer.internInt(static_cast<int64_t>(cam.camera_id)),
                    cam_k_type, cameras_layer.internInt(static_cast<int64_t>(cam.cam_type)),
                    cam_k_extra, cameras_layer.internInt(static_cast<int64_t>(cam.zone_length_m)),
                    cam_k_road, cameras_layer.internString(cam.road_name)
                };
                cameras_layer.addPointFeature(px, py, tags);
            }
        } else if (cameras != nullptr && cameras->isOpen()) {
            const auto cams_in_tile = cameras->findInTwd97Box(bbox);
            for (const auto& cam : cams_in_tile) {
                int32_t px = 0, py = 0;
                GeoProjection::wgs84ToTileLocal(cam.wgs84.lon, cam.wgs84.lat, z, tile_x, tile_y, extent, px, py);
                if (px < 0 || px > static_cast<int32_t>(extent) ||
                    py < 0 || py > static_cast<int32_t>(extent)) {
                    continue;
                }
                std::string lbl = cam.speed_limit_kmh > 0 ? std::to_string(cam.speed_limit_kmh) : "執法";
                const std::vector<uint32_t> tags = {
                    cam_k_cat, cameras_layer.internInt(static_cast<int64_t>(cam.category)),
                    cam_k_spd, cameras_layer.internInt(static_cast<int64_t>(cam.speed_limit_kmh)),
                    cam_k_lbl, cameras_layer.internString(lbl),
                    cam_k_id, cameras_layer.internInt(static_cast<int64_t>(cam.camera_id)),
                    cam_k_type, cameras_layer.internInt(static_cast<int64_t>(cam.cam_type)),
                    cam_k_extra, cameras_layer.internInt(static_cast<int64_t>(cam.extra_length_m)),
                    cam_k_road, cameras_layer.internString(cam.road_name)
                };
                cameras_layer.addPointFeature(px, py, tags);
            }
        }
    }

    // 4. Bug #11 Fix: Emit deduplicated Traffic Light intersection locations from TrafficLight.dat (z >= 15)
    if (z >= 15 && network != nullptr && network->isOpen()) {
        const auto lights_in_tile = network->collectTrafficLightsInTwd97Box(bbox);
        const uint32_t v_tl_kind = lights_layer.internString("signal");
        const std::vector<uint32_t> tl_tags = {tl_k_kind, v_tl_kind};
        for (const auto& tl_pt : lights_in_tile) {
            const Wgs84Coord ll = GeoProjection::twd97ToWgs84(tl_pt.x, tl_pt.y);
            int32_t px = 0, py = 0;
            GeoProjection::wgs84ToTileLocal(ll.lon, ll.lat, z, tile_x, tile_y, extent, px, py);
            if (px >= 0 && px <= static_cast<int32_t>(extent) &&
                py >= 0 && py <= static_cast<int32_t>(extent)) {
                lights_layer.addPointFeature(px, py, tl_tags);
            }
        }
    }

    std::vector<uint8_t> mvt_out;
    mvt_out.reserve(32768);
    polygons_layer.appendToTileBuffer(mvt_out);
    boundaries_layer.appendToTileBuffer(mvt_out);
    section_zones_layer.appendToTileBuffer(mvt_out);
    roads_layer.appendToTileBuffer(mvt_out);
    traffic_layer.appendToTileBuffer(mvt_out);
    buildings_layer.appendToTileBuffer(mvt_out);
    labels_layer.appendToTileBuffer(mvt_out);
    cameras_layer.appendToTileBuffer(mvt_out);
    lights_layer.appendToTileBuffer(mvt_out);

    stats.polygon_features = static_cast<uint32_t>(polygons_layer.featureCount());
    stats.road_features = static_cast<uint32_t>(roads_layer.featureCount());
    stats.building_3d_features = static_cast<uint32_t>(buildings_layer.featureCount());
    stats.label_features = static_cast<uint32_t>(labels_layer.featureCount());
    stats.camera_features = static_cast<uint32_t>(cameras_layer.featureCount());
    stats.traffic_light_features = static_cast<uint32_t>(lights_layer.featureCount());
    stats.section_zone_features = static_cast<uint32_t>(section_zones_layer.featureCount());
    stats.traffic_features = static_cast<uint32_t>(traffic_layer.featureCount());
    stats.mvt_bytes = mvt_out.size();
    if (out_stats) *out_stats = stats;
    return mvt_out;
}

} // namespace nkmap
