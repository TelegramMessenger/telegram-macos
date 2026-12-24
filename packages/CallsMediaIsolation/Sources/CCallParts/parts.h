#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavcodec/bsf.h>
#include <libavformat/avformat.h>
}

namespace call_parts {

struct Release {
    void operator()(AVFormatContext *input) const { avformat_close_input(&input); }
    void operator()(AVCodecContext *decoder) const { avcodec_free_context(&decoder); }
    void operator()(AVPacket *packet) const { av_packet_free(&packet); }
    void operator()(AVFrame *frame) const { av_frame_free(&frame); }
    void operator()(AVBSFContext *filter) const { av_bsf_free(&filter); }
    void operator()(AVIOContext *reader) const {
        av_freep(&reader->buffer);
        avio_context_free(&reader);
    }
};

template <typename T>
using Owned = std::unique_ptr<T, Release>;

class Input {
public:
    Input(const char *format, const uint8_t *bytes, size_t count);
    Input(const Input &) = delete;
    Input &operator=(const Input &) = delete;

    explicit operator bool() const { return _context != nullptr; }
    AVFormatContext *operator->() const { return _context.get(); }
    AVFormatContext *get() const { return _context.get(); }
    bool analyze() const { return avformat_find_stream_info(_context.get(), nullptr) >= 0; }
    const AVStream *first(AVMediaType type) const;

private:
    const uint8_t *_bytes;
    size_t _count;
    size_t _position = 0;
    Owned<AVIOContext> _reader;
    Owned<AVFormatContext> _context;
};

class Answer {
public:
    void number(uint64_t value, int size) {
        while (size-- > 0) {
            _bytes.push_back(static_cast<uint8_t>(value >> (8 * size)));
        }
    }

    void data(const void *bytes, size_t count) {
        number(count, 4);
        const auto *start = static_cast<const uint8_t *>(bytes);
        _bytes.insert(_bytes.end(), start, start + count);
    }

    size_t size() const { return _bytes.size(); }
    std::vector<uint8_t> take() { return std::move(_bytes); }

private:
    std::vector<uint8_t> _bytes;
};

constexpr size_t kLargestSoundAnswer = 8 * 1024 * 1024;
constexpr size_t kLargestFilmAnswer = 40 * 1024 * 1024;

std::vector<uint8_t> readSound(const uint8_t *bytes, size_t count);
std::vector<uint8_t> readFilm(const char *container, const uint8_t *bytes, size_t count);

}
