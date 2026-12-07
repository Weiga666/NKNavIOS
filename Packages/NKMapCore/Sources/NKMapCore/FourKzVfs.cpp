#include "NKMapCore/FourKzVfs.hpp"
#include "NKMapCore/ZlibCompat.hpp"
#include <algorithm>
#include <cstring>

namespace nkmap {

FourKzVfs::FourKzVfs(size_t blocks_per_shard)
    : blocks_per_shard_(blocks_per_shard > 0 ? blocks_per_shard : 64) {}

void FourKzVfs::close() {
    for (auto& shard : shards_) {
        std::lock_guard<std::mutex> lk(shard.mtx);
        shard.index.clear();
        shard.lru.clear();
    }
    subfiles_.clear();
    offset_table_ = nullptr;
    uncompressed_size_ = 0;
    num_blocks_ = 0;
    file_.close();
}

bool FourKzVfs::openRawStream(const std::filesystem::path& dbz_path) {
    close();
    if (!file_.open(dbz_path) || file_.size() < 0x28) {
        close();
        return false;
    }
    const uint8_t* p = file_.data();
    if (std::memcmp(p, "4Kz\0", 4) != 0) {
        close();
        return false;
    }
    uint32_t version = 0;
    std::memcpy(&version, p + 4, 4);
    std::memcpy(&uncompressed_size_, p + 8, 8);
    std::memcpy(&block_size_, p + 16, 4);
    if (block_size_ == 0 || uncompressed_size_ == 0) {
        close();
        return false;
    }
    num_blocks_ = static_cast<uint32_t>((uncompressed_size_ + block_size_ - 1) / block_size_);
    const size_t table_end = 0x20 + static_cast<size_t>(num_blocks_ + 1) * sizeof(uint32_t);
    if (file_.size() < table_end) {
        close();
        return false;
    }
    offset_table_ = reinterpret_cast<const uint32_t*>(p + 0x20);
    return true;
}

bool FourKzVfs::open(const std::filesystem::path& dbz_path) {
    if (!openRawStream(dbz_path)) {
        return false;
    }

    // Parse inner 40-byte VFS directory
    uint32_t vfs_hdr[2] = {0, 0};
    if (!readBytes(0, vfs_hdr, sizeof(vfs_hdr)) || vfs_hdr[1] > 4096) {
        close();
        return false;
    }
    const uint32_t sub_cnt = vfs_hdr[1];
    std::vector<uint8_t> dir_buf(static_cast<size_t>(sub_cnt) * 40);
    if (!readBytes(8, dir_buf.data(), dir_buf.size())) {
        close();
        return false;
    }
    for (uint32_t i = 0; i < sub_cnt; ++i) {
        const uint8_t* ent = dir_buf.data() + static_cast<size_t>(i) * 40;
        char name_buf[33] = {};
        std::memcpy(name_buf, ent, 32);
        VfsSubfileInfo info{};
        std::memcpy(&info.offset, ent + 32, 4);
        std::memcpy(&info.size, ent + 36, 4);
        subfiles_.emplace(std::string(name_buf), info);
    }
    return true;
}

const std::vector<uint8_t>* FourKzVfs::getDecompressedBlock(
    uint32_t block_idx, std::unique_lock<std::mutex>& out_lock) const {
    if (block_idx >= num_blocks_) {
        return nullptr;
    }
    const Shard& shard = shards_[block_idx & (kNumShards - 1)];
    out_lock = std::unique_lock<std::mutex>(shard.mtx);

    auto it = shard.index.find(block_idx);
    if (it != shard.index.end()) {
        shard.lru.splice(shard.lru.begin(), shard.lru, it->second);
        return &it->second->second;
    }

    uint32_t comp_start = 0, comp_end = 0;
    std::memcpy(&comp_start, offset_table_ + block_idx, 4);
    std::memcpy(&comp_end, offset_table_ + block_idx + 1, 4);
    if (comp_end <= comp_start || comp_end > file_.size()) {
        return nullptr;
    }

    std::vector<uint8_t> buf(block_size_);
    uLongf dest_len = block_size_;
    const int zrc = ::uncompress(buf.data(), &dest_len,
                                 file_.data() + comp_start,
                                 static_cast<uLong>(comp_end - comp_start));
    if (zrc != Z_OK) {
        return nullptr;
    }
    buf.resize(static_cast<size_t>(dest_len));

    if (shard.lru.size() >= blocks_per_shard_) {
        const uint32_t evict_key = shard.lru.back().first;
        shard.index.erase(evict_key);
        shard.lru.pop_back();
    }
    shard.lru.emplace_front(block_idx, std::move(buf));
    shard.index[block_idx] = shard.lru.begin();
    return &shard.lru.front().second;
}

bool FourKzVfs::readBytes(uint64_t offset, void* dst, size_t len) const {
    if (!file_.isOpen() || offset + len > uncompressed_size_) {
        return false;
    }
    uint8_t* out = static_cast<uint8_t*>(dst);
    uint64_t cur = offset;
    size_t rem = len;
    while (rem > 0) {
        const uint32_t bidx = static_cast<uint32_t>(cur / block_size_);
        const size_t boff = static_cast<size_t>(cur % block_size_);
        std::unique_lock<std::mutex> lk;
        const auto* blk = getDecompressedBlock(bidx, lk);
        if (!blk || boff >= blk->size()) {
            return false;
        }
        const size_t take = std::min(rem, blk->size() - boff);
        std::memcpy(out, blk->data() + boff, take);
        out += take;
        cur += take;
        rem -= take;
    }
    return true;
}

bool FourKzVfs::hasSubfile(std::string_view name) const {
    return subfiles_.find(std::string(name)) != subfiles_.end();
}

VfsSubfileInfo FourKzVfs::subfileInfo(std::string_view name) const {
    auto it = subfiles_.find(std::string(name));
    return it != subfiles_.end() ? it->second : VfsSubfileInfo{};
}

std::string FourKzVfs::utf16leToUtf8(const uint8_t* bytes, size_t byte_len, bool normalize_fullwidth_digits) {
    std::string out;
    out.reserve(byte_len * 3 / 2);
    const size_t count = byte_len / 2;
    for (size_t i = 0; i < count; ++i) {
        uint16_t ch = static_cast<uint16_t>(bytes[i * 2] | (bytes[i * 2 + 1] << 8));
        if (ch == 0) break;
        if (normalize_fullwidth_digits && ch >= 0xFF10 && ch <= 0xFF19) {
            ch = static_cast<uint16_t>(ch - 0xFEE0); // '０'..'９' -> '0'..'9'
        }
        uint32_t cp = ch;
        if (ch >= 0xD800 && ch <= 0xDBFF && i + 1 < count) {
            const uint16_t lo = static_cast<uint16_t>(bytes[(i + 1) * 2] | (bytes[(i + 1) * 2 + 1] << 8));
            if (lo >= 0xDC00 && lo <= 0xDFFF) {
                cp = 0x10000 + (((ch - 0xD800) << 10) | (lo - 0xDC00));
                ++i;
            }
        }
        if (cp < 0x80) {
            out.push_back(static_cast<char>(cp));
        } else if (cp < 0x800) {
            out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else if (cp < 0x10000) {
            out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else {
            out.push_back(static_cast<char>(0xF0 | (cp >> 18)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        }
    }
    return out;
}

std::string FourKzVfs::readNameTableEntry(std::string_view subfile, uint32_t index, bool is_ascii) const {
    if (index == 0) return {};
    const auto sf = subfileInfo(subfile);
    if (sf.size < 16) return {};
    const uint64_t idx_pos = static_cast<uint64_t>(sf.offset) + 12 + static_cast<uint64_t>(index) * 4;
    if (idx_pos + 8 > static_cast<uint64_t>(sf.offset) + sf.size) return {};
    uint32_t offs[2] = {0, 0};
    if (!readBytes(idx_pos, offs, 8)) return {};
    if (offs[1] <= offs[0] || offs[1] - offs[0] > 1024) return {};
    const size_t slen = offs[1] - offs[0];
    if (offs[0] + slen > sf.size) return {};

    uint8_t stack_buf[1024];
    if (!readBytes(static_cast<uint64_t>(sf.offset) + offs[0], stack_buf, slen)) return {};
    if (is_ascii) {
        size_t actual = 0;
        while (actual < slen && stack_buf[actual] != 0) ++actual;
        return std::string(reinterpret_cast<const char*>(stack_buf), actual);
    }
    return utf16leToUtf8(stack_buf, slen, true);
}

} // namespace nkmap
