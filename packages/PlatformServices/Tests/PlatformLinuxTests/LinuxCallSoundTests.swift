import CallSoundFixtures
import Dispatch
import Foundation
import PlatformLinux
import PlatformServices
import XCTest

extension FakeCallSoundSource: LinuxCallSoundSource {}

final class LinuxCallSoundTests: XCTestCase, CallSoundChecks {
    final class Host: FakeCallSoundHost, LinuxCallSoundHost {
        var isServed = true

        func open() throws -> LinuxCallSoundSource { try openSource() }
    }

    final class Voice: CallVoice, PlatformObservation {
        let closings = Shared(0)
        let emit: (PlatformMicrophoneEvent) -> Void

        init(_ send: @escaping (PlatformMicrophoneEvent) -> Void) { self.emit = send }

        func lose() { emit(.lost) }
        func cancel() { closings.change { $0 += 1 } }

        func say(_ samples: [Int16]) {
            emit(.sound(samples.map(UInt16.init(bitPattern:)).flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }))
        }
    }

    final class Microphone: CallMicrophone<Voice>, LinuxMicrophoneBus {
        let failure = Shared<PlatformMicrophoneError?>(nil)
        let askedDevices = Shared<[UInt32?]>([])

        func record(device: UInt32?, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation {
            askedDevices.change { $0.append(device) }
            attempts.change { $0 += 1 }
            if let failure = failure.value { throw failure }
            let voice = Voice(handler)
            voices.change { $0.append(voice) }
            return voice
        }
    }

    let host = Host()
    let microphone = Microphone()
    let queue = DispatchQueue(label: "linux-call")
    let includesMicrophone = Shared(false)
    let heard = Shared<[[PlatformCallStream]]>([])

    func record(_ voice: Voice, source: FakeCallSoundSource, queued: Bool) {
        send([Int16](repeating: 16_384, count: queued ? 960 : 2_000), to: voice)
        _ = hearVoice(source)
    }

    func pitchSamples(_ source: FakeCallSoundSource) throws -> [Float] {
        let first = try XCTUnwrap(hearVoice(source).first?.samples)
        return first + (try XCTUnwrap(hear(source, frames: 4_320).first?.samples))
    }

    func muted(_ voice: Voice) { voice.say([Int16](repeating: 16_384, count: 480)) }

    lazy var sound = LinuxCallSound(host: host, microphone: microphone)

    func hearVoice(_ source: FakeCallSoundSource) -> [PlatformCallStream] {
        let end = Date(timeIntervalSinceNow: 5)
        while true {
            let streams = hear(source)
            if let voice = streams.first, !voice.isRemote, voice.samples.contains(where: { $0 != 0 }) {
                return streams
            }
            if Date() >= end { return streams }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    func send(_ samples: [Int16], to voice: Voice) {
        voice.say(samples)
        voice.emit(.routeChanged)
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
        try checkPadding { XCTAssertEqual(microphone.askedDevices.value, [nil]) }
    }

    func testAMicrophoneOfAnotherRateKeepsItsPitchAndLevel() throws { try checkPitch() }

    func testTheMicrophoneIsOpenOnlyWhileTheCallIncludesIt() throws { try checkMicrophoneLifetime() }

    func testMutingAfterAVoiceWasRecordedKeepsItFromTheHandler() throws { try checkQueuedMute() }

    func testARefusedMicrophoneIsAskedForAgainOnlyAfterHalfASecondOfSound() throws {
        microphone.failure.change { $0 = .denied }
        try checkRetry()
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

    func testALostMicrophoneIsOpenedAgainAfterHalfASecondWithoutItsOldVoice() throws { try checkRecovery() }

    func testTheMicrophoneKeepsAtMostOneSecondThatWaits() throws { try checkWaitingSound(retry: true) }

    func testSpeechFromAMutedMomentNeverLeavesAStalledQueue() throws { try checkMutedBacklog() }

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

    func testATapIsUsedOnce() throws { try checkSingleUse(22) }

    func testMutedSpeechBehindTheSlowQuestionOfAnotherTapNeverAppears() throws { try checkSlowTap() }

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
