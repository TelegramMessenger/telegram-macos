#include "PlatformWindowsAudioNative.h"

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <mmsystem.h>
#include <stdlib.h>
#include <string.h>
#pragma comment(lib, "winmm.lib")
#pragma comment(lib, "advapi32.lib")

#define AUDIO_SLOT_COUNT 4
#define AUDIO_STALL_WAITS 10
#define AUDIO_DRV_QUERYFUNCTIONINSTANCEID (0x0800u + 17u)
#define AUDIO_DRV_QUERYFUNCTIONINSTANCEIDSIZE (0x0800u + 18u)

typedef struct {
    WAVEHDR header;
    char *data;
    int prepared;
    int in_flight;
} audio_slot;

struct platform_windows_audio_stream {
    platform_windows_wave wave;
    CRITICAL_SECTION lock;
    HWAVEOUT handle;
    HANDLE done_event;
    HANDLE stop_event;
    int32_t buffer_bytes;
    int32_t next_slot;
    int interrupted;
    int closed;
    audio_slot slots[AUDIO_SLOT_COUNT];
};

struct platform_windows_audio_watch {
    CRITICAL_SECTION lock;
    HKEY key;
    HANDLE change_event;
    HANDLE stop_event;
    int cancelled;
};

static uint32_t system_open(void **handle, const void *format, void *done_event) {
    return waveOutOpen((HWAVEOUT *)handle, WAVE_MAPPER, (const WAVEFORMATEX *)format, (DWORD_PTR)done_event, 0, CALLBACK_EVENT);
}
static uint32_t system_prepare(void *handle, void *header) { return waveOutPrepareHeader((HWAVEOUT)handle, (WAVEHDR *)header, sizeof(WAVEHDR)); }
static uint32_t system_write(void *handle, void *header) { return waveOutWrite((HWAVEOUT)handle, (WAVEHDR *)header, sizeof(WAVEHDR)); }
static uint32_t system_reset(void *handle) { return waveOutReset((HWAVEOUT)handle); }
static uint32_t system_unprepare(void *handle, void *header) { return waveOutUnprepareHeader((HWAVEOUT)handle, (WAVEHDR *)header, sizeof(WAVEHDR)); }
static uint32_t system_close(void *handle) { return waveOutClose((HWAVEOUT)handle); }

static int32_t wait_for_free_slot(platform_windows_audio_stream *stream) {
    HANDLE handles[2];
    handles[0] = stream->stop_event;
    handles[1] = stream->done_event;
    for (int32_t stalls = 0; stalls < AUDIO_STALL_WAITS;) {
        if (WaitForSingleObject(stream->stop_event, 0) == WAIT_OBJECT_0) {
            return -1;
        }
        for (int32_t offset = 0; offset < AUDIO_SLOT_COUNT; offset++) {
            int32_t idx = (stream->next_slot + offset) % AUDIO_SLOT_COUNT;
            if (!stream->slots[idx].in_flight) {
                return idx;
            }
            if ((stream->slots[idx].header.dwFlags & WHDR_DONE) != 0) {
                stream->slots[idx].in_flight = 0;
                return idx;
            }
        }
        DWORD waited = WaitForMultipleObjects(2, handles, FALSE, 500);
        if (waited == WAIT_OBJECT_0) {
            return -1;
        }
        if (waited != WAIT_OBJECT_0 + 1 && waited != WAIT_TIMEOUT) {
            return -1;
        }
        stalls += waited == WAIT_TIMEOUT;
    }
    return -1;
}

static int device_is_gone(MMRESULT result) {
    return result == MMSYSERR_NODRIVER || result == MMSYSERR_BADDEVICEID || result == MMSYSERR_INVALHANDLE;
}

platform_windows_audio_stream *platform_windows_audio_open(int32_t sample_rate, int32_t channels, int32_t buffer_frames) {
    platform_windows_wave wave = { system_open, system_prepare, system_write, system_reset, system_unprepare, system_close };
    return platform_windows_audio_open_driver(wave, sample_rate, channels, buffer_frames);
}

