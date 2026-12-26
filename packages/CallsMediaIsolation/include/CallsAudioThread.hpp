#pragma once

#ifdef __APPLE__
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/thread_policy.h>
#include <pthread.h>
#include <cstdint>
#elif defined(_WIN32)
#include <windows.h>
#else
#include <pthread.h>
#include <sched.h>
#endif

namespace calls::audio {

#ifdef __APPLE__
inline bool configureAudioThread() {
    mach_timebase_info_data_t timebase{};
    if (mach_timebase_info(&timebase) != KERN_SUCCESS || !timebase.numer) return false;
    auto ticks = [timebase](uint64_t ns) { return uint32_t(ns * timebase.denom / timebase.numer); };
    thread_time_constraint_policy_data_t policy{ticks(10000000), ticks(1000000), ticks(2000000), true};
    auto thread = pthread_mach_thread_np(pthread_self());
    if (thread_policy_set(thread, THREAD_TIME_CONSTRAINT_POLICY, reinterpret_cast<thread_policy_t>(&policy), THREAD_TIME_CONSTRAINT_POLICY_COUNT) != KERN_SUCCESS) return false;
    boolean_t defaults = false;
    mach_msg_type_number_t count = THREAD_TIME_CONSTRAINT_POLICY_COUNT;
    if (thread_policy_get(thread, THREAD_TIME_CONSTRAINT_POLICY, reinterpret_cast<thread_policy_t>(&policy), &count, &defaults) != KERN_SUCCESS) return false;
    return !defaults && policy.period == ticks(10000000) && policy.computation > 0 && policy.computation <= policy.constraint;
}

inline bool audioThreadRealtime() {
    thread_basic_info_data_t info{};
    mach_msg_type_number_t count = THREAD_BASIC_INFO_COUNT;
    if (thread_info(pthread_mach_thread_np(pthread_self()), THREAD_BASIC_INFO, reinterpret_cast<thread_info_t>(&info), &count) != KERN_SUCCESS) return false;
    return info.policy != POLICY_TIMESHARE;
}
#elif defined(_WIN32)
inline bool configureAudioThread() { return SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_TIME_CRITICAL) != 0; }
#else
inline bool configureAudioThread() {
    sched_param priority{};
    priority.sched_priority = sched_get_priority_min(SCHED_RR) + 1;
    return pthread_setschedparam(pthread_self(), SCHED_RR, &priority) == 0;
}
#endif

}
