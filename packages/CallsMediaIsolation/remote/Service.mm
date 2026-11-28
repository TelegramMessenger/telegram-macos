#include "CallsRemoteVideo.hpp"
#include "../service/CallsNativeThreads.hpp"
#include "../audio/Service.hpp"
#include "CallsMediaTransport.hpp"
#include "modules/video_coding/include/video_error_codes.h"
#include <cmath>
#include "Wire.hpp"
#include "SurfacePool.hpp"
#include "CallsFaultMarker.hpp"
#include "../service/CallsBootstrapDrop.hpp"
#import <Foundation/Foundation.h>
#import <Security/SecTask.h>
#include <mach/mach.h>
#include <algorithm>
#include <atomic>
#include <map>
#include <mutex>
#include <vector>
#include <unistd.h>

namespace calls::video {

static std::atomic<size_t> surfaceBytes{0};
static std::atomic<uint64_t> peakFootprint{0};
static constexpr size_t maximumSurfaceBytes = 96 * 1024 * 1024;

struct Surface {
    media::I420Surface value;
    size_t size = 0;
    int width = 0;
    int height = 0;
    ~Surface() { surfaceBytes.fetch_sub(size); }
};

class Session : public webrtc::DecodedImageCallback {
public:
    ~Session() { decoder_.reset(); }
    bool holdAudio(xpc_object_t request, xpc_object_t reply) { return audio_.hold(request, reply); }
    void process(xpc_object_t request, xpc_object_t reply) {
        std::atomic_store(&activeMarker_, std::shared_ptr<calls::FaultMarker>());
        if (audio_.process(request, reply)) return;
        const char *op = xpc_dictionary_get_string(request, "op");
        if (!op) return;
        if (strcmp(op, "release") == 0) { surfaces_.release(xpc_dictionary_get_uint64(request, "token")); return; }
        bool decode = strcmp(op, "decode") == 0;
#if CALLS_REMOTE_VIDEO_LAB
        decode |= strcmp(op, "crash") == 0 || strcmp(op, "hang") == 0 || strcmp(op, "pause") == 0 || strcmp(op, "worker_crash") == 0;
#endif
        if (!reply || !decode || xpc_dictionary_get_uint64(request, "version") != 1) return;
        auto marker = std::make_shared<calls::FaultMarker>();
        if (!marker->attach(request) || !marker->begin()) return;
        std::atomic_store(&activeMarker_, marker);
        faultDomain_->publish(marker);
        calls::NativeFaultScope faultScope(marker.get(), [](void *context) { static_cast<calls::FaultMarker *>(context)->fault(); }, faultDomain_);
#if CALLS_REMOTE_VIDEO_LAB
        if (strcmp(op, "crash") == 0) raise(SIGABRT);
        if (strcmp(op, "hang") == 0) { sleep(2); return; }
        if (strcmp(op, "pause") == 0) usleep(50000);
#endif
        xpc_dictionary_set_uint64(reply, "version", 1);
        xpc_dictionary_set_bool(reply, "frame", false);
        xpc_dictionary_set_int64(reply, "status", WEBRTC_VIDEO_CODEC_ERROR);
        xpc_dictionary_set_uint64(reply, "pid", getpid());
        size_t size = 0;
        auto bytes = static_cast<const uint8_t *>(xpc_dictionary_get_data(request, "bytes", &size));
        auto width = xpc_dictionary_get_uint64(request, "width");
        auto height = xpc_dictionary_get_uint64(request, "height");
        if (!bytes || size == 0 || size > maximumEncodedBytes || width > maximumDimension || height > maximumDimension || width * height > maximumPixels || surfaces_.outstanding() >= 6) return;
        auto codec = xpc_dictionary_get_int64(request, "codec");
        if (codec != webrtc::kVideoCodecVP8 && codec != webrtc::kVideoCodecVP9 && codec != webrtc::kVideoCodecAV1) return;
        auto cores = xpc_dictionary_get_int64(request, "cores");
        if (cores < 1 || cores > 8) return;
        if (decoder_ && codec != codec_) return;
        if (!decoder_) {
            if (!xpc_dictionary_get_bool(request, "key")) return;
            codec_ = static_cast<webrtc::VideoCodecType>(codec);
            decoder_ = makeSoftwareDecoder(codec_);
            webrtc::VideoDecoder::Settings settings;
            settings.set_codec_type(codec_);
            settings.set_number_of_cores(int(cores));
            settings.set_max_render_resolution(webrtc::RenderResolution(3840, 2160));
            settings.set_buffer_pool_size(6);
            if (!decoder_ || !decoder_->Configure(settings)) { decoder_.reset(); return; }
            decoder_->RegisterDecodeCompleteCallback(this);
        }
        webrtc::EncodedImage image;
        image.SetEncodedData(webrtc::EncodedImageBuffer::Create(bytes, size));
        image._encodedWidth = uint32_t(width);
        image._encodedHeight = uint32_t(height);
        image.SetRtpTimestamp(uint32_t(xpc_dictionary_get_uint64(request, "timestamp")));
        image.ntp_time_ms_ = xpc_dictionary_get_int64(request, "ntp");
        image.SetFrameType(xpc_dictionary_get_bool(request, "key") ? webrtc::VideoFrameType::kVideoFrameKey : webrtc::VideoFrameType::kVideoFrameDelta);
        absl::optional<webrtc::ColorSpace> color;
        if (!getColor(request, color)) return;
        image.SetColorSpace(color);
        frame_.reset();
        qp_.reset();
#if CALLS_REMOTE_VIDEO_LAB
        auto decodeStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#endif
        auto status = decoder_->Decode(image, xpc_dictionary_get_bool(request, "missing"), xpc_dictionary_get_int64(request, "render"));
#if CALLS_REMOTE_VIDEO_LAB
        if (strcmp(op, "worker_crash") == 0 && faultDomain_->crashWorker()) {
            for (;;) pause();
        }
        auto surfaceStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        xpc_dictionary_set_uint64(reply, "decode_ns", surfaceStart - decodeStart);
#endif
        if (status < 0) frame_.reset();
        if (frame_) {
            auto buffer = frame_->video_frame_buffer()->ToI420();
            if (!buffer || buffer->width() <= 0 || buffer->height() <= 0 || buffer->width() > maximumDimension || buffer->height() > maximumDimension || int64_t(buffer->width()) * buffer->height() > maximumPixels) return;
            auto output = surfaces_.acquire(buffer->width(), buffer->height(), [&](int width, int height) -> std::unique_ptr<Surface> {
                auto surface = std::make_unique<Surface>();
                surface->value = media::I420Surface::create(width, height);
                if (!surface->value) return nullptr;
                auto allocation = IOSurfaceGetAllocSize(surface->value.get());
                if (surfaceBytes.fetch_add(allocation) + allocation > maximumSurfaceBytes) { surfaceBytes.fetch_sub(allocation); return nullptr; }
                surface->size = allocation;
                surface->width = width;
                surface->height = height;
                ++allocations_;
                return surface;
            });
            if (!output) return;
            media::ConstPlane planes[3] = {{buffer->DataY(), size_t(buffer->StrideY()), size_t(buffer->StrideY()) * buffer->height()}, {buffer->DataU(), size_t(buffer->StrideU()), size_t(buffer->StrideU()) * buffer->ChromaHeight()}, {buffer->DataV(), size_t(buffer->StrideV()), size_t(buffer->StrideV()) * buffer->ChromaHeight()}};
            if (output->value.write(planes) != media::TransportStatus::ok) return;
            auto port = output->value.createMachPort();
            if (!port) return;
            xpc_dictionary_set_mach_send(reply, "surface", port);
            mach_port_deallocate(mach_task_self(), port);
            xpc_dictionary_set_uint64(reply, "width", buffer->width());
            xpc_dictionary_set_uint64(reply, "height", buffer->height());
            xpc_dictionary_set_uint64(reply, "timestamp", frame_->timestamp());
            xpc_dictionary_set_int64(reply, "time_us", frame_->timestamp_us());
            xpc_dictionary_set_int64(reply, "qp", qp_ ? int(*qp_) : -1);
            putColor(reply, frame_->color_space() ? &*frame_->color_space() : nullptr);
            xpc_dictionary_set_uint64(reply, "token", surfaces_.publish(std::move(output)));
            xpc_dictionary_set_bool(reply, "frame", true);
#if CALLS_REMOTE_VIDEO_LAB
            xpc_dictionary_set_uint64(reply, "surface_allocations", allocations_);
#endif
        }
        frame_.reset();
#if CALLS_REMOTE_VIDEO_LAB
        xpc_dictionary_set_uint64(reply, "surface_ns", clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - surfaceStart);
#endif
        xpc_dictionary_set_int64(reply, "status", status);
        marker->complete();
        std::atomic_store(&activeMarker_, std::shared_ptr<calls::FaultMarker>());
    }
    int32_t Decoded(webrtc::VideoFrame &frame) override { frame_ = frame; return 0; }
    void Decoded(webrtc::VideoFrame &frame, absl::optional<int32_t>, absl::optional<uint8_t> qp) override { frame_ = frame; qp_ = qp; }
    std::atomic<uint64_t> started{0};
    uint64_t audioStartedAt() const { return audio_.startedAt(); }
    bool stopAudio() { return audio_.stop(); }
    void faultVideo() {
        auto marker = std::atomic_load(&activeMarker_);
        if (marker) marker->fault();
    }
    void abandonVideo(uint64_t start) {
        if (started.load() != start || abandoned_.exchange(start) == start) return;
        faultVideo();
    }
private:
    std::shared_ptr<calls::NativeFaultDomain> faultDomain_ = std::make_shared<calls::NativeFaultDomain>([](void *context) { static_cast<calls::FaultMarker *>(context)->fault(); });
    std::shared_ptr<calls::FaultMarker> activeMarker_;
    std::atomic<uint64_t> abandoned_{0};
    audio::ServiceSession audio_;
    std::unique_ptr<webrtc::VideoDecoder> decoder_;
    webrtc::VideoCodecType codec_ = webrtc::kVideoCodecGeneric;
    absl::optional<webrtc::VideoFrame> frame_;
    absl::optional<uint8_t> qp_;
    SurfacePool<Surface> surfaces_;
    uint64_t allocations_ = 0;
};

static uint64_t now() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

class Watchdog {
public:
    static Watchdog &shared() {
        static auto value = new Watchdog();
        return *value;
    }
    void add(const std::shared_ptr<Session> &session) {
        std::lock_guard<std::mutex> lock(mutex_);
        sessions_.push_back(session);
        if (!running_) {
            running_ = true;
            dispatch_resume(timer_);
        }
    }
    void remove(const Session *session) {
        std::shared_ptr<Session> removed;
        std::lock_guard<std::mutex> lock(mutex_);
        auto item = std::find_if(sessions_.begin(), sessions_.end(), [session](const auto &value) { return value.get() == session; });
        if (item != sessions_.end()) {
            removed = std::move(*item);
            sessions_.erase(item);
        }
        if (sessions_.empty() && running_) {
            running_ = false;
            dispatch_suspend(timer_);
        }
    }
private:
    Watchdog() {
        auto queue = dispatch_queue_create("org.telegram.calls.remote-video.watchdog", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        timer_ = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
        dispatch_source_set_timer(timer_, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), 20 * NSEC_PER_MSEC, 5 * NSEC_PER_MSEC);
        dispatch_source_set_event_handler(timer_, ^{ tick(); });
    }
    void tick() {
        auto current = now();
        {
            std::lock_guard<std::mutex> lock(mutex_);
            for (auto &session : sessions_) {
                auto audioStart = session->audioStartedAt();
                if (audioStart && current - audioStart > 200 * NSEC_PER_MSEC) _exit(87);
                auto start = session->started.load();
                if (!start || current < start) continue;
                if (current - start > uint64_t(runawayDecodeMs) * NSEC_PER_MSEC) { session->faultVideo(); _exit(87); }
                if (current - start > uint64_t(abandonDecodeMs) * NSEC_PER_MSEC) session->abandonVideo(start);
            }
        }
        if (current - sampledAt_ < 250 * NSEC_PER_MSEC) return;
        sampledAt_ = current;
        task_vm_info_data_t info{};
        mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
        if (task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&info), &count) != KERN_SUCCESS || info.phys_footprint > 512 * 1024 * 1024) _exit(88);
        auto peak = peakFootprint.load();
        while (peak < info.phys_footprint && !peakFootprint.compare_exchange_weak(peak, info.phys_footprint)) {}
    }
    std::mutex mutex_;
    std::vector<std::shared_ptr<Session>> sessions_;
    dispatch_source_t timer_;
    bool running_ = false;
    uint64_t sampledAt_ = 0;
};

