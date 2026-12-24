#include "parts.h"

#include <algorithm>
#include <limits>

namespace call_parts {

namespace {

constexpr size_t kLargestFilm = 32 * 1024 * 1024;
constexpr size_t kLargestFrame = 8 * 1024 * 1024;
constexpr size_t kMostFrames = 512;
constexpr int kLargestSide = 4096;
constexpr int64_t kLongest = 60 * 1000 * 1000;

struct Frame {
    int64_t time;
    bool isKey;
    std::vector<uint8_t> bytes;
};

struct Codec {
    AVCodecID id;
    uint8_t number;
    const char *filter;
};

constexpr Codec kCodecs[] = {
    {AV_CODEC_ID_H264, 1, "h264_mp4toannexb"},
    {AV_CODEC_ID_HEVC, 2, "hevc_mp4toannexb"},
    {AV_CODEC_ID_VP8, 3, nullptr},
    {AV_CODEC_ID_VP9, 4, nullptr},
    {AV_CODEC_ID_AV1, 5, nullptr},
};

Owned<AVBSFContext> makeFilter(const char *name, const AVStream &stream) {
    const auto *known = av_bsf_get_by_name(name);
    AVBSFContext *made = nullptr;
    if (!known || av_bsf_alloc(known, &made) < 0) {
        return nullptr;
    }
    Owned<AVBSFContext> filter(made);
    made->time_base_in = stream.time_base;
    return avcodec_parameters_copy(made->par_in, stream.codecpar) < 0 || av_bsf_init(made) < 0 ? nullptr : std::move(filter);
}

std::vector<uint8_t> withLongStartCodes(const uint8_t *bytes, size_t count) {
    std::vector<uint8_t> result;
    result.reserve(count + 64);
    for (size_t index = 0; index < count; index++) {
        if (count - index >= 3 && bytes[index] == 0 && bytes[index + 1] == 0 && bytes[index + 2] == 1) {
            while (!result.empty() && result.back() == 0) {
                result.pop_back();
            }
            result.insert(result.end(), {0, 0, 0, 1});
            index += 2;
        } else {
            result.push_back(bytes[index]);
        }
    }
    return result;
}

}

std::vector<uint8_t> readFilm(const char *container, const uint8_t *bytes, size_t count) {
    if (count > kLargestFilm) {
        return {};
    }
    const Input input(container, bytes, count);
    const auto *stream = input ? input.first(AVMEDIA_TYPE_VIDEO) : nullptr;
    if (input && (!stream || stream->codecpar->width <= 0)) {
        stream = input.analyze() ? input.first(AVMEDIA_TYPE_VIDEO) : nullptr;
    }
    if (!stream) {
        return {};
    }
    const auto &parameters = *stream->codecpar;
    const auto *codec = std::find_if(std::begin(kCodecs), std::end(kCodecs), [&](const Codec &codec) { return codec.id == parameters.codec_id; });
    if (codec == std::end(kCodecs) || parameters.width <= 0 || parameters.height <= 0 || parameters.width > kLargestSide || parameters.height > kLargestSide) {
        return {};
    }
    const auto filter = codec->filter ? makeFilter(codec->filter, *stream) : nullptr;
    const Owned<AVPacket> packet(av_packet_alloc());
    if (!packet || (codec->filter && !filter)) {
        return {};
    }
    std::vector<Frame> frames;
    size_t total = 0;
    const auto take = [&](const AVPacket &packet) {
        const int64_t stamp = packet.pts != AV_NOPTS_VALUE ? packet.pts : packet.dts;
        const int64_t time = stamp == AV_NOPTS_VALUE ? AV_NOPTS_VALUE : av_rescale_q(stamp, stream->time_base, {1, 1000000});
        if (packet.size <= 0 || static_cast<size_t>(packet.size) > kLargestFrame || time == AV_NOPTS_VALUE) {
            return;
        }
        total += static_cast<size_t>(packet.size);
        const auto size = static_cast<size_t>(packet.size);
        frames.push_back({time, (packet.flags & AV_PKT_FLAG_KEY) != 0, filter ? withLongStartCodes(packet.data, size) : std::vector<uint8_t>(packet.data, packet.data + size)});
    };
    while (frames.size() < kMostFrames && total < kLargestFilm && av_read_frame(input.get(), packet.get()) >= 0) {
        if (packet->stream_index != stream->index) {
            av_packet_unref(packet.get());
        } else if (!filter) {
            take(*packet);
            av_packet_unref(packet.get());
        } else if (av_bsf_send_packet(filter.get(), packet.get()) < 0) {
            av_packet_unref(packet.get());
        } else {
            while (av_bsf_receive_packet(filter.get(), packet.get()) >= 0) {
                take(*packet);
                av_packet_unref(packet.get());
            }
        }
    }
    if (frames.empty()) {
        return {};
    }
    const int64_t start = std::min_element(frames.begin(), frames.end(), [](const Frame &left, const Frame &right) { return left.time < right.time; })->time;
    std::erase_if(frames, [&](const Frame &frame) {
        int64_t time = 0;
        return __builtin_sub_overflow(frame.time, start, &time) || time > kLongest;
    });
    Answer answer;
    answer.number(codec->number, 1);
    answer.number(static_cast<uint64_t>(parameters.width), 2);
    answer.number(static_cast<uint64_t>(parameters.height), 2);
    answer.number(frames.size(), 4);
    for (const auto &frame : frames) {
        answer.number(static_cast<uint64_t>(frame.time - start), 4);
        answer.number(frame.isKey ? 1 : 0, 1);
        answer.data(frame.bytes.data(), frame.bytes.size());
    }
    return answer.size() > kLargestFilmAnswer ? std::vector<uint8_t>() : answer.take();
}

}
