#include "PlatformWindowsPathsNative.h"

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winternl.h>

static const BYTE is_long_path_aware_process = 0x80;

void platform_windows_allow_long_paths(void) {
    BYTE *flags = NtCurrentTeb()->ProcessEnvironmentBlock->Reserved2;
    *flags |= is_long_path_aware_process;
}
#endif
