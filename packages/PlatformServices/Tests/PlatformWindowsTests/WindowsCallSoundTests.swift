import Dispatch
import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsCallSoundTests: XCTestCase {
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

    private final class FakeSource: WindowsCallSoundSource {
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

    private final class FakeHost: WindowsCallSoundHost {
        static let busy = PlatformCallSoundError.coreAudio("listen twice", -2_147_418_113)
        var build = 19_041
        let failures = Shared<[PlatformCallSoundError]>([])
        let isHeld = Shared(false)
        let attempts = Shared(0)
        let sources = Shared<[FakeSource]>([])

        func open() throws -> WindowsCallSoundSource {
            attempts.change { $0 += 1 }
            _ = isHeld.wait { !$0 }
            if let failure = failures.change({ $0.isEmpty ? nil : $0.removeFirst() }) { throw failure }
            guard sources.value.allSatisfy({ $0.closings.value == 1 }) else { throw Self.busy }
            let source = FakeSource()
            sources.change { $0.append(source) }
            return source
        }
    }

    private final class FakeVoice: WindowsMicrophoneSource {
        let sampleRate: Int
        let replies = Shared<[WindowsMicrophoneReply]>([])
        let closings = Shared(0)
        let reads = Shared(0)
        let allowedReads = Shared(Int.max)
        private let ready: () -> Void

        init(sampleRate: Int, ready: @escaping () -> Void) { (self.sampleRate, self.ready) = (sampleRate, ready) }

        func read() -> WindowsMicrophoneReply {
            let count = reads.change { reads in
                reads += 1
                return reads
            }
            _ = allowedReads.wait { $0 >= count }
            return replies.change { $0.isEmpty ? .nothing : $0.removeFirst() }
        }

        func close() { closings.change { $0 += 1 } }

        func answer(_ reply: WindowsMicrophoneReply) {
            replies.change { $0.append(reply) }
            ready()
        }

        func say(_ samples: [Int16]) {
            answer(.sound(samples.map(UInt16.init(bitPattern:)).flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }))
        }
    }

    private final class FakeMicrophone: WindowsMicrophoneHost {
        var sampleRate = 48_000
        let failure = Shared<WindowsMicrophoneFailure?>(nil)
        let isHeld = Shared(false)
        let attempts = Shared(0)
        let voices = Shared<[FakeVoice]>([])

        func open(endpoint: String?, ready: @escaping () -> Void) -> Result<WindowsMicrophoneSource, WindowsMicrophoneFailure> {
            attempts.change { $0 += 1 }
            _ = isHeld.wait { !$0 }
            if let failure = failure.value { return .failure(failure) }
            let voice = FakeVoice(sampleRate: sampleRate, ready: ready)
            voices.change { $0.append(voice) }
            return .success(voice)
        }
    }

    private let host = FakeHost()
    private let microphone = FakeMicrophone()
    private let queue = DispatchQueue(label: "call")
    private let includesMicrophone = Shared(false)
    private let heard = Shared<[[PlatformCallStream]]>([])

    private lazy var sound = WindowsCallSound(host: host, microphone: microphone)

    private func makeTap() throws -> PlatformCallTap {
        try sound.makeTap(queue: queue, includesMicrophone: { [includesMicrophone] in includesMicrophone.value }, handler: { [heard] streams in
            heard.change { $0.append(streams) }
        })
    }

    private func startedTap(on queue: DispatchQueue = DispatchQueue(label: "another call"), includesMicrophone: Bool = false) throws -> (PlatformCallTap, Shared<[[PlatformCallStream]]>) {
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
        // The handler may still deliver what was played before, so two streams alone do not show that this voice is open: wait for the voice itself.
        while tries < 5_000 {
            let streams = hear(source)
            if microphone.voices.value.count >= count, streams.count == 2 { break }
            tries += 1
            Thread.sleep(forTimeInterval: 0.001)
        }
        XCTAssertEqual(microphone.voices.value.count, count)
        return try XCTUnwrap(microphone.voices.value.last)
    }

    private func say(_ samples: [Int16], to voice: FakeVoice, isOpen: Bool = true) {
        voice.say(samples)
        guard isOpen else {
            _ = voice.replies.wait(seconds: 0.2) { $0.isEmpty }
            return
        }
        voice.answer(.routeChanged)
        XCTAssertTrue(voice.replies.wait { $0.isEmpty })
        voice.answer(.routeChanged)
        XCTAssertTrue(voice.replies.wait { $0.isEmpty })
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

    func testWindowsWithoutProcessLoopbackIsNotSupported() throws {
        for (build, isSupported) in [(0, false), (17_763, false), (19_040, false), (19_041, true), (26_100, true)] {
            host.build = build
            XCTAssertEqual(WindowsCallSound(host: host, microphone: nil).isSupported, isSupported)
        }
        host.build = 19_040
        XCTAssertThrowsError(try makeTap()) { XCTAssertEqual($0 as? PlatformCallSoundError, .unsupported) }
        XCTAssertEqual(host.attempts.value, 0)
    }

    func testThePlatformHandsOutTheCallSoundItWasGiven() {
        let sound = WindowsCallSound(host: host, microphone: nil)
        XCTAssertTrue(Platform.headless(callSound: sound).callSound === sound)
    }

    func testTheSoundOfTheAppArrivesInOrderAsOneStereoStreamOnTheQueue() throws {
        let key = DispatchSpecificKey<Bool>(), onQueue = Shared<[Bool]>([])
        queue.setSpecific(key: key, value: true)
        let tap = try WindowsCallSound(host: host, microphone: nil).makeTap(queue: queue, includesMicrophone: { true }, handler: { [heard] streams in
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

    func testTheMicrophoneIsPaddedAndTrimmedToTheSoundOfTheApp() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        say([Int16](repeating: 16_384, count: 300), to: voice)
        let padded = hear(source)
        XCTAssertEqual(padded.map(\.isRemote), [false, true])
        XCTAssertEqual(padded.map(\.channels), [1, 2])
        XCTAssertEqual(padded.map(\.frameCount), [480, 480])
        XCTAssertEqual(padded.first?.samples, [Float](repeating: 0.5, count: 300) + [Float](repeating: 0, count: 180))
        say((0 ..< 10_000).map(Int16.init), to: voice)
        XCTAssertEqual(hear(source).first?.samples, (0 ..< 480).map { Float($0) / 32_768 })
        XCTAssertEqual(hear(source).first?.samples, (5_200 ..< 5_680).map { Float($0) / 32_768 })
        tap.stop()
    }

    func testAMicrophoneOfAnotherRateKeepsItsPitchAndLevel() throws {
        microphone.sampleRate = 16_000
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        say((0 ..< 1_600).map { Int16(8_192 * sin(2 * Double.pi * 440 * Double($0) / 16_000)) }, to: voice)
        let samples = try XCTUnwrap(hear(source, frames: 4_800).first?.samples)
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
        say([Int16](repeating: 16_384, count: 2_000), to: first)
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
        say([Int16](repeating: 16_384, count: 480), to: voice)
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
        microphone.failure.change { $0 = WindowsMicrophoneFailure(.denied) }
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

    func testAMicrophoneWithAnImpossibleRateIsClosed() throws {
        includesMicrophone.change { $0 = true }
        for (index, rate) in [0, 7_999, 192_001].enumerated() {
            microphone.sampleRate = rate
            let (tap, source) = try started()
            _ = hear(source)
            XCTAssertTrue(microphone.voices.wait { $0.count == index + 1 })
            XCTAssertTrue(microphone.voices.value[index].closings.wait { $0 == 1 })
            XCTAssertEqual(hear(source).map(\.isRemote), [true])
            tap.stop()
        }
    }

    func testALostMicrophoneIsOpenedAgainAfterHalfASecondWithoutItsOldVoice() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        say([Int16](repeating: 16_384, count: 2_000), to: voice)
        voice.answer(.ended(.lost))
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
        for second in 0 ..< 3 { say([Int16](repeating: Int16(second + 1), count: 30_000), to: voice) }
        XCTAssertEqual(hear(source, frames: 48_000).first?.samples, [Float](repeating: 2 / 32_768, count: 18_000) + [Float](repeating: 3 / 32_768, count: 30_000))
        tap.stop()
    }

    func testSpeechFromAMutedMomentNeverLeavesAStalledQueue() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        let count = heard.value.count
        queue.suspend()
        includesMicrophone.change { $0 = false }
        pass(0.5, to: source)
        say([Int16](repeating: 16_384, count: 480), to: voice, isOpen: false)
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
        voice.allowedReads.change { $0 = voice.reads.value }
        voice.answer(.sound([0, 64, 0, 64]))
        let read = voice.reads.value
        includesMicrophone.change { $0 = false }
        XCTAssertEqual(hear(source).map(\.isRemote), [true])
        includesMicrophone.change { $0 = true }
        _ = hear(source)
        let count = heard.value.count
        voice.allowedReads.change { $0 += 1 }
        XCTAssertTrue(voice.reads.wait { $0 > max(read, voice.allowedReads.value) })
        for _ in 0 ..< 5 { _ = hear(source) }
        voice.allowedReads.change { $0 = .max }
        XCTAssertTrue(microphone.voices.wait { $0.count == 2 || $0[0].closings.value == 1 })
        _ = try openedVoice(source, count: 2)
        XCTAssertEqual(voices(Array(heard.value.dropFirst(count))).filter { $0 != 0 }, [])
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
        host.failures.change { $0 = [.coreAudio("listen", -2_004_287_484)] }
        let tap = try makeTap()
        XCTAssertThrowsError(try tap.start()) { XCTAssertEqual($0 as? PlatformCallSoundError, .coreAudio("listen", -2_004_287_484)) }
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
        let taps = try (0 ..< 2_000).map { _ in try makeTap() }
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
        let used = PlatformCallSoundError.coreAudio("start a call tap that was already used", -2_147_483_634)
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
        let tap = try WindowsCallSound(host: host, microphone: nil).makeTap(queue: queue, includesMicrophone: { false }, handler: { _ in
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
        for _ in 0 ..< 100 { _ = try started() }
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
            for _ in 0 ..< 50 {
                do { try startedTap().0.stop() } catch { errors.change { $0.append(error) } }
            }
        }
        XCTAssertEqual(errors.value.compactMap { $0 as? PlatformCallSoundError }, [])
        XCTAssertTrue(host.sources.value.allSatisfy { source in source.closings.wait { $0 == 1 } })
    }

    func testMutedSpeechBehindTheSlowQuestionOfAnotherTapNeverAppears() throws {
        let isHeld = Shared(false), questions = Shared(0)
        let slow = try sound.makeTap(queue: DispatchQueue(label: "slow call"), includesMicrophone: {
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
        say([Int16](repeating: 16_384, count: 480), to: voice)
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

    #if os(Windows)
    private final class QuietTone: PlatformPCMSource {
        private var played = 0

        func render(into bytes: inout [UInt8], count: Int) -> Int {
            for offset in stride(from: 0, to: count, by: 4) {
                let sample = UInt16(bitPattern: Int16((24 * sin(2 * Double.pi * 1_000 * Double(played) / 48_000)).rounded()))
                for channel in [0, 2] {
                    bytes[offset + channel] = UInt8(truncatingIfNeeded: sample)
                    bytes[offset + channel + 1] = UInt8(sample >> 8)
                }
                played += 1
            }
            return count
        }
    }

    func testATapStartsLiveRightAfterAnotherStops() throws {
        try XCTSkipUnless(WindowsCallSound().isSupported, "This Windows has no process loopback")
        guard let output = WindowsAudio().makeOutput(PlatformPCMFormat(sampleRate: 48_000, channels: 2), speed: 1, gain: 1, source: QuietTone()) else { throw XCTSkip("No sound device") }
        output.close()
        for _ in 0 ..< 20 {
            let heard = Shared(0)
            let tap = try WindowsCallSound().makeTap(queue: queue, includesMicrophone: { false }, handler: { _ in heard.change { $0 += 1 } })
            try tap.start()
            XCTAssertTrue(heard.wait { $0 > 0 })
            tap.stop()
        }
    }

    func testAQuietToneOfThisProcessIsHeardLiveByTwoTaps() throws {
        let sound = WindowsCallSound()
        try XCTSkipUnless(sound.isSupported, "This Windows has no process loopback")
        guard let output = WindowsAudio().makeOutput(PlatformPCMFormat(sampleRate: 48_000, channels: 2), speed: 1, gain: 1, source: QuietTone()) else { throw XCTSkip("No sound device") }
        let hearings = [Shared<[[PlatformCallStream]]>([]), Shared([])]
        let taps = try hearings.map { heard in try WindowsCallSound().makeTap(queue: queue, includesMicrophone: { true }, handler: { streams in heard.change { $0.append(streams) } }) }
        try taps.forEach { try $0.start() }
        XCTAssertTrue(output.start())
        for heard in hearings {
            XCTAssertTrue(heard.wait { $0.reduce(0) { $0 + ($1.first?.frameCount ?? 0) } >= 48_000 })
        }
        taps.forEach { $0.stop() }
        output.close()
        for streams in hearings.map({ $0.value.flatMap { $0 } }) {
            XCTAssertTrue(streams.allSatisfy { $0.isRemote && $0.channels == 2 })
            let left = streams.flatMap { stream in stride(from: 0, to: stream.samples.count, by: 2).map { stream.samples[$0] } }
            XCTAssertEqual(level(Array(left.suffix(24_000)), 1_000), 24 / 32_768, accuracy: 6 / 32_768)
            XCTAssertLessThan(level(Array(left.suffix(24_000)), 2_500), 2 / 32_768)
        }
    }
    #endif
}
