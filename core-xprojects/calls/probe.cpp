#include <array>
#include <cstdlib>
#include <future>
#include <iostream>

#include "AudioDeviceHelper.h"
#include "GroupScenarios.h"
#include "StaticThreads.h"
#include "VideoCaptureInterfaceImpl.h"
#include "api/audio/create_audio_device_module.h"
#include "api/environment/environment_factory.h"
#include "api/video/i420_buffer.h"
#include "call_objects.h"
#include "modules/video_capture/video_capture_impl.h"
#include "rtc_base/thread.h"
#include "group/GroupInstanceCustomImpl.h"
#include "modules/audio_device/include/audio_device_default.h"
#include "v2/InstanceV2CompatImpl.h"
#include "v2/InstanceV2Impl.h"
#include "v2/InstanceV2ReferenceImpl.h"
#include "../../packages/TelegramCallsCore/Sources/CCallEngine/call_microphone.h"
#include "../../packages/TelegramCallsCore/Sources/CCallEngine/call_reference.h"
#ifdef _WIN32
#include "rtc_base/win/scoped_com_initializer.h"
#include "rtc_base/win32_socket_init.h"
#else
#include "modules/portal/pipewire_utils.h"
#include "pc/video_track_source_proxy.h"
#include "platform/tdesktop/VideoCapturerTrackSource.h"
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

static bool showsColours() {
    using webrtc::ColorSpace;
    const auto id = call_engine::makeID();
    const auto video = std::make_shared<call_engine::Video>(id);
    call_engine::registry<call_engine::Video>().add(id, video);
    const auto buffer = webrtc::I420Buffer::Create(5, 3, 8, 4, 4);
    for (int i = 0; i != 24; ++i) {
        buffer->MutableDataY()[i] = i % 2 == 0 ? 16 : 235;
        buffer->MutableDataU()[i % 8] = i % 2 == 0 ? 128 : 240;
        buffer->MutableDataV()[i % 8] = i % 2 == 0 ? 16 : 128;
    }
    const auto shows = [&](std::optional<ColorSpace::RangeID> range, std::array<std::array<uint8_t, 2>, 3> expected) {
        auto frame = webrtc::VideoFrame::Builder().set_video_frame_buffer(buffer).build();
        if (range) {
            frame.set_color_space(ColorSpace(ColorSpace::PrimaryID::kUnspecified, ColorSpace::TransferID::kUnspecified, ColorSpace::MatrixID::kUnspecified, *range));
        }
        video->OnFrame(frame);
        CallEngineFrameInfo info;
        bool isRight = call_engine_next_frame(id, &info) && info.width == 5 && info.height == 3 && info.strideY == 8 && info.strideU == 4;
        for (int plane = 0; plane != 3; ++plane) {
            std::array<uint8_t, 24> bytes = {};
            const size_t count = plane == 0 ? 24 : 8;
            isRight = isRight && call_engine_copy_plane(id, plane, bytes.data(), bytes.size()) == count;
            for (size_t i = 0; i != count; ++i) {
                isRight = isRight && bytes[i] == expected[plane][i % 2];
            }
        }
        return isRight;
    };
    const std::array<std::array<uint8_t, 2>, 3> stretched = {{{0, 255}, {128, 255}, {0, 128}}}, same = {{{16, 235}, {128, 240}, {16, 128}}};
    return shows({}, stretched) && shows(ColorSpace::RangeID::kInvalid, stretched) && shows(ColorSpace::RangeID::kLimited, stretched)
        && shows(ColorSpace::RangeID::kFull, same) && buffer->DataY()[0] == 16 && buffer->DataY()[23] == 235;
}

class Camera : public webrtc::videocapturemodule::VideoCaptureImpl, public webrtc::VideoSinkInterface<webrtc::VideoFrame> {
public:
    Camera() : VideoCaptureImpl(webrtc::Clock::GetRealTimeClock()) { RegisterCaptureDataCallback(this); }
    void OnFrame(const webrtc::VideoFrame &frame) override { picture = frame.video_frame_buffer()->ToI420(); }

    webrtc::scoped_refptr<webrtc::I420BufferInterface> picture;
};

