import HarnessObjC
import AVFoundation
import XCTest
@testable import HarnessCore

final class DictationAudioTests: XCTestCase {
    func testAnEngineThatRefusesToPrepareIsAnErrorInsteadOfACrash() {
        let engine = AVAudioEngine()
        XCTAssertThrowsError(try HarnessObjC.catching { engine.prepare() }) { error in
            XCTAssertTrue(error.localizedDescription.contains("required condition"), error.localizedDescription)
        }
        XCTAssertNoThrow(try HarnessObjC.catching {})
    }

    let ms = DictationClock.millisecond

    func tone(_ amplitude: Float, _ count: Int, frequency: Float = 220, rate: Float = 16_000) -> [Float] {
        (0..<count).map { amplitude * sin(2 * Float.pi * frequency * Float($0) / rate) }
    }

    func testTheSilenceGateMatchesHexsVectors() {
        let gate = DictationSessionTiming().silenceThreshold
        XCTAssertLessThan(DictationLevels.loudestWindowDBFS([Float](repeating: 0, count: 16_000)), gate)
        XCTAssertLessThan(DictationLevels.loudestWindowDBFS([Float]()), gate)
        XCTAssertLessThan(DictationLevels.loudestWindowDBFS(tone(0.000_7, 16_000)), gate)
        XCTAssertLessThan(DictationLevels.loudestWindowDBFS([Float](repeating: 0.2, count: 16_000)), gate)
        let quiet = [Float](repeating: 0, count: 8_000) + tone(0.01, 1_600) + [Float](repeating: 0, count: 6_400)
        XCTAssertGreaterThanOrEqual(DictationLevels.loudestWindowDBFS(quiet), gate)
        XCTAssertEqual(DictationLevels.loudestWindowDBFS(quiet), -43, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(DictationLevels.loudestWindowDBFS(tone(0.1, 16_000)), gate)
    }

    func testTheGateIgnoresTheTail() {
        let clip = DictationClip(id: 1, start: 0, samples: [Float](repeating: 0, count: 8_000) + tone(0.5, 3_200), tailSamples: 3_200)
        XCTAssertLessThan(clip.stats.loudestDBFS, -50)
        XCTAssertEqual(clip.stats.samples, 11_200)
    }

    func testTheMeterSplitsTenMillisecondBlocksAndGoesStale() {
        let blocks = DictationLevels.blocks([Float](repeating: 0.5, count: 1_600) + [Float](repeating: 0, count: 80))
        XCTAssertEqual(blocks.count, 11)
        XCTAssertEqual(blocks[0].rms, 0.5, accuracy: 1e-6)
        XCTAssertEqual(blocks[10].peak, 0)
        let meter = DictationMeter()
        meter.ingest(tone(0.5, 1_600), endingAt: 1_000 * ms)
        XCTAssertNotNil(meter.reading(now: 1_250 * ms))
        XCTAssertNil(meter.reading(now: 1_251 * ms))
        XCTAssertEqual(meter.reading(now: 1_100 * ms)!.peakDBFS, -6.02, accuracy: 0.1)
    }

    func testTheRingKeepsTenSecondsAndThePreRollStartsAtMostFourHundredFiftyMillisecondsEarly() {
        var ring = DictationAudioRing()
        let base = 100 * DictationClock.second
        for index in 0..<1_200 {
            ring.append([Float](repeating: Float(index), count: 160), at: base + UInt64(index) * 10 * ms)
        }
        XCTAssertEqual(ring.count, DictationAudioRing.defaultCapacity)
        XCTAssertEqual(ring.startTime, base + 2 * DictationClock.second)
        let press = base + 11 * DictationClock.second
        let (start, samples) = ring.samples(from: press - 450 * ms)
        XCTAssertEqual(start, press - 450 * ms)
        XCTAssertEqual(samples.count, 16_000 + 450 * 16)
        XCTAssertEqual(samples.first, 1_055)
        var young = DictationAudioRing()
        young.append(tone(0.1, 1_600), at: base)
        let early = young.samples(from: base + 50 * ms - 450 * ms)
        XCTAssertEqual(early.start, base)
        XCTAssertEqual(early.samples.count, 1_600)
    }

    func testGapsUpToTwoSecondsAreFilledWithSilenceAndLongerOnesFail() {
        var recorder = DictationClipRecorder()
        let base = DictationClock.second
        _ = recorder.ingest([Float](repeating: 0.5, count: 1_600), at: base)
        XCTAssertEqual(recorder.begin(7, from: base).count, 1_600)
        let filled = recorder.ingest([Float](repeating: 0.5, count: 160), at: base + 350 * ms)
        XCTAssertEqual(filled, [.samples(7, [Float](repeating: 0, count: 4_000) + [Float](repeating: 0.5, count: 160))])
        let dropout = recorder.ingest([Float](repeating: 0.5, count: 160), at: base + 360 * ms + 1_900 * ms)
        XCTAssertEqual(dropout, [.samples(7, [Float](repeating: 0, count: 30_400) + [Float](repeating: 0.5, count: 160))])
        XCTAssertEqual(recorder.activeIDs, [7])
        let failed = recorder.ingest([Float](repeating: 0.5, count: 160), at: base + 2_270 * ms + 2_001 * ms)
        XCTAssertEqual(failed, [.failed(7)])
        XCTAssertTrue(recorder.activeIDs.isEmpty)
        XCTAssertEqual(recorder.ring.count, 160)
    }

    func testRepeatedDropoutsWhileRecordingKeepTheClipAndItsLength() {
        var recorder = DictationClipRecorder()
        let base = 3 * DictationClock.second
        _ = recorder.ingest([Float](repeating: 0.2, count: 1_600), at: base)
        _ = recorder.begin(1, from: base)
        var at = base + 100 * ms
        for _ in 0..<5 {
            at += 600 * ms
            let events = recorder.ingest([Float](repeating: 0.2, count: 1_600), at: at)
            XCTAssertFalse(events.contains(.failed(1)))
            at += 100 * ms
        }
        XCTAssertEqual(recorder.samples(1).count, 1_600 + 5 * (600 * 16 + 1_600))
        let release = at
        XCTAssertNil(recorder.finish(1, releasedAt: release, through: release + 200 * ms, deadline: release + 300 * ms))
        guard case .finished(let clip)? = recorder.ingest([Float](repeating: 0.2, count: 3_200), at: release).last else {
            return XCTFail()
        }
        XCTAssertEqual(clip.samples.count, Int(DictationClock.saturating(release + 200 * ms, since: base) / ms) * 16)
        XCTAssertEqual(clip.tailSamples, 200 * 16)
    }

    func testAClipRunsThroughTheTailAndKnowsHowMuchOfItIsTail() {
        var recorder = DictationClipRecorder()
        let base = DictationClock.second
        _ = recorder.ingest([Float](repeating: 0.1, count: 16_000), at: base)
        let press = base + 900 * ms
        XCTAssertEqual(recorder.begin(1, from: press - 450 * ms).count, 550 * 16)
        let release = base + DictationClock.second + 500 * ms
        _ = recorder.ingest([Float](repeating: 0.1, count: 8_000), at: base + DictationClock.second)
        XCTAssertNil(recorder.finish(1, releasedAt: release, through: release + 200 * ms, deadline: release + 300 * ms))
        let events = recorder.ingest([Float](repeating: 0.2, count: 4_800), at: release)
        guard case .finished(let clip)? = events.last else {
            return XCTFail("\(events)")
        }
        XCTAssertEqual(clip.start, press - 450 * ms)
        XCTAssertEqual(clip.samples.count, 1_250 * 16)
        XCTAssertEqual(clip.tailSamples, 200 * 16)
        XCTAssertTrue(recorder.activeIDs.isEmpty)
    }

    func testAColdClipStartsAtTheFirstBuffer() {
        var recorder = DictationClipRecorder()
        let first = 5 * DictationClock.second
        XCTAssertEqual(recorder.begin(1, from: first - 450 * ms), [])
        _ = recorder.ingest([Float](repeating: 0.3, count: 160), at: first)
        let event = recorder.finish(1, releasedAt: first + 5 * ms, through: first + 10 * ms, deadline: first + 110 * ms)
        guard case .finished(let clip)? = event else {
            return XCTFail("\(String(describing: event))")
        }
        XCTAssertEqual(clip.start, first)
        XCTAssertEqual(clip.samples.count, 160)
        XCTAssertEqual(clip.tailSamples, 80)
    }

    func testATailThatNeverArrivesExpiresAtTheDeadline() {
        var recorder = DictationClipRecorder()
        _ = recorder.ingest([Float](repeating: 0.1, count: 1_600), at: DictationClock.second)
        _ = recorder.begin(2, from: DictationClock.second)
        let release = DictationClock.second + 100 * ms
        XCTAssertNil(recorder.finish(2, releasedAt: release, through: release + 200 * ms, deadline: release + 300 * ms))
        XCTAssertEqual(recorder.expire(now: release + 299 * ms), [])
        guard case .finished(let clip)? = recorder.expire(now: release + 300 * ms).first else {
            return XCTFail()
        }
        XCTAssertEqual(clip.samples.count, 1_600)
        XCTAssertEqual(clip.tailSamples, 0)
    }

    func testStereoFortyEightKilohertzBecomesSixteenKilohertzMono() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false))
        let resampler = try XCTUnwrap(DictationResampler(input: format))
        var output: [Float] = []
        var firstSecond = 0
        for chunk in 0..<20 {
            if chunk == 10 {
                firstSecond = output.count
            }
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
            buffer.frameLength = 4_800
            for frame in 0..<4_800 {
                let t = Float(chunk * 4_800 + frame) / 48_000
                buffer.floatChannelData![0][frame] = 0.8 * sin(2 * Float.pi * 440 * t)
                buffer.floatChannelData![1][frame] = 0.4 * sin(2 * Float.pi * 440 * t)
            }
            output += resampler.convert(buffer)
        }
        XCTAssertTrue((0...400).contains(16_000 - firstSecond), "\(firstSecond)")
        XCTAssertTrue((0...400).contains(32_000 - output.count), "\(output.count)")
        let steady = Array(output.dropFirst(800).prefix(14_400))
        let crossings = zip(steady, steady.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
        XCTAssertEqual(Double(crossings) / 0.9, 880, accuracy: 12)
        XCTAssertEqual(steady.map(abs).max() ?? 0, 0.6, accuracy: 0.03)
        let stereo = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2))
        stereo.frameLength = 2
        stereo.floatChannelData![0][0] = 1
        stereo.floatChannelData![1][0] = 0
        stereo.floatChannelData![0][1] = -0.5
        stereo.floatChannelData![1][1] = -0.5
        XCTAssertEqual(DictationResampler.downmix(stereo), [0.5, -0.5])
        XCTAssertEqual(DictationResampler(input: AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!)?.convert(mono: [0.1, 0.2]), [0.1, 0.2])
    }

    func testAWAVHeaderIsFortyFourBytesOfSixteenKilohertzMonoPCM16() {
        let data = DictationClip.wav([0, 1, -1, 0.5])
        XCTAssertEqual(data.count, 44 + 8)
        let bytes = [UInt8](data)
        func u32(_ offset: Int) -> UInt32 { UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24 }
        func u16(_ offset: Int) -> UInt16 { UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8 }
        XCTAssertEqual(String(decoding: bytes[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(u32(4), 44)
        XCTAssertEqual(String(decoding: bytes[8..<16], as: UTF8.self), "WAVEfmt ")
        XCTAssertEqual(u32(16), 16)
        XCTAssertEqual(u16(20), 1)
        XCTAssertEqual(u16(22), 1)
        XCTAssertEqual(u32(24), 16_000)
        XCTAssertEqual(u32(28), 32_000)
        XCTAssertEqual(u16(32), 2)
        XCTAssertEqual(u16(34), 16)
        XCTAssertEqual(String(decoding: bytes[36..<40], as: UTF8.self), "data")
        XCTAssertEqual(u32(40), 8)
        XCTAssertEqual(Int16(bitPattern: u16(46)), 32767)
        XCTAssertEqual(Int16(bitPattern: u16(48)), -32767)
    }

    func testBluetoothIsAvoidedForTheBuiltInMicUnlessTheLidIsClosed() {
        let builtIn = DictationInputDevice(id: 1, uid: "builtin", name: "MacBook Pro Microphone", transport: .builtIn)
        let airpods = DictationInputDevice(id: 2, uid: "airpods", name: "AirPods", transport: .bluetooth)
        let usb = DictationInputDevice(id: 3, uid: "usb", name: "USB Mic", transport: .usb)
        let loopback = DictationInputDevice(id: 4, uid: "loop", name: "Loopback", transport: .virtual)
        let all = [builtIn, airpods, usb, loopback]
        XCTAssertEqual(DictationInputDevice.choose(all, defaultID: 2, preferredUID: nil, avoidBluetooth: true, lidClosed: false), builtIn)
        XCTAssertEqual(DictationInputDevice.choose(all, defaultID: 2, preferredUID: nil, avoidBluetooth: true, lidClosed: true), usb)
        XCTAssertEqual(DictationInputDevice.choose([airpods, loopback], defaultID: 2, preferredUID: nil, avoidBluetooth: true, lidClosed: false), airpods)
        XCTAssertEqual(DictationInputDevice.choose(all, defaultID: 2, preferredUID: nil, avoidBluetooth: false, lidClosed: false), airpods)
        XCTAssertEqual(DictationInputDevice.choose(all, defaultID: 2, preferredUID: "airpods", avoidBluetooth: true, lidClosed: false), airpods)
        XCTAssertEqual(DictationInputDevice.choose(all, defaultID: 3, preferredUID: "gone", avoidBluetooth: true, lidClosed: false), usb)
    }

    func testTapFormatFollowsTheHardwareSampleRate() {
        let stale = DictationInputFormat(sampleRate: 48000, channels: 1)
        let airpods = DictationInputFormat(sampleRate: 24000, channels: 1)
        XCTAssertEqual(DictationMicrophonePolicy.tapFormat(output: stale, hardware: airpods), airpods)
        XCTAssertEqual(DictationMicrophonePolicy.tapFormat(output: stale, hardware: DictationInputFormat(sampleRate: 16000, channels: 1)).sampleRate, 16000)
        XCTAssertEqual(DictationMicrophonePolicy.tapFormat(output: stale, hardware: DictationInputFormat(sampleRate: 48000, channels: 2)), stale)
        XCTAssertEqual(DictationMicrophonePolicy.tapFormat(output: stale, hardware: DictationInputFormat(sampleRate: 0, channels: 0)), stale)
        XCTAssertEqual(DictationMicrophonePolicy.tapFormat(output: DictationInputFormat(sampleRate: 0, channels: 0), hardware: airpods), airpods)
    }

    func testResamplerFollowsTheDeliveredRate() throws {
        for rate in [16000.0, 24000, 44100, 48000] {
            let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false))
            let resampler = try XCTUnwrap(DictationResampler(input: format))
            let second = resampler.convert(mono: [Float](repeating: 0.1, count: Int(rate)))
            XCTAssertEqual(Double(second.count), DictationAudioFormat.sampleRate, accuracy: DictationAudioFormat.sampleRate * 0.02, "\(Int(rate)) Hz")
        }
    }
}
