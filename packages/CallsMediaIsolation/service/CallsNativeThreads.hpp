#pragma once

#include "CallsNativeFault.hpp"
#include <dlfcn.h>
#include <cerrno>

namespace calls {

inline const auto nativeRaise = reinterpret_cast<int (*)(int)>(dlsym(RTLD_NEXT, "raise"));

struct NativeWorkerStart {
    std::shared_ptr<NativeFaultDomain> domain;
    void *(*run)(void *);
    void *context;
    static void *start(void *value) {
        std::unique_ptr<NativeWorkerStart> worker(static_cast<NativeWorkerStart *>(value));
        NativeFaultScope scope(worker->domain.get(), [](void *context) { static_cast<NativeFaultDomain *>(context)->fault(); }, worker->domain);
#if CALLS_REMOTE_VIDEO_LAB
        worker->domain->started();
#endif
        auto result = worker->run(worker->context);
#if CALLS_REMOTE_VIDEO_LAB
        worker->domain->stopped();
#endif
        return result;
    }
};

}

extern "C" int raise(int signal) {
    calls::NativeFaultScope::raised(signal);
    return calls::nativeRaise(signal);
}

extern "C" int pthread_create(pthread_t *thread, const pthread_attr_t *attributes, void *(*run)(void *), void *context) {
    static auto create = reinterpret_cast<decltype(&pthread_create)>(dlsym(RTLD_NEXT, "pthread_create"));
    if (!create) return EAGAIN;
    auto domain = calls::NativeFaultScope::workerDomain();
    if (!domain) return create(thread, attributes, run, context);
    auto worker = std::make_unique<calls::NativeWorkerStart>(calls::NativeWorkerStart{std::move(domain), run, context});
    int status = create(thread, attributes, calls::NativeWorkerStart::start, worker.get());
    if (!status) worker.release();
    return status;
}
