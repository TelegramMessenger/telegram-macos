#include "PlatformWindowsAudioNative.h"

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <windows.h>
#include <objbase.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <audioclientactivationparams.h>
#include <stdlib.h>
#include <string.h>
#pragma comment(lib, "mmdevapi.lib")
#pragma comment(lib, "ole32.lib")

#define CALL_SOUND_RATE 48000
#define CALL_SOUND_CHANNELS 2
#define CALL_SOUND_ACTIVATION_MS 3000

static const GUID unknown_id = {0x00000000, 0x0000, 0x0000, {0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46}};
static const GUID agile_id = {0x94EA2B94, 0xE9CC, 0x49E0, {0xC0, 0xFF, 0xEE, 0x64, 0xCA, 0x8F, 0x5B, 0x90}};
static const GUID completion_id = {0x41D949AB, 0x9862, 0x444A, {0x80, 0xF6, 0xC2, 0x61, 0x33, 0x4D, 0xA5, 0xEB}};
static const GUID client_id = {0x1CB9AD4C, 0xDBFA, 0x4C32, {0xB1, 0x78, 0xC2, 0xF5, 0x68, 0xA7, 0x03, 0xB2}};
static const GUID capture_id = {0xC8ADBD64, 0xE71E, 0x48A0, {0xA4, 0xDE, 0x18, 0x5C, 0x39, 0x5C, 0xD3, 0x17}};

typedef struct {
    IActivateAudioInterfaceCompletionHandler handler;
    LONG references;
    HANDLE done;
    AUDIOCLIENT_ACTIVATION_PARAMS parameters;
} activation;

struct platform_windows_call_sound {
    int com_ready;
    HANDLE ready;
    IAudioClient *client;
    IAudioCaptureClient *capture;
};

static ULONG STDMETHODCALLTYPE activation_retain(IActivateAudioInterfaceCompletionHandler *handler) {
    return (ULONG)InterlockedIncrement(&((activation *)handler)->references);
}

static ULONG STDMETHODCALLTYPE activation_release(IActivateAudioInterfaceCompletionHandler *handler) {
    activation *request = (activation *)handler;
    LONG left = InterlockedDecrement(&request->references);
    if (left == 0) {
        CloseHandle(request->done);
        free(request);
    }
    return (ULONG)left;
}

static HRESULT STDMETHODCALLTYPE activation_query(IActivateAudioInterfaceCompletionHandler *handler, REFIID wanted, void **found) {
    if (!found) {
        return E_POINTER;
    }
    if (!IsEqualGUID(wanted, &unknown_id) && !IsEqualGUID(wanted, &agile_id) && !IsEqualGUID(wanted, &completion_id)) {
        *found = NULL;
        return E_NOINTERFACE;
    }
    activation_retain(handler);
    *found = handler;
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE activation_completed(IActivateAudioInterfaceCompletionHandler *handler, IActivateAudioInterfaceAsyncOperation *operation) {
    (void)operation;
    SetEvent(((activation *)handler)->done);
    return S_OK;
}

static IActivateAudioInterfaceCompletionHandlerVtbl activation_methods = {activation_query, activation_retain, activation_release, activation_completed};

static HRESULT activate_own_sound(IAudioClient **client) {
    activation *request = (activation *)calloc(1, sizeof(activation));
    if (!request) {
        return E_OUTOFMEMORY;
    }
    request->handler.lpVtbl = &activation_methods;
    request->references = 1;
    request->done = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!request->done) {
        free(request);
        return E_OUTOFMEMORY;
    }
    request->parameters.ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
    request->parameters.ProcessLoopbackParams.TargetProcessId = GetCurrentProcessId();
    request->parameters.ProcessLoopbackParams.ProcessLoopbackMode = PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE;
    PROPVARIANT parameters;
    memset(&parameters, 0, sizeof(parameters));
    parameters.vt = VT_BLOB;
    parameters.blob.cbSize = sizeof(request->parameters);
    parameters.blob.pBlobData = (BYTE *)&request->parameters;

    IActivateAudioInterfaceAsyncOperation *operation = NULL;
    HRESULT status = ActivateAudioInterfaceAsync(VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK, &client_id, &parameters, &request->handler, &operation);
    if (SUCCEEDED(status)) {
        if (WaitForSingleObject(request->done, CALL_SOUND_ACTIVATION_MS) == WAIT_OBJECT_0) {
            HRESULT activated = E_FAIL;
            IUnknown *activated_client = NULL;
            status = IActivateAudioInterfaceAsyncOperation_GetActivateResult(operation, &activated, &activated_client);
            if (SUCCEEDED(status)) {
                status = activated;
            }
            if (SUCCEEDED(status)) {
                status = activated_client ? IUnknown_QueryInterface(activated_client, &client_id, (void **)client) : E_NOINTERFACE;
            }
            if (activated_client) {
                IUnknown_Release(activated_client);
            }
        } else {
            status = HRESULT_FROM_WIN32(ERROR_TIMEOUT);
        }
    }
    if (operation) {
        IActivateAudioInterfaceAsyncOperation_Release(operation);
    }
    activation_release(&request->handler);
    return status;
}

