#pragma once

#include "CallsFaultState.hpp"
#include <new>
#include <xpc/xpc.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>

namespace calls {

class FaultMarker final : public FaultState {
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
private:
    std::atomic<int> *value() const override { return reinterpret_cast<std::atomic<int> *>(address_); }
    mach_vm_address_t address_ = 0;
    mach_vm_size_t size_ = 0;
};

}
