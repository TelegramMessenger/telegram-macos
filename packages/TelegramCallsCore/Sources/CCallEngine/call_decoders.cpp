#include "call_objects.h"

#include "CallsMediaChannel.hpp"

#include <chrono>
#include <condition_variable>
#include <cstring>

namespace call_engine {

namespace {

class Decoder {
public:
    Decoder(CallEngineID id, CallEngineDecoderKind kind, size_t largestAnswer) : _id(id), _kind(kind), _largestAnswer(largestAnswer) {}

    void push(CallEngineDecoderStep step, std::vector<uint8_t> bytes) {
        {
            std::lock_guard<std::mutex> lock(_mutex);
            _questions += step == CallEngineDecoderAsk;
            _pending.push_back({{step, _kind, bytes.size()}, std::move(bytes)});
        }
        wake(_id);
    }

    bool next(CallEngineDecoderMessage &message) {
        std::lock_guard<std::mutex> lock(_mutex);
        if (_pending.empty()) {
            _current = {};
            return false;
        }
        _current = std::move(_pending.front());
        _pending.pop_front();
        message = _current.message;
        return true;
    }

    size_t copyBytes(uint8_t *bytes, size_t capacity) {
        std::lock_guard<std::mutex> lock(_mutex);
        if (_current.bytes.empty() || _current.bytes.size() > capacity) {
            return 0;
        }
        memcpy(bytes, _current.bytes.data(), _current.bytes.size());
        return _current.bytes.size();
    }

    void answer(const uint8_t *bytes, size_t count) {
        std::lock_guard<std::mutex> lock(_mutex);
        if (count > _largestAnswer) {
            _hasEnded = true;
        } else {
            _answer.assign(bytes, bytes + count);
            _answers++;
        }
        _changed.notify_all();
    }

    void end() {
        std::lock_guard<std::mutex> lock(_mutex);
        _hasEnded = true;
        _changed.notify_all();
    }

    bool isAnswered() {
        std::lock_guard<std::mutex> lock(_mutex);
        return _answers == _questions;
    }

    bool hasEnded() {
        std::lock_guard<std::mutex> lock(_mutex);
        return _hasEnded;
    }

    bool wait(uint64_t nanos) {
        std::unique_lock<std::mutex> lock(_mutex);
        _changed.wait_for(lock, std::chrono::nanoseconds(nanos), [this] { return _answers == _questions || _hasEnded; });
        return _answers == _questions;
    }

    void read(const std::function<void(std::vector<uint8_t> &)> &read) {
        std::lock_guard<std::mutex> lock(_mutex);
        read(_answer);
    }

private:
    struct Entry {
        CallEngineDecoderMessage message;
        std::vector<uint8_t> bytes;
    };

    const CallEngineID _id;
    const CallEngineDecoderKind _kind;
    const size_t _largestAnswer;
    std::mutex _mutex;
    std::condition_variable _changed;
    std::deque<Entry> _pending;
    Entry _current = {};
    std::vector<uint8_t> _answer;
    uint64_t _questions = 0;
    uint64_t _answers = 0;
    bool _hasEnded = false;
};

class Channel final : public calls::MediaChannel {
public:
    Channel(calls::MediaKind kind, std::vector<uint8_t> opening, size_t largestAnswer) {
        const auto id = makeID();
        _decoder = std::make_shared<Decoder>(id, kind == calls::MediaKind::audio ? CallEngineDecoderAudio : CallEngineDecoderVideo, largestAnswer);
        registry<Decoder>().add(id, _decoder);
        _decoder->push(CallEngineDecoderOpen, std::move(opening));
    }

    ~Channel() override { _decoder->push(CallEngineDecoderClose, {}); }

    void ask(std::vector<uint8_t> question) override { _decoder->push(CallEngineDecoderAsk, std::move(question)); }
    bool isAnswered() const override { return _decoder->isAnswered(); }
    bool hasEnded() const override { return _decoder->hasEnded(); }
    bool wait(uint64_t nanos) const override { return _decoder->wait(nanos); }
    void read(const std::function<void(std::vector<uint8_t> &)> &read) const override { _decoder->read(read); }

private:
    std::shared_ptr<Decoder> _decoder;
};

[[maybe_unused]] std::unique_ptr<calls::MediaChannel> openChannel(calls::MediaKind kind, std::vector<uint8_t> opening, size_t largestAnswer) {
    return std::make_unique<Channel>(kind, std::move(opening), largestAnswer);
}

#ifndef __APPLE__
[[maybe_unused]] const bool isPrepared = (calls::setMediaChannels(openChannel), true);
#endif

}

}

using namespace call_engine;

extern "C" {

void call_engine_decode_here(void) {
#ifndef __APPLE__
    calls::setMediaChannels(nullptr);
#endif
}

bool call_engine_next_decoder_message(CallEngineID decoder, CallEngineDecoderMessage *message) {
    auto found = registry<Decoder>().find(decoder);
    if (!found || !found->next(*message)) {
        return false;
    }
    if (message->step == CallEngineDecoderClose) {
        registry<Decoder>().remove(decoder);
    }
    return true;
}

size_t call_engine_decoder_message_bytes(CallEngineID decoder, uint8_t *bytes, size_t capacity) {
    auto found = registry<Decoder>().find(decoder);
    return found ? found->copyBytes(bytes, capacity) : 0;
}

void call_engine_decoder_answer(CallEngineID decoder, const uint8_t *bytes, size_t count) {
    if (auto found = registry<Decoder>().find(decoder)) {
        found->answer(bytes, count);
    }
}

void call_engine_decoder_ended(CallEngineID decoder) {
    if (auto found = registry<Decoder>().find(decoder)) {
        found->end();
    }
}

}
