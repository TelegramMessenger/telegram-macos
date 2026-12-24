#include "call_broadcast.h"

#include "macos/Sources/BroadcastMedia/BroadcastMediaIO.h"
#include "rtc_base/base64.h"

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
}

#include <algorithm>
#include <bitset>
#include <cmath>
#include <optional>
#include <sstream>

namespace call_engine {

namespace {

constexpr size_t kLargestSound = 4 * 1024 * 1024;
constexpr size_t kBlock = 480;
constexpr size_t kLongest = 48000;
constexpr size_t kMostUpdates = 4096;
constexpr size_t kMostVoices = 256;
constexpr size_t kLongestEndpoint = 255;
constexpr int kMostChannels = 8;

struct Update {
    size_t block;
    int32_t channel;
    uint32_t source;
};

struct Release {
    void operator()(AVFormatContext *input) const { avformat_close_input(&input); }
    void operator()(AVCodecContext *decoder) const { avcodec_free_context(&decoder); }
    void operator()(AVPacket *packet) const { av_packet_free(&packet); }
    void operator()(AVFrame *frame) const { av_frame_free(&frame); }
};

std::string text(const AVDictionary *metadata, const char *name) {
    const auto *entry = av_dict_get(metadata, name, nullptr, 0);
    return entry && entry->value ? entry->value : std::string();
}

uint32_t number(const std::string &bytes, size_t index) {
    uint32_t value = 0;
    for (size_t byte = 0; byte < 4; byte++) {
        value |= static_cast<uint32_t>(static_cast<uint8_t>(bytes[index * 4 + byte])) << (8 * byte);
    }
    return value;
}

std::vector<Update> updates(const AVDictionary *metadata) {
    const auto bytes = webrtc::Base64Decode(text(metadata, "TG_META"), webrtc::Base64DecodeOptions::kForgiving).value_or(std::string());
    if (bytes.size() < 8) {
        return {};
    }
    const size_t count = number(bytes, 1);
    if (count > kMostUpdates || count > (bytes.size() - 8) / 12) {
        return {};
    }
    std::vector<Update> result;
    for (size_t index = 0; index < count; index++) {
        const auto block = static_cast<int32_t>(number(bytes, 2 + index * 3));
        if (block >= 0) {
            result.push_back({static_cast<size_t>(block), static_cast<int32_t>(number(bytes, 3 + index * 3)), number(bytes, 4 + index * 3)});
        }
    }
    return result;
}

std::map<std::string, int32_t> videoChannels(const AVDictionary *metadata) {
    uint32_t mask = 0;
    std::istringstream(text(metadata, "ACTIVE_MASK")) >> mask;
    std::vector<std::string> endpoints;
    std::istringstream names(text(metadata, "ENDPOINTS"));
    for (std::string name; std::getline(names, name, ' ');) {
        endpoints.push_back(name);
    }
    std::map<std::string, int32_t> result;
    const std::bitset<32> bits(mask);
    if (bits.count() == endpoints.size()) {
        for (size_t bit = 0, index = 0; bit < bits.size(); bit++) {
            if (bits[bit]) {
                result.emplace(endpoints[index++], static_cast<int32_t>(bit + 1));
            }
        }
    }
    return result;
}

int16_t sample(const AVFrame &frame, int index, int channel) {
    const auto rounded = [](float value) { return static_cast<int16_t>(std::clamp(std::lrint(std::clamp(value, -2.0f, 2.0f) * 32767), -32768L, 32767L)); };
    const int channels = frame.ch_layout.nb_channels;
    switch (frame.format) {
        case AV_SAMPLE_FMT_S16: return reinterpret_cast<const int16_t *>(frame.data[0])[index * channels + channel];
        case AV_SAMPLE_FMT_S16P: return reinterpret_cast<const int16_t *>(frame.extended_data[channel])[index];
        case AV_SAMPLE_FMT_FLT: return rounded(reinterpret_cast<const float *>(frame.data[0])[index * channels + channel]);
        case AV_SAMPLE_FMT_FLTP: return rounded(reinterpret_cast<const float *>(frame.extended_data[channel])[index]);
        default: return 0;
    }
}

std::vector<std::vector<int16_t>> decode(AVFormatContext *input, const AVStream &stream) {
    const auto *codec = avcodec_find_decoder(AV_CODEC_ID_OPUS);
    const std::unique_ptr<AVCodecContext, Release> decoder(codec ? avcodec_alloc_context3(codec) : nullptr);
    const std::unique_ptr<AVPacket, Release> packet(av_packet_alloc());
    const std::unique_ptr<AVFrame, Release> frame(av_frame_alloc());
    if (!decoder || !packet || !frame || avcodec_parameters_to_context(decoder.get(), stream.codecpar) < 0) {
        return {};
    }
    decoder->pkt_timebase = stream.time_base;
    if (avcodec_open2(decoder.get(), codec, nullptr) < 0) {
        return {};
    }
    std::vector<std::vector<int16_t>> channels;
    while ((channels.empty() || channels[0].size() < kLongest) && av_read_frame(input, packet.get()) >= 0) {
        const bool isSound = packet->stream_index == stream.index;
        const int sent = isSound ? avcodec_send_packet(decoder.get(), packet.get()) : 0;
        av_packet_unref(packet.get());
        if (!isSound) {
            continue;
        }
        const int received = sent < 0 ? sent : avcodec_receive_frame(decoder.get(), frame.get());
        if (received == AVERROR(EAGAIN)) {
            continue;
        }
        const int count = received < 0 ? 0 : frame->ch_layout.nb_channels;
        if (count <= 0 || count > kMostChannels || (!channels.empty() && channels.size() != static_cast<size_t>(count)) || frame->sample_rate != 48000) {
            break;
        }
        channels.resize(static_cast<size_t>(count));
        const size_t before = channels[0].size();
        const size_t added = std::min(static_cast<size_t>(std::max(0, frame->nb_samples)), kLongest - before);
        for (int channel = 0; channel < count; channel++) {
            auto &samples = channels[static_cast<size_t>(channel)];
            samples.reserve(kLongest);
            for (size_t index = 0; index < added; index++) {
                samples.push_back(sample(*frame, static_cast<int>(index), channel));
            }
        }
    }
    return channels;
}

std::vector<BroadcastVoice> voices(const std::vector<Update> &updates, const std::vector<std::vector<int16_t>> &channels) {
    std::map<uint32_t, int32_t> speaking;
    std::map<uint32_t, BroadcastVoice> voices;
    const size_t length = channels.empty() ? 0 : channels[0].size();
    for (size_t start = 0; start < length; start += kBlock) {
        for (const auto &update : updates) {
            if (update.block == start / kBlock) {
                std::erase_if(speaking, [&](const auto &entry) { return entry.second == update.channel; });
                speaking[update.source] = update.channel;
            }
        }
        const size_t end = std::min(start + kBlock, length);
        for (const auto &[source, channel] : speaking) {
            if (channel < 0 || static_cast<size_t>(channel) >= channels.size() || (voices.size() >= kMostVoices && voices.count(source) == 0)) {
                continue;
            }
            auto &voice = voices.try_emplace(source, BroadcastVoice{source, start, {}}).first->second;
            voice.samples.resize(start - voice.start, 0);
            const auto &samples = channels[static_cast<size_t>(channel)];
            voice.samples.insert(voice.samples.end(), samples.begin() + static_cast<ptrdiff_t>(start), samples.begin() + static_cast<ptrdiff_t>(end));
        }
    }
    std::vector<BroadcastVoice> result;
    for (auto &voice : voices) {
        result.push_back(std::move(voice.second));
    }
    return result;
}

}

std::optional<BroadcastSound> readBroadcastSound(const uint8_t *bytes, size_t count, bool isDecoded) {
    const auto *format = av_find_input_format("ogg");
    if (!format || count == 0 || count > kLargestSound) {
        return std::nullopt;
    }
    const broadcast_media::MemoryIO reader(bytes, count);
    auto *opened = reader.context() ? avformat_alloc_context() : nullptr;
    if (!opened) {
        return std::nullopt;
    }
    opened->pb = reader.context();
    if (avformat_open_input(&opened, "", format, nullptr) < 0) {
        return std::nullopt;
    }
    const std::unique_ptr<AVFormatContext, Release> input(opened);
    if (avformat_find_stream_info(input.get(), nullptr) < 0) {
        return std::nullopt;
    }
    const auto *last = input->streams + input->nb_streams;
    const auto *found = std::find_if(input->streams, input->streams + input->nb_streams, [](const AVStream *stream) { return stream->codecpar->codec_type == AVMEDIA_TYPE_AUDIO; });
    if (found == last || (*found)->codecpar->codec_id != AV_CODEC_ID_OPUS) {
        return std::nullopt;
    }
    const AVStream &stream = **found;
    BroadcastSound sound;
    const auto changes = updates(stream.metadata);
    if (!changes.empty()) {
        sound.milliseconds = static_cast<int32_t>(std::clamp(static_cast<double>(stream.duration) * av_q2d(stream.time_base) * 1000, 0.0, 60000.0));
    }
    sound.videoChannels = videoChannels(stream.metadata);
    if (std::any_of(sound.videoChannels.begin(), sound.videoChannels.end(), [](const auto &channel) { return channel.first.size() > kLongestEndpoint; })) {
        return std::nullopt;
    }
    if (isDecoded && !changes.empty()) {
        sound.voices = voices(changes, decode(input.get(), stream));
    }
    return sound;
}

}
