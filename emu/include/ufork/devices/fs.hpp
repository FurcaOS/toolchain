// The file-system device, key 103 (uFork fs_dev.md, js fs_dev.js), served
// as a dynamic device by the host device. Paths and data are blobs of the
// blob device; files are host proxies with a requestor interface. Every
// request completes within its event, so a file is never busy.
#pragma once

#include <map>

#include "ufork/devices/blob.hpp"
#include "ufork/devices/host.hpp"
#include "ufork/devices/sandbox.hpp"

namespace ufork::devices {

// The constants of dev.asm.
inline constexpr Num FS_FILE = 0;
inline constexpr Num FS_META = 1;
inline constexpr Num FS_SIZE = 0;
inline constexpr Num FS_BEGIN = 0;

class FsDevice final : public DynamicDevice {
public:
    // `blobs` is the blob device of the same machine.
    FsDevice(Sandbox sandbox, BlobDevice& blobs) : sandbox_{std::move(sandbox)}, blobs_{blobs} {}

    Status handle_event(HostContext& ctx, Num object, const EventRef& event) override;
    void drop_object(HostContext& ctx, Num object) override;

    [[nodiscard]] std::size_t open_files() const noexcept { return files_.size(); }

private:
    Status device_request(HostContext& ctx, const EventRef& e, Word callback, Word input);
    Status file_request(HostContext& ctx, Fd& fd, const EventRef& e, Word callback, Word input);

    Sandbox sandbox_;
    BlobDevice& blobs_;
    std::map<Num, Fd> files_;
    Num next_ = 1;  // object 0 is the device
};

}  // namespace ufork::devices