platform_windows_audio_stream *platform_windows_audio_open_driver(platform_windows_wave wave, int32_t sample_rate, int32_t channels, int32_t buffer_frames) {
    if (sample_rate <= 0 || channels < 1 || channels > 2 || buffer_frames <= 0) {
        return NULL;
    }
    int64_t bytes_per_frame = (int64_t)channels * 2;
    int64_t total_bytes = (int64_t)buffer_frames * bytes_per_frame;
    if (total_bytes <= 0 || total_bytes > 16 * 1024 * 1024) {
        return NULL;
    }

    platform_windows_audio_stream *stream = (platform_windows_audio_stream *)calloc(1, sizeof(platform_windows_audio_stream));
    if (!stream) {
        return NULL;
    }
    stream->wave = wave;
    InitializeCriticalSection(&stream->lock);
    stream->buffer_bytes = (int32_t)total_bytes;

    stream->done_event = CreateEventW(NULL, FALSE, FALSE, NULL);
    stream->stop_event = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!stream->done_event || !stream->stop_event) {
        platform_windows_audio_close(stream);
        return NULL;
    }

    WAVEFORMATEX format;
    memset(&format, 0, sizeof(format));
    format.wFormatTag = WAVE_FORMAT_PCM;
    format.nChannels = (WORD)channels;
    format.nSamplesPerSec = (DWORD)sample_rate;
    format.wBitsPerSample = 16;
    format.nBlockAlign = (WORD)bytes_per_frame;
    format.nAvgBytesPerSec = (DWORD)((int64_t)sample_rate * bytes_per_frame);
    format.cbSize = 0;

    MMRESULT status = stream->wave.open((void **)&stream->handle, &format, stream->done_event);
    if (status != MMSYSERR_NOERROR || !stream->handle) {
        stream->handle = NULL;
        platform_windows_audio_close(stream);
        return NULL;
    }
    ResetEvent(stream->done_event);

    for (int32_t i = 0; i < AUDIO_SLOT_COUNT; i++) {
        char *buffer = (char *)calloc(1, (size_t)stream->buffer_bytes);
        if (!buffer) {
            platform_windows_audio_close(stream);
            return NULL;
        }
        stream->slots[i].data = buffer;
        stream->slots[i].header.lpData = buffer;
        stream->slots[i].header.dwBufferLength = (DWORD)stream->buffer_bytes;
        MMRESULT prep = stream->wave.prepare(stream->handle, &stream->slots[i].header);
        if (prep != MMSYSERR_NOERROR) {
            free(buffer);
            stream->slots[i].data = NULL;
            stream->slots[i].header.lpData = NULL;
            platform_windows_audio_close(stream);
            return NULL;
        }
        stream->slots[i].prepared = 1;
    }
    return stream;
}

int32_t platform_windows_audio_prepare(platform_windows_audio_stream *stream) {
    if (!stream) {
        return 0;
    }
    EnterCriticalSection(&stream->lock);
    if (stream->closed || !stream->handle) {
        LeaveCriticalSection(&stream->lock);
        return 0;
    }
    stream->interrupted = 0;
    ResetEvent(stream->stop_event);
    ResetEvent(stream->done_event);
    for (int32_t i = 0; i < AUDIO_SLOT_COUNT; i++) {
        if (stream->slots[i].in_flight && (stream->slots[i].header.dwFlags & WHDR_DONE) != 0) {
            stream->slots[i].in_flight = 0;
        }
    }
    LeaveCriticalSection(&stream->lock);
    return 1;
}

int32_t platform_windows_audio_write(platform_windows_audio_stream *stream, const uint8_t *bytes, int32_t count) {
    if (!stream || !bytes || count < 0) {
        return 0;
    }
    EnterCriticalSection(&stream->lock);
    int blocked = stream->interrupted || stream->closed || !stream->handle;
    LeaveCriticalSection(&stream->lock);
    if (blocked) {
        return 0;
    }

    int32_t slot_index = wait_for_free_slot(stream);
    if (slot_index < 0) {
        return 0;
    }

    audio_slot *slot = &stream->slots[slot_index];
    int32_t copy_count = count < stream->buffer_bytes ? count : stream->buffer_bytes;
    if (copy_count > 0) {
        memcpy(slot->data, bytes, (size_t)copy_count);
    }
    if (copy_count < stream->buffer_bytes) {
        memset(slot->data + copy_count, 0, (size_t)(stream->buffer_bytes - copy_count));
    }
    slot->header.dwBufferLength = (DWORD)copy_count;

    EnterCriticalSection(&stream->lock);
    if (stream->interrupted || stream->closed || !stream->handle) {
        LeaveCriticalSection(&stream->lock);
        return 0;
    }
    MMRESULT status = stream->wave.write(stream->handle, &slot->header);
    if (status == MMSYSERR_NOERROR) {
        slot->in_flight = 1;
        stream->next_slot = (slot_index + 1) % AUDIO_SLOT_COUNT;
    }
    LeaveCriticalSection(&stream->lock);
    return status == MMSYSERR_NOERROR ? 1 : 0;
}

void platform_windows_audio_interrupt(platform_windows_audio_stream *stream) {
    if (!stream) {
        return;
    }
    EnterCriticalSection(&stream->lock);
    stream->interrupted = 1;
    if (stream->stop_event) {
        SetEvent(stream->stop_event);
    }
    if (stream->handle) {
        stream->wave.reset(stream->handle);
    }
    LeaveCriticalSection(&stream->lock);
}

