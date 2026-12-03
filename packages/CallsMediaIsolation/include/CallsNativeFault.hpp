#pragma once

#include <signal.h>
#include <mutex>
#include <pthread.h>
#include <atomic>
#include <memory>
#if CALLS_REMOTE_VIDEO_LAB
#include <vector>
#include <algorithm>
#endif

namespace calls {

static_assert(std::atomic<void *>::is_always_lock_free && std::atomic<unsigned>::is_always_lock_free);

class NativeFaultDomain {
public:
    explicit NativeFaultDomain(void (*fault)(void *)) : fault_(fault) {}
    void publish(std::shared_ptr<void> owner) {
        context_.store(owner.get());
        while (readers_.load()) {}
        owner_ = std::move(owner);
    }
    void fault() {
        readers_.fetch_add(1);
        if (auto context = context_.load()) fault_(context);
        readers_.fetch_sub(1);
    }
#if CALLS_REMOTE_VIDEO_LAB
    void started() {
        std::lock_guard<std::mutex> lock(workersMutex_);
        workers_.push_back(pthread_self());
    }
    void stopped() {
        std::lock_guard<std::mutex> lock(workersMutex_);
        auto thread = pthread_self();
        workers_.erase(std::remove(workers_.begin(), workers_.end(), thread), workers_.end());
    }
    bool crashWorker() {
        std::lock_guard<std::mutex> lock(workersMutex_);
        return !workers_.empty() && pthread_kill(workers_.front(), SIGABRT) == 0;
    }
#endif
private:
    std::atomic<void *> context_{nullptr};
    std::atomic<unsigned> readers_{0};
    std::shared_ptr<void> owner_;
    void (*fault_)(void *);
#if CALLS_REMOTE_VIDEO_LAB
    std::mutex workersMutex_;
    std::vector<pthread_t> workers_;
#endif
};

class NativeFaultScope {
public:
    NativeFaultScope(void *context, void (*fault)(void *), std::shared_ptr<NativeFaultDomain> domain = {}) : domain_(std::move(domain)), previousScope_(active_) {
        static std::once_flag installed;
        std::call_once(installed, [] {
            for (int signal : {SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP}) {
                struct sigaction action{};
                action.sa_handler = handle;
                sigemptyset(&action.sa_mask);
                sigaction(signal, &action, &previous_[signal]);
            }
        });
        context_ = context;
        fault_ = fault;
        active_ = this;
        sigset_t mask;
        sigemptyset(&mask);
        for (int signal : {SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP}) sigaddset(&mask, signal);
        pthread_sigmask(SIG_UNBLOCK, &mask, &previousMask_);
    }
    ~NativeFaultScope() {
        pthread_sigmask(SIG_SETMASK, &previousMask_, nullptr);
        active_ = previousScope_;
    }
    static std::shared_ptr<NativeFaultDomain> workerDomain() { return active_ ? active_->domain_ : nullptr; }
    static void raised(int signal) {
        if (signal == SIGABRT || signal == SIGBUS || signal == SIGFPE || signal == SIGILL || signal == SIGSEGV || signal == SIGTRAP) {
            if (active_) active_->fault_(active_->context_);
        }
    }
private:
    static void handle(int signal) {
        if (active_) active_->fault_(active_->context_);
        sigaction(signal, &previous_[signal], nullptr);
        raise(signal);
    }
    std::shared_ptr<NativeFaultDomain> domain_;
    sigset_t previousMask_;
    void *context_;
    void (*fault_)(void *);
    NativeFaultScope *previousScope_;
    inline static thread_local NativeFaultScope *active_ = nullptr;
    inline static struct sigaction previous_[NSIG]{};
};

}
