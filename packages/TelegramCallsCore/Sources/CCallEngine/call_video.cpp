#include "call_colors.h"
#include "call_session.h"

#include "StaticThreads.h"
#include "api/video/video_frame_buffer.h"
#include "rtc_base/thread.h"

#include <cstring>
#ifdef WEBRTC_LINUX
#include <climits>
#include <cstdlib>
#include <fcntl.h>
#include <linux/videodev2.h>
#include <sys/ioctl.h>
#include <unistd.h>
#elif defined(WEBRTC_WIN)
#include "call_camera.h"
#include "rtc_base/string_utils.h"

#include <ks.h>
#include <ksmedia.h>
#include <setupapi.h>
#endif

namespace call_engine {

namespace {

int32_t turns(webrtc::VideoRotation rotation) {
    switch (rotation) {
        case webrtc::kVideoRotation_90: return 1;
        case webrtc::kVideoRotation_180: return 2;
        case webrtc::kVideoRotation_270: return 3;
        default: return 0;
    }
}

#ifdef WEBRTC_WIN
std::string registeredName(const std::string &device) {
    const auto key = LR"(SOFTWARE\Classes\CLSID\{860BB310-5D01-11d0-BD3B-00A0C911CE86}\Instance\)" + webrtc::ToUtf16(device);
    wchar_t name[256] = {};
    DWORD size = sizeof(name);
    const auto result = RegGetValueW(HKEY_LOCAL_MACHINE, key.c_str(), L"FriendlyName", RRF_RT_REG_SZ, nullptr, name, &size);
    return result == ERROR_SUCCESS ? webrtc::ToUtf8(name) : device;
}

std::vector<std::string> cameraLinks() {
    const GUID source = {STATIC_KSCATEGORY_CAPTURE}, video = {STATIC_KSCATEGORY_VIDEO};
    const HDEVINFO devices = SetupDiGetClassDevsW(&source, nullptr, nullptr, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    std::vector<std::string> links;
    SP_DEVICE_INTERFACE_DATA device = {sizeof(device)}, picture = {sizeof(picture)};
    for (DWORD number = 0; SetupDiEnumDeviceInterfaces(devices, nullptr, &source, number, &device); ++number) {
        union {
            SP_DEVICE_INTERFACE_DETAIL_DATA_W detail;
            wchar_t space[512];
        } link = {{sizeof(link.detail)}};
        if (SetupDiGetDeviceInterfaceAlias(devices, &device, &video, &picture) && SetupDiGetDeviceInterfaceDetailW(devices, &device, &link.detail, sizeof(link), nullptr, nullptr)) {
            links.push_back(webrtc::ToUtf8(link.detail.DevicePath));
        }
    }
    SetupDiDestroyDeviceInfoList(devices);
    return links;
}
#endif

std::string engineCamera(const std::string &device) {
#ifdef WEBRTC_LINUX
    constexpr int mostCameras = 64;
    if (device.rfind("sys/devices/", 0) != 0) {
        return device;
    }
    for (int number = 0; number != mostCameras; ++number) {
        const std::string name = "video" + std::to_string(number);
        char path[PATH_MAX];
        if (!realpath(("/sys/class/video4linux/" + name).c_str(), path)) {
            continue;
        }
        const std::string node(path + 1);
        if (node != device && node.rfind(device + "/video4linux/", 0) != 0) {
            continue;
        }
        const int file = open(("/dev/" + name).c_str(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (file < 0) {
            continue;
        }
        v4l2_capability found = {};
        const bool isCamera = ioctl(file, VIDIOC_QUERYCAP, &found) == 0 && (found.device_caps & V4L2_CAP_VIDEO_CAPTURE) != 0;
        close(file);
        if (isCamera) {
            const auto bus = reinterpret_cast<const char *>(found.bus_info);
            return std::string(bus, strnlen(bus, sizeof(found.bus_info)));
        }
    }
#elif defined(WEBRTC_WIN)
    return cameraID(registeredName(device), cameraLinks());
#endif
    return device;
}

}

void Video::OnFrame(const webrtc::VideoFrame &frame) {
    {
        std::lock_guard<std::mutex> lock(_mutex);
        if (_isClosed) {
            return;
        }
        _pending = frame;
    }
    wake(_id);
}

bool Video::next(CallEngineFrameInfo &info) {
    std::optional<webrtc::VideoFrame> frame;
    {
        std::lock_guard<std::mutex> lock(_mutex);
        _planes = nullptr;
#ifdef __APPLE__
        _pixels = nullptr;
#endif
        std::swap(frame, _pending);
    }
    if (!frame) {
        return false;
    }
    info = {};
    info.width = frame->width();
    info.height = frame->height();
    info.turns = turns(frame->rotation());
    info.deviceTurns = -1;
#ifdef __APPLE__
    if (CVPixelBufferRef pixels = nativePixels(*frame, info)) {
        info.isNative = true;
        std::lock_guard<std::mutex> lock(_mutex);
        _pixels = std::shared_ptr<__CVBuffer>(pixels, CVPixelBufferRelease);
        return true;
    }
#endif
    auto buffer = frame->video_frame_buffer();
    webrtc::scoped_refptr<const webrtc::I420BufferInterface> planes = buffer->ToI420();
    if (!planes) {
        return false;
    }
    info.width = planes->width();
    info.height = planes->height();
    info.strideY = planes->StrideY();
    info.strideU = planes->StrideU();
    info.strideV = planes->StrideV();
    const auto &color = frame->color_space();
    std::lock_guard<std::mutex> lock(_mutex);
    _planes = planes;
    _isFullRange = color && color->range() == webrtc::ColorSpace::RangeID::kFull;
    return true;
}

void Video::close() {
    std::lock_guard<std::mutex> lock(_mutex);
    _isClosed = true;
    _pending.reset();
    _planes = nullptr;
#ifdef __APPLE__
    _pixels = nullptr;
#endif
}

Video::Plane Video::plane(int32_t index) {
    std::lock_guard<std::mutex> lock(_mutex);
    Plane result;
    if (!_planes) {
        return result;
    }
    const size_t luma = static_cast<size_t>(_planes->height());
    const size_t chroma = static_cast<size_t>(_planes->ChromaHeight());
    switch (index) {
        case 0: result = {_planes, _planes->DataY(), static_cast<size_t>(_planes->StrideY()) * luma, stretchLuma}; break;
        case 1: result = {_planes, _planes->DataU(), static_cast<size_t>(_planes->StrideU()) * chroma, stretchChroma}; break;
        case 2: result = {_planes, _planes->DataV(), static_cast<size_t>(_planes->StrideV()) * chroma, stretchChroma}; break;
        default: break;
    }
    if (_isFullRange) {
        result.stretch = nullptr;
    }
    return result;
}

#ifdef __APPLE__
CVPixelBufferRef Video::copyPixels() {
    std::lock_guard<std::mutex> lock(_mutex);
    return CVPixelBufferRetain(_pixels.get());
}
#endif

}

using namespace call_engine;

extern "C" {

CallEngineID call_engine_capturer(const char *device) {
    auto capturer = std::make_shared<Capturer>();
    capturer->interface = tgcalls::VideoCaptureInterface::Create(tgcalls::StaticThreads::getThreads(), engineCamera(device));
    if (!capturer->interface) {
        return 0;
    }
    const CallEngineID id = makeID();
    capturer->events = std::make_shared<Events>(id);
    capturer->interface->setOnFatalError([events = capturer->events] { events->push(makeEvent(CallEngineEventCaptureFailed)); });
    capturer->interface->setOnPause([events = capturer->events](bool isPaused) {
        auto event = makeEvent(CallEngineEventCapturePaused);
        event.flag = isPaused;
        events->push(event);
    });
    registry<Capturer>().add(id, std::move(capturer));
    return id;
}

void call_engine_switch_camera(CallEngineID capturer, const char *device) {
    if (auto found = registry<Capturer>().find(capturer)) {
        found->interface->switchToDevice(engineCamera(device), false);
    }
}

bool call_engine_next_frame(CallEngineID video, CallEngineFrameInfo *info) {
    auto found = registry<Video>().find(video);
    return found && found->next(*info);
}

size_t call_engine_copy_plane(CallEngineID video, int32_t plane, uint8_t *bytes, size_t capacity) {
    auto found = registry<Video>().find(video);
    if (!found) {
        return 0;
    }
    auto source = found->plane(plane);
    if (source.count > capacity) {
        return 0;
    }
    if (source.stretch) {
        source.stretch(source.bytes, bytes, source.count);
    } else if (source.count != 0) {
        memcpy(bytes, source.bytes, source.count);
    }
    return source.count;
}

#ifdef __APPLE__

#ifdef __APPLE__
#include <climits>
#endif

CFDataRef call_engine_plane(CallEngineID video, int32_t plane) {
    auto found = registry<Video>().find(video);
    auto source = found ? new Video::Plane(found->plane(plane)) : nullptr;
    if (!source || !source->bytes || source->count == 0 || source->count > static_cast<size_t>(LONG_MAX)) {
        delete source;
        return nullptr;
    }
    if (source->stretch) {
        CFMutableDataRef data = CFDataCreateMutable(kCFAllocatorDefault, static_cast<CFIndex>(source->count));
        if (data) {
            CFDataSetLength(data, static_cast<CFIndex>(source->count));
            source->stretch(source->bytes, CFDataGetMutableBytePtr(data), source->count);
        }
        delete source;
        return data;
    }
    CFAllocatorContext context = {};
    context.info = source;
    context.allocate = [](CFIndex, CFOptionFlags, void *) -> void * { return nullptr; };
    context.deallocate = [](void *, void *owner) { delete static_cast<Video::Plane *>(owner); };
    CFAllocatorRef release = CFAllocatorCreate(kCFAllocatorDefault, &context);
    if (!release) {
        delete source;
        return nullptr;
    }
    CFDataRef data = CFDataCreateWithBytesNoCopy(kCFAllocatorDefault, source->bytes, static_cast<CFIndex>(source->count), release);
    CFRelease(release);
    if (!data) {
        delete source;
    }
    return data;
}

CVPixelBufferRef call_engine_pixels(CallEngineID video) {
    auto found = registry<Video>().find(video);
    return found ? found->copyPixels() : nullptr;
}

#endif

}