static void accept(xpc_connection_t connection) {
    calls_media_bootstrap_drop();
    auto state = std::make_shared<Session>();
    auto queue = dispatch_queue_create("org.telegram.calls.remote-video.decode", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    xpc_connection_set_target_queue(connection, queue);
    Watchdog::shared().add(state);
    xpc_connection_set_event_handler(connection, ^(xpc_object_t request) {
        if (xpc_get_type(request) != XPC_TYPE_DICTIONARY) {
            if (state->stopAudio()) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    if (state->audioStartedAt()) _exit(87);
                    Watchdog::shared().remove(state.get());
                });
            } else {
                Watchdog::shared().remove(state.get());
            }
            xpc_connection_set_event_handler(connection, ^(xpc_object_t) {});
            return;
        }
        @autoreleasepool {
            auto reply = xpc_dictionary_create_reply(request);
#if DEBUG
            auto op = xpc_dictionary_get_string(request, "op");
            if (reply && op && strcmp(op, "bootstrap_report") == 0) {
                char report[4096];
                calls_media_bootstrap_report(report, sizeof(report));
                xpc_dictionary_set_string(reply, "report", report);
                xpc_connection_send_message(connection, reply);
                return;
            }
#endif
            if (state->holdAudio(request, reply)) return;
            state->started.store(now());
            state->process(request, reply);
            state->started.store(0);
            if (reply) {
                xpc_dictionary_set_uint64(reply, "peak_footprint", peakFootprint.load());
                xpc_dictionary_set_bool(reply, "bootstrap_dropped", calls_media_bootstrap_dropped());
                xpc_connection_send_message(connection, reply);
            }
        }
    });
    xpc_connection_resume(connection);
}

}

void runRemoteVideoService() {
    auto task = SecTaskCreateFromSelf(nullptr);
    auto entitlement = task ? SecTaskCopyValueForEntitlement(task, CFSTR("com.apple.security.app-sandbox"), nullptr) : nullptr;
    bool sandboxed = entitlement && CFEqual(entitlement, kCFBooleanTrue) && getenv("APP_SANDBOX_CONTAINER_ID");
    if (entitlement) CFRelease(entitlement);
    if (task) CFRelease(task);
    if (!sandboxed) _exit(78);
    {
        auto surface = calls::media::I420Surface::create(16, 16);
    }
    calls_media_bootstrap_prepare("CallsMediaHelper");
    xpc_main(calls::video::accept);
}
