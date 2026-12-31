#ifndef PLATFORM_WINDOWS_PATHS_NATIVE_H
#define PLATFORM_WINDOWS_PATHS_NATIVE_H

#include <stdbool.h>
#include <stddef.h>
#include <wchar.h>

#ifdef __cplusplus
extern "C" {
#endif

void platform_windows_allow_long_paths(void);
bool platform_windows_rename(void *file, const wchar_t *path);
bool platform_windows_remove(void *file);
bool platform_windows_store(const void *bytes, size_t count, const wchar_t *unfinished, const wchar_t *path);

#ifdef __cplusplus
}
#endif

#endif
