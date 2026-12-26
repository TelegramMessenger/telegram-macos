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
#include "api/neteq/default_neteq_factory.h"
#include "api/environment/environment_factory.h"
#include "system_wrappers/include/clock.h"
#include "modules/audio_coding/codecs/opus/audio_decoder_opus.h"
#include "api/audio_codecs/audio_decoder_factory_template.h"
#include "api/audio_codecs/opus/audio_decoder_opus.h"
#include "api/field_trials.h"
#include <opus.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <functional>
#include <mutex>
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
static std::mutex livePeersMutex;
static std::vector<xpc_connection_t> livePeers;

static size_t livePeerCount() {
    std::lock_guard<std::mutex> lock(livePeersMutex);
    return livePeers.size();
}

static xpc_connection_t waitForLivePeer(size_t after) {
    auto start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    while (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start < 2 * NSEC_PER_SEC) {
        {
            std::lock_guard<std::mutex> lock(livePeersMutex);
            if (livePeers.size() > after) return livePeers[after];
        }
        usleep(1000);
    }
    return nullptr;
}

static bool waitForGateIdle() {
    auto start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    while (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start < 2 * NSEC_PER_SEC) {
        auto gate = reconnectGate().snapshot();
        if (gate.failures == 0 && gate.exits == 0 && !gate.open) return true;
        usleep(1000);
    }
    return false;
}

static bool waitForConnectionFailure(uint64_t before) {
    auto start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    while (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start < NSEC_PER_SEC) {
        if (labConnectionFailures() > before) return true;
        usleep(500);
    }
    return false;
}

