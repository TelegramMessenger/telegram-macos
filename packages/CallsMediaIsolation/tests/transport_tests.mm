#include "CallsMediaTransport.hpp"
#include <algorithm>
#include <chrono>
#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <limits>
#include <new>
#include <stdexcept>
#include <sys/mman.h>
#include <sys/wait.h>
#include <thread>
#include <unistd.h>
#include <vector>

using namespace calls::media;

class TransportWaitTimeout : public std::runtime_error {
public:
    TransportWaitTimeout() : std::runtime_error("transport peer timed out") {}
};

static TransportStatus awaitAudioBlock(AudioConsumer &consumer, AudioBlock &block, std::chrono::steady_clock::time_point deadline) {
    TransportStatus status;
    do {
        status = consumer.pop(block);
        if (status == TransportStatus::empty) {
            if (std::chrono::steady_clock::now() >= deadline) throw TransportWaitTimeout();
            std::this_thread::yield();
        }
    } while (status == TransportStatus::empty);
    return status;
}

static TransportStatus awaitAudioSpace(AudioProducer &producer, const AudioBlock &block, std::chrono::steady_clock::time_point deadline) {
    TransportStatus status;
    do {
        status = producer.push(block);
        if (status == TransportStatus::full) {
            if (std::chrono::steady_clock::now() >= deadline) throw TransportWaitTimeout();
            std::this_thread::yield();
        }
    } while (status == TransportStatus::full);
    return status;
}

class ChildProcess {
public:
    explicit ChildProcess(pid_t pid) : pid_(pid) {}
    ~ChildProcess() {
        if (pid_ > 0) {
            kill(pid_, SIGKILL);
            while (waitpid(pid_, nullptr, 0) < 0 && errno == EINTR) {}
        }
    }
    int waitUntil(std::chrono::steady_clock::time_point deadline) {
        int status = 0;
        while (true) {
            pid_t result = waitpid(pid_, &status, WNOHANG);
            if (result == pid_) {
                pid_ = 0;
                return status;
            }
            if (result < 0 && errno != EINTR) throw std::runtime_error("cannot reap transport peer");
            if (std::chrono::steady_clock::now() >= deadline) throw TransportWaitTimeout();
            std::this_thread::yield();
        }
    }
private:
    pid_t pid_;
};

static void require(bool value) {
    if (!value) throw std::runtime_error("requirement failed");
}

static AudioBlock audio(uint64_t sequence, uint32_t channels = 2) {
    AudioBlock block;
    block.generation = 7;
    block.sequence = sequence;
    block.frames = 480;
    block.channels = channels;
    for (size_t index = 0; index < block.frames * channels; ++index) {
        block.samples[index] = static_cast<int16_t>(sequence + index * 31);
    }
    return block;
}

static void verify(const AudioBlock &block, uint64_t sequence, uint32_t channels = 2) {
    auto expected = audio(sequence, channels);
    require(block.generation == 7 && block.sequence == sequence);
    require(block.frames == expected.frames && block.channels == channels);
    require(std::equal(block.samples, block.samples + block.frames * channels, expected.samples));
}

static void deadProducerTimesOut() {
    SharedAudioRing ring;
    initializeAudioRing(ring, 7);
    pid_t child = fork();
    require(child >= 0);
    if (child == 0) _exit(0);
    ChildProcess peer(child);
    int status = peer.waitUntil(std::chrono::steady_clock::now() + std::chrono::seconds(1));
    require(WIFEXITED(status) && WEXITSTATUS(status) == 0);
    AudioConsumer consumer(ring, 7);
    AudioBlock output;
    auto start = std::chrono::steady_clock::now();
    bool timedOut = false;
    try {
        awaitAudioBlock(consumer, output, start + std::chrono::milliseconds(20));
    } catch (const TransportWaitTimeout &) {
        timedOut = true;
    }
    require(timedOut);
    require(std::chrono::steady_clock::now() - start < std::chrono::seconds(1));
}

