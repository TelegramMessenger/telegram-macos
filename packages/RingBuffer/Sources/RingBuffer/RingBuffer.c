#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

#include "RingBuffer.h"

#include <stdio.h>
#include <stdlib.h>

#if defined(__APPLE__)
#include <mach/mach.h>
#include <unistd.h>
#elif defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>
#endif

#if defined(__APPLE__)
#define reportResult(result,operation) (_reportResult((result),(operation),strrchr(__FILE__, '/')+1,__LINE__))
static inline bool _reportResult(kern_return_t result, const char *operation, const char* file, int line) {
    if ( result != ERR_SUCCESS ) {
        printf("%s:%d: %s: %s\n", file, line, operation, mach_error_string(result));
        return false;
    }
    return true;
}
#endif

static int32_t mirroredLength(int32_t length) {
    if ( length <= 0 ) {
        return 0;
    }
#if defined(_WIN32)
    SYSTEM_INFO information;
    GetSystemInfo(&information);
    uint64_t page = information.dwAllocationGranularity;
#else
    long systemPage = sysconf(_SC_PAGESIZE);
    uint64_t page = systemPage > 0 ? (uint64_t)systemPage : 0;
#endif
    if ( page == 0 || length > INT32_MAX / 2 ) {
        return 0;
    }
    int64_t rounded = ((int64_t)length + (int64_t)page - 1) / (int64_t)page * (int64_t)page;
    if ( rounded > INT32_MAX / 2 ) {
        return 0;
    }
    return (int32_t)rounded;
}

#if defined(__APPLE__)
static bool mapMirrored(TPCircularBuffer *buffer) {
    int retries = 3;
    while ( true ) {
        vm_address_t bufferAddress;
        kern_return_t result = vm_allocate(mach_task_self(),
                                           &bufferAddress,
                                           buffer->length * 2,
                                           VM_FLAGS_ANYWHERE);
        if ( result != ERR_SUCCESS ) {
            if ( retries-- == 0 ) {
                reportResult(result, "Buffer allocation");
                return false;
            }
            continue;
        }

        result = vm_deallocate(mach_task_self(),
                               bufferAddress + buffer->length,
                               buffer->length);
        if ( result != ERR_SUCCESS ) {
            if ( retries-- == 0 ) {
                reportResult(result, "Buffer deallocation");
                return false;
            }
            vm_deallocate(mach_task_self(), bufferAddress, buffer->length);
            continue;
        }

        vm_address_t virtualAddress = bufferAddress + buffer->length;
        vm_prot_t cur_prot, max_prot;
        result = vm_remap(mach_task_self(),
                          &virtualAddress,
                          buffer->length,
                          0,
                          0,
                          mach_task_self(),
                          bufferAddress,
                          0,
                          &cur_prot,
                          &max_prot,
                          VM_INHERIT_DEFAULT);
        if ( result != ERR_SUCCESS ) {
            if ( retries-- == 0 ) {
                reportResult(result, "Remap buffer memory");
                return false;
            }
            vm_deallocate(mach_task_self(), bufferAddress, buffer->length);
            continue;
        }

        if ( virtualAddress != bufferAddress+buffer->length ) {
            if ( retries-- == 0 ) {
                printf("Couldn't map buffer memory to end of buffer\n");
                return false;
            }

            vm_deallocate(mach_task_self(), virtualAddress, buffer->length);
            vm_deallocate(mach_task_self(), bufferAddress, buffer->length);
            continue;
        }

        buffer->buffer = (void*)bufferAddress;
        return true;
    }
}
#elif defined(_WIN32)
static bool mapMirrored(TPCircularBuffer *buffer) {
    SIZE_T length = (SIZE_T)buffer->length;
    HANDLE mapping = CreateFileMappingW(INVALID_HANDLE_VALUE, NULL, PAGE_READWRITE, 0, (DWORD)length, NULL);
    if ( mapping == NULL ) {
        return false;
    }

    for ( int retry = 0; retry < 100; retry++ ) {
        void *reservation = VirtualAlloc(NULL, length * 2, MEM_RESERVE, PAGE_NOACCESS);
        if ( reservation == NULL ) {
            break;
        }
        if ( !VirtualFree(reservation, 0, MEM_RELEASE) ) {
            continue;
        }

        void *first = MapViewOfFileEx(mapping, FILE_MAP_ALL_ACCESS, 0, 0, length, reservation);
        if ( first != reservation ) {
            if ( first != NULL ) {
                UnmapViewOfFile(first);
            }
            continue;
        }
        void *second = MapViewOfFileEx(mapping, FILE_MAP_ALL_ACCESS, 0, 0, length, (char *)reservation + length);
        if ( second == (char *)reservation + length ) {
            CloseHandle(mapping);
            buffer->buffer = reservation;
            return true;
        }
        if ( second != NULL ) {
            UnmapViewOfFile(second);
        }
        UnmapViewOfFile(first);
    }

    CloseHandle(mapping);
    return false;
}
#else
static bool mapMirrored(TPCircularBuffer *buffer) {
    int descriptor = memfd_create("TPCircularBuffer", MFD_CLOEXEC);
    if ( descriptor < 0 ) {
        return false;
    }
    if ( ftruncate(descriptor, buffer->length) != 0 ) {
        close(descriptor);
        return false;
    }

    size_t mirrored = (size_t)buffer->length * 2;
    void *reservation = mmap(NULL, mirrored, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if ( reservation == MAP_FAILED ) {
        close(descriptor);
        return false;
    }

    void *first = mmap(reservation, (size_t)buffer->length, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_FIXED, descriptor, 0);
    void *second = NULL;
    if ( first == reservation ) {
        second = mmap((char *)reservation + buffer->length, (size_t)buffer->length, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_FIXED, descriptor, 0);
    }
    close(descriptor);

    if ( first != reservation || second != (char *)reservation + buffer->length ) {
        munmap(reservation, mirrored);
        return false;
    }

    buffer->buffer = reservation;
    return true;
}
#endif

bool TPCircularBufferInit(TPCircularBuffer *buffer, int32_t length) {
    return _TPCircularBufferInit(buffer, length, sizeof(TPCircularBuffer));
}

bool _TPCircularBufferInit(TPCircularBuffer *buffer, int32_t length, size_t structSize) {
    if ( structSize != sizeof(TPCircularBuffer) ) {
        fprintf(stderr, "TPCircularBuffer: Header version mismatch. Check for old versions of TPCircularBuffer in your project\n");
        abort();
    }

    buffer->length = mirroredLength(length);
    if ( buffer->length == 0 || !mapMirrored(buffer) ) {
        memset(buffer, 0, sizeof(TPCircularBuffer));
        return false;
    }

    buffer->fillCount = 0;
    buffer->head = buffer->tail = 0;
    return true;
}

void TPCircularBufferCleanup(TPCircularBuffer *buffer) {
#if defined(__APPLE__)
    vm_deallocate(mach_task_self(), (vm_address_t)buffer->buffer, buffer->length * 2);
#elif defined(_WIN32)
    UnmapViewOfFile(buffer->buffer);
    UnmapViewOfFile((char *)buffer->buffer + buffer->length);
#else
    munmap(buffer->buffer, (size_t)buffer->length * 2);
#endif
    memset(buffer, 0, sizeof(TPCircularBuffer));
}

void TPCircularBufferClear(TPCircularBuffer *buffer) {
    int32_t fillCount;
    if ( TPCircularBufferTail(buffer, &fillCount) ) {
        TPCircularBufferConsume(buffer, fillCount);
    }
}
