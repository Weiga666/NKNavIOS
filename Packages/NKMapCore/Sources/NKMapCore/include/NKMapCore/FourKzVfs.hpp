#pragma once
#include "NKMapCore/MappedFile.hpp"
#include <array>
#include <cstdint>
#include <filesystem>
#include <list>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace nkmap {

struct VfsSubfileInfo {
    uint32_t offset = 0;
    uint32_t size = 0;
};

// Thread-safe 16-way sharded LRU 4Kz random-access block reader + 40-byte VFS + NAME_TABLE decoder.
// Default cache: 16 shards * 256 blocks * 4096B = 16 MiB RAM ceiling for a 606 MiB uncompressed .dbz!
class FourKzVfs {
public:
    explicit FourKzVfs(size_t blocks_per_shard = 256);

    bool open(const std::filesystem::path& dbz_path);
    bool openRawStream(const std::filesystem::path& dbz_path);
    void close();

    bool isOpen() const noexcept { return file_.isOpen(); }
    uint64_t uncompressedSize() const noexcept { return uncompressed_size_; }

    bool readBytes(uint64_t offset, void* dst, size_t len) const;

    bool hasSubfile(std::string_view name) const;
    VfsSubfileInfo subfileInfo(std::string_view name) const;

    // Decode UTF-16LE (converted to UTF-8) or raw ASCII/UTF-8 string from a NAME_TABLE subfile
    std::string readNameTableEntry(std::string_view subfile, uint32_t index, bool is_ascii = false) const;

    // Convert UTF-16LE byte buffer to UTF-8 std::string (with optional fullwidth digit normalization)
    static std::string utf16leToUtf8(const uint8_t* bytes, size_t byte_len, bool normalize_fullwidth_digits = false);

private:
    static constexpr size_t kNumShards = 16;

    struct Shard {
        mutable std::mutex mtx;
        mutable std::list<std::pair<uint32_t, std::vector<uint8_t>>> lru;
        mutable std::unordered_map<uint32_t, decltype(lru)::iterator> index;
    };

    const std::vector<uint8_t>* getDecompressedBlock(uint32_t block_idx, std::unique_lock<std::mutex>& out_lock) const;

    MappedFile file_;
    uint64_t uncompressed_size_ = 0;
    uint32_t block_size_ = 4096;
    uint32_t num_blocks_ = 0;
    const uint32_t* offset_table_ = nullptr; // Points directly into mmap'd file at +0x20!
    size_t blocks_per_shard_ = 256;
    std::array<Shard, kNumShards> shards_;
    std::unordered_map<std::string, VfsSubfileInfo> subfiles_;
};

} // namespace nkmap
