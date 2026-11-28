#include "../audio/Reconnect.hpp"
#include <cstdio>
#include <functional>
#include <stdexcept>
#include <string>
#include <vector>

using namespace calls::audio;
using Admission = ReconnectGate::Admission;
using Failure = ReconnectGate::Failure;

static constexpr uint64_t ms = 1000000;

static void require(bool value, const char *message) {
    if (!value) throw std::runtime_error(message);
}

struct Decoder {
    bool hasTransport = false;
    uint64_t epoch = 0;
};

static uint64_t simulateDeadHelper(int count, uint64_t duration, ReconnectGate &gate, uint64_t &openedAt) {
    std::vector<Decoder> decoders(count);
    auto initial = gate.snapshot().launches;
    for (auto &decoder : decoders) {
        (void)decoder;
        gate.attach();
    }
    openedAt = 0;
    for (uint64_t now = 0; now <= duration; now += 10 * ms) {
        for (auto &decoder : decoders) {
            if (decoder.hasTransport) {
                decoder.hasTransport = false;
                if (gate.failed(&decoder, decoder.epoch, false, now) == Failure::opened && !openedAt) openedAt = now;
                continue;
            }
            if (gate.admit(&decoder, now, decoder.epoch) == Admission::launch) decoder.hasTransport = true;
        }
    }
    auto launches = gate.snapshot().launches - initial;
    for (auto &decoder : decoders) gate.detach(&decoder);
    return launches;
}

static void oneRoundCountsOnce() {
    ReconnectGate gate;
    int owners[11] = {};
    uint64_t epochs[11];
    for (auto &owner : owners) { (void)owner; gate.attach(); }
    for (int i = 0; i < 11; ++i) require(gate.admit(&owners[i], 0, epochs[i]) == Admission::launch, "healthy gate admits every decoder");
    require(gate.failed(&owners[0], epochs[0], false, 5 * ms) == Failure::backoff, "first failure starts a backoff");
    for (int i = 1; i < 11; ++i) require(gate.failed(&owners[i], epochs[i], false, 5 * ms) == Failure::ignored, "the rest of the round is not counted again");
    auto state = gate.snapshot();
    require(state.failures == 1 && state.exits == 1 && state.retryAt == 55 * ms, "one round is one failure with a 50 ms delay");
    uint64_t epoch = 0;
    for (auto &owner : owners) require(gate.admit(&owner, 50 * ms, epoch) == Admission::wait, "nobody launches during the backoff");
    require(gate.peek(&owners[3], 50 * ms) == Admission::wait, "peek reports the backoff");
}

static void probeAdmitsOthersAfterHandshake() {
    ReconnectGate gate;
    int a = 0, b = 0, c = 0;
    uint64_t ea = 0, eb = 0, ec = 0;
    gate.attach(); gate.attach(); gate.attach();
    gate.admit(&a, 0, ea);
    gate.failed(&a, ea, false, 0);
    require(gate.admit(&b, 100 * ms, eb) == Admission::launch, "first caller after the delay probes");
    require(gate.admit(&c, 100 * ms, ec) == Admission::wait, "others wait for the probe");
    require(gate.admit(&a, 110 * ms, ea) == Admission::wait, "the failed decoder waits too");
    gate.connected(&b, eb);
    require(gate.admit(&c, 120 * ms, ec) == Admission::launch && ec == eb, "a handshake admits everyone in the same round");
    require(gate.snapshot().failures == 1, "failures stay until a connection is stable");
    gate.stable(eb);
    require(gate.snapshot().failures == 0, "a stable connection clears the failures");
}

