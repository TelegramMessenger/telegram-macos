#ifdef _WIN32
#define COBJMACROS
#include <windows.h>
#include <mmdeviceapi.h>
#include "PlatformWindowsAudioNative.h"

int32_t platform_windows_call_device_id(int32_t capture, uint16_t *output, int32_t capacity) {
    static const CLSID enumeratorClass = {0xbcde0395, 0xe52f, 0x467c, {0x8e, 0x3d, 0xc4, 0x57, 0x92, 0x91, 0x69, 0x2e}};
    static const IID enumeratorInterface = {0xa95664d2, 0x9614, 0x4f35, {0xa7, 0x46, 0xde, 0x8d, 0xb6, 0x36, 0x17, 0xe6}};
    if (!output || capacity < 1) return -1;
    HRESULT init = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(init) && init != RPC_E_CHANGED_MODE) return -1;
    IMMDeviceEnumerator *enumerator = NULL;
    IMMDevice *device = NULL;
    LPWSTR id = NULL;
    int32_t count = -1;
    HRESULT status = CoCreateInstance(&enumeratorClass, NULL, CLSCTX_INPROC_SERVER, &enumeratorInterface, (void **)&enumerator);
    if (SUCCEEDED(status) && enumerator) {
        status = IMMDeviceEnumerator_GetDefaultAudioEndpoint(enumerator, capture ? eCapture : eRender, eCommunications, &device);
        if (status == HRESULT_FROM_WIN32(ERROR_NOT_FOUND)) {
            count = 0;
        } else if (SUCCEEDED(status) && device && SUCCEEDED(IMMDevice_GetId(device, &id))) {
            count = 0;
            if (id) {
                while (count < capacity && id[count]) count++;
                if (count == capacity) count = 0;
                for (int32_t i = 0; i < count; ++i) output[i] = id[i];
            }
        }
    }
    if (id) CoTaskMemFree(id);
    if (device) IMMDevice_Release(device);
    if (enumerator) IMMDeviceEnumerator_Release(enumerator);
    if (SUCCEEDED(init)) CoUninitialize();
    return count;
}
#endif
