#include "CallsRemoteAudio.hpp"
#include "Wire.hpp"
#include "CallsAudioPlayout.hpp"
#include "rtc_base/logging.h"
#include <mach/mach_vm.h>
#include <CommonCrypto/CommonDigest.h>
#include <mutex>
#include <algorithm>
#import <Foundation/Foundation.h>

namespace calls::audio {

#if CALLS_REMOTE_AUDIO_LAB
static std::atomic<int> labFault{0};
static std::atomic<uint64_t> helperPid{0};
static std::atomic<uint64_t> timeouts{0};
static std::atomic<int> startedFault{0};
static std::atomic<bool> realtimeWorkers{true};
static std::atomic<uint64_t> latePending{0};
static xpc_endpoint_t labEndpoint;
static std::atomic<uint64_t> connectionFailures{0};
uint64_t labConnectionFailures() { return connectionFailures.load(); }
void setLabFault(int fault) { labFault.store(fault); }
void setLabEndpoint(xpc_endpoint_t endpoint) { labEndpoint = endpoint; }
uint64_t labHelperPid() { return helperPid.load(); }
uint64_t labTimeouts() { return timeouts.load(); }
int labStartedFault() { return startedFault.load(); }
bool labRealtimeWorkers() { return realtimeWorkers.load(); }
uint64_t labLatePending() { return latePending.load(); }
void resetLabRealtimeWorkers() { realtimeWorkers.store(true); }
#endif

struct Connection {
    xpc_connection_t value;
    dispatch_queue_t queue;
    Mapping mapping;
    Signal request;
    Signal response;
    uint64_t pid = 0;
    std::atomic<bool> ready{false};
    std::atomic<bool> failed{false};
    std::mutex attributionMutex;
    uint64_t submittedSequence = 0;
    std::optional<std::array<unsigned char, 32>> submittedPayload;
    void fail() {
        std::lock_guard<std::mutex> lock(attributionMutex);
        auto pcm = mapping.get();
        if (pcm && submittedPayload && pcm->faulted.load(std::memory_order_acquire) == submittedSequence) quarantine(*submittedPayload);
        failed.store(true);
        response.signal();
#if CALLS_REMOTE_AUDIO_LAB
        connectionFailures.fetch_add(1);
#endif
    }
    void submitted(uint64_t sequence, const std::optional<std::array<unsigned char, 32>> &payload) {
        std::lock_guard<std::mutex> lock(attributionMutex);
        submittedSequence = sequence;
        submittedPayload = payload;
    }
    uint64_t created = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    Connection() {
        queue = dispatch_queue_create("org.telegram.calls.audio.reply", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
#if CALLS_REMOTE_AUDIO_LAB
        if (labEndpoint) {
            value = xpc_connection_create_from_endpoint(labEndpoint);
            xpc_connection_set_target_queue(value, queue);
            return;
        }
#endif
        value = xpc_connection_create("org.telegram.calls.RemoteVideo", queue);
    }
    ~Connection() { xpc_connection_cancel(value); }
};

class XpcTransport final : public Transport {
public:
    XpcTransport(int channels, const DecoderOptions &options) : connection_(std::make_shared<Connection>()) {
        bool generatePlc = options.generatePlc;
        bool dred = options.dred && options.dnnWeights && !options.dnnWeights->empty() && options.dnnWeights->size() <= maximumDnnWeightsBytes;
        auto dnnWeights = dred ? options.dnnWeights : nullptr;
        auto state = connection_;
        std::weak_ptr<Connection> weak = state;
        xpc_connection_set_event_handler(state->value, ^(xpc_object_t event) {
            if (xpc_get_type(event) == XPC_TYPE_ERROR) {
                if (auto current = weak.lock()) { current->fail(); }
            }
        });
        xpc_connection_resume(state->value);
        dispatch_async(state->queue, ^{
            if (!state->mapping.create() || !state->request.create() || !state->response.create()) { state->failed.store(true); return; }
            auto request = xpc_dictionary_create(nullptr, nullptr, 0);
            xpc_dictionary_set_string(request, "op", "audio");
            xpc_dictionary_set_uint64(request, "audio_version", calls::audio::audioWireVersion);
            xpc_dictionary_set_int64(request, "channels", channels);
            xpc_dictionary_set_bool(request, "mailbox", true);
            state->request.share(request, "request_signal");
            state->response.share(request, "response_signal");
            xpc_dictionary_set_bool(request, "generate_plc", generatePlc);
            if (dnnWeights) {
                xpc_dictionary_set_bool(request, "dred", true);
                xpc_dictionary_set_data(request, "dnn_weights", dnnWeights->data(), dnnWeights->size());
            }
            xpc_dictionary_set_value(request, "memory", state->mapping.share());
            xpc_connection_send_message_with_reply(state->value, request, state->queue, ^(xpc_object_t reply) {
                bool valid = xpc_get_type(reply) == XPC_TYPE_DICTIONARY && xpc_dictionary_get_uint64(reply, "audio_version") == calls::audio::audioWireVersion && xpc_dictionary_get_bool(reply, "ready");
                if (valid) { state->pid = xpc_dictionary_get_uint64(reply, "pid"); state->ready.store(true, std::memory_order_release); }
                else state->failed.store(true);
#if DEBUG
                if (valid) RTC_LOG(LS_WARNING) << "CallsMediaHelper: helper " << state->pid << " bootstrap dropped " << xpc_dictionary_get_bool(reply, "bootstrap_dropped");
#endif
            });
            auto hold = xpc_dictionary_create(nullptr, nullptr, 0);
            xpc_dictionary_set_string(hold, "op", "audio_hold");
            xpc_dictionary_set_uint64(hold, "audio_version", calls::audio::audioWireVersion);
            xpc_connection_send_message_with_reply(state->value, hold, state->queue, ^(xpc_object_t) {});
        });
    }
    ~XpcTransport() override {
        auto state = connection_;
        if (state->ready.load(std::memory_order_acquire)) {
            int expected = 1;
            state->mapping.get()->state.compare_exchange_strong(expected, 4);
            if (expected == 2) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), state->queue, ^{
                    if (state->mapping.get()->completed.load(std::memory_order_acquire) != state->mapping.get()->submitted.load(std::memory_order_acquire)) state->fail();
                    xpc_connection_cancel(state->value);
                });
                return;
            }
        }
        xpc_connection_cancel(state->value);
    }
    bool bootstrapped() override { return connection_->ready.load(std::memory_order_acquire); }
    bool ready() override {
        return connection_->ready.load(std::memory_order_acquire) || connection_->failed.load() || clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - connection_->created >= stallLimitNs;
    }
    Result perform(Operation operation, const uint8_t *bytes, size_t size, size_t requested) override {
        if ([NSThread isMainThread]) return {};
        auto deadline = operationDeadline();
        bool wait = (operation != Operation::inspect && operation != Operation::dredParse) || currentPlayoutDeadline;
        if (operation == Operation::reset) resetPending_ = true;
        if (resetPending_) {
            auto result = exchange(Operation::reset, nullptr, 0, 0, deadline, wait);
            if (operation == Operation::reset || !result.connected) return result;
        }
        return exchange(operation, bytes, size, requested, deadline, wait);
    }
