#ifndef CrashStackLinux_h
#define CrashStackLinux_h

#include <stddef.h>
#include <stdint.h>
#include <ucontext.h>

#if defined(__aarch64__)
enum { framePointer = 29, returnAddress = 30, stackPointer = 31, programCounterRegister = 32, crashRegisterCount };
#else
enum { framePointer = 6, stackPointer = 7, returnAddress = 16, programCounterRegister = 16, crashRegisterCount };
#endif

typedef struct {
    uint64_t values[crashRegisterCount];
    int isExact;
} CrashRegisters;

int prepareCrashMemory(void);
int readCrashMemory(void *result, uint64_t address, size_t size);
void readCrashRegisters(CrashRegisters *registers, const mcontext_t *context);
int unwindCrashFrame(CrashRegisters *registers, uint64_t unwindTable);

#endif
