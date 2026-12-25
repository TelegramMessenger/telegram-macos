#include <cstdlib>
#include <future>
#include <iostream>

#include "StaticThreads.h"
#include "api/audio/create_audio_device_module.h"
#include "api/environment/environment_factory.h"
#include "rtc_base/thread.h"
#include "v2/InstanceV2CompatImpl.h"
#include "v2/InstanceV2Impl.h"
#include "v2/InstanceV2ReferenceImpl.h"
#ifdef _WIN32
#include "rtc_base/win/scoped_com_initializer.h"
#include "rtc_base/win32_socket_init.h"
#else
#include "modules/portal/pipewire_utils.h"
#endif

using webrtc::AudioDeviceModule;

static webrtc::scoped_refptr<AudioDeviceModule> sound(AudioDeviceModule::AudioLayer layer) {
    return webrtc::CreateAudioDeviceModule(webrtc::CreateEnvironment(), layer);
}

static bool createAndDestroy(const std::string &version) {
    tgcalls::Descriptor descriptor = {
        .version = version,
        .encryptionKey = tgcalls::EncryptionKey(std::make_shared<std::array<uint8_t, tgcalls::EncryptionKey::kSize>>(), true),
        .stateUpdated = [](tgcalls::State) {},
        .signalBarsUpdated = [](int) {},
        .audioLevelUpdated = [](float) {},
        .remoteBatteryLevelIsLowUpdated = [](bool) {},
        .remoteMediaStateUpdated = [](tgcalls::AudioState, tgcalls::VideoState) {},
        .remotePrefferedAspectRatioUpdated = [](float) {},
        .signalingDataEmitted = [](const std::vector<uint8_t> &) {},
        .createAudioDeviceModule = [](webrtc::TaskQueueFactory *) { return sound(AudioDeviceModule::kDummyAudio); },
    };
    auto instance = tgcalls::Meta::Create(version, std::move(descriptor));
    if (!instance) {
        return false;
    }
    std::promise<void> stopped;
    instance->stop([&](tgcalls::FinalState) { stopped.set_value(); });
    stopped.get_future().wait();
    instance.reset();
    tgcalls::StaticThreads::getMediaThread()->BlockingCall([] {});
    tgcalls::StaticThreads::getNetworkThread()->BlockingCall([] {});
    return true;
}

int main() {
#ifdef _WIN32
    const webrtc::ScopedCOMInitializer com(webrtc::ScopedCOMInitializer::kMTA);
    const webrtc::WinsockInitializer sockets;
    if (!sound(AudioDeviceModule::kWindowsCoreAudio)) {
        std::cerr << "WASAPI is missing" << std::endl;
        return 1;
    }
#else
    if (!sound(AudioDeviceModule::kLinuxPulseAudio) || !sound(AudioDeviceModule::kLinuxAlsaAudio) || !webrtc::InitializePipeWire()) {
        std::cerr << "PulseAudio, ALSA or PipeWire is missing" << std::endl;
        return 1;
    }
#endif
    tgcalls::Register<tgcalls::InstanceV2Impl>();
    tgcalls::Register<tgcalls::InstanceV2ReferenceImpl>();
    tgcalls::Register<tgcalls::InstanceV2CompatImpl>();
    for (const auto &version : tgcalls::Meta::Versions()) {
        if (!createAndDestroy(version)) {
            return 1;
        }
        std::cout << "tgcalls " << version << " was created and destroyed" << std::endl;
    }
    std::_Exit(0);
}
