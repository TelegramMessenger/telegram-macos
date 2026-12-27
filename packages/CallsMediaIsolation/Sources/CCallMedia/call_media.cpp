#include "call_media.h"

#include "../../audio/AudioSession.hpp"
#include "../../channel/Messages.hpp"
#include "../../remote/PictureSession.hpp"
#include "CallsMediaChannel.hpp"
#include "libyuv/planar_functions.h"

#include <map>
#include <mutex>
#ifdef __linux__
#include <pthread.h>
#endif

namespace call_media {

using namespace calls::channel;

class Decoder {
public:
    virtual ~Decoder() = default;
    virtual bool ask(const uint8_t *bytes, size_t count) = 0;

    std::vector<uint8_t> answer;
};

class Audio final : public Decoder {
public:
    Audio(const Opening &opening, const uint8_t *weights, size_t count) : _session(int(opening.channels), opening.generatesPlc != 0, calls::audio::sharedDnnWeights(weights, count)) {}

    bool ask(const uint8_t *bytes, size_t count) override {
        SoundRequest request;
        if (count == 0) {
            write(answer, SoundAnswer(), 0);
            return true;
        }
        if (!read(bytes, count, request) || count > calls::audio::maximumPacketBytes || !calls::audio::validRequest(request.operation, request.requested)) {
            return false;
        }
        const auto result = _session.perform(calls::audio::Operation(request.operation), count ? bytes : nullptr, count, size_t(request.requested));
        const size_t samples = result.count > 0 && result.count <= int(calls::audio::maximumSamples) ? size_t(result.count) : 0;
        memcpy(write(answer, SoundAnswer{request.sequence, result.count, result.duration, result.redundantDuration, int32_t(result.speech), result.fec}, samples * sizeof(int16_t)), result.pcm.data(), samples * sizeof(int16_t));
        return true;
    }

private:
    calls::audio::DecoderSession _session;
};

class Video final : public Decoder {
public:
    bool ask(const uint8_t *bytes, size_t count) override {
        PictureRequest request;
        if (!read(bytes, count, request)) {
            return false;
        }
        PictureAnswer head;
        head.status = _session.decode({.codec = request.codec, .cores = request.cores, .bytes = bytes, .size = count, .width = request.width, .height = request.height, .timestamp = request.timestamp, .isKey = request.isKey != 0});
        const auto frame = _session.frame();
        if (!frame) {
            write(answer, head, 0);
            return true;
        }
        const auto &planes = _session.planes();
        const int width = planes.width(), height = planes.height(), chromaWidth = planes.ChromaWidth(), chromaHeight = planes.ChromaHeight();
        head.qp = _session.qp();
        head.width = uint32_t(width);
        head.height = uint32_t(height);
        head.timestamp = frame->rtp_timestamp();
        head.hasPicture = 1;
        const auto &color = frame->color_space();
        head.isFullRange = color && color->range() == webrtc::ColorSpace::RangeID::kFull;
        const size_t luma = size_t(width) * height, chroma = size_t(chromaWidth) * chromaHeight;
        const auto y = write(answer, head, luma + 2 * chroma);
        libyuv::I420Copy(planes.DataY(), planes.StrideY(), planes.DataU(), planes.StrideU(), planes.DataV(), planes.StrideV(), y, width, y + luma, chromaWidth, y + luma + chroma, chromaWidth, width, height);
        _session.clear();
        return true;
    }

private:
    calls::video::PictureSession _session;
};

class Decoders {
public:
    static Decoders &shared() {
        static auto *value = new Decoders();
        return *value;
    }

    CallMediaID add(std::shared_ptr<Decoder> decoder) {
        std::lock_guard<std::mutex> lock(_mutex);
        _decoders[++_last] = std::move(decoder);
        return _last;
    }

    std::shared_ptr<Decoder> find(CallMediaID id) {
        std::lock_guard<std::mutex> lock(_mutex);
        const auto found = _decoders.find(id);
        return found == _decoders.end() ? nullptr : found->second;
    }

    std::shared_ptr<Decoder> remove(CallMediaID id) {
        std::lock_guard<std::mutex> lock(_mutex);
        const auto found = _decoders.find(id);
        if (found == _decoders.end()) {
            return nullptr;
        }
        auto decoder = std::move(found->second);
        _decoders.erase(found);
        return decoder;
    }

private:
    std::mutex _mutex;
    std::map<CallMediaID, std::shared_ptr<Decoder>> _decoders;
    CallMediaID _last = 0;
};

std::shared_ptr<Decoder> makeDecoder(uint16_t kind, const uint8_t *bytes, size_t count) {
    Opening opening;
    if (!read(bytes, count, opening) || opening.version != messagesVersion) {
        return nullptr;
    }
    if (kind == uint16_t(calls::MediaKind::audio) && (opening.channels == 1 || opening.channels == 2) && count <= calls::audio::maximumDnnWeightsBytes) {
        return std::make_shared<Audio>(opening, bytes, count);
    }
    return kind == uint16_t(calls::MediaKind::video) && count == 0 ? std::make_shared<Video>() : nullptr;
}

}

using namespace call_media;

extern "C" {

void call_media_prepare(void) {
#ifdef __GLIBC__
    pthread_attr_t attributes;
    pthread_getattr_default_np(&attributes);
    pthread_attr_setstacksize(&attributes, 1 << 20);
    pthread_setattr_default_np(&attributes);
    pthread_attr_destroy(&attributes);
#endif
}

CallMediaID call_media_open(uint16_t kind, const uint8_t *bytes, size_t count) {
    auto decoder = makeDecoder(kind, bytes, count);
    return decoder ? Decoders::shared().add(std::move(decoder)) : 0;
}

size_t call_media_ask(CallMediaID decoder, const uint8_t *bytes, size_t count) {
    const auto found = Decoders::shared().find(decoder);
    return found && found->ask(bytes, count) ? found->answer.size() : 0;
}

size_t call_media_copy_answer(CallMediaID decoder, uint8_t *bytes, size_t capacity) {
    const auto found = Decoders::shared().find(decoder);
    if (!found || found->answer.size() > capacity) {
        return 0;
    }
    memcpy(bytes, found->answer.data(), found->answer.size());
    return found->answer.size();
}

void call_media_close(CallMediaID decoder) { Decoders::shared().remove(decoder); }

}