static void probeFailureEscalates() {
    ReconnectGate gate;
    int a = 0, b = 0;
    uint64_t ea = 0, eb = 0;
    gate.attach(); gate.attach();
    gate.admit(&a, 0, ea);
    gate.failed(&a, ea, false, 0);
    gate.admit(&b, 100 * ms, eb);
    require(gate.failed(&b, eb, false, 120 * ms) == Failure::backoff, "probe failure backs off");
    auto state = gate.snapshot();
    require(state.failures == 2 && state.retryAt == 220 * ms, "second failure doubles the delay");
    require(gate.admit(&a, 320 * ms, ea) == Admission::launch, "probe slot is free after a failed probe");
}

static void connectedThenDeadEscalates() {
    ReconnectGate gate;
    int a = 0;
    uint64_t ea = 0;
    gate.attach();
    gate.admit(&a, 0, ea);
    gate.failed(&a, ea, false, 0);
    gate.admit(&a, 100 * ms, ea);
    gate.connected(&a, ea);
    require(gate.failed(&a, ea, false, 400 * ms) == Failure::backoff && gate.snapshot().failures == 2, "dying before a stable connection escalates");
}

static void stableFailureRestarts() {
    ReconnectGate gate;
    int a = 0;
    uint64_t ea = 0;
    gate.attach();
    for (int i = 0; i < 5; ++i) {
        auto now = uint64_t(i) * 10000 * ms;
        gate.admit(&a, now, ea);
        gate.failed(&a, ea, false, now);
    }
    require(gate.snapshot().failures == 5, "five unstable launches");
    gate.admit(&a, 60000 * ms, ea);
    gate.connected(&a, ea);
    gate.stable(ea);
    gate.admit(&a, 61000 * ms, ea);
    require(gate.failed(&a, ea, true, 61000 * ms) == Failure::backoff && gate.snapshot().failures == 1 && gate.snapshot().exits == 1 && gate.snapshot().retryAt == 61050 * ms, "a failure after a stable connection starts over at 50 ms");
}

static void probeTimeoutReleasesSlot() {
    ReconnectGate gate;
    int a = 0, b = 0;
    uint64_t ea = 0, eb = 0;
    gate.attach(); gate.attach();
    gate.admit(&a, 0, ea);
    gate.failed(&a, ea, false, 0);
    require(gate.admit(&a, 100 * ms, ea) == Admission::launch, "probe");
    require(gate.admit(&b, 2000 * ms, eb) == Admission::wait, "probe still owns the slot");
    require(gate.admit(&b, 2700 * ms, eb) == Admission::launch, "a silent probe loses the slot");
}

static void breakerOpensAndResets() {
    ReconnectGate gate;
    int a = 0;
    uint64_t ea = 0;
    uint64_t now = 0;
    gate.attach();
    std::vector<uint64_t> delays;
    for (int i = 0; i < ReconnectGate::breakerLaunches; ++i) {
        require(gate.admit(&a, now, ea) == Admission::launch, "launch while the breaker is closed");
        auto failure = gate.failed(&a, ea, false, now);
        if (i + 1 < ReconnectGate::breakerLaunches) {
            require(failure == Failure::backoff, "backoff before the breaker");
            delays.push_back((gate.snapshot().retryAt - now) / ms);
            now = gate.snapshot().retryAt;
        } else {
            require(failure == Failure::opened, "breaker opens");
        }
    }
    std::vector<uint64_t> expected = {50, 100, 200, 400, 400, 400, 400};
    require(delays == expected, "50 ms doubling to 400 ms");
    require(gate.admit(&a, now + 3600000 * ms, ea) == Admission::closed && gate.peek(&a, now) == Admission::closed, "breaker stays open for the call");
    gate.detach(&a);
    gate.attach();
    require(gate.admit(&a, now, ea) == Admission::launch && gate.snapshot().failures == 0, "the next call starts closed");
}

