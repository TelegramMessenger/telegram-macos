#include "CallsRemoteVideo.hpp"
#include "CallsMediaTransport.hpp"
#include "common_video/include/video_frame_buffer.h"
#include "modules/video_coding/include/video_error_codes.h"
#include <cmath>
#include "Wire.hpp"
#include "CallsFaultMarker.hpp"
#import <Foundation/Foundation.h>
#include <atomic>
#include <CommonCrypto/CommonDigest.h>
#if DEBUG
#include "rtc_base/logging.h"
#endif

namespace calls::video {

#if CALLS_REMOTE_VIDEO_LAB
static std::atomic<int> labFault{0};
static std::shared_ptr<calls::FaultMarker> labMarker;
bool labDecodeStarted() { auto marker = std::atomic_load(&labMarker); return marker && marker->active(); }
static std::atomic<uint64_t> labPeakBytes{0};
static std::atomic<uint64_t> labPid{0};
static std::atomic<uint64_t> labAllocations{0};
static std::atomic<uint64_t> labDecodeNanos{0};
static std::atomic<uint64_t> labSurfaceNanos{0};
uint64_t labSurfaceAllocations() { return labAllocations.load(); }
double labDecodeMs() { return labDecodeNanos.load() / 1000000.0; }
double labSurfaceMs() { return labSurfaceNanos.load() / 1000000.0; }
uint64_t labHelperPid() { return labPid.load(); }
uint64_t labPeakHelperBytes() { return labPeakBytes.load(); }
void setLabFault(int fault) { labFault.store(fault); }
#endif

struct Connection {
    xpc_connection_t value;
    dispatch_queue_t queue = dispatch_queue_create("org.telegram.calls.remote-video.reply", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    Connection() {
        value = xpc_connection_create(serviceName, queue);
        xpc_connection_set_event_handler(value, ^(xpc_object_t) {});
        xpc_connection_resume(value);
    }
    ~Connection() { xpc_connection_cancel(value); }
};

struct Reply {
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    xpc_object_t value = nullptr;
    std::atomic<bool> complete{false};
};

struct SurfaceLease {
    media::I420Surface surface;
    std::shared_ptr<Connection> connection;
    uint64_t token = 0;
    bool locked = false;
    ~SurfaceLease() {
        if (locked) IOSurfaceUnlock(surface.get(), kIOSurfaceLockReadOnly, nullptr);
        auto request = xpc_dictionary_create(nullptr, nullptr, 0);
        xpc_dictionary_set_string(request, "op", "release");
        xpc_dictionary_set_uint64(request, "token", token);
        xpc_connection_send_message(connection->value, request);
    }
};

class XpcTransport final : public DecoderTransport {
public:
    ~XpcTransport() override {
        if (!connection_) return;
        if (timedOut_) {
            auto connection = connection_;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), connection->queue, ^{ xpc_connection_cancel(connection->value); });
        } else xpc_connection_cancel(connection_->value);
    }
    DecodeResult decode(const webrtc::VideoDecoder::Settings &settings, const webrtc::EncodedImage &image, bool missingFrames, int64_t renderTimeMs) override {
        if ([NSThread isMainThread] || !validImage(image)) return {};
        if (image._encodedWidth && image._encodedHeight) {
            width_ = image._encodedWidth;
            height_ = image._encodedHeight;
        }
        auto deadline = dispatch_time(DISPATCH_TIME_NOW, int64_t(decodeTimeoutFor(width_, height_)) * NSEC_PER_MSEC);
        if (!connection_) connection_ = std::make_shared<Connection>();
        auto marker = std::make_shared<calls::FaultMarker>();
        if (!marker->create()) return {};
        auto request = xpc_dictionary_create(nullptr, nullptr, 0);
        marker->submit();
        marker->share(request);
        xpc_dictionary_set_string(request, "op", "decode");
#if CALLS_REMOTE_VIDEO_LAB
        std::atomic_store(&labMarker, marker);
        auto fault = labFault.exchange(0);
        if (fault) xpc_dictionary_set_string(request, "op", fault == 1 ? "crash" : fault == 2 ? "hang" : fault == 4 ? "worker_crash" : "pause");
#endif
        xpc_dictionary_set_uint64(request, "version", 1);
        xpc_dictionary_set_int64(request, "codec", settings.codec_type());
        xpc_dictionary_set_int64(request, "cores", settings.number_of_cores());
        xpc_dictionary_set_uint64(request, "width", image._encodedWidth);
        xpc_dictionary_set_uint64(request, "height", image._encodedHeight);
        xpc_dictionary_set_uint64(request, "timestamp", image.RtpTimestamp());
        xpc_dictionary_set_int64(request, "ntp", image.ntp_time_ms_);
        xpc_dictionary_set_bool(request, "key", image.FrameType() == webrtc::VideoFrameType::kVideoFrameKey);
        xpc_dictionary_set_bool(request, "missing", missingFrames);
        xpc_dictionary_set_int64(request, "render", renderTimeMs);
        xpc_dictionary_set_data(request, "bytes", image.data(), image.size());
        putColor(request, image.ColorSpace());
        auto response = std::make_shared<Reply>();
        auto encoded = image.GetEncodedData();
        auto encodedSize = image.size();
        auto codec = settings.codec_type();
        xpc_connection_send_message_with_reply(connection_->value, request, connection_->queue, ^(xpc_object_t value) {
            if (marker->cancel()) {
                std::array<unsigned char, CC_SHA256_DIGEST_LENGTH> digest;
                CC_SHA256(encoded->data(), CC_LONG(encodedSize), digest.data());
                quarantine(codec, digest);
            }
            marker->disconnect();
            response->value = value;
            response->complete.store(true, std::memory_order_release);
            dispatch_semaphore_signal(response->ready);
        });
        if (dispatch_semaphore_wait(response->ready, deadline) != 0 || !response->complete.load(std::memory_order_acquire)) {
            timedOut_ = true;
            std::array<unsigned char, CC_SHA256_DIGEST_LENGTH> digest;
            CC_SHA256(encoded->data(), CC_LONG(encodedSize), digest.data());
            holdForAttribution(codec, digest, marker);
            DecodeResult result;
            result.attributed = marker->cancel();
            return result;
        }
        auto reply = response->value;
        if (!reply || xpc_get_type(reply) != XPC_TYPE_DICTIONARY || xpc_dictionary_get_uint64(reply, "version") != 1) { DecodeResult result; result.attributed = marker->cancel(); return result; }
#if CALLS_REMOTE_VIDEO_LAB
        labPid.store(xpc_dictionary_get_uint64(reply, "pid"));
        labAllocations.store(xpc_dictionary_get_uint64(reply, "surface_allocations"));
        labDecodeNanos.store(xpc_dictionary_get_uint64(reply, "decode_ns"));
        labSurfaceNanos.store(xpc_dictionary_get_uint64(reply, "surface_ns"));
        auto footprint = xpc_dictionary_get_uint64(reply, "peak_footprint");
        auto peak = labPeakBytes.load();
        while (peak < footprint && !labPeakBytes.compare_exchange_weak(peak, footprint)) {}
#endif
#if DEBUG
        if (!reportedBootstrap_) {
            reportedBootstrap_ = true;
            RTC_LOG(LS_WARNING) << "CallsMediaHelper: helper " << xpc_dictionary_get_uint64(reply, "pid") << " bootstrap dropped " << xpc_dictionary_get_bool(reply, "bootstrap_dropped");
        }
#endif
        DecodeResult result;
        if (!getReplyStatus(reply, result.status)) return {};
        result.connectionFailed = false;
        if (!xpc_dictionary_get_bool(reply, "frame")) return result;
        auto width = xpc_dictionary_get_uint64(reply, "width");
        auto height = xpc_dictionary_get_uint64(reply, "height");
        if (!width || !height || width > maximumDimension || height > maximumDimension || width * height > maximumPixels || xpc_dictionary_get_uint64(reply, "timestamp") != image.RtpTimestamp()) return {};
        auto lease = std::make_shared<SurfaceLease>();
        lease->connection = connection_;
        lease->token = xpc_dictionary_get_uint64(reply, "token");
        auto port = xpc_dictionary_copy_mach_send(reply, "surface");
        lease->surface = media::I420Surface::fromMachPort(port, width, height);
        if (port) mach_port_deallocate(mach_task_self(), port);
        if (!lease->token || !lease->surface) return {};
        auto surface = lease->surface.get();
        if (IOSurfaceLock(surface, kIOSurfaceLockReadOnly | kIOSurfaceLockAvoidSync, nullptr) != kIOReturnSuccess) return {};
        lease->locked = true;
        auto buffer = webrtc::WrapI420Buffer(int(width), int(height), static_cast<const uint8_t *>(IOSurfaceGetBaseAddressOfPlane(surface, 0)), int(IOSurfaceGetBytesPerRowOfPlane(surface, 0)), static_cast<const uint8_t *>(IOSurfaceGetBaseAddressOfPlane(surface, 1)), int(IOSurfaceGetBytesPerRowOfPlane(surface, 1)), static_cast<const uint8_t *>(IOSurfaceGetBaseAddressOfPlane(surface, 2)), int(IOSurfaceGetBytesPerRowOfPlane(surface, 2)), [lease] {});
        absl::optional<webrtc::ColorSpace> color;
        if (!getColor(reply, color)) return {};
        result.frame = webrtc::VideoFrame::Builder().set_video_frame_buffer(buffer).set_timestamp_rtp(image.RtpTimestamp()).set_timestamp_us(xpc_dictionary_get_int64(reply, "time_us")).set_color_space(color).build();
        auto qp = xpc_dictionary_get_int64(reply, "qp");
        if (qp >= 0 && qp <= 255) result.qp = uint8_t(qp);
        return result;
    }
private:
#if DEBUG
    bool reportedBootstrap_ = false;
#endif
    bool timedOut_ = false;
    uint64_t width_ = 0;
    uint64_t height_ = 0;
    std::shared_ptr<Connection> connection_;
};

std::unique_ptr<DecoderTransport> makeXpcTransport() { return std::make_unique<XpcTransport>(); }

}
