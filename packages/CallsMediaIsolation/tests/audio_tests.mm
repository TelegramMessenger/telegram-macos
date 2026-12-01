#include "../audio/Service.hpp"
#include "../audio/Reconnect.hpp"
#include "CallsRemoteAudio.hpp"
#include "CallsAudioPlayout.hpp"
#include "CallsRemoteVideo.hpp"
#include "api/audio/audio_frame.h"
#include "api/audio/audio_mixer.h"
#include "api/make_ref_counted.h"
#include "api/neteq/neteq.h"
#include "api/rtp_headers.h"
#include "modules/audio_coding/neteq/default_neteq_factory.h"
#include "system_wrappers/include/clock.h"
#include <opus.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <functional>
#include <stdexcept>
#include <thread>
#include <vector>
#import <Foundation/Foundation.h>

using namespace calls::audio;

static uint64_t now() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static void require(bool value, const char *message) {
    if (!value) throw std::runtime_error(message);
}

static std::atomic<int> deadAccepted{0};
static std::atomic<int> liveHolds{0};
static xpc_connection_t liveListener;
static xpc_connection_t deadListener;
static xpc_connection_t lastLivePeer;

static xpc_endpoint_t makeLiveEndpoint() {
    auto queue = dispatch_queue_create("calls.tests.live", DISPATCH_QUEUE_SERIAL);
    liveListener = xpc_connection_create(nullptr, queue);
    auto listener = liveListener;
    xpc_connection_set_event_handler(listener, ^(xpc_object_t peer) {
        if (xpc_get_type(peer) != XPC_TYPE_CONNECTION) return;
        lastLivePeer = peer;
        auto session = std::make_shared<ServiceSession>();
        auto peerQueue = dispatch_queue_create("calls.tests.peer", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
        xpc_connection_set_target_queue(peer, peerQueue);
        xpc_connection_set_event_handler(peer, ^(xpc_object_t request) {
            if (xpc_get_type(request) != XPC_TYPE_DICTIONARY) { session->stop(); return; }
            auto reply = xpc_dictionary_create_reply(request);
            if (session->hold(request, reply)) { liveHolds.fetch_add(1); return; }
            session->process(request, reply);
            if (reply) xpc_connection_send_message(peer, reply);
        });
        xpc_connection_resume(peer);
    });
    xpc_connection_resume(listener);
    return xpc_endpoint_create(listener);
}

static xpc_endpoint_t makeDeadEndpoint() {
    auto queue = dispatch_queue_create("calls.tests.dead", DISPATCH_QUEUE_SERIAL);
    deadListener = xpc_connection_create(nullptr, queue);
    auto listener = deadListener;
    xpc_connection_set_event_handler(listener, ^(xpc_object_t peer) {
        if (xpc_get_type(peer) != XPC_TYPE_CONNECTION) return;
        deadAccepted.fetch_add(1);
        xpc_connection_set_event_handler(peer, ^(xpc_object_t) {});
        xpc_connection_resume(peer);
        xpc_connection_cancel(peer);
    });
    xpc_connection_resume(listener);
    return xpc_endpoint_create(listener);
}

static std::vector<std::vector<uint8_t>> encode(int count) {
    int error = 0;
    auto encoder = opus_encoder_create(48000, 1, OPUS_APPLICATION_VOIP, &error);
    opus_encoder_ctl(encoder, OPUS_SET_BITRATE(32000));
    std::vector<std::vector<uint8_t>> packets;
    int16_t pcm[960];
    for (int p = 0; p < count; ++p) {
        for (int i = 0; i < 960; ++i) {
            double t = (p * 960 + i) / 48000.0;
            pcm[i] = int16_t(6000 * std::sin(2 * M_PI * 180 * t) * (1 + 0.5 * std::sin(2 * M_PI * 3 * t)) + 3000 * std::sin(2 * M_PI * 720 * t));
        }
        uint8_t out[1500];
        int size = opus_encode(encoder, pcm, 960, out, sizeof(out));
        packets.emplace_back(out, out + size);
    }
    opus_encoder_destroy(encoder);
    return packets;
}

static void waitReady(Transport &transport) {
    auto start = now();
    while (!transport.ready()) {
        require(now() - start < 2 * NSEC_PER_SEC, "transport handshake");
        usleep(1000);
    }
}

static void lateDecodeKeepsStreamOrder(xpc_endpoint_t live) {
    setLabEndpoint(live);
    auto packets = encode(12);
    auto transport = makeXpcTransport(1);
    waitReady(*transport);
    for (int i = 0; i < 6; ++i) {
        PlayoutScope scope;
        auto result = transport->perform(Operation::decode, packets[i].data(), packets[i].size(), 0);
        require(result.connected && result.count == 960, "warm decode");
    }
    setLabFault(3);
    Result missed;
    {
        PlayoutScope scope;
        missed = transport->perform(Operation::decode, packets[6].data(), packets[6].size(), 0);
    }
    require(missed.pending && !missed.connected, "a 50 ms helper stall misses the 6 ms deadline");
    usleep(80000);
    Result next;
    {
        PlayoutScope scope;
        next = transport->perform(Operation::decode, packets[7].data(), packets[7].size(), 0);
    }
    require(next.connected && next.count == 960, "the next packet decodes on its own tick once the late decode completed");
    DecoderSession reference(1);
    Result expected;
    for (int i = 0; i <= 7; ++i) expected = reference.perform(Operation::decode, packets[i].data(), packets[i].size(), 0);
    require(std::equal(next.pcm.begin(), next.pcm.begin() + 960, expected.pcm.begin()), "decoder state kept in stream order: bit-exact with an uninterrupted decode");
    DecoderSession resetReference(1);
    Result garbled;
    for (int i = 0; i <= 6; ++i) resetReference.perform(Operation::decode, packets[i].data(), packets[i].size(), 0);
    resetReference.perform(Operation::reset, nullptr, 0, 0);
    garbled = resetReference.perform(Operation::decode, packets[7].data(), packets[7].size(), 0);
    require(!std::equal(next.pcm.begin(), next.pcm.begin() + 960, garbled.pcm.begin()), "a reset before the next packet would have changed it");
}

enum class Tick { decoded, pending, failed };

struct StallRun {
    std::vector<std::vector<uint8_t>> packets;
    std::unique_ptr<webrtc::AudioDecoder> decoder;
    std::atomic<int> created{0};
    DecoderSession reference{1};
    int16_t pcm[5760];
    int mismatches = 0;
    int decodedTicks = 0;
    bool held() {
        auto error = decoder->ErrorCode();
        return error == webrtc::AudioDecoder::kPayloadPending || error == webrtc::AudioDecoder::kTemporarilyUnavailable;
    }
    Tick tick(size_t index, int stallMs) {
        PlayoutScope scope;
        auto frames = decoder->ParsePayload(rtc::Buffer(packets[index].data(), packets[index].size()), uint32_t(index * 960));
        if (frames.empty()) return held() ? Tick::pending : Tick::failed;
        if (stallMs) setLabFault(1000 + stallMs);
        auto decoded = frames.back().frame->Decode(rtc::ArrayView<int16_t>(pcm, 5760));
        if (stallMs) reference.perform(Operation::decode, packets[index].data(), packets[index].size(), 0);
        if (!decoded) return held() ? Tick::pending : Tick::failed;
        if (decoded->speech_type == webrtc::AudioDecoder::kComfortNoise || decoded->num_decoded_samples != 960) return Tick::failed;
        if (!stallMs) {
            auto expected = reference.perform(Operation::decode, packets[index].data(), packets[index].size(), 0);
            if (!std::equal(pcm, pcm + 960, expected.pcm.begin())) ++mismatches;
        }
        ++decodedTicks;
        return Tick::decoded;
    }
};

struct StallReport {
    int concealed = 0;
    double resumedAfterMs = -1;
};

static std::vector<StallReport> runStalls(StallRun &run, size_t ticks, const std::vector<std::pair<size_t, int>> &stalls) {
    std::vector<StallReport> reports(stalls.size());
    auto start = now();
    int active = -1;
    uint64_t releasedAt = 0;
    for (size_t index = 0; index < ticks; ++index) {
        auto due = start + index * 20 * NSEC_PER_MSEC;
        auto current = now();
        if (current < due) usleep(useconds_t((due - current) / 1000));
        int stall = 0;
        for (size_t i = 0; i < stalls.size(); ++i) {
            if (stalls[i].first == index) {
                stall = stalls[i].second;
                active = int(i);
                releasedAt = now() + uint64_t(stall) * NSEC_PER_MSEC;
            }
        }
        auto result = run.tick(index, stall);
        require(result != Tick::failed, "a slow helper never fails a tick");
        if (stall) {
            require(result == Tick::pending, "the stalled request misses its tick");
            continue;
        }
        if (active < 0) continue;
        if (result == Tick::pending) {
            ++reports[active].concealed;
            continue;
        }
        reports[active].resumedAfterMs = (double(now()) - double(releasedAt)) / 1e6;
        active = -1;
    }
    require(active < 0, "decoding resumed after every stall");
    return reports;
}

static void slowHelperKeepsConnection(xpc_endpoint_t live) {
    setLabEndpoint(live);
    auto before = reconnectGate().snapshot();
    StallRun run;
    run.packets = encode(100);
    auto created = &run.created;
    run.decoder = makeProxy(1, [created] { created->fetch_add(1); return makeXpcTransport(1); });
    auto late = labLatePending();
    auto start = now();
    while (run.tick(0, 0) != Tick::decoded) {
        require(now() - start < 2 * NSEC_PER_SEC, "connects");
        usleep(2000);
    }
    run.reference = DecoderSession(1);
    run.reference.perform(Operation::decode, run.packets[0].data(), run.packets[0].size(), 0);
    auto reports = runStalls(run, 100, {{10, 300}, {45, 600}});
    auto gate = reconnectGate().snapshot();
    std::printf("    slow helper: 300 ms stall concealed %d ticks, decoding resumed %.1f ms after the helper answered; 600 ms stall concealed %d ticks, resumed after %.1f ms; transports %d, gate failures %d, late polls %llu, decoded %d, mismatches %d\n", reports[0].concealed, reports[0].resumedAfterMs, reports[1].concealed, reports[1].resumedAfterMs, run.created.load(), gate.failures, (unsigned long long)(labLatePending() - late), run.decodedTicks, run.mismatches);
    require(run.created.load() == 1, "a slow helper keeps its connection");
    require(gate.failures == before.failures && gate.exits == before.exits && !gate.open, "no reconnect gate failure");
    require(reports[0].concealed >= 10 && reports[0].concealed <= 16 && reports[1].concealed >= 25 && reports[1].concealed <= 31, "NetEq conceals only the stalled ticks");
    require(reports[0].resumedAfterMs < 60 && reports[1].resumedAfterMs < 60, "decoding resumes on the next tick after the helper answers");
    require(run.mismatches == 0 && run.decodedTicks > 50, "late results are discarded in order: every decode is bit-exact with the helper's stream");
    require(labLatePending() > late, "the late request stayed outstanding");
    run.decoder.reset();
    require(reconnectGate().snapshot().decoders == 0, "decoder detached");
}

static void repeatedStallsNeverOpenBreaker(xpc_endpoint_t live) {
    setLabEndpoint(live);
    StallRun run;
    run.packets = encode(170);
    auto created = &run.created;
    run.decoder = makeProxy(1, [created] { created->fetch_add(1); return makeXpcTransport(1); });
    auto start = now();
    while (run.tick(0, 0) != Tick::decoded) {
        require(now() - start < 2 * NSEC_PER_SEC, "connects");
        usleep(2000);
    }
    run.reference = DecoderSession(1);
    run.reference.perform(Operation::decode, run.packets[0].data(), run.packets[0].size(), 0);
    std::vector<std::pair<size_t, int>> stalls;
    for (size_t i = 0; i < 10; ++i) stalls.push_back({5 + i * 16, 250});
    auto reports = runStalls(run, 170, stalls);
    auto gate = reconnectGate().snapshot();
    double worst = 0;
    for (auto &report : reports) worst = std::max(worst, report.resumedAfterMs);
    std::printf("    10 stalls of 250 ms in 3.4 s: transports %d, gate failures %d, unstable exits %d, breaker %d, slowest resume %.1f ms, mismatches %d\n", run.created.load(), gate.failures, gate.exits, gate.open, worst, run.mismatches);
    require(run.created.load() == 1 && gate.failures == 0 && gate.exits == 0 && !gate.open, "repeated 250 ms stalls never reconnect or open the breaker");
    require(run.mismatches == 0, "bit-exact through every stall");
    run.decoder.reset();
}

static void invalidatedConnectionRecoversQuickly(xpc_endpoint_t live) {
    setLabEndpoint(live);
    StallRun run;
    run.packets = encode(160);
    auto created = &run.created;
    run.decoder = makeProxy(1, [created] { created->fetch_add(1); return makeXpcTransport(1); });
    auto holds = liveHolds.load();
    auto begin = now();
    size_t index = 0;
    while (run.tick(index++, 0) != Tick::decoded) {
        require(now() - begin < 2 * NSEC_PER_SEC, "connects");
        usleep(2000);
    }
    require(liveHolds.load() > holds, "the helper holds a boosting reply for the session");
    begin = now();
    while (now() - begin < 1100 * NSEC_PER_MSEC) {
        require(run.tick(index++, 0) != Tick::failed, "decoding before the drop");
        usleep(20000);
    }
    require(reconnectGate().snapshot().failures == 0, "stable before the drop");
    xpc_connection_cancel(lastLivePeer);
    usleep(5000);
    auto dropped = now();
    uint64_t recovered = 0;
    while (!recovered && now() - dropped < NSEC_PER_SEC) {
        auto result = run.tick(index++, 0);
        require(result != Tick::failed, "the decoder conceals while it reconnects");
        if (result == Tick::decoded) recovered = now() - dropped;
        else usleep(10000);
    }
    auto gate = reconnectGate().snapshot();
    std::printf("    helper connection invalidated: decoding resumed after %.1f ms, transports %d, gate failures %d, unstable exits %d\n", recovered / 1e6, run.created.load(), gate.failures, gate.exits);
    require(run.created.load() == 2 && gate.failures == 1 && gate.exits == 1, "an invalidated connection is a real failure and reconnects once");
    require(recovered && recovered < 250 * NSEC_PER_MSEC, "a 50 ms backoff: audio is back within 250 ms");
    run.decoder.reset();
    require(reconnectGate().snapshot().failures == 0, "gate resets with the last decoder");
}

static void steadyDecodeUnderLoad(xpc_endpoint_t live, int hogs, bool timeshare) {
    setLabEndpoint(live);
    labTimeshareWorkers.store(timeshare);
    resetLabRealtimeWorkers();
    std::atomic<bool> hogging{true};
    std::vector<std::thread> threads;
    for (int i = 0; i < hogs; ++i) threads.emplace_back([&hogging] { while (hogging.load(std::memory_order_relaxed)) {} });
    StallRun run;
    run.packets = encode(300);
    auto created = &run.created;
    run.decoder = makeProxy(1, [created] { created->fetch_add(1); return makeXpcTransport(1); });
    int pending = 0, failed = 0, streak = 0, longest = 0;
    auto start = now();
    for (size_t index = 0; index < 300; ++index) {
        auto due = start + index * 20 * NSEC_PER_MSEC;
        auto current = now();
        if (current < due) usleep(useconds_t((due - current) / 1000));
        auto result = run.tick(index, 0);
        if (result == Tick::decoded) { streak = 0; continue; }
        if (result == Tick::failed) ++failed;
        else ++pending;
        longest = std::max(longest, ++streak);
    }
    hogging.store(false);
    for (auto &thread : threads) thread.join();
    auto gate = reconnectGate().snapshot();
    std::printf("    6 s of 20 ms ticks, %d busy threads, helper worker %s (effective realtime %d): transports %d, gate failures %d, concealed ticks %d, longest gap %d ms, failed ticks %d\n", hogs, timeshare ? "background QoS" : "realtime", labRealtimeWorkers(), run.created.load(), gate.failures, pending, longest * 20, failed);
    run.decoder.reset();
    labTimeshareWorkers.store(false);
    require(run.created.load() == 1 && gate.failures == 0 && failed == 0, "no reconnect under load");
}

static void deadHelperBacksOff(xpc_endpoint_t dead, xpc_endpoint_t live) {
    setLabEndpoint(dead);
    deadAccepted.store(0);
    auto gateBefore = reconnectGate().snapshot();
    require(gateBefore.decoders == 0 && gateBefore.failures == 0, "gate starts closed");
    std::atomic<int> created{0};
    std::vector<std::unique_ptr<webrtc::AudioDecoder>> decoders;
    for (int i = 0; i < 11; ++i) decoders.push_back(makeProxy(1, [&created] { created.fetch_add(1); return makeXpcTransport(1); }));
    uint8_t packet[60] = {0x78};
    int held = 0;
    int dropped = 0;
    auto start = now();
    auto poll = [&] {
        ++packet[1];
        for (auto &decoder : decoders) {
            auto frames = decoder->ParsePayload(rtc::Buffer(packet, sizeof(packet)), 0);
            require(frames.empty(), "a dead helper parses nothing");
            auto error = decoder->ErrorCode();
            if (error == webrtc::AudioDecoder::kPayloadPending || error == webrtc::AudioDecoder::kTemporarilyUnavailable) ++held;
            else ++dropped;
        }
        usleep(10000);
    };
    while (now() - start < 900 * NSEC_PER_MSEC) poll();
    auto state = reconnectGate().snapshot();
    std::printf("    dead helper, 11 decoders, first 0.9 s: %d transports, %d connections reached the helper, gate failures %d, NetEq holds %d of %d packets\n", created.load(), deadAccepted.load(), state.failures, held, held + dropped);
    require(state.failures >= 3 && state.exits == state.failures && !state.open, "invalidated connections back off without opening the breaker yet");
    require(held > dropped * 10, "packets are held while the gate is backing off");
    while (!reconnectGate().snapshot().open && now() - start < 5 * NSEC_PER_SEC) poll();
    state = reconnectGate().snapshot();
    auto openedAfter = (now() - start) / 1e9;
    for (int i = 0; i < 50; ++i) poll();
    std::printf("    dead helper, 11 decoders: breaker open after %.1f s, %d transports in total, %d after the breaker\n", openedAfter, created.load(), created.load() - int(state.launches - gateBefore.launches));
    require(state.open && state.exits == ReconnectGate::breakerLaunches, "eight helper exits without a stable connection open the breaker");
    require(created.load() <= 20 && uint64_t(created.load()) == state.launches - gateBefore.launches, "the dead helper is launched at most 20 times and never after the breaker");
    decoders.clear();
    state = reconnectGate().snapshot();
    require(state.decoders == 0 && state.failures == 0 && !state.open, "the gate resets when the last decoder goes");
    setLabEndpoint(live);
    auto decoder = makeProxy(1);
    auto packets = encode(3);
    std::vector<webrtc::AudioDecoder::ParseResult> frames;
    start = now();
    while (frames.empty()) {
        require(now() - start < 2 * NSEC_PER_SEC, "a new call connects at once");
        frames = decoder->ParsePayload(rtc::Buffer(packets[0].data(), packets[0].size()), 0);
        usleep(1000);
    }
    int16_t pcm[5760];
    PlayoutScope scope;
    auto decoded = frames.back().frame->Decode(rtc::ArrayView<int16_t>(pcm, 5760));
    require(decoded && decoded->num_decoded_samples == 960, "decode after the gate reset");
}

struct Script {
    std::atomic<int> resets{0};
    std::atomic<int> decodes{0};
    std::atomic<int> pendingAt{-1};
};

class ScriptedTransport final : public Transport {
public:
    explicit ScriptedTransport(std::shared_ptr<Script> script) : script_(std::move(script)) {}
    bool ready() override { return true; }
    Result perform(Operation operation, const uint8_t *, size_t, size_t requested) override {
        Result result;
        result.connected = true;
        result.count = 0;
        if (operation == Operation::inspect) {
            result.duration = 960;
            result.redundantDuration = 0;
        } else if (operation == Operation::decode || operation == Operation::fec) {
            if (script_->decodes.fetch_add(1) == script_->pendingAt.load()) {
                result.connected = false;
                result.pending = true;
                return result;
            }
            result.count = 960;
            for (int i = 0; i < 960; ++i) result.pcm[i] = int16_t(4000 * std::sin(i * 2 * M_PI / 96));
        } else if (operation == Operation::plc) {
            result.count = int(requested);
        } else if (operation == Operation::reset) {
            script_->resets.fetch_add(1);
        }
        return result;
    }
private:
    std::shared_ptr<Script> script_;
};

class ScriptedFactory : public webrtc::AudioDecoderFactory {
public:
    explicit ScriptedFactory(std::shared_ptr<Script> script) : script_(std::move(script)) {}
    std::vector<webrtc::AudioCodecSpec> GetSupportedDecoders() override { return {{webrtc::SdpAudioFormat("opus", 48000, 2), webrtc::AudioCodecInfo(48000, 1, 32000)}}; }
    bool IsSupportedDecoder(const webrtc::SdpAudioFormat &) override { return true; }
    std::unique_ptr<webrtc::AudioDecoder> MakeAudioDecoder(const webrtc::SdpAudioFormat &, absl::optional<webrtc::AudioCodecPairId>) override {
        auto script = script_;
        return makeProxy(1, [script] { return std::make_unique<ScriptedTransport>(script); });
    }
private:
    std::shared_ptr<Script> script_;
};

static void missedDecodeDoesNotResetDecoder() {
    auto script = std::make_shared<Script>();
    webrtc::SimulatedClock clock(0);
    webrtc::NetEq::Config config;
    config.sample_rate_hz = 48000;
    auto neteq = webrtc::DefaultNetEqFactory().CreateNetEq(config, rtc::make_ref_counted<ScriptedFactory>(script), &clock);
    require(neteq->RegisterPayloadType(111, webrtc::SdpAudioFormat("opus", 48000, 2)), "register opus");
    webrtc::RTPHeader header;
    header.payloadType = 111;
    header.ssrc = 1234;
    uint8_t payload[40] = {0x78, 1, 2, 3};
    webrtc::AudioFrame frame;
    bool muted = false;
    int resetsBefore = -1;
    int decodesBefore = 0;
    for (int tick = 0; tick < 120; ++tick) {
        if (tick % 2 == 0) {
            header.sequenceNumber = uint16_t(tick / 2);
            header.timestamp = uint32_t(tick / 2 * 960);
            require(neteq->InsertPacket(header, rtc::ArrayView<const uint8_t>(payload, sizeof(payload))) == 0, "insert");
        }
        if (tick == 60) {
            resetsBefore = script->resets.load();
            decodesBefore = script->decodes.load();
            script->pendingAt.store(decodesBefore);
        }
        clock.AdvanceTimeMilliseconds(10);
        require(neteq->GetAudio(&frame, &muted) == 0, "get audio");
    }
    auto resetsAfter = script->resets.load();
    auto decodesAfter = script->decodes.load();
    std::printf("    NetEq miss after playout started: decoder resets %d -> %d, decodes after the miss %d, last frame muted %d\n", resetsBefore, resetsAfter, decodesAfter - decodesBefore, muted);
    require(decodesBefore > 20, "playout started before the miss");
    require(resetsAfter == resetsBefore, "a missed decode no longer resets the decoder");
    require(decodesAfter - decodesBefore >= 20, "decoding continues after the miss");
    require(!muted, "audio keeps playing");
}

class CountingSource final : public webrtc::AudioMixer::Source {
public:
    explicit CountingSource(int ssrc, int16_t level) : ssrc_(ssrc), level_(level) {}
    AudioFrameInfo GetAudioFrameWithInfo(int rate, webrtc::AudioFrame *frame) override {
        frames.fetch_add(1);
        std::vector<int16_t> samples(size_t(rate / 100), level_);
        frame->UpdateFrame(0, samples.data(), samples.size(), rate, webrtc::AudioFrame::kNormalSpeech, webrtc::AudioFrame::kVadActive, 1);
        return AudioFrameInfo::kNormal;
    }
    int Ssrc() const override { return ssrc_; }
    int PreferredSampleRate() const override { rates.fetch_add(1); return 48000; }
    std::atomic<int> frames{0};
    mutable std::atomic<int> rates{0};
private:
    int ssrc_;
    int16_t level_;
};

static double percentile(std::vector<uint64_t> values, double p) {
    std::sort(values.begin(), values.end());
    return values[size_t(p * (values.size() - 1))] / 1000.0;
}

static void mixerFansOutOncePerTick() {
    auto mixer = makeMixer();
    std::vector<std::unique_ptr<CountingSource>> sources;
    for (int i = 0; i < 11; ++i) {
        sources.push_back(std::make_unique<CountingSource>(i + 1, int16_t(100 * (i + 1))));
        require(mixer->AddSource(sources.back().get()), "add source");
    }
    require(!mixer->AddSource(sources[0].get()), "duplicate source is refused");
    webrtc::AudioFrame output;
    for (int tick = 0; tick < 50; ++tick) mixer->Mix(1, &output);
    for (auto &source : sources) require(source->frames.load() == 50 && source->rates.load() == 50, "one frame and one rate per source per tick");
    require(!output.muted() && output.sample_rate_hz_ == 48000 && output.samples_per_channel_ == 480, "mixed 10 ms at 48 kHz");
    auto sum = 6600;
    require(std::abs(output.data()[100] - sum) < sum / 10, "every source is mixed");
    std::atomic<bool> churning{true};
    std::vector<uint64_t> mixes;
    std::thread churn([&] {
        std::vector<std::unique_ptr<CountingSource>> extra;
        for (int round = 0; round < 60; ++round) {
            extra.push_back(std::make_unique<CountingSource>(1000 + round, 10));
            mixer->AddSource(extra.back().get());
            if (extra.size() > 4) {
                mixer->RemoveSource(extra.front().get());
                extra.erase(extra.begin());
            }
            usleep(3000);
        }
        for (auto &source : extra) mixer->RemoveSource(source.get());
        churning.store(false);
    });
    while (churning.load()) {
        auto start = now();
        mixer->Mix(1, &output);
        mixes.push_back(now() - start);
        usleep(2000);
    }
    churn.join();
    for (auto &source : sources) mixer->RemoveSource(source.get());
    mixer->Mix(1, &output);
    std::printf("    mixer, 11 sources plus add/remove churn: %zu ticks, Mix p50 %.1f us p99 %.1f us max %.1f us\n", mixes.size(), percentile(mixes, 0.5), percentile(mixes, 0.99), percentile(mixes, 1));
}

static void videoDeadlineScalesWithPixels() {
    using namespace calls::video;
    require(decodeTimeoutFor(0, 0) == 40 && decodeTimeoutFor(320, 180) == 40 && decodeTimeoutFor(1280, 720) == 40, "40 ms up to 720p and for unknown sizes");
    require(decodeTimeoutFor(1920, 1080) == 90, "1080p gets 90 ms");
    require(decodeTimeoutFor(2560, 1440) == 160 && decodeTimeoutFor(3840, 2160) == 160 && decodeTimeoutFor(4096, 4096) == 160 && decodeTimeoutFor(100000, 1) == 160, "capped at 160 ms");
    require(maximumDecodeTimeoutMs < abandonDecodeMs, "the helper abandons only after the client stopped waiting");
}

int main() {
    std::vector<std::pair<const char *, std::function<void()>>> tests;
    xpc_endpoint_t live = makeLiveEndpoint();
    xpc_endpoint_t dead = makeDeadEndpoint();
    if (auto hog = getenv("CALLS_AUDIO_HOG")) {
        int hogs = atoi(hog);
        tests.push_back({"steady decode under load, realtime worker", [live, hogs] { steadyDecodeUnderLoad(live, hogs, false); }});
        tests.push_back({"steady decode under load, background worker", [live, hogs] { steadyDecodeUnderLoad(live, hogs, true); }});
    } else {
        tests.push_back({"late decode keeps the decoder in stream order", [live] { lateDecodeKeepsStreamOrder(live); }});
        tests.push_back({"slow helper keeps its connection through 300 and 600 ms stalls", [live] { slowHelperKeepsConnection(live); }});
        tests.push_back({"repeated 250 ms stalls never open the breaker", [live] { repeatedStallsNeverOpenBreaker(live); }});
        tests.push_back({"invalidated connection recovers after a short backoff", [live] { invalidatedConnectionRecoversQuickly(live); }});
        tests.push_back({"dead helper backs off and holds packets", [dead, live] { deadHelperBacksOff(dead, live); }});
        tests.push_back({"NetEq missed decode keeps decoder state", missedDecodeDoesNotResetDecoder});
        tests.push_back({"mixer fans out once per tick and survives churn", mixerFansOutOncePerTick});
        tests.push_back({"video deadline scales with pixel count", videoDeadlineScalesWithPixels});
    }
    int failed = 0;
    std::thread runner([&] {
        configureAudioThread();
        for (auto &test : tests) {
            try {
                test.second();
                std::printf("PASS %s\n", test.first);
            } catch (const std::exception &error) {
                ++failed;
                std::printf("FAIL %s: %s\n", test.first, error.what());
            }
        }
    });
    runner.join();
    return failed ? 1 : 0;
}
