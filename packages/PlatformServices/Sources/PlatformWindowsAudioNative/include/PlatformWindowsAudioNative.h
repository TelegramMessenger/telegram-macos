#pragma once
#include <stdint.h>

#ifdef _WIN32
int32_t platform_windows_call_device_id(int32_t capture, uint16_t *output, int32_t capacity);
#endif

typedef struct platform_windows_call_sound platform_windows_call_sound;

platform_windows_call_sound *platform_windows_call_sound_open(int32_t *error);
int32_t platform_windows_call_sound_read(platform_windows_call_sound *sound, float *samples, int32_t capacity, int32_t wait_ms);
void platform_windows_call_sound_close(platform_windows_call_sound *sound);
