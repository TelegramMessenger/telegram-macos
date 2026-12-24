#include "parts.h"
#include "call_parts.h"

#include <algorithm>
#include <cstring>
#include <utility>

namespace call_parts {

namespace {

constexpr int kBuffer = 4096;

thread_local std::vector<uint8_t> answer;

size_t keep(std::vector<uint8_t> bytes) {
    answer = std::move(bytes);
    return answer.size();
}

}

Input::Input(const char *format, const uint8_t *bytes, size_t count) : _bytes(bytes), _count(count) {
    const auto *known = av_find_input_format(format);
    auto *buffer = known && count != 0 ? static_cast<uint8_t *>(av_malloc(kBuffer)) : nullptr;
    if (!buffer) {
        return;
    }
    _reader.reset(avio_alloc_context(buffer, kBuffer, 0, this, [](void *owner, uint8_t *target, int size) {
        auto &input = *static_cast<Input *>(owner);
        const size_t count = std::min(static_cast<size_t>(std::max(0, size)), input._count - input._position);
        if (count == 0) {
            return AVERROR_EOF;
        }
        memcpy(target, input._bytes + input._position, count);
        input._position += count;
        return static_cast<int>(count);
    }, nullptr, [](void *owner, int64_t offset, int whence) {
        auto &input = *static_cast<Input *>(owner);
        const auto end = static_cast<int64_t>(input._count);
        if ((whence & AVSEEK_SIZE) != 0) {
            return end;
        }
        const int64_t base = (whence & 3) == SEEK_CUR ? static_cast<int64_t>(input._position) : (whence & 3) == SEEK_END ? end : 0;
        int64_t target = 0;
        if (__builtin_add_overflow(base, offset, &target)) {
            return static_cast<int64_t>(AVERROR(EINVAL));
        }
        target = std::clamp<int64_t>(target, 0, end);
        input._position = static_cast<size_t>(target);
        return target;
    }));
    if (!_reader) {
        av_free(buffer);
        return;
    }
    auto *opened = avformat_alloc_context();
    if (!opened) {
        return;
    }
    opened->pb = _reader.get();
    if (avformat_open_input(&opened, "", known, nullptr) < 0) {
        return;
    }
    _context.reset(opened);
}

const AVStream *Input::first(AVMediaType type) const {
    const auto *end = _context->streams + _context->nb_streams;
    const auto *found = std::find_if(_context->streams, _context->streams + _context->nb_streams, [&](const AVStream *stream) { return stream->codecpar->codec_type == type; });
    return found == end ? nullptr : *found;
}

}

extern "C" {

size_t call_parts_read_sound(const uint8_t *bytes, size_t count) {
    return call_parts::keep(call_parts::readSound(bytes, count));
}

size_t call_parts_read_film(const char *container, const uint8_t *bytes, size_t count) {
    return call_parts::keep(call_parts::readFilm(container, bytes, count));
}

size_t call_parts_copy_answer(uint8_t *bytes, size_t capacity) {
    const auto answer = std::exchange(call_parts::answer, {});
    if (answer.empty() || answer.size() > capacity) {
        return 0;
    }
    memcpy(bytes, answer.data(), answer.size());
    return answer.size();
}

}