static void stallsNeverOpenBreaker() {
    ReconnectGate gate;
    int a = 0;
    uint64_t ea = 0;
    uint64_t now = 0;
    gate.attach();
    for (int i = 0; i < 40; ++i) {
        require(gate.admit(&a, now, ea) == Admission::launch, "a slow helper is always admitted again");
        require(gate.failed(&a, ea, false, now + 2000 * ms, ReconnectGate::Cause::stall) == Failure::backoff, "a stall only backs off");
        now = gate.snapshot().retryAt;
    }
    auto state = gate.snapshot();
    require(!state.open && state.exits == 0 && state.failures == 40 && ReconnectGate::delay(state.failures) == 400 * ms, "40 stalls in a row: no breaker, 400 ms delay");
}

static void exitsOpenBreakerAcrossStalls() {
    ReconnectGate gate;
    int a = 0;
    uint64_t ea = 0;
    uint64_t now = 0;
    gate.attach();
    for (int i = 0; i < ReconnectGate::breakerLaunches - 1; ++i) {
        gate.admit(&a, now, ea);
        require(gate.failed(&a, ea, false, now) == Failure::backoff, "exit backs off");
        now = gate.snapshot().retryAt;
        gate.admit(&a, now, ea);
        require(gate.failed(&a, ea, false, now, ReconnectGate::Cause::stall) == Failure::backoff, "stall backs off");
        now = gate.snapshot().retryAt;
    }
    require(gate.snapshot().exits == ReconnectGate::breakerLaunches - 1 && !gate.snapshot().open, "stalls neither count nor clear helper exits");
    gate.admit(&a, now, ea);
    require(gate.failed(&a, ea, false, now) == Failure::opened, "the eighth exit without a stable connection opens the breaker");
    gate.detach(&a);
    gate.attach();
    for (int i = 0; i < ReconnectGate::breakerLaunches - 1; ++i) {
        gate.admit(&a, now, ea);
        gate.failed(&a, ea, false, now);
        now = gate.snapshot().retryAt;
    }
    gate.admit(&a, now, ea);
    gate.connected(&a, ea);
    gate.stable(ea);
    require(gate.snapshot().exits == 0 && gate.snapshot().failures == 0, "a stable connection clears the exits");
}

static void deadHelperLaunchRate() {
    ReconnectGate gate;
    uint64_t openedAt = 0;
    auto launches3s = simulateDeadHelper(11, 3000 * ms, gate, openedAt);
    require(launches3s == 11 + ReconnectGate::breakerLaunches - 1, "11 decoders and a dead helper: 18 launches in 3 s, then the breaker");
    auto launchesCall = simulateDeadHelper(11, 120000 * ms, gate, openedAt);
    require(launchesCall == 11 + ReconnectGate::breakerLaunches - 1, "a whole call launches the helper 18 times");
    require(openedAt > 1500 * ms && openedAt < 2500 * ms, "breaker opens after about 2 s");
    std::printf("dead helper, 11 decoders: %llu launches in 3 s, %llu in 120 s, breaker open at %.1f s\n", (unsigned long long)launches3s, (unsigned long long)launchesCall, openedAt / 1e9);
}

int main() {
    std::vector<std::pair<const char *, std::function<void()>>> tests = {
        {"one failure round counts once", oneRoundCountsOnce},
        {"probe admits others after its handshake", probeAdmitsOthersAfterHandshake},
        {"probe failure escalates", probeFailureEscalates},
        {"connection that dies before it is stable escalates", connectedThenDeadEscalates},
        {"failure after a stable connection restarts at 50 ms", stableFailureRestarts},
        {"silent probe releases its slot", probeTimeoutReleasesSlot},
        {"breaker opens and resets with the next call", breakerOpensAndResets},
        {"stalls back off but never open the breaker", stallsNeverOpenBreaker},
        {"only helper exits open the breaker", exitsOpenBreakerAcrossStalls},
        {"dead helper launch rate", deadHelperLaunchRate},
    };
    int failed = 0;
    for (auto &test : tests) {
        try {
            test.second();
            std::printf("PASS %s\n", test.first);
        } catch (const std::exception &error) {
            ++failed;
            std::printf("FAIL %s: %s\n", test.first, error.what());
        }
    }
    return failed ? 1 : 0;
}
