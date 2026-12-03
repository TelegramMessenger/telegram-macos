#pragma once

#include "AudioSession.hpp"
#include "Wire.hpp"
#include "CallsAudioThread.hpp"
#include "CallsNativeFault.hpp"
#include <unistd.h>
#include <thread>
#include <pthread.h>
#include <signal.h>
#include <mutex>

namespace calls::audio {

#if CALLS_REMOTE_AUDIO_LAB
inline std::atomic<bool> labTimeshareWorkers{false};
#endif

class NativeFaultScope : public calls::NativeFaultScope {
public:
    explicit NativeFaultScope(SharedPcm *pcm) : calls::NativeFaultScope(pcm, [](void *context) {
        auto pcm = static_cast<SharedPcm *>(context);
        pcm->faulted.store(pcm->started.load(std::memory_order_relaxed), std::memory_order_release);
    }) {}
};

inline std::shared_ptr<const std::vector<uint8_t>> sharedDnnWeights(const uint8_t *bytes, size_t size) {
    static std::mutex mutex;
    static std::weak_ptr<const std::vector<uint8_t>> cached;
    if (!bytes || !size || size > maximumDnnWeightsBytes) return nullptr;
    std::lock_guard<std::mutex> lock(mutex);
    if (auto current = cached.lock()) {
        if (current->size() == size && std::equal(current->begin(), current->end(), bytes)) return current;
    }
    auto value = std::make_shared<const std::vector<uint8_t>>(bytes, bytes + size);
    cached = value;
    return value;
}

class ServiceSession {
public:
    ~ServiceSession() {
        stop();
        if (worker_.joinable()) { request_.signal(); worker_.join(); }
        hold_ = nullptr;
        if (activity_) xpc_transaction_end();
    }
    bool hold(xpc_object_t request, xpc_object_t reply) {
        auto op = xpc_dictionary_get_string(request, "op");
        if (!op || strcmp(op, "audio_hold") != 0 || !reply || hold_ || !worker_.joinable() || stopping_.load()) return false;
        if (xpc_dictionary_get_uint64(request, "audio_version") != calls::audio::audioWireVersion) return false;
        hold_ = reply;
        return true;
    }
    bool stop() {
        stopping_.store(true);
        if (!worker_.joinable()) return false;
        int expected = 1;
        mapping_.get()->state.compare_exchange_strong(expected, 4);
        return expected == 2;
    }
    uint64_t startedAt() const {
        auto start = startedAt_.load();
        if (start && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start > 200 * NSEC_PER_MSEC) {
            auto pcm = mapping_.get();
            auto sequence = pcm->started.load(std::memory_order_acquire);
            if (pcm->completed.load(std::memory_order_acquire) != sequence && startedAt_.load() == start) pcm->faulted.store(sequence, std::memory_order_release);
        }
        return start;
    }
    bool process(xpc_object_t request, xpc_object_t reply) {
        auto op = xpc_dictionary_get_string(request, "op");
        if (!op || strcmp(op, "audio") != 0) return false;
        if (!reply || xpc_dictionary_get_uint64(request, "audio_version") != calls::audio::audioWireVersion) return true;
        xpc_dictionary_set_uint64(reply, "audio_version", calls::audio::audioWireVersion);
        xpc_dictionary_set_uint64(reply, "pid", getpid());
        auto operation = xpc_dictionary_get_uint64(request, "operation");
        if (!operation) {
            auto channels = xpc_dictionary_get_int64(request, "channels");
            if (decoder_ || (channels != 1 && channels != 2) || !mapping_.attach(xpc_dictionary_get_value(request, "memory"))) return true;
            std::shared_ptr<const std::vector<uint8_t>> dnnWeights;
            if (xpc_dictionary_get_bool(request, "dred")) {
                size_t weightsSize = 0;
                auto weights = static_cast<const uint8_t *>(xpc_dictionary_get_data(request, "dnn_weights", &weightsSize));
                dnnWeights = sharedDnnWeights(weights, weightsSize);
            }
            decoder_ = std::make_unique<DecoderSession>(int(channels), xpc_dictionary_get_bool(request, "generate_plc"), std::move(dnnWeights));
            if (xpc_dictionary_get_bool(request, "mailbox")) {
                if (!request_.attach(request, "request_signal") || !response_.attach(request, "response_signal")) { decoder_.reset(); return true; }
                worker_ = std::thread([this] { run(); });
                xpc_transaction_begin();
                activity_ = true;
            }
            xpc_dictionary_set_bool(reply, "ready", true);
            return true;
        }
        size_t size = 0;
        if (worker_.joinable()) return true;
        auto bytes = static_cast<const uint8_t *>(xpc_dictionary_get_data(request, "bytes", &size));
        auto sequence = xpc_dictionary_get_uint64(request, "sequence");
        auto requested = xpc_dictionary_get_uint64(request, "requested");
        if (!decoder_ || sequence != nextSequence_ || size > maximumPacketBytes || !validRequest(operation, requested)) return true;
        auto pcm = mapping_.get();
        pcm->started.store(sequence, std::memory_order_release);
        NativeFaultScope faultScope(pcm);
#if CALLS_REMOTE_AUDIO_LAB
        auto fault = xpc_dictionary_get_int64(request, "fault");
        if (fault == 1) raise(SIGABRT);
        if (fault == 2) usleep(300000);
        if (fault == 3) usleep(50000);
#endif
        auto result = decoder_->perform(Operation(operation), bytes, size, requested);
        if (result.count > int(maximumSamples)) result.count = -1;
        for (int i = 0; i < result.count; ++i) pcm->samples[i].store(result.pcm[i], std::memory_order_relaxed);
        pcm->completed.store(sequence, std::memory_order_release);
        xpc_dictionary_set_uint64(reply, "sequence", sequence);
        xpc_dictionary_set_int64(reply, "count", result.count);
        xpc_dictionary_set_int64(reply, "duration", result.duration);
        xpc_dictionary_set_int64(reply, "redundant", result.redundantDuration);
        xpc_dictionary_set_bool(reply, "fec", result.fec);
        xpc_dictionary_set_int64(reply, "speech", result.speech);
        ++nextSequence_;
        return true;
    }
private:
    void run() {
        auto pcm = mapping_.get();
#if CALLS_REMOTE_AUDIO_LAB
        if (labTimeshareWorkers.load()) pthread_set_qos_class_self_np(QOS_CLASS_BACKGROUND, 0);
        else
#endif
        configureAudioThread();
        pcm->workerRealtime.store(audioThreadRealtime(), std::memory_order_release);
        std::array<uint8_t, maximumPacketBytes> bytes;
        bool respond = false;
        while (!stopping_.load()) {
            if (respond) request_.waitSignaling(response_, NSEC_PER_SEC);
            else request_.wait(NSEC_PER_SEC);
            respond = false;
            if (stopping_.load()) break;
            auto sequence = pcm->submitted.load(std::memory_order_acquire);
            if (sequence != nextSequence_) continue;
            auto size = pcm->size.load();
            auto operation = pcm->operation.load();
            auto requested = pcm->requested.load();
            if (size > maximumPacketBytes || !validRequest(operation, requested)) break;
            for (size_t i = 0; i < size; ++i) bytes[i] = pcm->bytes[i].load(std::memory_order_relaxed);
#if CALLS_REMOTE_AUDIO_LAB
            auto stall = pcm->fault.load();
            if (stall > 1000) usleep(useconds_t(stall - 1000) * 1000);
#endif
            int expected = 1;
            if (!pcm->state.compare_exchange_strong(expected, 2)) continue;
            pcm->workerRealtime.store(audioThreadRealtime(), std::memory_order_relaxed);
            pcm->started.store(sequence, std::memory_order_release);
            NativeFaultScope faultScope(pcm);
            startedAt_.store(clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
#if CALLS_REMOTE_AUDIO_LAB
            auto fault = pcm->fault.load();
            if (fault == 1) raise(SIGABRT);
            if (fault == 2) usleep(300000);
            if (fault == 3) usleep(50000);
#endif
            auto result = decoder_->perform(Operation(operation), size ? bytes.data() : nullptr, size, requested);
            for (int i = 0; i < result.count && i < int(maximumSamples); ++i) pcm->samples[i].store(result.pcm[i], std::memory_order_relaxed);
            pcm->count.store(result.count);
            pcm->duration.store(result.duration);
            pcm->redundant.store(result.redundantDuration);
            pcm->speech.store(result.speech);
            pcm->fec.store(result.fec);
            pcm->state.store(3);
            pcm->completed.store(sequence, std::memory_order_release);
            startedAt_.store(0);
            ++nextSequence_;
            respond = true;
        }
        if (respond) response_.signal();
    }
    Signal request_;
    Signal response_;
    std::thread worker_;
    std::atomic<bool> stopping_{false};
    std::atomic<uint64_t> startedAt_{0};
    bool activity_ = false;
    xpc_object_t hold_ = nullptr;
    Mapping mapping_;
    std::unique_ptr<DecoderSession> decoder_;
    uint64_t nextSequence_ = 1;
};

}
