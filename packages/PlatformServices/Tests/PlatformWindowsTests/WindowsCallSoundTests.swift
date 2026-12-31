import CallSoundFixtures
import Dispatch
import Foundation
import PlatformServices
import PlatformWindows
import XCTest

extension FakeCallSoundSource: WindowsCallSoundSource {}

final class WindowsCallSoundTests: XCTestCase, CallSoundChecks {
    final class Host: FakeCallSoundHost, WindowsCallSoundHost {
        var build = 19_041

        func open() throws -> WindowsCallSoundSource { try openSource() }
    }

    final class Voice: CallVoice, WindowsMicrophoneSource {
        let sampleRate: Int
        let replies = Shared<[WindowsMicrophoneReply]>([])
        let closings = Shared(0)
        let onClose = Shared<(() -> Void)?>(nil)
        let reads = Shared(0)
        let allowedReads = Shared(Int.max)
        private let ready: () -> Void

        init(sampleRate: Int, ready: @escaping () -> Void) { (self.sampleRate, self.ready) = (sampleRate, ready) }

        func read() -> WindowsMicrophoneReply {
            reads.change { $0 += 1 }
            _ = allowedReads.wait { [count = reads.value] in $0 >= count }
            return replies.change { $0.isEmpty ? .nothing : $0.removeFirst() }
        }

        func lose() { answer(.ended(.lost)) }
        func close() {
            onClose.value?()
            closings.change { $0 += 1 }
        }

        func answer(_ reply: WindowsMicrophoneReply) {
            replies.change { $0.append(reply) }
            ready()
        }

        func say(_ samples: [Int16]) {
            answer(.sound(samples.map(UInt16.init(bitPattern:)).flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }))
        }
    }

    final class Microphone: CallMicrophone<Voice>, WindowsMicrophoneHost {
        let failure = Shared<WindowsMicrophoneFailure?>(nil)

        func open(endpoint: String?, ready: @escaping () -> Void) -> Result<WindowsMicrophoneSource, WindowsMicrophoneFailure> {
            attempts.change { $0 += 1 }
            if let failure = failure.value { return .failure(failure) }
            let voice = Voice(sampleRate: sampleRate, ready: ready)
            voices.change { $0.append(voice) }
            return .success(voice)
        }
    }

    let host = Host()
    let microphone = Microphone()
    let queue = DispatchQueue(label: "call")
    let includesMicrophone = Shared(false)
    let heard = Shared<[[PlatformCallStream]]>([])

    func record(_ voice: Voice, source: FakeCallSoundSource, queued: Bool) {
        send([Int16](repeating: 16_384, count: queued ? 480 : 2_000), to: voice)
    }

    func pitchSamples(_ source: FakeCallSoundSource) throws -> [Float] {
        try XCTUnwrap(hear(source, frames: 4_800).first?.samples)
    }

    func muted(_ voice: Voice) {
        voice.say([Int16](repeating: 16_384, count: 480))
        _ = voice.replies.wait(seconds: 0.2) { $0.isEmpty }
    }

    func hearVoice(_ source: FakeCallSoundSource) -> [PlatformCallStream] { hear(source) }

    lazy var sound = WindowsCallSound(host: host, microphone: microphone)

    func send(_ samples: [Int16], to voice: Voice) {
        voice.say(samples)
        voice.answer(.routeChanged)
        XCTAssertTrue(voice.replies.wait { $0.isEmpty })
        voice.answer(.routeChanged)
        XCTAssertTrue(voice.replies.wait { $0.isEmpty })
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

    func testACallRecordsThroughTheCaptureDevicesAndALostOrRefusedMicrophoneEndsAsBefore() throws {
        let input = HeadlessMicrophoneInput(uniqueID: "built-in"), devices = HeadlessCaptureDevices(microphones: [input])
        sound = WindowsCallSound(host: host, devices: devices)
        includesMicrophone.change { $0 = true }
        let (tap, source) = try started()
        func streams(_ count: Int) -> [PlatformCallStream] {
            for _ in 0 ..< 5_000 {
                let streams = hear(source)
                if streams.count == count { return streams }
                Thread.sleep(forTimeInterval: 0.001)
            }
            return []
        }
        XCTAssertEqual(streams(2).map(\.isRemote), [false, true])
        devices.opened.first?.playTone(seconds: 0.01)
        XCTAssertEqual(hear(source).first?.samples.contains { $0 != 0 }, true)
        devices.unplug("built-in")
        XCTAssertEqual(streams(1).map(\.isRemote), [true])
        (devices.isMicrophoneDenied, devices.microphones) = (true, [input])
        for _ in 0 ..< 100 { XCTAssertEqual(hear(source).map(\.isRemote), [true]) }
        devices.isMicrophoneDenied = false
        XCTAssertEqual(streams(2).map(\.isRemote), [false, true])
        XCTAssertEqual(devices.opened.map(\.isStopped), [true, false])
        tap.stop()
    }

    func testThePlatformHandsOutTheCallSoundItWasGiven() {
        let sound = WindowsCallSound(host: host, microphone: nil)
        XCTAssertTrue(Platform.headless(callSound: sound).callSound === sound)
    }

    func testTheMicrophoneIsPaddedAndTrimmedToTheSoundOfTheApp() throws { try checkPadding() }

    func testAMicrophoneOfAnotherRateKeepsItsPitchAndLevel() throws { try checkPitch() }

    func testTheMicrophoneIsOpenOnlyWhileTheCallIncludesIt() throws { try checkMicrophoneLifetime() }

    func testMutingAfterAVoiceWasRecordedKeepsItFromTheHandler() throws { try checkQueuedMute() }

    func testARefusedMicrophoneIsAskedForAgainOnlyAfterHalfASecondOfSound() throws {
        microphone.failure.change { $0 = WindowsMicrophoneFailure(.denied) }
        try checkRetry()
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
        try checkRecovery { voice, source in
            voice.onClose.change { $0 = { [weak self] in XCTAssertEqual(self?.hear(source).map(\.isRemote), [true]) } }
        }
    }

    func testTheMicrophoneKeepsAtMostOneSecondThatWaits() throws { try checkWaitingSound(retry: false) }

    func testSpeechFromAMutedMomentNeverLeavesAStalledQueue() throws { try checkMutedBacklog() }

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

    func testATapIsUsedOnce() throws { try checkSingleUse(-2_147_483_634) }

    func testMutedSpeechBehindTheSlowQuestionOfAnotherTapNeverAppears() throws { try checkSlowTap() }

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
