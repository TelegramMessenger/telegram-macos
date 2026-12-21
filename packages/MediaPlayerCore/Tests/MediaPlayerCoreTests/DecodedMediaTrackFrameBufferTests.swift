import CoreMedia
import SwiftSignalKit
import TelegramMediaPlayer
import XCTest
@testable import MediaPlayerCore

final class DecodedMediaTrackFrameBufferTests: XCTestCase {
    private final class Source: DecodedMediaFrameSource {
        let sinks = Bag<(DecodedMediaTrackEvent) -> Void>()
        var requestedUntil: Double?
        var primedFrame: MediaTrackFrame?

        func addEventSink(_ f: @escaping (DecodedMediaTrackEvent) -> Void) -> Int { sinks.add(f) }
        func removeEventSink(_ index: Int) { sinks.remove(index) }
        func generateFrames(until timestamp: Double, types: [MediaTrackFrameType]) {
            requestedUntil = timestamp
            if let frame = primedFrame {
                primedFrame = nil
                send(.decodedFrame(frame, endTime: CMTimeAdd(frame.position, frame.duration).seconds))
            }
        }
        func seek(timestamp: Double) -> Signal<QueueLocalObject<DecodedMediaFrameSourceSeekResult>, MediaFrameSourceSeekError> {
            .fail(.generic)
        }

        func send(_ event: DecodedMediaTrackEvent) {
            for sink in sinks.copyItems() { sink(event) }
        }
    }

