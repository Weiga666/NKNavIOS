#include "NKMapCore/OfflineSearch.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>

namespace nkmap {

namespace {

inline int64_t packPoiCell(int32_t gx, int32_t gy) noexcept {
    return (static_cast<int64_t>(gx) << 32) | static_cast<uint32_t>(gy);
}

// Fast helper to decode an entire NAME_TABLE subfile from an already-read contiguous buffer
std::string decodeFromRawNameTable(const std::vector<uint8_t>& buf, uint32_t idx, bool normalize_digits = false) {
    if (idx == 0 || buf.size() < 16) return {};
    const size_t off_pos = 12 + static_cast<size_t>(idx) * 4;
    if (off_pos + 8 > buf.size()) return {};
    uint32_t s_off = 0, e_off = 0;
    std::memcpy(&s_off, buf.data() + off_pos, 4);
    std::memcpy(&e_off, buf.data() + off_pos + 4, 4);
    if (e_off <= s_off || e_off > buf.size()) return {};
    return FourKzVfs::utf16leToUtf8(buf.data() + s_off, e_off - s_off, normalize_digits);
}

void replaceAllUtf8(std::string& s, std::string_view from, std::string_view to) {
    if (from.empty()) return;
    size_t pos = 0;
    while ((pos = s.find(from, pos)) != std::string::npos) {
        s.replace(pos, from.size(), to);
        pos += to.size();
    }
}

} // namespace

std::string OfflineSearch::normalizeTaiwanQuery(std::string_view input) {
    std::string out;
    out.reserve(input.size());

    // Pass 1: Strip spaces, convert fullwidth ASCII (U+FF01..U+FF5E -> 0x21..0x7E), and "臺" (E8 87 BA) -> "台" (E5 8F B0)
    for (size_t i = 0; i < input.size();) {
        const uint8_t b0 = static_cast<uint8_t>(input[i]);
        if (b0 == ' ' || b0 == '\t' || b0 == '\r' || b0 == '\n') {
            ++i;
            continue;
        }
        // UTF-8 "臺" = 0xE8 0x87 0xBA
        if (i + 2 < input.size() && b0 == 0xE8 &&
            static_cast<uint8_t>(input[i + 1]) == 0x87 &&
            static_cast<uint8_t>(input[i + 2]) == 0xBA) {
            out.append("\xE5\x8F\xB0"); // "台"
            i += 3;
            continue;
        }
        // UTF-8 Fullwidth block U+FF01..U+FF5E = EF BC 81 .. EF BD 9E
        if (i + 2 < input.size() && b0 == 0xEF) {
            const uint8_t b1 = static_cast<uint8_t>(input[i + 1]);
            const uint8_t b2 = static_cast<uint8_t>(input[i + 2]);
            if (b1 == 0xBC && b2 >= 0x81 && b2 <= 0xBF) {
                out.push_back(static_cast<char>(b2 - 0x60));
                i += 3;
                continue;
            }
            if (b1 == 0xBD && b2 >= 0x80 && b2 <= 0x9E) {
                out.push_back(static_cast<char>(b2 - 0x20));
                i += 3;
                continue;
            }
        }
        out.push_back(static_cast<char>(b0));
        ++i;
    }

    // Pass 2: Convert "1段".."9段" -> "一段".."九段" for Taiwan road names
    static constexpr const char* kArabicSec[9] = {
        "1\xE6\xAE\xB5", "2\xE6\xAE\xB5", "3\xE6\xAE\xB5",
        "4\xE6\xAE\xB5", "5\xE6\xAE\xB5", "6\xE6\xAE\xB5",
        "7\xE6\xAE\xB5", "8\xE6\xAE\xB5", "9\xE6\xAE\xB5"
    };
    static constexpr const char* kChineseSec[9] = {
        "\xE4\xB8\x80\xE6\xAE\xB5", "\xE4\xBA\x8C\xE6\xAE\xB5", "\xE4\xB8\x89\xE6\xAE\xB5",
        "\xE5\x9B\x9B\xE6\xAE\xB5", "\xE4\xBA\x94\xE6\xAE\xB5", "\xE5\x85\xAD\xE6\xAE\xB5",
        "\xE4\xB8\x83\xE6\xAE\xB5", "\xE5\x85\xAB\xE6\xAE\xB5", "\xE4\xB9\x9D\xE6\xAE\xB5"
    };
    for (int k = 0; k < 9; ++k) {
        replaceAllUtf8(out, kArabicSec[k], kChineseSec[k]);
    }
    // Convert hyphenated sub-doorplates like "7-1號" -> "7之1號"
    for (size_t pos = 1; pos + 4 < out.size(); ++pos) {
        if (out[pos] == '-' &&
            out[pos - 1] >= '0' && out[pos - 1] <= '9' &&
            out[pos + 1] >= '0' && out[pos + 1] <= '9') {
            out.replace(pos, 1, "\xE4\xB9\x8B"); // "之"
        }
    }

    // DEF-11a fix: Normalize "7號之1" -> "7之1號", then strip floor/unit suffixes after "號" (e.g. "7號89樓之1" -> "7號")!
    static constexpr std::string_view kHao = "\xE8\x99\x9F";         // "號"
    static constexpr std::string_view kHaoZhi = "\xE8\x99\x9F\xE4\xB9\x8B"; // "號之"
    const size_t hz_pos = out.find(kHaoZhi);
    if (hz_pos != std::string::npos) {
        size_t d_end = hz_pos + kHaoZhi.size();
        while (d_end < out.size() && out[d_end] >= '0' && out[d_end] <= '9') ++d_end;
        if (d_end > hz_pos + kHaoZhi.size()) {
            const std::string sub_digits = out.substr(hz_pos + kHaoZhi.size(), d_end - (hz_pos + kHaoZhi.size()));
            out.replace(hz_pos, d_end - hz_pos, std::string("\xE4\xB9\x8B") + sub_digits + std::string(kHao));
        }
    }
    const size_t hao_pos = out.find(kHao);
    if (hao_pos != std::string::npos && hao_pos + kHao.size() < out.size()) {
        const std::string tail = out.substr(hao_pos + kHao.size());
        // Strip trailing floor ("樓", "F", "B1") or room ("室") suffix so "信義路五段7號89樓" hits "7號"!
        if (tail.find("\xE6\xA8\x93") != std::string::npos || // "樓"
            tail.find("\xE5\xAE\xA4") != std::string::npos || // "室"
            tail.find('F') != std::string::npos ||
            tail.find('f') != std::string::npos ||
            tail.find('B') != std::string::npos) {
            out.erase(hao_pos + kHao.size());
        }
    }
    return out;
}

bool OfflineSearch::open(const std::filesystem::path& map_root_dir) {
    close();
    const auto db_dir = map_root_dir / "DB";
    if (!addr_vfs_.open(db_dir / "addr.dbz") ||
        !poi_vfs_.open(db_dir / "poi.dbz") ||
        !inters_vfs_.open(db_dir / "inters.dbz")) {
        close();
        return false;
    }

    // 1. Load addr.dbz header, admin hierarchy (392 records), and road table (70,390 records)
    const auto hdr_info = addr_vfs_.subfileInfo("hdr");
    const auto admin_info = addr_vfs_.subfileInfo("admin");
    const auto road_info = addr_vfs_.subfileInfo("road");
    const auto road_name_info = addr_vfs_.subfileInfo("road.name");
    const auto hn_info = addr_vfs_.subfileInfo("hn");
    if (hdr_info.size < 20 || admin_info.size < 12 || road_info.size == 0 || hn_info.size == 0) {
        close();
        return false;
    }

    uint32_t hdr_words[5]{};
    if (!addr_vfs_.readBytes(hdr_info.offset, hdr_words, 20)) {
        close();
        return false;
    }
    const uint32_t admin_cnt = hdr_words[1];
    const uint32_t road_cnt = hdr_words[2];
    total_doorplates_ = hdr_words[3];
    addr_hn_vfs_offset_ = hn_info.offset;

    std::vector<uint8_t> admin_raw(admin_cnt * 20);
    if (!addr_vfs_.readBytes(admin_info.offset + 12, admin_raw.data(), admin_raw.size())) {
        close();
        return false;
    }
    const auto admin_name_info = addr_vfs_.subfileInfo("admin.name");
    std::vector<uint8_t> admin_name_buf(admin_name_info.size);
    addr_vfs_.readBytes(admin_name_info.offset, admin_name_buf.data(), admin_name_buf.size());

    admins_.resize(admin_cnt);
    for (uint32_t i = 0; i < admin_cnt; ++i) {
        const uint8_t* p = admin_raw.data() + static_cast<size_t>(i) * 20;
        uint16_t parent_idx = 0, sub_start = 0;
        uint32_t name_idx = 0;
        int32_t ax = 0, ay = 0;
        std::memcpy(&parent_idx, p + 0, 2);
        std::memcpy(&sub_start, p + 2, 2);
        std::memcpy(&name_idx, p + 4, 4);
        std::memcpy(&ax, p + 8, 4);
        std::memcpy(&ay, p + 12, 4);

        admins_[i].parent_idx = parent_idx;
        admins_[i].sub_start = sub_start;
        admins_[i].name = normalizeTaiwanQuery(decodeFromRawNameTable(admin_name_buf, name_idx, true));
        admins_[i].x = ax;
        admins_[i].y = ay;
    }
    // Populate parent_idx for towns using county sub_start ranges [0..21]
    // Fix: When c == 21 (the 22nd county), admins_[22] is already a town (not a county), so use admins_.size() as s1!
    for (uint16_t c = 0; c < 22 && c < admins_.size(); ++c) {
        const uint16_t s0 = admins_[c].sub_start;
        const uint16_t s1 = (c + 1 < 22 && static_cast<size_t>(c + 1) < admins_.size())
                                ? admins_[c + 1].sub_start
                                : static_cast<uint16_t>(admins_.size());
        for (uint16_t t = s0; t < s1 && t < admins_.size(); ++t) {
            admins_[t].parent_idx = c;
        }
    }

    // Batch-read road records + road.name table for <10ms startup
    std::vector<uint8_t> road_raw(static_cast<size_t>(road_cnt) * 16);
    std::vector<uint8_t> road_name_buf(road_name_info.size);
    if (!addr_vfs_.readBytes(road_info.offset, road_raw.data(), road_raw.size()) ||
        !addr_vfs_.readBytes(road_name_info.offset, road_name_buf.data(), road_name_buf.size())) {
        close();
        return false;
    }

    addr_roads_.resize(road_cnt);
    for (uint32_t i = 0; i < road_cnt; ++i) {
        const uint8_t* p = road_raw.data() + static_cast<size_t>(i) * 16;
        uint32_t w0 = 0, hn_start = 0;
        int32_t rx = 0, ry = 0;
        std::memcpy(&w0, p + 0, 4);
        std::memcpy(&hn_start, p + 4, 4);
        std::memcpy(&rx, p + 8, 4);
        std::memcpy(&ry, p + 12, 4);

        auto& rd = addr_roads_[i];
        rd.town_idx = static_cast<uint16_t>(w0 & 0x3FFFu);
        rd.road_name_idx = (w0 >> 14);
        rd.hn_start = hn_start;
        rd.x = rx;
        rd.y = ry;
        rd.road_name = normalizeTaiwanQuery(decodeFromRawNameTable(road_name_buf, rd.road_name_idx, true));
    }
    for (uint32_t i = 0; i < road_cnt; ++i) {
        addr_roads_[i].hn_end = (i + 1 < road_cnt) ? addr_roads_[i + 1].hn_start : total_doorplates_;
    }

    // 1b. Item #5 Enhancement: Load tiny (668 * 4B = 2.6 KB) net2hn mesh offset table for O(log N) doorplate lookup
    net2hn_rec_base_vfs_offset_ = 0;
    net2hn_total_entries_ = 0;
    net2hn_mesh_offsets_.clear();
    if (addr_vfs_.hasSubfile("net2hn")) {
        const auto n2h = addr_vfs_.subfileInfo("net2hn");
        if (n2h.size >= 36) {
            uint32_t n2h_hdr[2]{};
            if (addr_vfs_.readBytes(n2h.offset, n2h_hdr, 8)) {
                const uint32_t total_ent = n2h_hdr[0];
                const uint32_t m_cnt = n2h_hdr[1];
                const uint64_t idx_bytes = static_cast<uint64_t>(m_cnt + 1u) * 4ull;
                if (m_cnt > 0 && m_cnt <= 4096u && 28ull + idx_bytes + static_cast<uint64_t>(total_ent) * 8ull <= n2h.size) {
                    net2hn_mesh_offsets_.resize(m_cnt + 1u);
                    if (addr_vfs_.readBytes(n2h.offset + 28u, net2hn_mesh_offsets_.data(), static_cast<size_t>(idx_bytes))) {
                        net2hn_total_entries_ = total_ent;
                        net2hn_rec_base_vfs_offset_ = n2h.offset + 28u + static_cast<uint32_t>(idx_bytes);
                    } else {
                        net2hn_mesh_offsets_.clear();
                    }
                }
            }
        }
    }

    // 2. Record poi.dbz metadata only; defer building the 898,580-record 2km spatial grid until background warm-up or first searchPoi (Audit #3)
    const auto poi_body = poi_vfs_.subfileInfo("body");
    poi_body_vfs_offset_ = poi_body.offset;
    total_pois_ = poi_body.size / 48u;
    poi_grid_.clear();
    poi_grid_ready_.store(false, std::memory_order_release);

    // v1.0.22: Open zero-copy DB/pNavi.adm VTBL2.0 administrative polygon grid
    if (adm_file_.open(db_dir / "pNavi.adm") && adm_file_.size() >= 88 &&
        std::memcmp(adm_file_.data(), "VTBL2.0", 7) == 0) {
        const uint8_t* ap = adm_file_.data();
        std::memcpy(&adm_origin_x_, ap + 48, 8);
        std::memcpy(&adm_origin_y_, ap + 56, 8);
        std::memcpy(&adm_nx_, ap + 64, 2);
        std::memcpy(&adm_ny_, ap + 66, 2);
        std::memcpy(&adm_cell_w_, ap + 68, 8);
        std::memcpy(&adm_cell_h_, ap + 76, 8);
        std::memcpy(&adm_cell_count_, ap + 84, 4);
        if (adm_nx_ == 0 || adm_ny_ == 0 || adm_cell_w_ <= 1.0 || adm_cell_h_ <= 1.0 ||
            88ull + static_cast<uint64_t>(adm_cell_count_) * 28ull > adm_file_.size()) {
            adm_cell_count_ = 0;
            adm_file_.close();
        }
    }

    loaded_ = true;
    return true;
}

void OfflineSearch::ensurePoiGridBuilt() const {
    if (!loaded_ || poi_grid_ready_.load(std::memory_order_acquire)) return;
    std::lock_guard<std::mutex> lock(poi_grid_mutex_);
    if (!loaded_ || poi_grid_ready_.load(std::memory_order_relaxed)) return;

    poi_grid_.clear();
    poi_grid_.reserve(4096);
    constexpr uint32_t kBatchRecs = 4096;
    std::vector<uint8_t> batch_buf(kBatchRecs * 48);

    for (uint32_t base_idx = 0; base_idx < total_pois_; base_idx += kBatchRecs) {
        const uint32_t cnt = std::min(kBatchRecs, total_pois_ - base_idx);
        const uint64_t byte_off = static_cast<uint64_t>(poi_body_vfs_offset_) + static_cast<uint64_t>(base_idx) * 48ull;
        if (!poi_vfs_.readBytes(byte_off, batch_buf.data(), static_cast<size_t>(cnt) * 48)) {
            break;
        }
        for (uint32_t k = 0; k < cnt; ++k) {
            const uint8_t* rec = batch_buf.data() + static_cast<size_t>(k) * 48;
            uint32_t name_idx = 0;
            int32_t px = 0, py = 0;
            std::memcpy(&name_idx, rec + 0, 4);
            std::memcpy(&px, rec + 40, 4);
            std::memcpy(&py, rec + 44, 4);
            const int32_t gx = px / 2000;
            const int32_t gy = py / 2000;
            poi_grid_[packPoiCell(gx, gy)].push_back(PoiSpatialItem{base_idx + k, name_idx, px, py});
        }
    }
    poi_grid_ready_.store(true, std::memory_order_release);
}

void OfflineSearch::close() {
    loaded_ = false;
    {
        std::lock_guard<std::mutex> lock(poi_grid_mutex_);
        poi_grid_ready_.store(false, std::memory_order_release);
        poi_grid_.clear();
    }
    admins_.clear();
    addr_roads_.clear();
    net2hn_mesh_offsets_.clear();
    net2hn_rec_base_vfs_offset_ = 0;
    net2hn_total_entries_ = 0;
    total_doorplates_ = 0;
    total_pois_ = 0;
    adm_cell_count_ = 0;
    adm_file_.close();
    addr_vfs_.close();
    poi_vfs_.close();
    inters_vfs_.close();
}

std::string OfflineSearch::lookupAdminDistrict(double twd97_x, double twd97_y) const {
    if (!adm_file_.isOpen() || adm_cell_count_ == 0 || adm_nx_ == 0 || adm_ny_ == 0) {
        return {};
    }
    const uint8_t* base = adm_file_.data();
    const size_t fsize = adm_file_.size();

    const int32_t cx0 = static_cast<int32_t>(std::floor((twd97_x - adm_origin_x_) / adm_cell_w_));
    const int32_t cy0 = static_cast<int32_t>(std::floor((twd97_y - adm_origin_y_) / adm_cell_h_));

    auto findCell = [&](uint32_t cid, uint32_t& out_off, uint32_t& out_sz) -> bool {
        uint32_t lo = 0, hi = adm_cell_count_;
        while (lo < hi) {
            const uint32_t mid = lo + (hi - lo) / 2u;
            uint32_t mc = 0;
            std::memcpy(&mc, base + 88u + static_cast<size_t>(mid) * 28u, 4);
            if (mc == cid) {
                std::memcpy(&out_off, base + 88u + static_cast<size_t>(mid) * 28u + 4u, 4);
                std::memcpy(&out_sz, base + 88u + static_cast<size_t>(mid) * 28u + 8u, 4);
                return out_off + out_sz <= fsize && out_sz >= 56u;
            }
            if (mc < cid) lo = mid + 1u;
            else hi = mid;
        }
        return false;
    };

    auto testCell = [&](int32_t cx, int32_t cy) -> std::string {
        if (cx < 0 || cy < 0 || cx >= adm_nx_ || cy >= adm_ny_) return {};
        const uint32_t cid = static_cast<uint32_t>(cy) * static_cast<uint32_t>(adm_nx_) + static_cast<uint32_t>(cx);
        uint32_t off = 0, sz = 0;
        if (!findCell(cid, off, sz)) return {};

        const uint8_t* tb = base + off;
        double x0 = 0.0, y0 = 0.0, sx = 0.0, sy = 0.0;
        std::memcpy(&x0, tb + 8, 8);
        std::memcpy(&y0, tb + 16, 8);
        std::memcpy(&sx, tb + 24, 8);
        std::memcpy(&sy, tb + 32, 8);
        if (sx <= 0.0 || sy <= 0.0) return {};
        if (twd97_x < x0 - 1.0 || twd97_x > x0 + 4096.0 * sx + 1.0 ||
            twd97_y < y0 - 1.0 || twd97_y > y0 + 4096.0 * sy + 1.0) {
            return {};
        }

        uint32_t pcnt = 0, gbytes = 0;
        std::memcpy(&pcnt, tb + 40, 4);
        std::memcpy(&gbytes, tb + 44, 4);
        const size_t gbase = 48u + static_cast<size_t>(pcnt) * 8u;
        if (pcnt == 0 || pcnt > 1024 || gbase + gbytes > sz) return {};

        std::vector<std::pair<double, double>> pts;
        for (uint32_t i = 0; i < pcnt; ++i) {
            uint32_t parts = 0, poff = 0;
            std::memcpy(&parts, tb + 48u + static_cast<size_t>(i) * 8u, 4);
            std::memcpy(&poff, tb + 48u + static_cast<size_t>(i) * 8u + 4u, 4);
            uint32_t next_off = gbytes;
            if (i + 1u < pcnt) {
                std::memcpy(&next_off, tb + 48u + static_cast<size_t>(i + 1u) * 8u + 4u, 4);
            }
            if (poff >= next_off || next_off > gbytes) continue;

            const uint8_t* pb = tb + gbase + poff;
            const size_t plen = next_off - poff;
            size_t pos = 0;
            bool inside_poly = false;
            bool ok = true;
            for (uint32_t prt = 0; prt < parts; ++prt) {
                if (pos + 2u > plen) { ok = false; break; }
                const uint8_t flags = pb[pos++];
                uint16_t npts = 0;
                if ((flags & 0x80u) != 0) {
                    if (pos + 2u > plen) { ok = false; break; }
                    std::memcpy(&npts, pb + pos, 2);
                    pos += 2u;
                } else {
                    npts = pb[pos++];
                }
                if (pos + static_cast<size_t>(npts) * 3u > plen) { ok = false; break; }
                pts.clear();
                pts.reserve(npts);
                for (uint16_t k = 0; k < npts; ++k) {
                    const uint8_t b0 = pb[pos++];
                    const uint8_t b1 = pb[pos++];
                    const uint8_t b2 = pb[pos++];
                    const uint16_t qx = static_cast<uint16_t>((static_cast<uint16_t>(b0) << 4) | (b1 >> 4));
                    const uint16_t qy = static_cast<uint16_t>((static_cast<uint16_t>(b1 & 0x0Fu) << 8) | b2);
                    pts.emplace_back(x0 + static_cast<double>(qx) * sx, y0 + static_cast<double>(qy) * sy);
                }
                if (pts.size() >= 3) {
                    bool ring_in = false;
                    size_t j = pts.size() - 1;
                    for (size_t k = 0; k < pts.size(); ++k) {
                        const double xi = pts[k].first, yi = pts[k].second;
                        const double xj = pts[j].first, yj = pts[j].second;
                        if (((yi > twd97_y) != (yj > twd97_y)) &&
                            (twd97_x < (xj - xi) * (twd97_y - yi) / (yj - yi) + xi)) {
                            ring_in = !ring_in;
                        }
                        j = k;
                    }
                    if (ring_in) inside_poly = !inside_poly;
                }
            }
            if (!ok || pos >= plen) continue;
            const uint8_t slen = pb[pos++];
            if (inside_poly && slen > 0 && pos + slen <= plen) {
                std::string raw(reinterpret_cast<const char*>(pb + pos), slen);
                // Strip internal space ("台北市 信義區" -> "台北市信義區")
                raw.erase(std::remove(raw.begin(), raw.end(), ' '), raw.end());
                return raw;
            }
        }
        return {};
    };

    // Cells in VTBL2.0 can span up to 4x4 grid units from their SW origin -> probe local neighborhood (dx, dy in 0..-3)
    for (int32_t d = 0; d <= 3; ++d) {
        for (int32_t dx = 0; dx <= d; ++dx) {
            for (int32_t dy = 0; dy <= d; ++dy) {
                if (std::max(dx, dy) != d) continue;
                if (std::string hit = testCell(cx0 - dx, cy0 - dy); !hit.empty()) {
                    return hit;
                }
            }
        }
    }
    return {};
}

std::string OfflineSearch::findNearestDoorplateForLink(
    uint16_t mesh_id, uint16_t local_link_id, double dist_along_link_m) const {
    if (!loaded_ || net2hn_mesh_offsets_.size() < 2 ||
        static_cast<size_t>(mesh_id) + 1 >= net2hn_mesh_offsets_.size()) {
        return {};
    }

    const uint32_t m_start = net2hn_mesh_offsets_[mesh_id];
    const uint32_t m_end = net2hn_mesh_offsets_[mesh_id + 1];
    if (m_start >= m_end || m_end > net2hn_total_entries_) return {};

    auto readLidAt = [&](uint32_t idx, uint16_t& out_lid) -> bool {
        const uint64_t off = static_cast<uint64_t>(net2hn_rec_base_vfs_offset_) + static_cast<uint64_t>(idx) * 8ull;
        return addr_vfs_.readBytes(off, &out_lid, 2);
    };

    // Binary search for lower bound of local_link_id within [m_start, m_end)
    uint32_t lo = m_start;
    uint32_t hi = m_end;
    while (lo < hi) {
        const uint32_t mid = lo + ((hi - lo) >> 1);
        uint16_t mid_lid = 0;
        if (!readLidAt(mid, mid_lid)) return {};
        if (mid_lid < local_link_id) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    if (lo >= m_end) return {};

    // Read up to 64 contiguous 8-byte entries starting at lower bound in a single VFS read
    const uint32_t batch_cnt = std::min<uint32_t>(64u, m_end - lo);
    std::vector<uint8_t> buf(static_cast<size_t>(batch_cnt) * 8u);
    const uint64_t batch_off = static_cast<uint64_t>(net2hn_rec_base_vfs_offset_) + static_cast<uint64_t>(lo) * 8ull;
    if (!addr_vfs_.readBytes(batch_off, buf.data(), buf.size())) return {};

    double best_diff = 1e18;
    uint32_t best_hn_idx = UINT32_MAX;
    for (uint32_t k = 0; k < batch_cnt; ++k) {
        uint16_t lid = 0, dist_side = 0;
        uint32_t hn_idx = 0;
        std::memcpy(&lid, buf.data() + static_cast<size_t>(k) * 8u, 2);
        if (lid != local_link_id) break;
        std::memcpy(&dist_side, buf.data() + static_cast<size_t>(k) * 8u + 2, 2);
        std::memcpy(&hn_idx, buf.data() + static_cast<size_t>(k) * 8u + 4, 4);
        const double d_m = static_cast<double>(dist_side & 0x3FFFu);
        const double diff = std::abs(d_m - dist_along_link_m);
        if (diff < best_diff && hn_idx < total_doorplates_) {
            best_diff = diff;
            best_hn_idx = hn_idx;
        }
    }
    if (best_hn_idx == UINT32_MAX) return {};

    // Read the single 20-byte hn record and decode its UTF-16LE doorplate string
    uint8_t hn_rec[20]{};
    const uint64_t hn_off = static_cast<uint64_t>(addr_hn_vfs_offset_) + static_cast<uint64_t>(best_hn_idx) * 20ull;
    if (!addr_vfs_.readBytes(hn_off, hn_rec, 20)) return {};
    uint32_t hn_name_idx = 0;
    std::memcpy(&hn_name_idx, hn_rec + 4, 4);
    return normalizeTaiwanQuery(addr_vfs_.readNameTableEntry("hn.name", hn_name_idx, false));
}

std::vector<AddressResult> OfflineSearch::searchAddress(std::string_view query, size_t max_results) const {
    std::vector<AddressResult> results;
    if (!loaded_ || query.empty()) return results;

    std::string rem = normalizeTaiwanQuery(query);
    if (rem.empty()) return results;

    // 1. Optional County prefix match (indices 0..21)
    int matched_county = -1;
    for (int c = 0; c < 22 && c < static_cast<int>(admins_.size()); ++c) {
        const auto& cname = admins_[c].name;
        if (!cname.empty() && rem.rfind(cname, 0) == 0) {
            matched_county = c;
            rem.erase(0, cname.size());
            break;
        }
    }

    // 2. Optional Town/District prefix match
    int matched_town = -1;
    const size_t town_begin = (matched_county >= 0) ? admins_[matched_county].sub_start : 22;
    const size_t town_end = (matched_county >= 0 && matched_county + 1 < 22 && matched_county + 1 < static_cast<int>(admins_.size()))
                                ? admins_[matched_county + 1].sub_start
                                : admins_.size();
    for (size_t t = town_begin; t < town_end && t < admins_.size(); ++t) {
        const auto& tname = admins_[t].name;
        if (!tname.empty() && rem.rfind(tname, 0) == 0) {
            matched_town = static_cast<int>(t);
            rem.erase(0, tname.size());
            break;
        }
    }

    // 3. Match candidate roads and remaining doorplate suffix (e.g. "7號", "8巷7號")
    struct CandidateRoad {
        uint32_t road_idx;
        std::string hn_query;
    };
    std::vector<CandidateRoad> candidates;
    for (uint32_t ri = 0; ri < addr_roads_.size(); ++ri) {
        const auto& rd = addr_roads_[ri];
        if (rd.road_name.empty() || rd.town_idx >= admins_.size()) continue;
        const uint16_t pidx = admins_[rd.town_idx].parent_idx;
        if (pidx >= admins_.size()) continue;
        if (matched_town >= 0 && rd.town_idx != static_cast<uint16_t>(matched_town)) continue;
        if (matched_county >= 0 && pidx != static_cast<uint16_t>(matched_county)) continue;

        if (rem.rfind(rd.road_name, 0) == 0) {
            candidates.push_back({ri, rem.substr(rd.road_name.size())});
        }
    }

    // Fuzzy road-name fallback if user typed a partial road name (e.g. "信義路" without "五段")
    if (candidates.empty() && rem.size() >= 6) {
        for (uint32_t ri = 0; ri < addr_roads_.size() && candidates.size() < max_results * 2; ++ri) {
            const auto& rd = addr_roads_[ri];
            if (rd.road_name.empty() || rd.town_idx >= admins_.size()) continue;
            const uint16_t pidx = admins_[rd.town_idx].parent_idx;
            if (pidx >= admins_.size()) continue;
            if (matched_town >= 0 && rd.town_idx != static_cast<uint16_t>(matched_town)) continue;
            if (matched_county >= 0 && pidx != static_cast<uint16_t>(matched_county)) continue;

            if (rd.road_name.find(rem) != std::string::npos) {
                candidates.push_back({ri, {}});
            }
        }
    }

    // Ensure "號" suffix when user typed bare digits at end (e.g. "信義路五段7" -> "7號")
    for (auto& cand : candidates) {
        if (!cand.hn_query.empty() && cand.hn_query.back() >= '0' && cand.hn_query.back() <= '9') {
            cand.hn_query.append("\xE8\x99\x9F"); // "號"
        }
    }

    // Two-pass doorplate scan: exact match first, prefix/substring match second
    for (int pass = 0; pass < 2 && results.size() < max_results; ++pass) {
        for (const auto& cand : candidates) {
            if (results.size() >= max_results) break;
            const auto& rd = addr_roads_[cand.road_idx];
            const auto& town = admins_[rd.town_idx];
            const auto& county = admins_[town.parent_idx];

            if (cand.hn_query.empty()) {
                if (pass == 0) {
                    AddressResult ar;
                    ar.county = county.name;
                    ar.town = town.name;
                    ar.road = rd.road_name;
                    ar.full_address = ar.county + ar.town + ar.road;
                    ar.twd97 = {static_cast<double>(rd.x), static_cast<double>(rd.y)};
                    ar.wgs84 = GeoProjection::twd97ToWgs84(ar.twd97.x, ar.twd97.y);
                    results.push_back(std::move(ar));
                }
                continue;
            }

            const uint32_t cnt = rd.hn_end - rd.hn_start;
            if (cnt == 0) continue;
            std::vector<uint8_t> hn_buf(static_cast<size_t>(cnt) * 20);
            const uint64_t off = static_cast<uint64_t>(addr_hn_vfs_offset_) + static_cast<uint64_t>(rd.hn_start) * 20ull;
            if (!addr_vfs_.readBytes(off, hn_buf.data(), hn_buf.size())) continue;

            for (uint32_t k = 0; k < cnt && results.size() < max_results; ++k) {
                const uint8_t* p = hn_buf.data() + static_cast<size_t>(k) * 20;
                uint32_t hn_name_idx = 0;
                int32_t hx = 0, hy = 0;
                std::memcpy(&hn_name_idx, p + 4, 4);
                std::memcpy(&hx, p + 8, 4);
                std::memcpy(&hy, p + 12, 4);

                std::string hname = normalizeTaiwanQuery(addr_vfs_.readNameTableEntry("hn.name", hn_name_idx, false));
                const bool match = (pass == 0) ? (hname == cand.hn_query)
                                               : (hname != cand.hn_query && hname.find(cand.hn_query) != std::string::npos);
                if (!match) continue;

                AddressResult ar;
                ar.county = county.name;
                ar.town = town.name;
                ar.road = rd.road_name;
                ar.doorplate = std::move(hname);
                ar.full_address = ar.county + ar.town + ar.road + ar.doorplate;
                ar.twd97 = {static_cast<double>(hx), static_cast<double>(hy)};
                ar.wgs84 = GeoProjection::twd97ToWgs84(ar.twd97.x, ar.twd97.y);
                results.push_back(std::move(ar));
            }
        }
    }
    return results;
}

std::vector<PoiResult> OfflineSearch::searchPoi(
    std::string_view keyword, Wgs84Coord center, double max_radius_m, size_t max_results) const {
    std::vector<PoiResult> out;
    if (!loaded_ || max_radius_m <= 0.0) return out;
    ensurePoiGridBuilt();

    const std::string norm_kw = normalizeTaiwanQuery(keyword);
    const Twd97Coord c = GeoProjection::wgs84ToTwd97(center.lon, center.lat);
    const int32_t min_gx = static_cast<int32_t>(std::floor((c.x - max_radius_m) / 2000.0));
    const int32_t max_gx = static_cast<int32_t>(std::floor((c.x + max_radius_m) / 2000.0));
    const int32_t min_gy = static_cast<int32_t>(std::floor((c.y - max_radius_m) / 2000.0));
    const int32_t max_gy = static_cast<int32_t>(std::floor((c.y + max_radius_m) / 2000.0));

    struct Cand {
        uint32_t poi_id;
        double dist;
    };
    std::vector<Cand> cands;

    for (int32_t gx = min_gx; gx <= max_gx; ++gx) {
        for (int32_t gy = min_gy; gy <= max_gy; ++gy) {
            auto it = poi_grid_.find(packPoiCell(gx, gy));
            if (it == poi_grid_.end()) continue;
            for (const auto& item : it->second) {
                const double d = GeoProjection::planarDistance(c.x, c.y, item.x, item.y);
                if (d > max_radius_m) continue;
                if (!norm_kw.empty()) {
                    const std::string nm = normalizeTaiwanQuery(poi_vfs_.readNameTableEntry("body.string", item.name_idx, false));
                    if (nm.find(norm_kw) == std::string::npos) continue;
                }
                cands.push_back({item.poi_id, d});
            }
        }
    }

    std::sort(cands.begin(), cands.end(), [](const Cand& a, const Cand& b) {
        return a.dist < b.dist;
    });
    if (cands.size() > max_results) cands.resize(max_results);

    out.reserve(cands.size());
    for (const auto& cd : cands) {
        uint8_t rec[48]{};
        const uint64_t off = static_cast<uint64_t>(poi_body_vfs_offset_) + static_cast<uint64_t>(cd.poi_id) * 48ull;
        if (!poi_vfs_.readBytes(off, rec, 48)) continue;

        uint32_t name_idx = 0, alias_idx = 0, road_idx = 0, hn_idx = 0, tel_idx = 0, kind = 0;
        int32_t px = 0, py = 0;
        std::memcpy(&name_idx, rec + 0, 4);
        std::memcpy(&alias_idx, rec + 4, 4);
        std::memcpy(&road_idx, rec + 8, 4);
        std::memcpy(&hn_idx, rec + 12, 4);
        std::memcpy(&tel_idx, rec + 16, 4);
        std::memcpy(&kind, rec + 28, 4);
        std::memcpy(&px, rec + 40, 4);
        std::memcpy(&py, rec + 44, 4);

        PoiResult pr;
        pr.poi_id = cd.poi_id;
        pr.name = poi_vfs_.readNameTableEntry("body.string", name_idx, false);
        pr.branch_or_alias = poi_vfs_.readNameTableEntry("body.string", alias_idx, false);
        const std::string r_str = poi_vfs_.readNameTableEntry("body.road", road_idx, false);
        const std::string h_str = normalizeTaiwanQuery(poi_vfs_.readNameTableEntry("body.hn", hn_idx, false));
        pr.full_address = r_str + h_str;
        pr.phone = poi_vfs_.readNameTableEntry("body.tel", tel_idx, true);
        pr.kind_code = kind;
        pr.distance_m = cd.dist;
        pr.twd97 = {static_cast<double>(px), static_cast<double>(py)};
        pr.wgs84 = GeoProjection::twd97ToWgs84(pr.twd97.x, pr.twd97.y);
        out.push_back(std::move(pr));
    }
    return out;
}

std::vector<IntersectionResult> OfflineSearch::searchIntersection(
    std::string_view road_a, std::string_view road_b,
    std::string_view county_or_town_hint, size_t max_results) const {
    std::vector<IntersectionResult> out;
    if (!loaded_ || road_a.empty() || road_b.empty()) return out;

    const std::string na = normalizeTaiwanQuery(road_a);
    const std::string nb = normalizeTaiwanQuery(road_b);
    const std::string nhint = normalizeTaiwanQuery(county_or_town_hint);

    const auto hdr_info = inters_vfs_.subfileInfo("hdr");
    const auto road_info = inters_vfs_.subfileInfo("road");
    const auto body_info = inters_vfs_.subfileInfo("body");
    const auto name_info = inters_vfs_.subfileInfo("name");
    if (hdr_info.size < 20 || road_info.size == 0 || body_info.size == 0) return out;

    uint32_t hdr[5]{};
    inters_vfs_.readBytes(hdr_info.offset, hdr, 20);
    const uint32_t road_cnt = hdr[2];
    const uint32_t body_cnt = hdr[3];

    std::vector<uint8_t> road_buf(static_cast<size_t>(road_cnt) * 16);
    std::vector<uint8_t> name_buf(name_info.size);
    if (!inters_vfs_.readBytes(road_info.offset, road_buf.data(), road_buf.size()) ||
        !inters_vfs_.readBytes(name_info.offset, name_buf.data(), name_buf.size())) {
        return out;
    }

    auto getRoadMeta = [&](uint32_t r_id, uint16_t& town_idx, std::string& r_name, uint32_t& b_start, uint32_t& b_end) {
        const uint8_t* p = road_buf.data() + static_cast<size_t>(r_id) * 16;
        uint32_t w0 = 0;
        std::memcpy(&w0, p + 0, 4);
        std::memcpy(&b_start, p + 12, 4);
        if (r_id + 1 < road_cnt) {
            std::memcpy(&b_end, road_buf.data() + static_cast<size_t>(r_id + 1) * 16 + 12, 4);
        } else {
            b_end = body_cnt;
        }
        town_idx = static_cast<uint16_t>(w0 & 0x3FFFu);
        r_name = normalizeTaiwanQuery(decodeFromRawNameTable(name_buf, w0 >> 16, true));
    };

    for (uint32_t ri = 0; ri < road_cnt && out.size() < max_results; ++ri) {
        uint16_t town_idx = 0;
        std::string rname_a;
        uint32_t b_start = 0, b_end = 0;
        getRoadMeta(ri, town_idx, rname_a, b_start, b_end);
        if (rname_a.find(na) == std::string::npos || b_end <= b_start) continue;

        if (!nhint.empty() && town_idx < admins_.size()) {
            const auto& tname = admins_[town_idx].name;
            const uint16_t pidx = admins_[town_idx].parent_idx;
            const std::string cname = (pidx < admins_.size()) ? admins_[pidx].name : std::string{};
            if ((cname + tname).find(nhint) == std::string::npos) continue;
        }

        const uint32_t cnt = b_end - b_start;
        std::vector<uint8_t> b_buf(static_cast<size_t>(cnt) * 16);
        if (!inters_vfs_.readBytes(body_info.offset + static_cast<uint64_t>(b_start) * 16ull, b_buf.data(), b_buf.size())) {
            continue;
        }
        for (uint32_t k = 0; k < cnt && out.size() < max_results; ++k) {
            const uint8_t* bp = b_buf.data() + static_cast<size_t>(k) * 16;
            uint32_t r2_name_idx = 0;
            int32_t ix = 0, iy = 0;
            std::memcpy(&r2_name_idx, bp + 4, 4);
            std::memcpy(&ix, bp + 8, 4);
            std::memcpy(&iy, bp + 12, 4);

            const std::string rname_b = normalizeTaiwanQuery(decodeFromRawNameTable(name_buf, r2_name_idx, true));
            if (rname_b.empty() || rname_b.find(nb) == std::string::npos) continue;

            IntersectionResult ir;
            if (town_idx < admins_.size()) {
                ir.town = admins_[town_idx].name;
                const uint16_t pidx = admins_[town_idx].parent_idx;
                if (pidx < admins_.size()) {
                    ir.county = admins_[pidx].name;
                }
            }
            ir.road_a = rname_a;
            ir.road_b = rname_b;
            ir.description = ir.county + ir.town + " " + ir.road_a + " \xC3\x97 " + ir.road_b;
            ir.twd97 = {static_cast<double>(ix), static_cast<double>(iy)};
            ir.wgs84 = GeoProjection::twd97ToWgs84(ir.twd97.x, ir.twd97.y);
            out.push_back(std::move(ir));
        }
    }
    return out;
}

} // namespace nkmap
