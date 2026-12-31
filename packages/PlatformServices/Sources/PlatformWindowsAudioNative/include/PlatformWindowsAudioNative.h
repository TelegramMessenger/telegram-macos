#pragma once
#include <stdint.h>

typedef struct platform_windows_call_sound platform_windows_call_sound;

platform_windows_call_sound *platform_windows_call_sound_open(int32_t *error);
int32_t platform_windows_call_sound_read(platform_windows_call_sound *sound, float *samples, int32_t capacity, int32_t wait_ms);
void platform_windows_call_sound_close(platform_windows_call_sound *sound);
