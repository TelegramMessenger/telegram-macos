import AVFoundation
import LottiePlayer
import PlatformMac
import PlatformServices
import MediaDecodeXPC
import SwiftSignalKit
import XCTest
@testable import MediaPlayerCore

final class MediaPlayerSurfaceTests: XCTestCase {
    func testVideoGravityBeforeAndAfterLayerCreation() throws {
        let view = MediaPlayerView()
        view.setVideoGravity(.resizeAspect)
        let layer = try XCTUnwrap(view.videoLayer)
        XCTAssertEqual(layer.videoGravity, .resizeAspect)
        view.setVideoGravity(.resizeAspectFill)
        XCTAssertEqual(layer.videoGravity, .resizeAspectFill)
        view.setVideoGravity(.resize)
        XCTAssertEqual(layer.videoGravity, .resize)
    }

    func testUnstartedSurfaceDefersVideoUntilFirstPlaybackState() throws {
        let surface = MediaPlayerSurface()
        let player = VideoPlayerProxyContext<MediaPlayerSurface>()
        player.node = surface
        surface.bounds = CGRect(x: 0, y: 0, width: 320, height: 240)
        surface.corners = .init(radius: 8)
        surface.preventsCapture = false
        surface.setVideoLayerGravity(.resizeAspectFill)
        surface.reset(removeImage: true)
        XCTAssertTrue(surface.layer.sublayers?.isEmpty ?? true)
        XCTAssertEqual(surface.layer.frame, surface.bounds)
        XCTAssertEqual(surface.layer.cornerRadius, 8)

        let overlay = CALayer()
        surface.layer.addSublayer(overlay)
        let clock = try makeTimebase(at: .zero)
        player.state = (clock, false, 0, 1)
        let video = try XCTUnwrap(surface.layer.sublayers?.first as? AVSampleBufferDisplayLayer)
        XCTAssertTrue(surface.layer.sublayers?.last === overlay)
        XCTAssertTrue(video.controlTimebase === clock)
        XCTAssertEqual(video.videoGravity, .resizeAspectFill)
        XCTAssertEqual(video.frame, surface.bounds)
        surface.bounds = CGRect(x: 0, y: 0, width: 640, height: 360)
        surface.setVideoLayerGravity(.resizeAspect)
        XCTAssertTrue(surface.videoLayer === video)
        XCTAssertEqual(video.videoGravity, .resizeAspect)
        XCTAssertEqual(video.frame, surface.bounds)
    }

