import Dispatch
import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxCallSoundTests: XCTestCase {
    private final class Shared<Value> {
        private let condition = NSCondition()
        private var stored: Value

        init(_ value: Value) { stored = value }

        var value: Value { change { $0 } }

        @discardableResult func change<Result>(_ body: (inout Value) -> Result) -> Result {
            condition.lock()
            defer {
                condition.broadcast()
                condition.unlock()
            }
            return body(&stored)
        }

        func wait(seconds: Double = 20, until isDone: (Value) -> Bool) -> Bool {
            let end = Date(timeIntervalSinceNow: seconds)
            condition.lock()
            defer { condition.unlock() }
            while !isDone(stored) {
                guard condition.wait(until: end) else { return isDone(stored) }
            }
            return true
        }
    }

    private final class FakeSource: LinuxCallSoundSource {
        let chunks = Shared<[[Float]?]>([])
        let closings = Shared(0)
        let isCloseHeld = Shared(false)
        let closeCalls = Shared(0)

        func play(_ sound: [Float]?) { chunks.change { $0.append(sound) } }
        func close() {
            closeCalls.change { $0 += 1 }
            _ = isCloseHeld.wait { !$0 }
            closings.change { $0 += 1 }
        }

        func read() -> [Float]? {
            guard chunks.wait(seconds: 0.01, until: { !$0.isEmpty }) else { return [] }
            return chunks.change { $0.removeFirst() }
        }
    }

    private final class FakeHost: LinuxCallSoundHost {
        static let busy = PlatformCallSoundError.coreAudio("listen twice", 16)
        var isServed = true
        let failures = Shared<[PlatformCallSoundError]>([])
        let isHeld = Shared(false)
        let attempts = Shared(0)
        let sources = Shared<[FakeSource]>([])

        func open() throws -> LinuxCallSoundSource {
            attempts.change { $0 += 1 }
            _ = isHeld.wait { !$0 }
            if let failure = failures.change({ $0.isEmpty ? nil : $0.removeFirst() }) { throw failure }
            guard sources.value.allSatisfy({ $0.closings.value == 1 }) else { throw Self.busy }
            let source = FakeSource()
            sources.change { $0.append(source) }
            return source
        }
    }

    private final class FakeVoice: PlatformObservation {
        let closings = Shared(0)
        let delivered = Shared(0)
        private let send: (PlatformMicrophoneEvent) -> Void

        init(_ send: @escaping (PlatformMicrophoneEvent) -> Void) { self.send = send }

        func cancel() { closings.change { $0 += 1 } }

        func emit(_ event: PlatformMicrophoneEvent) {
            send(event)
            delivered.change { $0 += 1 }
        }

        func say(_ samples: [Int16]) {
            emit(.sound(samples.map(UInt16.init(bitPattern:)).flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }))
        }
    }

    private final class FakeMicrophone: LinuxMicrophoneBus {
        var sampleRate = 48_000
        let failure = Shared<PlatformMicrophoneError?>(nil)
        let isHeld = Shared(false)
        let attempts = Shared(0)
        let voices = Shared<[FakeVoice]>([])
        let askedDevices = Shared<[UInt32?]>([])

        func record(device: UInt32?, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation {
            askedDevices.change { $0.append(device) }
            attempts.change { $0 += 1 }
            _ = isHeld.wait { !$0 }
            if let failure = failure.value { throw failure }
            let voice = FakeVoice(handler)
            voices.change { $0.append(voice) }
            return voice
        }
    }

    private let host = FakeHost()
    private let microphone = FakeMicrophone()
    private let queue = DispatchQueue(label: "linux-call")
    private let includesMicrophone = Shared(false)
    private let heard = Shared<[[PlatformCallStream]]>([])

    private lazy var sound = LinuxCallSound(host: host, microphone: microphone)

    private func makeTap() throws -> PlatformCallTap {
        try sound.makeTap(queue: queue, includesMicrophone: { [includesMicrophone] in includesMicrophone.value }, handler: { [heard] streams in
            heard.change { $0.append(streams) }
        })
    }

    private func startedTap(on queue: DispatchQueue = DispatchQueue(label: "another linux call"), includesMicrophone: Bool = false) throws -> (PlatformCallTap, Shared<[[PlatformCallStream]]>) {
        let heard = Shared<[[PlatformCallStream]]>([])
        let tap = try sound.makeTap(queue: queue, includesMicrophone: { includesMicrophone }, handler: { streams in heard.change { $0.append(streams) } })
        try tap.start()
        return (tap, heard)
    }

    private func pass(_ level: Float, to source: FakeSource) {
        source.play([Float](repeating: level, count: 960))
        source.play([])
        XCTAssertTrue(source.chunks.wait { $0.isEmpty })
        source.play([])
        XCTAssertTrue(source.chunks.wait { $0.isEmpty })
    }

    private func voices(_ heard: [[PlatformCallStream]]) -> [Float] { heard.flatMap { $0.filter { !$0.isRemote }.flatMap(\.samples) } }

    private func started() throws -> (PlatformCallTap, FakeSource) {
        let tap = try makeTap()
        try tap.start()
        return (tap, try XCTUnwrap(host.sources.value.last))
    }

    private func hear(_ source: FakeSource, frames: Int = 480, level: Float = 0.5) -> [PlatformCallStream] {
        let count = heard.value.count
        source.play([Float](repeating: level, count: 2 * frames))
        XCTAssertTrue(heard.wait { $0.count > count })
        return heard.value.last ?? []
    }

    private func openedVoice(_ source: FakeSource, count: Int = 1) throws -> FakeVoice {
        includesMicrophone.change { $0 = true }
        var tries = 0
        while hear(source).count < 2, tries < 5_000 {
            tries += 1
            Thread.sleep(forTimeInterval: 0.001)
        }
        XCTAssertEqual(microphone.voices.value.count, count)
        return try XCTUnwrap(microphone.voices.value.last)
    }

    private func hearVoice(_ source: FakeSource, frames: Int = 480, timeout: Double = 5) -> [PlatformCallStream] {
        let end = Date(timeIntervalSinceNow: timeout)
        while true {
            let streams = hear(source, frames: frames)
            if let voice = streams.first, !voice.isRemote, voice.samples.contains(where: { $0 != 0 }) {
                return streams
            }
            if Date() >= end { return streams }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    private func send(_ samples: [Int16], to voice: FakeVoice) {
        voice.say(samples)
        voice.emit(.routeChanged)
    }

    private func level(_ samples: [Float], _ frequency: Double, sampleRate: Double = 48_000) -> Double {
        var (real, imaginary) = (0.0, 0.0)
        for (index, sample) in samples.enumerated() {
            let angle = 2 * Double.pi * frequency * Double(index) / sampleRate
            real += Double(sample) * cos(angle)
            imaginary += Double(sample) * sin(angle)
        }
        return 2 * (real * real + imaginary * imaginary).squareRoot() / Double(max(1, samples.count))
    }

    func testUnservedSoundServerIsNotSupported() throws {
        host.isServed = false
        XCTAssertFalse(sound.isSupported)
        XCTAssertThrowsError(try makeTap()) { XCTAssertEqual($0 as? PlatformCallSoundError, .unsupported) }
        XCTAssertEqual(host.attempts.value, 0)
        host.isServed = true
        XCTAssertTrue(sound.isSupported)
    }

    func testThePlatformHandsOutTheCallSoundItWasGiven() {
        let callSound = LinuxCallSound(host: host, microphone: nil)
        XCTAssertTrue(Platform.headless(callSound: callSound).callSound === callSound)
        XCTAssertFalse(Platform.headless().callSound.isSupported)
    }

    func testTheSoundOfTheAppArrivesInOrderAsOneStereoStreamOnTheQueue() throws {
        let key = DispatchSpecificKey<Bool>(), onQueue = Shared<[Bool]>([])
        queue.setSpecific(key: key, value: true)
        let tap = try LinuxCallSound(host: host, microphone: nil).makeTap(queue: queue, includesMicrophone: { true }, handler: { [heard] streams in
            onQueue.change { $0.append(DispatchQueue.getSpecific(key: key) == true) }
            heard.change { $0.append(streams) }
        })
        XCTAssertEqual(tap.sampleRate, 48_000)
        try tap.start()
        let source = try XCTUnwrap(host.sources.value.last)
        let chunks = (0 ..< 200).map { [Float](repeating: Float($0) / 200, count: 960) }
        source.play([])
        chunks.forEach(source.play)
        XCTAssertTrue(heard.wait { $0.count == 200 })
        XCTAssertEqual(heard.value, chunks.map { [PlatformCallStream(samples: $0, channels: 2, isRemote: true)] })
        XCTAssertEqual(onQueue.value, [Bool](repeating: true, count: 200))
        tap.stop()
    }

    func testRemoteBufferSanitizesNonFiniteSamplesAndOddTrailingSample() throws {
        let (tap, source) = try started()
        let count = heard.value.count
        source.play([0.25, .nan, -.infinity, .infinity, 0.5])
        XCTAssertTrue(heard.wait { $0.count > count })
        let remote = try XCTUnwrap(heard.value.last?.first)
        XCTAssertTrue(remote.isRemote)
        XCTAssertEqual(remote.channels, 2)
        XCTAssertEqual(remote.frameCount, 2)
        XCTAssertEqual(remote.samples, [0.25, 0, 0, 0])
        tap.stop()
    }

    func testTheMicrophoneIsPaddedAndTrimmedToTheSoundOfTheApp() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        XCTAssertEqual(microphone.askedDevices.value, [nil])
        send([Int16](repeating: 16_384, count: 300), to: voice)
        let padded = hearVoice(source)
        XCTAssertEqual(padded.map(\.isRemote), [false, true])
        XCTAssertEqual(padded.map(\.channels), [1, 2])
        XCTAssertEqual(padded.map(\.frameCount), [480, 480])
        XCTAssertEqual(padded.first?.samples, [Float](repeating: 0.5, count: 300) + [Float](repeating: 0, count: 180))
        send((0 ..< 10_000).map(Int16.init), to: voice)
        XCTAssertEqual(hearVoice(source).first?.samples, (0 ..< 480).map { Float($0) / 32_768 })
        XCTAssertEqual(hear(source).first?.samples, (5_200 ..< 5_680).map { Float($0) / 32_768 })
        tap.stop()
    }

    func testAMicrophoneOfAnotherRateKeepsItsPitchAndLevel() throws {
        microphone.sampleRate = 16_000
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        send((0 ..< 1_600).map { Int16(8_192 * sin(2 * Double.pi * 440 * Double($0) / 16_000)) }, to: voice)
        let first = try XCTUnwrap(hearVoice(source, frames: 480).first?.samples)
        let rest = try XCTUnwrap(hear(source, frames: 4_320).first?.samples)
        let samples = first + rest
        XCTAssertEqual(samples.count, 4_800)
        XCTAssertEqual(level(Array(samples[1_200 ..< 3_600]), 440), 0.25, accuracy: 0.01)
        XCTAssertEqual(level(Array(samples[1_200 ..< 3_600]), 1_320), 0, accuracy: 0.01)
        tap.stop()
    }

    func testTheMicrophoneIsOpenOnlyWhileTheCallIncludesIt() throws {
        let (tap, source) = try started()
        for _ in 0 ..< 20 { XCTAssertEqual(hear(source).map(\.isRemote), [true]) }
        XCTAssertEqual(microphone.attempts.value, 0)
        let first = try openedVoice(source)
        send([Int16](repeating: 16_384, count: 2_000), to: first)
        _ = hearVoice(source)
        includesMicrophone.change { $0 = false }
        XCTAssertEqual(hear(source).map(\.isRemote), [true])
        XCTAssertTrue(first.closings.wait { $0 == 1 })
        let second = try openedVoice(source, count: 2)
        XCTAssertEqual(hear(source).first?.samples, [Float](repeating: 0, count: 480))
        tap.stop()
        XCTAssertTrue(second.closings.wait { $0 == 1 })
        XCTAssertEqual(first.closings.value, 1)
    }

    func testMutingAfterAVoiceWasRecordedKeepsItFromTheHandler() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        send([Int16](repeating: 16_384, count: 960), to: voice)
        _ = hearVoice(source)
        let count = heard.value.count
        queue.suspend()
        source.play([Float](repeating: 0.5, count: 960))
        XCTAssertTrue(source.chunks.wait { $0.isEmpty })
        source.play([])
        XCTAssertTrue(source.chunks.wait { $0.isEmpty })
        includesMicrophone.change { $0 = false }
        queue.resume()
        XCTAssertTrue(heard.wait { $0.count > count })
        XCTAssertEqual(heard.value.last?.map(\.isRemote), [true])
        tap.stop()
    }

    func testTheSoundOfTheAppGoesOnWhileTheMicrophoneIsStillOpening() throws {
        microphone.isHeld.change { $0 = true }
        includesMicrophone.change { $0 = true }
        let (tap, source) = try started()
        _ = hear(source)
        XCTAssertTrue(microphone.attempts.wait { $0 == 1 })
        for _ in 0 ..< 20 { XCTAssertEqual(hear(source).map(\.isRemote), [true]) }
        tap.stop()
        XCTAssertTrue(source.closings.wait { $0 == 1 })
        microphone.isHeld.change { $0 = false }
        XCTAssertTrue(microphone.voices.wait { $0.count == 1 })
        XCTAssertTrue(try XCTUnwrap(microphone.voices.value.first).closings.wait { $0 == 1 })
        XCTAssertEqual(microphone.attempts.value, 1)
    }

    func testARefusedMicrophoneIsAskedForAgainOnlyAfterHalfASecondOfSound() throws {
        microphone.failure.change { $0 = .denied }
        includesMicrophone.change { $0 = true }
        let (tap, source) = try started()
        var chunks = 0
        while microphone.attempts.value < 2, chunks < 5_000 {
            XCTAssertEqual(hear(source).map(\.isRemote), [true])
            chunks += 1
        }
        XCTAssertEqual(microphone.attempts.value, 2)
        XCTAssertGreaterThanOrEqual(chunks, 50)
        tap.stop()
    }

    func testAMicrophoneWithAnImpossibleRateIsRefused() throws {
        includesMicrophone.change { $0 = true }
        for rate in [0, 7_999, 192_001] {
            microphone.sampleRate = rate
            let (tap, source) = try started()
            XCTAssertEqual(hear(source).map(\.isRemote), [true])
            XCTAssertEqual(hear(source).map(\.isRemote), [true])
            XCTAssertEqual(microphone.voices.value.count, 0)
            tap.stop()
        }
    }

    func testALostMicrophoneIsOpenedAgainAfterHalfASecondWithoutItsOldVoice() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        send([Int16](repeating: 16_384, count: 2_000), to: voice)
        _ = hearVoice(source)
        voice.emit(.lost)
        XCTAssertTrue(voice.closings.wait { $0 == 1 })
        let count = heard.value.count
        XCTAssertFalse(try openedVoice(source, count: 2) === voice)
        XCTAssertGreaterThanOrEqual(heard.value.count - count, 50)
        XCTAssertEqual(voices(Array(heard.value.dropFirst(count))).filter { $0 != 0 }, [])
        XCTAssertEqual(voice.closings.value, 1)
        tap.stop()
    }

    func testTheMicrophoneKeepsAtMostOneSecondThatWaits() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        for second in 0 ..< 3 { send([Int16](repeating: Int16(second + 1), count: 30_000), to: voice) }
        let expected = [Float](repeating: 2 / 32_768, count: 18_000) + [Float](repeating: 3 / 32_768, count: 30_000)
        var actual: [Float] = []
        let end = Date(timeIntervalSinceNow: 5)
        while Date() < end {
            actual = try XCTUnwrap(hear(source, frames: 48_000).first?.samples)
            if actual == expected { break }
            for second in 0 ..< 3 { send([Int16](repeating: Int16(second + 1), count: 30_000), to: voice) }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertEqual(actual, expected)
        tap.stop()
    }

    func testSpeechFromAMutedMomentNeverLeavesAStalledQueue() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        let count = heard.value.count
        queue.suspend()
        includesMicrophone.change { $0 = false }
        pass(0.5, to: source)
        voice.say([Int16](repeating: 16_384, count: 480))
        let isClosed = voice.closings.wait(seconds: 2) { $0 == 1 }
        includesMicrophone.change { $0 = true }
        for _ in 0 ..< 20 { pass(0.5, to: source) }
        queue.resume()
        XCTAssertTrue(heard.wait { $0.count >= count + 21 })
        XCTAssertTrue(isClosed)
        XCTAssertEqual(voices(Array(heard.value.dropFirst(count))).filter { $0 != 0 }, [])
        tap.stop()
    }

    func testSpeechBetweenAMuteAndTheCloseNeverAppears() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        includesMicrophone.change { $0 = false }
        XCTAssertEqual(hear(source).map(\.isRemote), [true])
        voice.say([Int16](repeating: 16_384, count: 480))
        let count = heard.value.count
        includesMicrophone.change { $0 = true }
        let next = try openedVoice(source, count: 2)
        XCTAssertFalse(next === voice)
        XCTAssertEqual(voice.closings.value, 1)
        for _ in 0 ..< 5 { _ = hear(source) }
        XCTAssertEqual(voices(Array(heard.value.dropFirst(count))).filter { $0 != 0 }, [])
        tap.stop()
    }

    func testResampledSpeechBeforeMuteNeverLeaksIntoNextUnmutedWindow() throws {
        microphone.sampleRate = 16_000
        let (tap, source) = try started()
        let first = try openedVoice(source)
        send([Int16](repeating: 16_384, count: 800), to: first)
        _ = hearVoice(source)
        includesMicrophone.change { $0 = false }
        XCTAssertEqual(hear(source).map(\.isRemote), [true])
        XCTAssertTrue(first.closings.wait { $0 == 1 })
        let second = try openedVoice(source, count: 2)
        send([Int16](repeating: 0, count: 1_600), to: second)
        send([Int16](repeating: 16_384, count: 400), to: second)
        let end = Date(timeIntervalSinceNow: 5)
        var collected: [Float] = []
        while Date() < end {
            let chunk = try XCTUnwrap(hear(source, frames: 480).first?.samples)
            if let marker = chunk.firstIndex(where: { $0 > 0.25 }) {
                collected.append(contentsOf: chunk.prefix(marker))
                break
            }
            collected.append(contentsOf: chunk)
            Thread.sleep(forTimeInterval: 0.002)
        }
        XCTAssertGreaterThanOrEqual(collected.count, 3_600)
        XCTAssertEqual(collected.prefix(3_600).filter { $0 != 0 }, [])
        tap.stop()
    }

    func testALostDeviceIsOpenedAgainAfterAPause() throws {
        let (tap, source) = try started()
        _ = hear(source)
        host.failures.change { $0 = [.coreAudio("open", -1), .coreAudio("open", -2)] }
        let start = Date()
        source.play(nil)
        XCTAssertTrue(host.sources.wait { $0.count == 2 })
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 0.5)
        XCTAssertEqual(host.attempts.value, 4)
        XCTAssertEqual(source.closings.value, 1)
        XCTAssertEqual(hear(try XCTUnwrap(host.sources.value.last), level: 0.25), [PlatformCallStream(samples: [Float](repeating: 0.25, count: 960), channels: 2, isRemote: true)])
        tap.stop()
    }

    func testThePauseGrowsUntilSoundArrives() throws {
        let (tap, _) = try started()
        func secondsToOpenAgain() throws -> Double {
            Thread.sleep(forTimeInterval: 0.05)
            let count = host.sources.value.count, start = Date()
            try XCTUnwrap(host.sources.value.last).play(nil)
            XCTAssertTrue(host.sources.wait { $0.count == count + 1 })
            return Date().timeIntervalSince(start)
        }
        _ = try secondsToOpenAgain()
        _ = try secondsToOpenAgain()
        XCTAssertGreaterThan(try secondsToOpenAgain(), 0.75)
        let lost = try XCTUnwrap(host.sources.value.last)
        lost.play(nil)
        XCTAssertTrue(lost.closings.wait { $0 == 1 })
        Thread.sleep(forTimeInterval: 0.05)
        let start = Date()
        let (other, _) = try startedTap()
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.2)
        _ = hear(try XCTUnwrap(host.sources.value.last))
        XCTAssertLessThan(try secondsToOpenAgain(), 1.2)
        [tap, other].forEach { $0.stop() }
    }

    func testStoppingEndsTheSearchForALostDevice() throws {
        let (tap, source) = try started()
        host.failures.change { $0 = [PlatformCallSoundError](repeating: .coreAudio("open", -1), count: 1_000) }
        source.play(nil)
        XCTAssertTrue(host.attempts.wait { $0 == 2 })
        tap.stop()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertLessThanOrEqual(host.attempts.value, 3)
    }

    func testAStartThatFailsThrowsTheErrorOfTheDevice() throws {
        host.failures.change { $0 = [.coreAudio("listen", 2)] }
        let tap = try makeTap()
        XCTAssertThrowsError(try tap.start()) { XCTAssertEqual($0 as? PlatformCallSoundError, .coreAudio("listen", 2)) }
        tap.stop()
        XCTAssertEqual(host.attempts.value, 1)
    }

    func testStopEndsAStartThatStillWaits() throws {
        host.isHeld.change { $0 = true }
        let tap = try makeTap(), isStarted = Shared(false)
        DispatchQueue.global().async {
            do { try tap.start() } catch { XCTFail(String(describing: error)) }
            isStarted.change { $0 = true }
        }
        XCTAssertTrue(host.attempts.wait { $0 == 1 })
        tap.stop()
        XCTAssertTrue(isStarted.wait(seconds: 2) { $0 })
        host.isHeld.change { $0 = false }
        XCTAssertTrue(host.sources.wait { $0.count == 1 })
        XCTAssertTrue(host.sources.value[0].closings.wait { $0 == 1 })
        XCTAssertEqual(host.attempts.value, 1)
    }

    func testAStopBesideAStartLeavesNothingOpen() throws {
        let taps = try (0 ..< 500).map { _ in try makeTap() }
        for tap in taps {
            DispatchQueue.concurrentPerform(iterations: 2) { index in
                if index == 0 { try? tap.start() } else { tap.stop() }
            }
        }
        withExtendedLifetime(taps) {
            XCTAssertTrue(host.sources.value.allSatisfy { source in source.closings.wait(seconds: 2) { $0 == 1 } })
        }
    }

    func testATapIsUsedOnce() throws {
        let used = PlatformCallSoundError.coreAudio("start a call tap that was already used", 22)
        let (tap, source) = try started()
        XCTAssertThrowsError(try tap.start()) { XCTAssertEqual($0 as? PlatformCallSoundError, used) }
        tap.stop()
        tap.stop()
        XCTAssertThrowsError(try tap.start()) { XCTAssertEqual($0 as? PlatformCallSoundError, used) }
        XCTAssertTrue(source.closings.wait { $0 == 1 })
        XCTAssertEqual(host.attempts.value, 1)
    }

    func testStopInsideTheHandlerIsTheLastSound() throws {
        let holder = Shared<PlatformCallTap?>(nil), calls = Shared(0)
        let tap = try sound.makeTap(queue: queue, includesMicrophone: { true }, handler: { _ in
            holder.value?.stop()
            calls.change { $0 += 1 }
        })
        holder.change { $0 = tap }
        try tap.start()
        let source = try XCTUnwrap(host.sources.value.last)
        for _ in 0 ..< 10 { source.play([Float](repeating: 0.5, count: 960)) }
        XCTAssertTrue(source.closings.wait { $0 == 1 })
        queue.sync {}
        XCTAssertEqual(calls.value, 1)
        XCTAssertTrue(microphone.voices.value.allSatisfy { voice in voice.closings.wait { $0 == 1 } })
        holder.change { $0 = nil }
    }

    func testStopInsideTheQuestionKeepsTheSoundFromTheHandler() throws {
        let key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        for stopsOnQueue in [false, true] {
            let holder = Shared<PlatformCallTap?>(nil), attempts = microphone.attempts.value
            let tap = try sound.makeTap(queue: queue, includesMicrophone: {
                if (DispatchQueue.getSpecific(key: key) == true) == stopsOnQueue { holder.value?.stop() }
                return true
            }, handler: { [heard] streams in heard.change { $0.append(streams) } })
            holder.change { $0 = tap }
            try tap.start()
            let source = try XCTUnwrap(host.sources.value.last)
            source.play([Float](repeating: 0.5, count: 960))
            XCTAssertTrue(source.closings.wait { $0 == 1 })
            queue.sync {}
            XCTAssertEqual(heard.value, [])
            if !stopsOnQueue { XCTAssertEqual(microphone.attempts.value, attempts) }
            holder.change { $0 = nil }
        }
    }

    func testStopOnTheQueueDropsTheSoundThatWaits() throws {
        let key = DispatchSpecificKey<Bool>(), questionsOnQueue = Shared(0)
        queue.setSpecific(key: key, value: true)
        let tap = try sound.makeTap(queue: queue, includesMicrophone: {
            if DispatchQueue.getSpecific(key: key) == true { questionsOnQueue.change { $0 += 1 } }
            return true
        }, handler: { [heard] streams in heard.change { $0.append(streams) } })
        try tap.start()
        let source = try XCTUnwrap(host.sources.value.last)
        queue.suspend()
        queue.async { tap.stop() }
        for _ in 0 ..< 10 { pass(0.5, to: source) }
        queue.resume()
        XCTAssertTrue(source.closings.wait { $0 == 1 })
        queue.sync {}
        XCTAssertEqual(heard.value, [])
        XCTAssertEqual(questionsOnQueue.value, 0)
    }

    func testStopWaitsForTheHandlerThatRuns() throws {
        let steps = Shared<[String]>([])
        let tap = try LinuxCallSound(host: host, microphone: nil).makeTap(queue: queue, includesMicrophone: { false }, handler: { _ in
            steps.change { $0.append("begins") }
            Thread.sleep(forTimeInterval: 0.1)
            steps.change { $0.append("ends") }
        })
        try tap.start()
        try XCTUnwrap(host.sources.value.last).play([Float](repeating: 0.5, count: 960))
        XCTAssertTrue(steps.wait { $0 == ["begins"] })
        tap.stop()
        steps.change { $0.append("stopped") }
        queue.sync {}
        XCTAssertEqual(steps.value, ["begins", "ends", "stopped"])
    }

    func testAReleasedTapStopsAndClosesItsDevices() throws {
        var (tap, source): (PlatformCallTap?, FakeSource) = try started()
        let voice = try openedVoice(source)
        let count = heard.value.count
        XCTAssertNotNil(tap)
        tap = nil
        source.play([Float](repeating: 0.5, count: 960))
        XCTAssertTrue(source.closings.wait { $0 == 1 })
        XCTAssertTrue(voice.closings.wait { $0 == 1 })
        queue.sync {}
        XCTAssertEqual(heard.value.count, count)
        for _ in 0 ..< 50 { _ = try started() }
        XCTAssertTrue(host.sources.value.allSatisfy { source in source.closings.wait { $0 == 1 } })
    }

    func testTwoTapsShareOneSourceUntilTheLastOneStops() throws {
        let (first, source) = try started()
        _ = hear(source, level: 0.125)
        let (second, later) = try startedTap()
        let both = hear(source, level: 0.25)
        XCTAssertTrue(later.wait { $0.count == 1 })
        XCTAssertEqual(later.value, [both])
        first.stop()
        let count = heard.value.count
        pass(0.5, to: source)
        XCTAssertTrue(later.wait { $0.count == 2 })
        XCTAssertEqual(heard.value.count, count)
        XCTAssertEqual(source.closings.value, 0)
        second.stop()
        XCTAssertTrue(source.closings.wait { $0 == 1 })
        XCTAssertEqual(host.attempts.value, 1)
    }

    func testMuteIsAMatterOfEachTap() throws {
        let (muted, source) = try started()
        let (speaking, heardWithVoice) = try startedTap(includesMicrophone: true)
        for _ in 0 ..< 5_000 {
            guard heardWithVoice.value.last?.count != 2 else { break }
            _ = hear(source)
        }
        XCTAssertEqual(heardWithVoice.value.last?.map(\.isRemote), [false, true])
        XCTAssertTrue(heard.value.allSatisfy { $0.map(\.isRemote) == [true] })
        XCTAssertEqual(microphone.attempts.value, 1)
        muted.stop()
        speaking.stop()
    }

    func testAStalledQueueHoldsOnlyItsOwnTap() throws {
        let stalled = DispatchQueue(label: "stalled")
        let (first, late) = try startedTap(on: stalled)
        let (second, source) = try started()
        stalled.suspend()
        for _ in 0 ..< 600 { _ = hear(source) }
        XCTAssertEqual(late.value.count, 0)
        stalled.resume()
        XCTAssertTrue(late.wait { $0.count == 500 })
        first.stop()
        second.stop()
    }

    func testALostDeviceReturnsForEveryTapAndRefusesANewOneMeanwhile() throws {
        let (first, source) = try started()
        let (second, other) = try startedTap()
        host.failures.change { $0 = [PlatformCallSoundError](repeating: .coreAudio("listen", -5), count: 1_000) }
        source.play(nil)
        XCTAssertTrue(host.attempts.wait { $0 >= 2 })
        XCTAssertThrowsError(try startedTap()) { XCTAssertEqual($0 as? PlatformCallSoundError, .coreAudio("listen", -5)) }
        host.failures.change { $0 = [] }
        XCTAssertTrue(host.sources.wait { $0.count == 2 })
        _ = hear(try XCTUnwrap(host.sources.value.last))
        XCTAssertTrue(other.wait { $0.count == 1 })
        first.stop()
        second.stop()
    }

    func testTheMicrophoneClosesWhileTheDeviceIsLost() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        host.failures.change { $0 = [PlatformCallSoundError](repeating: .coreAudio("listen", -5), count: 1_000) }
        source.play(nil)
        XCTAssertTrue(voice.closings.wait { $0 == 1 })
        tap.stop()
    }

    func testAPauseFollowsOnlyALoss() throws {
        let start = Date()
        for _ in 0 ..< 20 {
            let (tap, source) = try started()
            tap.stop()
            XCTAssertTrue(source.closings.wait { $0 == 1 })
        }
        XCTAssertEqual(host.attempts.value, 20)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testTapsThatStartAndStopTogetherNeverOpenTwoSources() throws {
        let errors = Shared<[Error]>([])
        XCTAssertTrue(sound.isSupported)
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            for _ in 0 ..< 40 {
                do { try startedTap().0.stop() } catch { errors.change { $0.append(error) } }
            }
        }
        XCTAssertEqual(errors.value.compactMap { $0 as? PlatformCallSoundError }, [])
        XCTAssertTrue(host.sources.value.allSatisfy { source in source.closings.wait { $0 == 1 } })
    }

    func testMutedSpeechBehindTheSlowQuestionOfAnotherTapNeverAppears() throws {
        let isHeld = Shared(false), questions = Shared(0)
        let slow = try sound.makeTap(queue: DispatchQueue(label: "slow linux call"), includesMicrophone: {
            questions.change { $0 += 1 }
            _ = isHeld.wait { !$0 }
            return false
        }, handler: { _ in })
        try slow.start()
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        isHeld.change { $0 = true }
        let asked = questions.value
        XCTAssertTrue(questions.wait { $0 > asked })
        let count = heard.value.count
        includesMicrophone.change { $0 = false }
        send([Int16](repeating: 16_384, count: 480), to: voice)
        Thread.sleep(forTimeInterval: 0.3)
        includesMicrophone.change { $0 = true }
        isHeld.change { $0 = false }
        for _ in 0 ..< 5 { _ = hear(source) }
        XCTAssertTrue(voice.closings.wait { $0 == 1 })
        XCTAssertEqual(voices(Array(heard.value.dropFirst(count))).filter { $0 != 0 }, [])
        [slow, tap].forEach { $0.stop() }
    }

    func testAStartWaitsForASourceThatIsStillClosing() throws {
        let (tap, source) = try started()
        source.isCloseHeld.change { $0 = true }
        tap.stop()
        XCTAssertTrue(source.closeCalls.wait { $0 == 1 })
        let results = Shared<[Bool]>([])
        DispatchQueue.global().async { [self] in
            let next = try? startedTap()
            results.change { $0.append(next != nil) }
            next?.0.stop()
        }
        XCTAssertFalse(results.wait(seconds: 0.3) { !$0.isEmpty })
        source.isCloseHeld.change { $0 = false }
        XCTAssertTrue(results.wait { $0 == [true] })
        XCTAssertEqual(host.attempts.value, 2)
    }

    func testATapStartsWhileTheQuestionOfAnotherWaits() throws {
        let isHeld = Shared(false), questions = Shared(0), isStarted = Shared(false)
        let first = try sound.makeTap(queue: queue, includesMicrophone: {
            questions.change { $0 += 1 }
            _ = isHeld.wait { !$0 }
            return false
        }, handler: { _ in })
        try first.start()
        isHeld.change { $0 = true }
        let count = questions.value
        XCTAssertTrue(questions.wait { $0 > count })
        DispatchQueue.global().async { [self] in
            guard let (second, _) = try? startedTap() else { return }
            isStarted.change { $0 = true }
            second.stop()
        }
        XCTAssertTrue(isStarted.wait(seconds: 2) { $0 })
        isHeld.change { $0 = false }
        first.stop()
    }

    func testABlockedQueueKeepsAtMostFiveSecondsOfSound() throws {
        let (tap, source) = try started()
        queue.suspend()
        for _ in 0 ..< 700 { source.play([Float](repeating: 0.5, count: 960)) }
        source.play([])
        XCTAssertTrue(source.chunks.wait { $0.isEmpty })
        queue.resume()
        queue.sync {}
        XCTAssertEqual(heard.value.count, 500)
        XCTAssertEqual(hear(source).count, 1)
        tap.stop()
    }

    func testNativeHostMapsStatusCodesAllocatesDistinctIDsAndClosesIdempotently() throws {
        var served = false
        var openStatus: Int32 = 0
        var openedIDs: [UInt32] = []
        var closedIDs: [UInt32] = []
        var reads: [[Float]?] = [[0.25, -0.5, 0.75, -0.25], [], nil]

        let native = LinuxNativeCallSound(
            served: { served },
            open: { id in
                openedIDs.append(id)
                return openStatus
            },
            read: { _, buffer, _ in
                guard !reads.isEmpty, let next = reads.removeFirst() else { return -1 }
                for (index, sample) in next.enumerated() { buffer[index] = sample }
                return next.count / 2
            },
            close: { closedIDs.append($0) }
        )

        let callSound = LinuxCallSound(native: native, microphone: nil)
        XCTAssertFalse(callSound.isSupported)
        served = true
        XCTAssertTrue(callSound.isSupported)

        let nativeHost = LinuxNativeCallSoundHost(native: native)
        openStatus = 1
        XCTAssertThrowsError(try nativeHost.open()) {
            XCTAssertEqual($0 as? PlatformCallSoundError, .coreAudio("listen to the sound of this app", 1))
        }
        XCTAssertEqual(closedIDs, openedIDs)

        openStatus = 0
        let first = try nativeHost.open()
        let second = try nativeHost.open()
        XCTAssertEqual(openedIDs.count, 3)
        XCTAssertEqual(Set(openedIDs).count, 3)
        XCTAssertEqual(first.read(), [0.25, -0.5, 0.75, -0.25])
        XCTAssertEqual(first.read(), [])
        XCTAssertNil(first.read())
        first.close()
        first.close()
        XCTAssertNil(first.read())
        second.close()
        XCTAssertEqual(closedIDs.count, 3)
    }
}
