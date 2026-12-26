#include "Mailbox.hpp"
#include "Wire.hpp"
#include "rtc_base/logging.h"
#include <mutex>
#import <Foundation/Foundation.h>

namespace calls::audio {

#if CALLS_REMOTE_AUDIO_LAB
static std::atomic<int> labFault{0};
static std::atomic<bool> realtimeWorkers{true};
static xpc_endpoint_t labEndpoint;
static std::atomic<uint64_t> connectionFailures{0};
uint64_t labConnectionFailures() { return connectionFailures.load(); }
void setLabFault(int fault) { labFault.store(fault); }
void setLabEndpoint(xpc_endpoint_t endpoint) { labEndpoint = endpoint; }
bool labRealtimeWorkers() { return realtimeWorkers.load(); }
void resetLabRealtimeWorkers() { realtimeWorkers.store(true); }
#endif

struct Connection {
    xpc_connection_t value;
    dispatch_queue_t queue;
    Mapping mapping;
    SharedSignal request;
    SharedSignal response;
    uint64_t pid = 0;
    std::atomic<bool> ready{false};
    std::atomic<bool> failed{false};
    std::mutex attributionMutex;
    uint64_t submittedSequence = 0;
    std::optional<Digest> submittedPayload;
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
    void submitted(uint64_t sequence, const std::optional<Digest> &payload) {
        std::lock_guard<std::mutex> lock(attributionMutex);
        submittedSequence = sequence;
        submittedPayload = payload;
    }
    const uint64_t created = uptime();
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

class XpcMailbox final : public Mailbox {
public:
    XpcMailbox(int channels, const DecoderOptions &options) : connection_(std::make_shared<Connection>()) {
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
    ~XpcMailbox() override {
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
    bool ready() const override { return connection_->ready.load(std::memory_order_acquire); }
    bool failed() const override { return connection_->failed.load(); }
    bool answered(uint64_t sequence) const override { return pcm() && pcm()->completed.load(std::memory_order_acquire) == sequence; }
    bool faulted(uint64_t sequence) const override { return pcm() && pcm()->faulted.load(std::memory_order_acquire) == sequence; }
    void submit(uint64_t sequence, const Request &request, const std::optional<Digest> &payload) override {
        connection_->submitted(sequence, payload);
        pcm()->operation.store(uint64_t(request.operation));
        pcm()->requested.store(request.requested);
        pcm()->size.store(request.size);
        for (size_t i = 0; i < request.size; ++i) pcm()->bytes[i].store(request.bytes[i], std::memory_order_relaxed);
#if CALLS_REMOTE_AUDIO_LAB
        pcm()->fault.store(labFault.exchange(0));
#endif
        pcm()->state.store(1);
        pcm()->submitted.store(sequence, std::memory_order_release);
        connection_->request.signal();
    }
    void wait(uint64_t nanos) override { connection_->response.wait(nanos); }
    Answer answer() const override {
        bool realtime = pcm()->workerRealtime.load(std::memory_order_acquire);
        if (!realtime && !reportedTimeshare_ && uptime() - connection_->created >= NSEC_PER_SEC) {
            reportedTimeshare_ = true;
            RTC_LOG(LS_WARNING) << "CallsMediaHelper: audio worker in helper " << connection_->pid << " is not running realtime";
        }
#if CALLS_REMOTE_AUDIO_LAB
        if (!realtime) realtimeWorkers.store(false);
#endif
        return {pcm()->count.load(), pcm()->duration.load(), pcm()->redundant.load(), pcm()->speech.load(), pcm()->fec.load()};
    }
    void copySamples(int16_t *samples, int count) const override {
        for (int i = 0; i < count; ++i) samples[i] = pcm()->samples[i].load(std::memory_order_relaxed);
    }
private:
    SharedPcm *pcm() const { return connection_->mapping.get(); }
    std::shared_ptr<Connection> connection_;
    mutable bool reportedTimeshare_ = false;
};

std::unique_ptr<Transport> makeTransport(int channels, const DecoderOptions &options) {
    return makeMailboxTransport(std::make_unique<XpcMailbox>(channels, options));
}

bool enabled() {
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:@"CallsRemoteOpusAudio"];
    if ([value isKindOfClass:[NSNumber class]] || [value isKindOfClass:[NSString class]]) return [value boolValue];
    return true;
}

}
