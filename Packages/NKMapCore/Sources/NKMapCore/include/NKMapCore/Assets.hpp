#pragma once
#include "NKMapCore/GeoProjection.hpp"
#include "NKMapCore/MappedFile.hpp"
#include <cstdint>
#include <filesystem>
#include <span>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace nkmap {

// Zero-copy reader for UIB_1.2 image bundles (EntryImg800_480.uib, underpass.uib, PoiIcon24x24.uib)
// Directly slices standard PNG byte ranges out of mmap'd .uib files for SwiftUI UIImage(data:)
struct UibImageEntry {
    uint32_t type = 0;
    uint32_t offset = 0;
    uint32_t size = 0;
    std::string name;
};

class UibArchive {
public:
    bool open(const std::filesystem::path& uib_path);
    void close();

    bool isOpen() const noexcept { return file_.isOpen(); }
    size_t count() const noexcept { return entries_.size(); }
    const std::vector<UibImageEntry>& entries() const noexcept { return entries_; }

    // Zero-copy PNG byte slice by asset name (e.g. junction / underpass diagram ID) or index
    std::span<const uint8_t> getPngByName(std::string_view name) const noexcept;
    std::span<const uint8_t> getPngByIndex(size_t index) const noexcept;

private:
    MappedFile file_;
    std::vector<UibImageEntry> entries_;
    std::unordered_map<std::string, size_t> name_to_idx_;
};

// Zero-copy reader for SOUND.GSD (108 RIFF WAVE voice clips) + 40-slot VoicePackKit override support
struct GsdVoiceEntry {
    uint32_t semantic_code = 0;
    uint32_t wav_offset = 0;
    uint32_t wav_size = 0;
};

class GsdVoiceBank {
public:
    bool open(const std::filesystem::path& gsd_path);
    void close();

    bool isOpen() const noexcept { return file_.isOpen(); }
    size_t count() const noexcept { return entries_.size(); }
    const std::vector<GsdVoiceEntry>& entries() const noexcept { return entries_; }

    // Register or clear a custom user-recorded / imported audio file override for a semantic slot
    void setCustomVoiceOverride(uint32_t semantic_code, std::filesystem::path audio_path);
    void clearCustomVoiceOverrides();
    bool hasCustomOverride(uint32_t semantic_code) const noexcept;
    std::filesystem::path customOverridePath(uint32_t semantic_code) const;

    // Zero-copy RIFF WAVE bytes from default SOUND.GSD fallback
    std::span<const uint8_t> getDefaultWavByCode(uint32_t semantic_code) const noexcept;
    std::span<const uint8_t> getDefaultWavByIndex(size_t index) const noexcept;

private:
    MappedFile file_;
    std::vector<GsdVoiceEntry> entries_;
    std::unordered_map<uint32_t, size_t> code_to_idx_;
    std::unordered_map<uint32_t, std::filesystem::path> custom_overrides_;
};

// Live government freeway/expressway ramp CCTV catalog (MAP/CCTV/ENTRY.txt & EXIT.txt)
struct CctvStation {
    std::string name;       // e.g. "五股二交流道東行入口"
    Wgs84Coord wgs84{};
    Twd97Coord twd97{};
    std::string stream_id;  // e.g. "7t4K"
    int32_t mileage_m = 0;
    bool is_exit = false;
};

class CctvCatalog {
public:
    bool open(const std::filesystem::path& cctv_dir);
    size_t count() const noexcept { return stations_.size(); }
    std::vector<CctvStation> findNear(Wgs84Coord center, double radius_m = 2000.0) const;

private:
    bool parseCsvFile(const std::filesystem::path& path, bool is_exit);
    std::vector<CctvStation> stations_;
};

} // namespace nkmap
