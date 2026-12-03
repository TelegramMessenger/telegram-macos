#pragma once

#include <atomic>
#include <new>
#include <xpc/xpc.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>

namespace calls {

class FaultMarker {
public:
    ~FaultMarker() { if (address_) mach_vm_deallocate(mach_task_self(), address_, size_); }
    bool create() {
        size_ = round_page(sizeof(std::atomic<int>));
        if (mach_vm_allocate(mach_task_self(), &address_, size_, VM_FLAGS_ANYWHERE) != KERN_SUCCESS) return false;
        new (value()) std::atomic<int>(0);
        return true;
    }
    bool attach(xpc_object_t request) {
        auto memory = xpc_dictionary_get_value(request, "fault_marker");
        if (!memory || xpc_get_type(memory) != XPC_TYPE_SHMEM) return false;
        void *address = nullptr;
        size_ = xpc_shmem_map(memory, &address);
        address_ = reinterpret_cast<mach_vm_address_t>(address);
        return address_ && size_ == round_page(sizeof(std::atomic<int>));
    }
    void share(xpc_object_t request) { xpc_dictionary_set_value(request, "fault_marker", xpc_shmem_create(value(), size_)); }
    void submit() { value()->store(1, std::memory_order_release); }
    bool begin() { int expected = 1; return value()->compare_exchange_strong(expected, 2); }
    void complete() { int expected = 2; value()->compare_exchange_strong(expected, 3); }
    bool active() const { return value()->load(std::memory_order_acquire) == 2; }
    void disconnect() { int expected = 2; value()->compare_exchange_strong(expected, 6); }
    void fault() { int expected = 2; value()->compare_exchange_strong(expected, 5); }
    bool cancel() { int expected = 1; value()->compare_exchange_strong(expected, 4); return expected == 5; }
private:
    std::atomic<int> *value() const { return reinterpret_cast<std::atomic<int> *>(address_); }
    mach_vm_address_t address_ = 0;
    mach_vm_size_t size_ = 0;
};

}