void platform_windows_audio_close(platform_windows_audio_stream *stream) {
    if (!stream) {
        return;
    }
    EnterCriticalSection(&stream->lock);
    stream->interrupted = 1;
    stream->closed = 1;
    if (stream->stop_event) {
        SetEvent(stream->stop_event);
    }
    HWAVEOUT handle = stream->handle;
    stream->handle = NULL;
    LeaveCriticalSection(&stream->lock);

    int all_released = 1;
    if (handle) {
        stream->wave.reset(handle);
        for (int32_t i = 0; i < AUDIO_SLOT_COUNT; i++) {
            audio_slot *slot = &stream->slots[i];
            if (slot->prepared) {
                for (int attempt = 0; attempt < 100; attempt++) {
                    if ((slot->header.dwFlags & WHDR_INQUEUE) == 0) {
                        MMRESULT unprep = stream->wave.unprepare(handle, &slot->header);
                        if (unprep == MMSYSERR_NOERROR || device_is_gone(unprep)) {
                            slot->prepared = 0;
                            break;
                        }
                        if (unprep != WAVERR_STILLPLAYING) {
                            break;
                        }
                    }
                    if (stream->done_event) {
                        WaitForSingleObject(stream->done_event, 10);
                    } else {
                        Sleep(10);
                    }
                }
                if (!slot->prepared) {
                    free(slot->data);
                    slot->data = NULL;
                    slot->header.lpData = NULL;
                } else {
                    all_released = 0;
                }
            } else if (slot->data) {
                free(slot->data);
                slot->data = NULL;
                slot->header.lpData = NULL;
            }
        }
        if (all_released) {
            MMRESULT closed = WAVERR_STILLPLAYING;
            for (int attempt = 0; attempt < 20; attempt++) {
                closed = stream->wave.close(handle);
                if (closed != WAVERR_STILLPLAYING) {
                    break;
                }
                if (stream->done_event) {
                    WaitForSingleObject(stream->done_event, 10);
                } else {
                    Sleep(10);
                }
            }
            if (closed != MMSYSERR_NOERROR && !device_is_gone(closed)) {
                all_released = 0;
            }
        }
    } else {
        for (int32_t i = 0; i < AUDIO_SLOT_COUNT; i++) {
            if (stream->slots[i].data) {
                free(stream->slots[i].data);
                stream->slots[i].data = NULL;
                stream->slots[i].header.lpData = NULL;
            }
        }
    }

    if (all_released) {
        if (stream->done_event) {
            CloseHandle(stream->done_event);
            stream->done_event = NULL;
        }
        if (stream->stop_event) {
            CloseHandle(stream->stop_event);
            stream->stop_event = NULL;
        }
        DeleteCriticalSection(&stream->lock);
        free(stream);
    }
}

int32_t platform_windows_audio_default_id(uint16_t *units, int32_t capacity) {
    if (!units || capacity <= 0 || waveOutGetNumDevs() == 0) {
        return 0;
    }
    DWORD size_bytes = 0;
    MMRESULT size_status = waveOutMessage((HWAVEOUT)0, AUDIO_DRV_QUERYFUNCTIONINSTANCEIDSIZE, (DWORD_PTR)&size_bytes, 0);
    if (size_status == MMSYSERR_NOERROR && size_bytes >= 2 && size_bytes <= 4096) {
        wchar_t buffer[2049];
        memset(buffer, 0, sizeof(buffer));
        MMRESULT read_status = waveOutMessage((HWAVEOUT)0, AUDIO_DRV_QUERYFUNCTIONINSTANCEID, (DWORD_PTR)buffer, (DWORD_PTR)size_bytes);
        if (read_status == MMSYSERR_NOERROR) {
            int32_t max_units = (int32_t)(size_bytes / 2);
            if (max_units > 2048) {
                max_units = 2048;
            }
            int32_t count = 0;
            while (count < max_units && count < capacity && buffer[count] != 0) {
                units[count] = (uint16_t)buffer[count];
                count++;
            }
            if (count > 0) {
                return count;
            }
        }
    }

    WAVEOUTCAPSW caps;
    memset(&caps, 0, sizeof(caps));
    if (waveOutGetDevCapsW(0, &caps, sizeof(caps)) != MMSYSERR_NOERROR) {
        return 0;
    }
    int32_t count = 0;
    while (count < MAXPNAMELEN && count < capacity && caps.szPname[count] != 0) {
        units[count] = (uint16_t)caps.szPname[count];
        count++;
    }
    return count;
}

double platform_windows_audio_monotonic_time(void) {
    LARGE_INTEGER freq;
    LARGE_INTEGER counter;
    if (!QueryPerformanceFrequency(&freq) || freq.QuadPart <= 0) {
        return -1.0;
    }
    if (!QueryPerformanceCounter(&counter)) {
        return -1.0;
    }
    return (double)counter.QuadPart / (double)freq.QuadPart;
}

