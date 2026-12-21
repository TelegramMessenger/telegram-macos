#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <IOSurface/IOSurfaceRef.h>
#include "DocumentTransport.h"
#include "DocumentException.h"
#include "DocumentBytes.h"

uintptr_t document_crash_enter_lane(int32_t lane, IOSurfaceRef _Nullable board, size_t offset);
void document_crash_leave_lane(int32_t lane, uintptr_t previous);
void document_crash_prepare_signal_stacks(void);
bool document_crash_prepare_thread(size_t stackSize);
void document_crash_mark_active(void);
