#include "CallsAudioPlayout.hpp"
#include "CallsAudioThread.hpp"
#include "Wire.hpp"
#include <thread>
#include <pthread.h>

namespace calls::audio {

#if CALLS_REMOTE_AUDIO_LAB
static std::atomic<bool> realtimeWorkers{true};
bool labPlayoutRealtime() { return realtimeWorkers.load(); }
#endif

struct PlayoutWorker::State {
    explicit State(std::function<void()> job) : job(std::move(job)) {
        if (!start.create() || !done.create()) std::terminate();
        thread = std::thread([this] {
            [[maybe_unused]] bool realtime = configureAudioThread();
#if CALLS_REMOTE_AUDIO_LAB
            if (!realtime) realtimeWorkers.store(false);
#endif
            done.signal();
            for (;;) {
                while (start.wait(NSEC_PER_SEC) != KERN_SUCCESS) {}
                if (stop.load(std::memory_order_acquire)) return;
                PlayoutScope scope(deadline.load(std::memory_order_acquire));
                this->job();
                completed.store(true, std::memory_order_release);
                done.signal();
            }
        });
        while (done.wait(NSEC_PER_SEC) != KERN_SUCCESS) {}
    }
    ~State() {
        stop.store(true, std::memory_order_release);
        start.signal();
        thread.join();
    }
    std::function<void()> job;
    Signal start;
    Signal done;
    std::atomic<bool> stop{false};
    std::atomic<bool> completed{false};
    std::atomic<uint64_t> deadline{0};
    std::thread thread;
};

PlayoutWorker::PlayoutWorker(std::function<void()> job) : state_(std::make_unique<State>(std::move(job))) {}
PlayoutWorker::~PlayoutWorker() = default;

PlayoutBatch::PlayoutBatch() = default;
PlayoutBatch::PlayoutBatch(std::vector<std::function<void()>> jobs) {
    for (auto &job : jobs) workers_.push_back(std::make_unique<PlayoutWorker>(std::move(job)));
}
PlayoutBatch::~PlayoutBatch() = default;

void PlayoutBatch::add(std::unique_ptr<PlayoutWorker> worker) {
    if (worker) workers_.push_back(std::move(worker));
}

std::unique_ptr<PlayoutWorker> PlayoutBatch::remove(const PlayoutWorker *worker) {
    auto item = std::find_if(workers_.begin(), workers_.end(), [worker](const auto &value) { return value.get() == worker; });
    if (item == workers_.end()) return nullptr;
    auto removed = std::move(*item);
    workers_.erase(item);
    return removed;
}

bool PlayoutBatch::run() {
    if (pthread_main_np()) return false;
    if (workers_.empty()) return true;
    PlayoutScope scope;
    if (workers_.size() == 1) { workers_[0]->state_->job(); return true; }
    auto deadline = operationDeadline();
    for (auto &worker : workers_) {
        auto state = worker->state_.get();
        state->completed.store(false, std::memory_order_relaxed);
        state->deadline.store(deadline, std::memory_order_release);
        state->start.signal();
    }
    for (auto &worker : workers_) {
        auto state = worker->state_.get();
        while (state->done.wait(NSEC_PER_SEC) != KERN_SUCCESS) {}
        while (!state->completed.load(std::memory_order_acquire)) {}
    }
    return true;
}

}
