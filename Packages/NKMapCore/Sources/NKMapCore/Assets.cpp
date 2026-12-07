#include "NKMapCore/Assets.hpp"
#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>

namespace nkmap {

// ============================================================================
// UibArchive (UIB_1.2 zero-copy PNG bundle reader)
// ============================================================================

bool UibArchive::open(const std::filesystem::path& uib_path) {
    close();
    if (!file_.open(uib_path) || file_.size() < 28) {
        return false;
    }

    const uint8_t* base = file_.data();
    if (std::memcmp(base, "UIB_1.2", 7) != 0) {
        close();
        return false;
    }

    // Bug #2 Fix (verified via libKwEngine.so UIB_FILE::open @ 0x609b98 & UIB_FILE::getName @ 0x609e24):
    //   UIB_1.2 header is 28 bytes (0x00..0x1B): "UIB_1.2\0" (8B) + date (4B) + time (4B) +
    //   count (4B @ 0x10) + str_off (4B @ 0x14) + str_sz (4B @ 0x18).
    //   Starting at offset 28 (0x1C), each 16-byte TAG_RES_HDR stores:
    //   (uint32 name_rel, uint32 type, uint32 img_off, uint32 img_sz).
    //   Verified: 28 + 8473*16 == 0x211AC == rec[0].img_off, and last_end == str_off (8473/8473 PNGs).
    uint32_t count = 0;
    uint32_t str_off = 0;
    uint32_t str_sz = 0;
    std::memcpy(&count, base + 0x10, sizeof(uint32_t));
    std::memcpy(&str_off, base + 0x14, sizeof(uint32_t));
    std::memcpy(&str_sz, base + 0x18, sizeof(uint32_t));

    if (28ull + static_cast<uint64_t>(count) * 16ull > file_.size() ||
        static_cast<uint64_t>(str_off) + static_cast<uint64_t>(str_sz) > file_.size()) {
        close();
        return false;
    }

    entries_.reserve(count);
    for (uint32_t i = 0; i < count; ++i) {
        const uint8_t* rec = base + 28 + static_cast<size_t>(i) * 16;
        uint32_t name_rel = 0, type = 0, img_off = 0, img_sz = 0;
        std::memcpy(&name_rel, rec + 0, 4);
        std::memcpy(&type, rec + 4, 4);
        std::memcpy(&img_off, rec + 8, 4);
        std::memcpy(&img_sz, rec + 12, 4);

        UibImageEntry entry;
        entry.type = type;
        entry.offset = img_off;
        entry.size = img_sz;
        if (name_rel < str_sz) {
            const char* s = reinterpret_cast<const char*>(base + str_off + name_rel);
            const size_t max_len = str_sz - name_rel;
            size_t len = 0;
            while (len < max_len && s[len] != '\0') ++len;
            entry.name.assign(s, len);
        }

        const size_t idx = entries_.size();
        if (!entry.name.empty()) {
            name_to_idx_[entry.name] = idx;
        }
        entries_.push_back(std::move(entry));
    }
    return true;
}

void UibArchive::close() {
    entries_.clear();
    name_to_idx_.clear();
    file_.close();
}

std::span<const uint8_t> UibArchive::getPngByName(std::string_view name) const noexcept {
    auto it = name_to_idx_.find(std::string(name));
    if (it == name_to_idx_.end()) return {};
    return getPngByIndex(it->second);
}

std::span<const uint8_t> UibArchive::getPngByIndex(size_t index) const noexcept {
    if (!file_.isOpen() || index >= entries_.size()) return {};
    const auto& e = entries_[index];
    if (static_cast<uint64_t>(e.offset) + static_cast<uint64_t>(e.size) > file_.size()) return {};
    return std::span<const uint8_t>(file_.data() + e.offset, e.size);
}

// ============================================================================
// GsdVoiceBank (SOUND.GSD zero-copy RIFF WAVE bank + 40-slot override registry)
// ============================================================================

bool GsdVoiceBank::open(const std::filesystem::path& gsd_path) {
    close();
    if (!file_.open(gsd_path) || file_.size() < 18) {
        return false;
    }

    const uint8_t* base = file_.data();
    uint16_t count = 0;
    std::memcpy(&count, base + 0x02, sizeof(uint16_t));
    // Bug #1 & #10 Fix (empirically verified against all 108 RIFF chunks in MAP/SND/SOUND.GSD):
    //   Bytes [0..9]       : 10-byte header (count at +0x02)
    //   Bytes [10..10+8*N) : N entries of (uint32 semantic_code, uint32 rel_offset) — code FIRST, rel_off SECOND!
    //   Bytes [10+8*N..+8) : 8-byte sentinel (last_code, total_audio_bytes)
    //   Bytes [18+8*N..]   : Concatenated RIFF WAVE audio clips (audio_base = 18 + count * 8)
    const size_t table_end = 18 + static_cast<size_t>(count) * 8;
    if (count == 0 || table_end > file_.size()) {
        close();
        return false;
    }

    const uint32_t audio_base = static_cast<uint32_t>(table_end);
    struct RawGsdIdx {
        uint32_t code;
        uint32_t rel_off;
    };
    std::vector<RawGsdIdx> raw(count);
    for (uint16_t i = 0; i < count; ++i) {
        std::memcpy(&raw[i].code, base + 10 + static_cast<size_t>(i) * 8, 4);
        std::memcpy(&raw[i].rel_off, base + 10 + static_cast<size_t>(i) * 8 + 4, 4);
    }

    entries_.reserve(count);
    for (uint16_t i = 0; i < count; ++i) {
        const uint32_t start = audio_base + raw[i].rel_off;
        const uint32_t end = (i + 1 < count)
                                 ? (audio_base + raw[i + 1].rel_off)
                                 : static_cast<uint32_t>(file_.size());
        if (start >= file_.size() || end < start || end > file_.size()) continue;

        GsdVoiceEntry e;
        e.semantic_code = raw[i].code;
        e.wav_offset = start;
        e.wav_size = end - start;
        const size_t idx = entries_.size();
        code_to_idx_.emplace(e.semantic_code, idx);
        entries_.push_back(e);
    }
    return !entries_.empty();
}

void GsdVoiceBank::close() {
    entries_.clear();
    code_to_idx_.clear();
    custom_overrides_.clear();
    file_.close();
}

void GsdVoiceBank::setCustomVoiceOverride(uint32_t semantic_code, std::filesystem::path audio_path) {
    custom_overrides_[semantic_code] = std::move(audio_path);
}

void GsdVoiceBank::clearCustomVoiceOverrides() {
    custom_overrides_.clear();
}

bool GsdVoiceBank::hasCustomOverride(uint32_t semantic_code) const noexcept {
    return custom_overrides_.find(semantic_code) != custom_overrides_.end();
}

std::filesystem::path GsdVoiceBank::customOverridePath(uint32_t semantic_code) const {
    auto it = custom_overrides_.find(semantic_code);
    return (it != custom_overrides_.end()) ? it->second : std::filesystem::path{};
}

std::span<const uint8_t> GsdVoiceBank::getDefaultWavByCode(uint32_t semantic_code) const noexcept {
    auto it = code_to_idx_.find(semantic_code);
    if (it == code_to_idx_.end()) return {};
    return getDefaultWavByIndex(it->second);
}

std::span<const uint8_t> GsdVoiceBank::getDefaultWavByIndex(size_t index) const noexcept {
    if (!file_.isOpen() || index >= entries_.size()) return {};
    const auto& e = entries_[index];
    return std::span<const uint8_t>(file_.data() + e.wav_offset, e.wav_size);
}

// ============================================================================
// CctvCatalog (MAP/CCTV/ENTRY.txt & EXIT.txt live stream metadata)
// ============================================================================

bool CctvCatalog::open(const std::filesystem::path& cctv_dir) {
    stations_.clear();
    const bool ok_entry = parseCsvFile(cctv_dir / "ENTRY.txt", false);
    const bool ok_exit = parseCsvFile(cctv_dir / "EXIT.txt", true);
    return ok_entry || ok_exit;
}

bool CctvCatalog::parseCsvFile(const std::filesystem::path& path, bool is_exit) {
    std::ifstream ifs(path, std::ios::binary);
    if (!ifs.is_open()) return false;

    std::string content((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
    // Strip UTF-8 BOM if present
    size_t pos = 0;
    if (content.size() >= 3 &&
        static_cast<uint8_t>(content[0]) == 0xEF &&
        static_cast<uint8_t>(content[1]) == 0xBB &&
        static_cast<uint8_t>(content[2]) == 0xBF) {
        pos = 3;
    }

    std::istringstream iss(content.substr(pos));
    std::string line;
    while (std::getline(iss, line)) {
        if (!line.empty() && line.back() == '\r') line.pop_back();
        if (line.empty()) continue;

        // Format: name,lon,lat,stream_id,extra,mileage_m
        std::vector<std::string> cols;
        size_t start = 0;
        while (true) {
            size_t comma = line.find(',', start);
            if (comma == std::string::npos) {
                cols.push_back(line.substr(start));
                break;
            }
            cols.push_back(line.substr(start, comma - start));
            start = comma + 1;
        }
        if (cols.size() < 4) continue;

        char* end_lon = nullptr;
        char* end_lat = nullptr;
        const double lon = std::strtod(cols[1].c_str(), &end_lon);
        const double lat = std::strtod(cols[2].c_str(), &end_lat);
        if (end_lon == cols[1].c_str() || end_lat == cols[2].c_str()) continue;

        CctvStation st;
        st.name = std::move(cols[0]);
        st.wgs84 = {lon, lat};
        st.twd97 = GeoProjection::wgs84ToTwd97(lon, lat);
        st.stream_id = std::move(cols[3]);
        if (cols.size() >= 6 && !cols[5].empty()) {
            st.mileage_m = static_cast<int32_t>(std::strtol(cols[5].c_str(), nullptr, 10));
        }
        st.is_exit = is_exit;
        stations_.push_back(std::move(st));
    }
    return !stations_.empty();
}

std::vector<CctvStation> CctvCatalog::findNear(Wgs84Coord center, double radius_m) const {
    std::vector<CctvStation> out;
    const Twd97Coord c = GeoProjection::wgs84ToTwd97(center.lon, center.lat);
    for (const auto& st : stations_) {
        if (GeoProjection::planarDistance(c.x, c.y, st.twd97.x, st.twd97.y) <= radius_m) {
            out.push_back(st);
        }
    }
    std::sort(out.begin(), out.end(), [&](const CctvStation& a, const CctvStation& b) {
        return GeoProjection::planarDistance(c.x, c.y, a.twd97.x, a.twd97.y) <
               GeoProjection::planarDistance(c.x, c.y, b.twd97.x, b.twd97.y);
    });
    return out;
}

} // namespace nkmap