static HRESULT start_capture(platform_windows_call_sound *sound) {
    WAVEFORMATEX format;
    memset(&format, 0, sizeof(format));
    format.wFormatTag = WAVE_FORMAT_IEEE_FLOAT;
    format.nChannels = CALL_SOUND_CHANNELS;
    format.nSamplesPerSec = CALL_SOUND_RATE;
    format.wBitsPerSample = 32;
    format.nBlockAlign = CALL_SOUND_CHANNELS * sizeof(float);
    format.nAvgBytesPerSec = format.nSamplesPerSec * format.nBlockAlign;
    DWORD flags = AUDCLNT_STREAMFLAGS_LOOPBACK | AUDCLNT_STREAMFLAGS_EVENTCALLBACK | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
    HRESULT status = IAudioClient_Initialize(sound->client, AUDCLNT_SHAREMODE_SHARED, flags, 0, 0, &format, NULL);
    if (SUCCEEDED(status)) {
        status = IAudioClient_SetEventHandle(sound->client, sound->ready);
    }
    if (SUCCEEDED(status)) {
        status = IAudioClient_GetService(sound->client, &capture_id, (void **)&sound->capture);
    }
    if (SUCCEEDED(status)) {
        status = IAudioClient_Start(sound->client);
    }
    return status;
}

platform_windows_call_sound *platform_windows_call_sound_open(int32_t *error) {
    *error = E_OUTOFMEMORY;
    platform_windows_call_sound *sound = (platform_windows_call_sound *)calloc(1, sizeof(platform_windows_call_sound));
    if (!sound) {
        return NULL;
    }
    sound->com_ready = SUCCEEDED(CoInitializeEx(NULL, COINIT_MULTITHREADED));
    sound->ready = CreateEventW(NULL, FALSE, FALSE, NULL);
    HRESULT status = sound->ready ? S_OK : E_OUTOFMEMORY;
    if (SUCCEEDED(status)) {
        status = activate_own_sound(&sound->client);
    }
    if (SUCCEEDED(status)) {
        status = start_capture(sound);
    }
    if (FAILED(status)) {
        platform_windows_call_sound_close(sound);
        *error = (int32_t)status;
        return NULL;
    }
    *error = 0;
    return sound;
}

int32_t platform_windows_call_sound_read(platform_windows_call_sound *sound, float *samples, int32_t capacity, int32_t wait_ms) {
    if (!sound || !samples || capacity < CALL_SOUND_CHANNELS || wait_ms < 0) {
        return -1;
    }
    WaitForSingleObject(sound->ready, (DWORD)wait_ms);
    uint32_t room = (uint32_t)(capacity / CALL_SOUND_CHANNELS);
    uint32_t frames = 0;
    for (;;) {
        BYTE *data = NULL;
        UINT32 count = 0;
        DWORD flags = 0;
        HRESULT status = IAudioCaptureClient_GetBuffer(sound->capture, &data, &count, &flags, NULL, NULL);
        if (status == AUDCLNT_S_BUFFER_EMPTY) {
            return (int32_t)frames;
        }
        if (FAILED(status)) {
            return frames ? (int32_t)frames : -1;
        }
        if (count > room - frames) {
            IAudioCaptureClient_ReleaseBuffer(sound->capture, 0);
            return frames ? (int32_t)frames : -1;
        }
        float *target = samples + (size_t)frames * CALL_SOUND_CHANNELS;
        size_t bytes = (size_t)count * CALL_SOUND_CHANNELS * sizeof(float);
        if (data && !(flags & AUDCLNT_BUFFERFLAGS_SILENT)) {
            memcpy(target, data, bytes);
        } else {
            memset(target, 0, bytes);
        }
        frames += count;
        if (FAILED(IAudioCaptureClient_ReleaseBuffer(sound->capture, count))) {
            return (int32_t)frames;
        }
    }
}

void platform_windows_call_sound_close(platform_windows_call_sound *sound) {
    if (!sound) {
        return;
    }
    if (sound->client) {
        IAudioClient_Stop(sound->client);
    }
    if (sound->capture) {
        IAudioCaptureClient_Release(sound->capture);
    }
    if (sound->client) {
        IAudioClient_Release(sound->client);
    }
    if (sound->ready) {
        CloseHandle(sound->ready);
    }
    if (sound->com_ready) {
        CoUninitialize();
    }
    free(sound);
}

#endif
