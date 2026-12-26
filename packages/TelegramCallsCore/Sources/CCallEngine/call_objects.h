#pragma once

#include "call_engine.h"

#include <deque>
#include <memory>
#include <mutex>
#include <optional>
#include <unordered_map>
#include <vector>

#include "VideoCaptureInterface.h"
#include "api/video/video_frame.h"
#include "api/video/video_sink_interface.h"

namespace call_engine {

CallEngineID makeID();
void wake(CallEngineID id);

template <typename T>
class Registry {
public:
    void add(CallEngineID id, std::shared_ptr<T> object) {
        std::lock_guard<std::mutex> lock(_mutex);
        _objects[id] = std::move(object);
    }

    std::shared_ptr<T> find(CallEngineID id) {
        std::lock_guard<std::mutex> lock(_mutex);
        auto found = _objects.find(id);
        return found == _objects.end() ? nullptr : found->second;
    }

    std::shared_ptr<T> remove(CallEngineID id) {
        std::lock_guard<std::mutex> lock(_mutex);
        auto found = _objects.find(id);
        if (found == _objects.end()) {
            return nullptr;
        }
        auto object = std::move(found->second);
        _objects.erase(found);
        return object;
    }

private:
    std::mutex _mutex;
    std::unordered_map<CallEngineID, std::shared_ptr<T>> _objects;
};

template <typename T>
Registry<T> &registry() {
    static auto *value = new Registry<T>();
    return *value;
}

class Events;

struct Capturer {
    std::shared_ptr<tgcalls::VideoCaptureInterface> interface;
    std::shared_ptr<Events> events;
};

class Video final : public webrtc::VideoSinkInterface<webrtc::VideoFrame> {
public:
    explicit Video(CallEngineID id) : _id(id) {}

    void OnFrame(const webrtc::VideoFrame &frame) override;
    bool next(CallEngineFrameInfo &info);
    void close();

    struct Plane {
        webrtc::scoped_refptr<const webrtc::I420BufferInterface> owner;
        const uint8_t *bytes = nullptr;
        size_t count = 0;
        void (*stretch)(const uint8_t *, uint8_t *, size_t) = nullptr;
    };
    Plane plane(int32_t index);
#ifdef __APPLE__
    CVPixelBufferRef copyPixels();
#endif

private:
    const CallEngineID _id;
    std::mutex _mutex;
    bool _isClosed = false;
    std::optional<webrtc::VideoFrame> _pending;
    webrtc::scoped_refptr<const webrtc::I420BufferInterface> _planes;
    bool _isFullRange = false;
#ifdef __APPLE__
    std::shared_ptr<__CVBuffer> _pixels;
#endif
};

#ifdef __APPLE__
CVPixelBufferRef nativePixels(const webrtc::VideoFrame &frame, CallEngineFrameInfo &info);
#endif

}
