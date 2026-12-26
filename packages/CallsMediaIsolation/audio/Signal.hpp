#pragma once

#include <cstdint>
#ifdef __APPLE__
#include <mach/mach.h>
#include <mach/semaphore.h>
#include <mach/sync_policy.h>
#include <time.h>
#else
#include <chrono>
#include <semaphore>
#endif

namespace calls::audio {

class Signal {
public:
    Signal() = default;
    Signal(const Signal &) = delete;
    Signal &operator=(const Signal &) = delete;
    ~Signal() {
#ifdef __APPLE__
        if (value_) semaphore_destroy(mach_task_self(), value_);
#endif
    }
    bool create() {
#ifdef __APPLE__
        return semaphore_create(mach_task_self(), &value_, SYNC_POLICY_FIFO, 0) == KERN_SUCCESS;
#else
        return true;
#endif
    }
    void signal() {
#ifdef __APPLE__
        semaphore_signal(value_);
#else
        value_.release();
#endif
    }
    bool wait(uint64_t nanos) {
#ifdef __APPLE__
        return semaphore_timedwait(value_, duration(nanos)) == KERN_SUCCESS;
#else
        return value_.try_acquire_for(std::chrono::nanoseconds(nanos));
#endif
    }
protected:
#ifdef __APPLE__
    static mach_timespec_t duration(uint64_t nanos) { return {unsigned(nanos / NSEC_PER_SEC), int(nanos % NSEC_PER_SEC)}; }
    semaphore_t value_ = MACH_PORT_NULL;
#else
    std::counting_semaphore<> value_{0};
#endif
};

}
