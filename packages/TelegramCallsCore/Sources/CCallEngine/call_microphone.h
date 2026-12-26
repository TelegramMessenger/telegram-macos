#pragma once

#include "platform/PlatformInterface.h"

namespace call_engine {

class SharedMicrophone : public tgcalls::DefaultWrappedAudioDeviceModule {
public:
    using DefaultWrappedAudioDeviceModule::DefaultWrappedAudioDeviceModule;

    int32_t MicrophoneMuteIsAvailable(bool *available) override {
        *available = false;
        return 0;
    }
};

}