    private func frame(_ type: MediaTrackFrameType, at time: CMTime = .zero, duration: CMTime = CMTime(value: 1, timescale: 30)) throws -> MediaTrackFrame {
        var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: nil, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample), noErr)
        return MediaTrackFrame(type: type, sampleBuffer: try XCTUnwrap(sample), resetDecoder: false, decoded: true)
    }

    func testInitialVideoRequestSkipsEmptyPrerollButSeeksStillReset() throws {
        let buffers = DecodedMediaPlaybackBuffers(audioBuffer: nil, videoBuffer: nil)
        let target = CMTime(value: 7, timescale: 1)
        for time in [CMTime.zero, target] {
            let seek = DecodedMediaFrameSourceSeekResult(buffers: buffers, extraDecodedVideoFrames: [], timestamp: time)
            XCTAssertNil(seek.videoPreroll(isInitial: true))
            let reset = try XCTUnwrap(seek.videoPreroll(isInitial: false))
            XCTAssertTrue(reset.0.isEmpty)
            XCTAssertEqual(reset.1, time)
        }
        let previous = try frame(.video, at: CMTime(value: 209, timescale: 30))
        let current = try frame(.video, at: target)
        let seek = DecodedMediaFrameSourceSeekResult(buffers: buffers, extraDecodedVideoFrames: [previous, current], timestamp: target)
        for isInitial in [true, false] {
            let (frames, time) = try XCTUnwrap(seek.videoPreroll(isInitial: isInitial))
            XCTAssertEqual(time, target)
            XCTAssertEqual(frames.count, 2)
            XCTAssertTrue(frames.first === previous)
            XCTAssertTrue(frames.last === current)
        }
    }

    func testVideoSeekKeepsTheFrameCoveringTheTargetWithoutRewindingTheClock() throws {
        let start = CMTime(value: 7, timescale: 1)
        let target = CMTime(value: 701, timescale: 100)
        for rate: Int32 in [24, 30, 60] {
            let duration = CMTime(value: 1, timescale: rate)
            let end = CMTimeAdd(start, duration)
            let current = try frame(.video, at: start, duration: duration)
            XCTAssertEqual(IsolatedMediaFrameSource.videoSeekTime(for: current, target: .zero), start)
            XCTAssertEqual(IsolatedMediaFrameSource.videoSeekTime(for: current, target: start), start)
            XCTAssertEqual(IsolatedMediaFrameSource.videoSeekTime(for: current, target: target), target)
            XCTAssertNil(IsolatedMediaFrameSource.videoSeekTime(for: current, target: end))
            XCTAssertNil(IsolatedMediaFrameSource.videoSeekTime(for: current, target: CMTimeAdd(end, duration)))
            let next = try frame(.video, at: end, duration: duration)
            XCTAssertEqual(IsolatedMediaFrameSource.videoSeekTime(for: next, target: target), end)
        }
        let untimed = try frame(.video, at: start, duration: .invalid)
        XCTAssertNil(IsolatedMediaFrameSource.videoSeekTime(for: untimed, target: target))
    }

    func testDecodedAudioSharesOnlyTheFormatAcrossPackets() throws {
        func packet(_ count: Int, start: Int64, rate: Int = 44100, channels: Int = 2) -> MediaTrackFrame? {
            let time = CMTime(value: start, timescale: Int32(rate))
            let duration = CMTime(value: Int64(count), timescale: Int32(rate))
            let data = Data(repeating: start == 0 ? 0 : 1, count: count * channels * 2)
            return isolatedMediaAudioTrackFrame(.init(data: data, sampleCount: count, sampleRate: rate, channels: channels, pts: time, duration: duration), reset: start == 0)
        }

        let first = try XCTUnwrap(packet(441, start: 0))
        let second = try XCTUnwrap(packet(1024, start: 441))
        XCTAssertTrue(first.resetDecoder)
        XCTAssertFalse(second.resetDecoder)
        XCTAssertEqual(first.duration, second.position)
        XCTAssertEqual(second.duration, CMTime(value: 1024, timescale: 44100))
        XCTAssertEqual(CMSampleBufferGetNumSamples(first.sampleBuffer), 441)
        XCTAssertEqual(CMSampleBufferGetNumSamples(second.sampleBuffer), 1024)
        let firstData = try XCTUnwrap(CMSampleBufferGetDataBuffer(first.sampleBuffer))
        let secondData = try XCTUnwrap(CMSampleBufferGetDataBuffer(second.sampleBuffer))
        XCTAssertFalse(firstData === secondData)
        XCTAssertEqual(CMBlockBufferGetDataLength(firstData), 441 * 4)
        XCTAssertEqual(CMBlockBufferGetDataLength(secondData), 1024 * 4)
        let format = try XCTUnwrap(CMSampleBufferGetFormatDescription(first.sampleBuffer))
        XCTAssertTrue(format === CMSampleBufferGetFormatDescription(second.sampleBuffer))
        XCTAssertNil(packet(441, start: 0, rate: 48000))
        XCTAssertNil(packet(441, start: 0, channels: 1))
    }

    func testBufferingThresholdFollowsTheFirstRemainingFrame() throws {
        let source = Source()
        let video = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: .video, duration: .zero, rotationAngle: 0, aspect: 1, maximumDecodedFrames: 4, consumed: {})
        let short = CMTime(value: 1, timescale: 240)
        let long = CMTime(value: 1, timescale: 30)
        let end = CMTimeAdd(short, long).seconds
        source.send(.decodedFrames([try frame(.video, duration: short), try frame(.video, at: short, duration: long)]))
        guard case let .full(before) = video.status(at: 0) else { return XCTFail("Expected buffered video") }
        XCTAssertEqual(before, end - 2 * short.seconds, accuracy: 0.000001)
        _ = video.takeFrame()
        guard case let .full(after) = video.status(at: 0) else { return XCTFail("Expected the longer frame to remain buffered") }
        XCTAssertEqual(after, end - 0.03, accuracy: 0.000001)
        _ = video.takeFrame()
        guard case let .buffering(progress) = video.status(at: end) else { return XCTFail("Expected a refill") }
        XCTAssertEqual(progress, 0)
    }

    func testFirstStatusDoesNotUndoPlaybackOfThePrimedVideoFrame() throws {
        for start: Int64 in [0, 7] {
            let source = Source()
            let time = CMTime(value: start, timescale: 1)
            let video = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: .video, duration: CMTime(value: 30, timescale: 1), rotationAngle: 0, aspect: 1, maximumDecodedFrames: 4, consumed: {})
            let first = try frame(.video, at: time)
            source.primedFrame = first
            var deadlines: [Double] = []
            func tick() {
                guard case let .full(until) = video.status(at: time.seconds) else {
                    return XCTFail("Stalled despite a full frame at the playhead")
                }
                deadlines.append(until)
            }
            video.statusUpdated = tick
            tick()
            video.statusUpdated = {}
            XCTAssertEqual(deadlines.count, 2)
            for deadline in deadlines {
                XCTAssertEqual(deadline, time.seconds + first.duration.seconds - 0.03, accuracy: 0.000001)
            }
            XCTAssertEqual(try XCTUnwrap(source.requestedUntil), time.seconds + 0.15, accuracy: 0.000001)
            guard case let .frame(sample) = video.takeFrame() else { return XCTFail("Missing first frame") }
            XCTAssertTrue(sample === first)
            XCTAssertFalse(video.hasFrames)
        }
    }

    func testPrimedAudioPacketCountsTowardBufferingProgress() throws {
        let source = Source()
        let audio = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: .audio, duration: .zero, rotationAngle: 0, aspect: 1, maximumDecodedFrames: 256, consumed: {})
        source.primedFrame = try frame(.audio, duration: CMTime(value: 1, timescale: 100))
        guard case let .buffering(progress) = audio.status(at: 0) else { return XCTFail("Expected audio refill") }
        XCTAssertEqual(progress, 1.0 / 128.0, accuracy: 0.000001)
        XCTAssertEqual(source.requestedUntil, 3)
        source.requestedUntil = nil
        source.send(.decodedFailure)
        guard case let .buffering(failed) = audio.status(at: 0) else { return XCTFail("Expected failed buffer") }
        XCTAssertEqual(failed, 0)
        XCTAssertNil(source.requestedUntil)
    }

    func testReachingTheRefillThresholdDoesNotRescheduleAtTheCurrentTime() throws {
        for type in [MediaTrackFrameType.audio, .video] {
            let source = Source()
            let buffer = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: type, duration: CMTime(value: 30, timescale: 1), rotationAngle: 0, aspect: 1, maximumDecodedFrames: type == .audio ? 256 : 4, consumed: {})
            guard case .buffering = buffer.status(at: 0) else { return XCTFail("Expected an empty buffer") }
            source.requestedUntil = nil
            let rate: Int32 = type == .audio ? 50 : 120
            let count: Int64 = type == .audio ? 100 : 2
            let duration = CMTime(value: 1, timescale: rate)
            let frames = try (0 ..< count).map { try frame(type, at: CMTime(value: $0, timescale: rate), duration: duration) }
            source.send(.decodedFrames(frames))
            let end = CMTime(value: count, timescale: rate).seconds
            guard case let .full(until) = buffer.status(at: 0) else { return XCTFail("Expected playback to resume") }
            XCTAssertEqual(until, end)
            XCTAssertEqual(source.requestedUntil, type == .audio ? 3 : 0.15)
            guard case .full = buffer.status(at: end / 4) else { return XCTFail("Expected playback during refill") }
            guard case .buffering = buffer.status(at: end) else { return XCTFail("Expected a stall when the samples run out") }
        }
    }

    func testSlowRefillCannotAdvancePlaybackPastDecodedSamples() throws {
        for type: MediaTrackFrameType in [.audio, .video] {
            let source = Source()
            let buffer = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: type, duration: CMTime(value: 30, timescale: 1), rotationAngle: 0, aspect: 1, maximumDecodedFrames: type == .audio ? 256 : 4, consumed: {})
            let sample = try frame(type, at: CMTime(value: 599, timescale: 50), duration: CMTime(value: 1, timescale: 50))
            source.send(.decodedFrames([sample]))
            guard case .frame = buffer.takeFrame() else { return XCTFail("Missing sample") }
            let now = type == .audio ? 10.75 : 11.98
            guard case let .full(until) = buffer.status(at: now) else { return XCTFail("Expected playable data during refill") }
            XCTAssertEqual(try XCTUnwrap(source.requestedUntil), now + (type == .audio ? 3 : 0.15), accuracy: 0.000001)
            XCTAssertEqual(until, 12, accuracy: 0.000001)
            guard case .buffering = buffer.status(at: 12) else { return XCTFail("Expected a stall at the end of the decoded data") }
            source.send(.decodedEndOfStream(type))
            guard case let .finished(end) = buffer.status(at: 12) else { return XCTFail("Expected completion") }
            XCTAssertEqual(end, 12)
        }
    }

    func testAudioBufferThresholdAfterDrainAndRefill() throws {
        let source = Source()
        let audio = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: .audio, duration: .zero, rotationAngle: 0, aspect: 1, maximumDecodedFrames: 256, consumed: {})
        for rate: Int32 in [50, 200, 100, 50] {
            let duration = CMTime(value: 1, timescale: rate)
            let sample = try frame(.audio, at: CMTimeSubtract(CMTime(value: 3, timescale: 1), duration), duration: duration)
            source.send(.decodedFrame(sample, endTime: 3))
            for time in [0.0, 0.25, 0.5] {
                guard case let .full(until) = audio.status(at: time) else { return XCTFail("Expected buffered audio") }
                XCTAssertEqual(until, 3 - min(2, 128 * duration.seconds), accuracy: 0.000001)
            }
            guard case .frame = audio.takeFrame() else { return XCTFail("Missing audio") }
            guard case let .full(until) = audio.status(at: 0) else { return XCTFail("Expected buffered audio") }
            XCTAssertEqual(until, 1)
        }
    }

    func testSingleFrameUpdatesPreserveOrderCreditsAndAbsoluteEnd() throws {
        let source = Source()
        var updates = 0
        var credits = 0
        let video = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: .video, duration: .zero, rotationAngle: 0, aspect: 1, maximumDecodedFrames: 2, consumed: { credits += 1 })
        video.statusUpdated = { updates += 1 }
        func send(_ type: MediaTrackFrameType, at index: Int64) throws {
            let sample = try frame(type, at: CMTime(value: index, timescale: 30))
            source.send(.decodedFrame(sample, endTime: CMTimeAdd(sample.position, sample.duration).seconds))
        }
        try send(.audio, at: 600)
        try send(.video, at: 301)
        try send(.video, at: 300)
        try send(.video, at: 303)
        XCTAssertEqual(updates, 2)
        for index: Int64 in [301, 300] {
            guard case let .frame(sample) = video.takeFrame() else { return XCTFail("Missing video") }
            XCTAssertEqual(sample.position, CMTime(value: index, timescale: 30))
        }
        XCTAssertFalse(video.hasFrames)
        XCTAssertEqual(credits, 2)
        source.send(.decodedEndOfStream(.video))
        guard case let .finished(end) = video.status(at: 10) else { return XCTFail("Missing end of video") }
        XCTAssertEqual(end, 302.0 / 30.0, accuracy: 0.000001)
    }

    func testOnlyTracksThatAcceptFramesNotifyThePlayer() throws {
        let source = Source()
        var updates: [MediaTrackFrameType] = []
        var consumed = 0
        func makeBuffer(_ type: MediaTrackFrameType) -> DecodedMediaTrackFrameBuffer {
            let buffer = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: type, duration: .zero, rotationAngle: 0, aspect: 1, maximumDecodedFrames: 2, consumed: { consumed += 1 })
            buffer.statusUpdated = { updates.append(type) }
            return buffer
        }

        let audio = makeBuffer(.audio)
        let video = makeBuffer(.video)
        source.send(.decodedFrames([try frame(.audio)]))
        XCTAssertEqual(updates, [.audio])
        XCTAssertFalse(video.hasFrames)
        source.send(.decodedFrames([try frame(.video)]))
        XCTAssertEqual(updates, [.audio, .video])

        updates.removeAll()
        source.send(.decodedFrames([try frame(.video), try frame(.audio)]))
        XCTAssertEqual(updates, [.audio, .video])
        updates.removeAll()
        source.send(.decodedFrames([]))
        source.send(.decodedFrames([try frame(.video)]))
        XCTAssertTrue(updates.isEmpty)
        for buffer in [audio, video] {
            for _ in 0 ..< 2 {
                guard case .frame = buffer.takeFrame() else { return XCTFail("Missing frame") }
            }
            XCTAssertFalse(buffer.hasFrames)
        }
        XCTAssertEqual(consumed, 4)
        source.send(.decodedEndOfStream(.video))
        XCTAssertEqual(updates, [.video])
        source.send(.decodedFailure)
        XCTAssertTrue(audio.hasFailed && video.hasFailed)
        XCTAssertEqual(updates, [.video, .audio, .video])
    }
}