static std::vector<uint8_t> photo(uint8_t width, uint8_t height, uint8_t across, uint8_t down, bool isColor) {
    std::vector<uint8_t> bytes = {0xFF, 0xD8, 0xFF, 0xDB, 0, 67, 0};
    bytes.insert(bytes.end(), 64, 8);
    const uint8_t parts = isColor ? 3 : 1;
    const auto add = [&](std::vector<uint8_t> more) { bytes.insert(bytes.end(), more.begin(), more.end()); };
    add({0xFF, 0xC0, 0, uint8_t(8 + 3 * parts), 8, 0, height, 0, width, parts});
    for (uint8_t part = 1; part <= parts; ++part) {
        add({part, uint8_t(part == 1 ? across * 16 + down : 0x11), 0});
    }
    add({0xFF, 0xC4, 0, 22, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 7, 8, 0xFF, 0xC4, 0, 20, 0x10, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0});
    add({0xFF, 0xDA, 0, uint8_t(6 + 2 * parts), parts});
    for (uint8_t part = 1; part <= parts; ++part) {
        add({part, 0});
    }
    add({0, 63, 0});
    uint32_t bits = 1;
    const auto write = [&](int value, int count) {
        while (count-- != 0) {
            bits = bits * 2 + (value >> count & 1);
            if (bits >= 256) {
                bytes.push_back(uint8_t(bits));
                if (bytes.back() == 0xFF) {
                    bytes.push_back(0);
                }
                bits = 1;
            }
        }
    };
    int last[3] = {128, 128, 128};
    const auto block = [&](int part, int value) {
        const int change = value - last[part];
        last[part] = value;
        const int size = change == 0 ? 0 : std::abs(change) < 128 ? 7 : 8;
        write(size == 0 ? 0 : size - 6, 2);
        write(change < 0 ? change + (1 << size) - 1 : change, size);
        write(0, 1);
    };
    for (int luma = 0; luma != 4; ++luma) {
        block(0, luma % 2 * 255);
        if (isColor && (luma + 1) % (across * down) == 0) {
            block(1, 255);
            block(2, 0);
        }
    }
    write(127, 7);
    add({0xFF, 0xD9});
    return bytes;
}

static bool readsPhotos() {
    const auto camera = webrtc::make_ref_counted<Camera>();
    camera->SetApplyRotation(true);
    const auto takes = [&](std::vector<uint8_t> bytes, uint8_t width, uint8_t height) {
        webrtc::VideoCaptureCapability kind;
        kind.width = width;
        kind.height = height;
        kind.videoType = webrtc::VideoType::kMJPEG;
        camera->picture = nullptr;
        return camera->IncomingFrame(bytes.data(), bytes.size(), kind) == 0 && camera->picture;
    };
    const auto shows = [&](bool isTurned, uint8_t u, uint8_t v) {
        const auto &picture = *camera->picture;
        bool isRight = true;
        for (int y = 0; y != picture.height(); ++y) {
            for (int x = 0; x != picture.width(); ++x) {
                const int chroma = y / 2 * picture.StrideU() + x / 2;
                isRight = isRight && picture.DataY()[y * picture.StrideY() + x] == ((isTurned ? y : x) < 8 ? 16 : 235) && picture.DataU()[chroma] == u && picture.DataV()[chroma] == v;
            }
        }
        return isRight;
    };
    for (const auto [across, down] : {std::pair<uint8_t, uint8_t>{2, 2}, {2, 1}, {1, 1}}) {
        if (!takes(photo(16, 16, across, down, true), 16, 16) || !shows(false, 240, 16) || !takes(photo(15, 13, across, down, true), 15, 13) || !shows(false, 240, 16)) {
            return false;
        }
    }
    if (!takes(photo(16, 16, 1, 1, false), 16, 16) || !shows(false, 128, 128)) {
        return false;
    }
    auto cut = photo(16, 16, 2, 1, true), damaged = cut;
    cut.resize(cut.size() - 8);
    damaged[75] = 9;
    if (takes(cut, 16, 16) || takes(damaged, 16, 16)) {
        return false;
    }
    camera->SetCaptureRotation(webrtc::kVideoRotation_90);
    return takes(photo(16, 16, 2, 1, true), 16, 16) && shows(true, 240, 16);
}

class Microphone : public webrtc::webrtc_impl::AudioDeviceModuleDefault<AudioDeviceModule> {
public:
    int32_t MicrophoneMuteIsAvailable(bool *available) override {
        *available = true;
        return 0;
    }
    int32_t SetMicrophoneMute(bool) override {
        isSwitched = true;
        return 0;
    }

    bool isSwitched = false;
};

template <typename Engine>
static bool leavesMicrophoneOn() {
    const auto microphone = webrtc::make_ref_counted<Microphone>();
    Engine engine({
        .threads = tgcalls::StaticThreads::getThreads(),
        .networkStateUpdated = [](tgcalls::GroupNetworkState) {},
        .createAudioDeviceModule = [&](webrtc::TaskQueueFactory *) { return webrtc::make_ref_counted<call_engine::SharedMicrophone>(microphone); },
    });
    engine.setIsMuted(false);
    engine.setIsMuted(true);
    std::promise<void> stopped;
    engine.stop([&] { stopped.set_value(); });
    stopped.get_future().wait();
    return !microphone->isSwitched;
}

class Headset : public webrtc::webrtc_impl::AudioDeviceModuleDefault<AudioDeviceModule> {
public:
    using AudioDeviceModuleDefault::SetPlayoutDevice;
    using AudioDeviceModuleDefault::SetRecordingDevice;
    int16_t RecordingDevices() override { return 2; }
    int16_t PlayoutDevices() override { return 2; }
    int32_t RecordingDeviceName(uint16_t index, char *, char *guid) override {
        guid[0] = static_cast<char>('0' + index);
        return 0;
    }
    int32_t PlayoutDeviceName(uint16_t index, char *, char *guid) override { return RecordingDeviceName(index, nullptr, guid); }
    int32_t SetRecordingDevice(uint16_t index) override {
        microphone = index;
        return 0;
    }
    int32_t SetPlayoutDevice(uint16_t index) override {
        speakers = index;
        return 0;
    }
    int32_t InitRecording() override {
        opened = isThere ? microphone : -1;
        return isThere ? 0 : -1;
    }
    int32_t StartRecording() override {
        isRecording = true;
        return 0;
    }
    int32_t StopRecording() override {
        isRecording = false;
        return 0;
    }
    bool Recording() const override { return isRecording; }
    bool RecordingIsInitialized() const override { return isRecording; }

