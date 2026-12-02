#pragma once
#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <span>

namespace nkmap {

// Cross-platform zero-copy read-only memory-mapped file:
// - iOS / macOS / Linux: POSIX mmap(PROT_READ, MAP_PRIVATE)
// - Windows: Win32 CreateFileMappingW / MapViewOfFile
class MappedFile {
public:
    MappedFile() noexcept = default;
    ~MappedFile() noexcept;

    MappedFile(const MappedFile&) = delete;
    MappedFile& operator=(const MappedFile&) = delete;
    MappedFile(MappedFile&& other) noexcept;
    MappedFile& operator=(MappedFile&& other) noexcept;

    bool open(const std::filesystem::path& path) noexcept;
    void close() noexcept;

    bool isOpen() const noexcept { return data_ != nullptr; }
    size_t size() const noexcept { return size_; }
    const uint8_t* data() const noexcept { return data_; }

    std::span<const uint8_t> slice(size_t offset, size_t len) const noexcept {
        if (!data_ || offset >= size_) return {};
        const size_t avail = size_ - offset;
        return {data_ + offset, len < avail ? len : avail};
    }

private:
    const uint8_t* data_ = nullptr;
    size_t size_ = 0;
#ifdef _WIN32
    void* file_handle_ = nullptr;
    void* map_handle_ = nullptr;
#else
    int fd_ = -1;
#endif
};

} // namespace nkmap
