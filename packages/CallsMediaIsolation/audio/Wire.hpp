#pragma once

#include "CallsRemoteAudio.hpp"
#include "Signal.hpp"
#include <atomic>
#include <new>
#include <xpc/xpc.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>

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

class SharedSignal final : public Signal {
public:
    ~SharedSignal() {
        if (!isAttached_) return;
        if (value_) mach_port_deallocate(mach_task_self(), value_);
        value_ = MACH_PORT_NULL;
    }
    bool attach(xpc_object_t request, const char *key) {
        isAttached_ = true;
        value_ = xpc_dictionary_copy_mach_send(request, key);
        return value_ != MACH_PORT_NULL;
    }
    void share(xpc_object_t request, const char *key) { xpc_dictionary_set_mach_send(request, key, value_); }
    bool waitSignaling(SharedSignal &signal, uint64_t nanos) { return semaphore_timedwait_signal(value_, signal.value_, duration(nanos)) == KERN_SUCCESS; }
private:
    bool isAttached_ = false;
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