private:
    Result exchange(Operation operation, const uint8_t *bytes, size_t size, size_t requested, uint64_t deadline, bool wait) {
        Result result;
        if ([NSThread isMainThread]) return result;
        if (size > maximumPacketBytes || (size && !bytes) || !validRequest(uint64_t(operation), requested)) return result;
        auto state = connection_;
        if (state->failed.load()) {
            result.attributed = outstanding_ && state->mapping.get() && state->mapping.get()->faulted.load(std::memory_order_acquire) == sequence_;
            if (result.attributed) result.failedPayload = submittedKey_;
            return result;
        }
        if (!state->ready.load(std::memory_order_acquire)) {
            result.pending = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - state->created < stallLimitNs;
            result.stalled = !result.pending;
            return result;
        }
        auto pcm = state->mapping.get();
        auto now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (outstanding_) {
            bool matches = submittedOperation_ == operation && requested == pcm->requested.load() && size == pcm->size.load() && (!size || (bytes && std::equal(bytes, bytes + size, pcm->bytes, [](uint8_t a, const std::atomic<uint8_t> &b) { return a == b.load(std::memory_order_relaxed); })));
            if (pcm->completed.load(std::memory_order_acquire) != sequence_ && wait) awaitResult(pcm, deadline);
            if (pcm->completed.load(std::memory_order_acquire) != sequence_) {
                bool failed = state->failed.load();
                result.pending = !failed && now - submittedAt_ < stallLimitNs;
                result.stalled = !failed && !result.pending;
                result.attributed = !result.pending && pcm->faulted.load(std::memory_order_acquire) == sequence_;
                if (result.attributed) result.failedPayload = submittedKey_;
#if CALLS_REMOTE_AUDIO_LAB
                if (result.pending) ++latePending;
#endif
                return result;
            }
            if (matches) return readResult(pcm);
            ++sequence_;
            outstanding_ = false;
        }
        if (playoutNow() >= deadline) {
#if CALLS_REMOTE_AUDIO_LAB
            ++timeouts;
#endif
            result.pending = true;
            return result;
        }
        submittedKey_ = operation == Operation::dredDecode ? std::nullopt : lastStateKey_;
        if (size) {
            submittedKey_.emplace();
            CC_SHA256(bytes, CC_LONG(size), submittedKey_->data());
        }
        if (operation == Operation::decode || operation == Operation::fec) lastStateKey_ = submittedKey_;
        if (operation == Operation::reset) lastStateKey_.reset();
        state->submitted(sequence_, submittedKey_);
        if (operation == Operation::reset) resetPending_ = false;
        submittedOperation_ = operation;
        pcm->operation.store(uint64_t(operation));
        pcm->requested.store(requested);
        pcm->size.store(size);
        for (size_t i = 0; i < size; ++i) pcm->bytes[i].store(bytes[i], std::memory_order_relaxed);
#if CALLS_REMOTE_AUDIO_LAB
        pcm->fault.store(labFault.exchange(0));
#endif
        submittedAt_ = now;
        outstanding_ = true;
        pcm->state.store(1);
        pcm->submitted.store(sequence_, std::memory_order_release);
        state->request.signal();
        if (wait) awaitResult(pcm, deadline);
        if (pcm->completed.load(std::memory_order_acquire) != sequence_) {
#if CALLS_REMOTE_AUDIO_LAB
            if (wait) ++timeouts;
            if (pcm->started.load(std::memory_order_acquire) == sequence_) startedFault.store(pcm->fault.load());
#endif
            result.pending = !state->failed.load();
            result.attributed = !result.pending && pcm->faulted.load(std::memory_order_acquire) == sequence_;
            if (result.attributed) result.failedPayload = submittedKey_;
            return result;
        }
        return readResult(pcm);
    }
    void awaitResult(SharedPcm *pcm, uint64_t deadline) {
        while (pcm->completed.load(std::memory_order_acquire) != sequence_ && !connection_->failed.load()) {
            auto current = playoutNow();
            if (current >= deadline) break;
            auto status = connection_->response.wait(deadline - current);
            if (status == KERN_OPERATION_TIMED_OUT) break;
        }
    }
    Result readResult(SharedPcm *pcm) {
        Result result;
        auto count = pcm->count.load();
        auto duration = pcm->duration.load();
        auto redundant = pcm->redundant.load();
        auto speech = pcm->speech.load();
        if (count < -1 || count > int(maximumSamples) || duration < -1 || duration > int(maximumFrames) || redundant < -1 || redundant > int(maximumFrames) || (speech != 1 && speech != 2)) { result.attributed = true; return result; }
        result.connected = true;
        result.count = count;
        result.duration = duration;
        result.redundantDuration = redundant;
        result.fec = pcm->fec.load();
        result.speech = webrtc::AudioDecoder::SpeechType(speech);
        for (int i = 0; i < count; ++i) result.pcm[i] = pcm->samples[i].load(std::memory_order_relaxed);
        bool realtime = pcm->workerRealtime.load(std::memory_order_acquire);
        if (!realtime && !reportedTimeshare_ && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - connection_->created >= NSEC_PER_SEC) {
            reportedTimeshare_ = true;
            RTC_LOG(LS_WARNING) << "CallsMediaHelper: audio worker in helper " << connection_->pid << " is not running realtime";
        }
#if CALLS_REMOTE_AUDIO_LAB
        helperPid.store(connection_->pid);
        if (!realtime) realtimeWorkers.store(false);
#endif
        outstanding_ = false;
        ++sequence_;
        return result;
    }
private:
    std::shared_ptr<Connection> connection_;
    uint64_t sequence_ = 1;
    bool outstanding_ = false;
    Operation submittedOperation_ = Operation::reset;
    bool resetPending_ = false;
    bool reportedTimeshare_ = false;
    uint64_t submittedAt_ = 0;
    std::optional<std::array<unsigned char, 32>> submittedKey_;
    std::optional<std::array<unsigned char, 32>> lastStateKey_;
};

std::unique_ptr<Transport> makeXpcTransport(int channels, const DecoderOptions &options) { return std::make_unique<XpcTransport>(channels, options); }

}
