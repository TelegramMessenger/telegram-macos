#pragma once

#include <algorithm>
#include <cstdint>
#include <mutex>

namespace calls::audio {

class ReconnectGate {
public:
    static constexpr uint64_t baseDelayNs = 50000000;
    static constexpr uint64_t maximumDelayNs = 400000000;
    static constexpr uint64_t stableNs = 1000000000;
    static constexpr uint64_t probeTimeoutNs = 2500000000;
    static constexpr int breakerLaunches = 8;

    enum class Admission { launch, wait, closed };
    enum class Failure { ignored, backoff, opened };
    enum class Cause { exit, stall };

    struct Snapshot {
        int failures = 0;
        int exits = 0;
        uint64_t retryAt = 0;
        bool open = false;
        uint64_t launches = 0;
        int decoders = 0;
    };

    static uint64_t delay(int failures) {
        if (failures <= 0) return 0;
        return std::min(maximumDelayNs, baseDelayNs << std::min(failures - 1, 16));
    }

    void attach() {
        std::lock_guard<std::mutex> lock(mutex_);
        ++decoders_;
    }
    void detach(const void *owner) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (prober_ == owner) prober_ = nullptr;
        if (--decoders_ <= 0) {
            decoders_ = 0;
            failures_ = 0;
            exits_ = 0;
            retryAt_ = 0;
            admitting_ = false;
            open_ = false;
            prober_ = nullptr;
            ++epoch_;
        }
    }
    Admission admit(const void *owner, uint64_t now, uint64_t &epoch) {
        std::lock_guard<std::mutex> lock(mutex_);
        auto admission = evaluate(owner, now);
        if (admission != Admission::launch) return admission;
        if (failures_ && !admitting_ && prober_ != owner) {
            prober_ = owner;
            probeStartedAt_ = now;
        }
        epoch = epoch_;
        ++launches_;
        return Admission::launch;
    }
    Admission peek(const void *owner, uint64_t now) const {
        std::lock_guard<std::mutex> lock(mutex_);
        return evaluate(owner, now);
    }
    void connected(const void *owner, uint64_t epoch) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (prober_ == owner) prober_ = nullptr;
        if (epoch == epoch_ && failures_) admitting_ = true;
    }
    void stable(uint64_t epoch) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (epoch != epoch_ || open_) return;
        failures_ = 0;
        exits_ = 0;
        retryAt_ = 0;
        admitting_ = false;
    }
    Failure failed(const void *owner, uint64_t epoch, bool wasStable, uint64_t now, Cause cause = Cause::exit) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (prober_ == owner) prober_ = nullptr;
        if (open_ || epoch != epoch_) return Failure::ignored;
        failures_ = wasStable ? 1 : failures_ + 1;
        if (wasStable) exits_ = 0;
        if (cause == Cause::exit) ++exits_;
        ++epoch_;
        admitting_ = false;
        if (exits_ >= breakerLaunches) {
            open_ = true;
            return Failure::opened;
        }
        retryAt_ = now + delay(failures_);
        return Failure::backoff;
    }
    Snapshot snapshot() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return {failures_, exits_, retryAt_, open_, launches_, decoders_};
    }
private:
    Admission evaluate(const void *owner, uint64_t now) const {
        if (open_) return Admission::closed;
        if (!failures_ || admitting_) return Admission::launch;
        if (now < retryAt_) return Admission::wait;
        if (prober_ && prober_ != owner && now - probeStartedAt_ < probeTimeoutNs) return Admission::wait;
        return Admission::launch;
    }
    mutable std::mutex mutex_;
    int decoders_ = 0;
    int failures_ = 0;
    int exits_ = 0;
    uint64_t retryAt_ = 0;
    uint64_t epoch_ = 1;
    uint64_t launches_ = 0;
    uint64_t probeStartedAt_ = 0;
    const void *prober_ = nullptr;
    bool admitting_ = false;
    bool open_ = false;
};

ReconnectGate &reconnectGate();

}
