import Dispatch
import Foundation
import PlatformServices
import XCTest

package protocol CallVoice: AnyObject {
    var closings: Shared<Int> { get }
    func lose()
}

open class CallMicrophone<Voice> {
    package var sampleRate = 48_000
    package let attempts = Shared(0)
    package let voices = Shared<[Voice]>([])

    package init() {}
}

package protocol CallTapChecks: AnyObject {
    associatedtype Host: FakeCallSoundHost
    associatedtype Voice
    associatedtype Microphone: CallMicrophone<Voice>

    var host: Host { get }
    var microphone: Microphone { get }
    var includesMicrophone: Shared<Bool> { get }
    var heard: Shared<[[PlatformCallStream]]> { get }
    func makeTap() throws -> PlatformCallTap
}

package extension CallTapChecks {
    func started() throws -> (PlatformCallTap, FakeCallSoundSource) {
        let tap = try makeTap()
        try tap.start()
        return (tap, try XCTUnwrap(host.sources.value.last))
    }

    func hear(_ source: FakeCallSoundSource, frames: Int = 480, level: Float = 0.5) -> [PlatformCallStream] {
        let count = heard.value.count
        source.play([Float](repeating: level, count: 2 * frames))
        XCTAssertTrue(heard.wait { $0.count > count })
        return heard.value.last ?? []
    }

    func openedVoice(_ source: FakeCallSoundSource, count: Int = 1) throws -> Voice {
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
}

package protocol CallSoundChecks: CallTapChecks where Voice: CallVoice {
    associatedtype Sound: PlatformCallSound
    var sound: Sound { get }
    var queue: DispatchQueue { get }
    func send(_ samples: [Int16], to voice: Voice)
    func record(_ voice: Voice, source: FakeCallSoundSource, queued: Bool)
    func pitchSamples(_ source: FakeCallSoundSource) throws -> [Float]
    func muted(_ voice: Voice)
    func hearVoice(_ source: FakeCallSoundSource) -> [PlatformCallStream]
}

package extension CallSoundChecks {
    func makeTap() throws -> PlatformCallTap {
        try sound.makeTap(queue: queue, includesMicrophone: { [includesMicrophone] in includesMicrophone.value }, handler: { [heard] streams in
            heard.change { $0.append(streams) }
        })
    }

    func voices(_ heard: [[PlatformCallStream]]) -> [Float] { heard.flatMap { $0.filter { !$0.isRemote }.flatMap(\.samples) } }

    func level(_ samples: [Float], _ frequency: Double) -> Double {
        var (real, imaginary) = (0.0, 0.0)
        for (index, sample) in samples.enumerated() {
            let angle = 2 * Double.pi * frequency * Double(index) / 48_000
            real += Double(sample) * cos(angle)
            imaginary += Double(sample) * sin(angle)
        }
        return 2 * (real * real + imaginary * imaginary).squareRoot() / Double(max(1, samples.count))
    }

    func checkPitch() throws {
        microphone.sampleRate = 16_000
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        send((0 ..< 1_600).map { Int16(8_192 * sin(2 * Double.pi * 440 * Double($0) / 16_000)) }, to: voice)
        let samples = try pitchSamples(source)
        XCTAssertEqual(samples.count, 4_800)
        XCTAssertEqual(level(Array(samples[1_200 ..< 3_600]), 440), 0.25, accuracy: 0.01)
        XCTAssertEqual(level(Array(samples[1_200 ..< 3_600]), 1_320), 0, accuracy: 0.01)
        tap.stop()
    }

    func checkPadding(_ checkDevice: () -> Void = {}) throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        checkDevice()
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

    func checkMicrophoneLifetime() throws {
        let (tap, source) = try started()
        for _ in 0 ..< 20 { XCTAssertEqual(hear(source).map(\.isRemote), [true]) }
        XCTAssertEqual(microphone.attempts.value, 0)
        let first = try openedVoice(source)
        record(first, source: source, queued: false)
        includesMicrophone.change { $0 = false }
        XCTAssertEqual(hear(source).map(\.isRemote), [true])
        XCTAssertTrue(first.closings.wait { $0 == 1 })
        let second = try openedVoice(source, count: 2)
        XCTAssertEqual(hear(source).first?.samples, [Float](repeating: 0, count: 480))
        tap.stop()
        XCTAssertTrue(second.closings.wait { $0 == 1 })
        XCTAssertEqual(first.closings.value, 1)
    }

    func checkQueuedMute() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        record(voice, source: source, queued: true)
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

    func checkRetry() throws {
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

    func checkRecovery() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        record(voice, source: source, queued: false)
        voice.lose()
        XCTAssertTrue(voice.closings.wait { $0 == 1 })
        let count = heard.value.count
        XCTAssertFalse(try openedVoice(source, count: 2) === voice)
        XCTAssertGreaterThanOrEqual(heard.value.count - count, 50)
        XCTAssertEqual(voices(Array(heard.value.dropFirst(count))).filter { $0 != 0 }, [])
        XCTAssertEqual(voice.closings.value, 1)
        tap.stop()
    }

    func checkWaitingSound(retry: Bool) throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        func fill() {
            for second in 0 ..< 3 { send([Int16](repeating: Int16(second + 1), count: 30_000), to: voice) }
        }
        fill()
        let expected = [Float](repeating: 2 / 32_768, count: 18_000) + [Float](repeating: 3 / 32_768, count: 30_000)
        let end = Date(timeIntervalSinceNow: 5)
        var actual: [Float] = []
        repeat {
            actual = try XCTUnwrap(hear(source, frames: 48_000).first?.samples)
            if !retry || actual == expected { break }
            fill()
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < end
        XCTAssertEqual(actual, expected)
        tap.stop()
    }

    func checkMutedBacklog() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        let count = heard.value.count
        queue.suspend()
        includesMicrophone.change { $0 = false }
        XCTAssertTrue(source.pass(0.5))
        muted(voice)
        let isClosed = voice.closings.wait(seconds: 2) { $0 == 1 }
        includesMicrophone.change { $0 = true }
        for _ in 0 ..< 20 { XCTAssertTrue(source.pass(0.5)) }
        queue.resume()
        XCTAssertTrue(heard.wait { $0.count >= count + 21 })
        XCTAssertTrue(isClosed)
        XCTAssertEqual(voices(Array(heard.value.dropFirst(count))).filter { $0 != 0 }, [])
        tap.stop()
    }

    func checkSingleUse(_ code: Int32) throws {
        let used = PlatformCallSoundError.coreAudio("start a call tap that was already used", code)
        let (tap, source) = try started()
        XCTAssertThrowsError(try tap.start()) { XCTAssertEqual($0 as? PlatformCallSoundError, used) }
        tap.stop()
        tap.stop()
        XCTAssertThrowsError(try tap.start()) { XCTAssertEqual($0 as? PlatformCallSoundError, used) }
        XCTAssertTrue(source.closings.wait { $0 == 1 })
        XCTAssertEqual(host.attempts.value, 1)
    }

    func checkSlowTap() throws {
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
        send([Int16](repeating: 16_384, count: 480), to: voice)
        Thread.sleep(forTimeInterval: 0.3)
        includesMicrophone.change { $0 = true }
        isHeld.change { $0 = false }
        for _ in 0 ..< 5 { _ = hear(source) }
        XCTAssertTrue(voice.closings.wait { $0 == 1 })
        XCTAssertEqual(voices(Array(heard.value.dropFirst(count))).filter { $0 != 0 }, [])
        [slow, tap].forEach { $0.stop() }
    }
}
