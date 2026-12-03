#include "DocumentTransport.h"
#include <dispatch/dispatch.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <sys/mman.h>
#include <unistd.h>
#include <string.h>

CFDataRef document_xpc_data_pages(CFDataRef data, size_t *pixel_offset) {
    size_t length = (size_t)CFDataGetLength(data);
    size_t page = (size_t)getpagesize();
    if (length == 0 || length > 256 * 1024 * 1024) { return NULL; }
    uintptr_t source = (uintptr_t)CFDataGetBytePtr(data);
    size_t offset = source % page;
    size_t allocation = (offset + length + page - 1) & ~(page - 1);
    mach_vm_address_t address = 0;
    vm_prot_t current = 0, maximum = 0;
    kern_return_t status = mach_vm_remap(mach_task_self(), &address, allocation, 0, VM_FLAGS_ANYWHERE, mach_task_self(), source - offset, TRUE, &current, &maximum, VM_INHERIT_NONE);
    if (status != KERN_SUCCESS) { return NULL; }
    void *bytes = (void *)(uintptr_t)address;
    size_t tail = allocation - offset - length;
    if (offset != 0) {
        if (mach_vm_protect(mach_task_self(), address, page, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) {
            mach_vm_deallocate(mach_task_self(), address, allocation);
            return NULL;
        }
        memset(bytes, 0, offset);
    }
    if (tail != 0) {
        if ((offset == 0 || allocation > page) && mach_vm_protect(mach_task_self(), address + allocation - page, page, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) {
            mach_vm_deallocate(mach_task_self(), address, allocation);
            return NULL;
        }
        memset((char *)bytes + offset + length, 0, tail);
    }
    if (mprotect(bytes, allocation, PROT_READ) != 0) {
        mach_vm_deallocate(mach_task_self(), address, allocation);
        return NULL;
    }
    dispatch_data_t owner = dispatch_data_create(bytes, allocation, NULL, DISPATCH_DATA_DESTRUCTOR_MUNMAP);
    if (owner == NULL) {
        mach_vm_deallocate(mach_task_self(), address, allocation);
        return NULL;
    }
    *pixel_offset = offset;
    return (CFDataRef)owner;
}

CFDataRef document_xpc_data_from_immutable(CFDataRef data) {
    CFDataRef storage = CFRetain(data);
    dispatch_data_t transport = dispatch_data_create(CFDataGetBytePtr(storage), (size_t)CFDataGetLength(storage), NULL, ^{
        CFRelease(storage);
    });
    if (transport == NULL) {
        CFRelease(storage);
    }
    return (CFDataRef)transport;
}
