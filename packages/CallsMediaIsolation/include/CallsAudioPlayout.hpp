#pragma once

#include "CallsSystem.hpp"
#include <algorithm>
#include <cstdint>
#include <functional>
#include <memory>
#include <vector>

namespace calls::audio {

inline thread_local uint64_t currentPlayoutDeadline = 0;
inline constexpr uint64_t playoutBudgetNs = 6000000;
inline uint64_t operationDeadline() { return currentPlayoutDeadline ? currentPlayoutDeadline : uptime() + playoutBudgetNs; }

class PlayoutScope {
public:
    explicit PlayoutScope(uint64_t deadline = uptime() + playoutBudgetNs) : previous_(currentPlayoutDeadline) {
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
