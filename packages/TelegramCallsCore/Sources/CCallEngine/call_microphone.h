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

    int32_t InitRecording() override { return 0; }

    int32_t StartRecording() override {
        if (Recording()) {
            return 0;
        }
        const auto opened = DefaultWrappedAudioDeviceModule::InitRecording();
        return opened == 0 ? DefaultWrappedAudioDeviceModule::StartRecording() : opened;
    }
};

}
