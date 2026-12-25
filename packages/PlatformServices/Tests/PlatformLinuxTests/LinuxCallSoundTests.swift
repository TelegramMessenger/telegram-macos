import CallSoundFixtures
import Dispatch
import Foundation
import PlatformLinux
import PlatformServices
import XCTest

extension FakeCallSoundSource: LinuxCallSoundSource {}

final class LinuxCallSoundTests: XCTestCase {
    private final class FakeHost: FakeCallSoundHost, LinuxCallSoundHost {
        var isServed = true

        func open() throws -> LinuxCallSoundSource { try openSource() }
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

    private func voices(_ heard: [[PlatformCallStream]]) -> [Float] { heard.flatMap { $0.filter { !$0.isRemote }.flatMap(\.samples) } }

    private func started() throws -> (PlatformCallTap, FakeCallSoundSource) {
        let tap = try makeTap()
        try tap.start()
        return (tap, try XCTUnwrap(host.sources.value.last))
    }

    private func hear(_ source: FakeCallSoundSource, frames: Int = 480, level: Float = 0.5) -> [PlatformCallStream] {
        let count = heard.value.count
        source.play([Float](repeating: level, count: 2 * frames))
        XCTAssertTrue(heard.wait { $0.count > count })
        return heard.value.last ?? []
    }

    private func openedVoice(_ source: FakeCallSoundSource, count: Int = 1) throws -> FakeVoice {
        includesMicrophone.change { $0 = true }
        var tries = 0
        while tries < 5_000 {
            let streams = hear(source)
            if microphone.voices.value.count >= count, streams.count == 2 { break }
            tries += 1
            Thread.sleep(forTimeInterval: 0.001)
        }
        XCTAssertEqual(microphone.voices.value.count, count)
        return try XCTUnwrap(microphone.voices.value.last)
    }

    private func hearVoice(_ source: FakeCallSoundSource, frames: Int = 480, timeout: Double = 5) -> [PlatformCallStream] {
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
        XCTAssertTrue(source.pass(0.5))
        voice.say([Int16](repeating: 16_384, count: 480))
        let isClosed = voice.closings.wait(seconds: 2) { $0 == 1 }
        includesMicrophone.change { $0 = true }
        for _ in 0 ..< 20 { XCTAssertTrue(source.pass(0.5)) }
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
