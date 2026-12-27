#pragma once

#include "group/GroupInstanceReferenceImpl.h"

namespace call_engine {

inline std::unique_ptr<tgcalls::GroupInstanceInterface> makeReferenceEngine(tgcalls::GroupInstanceDescriptor &&descriptor) {
#ifndef WEBRTC_MAC
    const bool isScreen = descriptor.videoContentType == tgcalls::VideoContentType::Screencast;
    const auto input = descriptor.initialInputDeviceId, output = descriptor.initialOutputDeviceId;
#endif
    auto engine = std::make_unique<tgcalls::GroupInstanceReferenceImpl>(std::move(descriptor));
#ifndef WEBRTC_MAC
    if (!isScreen) {
        engine->setAudioInputDevice(input);
        engine->setAudioOutputDevice(output);
    }
#endif
    return engine;
}

}