    func testDirectRendererAndProtectedVideoAreAvailableBeforePlayback() throws {
        let direct = MediaPlayerSurface()
        let video = try XCTUnwrap(direct.videoLayer)
        XCTAssertTrue(direct.layer.sublayers?.first === video)
        XCTAssertEqual(video.videoGravity, .resize)
        direct.state = (try makeTimebase(at: .zero), false, 0, 1)
        XCTAssertTrue(direct.videoLayer === video)

        let protected = MediaPlayerSurface()
        protected.preventsCapture = true
        let layer = try XCTUnwrap(protected.layer.sublayers?.first as? AVSampleBufferDisplayLayer)
        if #available(macOS 10.15, *) {
            XCTAssertTrue(layer.preventsCapture)
            protected.preventsCapture = false
            XCTAssertFalse(layer.preventsCapture)
        }
    }

    func testVideoMaskFollowsChangesBetweenUniformAndMixedCorners() throws {
        let surface = MediaPlayerSurface()
        surface.bounds = CGRect(x: 0, y: 0, width: 160, height: 90)
        surface.corners = .init(radius: 10)
        XCTAssertNil(surface.layer.mask)
        surface.corners = .init(topLeft: 0, topRight: 12, bottomLeft: 4, bottomRight: 8)
        let mask = try XCTUnwrap(surface.layer.mask as? CAShapeLayer)
        XCTAssertEqual(mask.frame, surface.bounds)
        XCTAssertNotNil(mask.path)
        XCTAssertFalse(surface.layer.masksToBounds)
        surface.corners = .init(radius: 4)
        XCTAssertNil(surface.layer.mask)
        XCTAssertEqual(surface.layer.cornerRadius, 4)
        surface.bounds = CGRect(x: 0, y: 0, width: 320, height: 180)
        surface.corners = .init(topLeft: 4, topRight: 6, bottomLeft: 8, bottomRight: 4)
        XCTAssertTrue(surface.layer.mask === mask)
        XCTAssertEqual(mask.frame, surface.bounds)
        XCTAssertEqual(surface.layer.cornerRadius, 0)
    }

    func testMaskGeometryFollowsLayoutWhenCornersPrecedeBounds() throws {
        let surface = MediaPlayerSurface()
        surface.corners = .init(topLeft: 0, topRight: 12, bottomLeft: 4, bottomRight: 8)
        surface.bounds = CGRect(x: 12, y: 8, width: 160, height: 90)
        let mask = try XCTUnwrap(surface.layer.mask as? CAShapeLayer)
        func checkGeometry() throws {
            XCTAssertTrue(surface.layer.mask === mask)
            XCTAssertEqual(mask.frame, surface.layer.bounds)
            let box = try XCTUnwrap(mask.path).boundingBoxOfPath
            XCTAssertEqual(box.minX, 0, accuracy: 0.0001)
            XCTAssertEqual(box.minY, 0, accuracy: 0.0001)
            XCTAssertEqual(box.width, surface.bounds.width, accuracy: 0.0001)
            XCTAssertEqual(box.height, surface.bounds.height, accuracy: 0.0001)
        }
        let path = try XCTUnwrap(mask.path)
        try checkGeometry()

        surface.updateLayout()
        surface.bounds.origin = .zero
        try checkGeometry()
        XCTAssertEqual(mask.path, path)

        surface.bounds.size = CGSize(width: 320, height: 180)
        try checkGeometry()
        let resized = try XCTUnwrap(mask.path)
        surface.corners = .init(topLeft: 8, topRight: 4, bottomLeft: 12, bottomRight: 0)
        XCTAssertNotEqual(mask.path, resized)
        try checkGeometry()
    }

    func testClearingCornersRestoresTheWholeVideoFrame() {
        let surface = MediaPlayerSurface()
        let container = CALayer()
        for parent: CALayer? in [nil, container] {
            surface.container = parent
            parent?.addSublayer(surface.layer)
            surface.bounds = CGRect(x: 0, y: 0, width: 320, height: 240)
            surface.corners = .init(radius: 16)
            XCTAssertEqual(surface.layer.cornerRadius, 16)
            XCTAssertTrue(surface.layer.masksToBounds)
            surface.corners = nil
            XCTAssertEqual(surface.layer.cornerRadius, 0)
            XCTAssertFalse(surface.layer.masksToBounds)

            surface.corners = .init(topLeft: 8, topRight: 12, bottomLeft: 0, bottomRight: 8)
            XCTAssertNotNil(surface.layer.mask)
            surface.corners = nil
            XCTAssertNil(surface.layer.mask)
            surface.bounds = CGRect(x: 0, y: 0, width: 640, height: 360)
            XCTAssertNil(surface.layer.mask)
        }
    }

    private func makeTimebase(at time: CMTime) throws -> CMTimebase {
        let clock: CMTimebase
        if #available(macOS 12.0, *) {
            clock = try CMTimebase(sourceClock: CMClockGetHostTimeClock())
        } else if #available(macOS 10.15, *) {
            clock = try CMTimebase(masterClock: CMClockGetHostTimeClock())
        } else {
            throw XCTSkip("Requires Swift timebase initializers")
        }
        XCTAssertEqual(CMTimebaseSetTime(clock, time: time), noErr)
        return clock
    }

    private func makeFrame(at time: CMTime, duration: CMTime) throws -> MediaTrackFrame {
        var image: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 32, 32, kCVPixelFormatType_32BGRA, nil, &image), kCVReturnSuccess)
        let buffer = try XCTUnwrap(image)
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format), noErr)
        var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: try XCTUnwrap(format), sampleTiming: &timing, sampleBufferOut: &sample), noErr)
        return MediaTrackFrame(type: .video, sampleBuffer: try XCTUnwrap(sample), resetDecoder: false, decoded: true)
    }

    private func sentFrame(at time: CMTime, duration: CMTime, clock: CMTime) throws -> Bool {
        try sentFrame(at: time, duration: duration, timebase: makeTimebase(at: clock))
    }

    private func sentFrame(at time: CMTime, duration: CMTime, timebase: CMTimebase) throws -> Bool {
        let surface = MediaPlayerSurface()
        let frame = try makeFrame(at: time, duration: duration)
        var sent = false
        var pending = true
        let drained = expectation(description: "Taken the only frame")
        surface.hasSentFramesToDisplay = { sent = true }
        surface.takeFrameAndQueue = (Queue.mainQueue(), {
            if pending {
                pending = false
                return .frame(frame)
            }
            drained.fulfill()
            return .finished
        })
        surface.state = (timebase, true, 0, 1)
        wait(for: [drained], timeout: 2)
        return sent
    }

    func testSilentSeekHoldsTheRequestedFrameUntilPlaybackStarts() throws {
        let host = Platform.current.audio.makeHostClock()
        XCTAssertTrue(host.setRate(1))
        let duration = CMTime(value: 1, timescale: 30)
        let start = CMTime(value: 7, timescale: 1)
        let target = CMTime(value: 7032, timescale: 1000)
        let control = MediaPlayerControlTimebase(videoClock: host, at: target.seconds)
        let clock = control.clock.nativeClock as! CMTimebase
        XCTAssertFalse(control.isAudio)
        XCTAssertEqual(CMTimebaseGetRate(clock), 0)
        XCTAssertEqual(CMTimebaseGetTime(clock), target)
        XCTAssertTrue(try sentFrame(at: start, duration: duration, timebase: clock))
        XCTAssertEqual(CMTimebaseGetTime(clock), target)
    }

    func testOpeningFrameRemainsCurrentUntilAudioStarts() throws {
        let renderer = MediaPlayerAudioRenderer(playAndRecord: false, forceAudioToSpeaker: false, baseRate: 1, volume: 0, updatedRate: {}, audioPaused: {})
        defer { renderer.stop() }
        let start = CMTime(value: 7, timescale: 1)
        renderer.start()
        renderer.flushBuffers(at: start) {}
        renderer.setRate(1)
        let checked = expectation(description: "Started audio output")
        var running = false
        renderer.isOutputRunning {
            running = $0
            checked.fulfill()
        }
        wait(for: [checked], timeout: 4)
        try XCTSkipUnless(running, "Audio output is unavailable")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        XCTAssertTrue(try sentFrame(at: start, duration: CMTime(value: 1, timescale: 30), timebase: renderer.audioTimebase))
        XCTAssertEqual(CMTimebaseGetTime(renderer.audioTimebase), start)
    }

    func testCurrentFrameRemainsVisibleWhenPlaybackStartsInsideItsInterval() throws {
        let duration = CMTime(value: 1, timescale: 30)
        let late = CMTime(value: 1, timescale: 1000)
        XCTAssertTrue(try sentFrame(at: .zero, duration: duration, clock: late))
        let seek = CMTime(value: 7, timescale: 1)
        XCTAssertTrue(try sentFrame(at: seek, duration: duration, clock: CMTimeAdd(seek, late)))
        XCTAssertFalse(try sentFrame(at: .zero, duration: duration, clock: duration))
        XCTAssertFalse(try sentFrame(at: .zero, duration: duration, clock: seek))
        XCTAssertFalse(try sentFrame(at: .zero, duration: .invalid, clock: late))
        XCTAssertTrue(try sentFrame(at: seek, duration: duration, clock: .zero))
    }

    private func fillLayer(of surface: MediaPlayerSurface, resumed: @escaping () -> Void) throws -> AVSampleBufferDisplayLayer {
        let layer = try XCTUnwrap(surface.videoLayer)
        let clock = try makeTimebase(at: .zero)
        let frames = try (0 ..< 64).map {
            try makeFrame(at: CMTime(value: 900 + Int64($0), timescale: 30), duration: CMTime(value: 1, timescale: 30))
        }
        var count = 0
        var drained = false
        surface.takeFrameAndQueue = (Queue.mainQueue(), {
            if drained {
                resumed()
                return .finished
            }
            guard count < frames.count else { return .finished }
            defer { count += 1 }
            return .frame(frames[count])
        })
        surface.state = (clock, true, 0, 1)
        XCTAssertGreaterThan(count, 0)
        XCTAssertLessThan(count, frames.count)
        XCTAssertFalse(layer.isReadyForMoreMediaData)
        drained = true
        return layer
    }

    func testBackpressureEndsWhenTheLayerCanAcceptFramesAgain() throws {
        let surface = MediaPlayerSurface()
        let resumed = expectation(description: "Resume after the layer drains")
        let layer = try fillLayer(of: surface) { resumed.fulfill() }
        layer.flush()
        withExtendedLifetime(surface) {
            wait(for: [resumed], timeout: 2)
        }
    }

    func testInactiveSurfaceWaitsForReactivationBeforeTakingFrames() throws {
        let surface = MediaPlayerSurface()
        var takes = 0
        let layer = try fillLayer(of: surface) { takes += 1 }
        surface.isActive = false
        layer.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(takes, 0)
        surface.isActive = true
        XCTAssertEqual(takes, 1)
    }

    func testWaitingForLayerDoesNotKeepClosedSurfaceAlive() throws {
        var surface: MediaPlayerSurface? = MediaPlayerSurface()
        weak var closed = surface
        let layer = try fillLayer(of: XCTUnwrap(surface)) { XCTFail("Read after close") }
        surface = nil
        XCTAssertNil(closed)
        layer.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    }

    func testReusingSurfaceRejectsUpdatesFromPreviousStoryPlayer() throws {
        let previous = VideoPlayerProxyContext<MediaPlayerSurface>()
        let current = VideoPlayerProxyContext<MediaPlayerSurface>()
        let surface = MediaPlayerSurface()
        let firstClock = try makeTimebase(at: .zero)
        let secondClock = try makeTimebase(at: CMTime(value: 7, timescale: 1))
        previous.state = (firstClock, false, 0, 1)
        previous.node = surface
        current.state = (secondClock, false, 0, 1)
        current.node = surface
        XCTAssertNil(previous.node)
        previous.state = (firstClock, false, .pi, 1)
        XCTAssertTrue(surface.state?.timebase === secondClock)
        XCTAssertEqual(surface.currentRotationAngle, 0)
        previous.state = nil
        XCTAssertTrue(surface.state?.timebase === secondClock)
        XCTAssertTrue(surface.videoLayer?.controlTimebase === secondClock)
    }

    func testStoryHandoffDropsOldClockAndReportsFirstFrameAgain() throws {
        let surface = MediaPlayerSurface()
        let layer = try XCTUnwrap(surface.videoLayer)
        var notifications = 0
        surface.hasSentFramesToDisplay = { notifications += 1 }

        func submitFrame(_ player: VideoPlayerProxyContext<MediaPlayerSurface>) throws {
            let frame = try makeFrame(at: .zero, duration: CMTime(value: 1, timescale: 30))
            var pending = true
            let drained = expectation(description: "Submitted the story frame")
            player.takeFrameAndQueue = (.mainQueue(), {
                if pending {
                    pending = false
                    return .frame(frame)
                }
                drained.fulfill()
                return .finished
            })
            let clock = try makeTimebase(at: .zero)
            player.state = (clock, true, 0, 1)
            wait(for: [drained], timeout: 2)
            player.state = (clock, false, 0, 1)
            XCTAssertTrue(layer.controlTimebase === clock)
        }

        let first = VideoPlayerProxyContext<MediaPlayerSurface>()
        first.node = surface
        try submitFrame(first)
        let originalClock = layer.controlTimebase
        first.node = surface
        XCTAssertTrue(layer.controlTimebase === originalClock)
        XCTAssertEqual(notifications, 1)

        let next = VideoPlayerProxyContext<MediaPlayerSurface>()
        next.node = surface
        XCTAssertNil(layer.controlTimebase)
        try submitFrame(next)
        XCTAssertEqual(notifications, 2)
    }

    func testRetryAfterRemovingTheFailedImageReleasesClockAndSignalsTheNewFrame() throws {
        let surface = MediaPlayerSurface()
        let player = VideoPlayerProxyContext<MediaPlayerSurface>()
        player.node = surface
        var notifications = 0
        surface.hasSentFramesToDisplay = { notifications += 1 }

        func display() throws {
            let frame = try makeFrame(at: .zero, duration: CMTime(value: 1, timescale: 30))
            var pending = true
            let drained = expectation(description: "Frame submitted")
            player.takeFrameAndQueue = (.mainQueue(), {
                if pending {
                    pending = false
                    return .frame(frame)
                }
                drained.fulfill()
                return .finished
            })
            let clock = try makeTimebase(at: .zero)
            player.state = (clock, true, 0, 1)
            wait(for: [drained], timeout: 2)
            player.state = (clock, false, 0, 1)
            XCTAssertTrue(surface.videoLayer?.controlTimebase === clock)
        }

        try display()
        XCTAssertEqual(notifications, 1)
        let first = surface.videoLayer?.controlTimebase
        surface.reset()
        XCTAssertTrue(surface.videoLayer?.controlTimebase === first)
        try display()
        XCTAssertEqual(notifications, 1)

        player.state = nil
        surface.reset(removeImage: true)
        XCTAssertNil(surface.videoLayer?.controlTimebase)
        XCTAssertEqual(notifications, 1)
        try display()
        XCTAssertEqual(notifications, 2)
        try display()
        XCTAssertEqual(notifications, 2)
    }

    func testReattachingPlayerDisconnectsTheOldSurface() throws {
        let player = VideoPlayerProxyContext<MediaPlayerSurface>()
        let first = MediaPlayerSurface()
        let second = MediaPlayerSurface()
        let clock = try makeTimebase(at: .zero)
        player.takeFrameAndQueue = (.mainQueue(), { .finished })
        player.state = (clock, false, 0, 1)
        player.node = first
        player.node = second
        XCTAssertNil(first.state)
        XCTAssertNil(first.takeFrameAndQueue)
        XCTAssertNil(first.updateVideoInHierarchy)
        XCTAssertTrue(second.state?.timebase === clock)
        XCTAssertNotNil(second.takeFrameAndQueue)
        var visibility: [Bool] = []
        player.updateVideoInHierarchy = { visibility.append($0) }
        first.isActive = false
        XCTAssertTrue(visibility.isEmpty)
        second.isActive = false
        XCTAssertEqual(visibility, [false])
    }

    func testNewStoryCanDisplayWhilePreviousFrameRequestIsBlocked() throws {
        let previous = VideoPlayerProxyContext<MediaPlayerSurface>()
        let current = VideoPlayerProxyContext<MediaPlayerSurface>()
        let surface = MediaPlayerSurface()
        let oldQueue = Queue()
        let frame = try makeFrame(at: .zero, duration: CMTime(value: 1, timescale: 30))
        let drained = expectation(description: "Old frame request completed")
        previous.state = (try makeTimebase(at: .zero), true, 0, 1)
        previous.takeFrameAndQueue = (oldQueue, { .finished })
        current.state = (try makeTimebase(at: .zero), true, 0, 1)
        var takes = 0
        var sent = false
        surface.hasSentFramesToDisplay = { sent = true }
        current.takeFrameAndQueue = (.mainQueue(), {
            takes += 1
            return takes == 1 ? .frame(frame) : .finished
        })
        oldQueue.queue.suspend()
        previous.node = surface
        current.node = surface
        XCTAssertTrue(sent)
        oldQueue.queue.resume()
        oldQueue.async {
            DispatchQueue.main.async { drained.fulfill() }
        }
        wait(for: [drained], timeout: 2)
        XCTAssertEqual(takes, 2)
    }

    func testClosedSurfaceDoesNotTakeAQueuedFrame() throws {
        let queue = Queue()
        let clock = try makeTimebase(at: .zero)
        let drained = expectation(description: "Reached the end of the player queue")
        var surface: MediaPlayerSurface? = MediaPlayerSurface()
        surface?.takeFrameAndQueue = (queue, {
            XCTFail("Read after close")
            return .finished
        })
        queue.queue.suspend()
        surface?.state = (clock, true, 0, 1)
        surface = nil
        queue.async { drained.fulfill() }
        queue.queue.resume()
        wait(for: [drained], timeout: 2)
    }

    func testPendingVideoReadUsesCurrentPlaybackTime() throws {
        let duration = CMTime(value: 1, timescale: 30)
        let target = CMTime(value: 7, timescale: 1)
        let frame = try makeFrame(at: .zero, duration: duration)
        func sent(from initial: CMTime, to current: CMTime) throws -> Bool {
            let queue = Queue()
            let surface = MediaPlayerSurface()
            let clock = try makeTimebase(at: initial)
            let drained = expectation(description: "Read after clock change")
            var sent = false
            var pending = true
            surface.hasSentFramesToDisplay = { sent = true }
            surface.takeFrameAndQueue = (queue, {
                if pending {
                    pending = false
                    return .frame(frame)
                }
                drained.fulfill()
                return .finished
            })
            queue.queue.suspend()
            surface.state = (clock, true, 0, 1)
            XCTAssertEqual(CMTimebaseSetTime(clock, time: current), noErr)
            queue.queue.resume()
            withExtendedLifetime(surface) {
                wait(for: [drained], timeout: 2)
            }
            return sent
        }
        XCTAssertFalse(try sent(from: .zero, to: target))
        XCTAssertTrue(try sent(from: target, to: .zero))
        XCTAssertTrue(try sent(from: .zero, to: CMTime(value: 1, timescale: 1000)))
    }

    func testQueuedRequestCannotConsumeFirstFrameAfterSeek() throws {
        let surface = MediaPlayerSurface()
        let queue = Queue()
        let target = CMTime(value: 7, timescale: 1)
        let before = try makeTimebase(at: .zero)
        let after = try makeTimebase(at: target)
        let frame = try makeFrame(at: target, duration: CMTime(value: 1, timescale: 30))
        let drained = expectation(description: "Read the only frame and reached the end")
        var pending = true
        var sent = false
        surface.hasSentFramesToDisplay = { sent = true }
        surface.takeFrameAndQueue = (queue, {
            if pending {
                pending = false
                return .frame(frame)
            }
            drained.fulfill()
            return .finished
        })
        queue.queue.suspend()
        surface.state = (before, true, 0, 1)
        surface.state = (after, true, 0, 1)
        queue.queue.resume()
        wait(for: [drained], timeout: 2)
        XCTAssertTrue(sent)
        XCTAssertTrue(surface.videoLayer?.controlTimebase === after)
    }

    func testRestoreStateBatchesMainDispatchAndNotifiesFirstFrameSent() throws {
        let surface = MediaPlayerSurface()
        let queue = Queue()
        let target = CMTime(value: 1, timescale: 1)
        let clock = try makeTimebase(at: target)
        let preroll = try makeFrame(at: CMTime(value: 29, timescale: 30), duration: CMTime(value: 1, timescale: 30))
        let display = try makeFrame(at: target, duration: CMTime(value: 1, timescale: 30))
        let drained = expectation(description: "Drained restoreState frames")
        var sentCount = 0
        var pending = true
        surface.hasSentFramesToDisplay = { sentCount += 1 }
        surface.takeFrameAndQueue = (queue, {
            if pending {
                pending = false
                return .restoreState(frames: [preroll, display], atSeconds: target.seconds, soft: false)
            }
            drained.fulfill()
            return .finished
        })
        surface.state = (clock, true, 0, 1)
        withExtendedLifetime(surface) {
            wait(for: [drained], timeout: 2)
        }
        XCTAssertEqual(sentCount, 1)
    }

    func testIsolatedMediaAudioTrackFrameRejectsEmptyPayload() {
        let empty = MediaDecodeAudioFrame(data: Data(), sampleCount: 0, sampleRate: 44100, channels: 2, pts: .zero, duration: .zero)
        XCTAssertNil(isolatedMediaAudioTrackFrame(empty, reset: false))
        let zeroSamples = MediaDecodeAudioFrame(data: Data([0, 0, 0, 0]), sampleCount: 0, sampleRate: 44100, channels: 2, pts: .zero, duration: .zero)
        XCTAssertNil(isolatedMediaAudioTrackFrame(zeroSamples, reset: false))
        let valid = MediaDecodeAudioFrame(data: Data([1, 2, 3, 4]), sampleCount: 1, sampleRate: 44100, channels: 2, pts: .zero, duration: MediaTime(value: 1, timescale: 44100))
        XCTAssertNotNil(isolatedMediaAudioTrackFrame(valid, reset: false))
    }

    func testDecodedAudioSharesOnlyTheFormatAcrossPackets() throws {
        func packet(_ count: Int, start: Int64, rate: Int = 44100, channels: Int = 2) -> MediaTrackFrame? {
            let data = Data(repeating: start == 0 ? 0 : 1, count: count * channels * 2)
            return isolatedMediaAudioTrackFrame(.init(data: data, sampleCount: count, sampleRate: rate, channels: channels, pts: .init(value: start, timescale: Int32(rate)), duration: .init(value: Int64(count), timescale: Int32(rate))), reset: start == 0)
        }

        let first = try XCTUnwrap(packet(441, start: 0))
        let second = try XCTUnwrap(packet(1024, start: 441))
        let firstSample = first.sampleBuffer as! CMSampleBuffer
        let secondSample = second.sampleBuffer as! CMSampleBuffer
        XCTAssertTrue(first.resetDecoder)
        XCTAssertFalse(second.resetDecoder)
        XCTAssertEqual(CMSampleBufferGetDuration(firstSample), CMSampleBufferGetPresentationTimeStamp(secondSample))
        XCTAssertEqual(CMSampleBufferGetDuration(secondSample), CMTime(value: 1024, timescale: 44100))
        XCTAssertEqual(CMSampleBufferGetNumSamples(firstSample), 441)
        XCTAssertEqual(CMSampleBufferGetNumSamples(secondSample), 1024)
        let firstData = try XCTUnwrap(CMSampleBufferGetDataBuffer(firstSample))
        let secondData = try XCTUnwrap(CMSampleBufferGetDataBuffer(secondSample))
        XCTAssertFalse(firstData === secondData)
        XCTAssertEqual(CMBlockBufferGetDataLength(firstData), 441 * 4)
        XCTAssertEqual(CMBlockBufferGetDataLength(secondData), 1024 * 4)
        let format = try XCTUnwrap(CMSampleBufferGetFormatDescription(firstSample))
        XCTAssertTrue(format === CMSampleBufferGetFormatDescription(secondSample))
        XCTAssertNil(packet(441, start: 0, rate: 48000))
        XCTAssertNil(packet(441, start: 0, channels: 1))
    }
}