static xpc_endpoint_t makeLiveEndpoint() {
    auto queue = dispatch_queue_create("calls.tests.live", DISPATCH_QUEUE_SERIAL);
    liveListener = xpc_connection_create(nullptr, queue);
    auto listener = liveListener;
    xpc_connection_set_event_handler(listener, ^(xpc_object_t peer) {
        if (xpc_get_type(peer) != XPC_TYPE_CONNECTION) return;
        {
            std::lock_guard<std::mutex> lock(livePeersMutex);
            livePeers.push_back(peer);
        }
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
        auto frames = decoder->ParsePayload(webrtc::Buffer(packets[index].data(), packets[index].size()), uint32_t(index * 960));
        if (frames.empty()) return held() ? Tick::pending : Tick::failed;
        if (stallMs) setLabFault(1000 + stallMs);
        auto decoded = frames.back().frame->Decode(std::span<int16_t>(pcm, 5760));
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
    require(waitForGateIdle(), "no reconnect state left from earlier tests");
    StallRun run;
    run.packets = encode(160);
    auto created = &run.created;
    auto peers = livePeerCount();
    auto holds = liveHolds.load();
    run.decoder = makeProxy(1, [created] { created->fetch_add(1); return makeXpcTransport(1); });
    auto peer = waitForLivePeer(peers);
    require(peer != nullptr, "the helper accepted the decoder's connection");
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
    auto failures = labConnectionFailures();
    xpc_connection_cancel(peer);
    require(waitForConnectionFailure(failures), "the decoder saw its connection fail");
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
            auto frames = decoder->ParsePayload(webrtc::Buffer(packet, sizeof(packet)), 0);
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
        frames = decoder->ParsePayload(webrtc::Buffer(packets[0].data(), packets[0].size()), 0);
        usleep(1000);
    }
    int16_t pcm[5760];
    PlayoutScope scope;
    auto decoded = frames.back().frame->Decode(std::span<int16_t>(pcm, 5760));
    require(decoded && decoded->num_decoded_samples == 960, "decode after the gate reset");
}

struct Script {
    std::atomic<int> concealments{0};
    std::atomic<int> resets{0};
    std::atomic<int> decodes{0};
    std::atomic<int> pendingAt{-1};
    std::atomic<bool> starting{false};
    std::mutex inspectedMutex;
    std::vector<int> inspected;
};

class ScriptedTransport final : public Transport {
public:
    explicit ScriptedTransport(std::shared_ptr<Script> script) : script_(std::move(script)) {}
    bool ready() override { return !script_->starting.load(); }
    Result perform(Operation operation, const uint8_t *bytes, size_t size, size_t requested) override {
        Result result;
        if (script_->starting.load()) {
            result.connected = false;
            result.pending = true;
            return result;
        }
        result.connected = true;
        result.count = 0;
        if (operation == Operation::inspect) {
            if (bytes && size > 1) {
                std::lock_guard<std::mutex> lock(script_->inspectedMutex);
                script_->inspected.push_back(bytes[1]);
            }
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
            script_->concealments.fetch_add(1);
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
    std::unique_ptr<webrtc::AudioDecoder> Create(const webrtc::Environment &, const webrtc::SdpAudioFormat &, std::optional<webrtc::AudioCodecPairId>) override {
        auto script = script_;
        return makeProxy(1, [script] { return std::make_unique<ScriptedTransport>(script); });
    }
private:
    std::shared_ptr<Script> script_;
};

static void concealmentAsksOnlyWhenTheHelperMakesIt() {
    for (bool generatePlc : {false, true}) {
        auto script = std::make_shared<Script>();
        DecoderOptions options;
        options.generatePlc = generatePlc;
        auto decoder = makeProxy(1, [script] { return std::make_unique<ScriptedTransport>(script); }, options);
        webrtc::BufferT<int16_t> pcm;
        decoder->GeneratePlc(480, &pcm);
        require(script->concealments.load() == int(generatePlc) && pcm.size() == (generatePlc ? 480u : 0u), "the helper is asked only when the trial is on");
    }
}

static void missedDecodeDoesNotResetDecoder() {
    auto script = std::make_shared<Script>();
    webrtc::SimulatedClock clock(0);
    webrtc::NetEq::Config config;
    config.sample_rate_hz = 48000;
    auto neteq = webrtc::DefaultNetEqFactory().Create(webrtc::CreateEnvironment(&clock), config, webrtc::make_ref_counted<ScriptedFactory>(script));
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
            require(neteq->InsertPacket(header, std::span<const uint8_t>(payload, sizeof(payload))) == 0, "insert");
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
    auto received = neteq->GetLifetimeStatistics().total_samples_received;
    std::printf("    NetEq miss after playout started: decoder resets %d -> %d, decodes after the miss %d, last frame muted %d, samples counted %llu of %d\n", resetsBefore, resetsAfter, decodesAfter - decodesBefore, muted, (unsigned long long)received, 120 * 480);
    require(decodesBefore > 20, "playout started before the miss");
    require(resetsAfter == resetsBefore, "a missed decode no longer resets the decoder");
    require(decodesAfter - decodesBefore >= 20, "decoding continues after the miss");
    require(!muted, "audio keeps playing");
}

static void heldFramesAreNotCounted() {
    auto script = std::make_shared<Script>();
    script->starting.store(true);
    webrtc::SimulatedClock clock(0);
    webrtc::NetEq::Config config;
    config.sample_rate_hz = 48000;
    auto neteq = webrtc::DefaultNetEqFactory().Create(webrtc::CreateEnvironment(&clock), config, webrtc::make_ref_counted<ScriptedFactory>(script));
    require(neteq->RegisterPayloadType(111, webrtc::SdpAudioFormat("opus", 48000, 2)), "register opus");
    webrtc::RTPHeader header;
    header.payloadType = 111;
    header.ssrc = 1234;
    uint8_t payload[40] = {0x78, 1, 2, 3};
    webrtc::AudioFrame frame;
    bool muted = false;
    int held = 0;
    for (int tick = 0; tick < 100; ++tick) {
        if (tick == 20) script->starting.store(false);
        if (tick % 2 == 0) {
            header.sequenceNumber = uint16_t(tick / 2);
            header.timestamp = uint32_t(tick / 2 * 960);
            require(neteq->InsertPacket(header, std::span<const uint8_t>(payload, sizeof(payload))) == 0, "insert");
        }
        clock.AdvanceTimeMilliseconds(10);
        auto before = neteq->GetLifetimeStatistics().total_samples_received;
        require(neteq->GetAudio(&frame, &muted) == 0, "get audio");
        if (neteq->GetLifetimeStatistics().total_samples_received == before) ++held;
    }
    auto stats = neteq->GetLifetimeStatistics();
    std::printf("    decoder starting for 200 ms: %d held frames, samples counted %llu of %d, decodes %d\n", held, (unsigned long long)stats.total_samples_received, 100 * 480, script->decodes.load());
    require(held >= 20 && held <= 24, "only the frames held while the decoder starts go uncounted");
    require(script->decodes.load() > 30, "the held packets decode once the decoder is up");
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

static std::shared_ptr<const std::vector<uint8_t>> dnnWeights() {
    auto path = getenv("OPUS_DNN_WEIGHTS");
    require(path != nullptr, "OPUS_DNN_WEIGHTS names libopus 1.6.1's weights blob (tests/run.sh builds it)");
    FILE *file = fopen(path, "rb");
    require(file != nullptr, "the weights blob opens");
    std::vector<uint8_t> bytes;
    uint8_t chunk[65536];
    size_t read = 0;
    while ((read = fread(chunk, 1, sizeof(chunk), file)) > 0) bytes.insert(bytes.end(), chunk, chunk + read);
    fclose(file);
    require(bytes.size() == 1998208, "the weights blob is libopus 1.6.1's");
    return std::make_shared<const std::vector<uint8_t>>(std::move(bytes));
}

static std::vector<std::vector<uint8_t>> encodeWithDred(const std::vector<uint8_t> &weights, int count, int channels = 1) {
    int error = 0;
    auto encoder = opus_encoder_create(48000, channels, OPUS_APPLICATION_VOIP, &error);
    require(encoder && error == OPUS_OK, "opus encoder");
    require(opus_encoder_ctl(encoder, OPUS_SET_DNN_BLOB(weights.data(), int(weights.size()))) == OPUS_OK, "encoder takes the DRED weights");
    opus_encoder_ctl(encoder, OPUS_SET_BITRATE(40000 * channels));
    opus_encoder_ctl(encoder, OPUS_SET_PACKET_LOSS_PERC(25));
    opus_encoder_ctl(encoder, OPUS_SET_DRED_DURATION(100));
    std::vector<std::vector<uint8_t>> packets;
    std::vector<int16_t> pcm(960 * channels);
    for (int p = 0; p < count; ++p) {
        for (int i = 0; i < 960; ++i) {
            double t = (p * 960 + i) / 48000.0;
            double pitch = 140 + 40 * std::sin(2 * M_PI * 0.7 * t);
            double voice = std::sin(2 * M_PI * pitch * t) + 0.5 * std::sin(2 * M_PI * 2 * pitch * t) + 0.25 * std::sin(2 * M_PI * 3 * pitch * t);
            for (int c = 0; c < channels; ++c) pcm[i * channels + c] = int16_t(7000 * voice * (0.6 + 0.4 * std::sin(2 * M_PI * (4 + c) * t)));
        }
        uint8_t out[1500];
        int size = opus_encode(encoder, pcm.data(), 960, out, sizeof(out));
        require(size > 0, "opus encode");
        packets.emplace_back(out, out + size);
    }
    opus_encoder_destroy(encoder);
    return packets;
}

class DredTrials final : public webrtc::FieldTrialsView {
public:
    std::string Lookup(absl::string_view key) const override { return key == "WebRTC-Audio-OpusDred" ? "Enabled" : ""; }
};

using ParseResults = std::vector<webrtc::AudioDecoder::ParseResult>;

static size_t countDred(const ParseResults &frames) {
    return std::count_if(frames.begin(), frames.end(), [](const auto &frame) { return frame.priority == webrtc::AudioDecoder::kDredPriority; });
}

static ParseResults parseUntilReady(webrtc::AudioDecoder &decoder, const std::vector<uint8_t> &packet, uint32_t timestamp, uint32_t missing) {
    auto start = now();
    while (true) {
        ParseResults frames;
        {
            PlayoutScope scope;
            frames = missing ? decoder.ParsePayloadWithGap(webrtc::Buffer(packet.data(), packet.size()), timestamp, missing) : decoder.ParsePayload(webrtc::Buffer(packet.data(), packet.size()), timestamp);
        }
        if (!frames.empty()) return frames;
        require(decoder.ErrorCode() != 0 && now() - start < 2 * NSEC_PER_SEC, "helper parse");
        usleep(1000);
    }
}

static webrtc::AudioDecoder::EncodedAudioFrame::DecodeResult decodeUntilReady(webrtc::AudioDecoder &decoder, const webrtc::AudioDecoder::EncodedAudioFrame &frame, int16_t *pcm) {
    auto start = now();
    while (true) {
        std::optional<webrtc::AudioDecoder::EncodedAudioFrame::DecodeResult> decoded;
        {
            PlayoutScope scope;
            decoded = frame.Decode(std::span<int16_t>(pcm, 5760));
        }
        if (decoded) return *decoded;
        require(decoder.ErrorCode() == webrtc::AudioDecoder::kPayloadPending && now() - start < 2 * NSEC_PER_SEC, "helper decode");
        usleep(1000);
    }
}

static void warmUp(webrtc::AudioDecoder &decoder, const std::vector<std::vector<uint8_t>> &packets, size_t count) {
    int16_t pcm[5760];
    for (size_t i = 0; i < count; ++i) {
        auto frames = parseUntilReady(decoder, packets[i], uint32_t(i * 960), 0);
        for (auto &frame : frames) decodeUntilReady(decoder, *frame.frame, pcm);
    }
}

static std::unique_ptr<webrtc::AudioDecoder> dredProxy(int channels, std::shared_ptr<const std::vector<uint8_t>> weights) {
    DecoderOptions options;
    options.dred = weights != nullptr;
    options.dnnWeights = std::move(weights);
    return makeProxy(channels, {}, options);
}

static void dredRebuildsGapInHelper(xpc_endpoint_t live, int channels) {
    auto weights = dnnWeights();
    setLabEndpoint(live);
    auto packets = encodeWithDred(*weights, 80, channels);
    auto decoder = dredProxy(channels, weights);
    DredTrials trials;
    webrtc::AudioDecoderOpusImpl reference(trials, size_t(channels), 48000, weights);
    int16_t pcm[5760];
    int16_t expected[5760];
    auto parse = [&](size_t index, uint32_t missing) {
        auto timestamp = uint32_t(index * 960);
        auto frames = parseUntilReady(*decoder, packets[index], timestamp, missing);
        auto referenceFrames = missing ? reference.ParsePayloadWithGap(webrtc::Buffer(packets[index].data(), packets[index].size()), timestamp, missing) : reference.ParsePayload(webrtc::Buffer(packets[index].data(), packets[index].size()), timestamp);
        require(frames.size() == referenceFrames.size(), "the proxy parses the packet as the in-process decoder does");
        size_t rebuilt = 0;
        for (size_t i = 0; i < frames.size(); ++i) {
            require(frames[i].timestamp == referenceFrames[i].timestamp && frames[i].priority == referenceFrames[i].priority, "same frames, timestamps and priorities");
            auto decoded = decodeUntilReady(*decoder, *frames[i].frame, pcm);
            auto referenceDecoded = referenceFrames[i].frame->Decode(std::span<int16_t>(expected, 5760));
            require(referenceDecoded && decoded.num_decoded_samples == referenceDecoded->num_decoded_samples, "same decoded length");
            require(std::equal(pcm, pcm + decoded.num_decoded_samples, expected), "bit-exact with the in-process decoder");
            if (frames[i].priority == webrtc::AudioDecoder::kDredPriority) {
                require(decoded.num_decoded_samples == dredPieceSamples * size_t(channels), "a rebuilt piece is 10 ms of every channel");
                ++rebuilt;
            }
        }
        return rebuilt;
    };
    for (size_t i = 0; i < 60; ++i) parse(i, 0);
    auto rebuilt = parse(63, 2 * 960);
    for (size_t i = 64; i < 70; ++i) parse(i, 0);
    std::printf("    %s: DRED over a 40 ms gap: %zu pieces of 10 ms rebuilt in the helper, bit-exact with the in-process decoder\n", channels == 2 ? "stereo" : "mono", rebuilt);
    require(rebuilt >= 3, "the helper rebuilt the gap from DRED");
    auto withoutDred = dredProxy(channels, nullptr);
    warmUp(*withoutDred, packets, 1);
    require(countDred(parseUntilReady(*withoutDred, packets[63], 63 * 960, 2 * 960)) == 0, "without weights the proxy adds no DRED frames");
}

static void dredOffWithUnusableWeights(xpc_endpoint_t live) {
    auto weights = dnnWeights();
    setLabEndpoint(live);
    auto packets = encodeWithDred(*weights, 70);
    std::vector<std::pair<const char *, std::vector<uint8_t>>> blobs;
    blobs.push_back({"truncated", std::vector<uint8_t>(weights->begin(), weights->begin() + 100000)});
    std::vector<uint8_t> misaligned(1, 0);
    misaligned.insert(misaligned.end(), weights->begin(), weights->end());
    blobs.push_back({"misaligned", misaligned});
    std::vector<uint8_t> garbage(weights->size());
    for (size_t i = 0; i < garbage.size(); ++i) garbage[i] = uint8_t(i * 2654435761u >> 13);
    blobs.push_back({"garbage", garbage});
    std::vector<uint8_t> oversized(*weights);
    oversized.resize(maximumDnnWeightsBytes + 1);
    blobs.push_back({"oversized", oversized});
    int16_t pcm[5760];
    for (auto &blob : blobs) {
        auto decoder = dredProxy(1, std::make_shared<const std::vector<uint8_t>>(blob.second));
        warmUp(*decoder, packets, 60);
        auto frames = parseUntilReady(*decoder, packets[63], 63 * 960, 2 * 960);
        require(countDred(frames) == 0, "an unusable weights blob gives no DRED frames");
        for (auto &frame : frames) {
            auto decoded = decodeUntilReady(*decoder, *frame.frame, pcm);
            require(decoded.num_decoded_samples == 960 && decoded.speech_type == webrtc::AudioDecoder::kSpeech, "the packet still decodes in the helper");
        }
        std::printf("    %s weights blob (%zu bytes): no DRED, audio decodes\n", blob.first, blob.second.size());
    }
}

static void dredFollowsTheCallsTrial(xpc_endpoint_t live) {
    auto weights = dnnWeights();
    setLabEndpoint(live);
    auto packets = encodeWithDred(*weights, 70);
    auto factory = wrapFactory(webrtc::CreateAudioDecoderFactory<webrtc::AudioDecoderOpus>(), true, weights);
    auto withoutTrial = factory->Create(webrtc::CreateEnvironment(), webrtc::SdpAudioFormat("opus", 48000, 2), std::nullopt);
    auto withTrial = factory->Create(webrtc::CreateEnvironment(webrtc::FieldTrials::Create("WebRTC-Audio-OpusDred/Enabled/")), webrtc::SdpAudioFormat("opus", 48000, 2), std::nullopt);
    require(withoutTrial && withTrial, "the wrapped factory makes Opus decoders");
    warmUp(*withoutTrial, packets, 60);
    warmUp(*withTrial, packets, 60);
    require(countDred(parseUntilReady(*withoutTrial, packets[63], 63 * 960, 2 * 960)) == 0, "weights without WebRTC-Audio-OpusDred: no DRED");
    require(countDred(parseUntilReady(*withTrial, packets[63], 63 * 960, 2 * 960)) > 0, "weights with WebRTC-Audio-OpusDred: DRED");
}

static void dredParseDoesNotWaitOffPlayout(xpc_endpoint_t live) {
    auto weights = dnnWeights();
    setLabEndpoint(live);
    auto packets = encodeWithDred(*weights, 70);
    auto decoder = dredProxy(1, weights);
    warmUp(*decoder, packets, 60);
    int16_t pcm[5760];
    auto frames = parseUntilReady(*decoder, packets[60], 60 * 960, 0);
    setLabFault(3);
    std::optional<webrtc::AudioDecoder::EncodedAudioFrame::DecodeResult> late;
    {
        PlayoutScope scope;
        late = frames.back().frame->Decode(std::span<int16_t>(pcm, 5760));
    }
    require(!late && decoder->ErrorCode() == webrtc::AudioDecoder::kPayloadPending, "a 50 ms helper stall leaves the playout decode outstanding");
    auto start = now();
    auto parsed = decoder->ParsePayloadWithGap(webrtc::Buffer(packets[63].data(), packets[63].size()), 63 * 960, 2 * 960);
    auto elapsed = now() - start;
    std::printf("    DRED parse off the playout thread behind an outstanding decode: returned in %.2f ms\n", elapsed / 1e6);
    require(elapsed < 3 * NSEC_PER_MSEC, "a DRED parse off the playout thread does not wait for the helper");
    require(parsed.empty() && decoder->ErrorCode() == webrtc::AudioDecoder::kPayloadPending, "it reports the packet pending, for NetEq to retry");
    usleep(80000);
    decodeUntilReady(*decoder, *frames.back().frame, pcm);
    require(countDred(parseUntilReady(*decoder, packets[63], 63 * 960, 2 * 960)) > 0, "the retry rebuilds the gap");
}

static void staleDredFramesAfterReconnect(xpc_endpoint_t live) {
    auto weights = dnnWeights();
    setLabEndpoint(live);
    auto packets = encodeWithDred(*weights, 160);
    auto peers = livePeerCount();
    auto decoder = dredProxy(1, weights);
    auto peer = waitForLivePeer(peers);
    require(peer != nullptr, "the helper accepted the decoder's connection");
    warmUp(*decoder, packets, 60);
    auto old = parseUntilReady(*decoder, packets[63], 63 * 960, 2 * 960);
    auto pieces = countDred(old);
    require(pieces > 0, "DRED frames before the reconnect");
    auto staleBefore = labDredStale();
    auto decodedBefore = labDredDecoded();
    auto failures = labConnectionFailures();
    xpc_connection_cancel(peer);
    require(waitForConnectionFailure(failures), "the decoder saw its connection fail");
    int16_t pcm[5760];
    auto start = now();
    bool reconnected = false;
    for (size_t index = 64; index < 160 && !reconnected; ++index) {
        require(now() - start < 2 * NSEC_PER_SEC, "the decoder reconnects");
        ParseResults frames;
        {
            PlayoutScope scope;
            frames = decoder->ParsePayload(webrtc::Buffer(packets[index].data(), packets[index].size()), uint32_t(index * 960));
        }
        if (frames.empty()) { usleep(10000); continue; }
        std::optional<webrtc::AudioDecoder::EncodedAudioFrame::DecodeResult> decoded;
        {
            PlayoutScope scope;
            decoded = frames.back().frame->Decode(std::span<int16_t>(pcm, 5760));
        }
        reconnected = decoded && decoded->speech_type == webrtc::AudioDecoder::kSpeech;
        if (!reconnected) usleep(10000);
    }
    require(reconnected, "a new helper session decodes");
    for (auto &frame : old) {
        if (frame.priority != webrtc::AudioDecoder::kDredPriority) continue;
        std::optional<webrtc::AudioDecoder::EncodedAudioFrame::DecodeResult> decoded;
        {
            PlayoutScope scope;
            decoded = frame.frame->Decode(std::span<int16_t>(pcm, 5760));
        }
        require(decoded && decoded->speech_type == webrtc::AudioDecoder::kComfortNoise && decoded->num_decoded_samples == dredPieceSamples, "a DRED frame from the previous session is concealed locally");
    }
    require(labDredStale() - staleBefore == pieces, "every stale frame was recognised");
    require(labDredDecoded() == decodedBefore, "no stale frame reached the new session");
    std::printf("    %zu DRED frames from the previous helper session concealed locally, none sent to the new session\n", pieces);
}

static void helperBoundsDredParses() {
    auto weights = dnnWeights();
    auto packets = encodeWithDred(*weights, 120);
    DecoderSession session(1, false, weights);
    for (size_t i = 0; i < 40; ++i) require(session.perform(Operation::decode, packets[i].data(), packets[i].size(), 0).count == 960, "decode");
    std::vector<std::vector<uint32_t>> ids;
    for (size_t i = 40; i < 80; ++i) {
        auto result = session.perform(Operation::dredParse, packets[i].data(), packets[i].size(), 4 * 960);
        require(result.count > 0 && result.count % 3 == 0, "the parse reports DRED pieces");
        std::vector<uint32_t> parse;
        for (int k = 0; k < result.count; k += 3) parse.push_back(uint32_t(uint16_t(result.pcm[k + 1])) | (uint32_t(uint16_t(result.pcm[k + 2])) << 16));
        ids.push_back(parse);
        require(session.heldDredParses() <= DecoderSession::maximumDredParses, "the helper keeps a bounded number of parses");
    }
    require(session.heldDredParses() == DecoderSession::maximumDredParses, "it keeps the newest ones");
    require(session.perform(Operation::dredDecode, nullptr, 0, ids.front().front()).count == -1, "the oldest parse's frames are gone");
    require(session.perform(Operation::dredDecode, nullptr, 0, ids.back().front()).count == int(dredPieceSamples), "the newest parse's frames decode");
    auto before = session.heldDredFrames();
    auto first = session.perform(Operation::dredParse, packets[90].data(), packets[90].size(), 4 * 960);
    auto again = session.perform(Operation::dredParse, packets[90].data(), packets[90].size(), 4 * 960);
    require(first.count > 0 && again.count == first.count, "the same packet parses again");
    auto firstId = uint32_t(uint16_t(first.pcm[1])) | (uint32_t(uint16_t(first.pcm[2])) << 16);
    auto againId = uint32_t(uint16_t(again.pcm[1])) | (uint32_t(uint16_t(again.pcm[2])) << 16);
    require(session.heldDredFrames() <= before + size_t(again.count / 3), "a re-parsed packet replaces its earlier frames");
    require(session.perform(Operation::dredDecode, nullptr, 0, firstId).count == -1, "the superseded frames are freed");
    require(session.perform(Operation::dredDecode, nullptr, 0, againId).count == int(dredPieceSamples), "the new frames decode");
    session.perform(Operation::reset, nullptr, 0, 0);
    require(session.heldDredParses() == 0, "a reset drops every parse");
    std::printf("    helper holds at most %zu DRED parses\n", DecoderSession::maximumDredParses);
}

static std::atomic<int> weightsBootstraps{0};
static std::atomic<int> plainBootstraps{0};
static xpc_connection_t weightsCrashListener;

static xpc_endpoint_t makeWeightsCrashEndpoint() {
    auto queue = dispatch_queue_create("calls.tests.weights-crash", DISPATCH_QUEUE_SERIAL);
    weightsCrashListener = xpc_connection_create(nullptr, queue);
    xpc_connection_set_event_handler(weightsCrashListener, ^(xpc_object_t peer) {
        if (xpc_get_type(peer) != XPC_TYPE_CONNECTION) return;
        auto session = std::make_shared<ServiceSession>();
        auto peerQueue = dispatch_queue_create("calls.tests.weights-crash.peer", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
        xpc_connection_set_target_queue(peer, peerQueue);
        xpc_connection_set_event_handler(peer, ^(xpc_object_t request) {
            if (xpc_get_type(request) != XPC_TYPE_DICTIONARY) { session->stop(); return; }
            auto op = xpc_dictionary_get_string(request, "op");
            if (op && strcmp(op, "audio") == 0 && !xpc_dictionary_get_uint64(request, "operation")) {
                if (xpc_dictionary_get_bool(request, "dred")) {
                    weightsBootstraps.fetch_add(1);
                    xpc_connection_cancel(peer);
                    return;
                }
                plainBootstraps.fetch_add(1);
            }
            auto reply = xpc_dictionary_create_reply(request);
            if (session->hold(request, reply)) return;
            session->process(request, reply);
            if (reply) xpc_connection_send_message(peer, reply);
        });
        xpc_connection_resume(peer);
    });
    xpc_connection_resume(weightsCrashListener);
    return xpc_endpoint_create(weightsCrashListener);
}

static void helperCrashWithWeightsFallsBack(xpc_endpoint_t crash) {
    auto real = dnnWeights();
    std::vector<uint8_t> copy(*real);
    copy.back() ^= 0x5a;
    auto weights = std::make_shared<const std::vector<uint8_t>>(std::move(copy));
    setLabEndpoint(crash);
    auto packets = encodeWithDred(*real, 160);
    auto decoder = dredProxy(1, weights);
    int16_t pcm[5760];
    auto start = now();
    bool decoded = false;
    for (size_t index = 0; index < 160 && !decoded; ++index) {
        require(now() - start < 3 * NSEC_PER_SEC, "the decoder recovers");
        ParseResults frames;
        {
            PlayoutScope scope;
            frames = decoder->ParsePayload(webrtc::Buffer(packets[index].data(), packets[index].size()), uint32_t(index * 960));
        }
        if (frames.empty()) { usleep(10000); continue; }
        std::optional<webrtc::AudioDecoder::EncodedAudioFrame::DecodeResult> result;
        {
            PlayoutScope scope;
            result = frames.back().frame->Decode(std::span<int16_t>(pcm, 5760));
        }
        decoded = result && result->speech_type == webrtc::AudioDecoder::kSpeech;
        if (!decoded) usleep(10000);
    }
    require(decoded, "the helper starts again without the weights and decodes");
    require(weightsBootstraps.load() == 2 && plainBootstraps.load() >= 1, "two starts with the weights, then starts without");
    require(countDred(parseUntilReady(*decoder, packets[150], 150 * 960, 2 * 960)) == 0, "no DRED after the fallback");
    auto next = dredProxy(1, weights);
    warmUp(*next, packets, 2);
    require(weightsBootstraps.load() == 2, "a later decoder does not send the same weights again");
    std::printf("    helper failed while loading the weights: restarted without DRED (%d plain starts)\n", plainBootstraps.load());
}

static std::atomic<int> firstPacketCrashes{0};
static xpc_connection_t firstPacketCrashListener;

static xpc_endpoint_t makeFirstPacketCrashEndpoint() {
    auto queue = dispatch_queue_create("calls.tests.first-packet-crash", DISPATCH_QUEUE_SERIAL);
    firstPacketCrashListener = xpc_connection_create(nullptr, queue);
    xpc_connection_set_event_handler(firstPacketCrashListener, ^(xpc_object_t peer) {
        if (xpc_get_type(peer) != XPC_TYPE_CONNECTION) return;
        auto session = std::make_shared<ServiceSession>();
        auto peerQueue = dispatch_queue_create("calls.tests.first-packet-crash.peer", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
        xpc_connection_set_target_queue(peer, peerQueue);
        xpc_connection_set_event_handler(peer, ^(xpc_object_t request) {
            if (xpc_get_type(request) != XPC_TYPE_DICTIONARY) { session->stop(); return; }
            auto op = xpc_dictionary_get_string(request, "op");
            bool bootstrap = op && strcmp(op, "audio") == 0 && !xpc_dictionary_get_uint64(request, "operation");
            auto reply = xpc_dictionary_create_reply(request);
            if (session->hold(request, reply)) return;
            session->process(request, reply);
            if (reply) xpc_connection_send_message(peer, reply);
            if (bootstrap && xpc_dictionary_get_bool(request, "dred") && firstPacketCrashes.fetch_add(1) == 0) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), peerQueue, ^{ xpc_connection_cancel(peer); });
            }
        });
        xpc_connection_resume(peer);
    });
    xpc_connection_resume(firstPacketCrashListener);
    return xpc_endpoint_create(firstPacketCrashListener);
}

static void firstPacketCrashKeepsDred(xpc_endpoint_t crash) {
    auto weights = dnnWeights();
    setLabEndpoint(crash);
    auto packets = encodeWithDred(*weights, 200);
    auto decoder = dredProxy(1, weights);
    auto failures = labConnectionFailures();
    int16_t pcm[5760];
    size_t index = 0;
    auto start = now();
    while (labConnectionFailures() == failures) {
        require(now() - start < 2 * NSEC_PER_SEC, "the helper dies after it started");
        ParseResults frames;
        {
            PlayoutScope scope;
            frames = decoder->ParsePayload(webrtc::Buffer(packets[index].data(), packets[index].size()), uint32_t(index * 960));
        }
        if (!frames.empty()) {
            PlayoutScope scope;
            frames.back().frame->Decode(std::span<int16_t>(pcm, 5760));
        }
        ++index;
        usleep(10000);
    }
    start = now();
    bool decoded = false;
    for (; index < 150 && !decoded; ++index) {
        require(now() - start < 3 * NSEC_PER_SEC, "the decoder recovers");
        ParseResults frames;
        {
            PlayoutScope scope;
            frames = decoder->ParsePayload(webrtc::Buffer(packets[index].data(), packets[index].size()), uint32_t(index * 960));
        }
        if (frames.empty()) { usleep(10000); continue; }
        std::optional<webrtc::AudioDecoder::EncodedAudioFrame::DecodeResult> result;
        {
            PlayoutScope scope;
            result = frames.back().frame->Decode(std::span<int16_t>(pcm, 5760));
        }
        decoded = result && result->speech_type == webrtc::AudioDecoder::kSpeech;
        if (!decoded) usleep(10000);
    }
    require(decoded, "a new helper decodes");
    for (size_t i = index; i < index + 30; ++i) parseUntilReady(*decoder, packets[i], uint32_t(i * 960), 0);
    require(countDred(parseUntilReady(*decoder, packets[index + 33], uint32_t((index + 33) * 960), 2 * 960)) > 0, "the decoder still rebuilds from DRED");
    require(firstPacketCrashes.load() >= 2, "it started the new helper with the weights again");
    auto next = dredProxy(1, weights);
    warmUp(*next, packets, 60);
    require(countDred(parseUntilReady(*next, packets[63], 63 * 960, 2 * 960)) > 0, "a later decoder keeps DRED");
    std::printf("    helper died after it started with good weights: DRED stays on (%d starts with the weights)\n", firstPacketCrashes.load());
}

enum class Arrival { onTime, stalledReceiveTime, stalledClock };

static uint64_t dredThroughNetEq(xpc_endpoint_t live, Arrival arrival) {
    auto weights = dnnWeights();
    setLabEndpoint(live);
    auto packets = encodeWithDred(*weights, 120);
    webrtc::SimulatedClock clock(0);
    webrtc::NetEq::Config config;
    config.sample_rate_hz = 48000;
    auto factory = wrapFactory(webrtc::CreateAudioDecoderFactory<webrtc::AudioDecoderOpus>(), true, weights);
    auto neteq = webrtc::DefaultNetEqFactory().Create(webrtc::CreateEnvironment(&clock, webrtc::FieldTrials::Create("WebRTC-Audio-OpusDred/Enabled/")), config, factory);
    require(neteq->RegisterPayloadType(111, webrtc::SdpAudioFormat("opus", 48000, 2)), "register opus");
    auto rebuiltBefore = labDredRebuilt();
    auto decodedBefore = labDredDecoded();
    webrtc::RTPHeader header;
    header.payloadType = 111;
    header.ssrc = 4321;
    webrtc::AudioFrame frame;
    for (int tick = 0; tick < 240; ++tick) {
        if (tick % 2 == 0) {
            int index = tick / 2;
            if (index != 60 && index != 61 && index != 62) {
                header.sequenceNumber = uint16_t(index);
                header.timestamp = uint32_t(index * 960);
                std::span<const uint8_t> payload(packets[index].data(), packets[index].size());
                int status = 0;
                if (arrival == Arrival::stalledReceiveTime) {
                    auto received = clock.CurrentTime() + (index >= 63 ? webrtc::TimeDelta::Seconds(2) : webrtc::TimeDelta::Zero());
                    status = neteq->InsertPacket(header, payload, received);
                } else {
                    if (arrival == Arrival::stalledClock && index == 63) clock.AdvanceTimeMilliseconds(2000);
                    status = neteq->InsertPacket(header, payload);
                }
                require(status == 0, "insert");
            }
        }
        clock.AdvanceTimeMilliseconds(10);
        bool muted = false;
        {
            PlayoutScope scope;
            require(neteq->GetAudio(&frame, &muted) == 0, "get audio");
        }
        usleep(2000);
    }
    auto rebuilt = labDredRebuilt() - rebuiltBefore;
    auto decoded = labDredDecoded() - decodedBefore;
    const char *names[] = {"on time", "2 s late by receive time", "2 s late by the clock (no receive time)"};
    std::printf("    NetEq over a 60 ms loss, packet after the loss %s: %llu DRED pieces rebuilt, %llu decoded in the helper\n", names[int(arrival)], (unsigned long long)rebuilt, (unsigned long long)decoded);
    if (arrival == Arrival::onTime) {
        require(rebuilt > 0, "NetEq asked the proxy for DRED over the gap");
        require(decoded > 0, "NetEq played rebuilt pieces");
    } else {
        require(rebuilt == 0, "a loss followed by a stall is not rebuilt");
    }
    return rebuilt;
}

static void bufferAdaptsToBurstyArrivals(xpc_endpoint_t live) {
    setLabEndpoint(live);
    auto packets = encode(320);
    struct Outcome { uint64_t relativeDelay; int targetMs; int preferredMs; uint64_t received; };
    auto run = [&](bool proxied) {
        webrtc::SimulatedClock clock(0);
        webrtc::NetEq::Config config;
        config.sample_rate_hz = 48000;
        auto factory = wrapFactory(webrtc::CreateAudioDecoderFactory<webrtc::AudioDecoderOpus>(), proxied, nullptr);
        auto neteq = webrtc::DefaultNetEqFactory().Create(webrtc::CreateEnvironment(&clock), config, factory);
        require(neteq->RegisterPayloadType(111, webrtc::SdpAudioFormat("opus", 48000, 2)), "register opus");
        webrtc::RTPHeader header;
        header.payloadType = 111;
        header.ssrc = 99;
        webrtc::AudioFrame frame;
        for (int tick = 0; tick < 600; ++tick) {
            if (tick % 10 == 0) {
                for (int k = 0; k < 5; ++k) {
                    int index = tick / 2 + k;
                    header.sequenceNumber = uint16_t(index);
                    header.timestamp = uint32_t(index * 960);
                    neteq->InsertPacket(header, std::span<const uint8_t>(packets[index].data(), packets[index].size()));
                }
            }
            clock.AdvanceTimeMilliseconds(10);
            bool muted = false;
            {
                PlayoutScope scope;
                require(neteq->GetAudio(&frame, &muted) == 0, "get audio");
            }
            usleep(2000);
        }
        auto stats = neteq->GetLifetimeStatistics();
        webrtc::NetEqNetworkStatistics network;
        neteq->NetworkStatistics(&network);
        return Outcome{stats.relative_packet_arrival_delay_ms, int(stats.jitter_buffer_target_delay_ms / std::max<uint64_t>(1, stats.jitter_buffer_emitted_count)), int(network.preferred_buffer_size_ms), stats.jitter_buffer_packets_received};
    };
    auto local = run(false);
    auto proxied = run(true);
    std::printf("    bursts of 5 packets every 100 ms: in-process relative arrival delay %llu ms, target %d ms, preferred buffer %d ms; proxy %llu ms, target %d ms, preferred buffer %d ms\n", (unsigned long long)local.relativeDelay, local.targetMs, local.preferredMs, (unsigned long long)proxied.relativeDelay, proxied.targetMs, proxied.preferredMs);
    require(local.relativeDelay > 0 && local.targetMs > 60, "the in-process decoder's buffer grows for bursts");
    require(proxied.relativeDelay * 10 >= local.relativeDelay * 8, "the proxy's NetEq measures the same arrival delays");
    require(proxied.targetMs * 10 >= local.targetMs * 8 && proxied.preferredMs + 20 >= local.preferredMs, "the proxy's buffer grows as much");
}

static void heldPacketsReplayWithinBounds() {
    auto script = std::make_shared<Script>();
    webrtc::SimulatedClock clock(0);
    webrtc::NetEq::Config config;
    config.sample_rate_hz = 48000;
    auto neteq = webrtc::DefaultNetEqFactory().Create(webrtc::CreateEnvironment(&clock), config, webrtc::make_ref_counted<ScriptedFactory>(script));
    require(neteq->RegisterPayloadType(111, webrtc::SdpAudioFormat("opus", 48000, 2)), "register opus");
    webrtc::RTPHeader header;
    header.ssrc = 1234;
    uint8_t payload[40] = {0x78, 0, 2, 3};
    webrtc::AudioFrame frame;
    bool muted = false;
    auto insert = [&](int index, uint8_t type) {
        header.payloadType = type;
        header.sequenceNumber = uint16_t(index);
        header.timestamp = uint32_t(index * 960);
        payload[1] = uint8_t(index);
        return neteq->InsertPacket(header, std::span<const uint8_t>(payload, sizeof(payload)));
    };
    auto tick = [&] {
        clock.AdvanceTimeMilliseconds(10);
        return neteq->GetAudio(&frame, &muted);
    };
    for (int index = 0; index < 20; ++index) {
        require(insert(index, 111) == 0, "insert");
        require(tick() == 0 && tick() == 0, "get audio");
    }
    require(script->decodes.load() > 10, "playout started");
    script->starting.store(true);
    for (int index = 20; index < 100; ++index) require(insert(index, 111) == 0, "a packet is held while the decoder is away");
    require(insert(100, 99) == 0, "a packet of an unknown payload type is held too");
    for (int i = 0; i < 5; ++i) require(tick() == 0, "get audio while the decoder is away");
    {
        std::lock_guard<std::mutex> lock(script->inspectedMutex);
        script->inspected.clear();
    }
    script->starting.store(false);
    for (int i = 0; i < 20; ++i) require(tick() == 0, "get audio as the held packets replay, one of them failing");
    std::vector<int> inspected;
    {
        std::lock_guard<std::mutex> lock(script->inspectedMutex);
        inspected = script->inspected;
    }
    require(!inspected.empty(), "the held packets replay");
    auto oldest = *std::min_element(inspected.begin(), inspected.end());
    auto newest = *std::max_element(inspected.begin(), inspected.end());
    std::printf("    81 packets held after playout started: replayed %d..%d, the failing one dropped, GetAudio kept going\n", oldest, newest);
    require(oldest >= 51 && newest == 99, "only the newest 50 held packets replay");
    for (int index = 101; index < 110; ++index) {
        require(insert(index, 111) == 0, "insert after the replay");
        require(tick() == 0 && tick() == 0, "get audio after the replay");
    }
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
    xpc_endpoint_t weightsCrash = makeWeightsCrashEndpoint();
    xpc_endpoint_t firstPacketCrash = makeFirstPacketCrashEndpoint();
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
        tests.push_back({"concealment asks the helper only when it makes it", concealmentAsksOnlyWhenTheHelperMakesIt});
        tests.push_back({"NetEq does not count held frames", heldFramesAreNotCounted});
        tests.push_back({"mixer fans out once per tick and survives churn", mixerFansOutOncePerTick});
        tests.push_back({"video deadline scales with pixel count", videoDeadlineScalesWithPixels});
        tests.push_back({"DRED rebuilds a gap in the helper", [live] { dredRebuildsGapInHelper(live, 1); }});
        tests.push_back({"DRED rebuilds a stereo gap in the helper", [live] { dredRebuildsGapInHelper(live, 2); }});
        tests.push_back({"unusable DRED weights leave DRED off", [live] { dredOffWithUnusableWeights(live); }});
        tests.push_back({"DRED follows the call's trial", [live] { dredFollowsTheCallsTrial(live); }});
        tests.push_back({"DRED parse off the playout thread does not wait", [live] { dredParseDoesNotWaitOffPlayout(live); }});
        tests.push_back({"DRED frames from a previous session are concealed", [live] { staleDredFramesAfterReconnect(live); }});
        tests.push_back({"the helper bounds its DRED parses", helperBoundsDredParses});
        tests.push_back({"DRED through NetEq", [live] { dredThroughNetEq(live, Arrival::onTime); }});
        tests.push_back({"no DRED over a loss followed by a stall (receive time)", [live] { dredThroughNetEq(live, Arrival::stalledReceiveTime); }});
        tests.push_back({"no DRED over a loss followed by a stall (clock)", [live] { dredThroughNetEq(live, Arrival::stalledClock); }});
        tests.push_back({"NetEq behind the proxy adapts to bursty arrivals", [live] { bufferAdaptsToBurstyArrivals(live); }});
        tests.push_back({"held packets replay within bounds", heldPacketsReplayWithinBounds});
        tests.push_back({"a helper that fails on the weights restarts without DRED", [weightsCrash] { helperCrashWithWeightsFallsBack(weightsCrash); }});
        tests.push_back({"a helper that dies after it started keeps DRED", [firstPacketCrash] { firstPacketCrashKeepsDred(firstPacketCrash); }});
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
