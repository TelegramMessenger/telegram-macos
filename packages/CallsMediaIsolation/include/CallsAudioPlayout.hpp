#pragma once

#include <algorithm>
#include <cstdint>
#include <functional>
#include <memory>
#include <vector>
#include <time.h>

namespace calls::audio {

inline uint64_t playoutNow() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
inline thread_local uint64_t currentPlayoutDeadline = 0;
inline constexpr uint64_t playoutBudgetNs = 6000000;
inline uint64_t operationDeadline() { return currentPlayoutDeadline ? currentPlayoutDeadline : playoutNow() + playoutBudgetNs; }

class PlayoutScope {
public:
    explicit PlayoutScope(uint64_t deadline = playoutNow() + playoutBudgetNs) : previous_(currentPlayoutDeadline) {
        currentPlayoutDeadline = previous_ ? std::min(previous_, deadline) : deadline;
    }
    ~PlayoutScope() { currentPlayoutDeadline = previous_; }
private:
    uint64_t previous_;
};

class PlayoutWorker {
public:
    explicit PlayoutWorker(std::function<void()> job);
    ~PlayoutWorker();
    PlayoutWorker(const PlayoutWorker &) = delete;
    PlayoutWorker &operator=(const PlayoutWorker &) = delete;
private:
    friend class PlayoutBatch;
    struct State;
    std::unique_ptr<State> state_;
};

class PlayoutBatch {
public:
    PlayoutBatch();
    explicit PlayoutBatch(std::vector<std::function<void()>> jobs);
    ~PlayoutBatch();
    void add(std::unique_ptr<PlayoutWorker> worker);
    std::unique_ptr<PlayoutWorker> remove(const PlayoutWorker *worker);
    size_t size() const { return workers_.size(); }
    bool run();
private:
    std::vector<std::unique_ptr<PlayoutWorker>> workers_;
};

}