platform_windows_audio_watch *platform_windows_audio_watch_open(void) {
    HKEY key = NULL;
    LONG status = RegOpenKeyExW(
        HKEY_LOCAL_MACHINE,
        L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\MMDevices\\Audio\\Render",
        0,
        KEY_NOTIFY | KEY_WOW64_64KEY,
        &key
    );
    if (status != ERROR_SUCCESS || !key) {
        return NULL;
    }
    HANDLE change_event = CreateEventW(NULL, FALSE, FALSE, NULL);
    HANDLE stop_event = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!change_event || !stop_event) {
        if (change_event) CloseHandle(change_event);
        if (stop_event) CloseHandle(stop_event);
        RegCloseKey(key);
        return NULL;
    }
    platform_windows_audio_watch *watch = (platform_windows_audio_watch *)calloc(1, sizeof(platform_windows_audio_watch));
    if (!watch) {
        CloseHandle(change_event);
        CloseHandle(stop_event);
        RegCloseKey(key);
        return NULL;
    }
    InitializeCriticalSection(&watch->lock);
    watch->key = key;
    watch->change_event = change_event;
    watch->stop_event = stop_event;
    return watch;
}

int32_t platform_windows_audio_watch_wait(platform_windows_audio_watch *watch) {
    if (!watch) {
        return 0;
    }
    EnterCriticalSection(&watch->lock);
    int cancelled = watch->cancelled;
    LeaveCriticalSection(&watch->lock);
    if (cancelled) {
        return 0;
    }
    LONG status = RegNotifyChangeKeyValue(
        watch->key,
        TRUE,
        REG_NOTIFY_CHANGE_NAME | REG_NOTIFY_CHANGE_LAST_SET,
        watch->change_event,
        TRUE
    );
    if (status != ERROR_SUCCESS) {
        return 0;
    }
    HANDLE handles[2];
    handles[0] = watch->stop_event;
    handles[1] = watch->change_event;
    DWORD waited = WaitForMultipleObjects(2, handles, FALSE, INFINITE);
    EnterCriticalSection(&watch->lock);
    cancelled = watch->cancelled;
    LeaveCriticalSection(&watch->lock);
    if (cancelled || waited != WAIT_OBJECT_0 + 1) {
        return 0;
    }
    return 1;
}

void platform_windows_audio_watch_cancel(platform_windows_audio_watch *watch) {
    if (!watch) {
        return;
    }
    EnterCriticalSection(&watch->lock);
    watch->cancelled = 1;
    if (watch->stop_event) {
        SetEvent(watch->stop_event);
    }
    LeaveCriticalSection(&watch->lock);
}

void platform_windows_audio_watch_close(platform_windows_audio_watch *watch) {
    if (!watch) {
        return;
    }
    EnterCriticalSection(&watch->lock);
    watch->cancelled = 1;
    HANDLE stop = watch->stop_event;
    watch->stop_event = NULL;
    HANDLE change = watch->change_event;
    watch->change_event = NULL;
    HKEY key = watch->key;
    watch->key = NULL;
    LeaveCriticalSection(&watch->lock);
    if (stop) CloseHandle(stop);
    if (change) CloseHandle(change);
    if (key) RegCloseKey(key);
    DeleteCriticalSection(&watch->lock);
    free(watch);
}

#else

platform_windows_audio_stream *platform_windows_audio_open(int32_t sample_rate, int32_t channels, int32_t buffer_frames) {
    (void)sample_rate;
    (void)channels;
    (void)buffer_frames;
    return 0;
}

int32_t platform_windows_audio_prepare(platform_windows_audio_stream *stream) {
    (void)stream;
    return 0;
}

int32_t platform_windows_audio_write(platform_windows_audio_stream *stream, const uint8_t *bytes, int32_t count) {
    (void)stream;
    (void)bytes;
    (void)count;
    return 0;
}

void platform_windows_audio_interrupt(platform_windows_audio_stream *stream) {
    (void)stream;
}

void platform_windows_audio_close(platform_windows_audio_stream *stream) {
    (void)stream;
}

int32_t platform_windows_audio_default_id(uint16_t *units, int32_t capacity) {
    (void)units;
    (void)capacity;
    return 0;
}

double platform_windows_audio_monotonic_time(void) {
    return -1.0;
}

platform_windows_audio_watch *platform_windows_audio_watch_open(void) {
    return 0;
}

int32_t platform_windows_audio_watch_wait(platform_windows_audio_watch *watch) {
    (void)watch;
    return 0;
}

void platform_windows_audio_watch_cancel(platform_windows_audio_watch *watch) {
    (void)watch;
}

void platform_windows_audio_watch_close(platform_windows_audio_watch *watch) {
    (void)watch;
}

#endif
