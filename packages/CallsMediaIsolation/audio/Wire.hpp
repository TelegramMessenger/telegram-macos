#pragma once

#include "CallsRemoteAudio.hpp"
#include <atomic>
#include <new>
#include <xpc/xpc.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <mach/semaphore.h>
#include <mach/sync_policy.h>

namespace calls::audio {

struct alignas(64) SharedPcm {
    std::atomic<bool> workerRealtime{false};
    std::atomic<uint64_t> faulted{0};
    std::atomic<uint64_t> started{0};
    std::atomic<uint64_t> completed{0};
    std::atomic<uint64_t> submitted{0};
    std::atomic<int> state{0};
    std::atomic<uint64_t> operation{0};
    std::atomic<uint64_t> requested{0};
    std::atomic<uint64_t> size{0};
    std::atomic<int> fault{0};
    std::atomic<int> count{-1};
    std::atomic<int> duration{-1};
    std::atomic<int> redundant{-1};
    std::atomic<int> speech{1};
    std::atomic<bool> fec{false};
    std::atomic<uint8_t> bytes[maximumPacketBytes]{};
    std::atomic<int16_t> samples[maximumSamples]{};
};
static_assert(std::atomic<uint64_t>::is_always_lock_free);
static_assert(std::atomic<int16_t>::is_always_lock_free);

class Signal {
public:
    ~Signal() {
        if (value_) {
            if (owned_) semaphore_destroy(mach_task_self(), value_);
            else mach_port_deallocate(mach_task_self(), value_);
        }
    }
    bool create() {
        owned_ = true;
        return semaphore_create(mach_task_self(), &value_, SYNC_POLICY_FIFO, 0) == KERN_SUCCESS;
    }
    bool attach(xpc_object_t request, const char *key) {
        value_ = xpc_dictionary_copy_mach_send(request, key);
        return value_ != MACH_PORT_NULL;
    }
    void share(xpc_object_t request, const char *key) { xpc_dictionary_set_mach_send(request, key, value_); }
    void signal() { semaphore_signal(value_); }
    kern_return_t wait(uint64_t nanos) {
        mach_timespec_t duration{unsigned(nanos / NSEC_PER_SEC), int(nanos % NSEC_PER_SEC)};
        return semaphore_timedwait(value_, duration);
    }
    kern_return_t waitSignaling(Signal &signal, uint64_t nanos) {
        mach_timespec_t duration{unsigned(nanos / NSEC_PER_SEC), int(nanos % NSEC_PER_SEC)};
        return semaphore_timedwait_signal(value_, signal.value_, duration);
    }
private:
    semaphore_t value_ = MACH_PORT_NULL;
    bool owned_ = false;
};

class Mapping {
public:
    ~Mapping() { if (address_) mach_vm_deallocate(mach_task_self(), address_, size_); }
    bool create() {
        size_ = round_page(sizeof(SharedPcm));
        if (mach_vm_allocate(mach_task_self(), &address_, size_, VM_FLAGS_ANYWHERE) != KERN_SUCCESS) return false;
        new (get()) SharedPcm();
        return true;
    }
    bool attach(xpc_object_t memory) {
        if (!memory || xpc_get_type(memory) != XPC_TYPE_SHMEM) return false;
        void *address = nullptr;
        size_ = xpc_shmem_map(memory, &address);
        address_ = reinterpret_cast<mach_vm_address_t>(address);
        return address_ && size_ == round_page(sizeof(SharedPcm));
    }
    SharedPcm *get() const { return reinterpret_cast<SharedPcm *>(address_); }
    xpc_object_t share() { return xpc_shmem_create(get(), size_); }
private:
    mach_vm_address_t address_ = 0;
    mach_vm_size_t size_ = 0;
};

}
