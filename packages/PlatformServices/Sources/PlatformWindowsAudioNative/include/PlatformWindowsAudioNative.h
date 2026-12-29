#pragma once
#include <stdint.h>

typedef struct platform_windows_audio_stream platform_windows_audio_stream;
typedef struct platform_windows_audio_watch platform_windows_audio_watch;

platform_windows_audio_stream *platform_windows_audio_open(int32_t sample_rate, int32_t channels, int32_t buffer_frames);
int32_t platform_windows_audio_prepare(platform_windows_audio_stream *stream);
int32_t platform_windows_audio_write(platform_windows_audio_stream *stream, const uint8_t *bytes, int32_t count);
void platform_windows_audio_interrupt(platform_windows_audio_stream *stream);
void platform_windows_audio_close(platform_windows_audio_stream *stream);

#ifdef _WIN32
typedef struct {
    uint32_t (*open)(void **handle, const void *format, void *done_event);
    uint32_t (*prepare)(void *handle, void *header);
    uint32_t (*write)(void *handle, void *header);
    uint32_t (*reset)(void *handle);
    uint32_t (*unprepare)(void *handle, void *header);
    uint32_t (*close)(void *handle);
} platform_windows_wave;

platform_windows_audio_stream *platform_windows_audio_open_driver(platform_windows_wave wave, int32_t sample_rate, int32_t channels, int32_t buffer_frames);
int32_t platform_windows_call_device_id(int32_t capture, uint16_t *output, int32_t capacity);
#endif

int32_t platform_windows_audio_default_id(uint16_t *units, int32_t capacity);
double platform_windows_audio_monotonic_time(void);

platform_windows_audio_watch *platform_windows_audio_watch_open(void);
int32_t platform_windows_audio_watch_wait(platform_windows_audio_watch *watch);
void platform_windows_audio_watch_cancel(platform_windows_audio_watch *watch);
void platform_windows_audio_watch_close(platform_windows_audio_watch *watch);

typedef struct platform_windows_call_sound platform_windows_call_sound;

platform_windows_call_sound *platform_windows_call_sound_open(int32_t *error);
int32_t platform_windows_call_sound_read(platform_windows_call_sound *sound, float *samples, int32_t capacity, int32_t wait_ms);
void platform_windows_call_sound_close(platform_windows_call_sound *sound);