int main(int argc, char **argv) {
    alarm(30);
    bool requireSurface = argc == 2 && std::strcmp(argv[1], "--require-iosurface") == 0;
    bool probeDeadProducer = argc == 2 && std::strcmp(argv[1], "--probe-dead-producer") == 0;
    if (argc > 2 || (argc == 2 && !requireSurface && !probeDeadProducer)) return 2;
    if (probeDeadProducer) {
        deadProducerTimesOut();
        std::puts("PASS dead_producer_times_out");
        return 0;
    }
    std::vector<std::pair<const char *, std::function<void()>>> tests = {
        {"empty_does_not_touch_output", [] {
            SharedAudioRing ring;
            initializeAudioRing(ring, 7);
            AudioConsumer consumer(ring, 7);
            auto block = audio(55);
            require(consumer.pop(block) == TransportStatus::empty);
            verify(block, 55);
        }},
        {"stereo_and_mono_are_bit_exact", [] {
            SharedAudioRing ring;
            initializeAudioRing(ring, 7);
            AudioProducer producer(ring, 7);
            AudioConsumer consumer(ring, 7);
            for (uint64_t sequence = 1; sequence <= 2; ++sequence) {
                auto input = audio(sequence, static_cast<uint32_t>(sequence));
                AudioBlock output;
                require(producer.push(input) == TransportStatus::ok);
                require(consumer.pop(output) == TransportStatus::ok);
                verify(output, sequence, static_cast<uint32_t>(sequence));
            }
        }},
        {"full_ring_preserves_unread_audio", [] {
            SharedAudioRing ring;
            initializeAudioRing(ring, 7);
            AudioProducer producer(ring, 7);
            AudioConsumer consumer(ring, 7);
            for (uint64_t sequence = 1; sequence <= audioRingSlots; ++sequence) require(producer.push(audio(sequence)) == TransportStatus::ok);
            require(producer.push(audio(audioRingSlots + 1)) == TransportStatus::full);
            for (uint64_t sequence = 1; sequence <= audioRingSlots; ++sequence) {
                AudioBlock output;
                require(consumer.pop(output) == TransportStatus::ok);
                verify(output, sequence);
            }
        }},
        {"wraps_without_reordering", [] {
            SharedAudioRing ring;
            initializeAudioRing(ring, 7);
            AudioProducer producer(ring, 7);
            AudioConsumer consumer(ring, 7);
            for (uint64_t sequence = 1; sequence <= 4096; ++sequence) {
                require(producer.push(audio(sequence)) == TransportStatus::ok);
                AudioBlock output;
                require(consumer.pop(output) == TransportStatus::ok);
                verify(output, sequence);
            }
        }},
        {"packet_pcm_preserves_all_durations_channels_and_wrapping", [] {
            SharedAudioRing ring;
            initializeAudioRing(ring, 7);
            AudioProducer producer(ring, 7);
            AudioConsumer consumer(ring, 7);
            uint64_t sequence = 0;
            for (uint32_t channels : {1, 2}) for (uint32_t frames : {120, 240, 480, 960, 1920, 2880, 5760, 480}) {
                std::vector<int16_t> pcm(frames * channels);
                for (size_t i = 0; i < pcm.size(); ++i) pcm[i] = static_cast<int16_t>(i * 31 + sequence);
                require(producer.pushPcm(pcm.data(), frames, channels) == TransportStatus::ok);
                size_t offset = 0;
                while (offset < pcm.size()) {
                    AudioBlock block;
                    require(consumer.pop(block) == TransportStatus::ok);
                    require(block.sequence == ++sequence && block.generation == 7 && block.channels == channels);
                    require(block.frames == std::min<size_t>(480, (pcm.size() - offset) / channels));
                    require(std::equal(block.samples, block.samples + block.frames * channels, pcm.data() + offset));
                    offset += block.frames * channels;
                }
                AudioBlock output;
                require(consumer.pop(output) == TransportStatus::empty);
            }
        }},
        {"packet_pcm_capacity_failure_publishes_nothing_and_can_retry", [] {
            SharedAudioRing ring;
            initializeAudioRing(ring, 7);
            AudioProducer producer(ring, 7);
            AudioConsumer consumer(ring, 7);
            for (size_t i = 1; i < audioRingSlots; ++i) require(producer.push(audio(i)) == TransportStatus::ok);
            std::vector<int16_t> pcm(960, 1234);
            require(producer.pushPcm(pcm.data(), 960, 1) == TransportStatus::full);
            require(ring.published.load() == audioRingSlots - 1);
            AudioBlock output;
            for (size_t i = 1; i < audioRingSlots; ++i) {
                require(consumer.pop(output) == TransportStatus::ok);
                verify(output, i);
            }
            require(consumer.pop(output) == TransportStatus::empty);
            require(producer.pushPcm(pcm.data(), 960, 1) == TransportStatus::ok);
            for (size_t i = 0; i < 2; ++i) {
                require(consumer.pop(output) == TransportStatus::ok);
                require(output.sequence == audioRingSlots + i && output.frames == 480);
                require(std::all_of(output.samples, output.samples + 480, [](int16_t sample) { return sample == 1234; }));
            }
        }},
        {"packet_pcm_rejects_invalid_input_and_shared_state", [] {
            SharedAudioRing ring;
            initializeAudioRing(ring, 7);
            AudioProducer producer(ring, 7);
            int16_t sample = 0;
            require(producer.pushPcm(nullptr, 480, 1) == TransportStatus::invalid);
            for (auto dimensions : {std::pair<uint32_t,uint32_t>{5761, 1}, {0, 1}, {480, 0}, {480, 3}, {UINT32_MAX, UINT32_MAX}}) {
                require(producer.pushPcm(&sample, dimensions.first, dimensions.second) == TransportStatus::invalid);
            }
            ring.consumed.store(UINT64_MAX);
            require(producer.pushPcm(&sample, 1, 1) == TransportStatus::invalid);
            ring.consumed.store(0);
            ring.generation.store(8);
            require(producer.pushPcm(&sample, 1, 1) == TransportStatus::stale);
            require(ring.published.load() == 0);
        }},
        {"rejects_invalid_pcm_dimensions", [] {
            SharedAudioRing ring;
            initializeAudioRing(ring, 7);
            AudioProducer producer(ring, 7);
            for (const auto dimensions : {std::pair<uint32_t,uint32_t>{481, 2}, {0, 2}, {480, 0}, {480, 3}, {UINT32_MAX, UINT32_MAX}}) {
                auto block = audio(1);
                block.frames = dimensions.first;
                block.channels = dimensions.second;
                require(producer.push(block) == TransportStatus::invalid);
                require(ring.published.load() == 0);
            }
        }},
        {"rejects_wrong_generation_and_sequence", [] {
            SharedAudioRing ring;
            initializeAudioRing(ring, 7);
            AudioProducer producer(ring, 7);
            auto block = audio(1);
            block.generation = 6;
            require(producer.push(block) == TransportStatus::stale);
            require(producer.push(audio(2)) == TransportStatus::stale);
            require(producer.push(audio(1)) == TransportStatus::ok);
            require(producer.push(audio(1)) == TransportStatus::stale);
        }},
        {"rejects_corrupt_published_counter", [] {
            SharedAudioRing ring;
            initializeAudioRing(ring, 7);
            AudioConsumer consumer(ring, 7);
            AudioBlock output;
            ring.published.store(UINT64_MAX);
            require(consumer.pop(output) == TransportStatus::invalid);
            require(ring.consumed.load() == 0);
        }},
        {"rejects_corrupt_consumed_counter", [] {
            SharedAudioRing ring;
            initializeAudioRing(ring, 7);
            AudioProducer producer(ring, 7);
            ring.consumed.store(UINT64_MAX);
            require(producer.push(audio(1)) == TransportStatus::invalid);
        }},
        {"rejects_corrupt_slot_without_touching_output", [] {
            for (int field = 0; field < 4; ++field) {
                SharedAudioRing ring;
                initializeAudioRing(ring, 7);
                AudioProducer producer(ring, 7);
                AudioConsumer consumer(ring, 7);
                require(producer.push(audio(1)) == TransportStatus::ok);
                if (field == 0) ring.slots[0].frames.store(UINT32_MAX);
                if (field == 1) ring.slots[0].channels.store(UINT32_MAX);
                if (field == 2) ring.slots[0].generation.store(8);
                if (field == 3) ring.slots[0].sequence.store(UINT64_MAX);
                auto output = audio(55);
                require(consumer.pop(output) != TransportStatus::ok);
                verify(output, 55);
                require(ring.consumed.load() == 0);
            }
        }},
        {"rejects_corrupt_header", [] {
            for (int field = 0; field < 3; ++field) {
                SharedAudioRing ring;
                initializeAudioRing(ring, 7);
                AudioProducer producer(ring, 7);
                AudioConsumer consumer(ring, 7);
                if (field == 0) ring.magic.store(0);
                if (field == 1) ring.sampleRate.store(44100);
                if (field == 2) ring.generation.store(8);
                AudioBlock output;
                require(producer.push(audio(1)) != TransportStatus::ok);
                require(consumer.pop(output) != TransportStatus::ok);
            }
        }},
        {"shared_ring_survives_fork", [] {
            void *memory = mmap(nullptr, sizeof(SharedAudioRing), PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANON, -1, 0);
            require(memory != MAP_FAILED);
            auto &ring = *new(memory) SharedAudioRing;
            initializeAudioRing(ring, 7);
            pid_t child = fork();
            require(child >= 0);
            if (child == 0) {
                alarm(5);
                AudioProducer producer(ring, 7);
                auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
                try {
                    for (uint64_t sequence = 1; sequence <= 20000; ++sequence) {
                        if (awaitAudioSpace(producer, audio(sequence), deadline) != TransportStatus::ok) _exit(2);
                    }
                } catch (const TransportWaitTimeout &) {
                    _exit(3);
                }
                _exit(0);
            }
            ChildProcess peer(child);
            auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
            AudioConsumer consumer(ring, 7);
            for (uint64_t sequence = 1; sequence <= 20000; ++sequence) {
                AudioBlock output;
                TransportStatus status = awaitAudioBlock(consumer, output, deadline);
                require(status == TransportStatus::ok);
                verify(output, sequence);
            }
            int status = peer.waitUntil(deadline);
            require(WIFEXITED(status) && WEXITSTATUS(status) == 0);
            munmap(memory, sizeof(SharedAudioRing));
        }},
        {"dead_producer_times_out", deadProducerTimesOut},
        {"full_ring_wait_times_out", [] {
            SharedAudioRing ring;
            initializeAudioRing(ring, 7);
            AudioProducer producer(ring, 7);
            for (uint64_t sequence = 1; sequence <= audioRingSlots; ++sequence) require(producer.push(audio(sequence)) == TransportStatus::ok);
            bool timedOut = false;
            auto start = std::chrono::steady_clock::now();
            try {
                awaitAudioSpace(producer, audio(audioRingSlots + 1), start + std::chrono::milliseconds(20));
            } catch (const TransportWaitTimeout &) {
                timedOut = true;
            }
            require(timedOut);
            require(std::chrono::steady_clock::now() - start < std::chrono::seconds(1));
        }},
        {"silent_child_is_killed_and_reaped", [] {
            SharedAudioRing ring;
            initializeAudioRing(ring, 7);
            pid_t child = fork();
            require(child >= 0);
            if (child == 0) {
                alarm(5);
                while (true) pause();
            }
            {
                ChildProcess peer(child);
                AudioConsumer consumer(ring, 7);
                AudioBlock output;
                bool timedOut = false;
                try {
                    awaitAudioBlock(consumer, output, std::chrono::steady_clock::now() + std::chrono::milliseconds(20));
                } catch (const TransportWaitTimeout &) {
                    timedOut = true;
                }
                require(timedOut);
            }
            require(waitpid(child, nullptr, WNOHANG) == -1 && errno == ECHILD);
        }},
        {"surface_rejects_invalid_sizes", [] {
            require(!I420Surface::create(0, 100));
            require(!I420Surface::create(100, 0));
            require(!I420Surface::create(8193, 1));
            require(!I420Surface::create(SIZE_MAX, SIZE_MAX));
        }},
        {"surface_preserves_odd_i420_planes", [] {
            constexpr size_t width = 127;
            constexpr size_t height = 65;
            auto surface = I420Surface::create(width, height);
            require(static_cast<bool>(surface));
            std::vector<uint8_t> source[3], destination[3];
            ConstPlane inputs[3];
            MutablePlane outputs[3];
            for (size_t plane = 0; plane < 3; ++plane) {
                size_t planeWidth = plane ? (width + 1) / 2 : width;
                size_t planeHeight = plane ? (height + 1) / 2 : height;
                size_t stride = planeWidth + 13;
                source[plane].resize(stride * planeHeight, 0);
                destination[plane].resize(stride * planeHeight, 0);
                for (size_t row = 0; row < planeHeight; ++row) for (size_t column = 0; column < planeWidth; ++column) source[plane][row * stride + column] = static_cast<uint8_t>(row * 7 + column * 3 + plane * 11);
                inputs[plane] = {source[plane].data(), stride, source[plane].size()};
                outputs[plane] = {destination[plane].data(), stride, destination[plane].size()};
            }
            require(surface.write(inputs) == TransportStatus::ok);
            require(surface.read(outputs) == TransportStatus::ok);
            for (size_t plane = 0; plane < 3; ++plane) require(source[plane] == destination[plane]);
        }},
        {"surface_transfer_uses_mach_right", [] {
            auto surface = I420Surface::create(128, 64);
            require(static_cast<bool>(surface));
            mach_port_t port = surface.createMachPort();
            require(port != MACH_PORT_NULL);
            auto imported = I420Surface::fromMachPort(port, 128, 64);
            require(static_cast<bool>(imported));
            require(!I420Surface::fromMachPort(port, 256, 64));
            require(imported.width() == 128 && imported.height() == 64);
            require(mach_port_deallocate(mach_task_self(), port) == KERN_SUCCESS);
        }},
        {"surface_rejects_short_and_overflowing_planes", [] {
            auto surface = I420Surface::create(128, 64);
            require(static_cast<bool>(surface));
            uint8_t byte = 0;
            ConstPlane shortPlanes[3] = {{&byte, 128, 1}, {&byte, 64, 1}, {&byte, 64, 1}};
            require(surface.write(shortPlanes) == TransportStatus::invalid);
            shortPlanes[0] = {&byte, SIZE_MAX, SIZE_MAX};
            require(surface.write(shortPlanes) == TransportStatus::invalid);
            MutablePlane outputs[3] = {{&byte, SIZE_MAX, SIZE_MAX}, {&byte, 64, 1}, {&byte, 64, 1}};
            require(surface.read(outputs) == TransportStatus::invalid);
        }}
    };
    size_t passed = 0;
    size_t unavailable = 0;
    bool surfaceAvailable = static_cast<bool>(I420Surface::create(128, 64));
    for (const auto &[name, test] : tests) {
        if (!surfaceAvailable && !requireSurface && (std::strcmp(name, "surface_preserves_odd_i420_planes") == 0 || std::strcmp(name, "surface_transfer_uses_mach_right") == 0 || std::strcmp(name, "surface_rejects_short_and_overflowing_planes") == 0)) {
            ++unavailable;
            std::printf("UNAVAILABLE %s: IOSurfaceCreate refused; signed lab must require it\n", name);
            continue;
        }
        try { test(); ++passed; std::printf("PASS %s\n", name); }
        catch (const std::exception &error) { std::printf("FAIL %s: %s\n", name, error.what()); }
    }
    std::printf("%zu/%zu passed; %zu unavailable\n", passed, tests.size(), unavailable);
    return passed + unavailable == tests.size() ? 0 : 1;
}
