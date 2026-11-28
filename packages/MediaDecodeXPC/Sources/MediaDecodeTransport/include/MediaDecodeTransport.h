#ifndef MEDIA_DECODE_TRANSPORT_H
#define MEDIA_DECODE_TRANSPORT_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

size_t MDRingSize(size_t capacity);
bool MDRingInitialize(void *memory, size_t size, size_t capacity);
size_t MDRingWrite(void *memory, size_t size, size_t capacity, const void *source, size_t count);
size_t MDRingRead(void *memory, size_t size, size_t capacity, void *destination, size_t count);
uint32_t MDAtomicLoad32(const void *memory);
void MDAtomicStore32(void *memory, uint32_t value);
void MDAtomicStore64(void *memory, uint64_t value);
bool MDCrashInstall(void);
void *MDCrashEnter(void *marker);
void MDCrashLeave(void *previous);
void MDCrashWorkerEnter(void *marker);
void MDCrashWorkerLeave(void);
#endif