    int microphone = -1, speakers = -1, opened = -1;
    bool isThere = true, isRecording = false;
};

static bool opensMicrophoneToRecord() {
    const auto headset = webrtc::make_ref_counted<Headset>();
    const auto shared = webrtc::make_ref_counted<call_engine::SharedMicrophone>(headset);
    tgcalls::SetAudioInputDeviceById(shared.get(), "0");
    if (shared->InitRecording() != 0 || headset->opened != -1) {
        return false;
    }
    headset->isThere = false;
    if (shared->StartRecording() == 0 || headset->isRecording) {
        return false;
    }
    headset->isThere = true;
    if (shared->StartRecording() != 0 || headset->opened != 0) {
        return false;
    }
    tgcalls::SetAudioInputDeviceById(shared.get(), "1");
    return headset->isRecording && headset->opened == 1;
}

static bool startsWithChosenDevices() {
    const auto headset = webrtc::make_ref_counted<Headset>();
    const auto engine = call_engine::makeReferenceEngine({
        .threads = tgcalls::StaticThreads::getThreads(),
        .networkStateUpdated = [](tgcalls::GroupNetworkState) {},
        .initialInputDeviceId = "1",
        .initialOutputDeviceId = "1",
        .createAudioDeviceModule = [&](webrtc::TaskQueueFactory *) { return headset; },
    });
    std::promise<void> stopped;
    engine->stop([&] { stopped.set_value(); });
    stopped.get_future().wait();
    return headset->microphone == 1 && headset->speakers == 1;
}

#ifndef _WIN32
static bool sendsSmallPicture(bool usesReferenceEngine) {
    const CallEngineID camera = call_engine_capturer("desktop_capturer_screen_-1");
    const auto interface = call_engine::registry<call_engine::Capturer>().find(camera)->interface;
    const auto sink = tgcalls::StaticThreads::getMediaThread()->BlockingCall([&] {
        const auto source = static_cast<tgcalls::VideoCaptureInterfaceImpl *>(interface.get())->object()->getSyncAssumingSameThread()->source();
        return static_cast<tgcalls::VideoCapturerTrackSource *>(static_cast<webrtc::VideoTrackSourceProxy *>(source.get())->internal())->sink();
    });
    const auto picture = webrtc::I420Buffer::Create(1280, 720);
    webrtc::I420Buffer::SetBlack(picture.get());
    group_scenarios::Room room({usesReferenceEngine, usesReferenceEngine}, false, {camera});
    if (!room.run(20, [&] { return room.members[0].isConnected && room.members[1].isConnected; })) {
        return false;
    }
    room.showVideo(0, 1);
    const CallEngineID video = call_engine_video(room.members[1].group, "0");
    CallEngineFrameInfo info = {};
    int tick = 0, frames = 0;
    room.run(20, [&] {
        if (tick++ % 3 == 0) {
            sink->OnFrame(webrtc::VideoFrame::Builder().set_video_frame_buffer(picture).set_timestamp_us(webrtc::TimeMicros()).build());
        }
        while (call_engine_next_frame(video, &info)) {
            frames++;
        }
        return frames >= 10;
    });
    call_engine_set_capturer(room.members[0].group, 0);
    call_engine_close(video);
    call_engine_close(camera);
    return frames >= 10 && info.width == 320 && info.height == 180;
}
#endif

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
    if (!showsColours()) {
        std::cerr << "the colours of a call are wrong" << std::endl;
        return 1;
    }
    if (!readsPhotos()) {
        std::cerr << "a camera that sends JPEG gives no picture or wrong colours" << std::endl;
        return 1;
    }
    if (!leavesMicrophoneOn<tgcalls::GroupInstanceCustomImpl>() || !leavesMicrophoneOn<tgcalls::GroupInstanceReferenceImpl>()) {
        std::cerr << "muting in a group call mutes the microphone of the whole computer" << std::endl;
        return 1;
    }
    if (!opensMicrophoneToRecord()) {
        std::cerr << "a call opens the microphone too early, or not the chosen one" << std::endl;
        return 1;
    }
    if (!startsWithChosenDevices()) {
        std::cerr << "a video chat starts without the chosen microphone or speakers" << std::endl;
        return 1;
    }
#ifndef _WIN32
    call_engine_decode_here();
    if (!sendsSmallPicture(false) || !sendsSmallPicture(true)) {
        std::cerr << "a camera in a video chat sends no small picture" << std::endl;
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
