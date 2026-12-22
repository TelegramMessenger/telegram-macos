import CoreMedia
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaPlayer
import XCTest
@testable import MediaPlayerCore

final class MediaPlayerAudioRendererTests: XCTestCase {
    private final class Tap: MediaPlayerAudioTap {
        let tapIsActive = true
        var tapActivation = 1
        var indices: [Int64] = []
        var restarts: [Bool] = []
        var sizes: [Int] = []

        func feedAudioTap(_ data: Data, sampleIndex: Int64, restart: Bool) {
            indices.append(sampleIndex)
            restarts.append(restart)
            sizes.append(data.count)
        }
    }

    private final class EndedAudio: MediaPlayerTrackFrameBuffer {
        let duration = CMTime(value: 60, timescale: 1)
        let rotationAngle = 0.0
        let aspect = 1.0
        let hasFrames = false
        let hasFailed = false
        var statusUpdated: () -> Void = {}
        var onStatus: () -> Void = {}

        func takeFrame() -> MediaTrackFrameResult { .finished }
        func status(at timestamp: Double) -> MediaTrackFrameBufferStatus {
            onStatus()
            return .finished(at: 60)
        }
    }

    func testVolumeFollowsACubicGainCurve() {
        XCTAssertEqual(perceptualAudioGain(for: 0), 0)
        XCTAssertEqual(perceptualAudioGain(for: 0.5), 0.125, accuracy: 0.0001)
        XCTAssertEqual(perceptualAudioGain(for: 1), 1)
        XCTAssertEqual(perceptualAudioGain(for: cbrt(0.7)), 0.7, accuracy: 0.0001)
        XCTAssertEqual(perceptualAudioGain(for: -1), 0)
        XCTAssertEqual(perceptualAudioGain(for: 2), 1)
        XCTAssertEqual(perceptualAudioGain(for: .nan), 0)
        XCTAssertEqual(perceptualAudioGain(for: .infinity), 0)
    }

    private func makePlayer(queue: Queue) throws -> MediaPlayerContext {
        initializeAccountManagement()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let encryption = ValueBoxEncryptionParameters(
            forceEncryptionIfNoSet: false,
            key: try XCTUnwrap(ValueBoxEncryptionParameters.Key(data: Data(repeating: 7, count: 32))),
            salt: try XCTUnwrap(ValueBoxEncryptionParameters.Salt(data: Data(repeating: 9, count: 16)))
        )
        let opened = expectation(description: "Opened temporary storage")
        var storage: Postbox?
        let setup = (openPostbox(basePath: root.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> deliverOnMainQueue).start(next: { result in
                if case let .postbox(postbox) = result {
                    storage = postbox
                    opened.fulfill()
                }
            })
        wait(for: [opened], timeout: 15)
        setup.dispose()
        let postbox = try XCTUnwrap(storage)
        var player: MediaPlayerContext!
        queue.sync {
            player = MediaPlayerContext(queue: queue, playerStatus: ValuePromise(ignoreRepeated: true), postbox: postbox, userLocation: .other, userContentType: .audio, resourceReference: .standalone(resource: LocalFileMediaResource(fileId: 1)), streamable: false, video: false, isSeekable: true, preferSoftwareDecoding: false, playAutomatically: false, enableSound: true, baseRate: 1, volume: 0, fetchAutomatically: false, playAndRecord: false, audioFeatureTap: nil, resourceSize: nil, appliesContentFilter: false)
        }
        return player
    }

    private func finishSeek(_ player: MediaPlayerContext, with audio: EndedAudio, at time: CMTime = .zero) {
        player.seekingCompleted(seekResult: DecodedMediaFrameSourceSeekResult(buffers: DecodedMediaPlaybackBuffers(audioBuffer: audio, videoBuffer: nil), extraDecodedVideoFrames: [], timestamp: time))
    }

    private func settledRate(_ renderer: MediaPlayerAudioRenderer) -> Double {
        let settled = DispatchSemaphore(value: 0)
        renderer.isOutputRunning { _ in settled.signal() }
        XCTAssertEqual(settled.wait(timeout: .now() + 4), .success)
        return CMTimebaseGetRate(renderer.audioTimebase)
    }

    private func tick(_ audio: EndedAudio, _ renderer: MediaPlayerAudioRenderer, at rate: Double) -> XCTestExpectation {
        let ticked = expectation(description: "Renderer clock reached the player at \(rate)")
        ticked.assertForOverFulfill = false
        audio.onStatus = {
            if CMTimebaseGetRate(renderer.audioTimebase) == rate { ticked.fulfill() }
        }
        return ticked
    }

    func testPlayerStartsOneRendererPerAudioSession() throws {
        let queue = Queue()
        var player: MediaPlayerContext! = try makePlayer(queue: queue)
        defer { queue.sync { player = nil } }
        var first: MediaPlayerAudioRenderer!
        queue.sync {
            player.play()
            first = player.audioRenderer?.renderer
        }
        let renderer = try XCTUnwrap(first)
        XCTAssertEqual(settledRate(renderer), 0)

        let opening = EndedAudio()
        let playing = tick(opening, renderer, at: 1)
        queue.sync { finishSeek(player, with: opening) }
        wait(for: [playing], timeout: 4)
        queue.sync { XCTAssertTrue(player.audioRenderer?.renderer === renderer) }

        var faster: XCTestExpectation!
        queue.sync {
            faster = tick(opening, renderer, at: 2)
            player.setBaseRate(2)
        }
        wait(for: [faster], timeout: 4)

        let sought = EndedAudio()
        let resumed = tick(sought, renderer, at: 2)
        queue.sync {
            player.seek(timestamp: 5)
            finishSeek(player, with: sought, at: CMTime(value: 5, timescale: 1))
        }
        wait(for: [resumed], timeout: 4)
        XCTAssertGreaterThanOrEqual(CMTimebaseGetTime(renderer.audioTimebase).seconds, 5)

        queue.sync {
            XCTAssertTrue(player.audioRenderer?.renderer === renderer)
            player.setSoundEnabled(false)
            finishSeek(player, with: EndedAudio())
            XCTAssertNil(player.audioRenderer)
            player.pause(lostAudioSession: false)
            player.setSoundEnabled(true)
            XCTAssertNil(player.audioRenderer)
            finishSeek(player, with: EndedAudio())
            guard let restored = player.audioRenderer?.renderer else { return XCTFail("Missing renderer after seek") }
            XCTAssertFalse(restored === renderer)
            XCTAssertEqual(settledRate(restored), 0)
        }
        XCTAssertFalse(outputRunning(renderer))
    }

    func testQueuedRendererCallbackDoesNotRetainClosedPlayer() throws {
        let queue = Queue()
        let audio = EndedAudio()
        var player: MediaPlayerContext! = try makePlayer(queue: queue)
        let released = { [weak player] in player == nil }
        var renderer: MediaPlayerAudioRenderer!
        queue.sync {
            player.play()
            renderer = player.audioRenderer?.renderer
        }
        let playing = tick(audio, try XCTUnwrap(renderer), at: 1)
        queue.sync { finishSeek(player, with: audio) }
        wait(for: [playing], timeout: 4)
        queue.sync {
            renderer.setBaseRate(2)
            XCTAssertEqual(settledRate(renderer), 2)
            audio.onStatus = { XCTFail("Tick after close") }
            player = nil
            XCTAssertTrue(released())
        }
        queue.sync {}
    }

    private func makeRenderer(_ tap: Tap) -> MediaPlayerAudioRenderer {
        MediaPlayerAudioRenderer(playAndRecord: false, forceAudioToSpeaker: false, baseRate: 1, volume: 0, audioFeatureTap: tap, updatedRate: {}, audioPaused: {})
    }

    private func packet(at time: CMTime) throws -> MediaTrackFrame {
        let data = Data(repeating: 0, count: 441 * 4)
        return try XCTUnwrap(isolatedMediaAudioTrackFrame(.init(data: data, sampleCount: 441, sampleRate: 44100, channels: 2, pts: time, duration: CMTime(value: 1, timescale: 100)), reset: true))
    }

    private func prefill(_ renderer: MediaPlayerAudioRenderer) throws {
        let packets = try (0 ..< 150).map { try packet(at: CMTime(value: Int64(700 + $0), timescale: 100)) }
        let drained = expectation(description: "All packets buffered")
        var iterator = packets.makeIterator()
        renderer.setRate(0)
        renderer.beginRequestingFrames(queue: DispatchQueue(label: "audio.prefill")) {
            guard let packet = iterator.next() else {
                drained.fulfill()
                return .finished
            }
            return .frame(packet)
        }
        wait(for: [drained], timeout: 4)
    }

    private func outputRunning(_ renderer: MediaPlayerAudioRenderer) -> Bool {
        let checked = expectation(description: "Checked audio output")
        var running = false
        renderer.isOutputRunning {
            running = $0
            checked.fulfill()
        }
        wait(for: [checked], timeout: 4)
        return running
    }

    func testChangingOutputPreservesPausedAudioUntilSeek() throws {
        let tap = Tap()
        let renderer = makeRenderer(tap)
        defer { renderer.stop() }
        try prefill(renderer)
        XCTAssertFalse(outputRunning(renderer))
        XCTAssertEqual(tap.indices.count, 150)
        for change in [AudioNotification.audioOutputDeviceDidChange, .mixStereo] {
            if change == .mixStereo { renderer.start() }
            NotificationCenter.default.post(name: change.notificationName, object: nil)
            tap.tapActivation += 1
            renderer.primeAudioFeatures()
            XCTAssertFalse(outputRunning(renderer))
            XCTAssertEqual(tap.indices.last, 7 * 44100)
            XCTAssertEqual(tap.sizes.last, 150 * 441 * 4)
            XCTAssertEqual(tap.restarts.last, true)
        }
        let count = tap.indices.count
        renderer.flushBuffers(at: .zero) {}
        tap.tapActivation += 1
        renderer.primeAudioFeatures()
        XCTAssertFalse(outputRunning(renderer))
        XCTAssertEqual(tap.indices.count, count)
    }

    func testChangingOutputRestartsPlayingAudioAtTheUnreadSamples() throws {
        let anchored = DispatchSemaphore(value: 0)
        let renderer = MediaPlayerAudioRenderer(playAndRecord: false, forceAudioToSpeaker: false, baseRate: 1, volume: 0, updatedRate: { anchored.signal() }, audioPaused: {})
        defer { renderer.stop() }
        try prefill(renderer)
        renderer.setRate(1)
        try XCTSkipUnless(outputRunning(renderer), "Audio output is unavailable")
        XCTAssertEqual(anchored.wait(timeout: .now() + 3), .success)
        NotificationCenter.default.post(name: AudioNotification.audioOutputDeviceDidChange.notificationName, object: nil)
        XCTAssertTrue(outputRunning(renderer))
        XCTAssertEqual(anchored.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 1)
        XCTAssertGreaterThan(CMTimebaseGetTime(renderer.audioTimebase).seconds, 7)
    }

    func testFirstPacketAfterAnUnderrunReanchorsTheVideoClock() throws {
        let anchored = DispatchSemaphore(value: 0)
        let waiting = DispatchSemaphore(value: 0)
        let refill = DispatchSemaphore(value: 0)
        let renderer = MediaPlayerAudioRenderer(playAndRecord: false, forceAudioToSpeaker: false, baseRate: 1, volume: 0, updatedRate: { anchored.signal() }, audioPaused: {})
        defer {
            refill.signal()
            renderer.endRequestingFrames()
            renderer.stop()
        }
        let packets = try (0 ..< 110).map { try packet(at: CMTime(value: Int64(700 + $0), timescale: 100)) }
        var index = 0
        renderer.setRate(0)
        renderer.beginRequestingFrames(queue: DispatchQueue(label: "audio.underrun")) {
            if index == 10 {
                waiting.signal()
                guard refill.wait(timeout: .now() + 10) == .success else { return .finished }
            }
            guard index < packets.count else { return .finished }
            defer { index += 1 }
            return .frame(packets[index])
        }
        XCTAssertEqual(waiting.wait(timeout: .now() + 3), .success)
        renderer.setRate(1)
        try XCTSkipUnless(outputRunning(renderer), "Audio output is unavailable")
        XCTAssertEqual(anchored.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(anchored.wait(timeout: .now() + 0.3), .timedOut)
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 0)
        XCTAssertEqual(CMTimebaseGetTime(renderer.audioTimebase).seconds, 7.1, accuracy: 0.0001)
        let refillStart = ProcessInfo.processInfo.systemUptime
        refill.signal()
        XCTAssertEqual(anchored.wait(timeout: .now() + 3), .success)
        let playbackTime = CMTimebaseGetTime(renderer.audioTimebase).seconds
        let elapsed = ProcessInfo.processInfo.systemUptime - refillStart
        XCTAssertGreaterThanOrEqual(playbackTime, 7.09)
        XCTAssertLessThanOrEqual(playbackTime, 7.11 + elapsed)
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 1)
    }

    func testLowWaterDuringPendingReadPreservesFirstPacketAfterBuffering() throws {
        let queue = DispatchQueue(label: "audio.refill")
        let tap = Tap()
        let anchored = DispatchSemaphore(value: 0)
        let pending = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let renderer = MediaPlayerAudioRenderer(playAndRecord: false, forceAudioToSpeaker: false, baseRate: 1, volume: 0, audioFeatureTap: tap, updatedRate: { anchored.signal() }, audioPaused: {})
        defer {
            resume.signal()
            renderer.endRequestingFrames()
            renderer.stop()
        }
        let first = try packet(at: .zero)
        let next = try packet(at: CMTime(value: 1, timescale: 100))
        let finished = expectation(description: "Refilled audio")
        var index = 0
        let read: () -> MediaTrackFrameResult = {
            defer { index += 1 }
            switch index {
            case 0:
                return .frame(first)
            case 1:
                pending.signal()
                XCTAssertEqual(resume.wait(timeout: .now() + 10), .success)
                return .noFrames
            case 2:
                return .frame(next)
            default:
                finished.fulfill()
                return .finished
            }
        }
        renderer.setRate(0)
        renderer.beginRequestingFrames(queue: queue, takeFrame: read)
        XCTAssertEqual(pending.wait(timeout: .now() + 3), .success)
        renderer.setRate(1)
        try XCTSkipUnless(outputRunning(renderer), "Audio output is unavailable")
        XCTAssertEqual(anchored.wait(timeout: .now() + 3), .success)
        let drained = expectation(description: "Completed pending reads")
        renderer.isOutputRunning { _ in
            resume.signal()
            queue.sync {}
            drained.fulfill()
        }
        wait(for: [drained], timeout: 4)
        renderer.beginRequestingFrames(queue: queue, takeFrame: read)
        wait(for: [finished], timeout: 4)
        XCTAssertEqual(tap.indices, [0, 441])
    }

    func testWaitingForInitialSeekStopsSilentOutputAndResumesAtTheFirstPacket() throws {
        let anchored = DispatchSemaphore(value: 0)
        let renderer = MediaPlayerAudioRenderer(playAndRecord: false, forceAudioToSpeaker: false, baseRate: 1, volume: 0, updatedRate: { anchored.signal() }, audioPaused: {})
        let output = MediaPlayerAudioRendererContext(renderer: renderer)
        defer { output.stop() }
        output.start()
        try XCTSkipUnless(outputRunning(renderer), "Audio output is unavailable")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 4.2))
        XCTAssertFalse(outputRunning(renderer))
        let target = CMTime(value: 7, timescale: 1)
        renderer.flushBuffers(at: target) {}
        output.start()
        output.setRate(1)
        XCTAssertTrue(outputRunning(renderer))
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 0)
        XCTAssertEqual(CMTimebaseGetTime(renderer.audioTimebase), target)
        let first = try packet(at: target)
        var pending = true
        renderer.beginRequestingFrames(queue: DispatchQueue(label: "audio.open")) {
            guard pending else { return .finished }
            pending = false
            return .frame(first)
        }
        XCTAssertEqual(anchored.wait(timeout: .now() + 3), .success)
        output.start()
        XCTAssertTrue(outputRunning(renderer))
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 1)
        XCTAssertGreaterThanOrEqual(CMTimebaseGetTime(renderer.audioTimebase), target)
    }

    func testBufferingTicksDoNotKeepSilentOutputRunning() throws {
        let renderer = makeRenderer(Tap())
        defer { renderer.stop() }
        renderer.setRate(1)
        try XCTSkipUnless(outputRunning(renderer), "Audio output is unavailable")
        renderer.setRate(0)
        XCTAssertTrue(outputRunning(renderer))
        for _ in 0 ..< 14 {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
            renderer.setRate(0)
        }
        XCTAssertFalse(outputRunning(renderer))
        renderer.setRate(1)
        XCTAssertTrue(outputRunning(renderer))
    }

    func testVideoClockResumesAfterTheLastAudioPacket() throws {
        let anchored = DispatchSemaphore(value: 0)
        let renderer = MediaPlayerAudioRenderer(playAndRecord: false, forceAudioToSpeaker: false, baseRate: 1, volume: 0, updatedRate: { anchored.signal() }, audioPaused: {})
        defer { renderer.stop() }
        let queue = DispatchQueue(label: "audio.tail")
        let drained = expectation(description: "Reached audio end")
        let last = try packet(at: CMTime(value: 7, timescale: 1))
        var pending = true
        renderer.setRate(0)
        renderer.beginRequestingFrames(queue: queue) {
            guard pending else {
                drained.fulfill()
                return .finished
            }
            pending = false
            return .frame(last)
        }
        wait(for: [drained], timeout: 3)
        queue.sync {}
        renderer.setRate(1)
        try XCTSkipUnless(outputRunning(renderer), "Audio output is unavailable")
        XCTAssertEqual(anchored.wait(timeout: .now() + 3), .success)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        renderer.setRate(0)
        XCTAssertTrue(outputRunning(renderer))
        let paused = CMTimebaseGetTime(renderer.audioTimebase).seconds
        XCTAssertGreaterThan(paused, 7.01)
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 0)
        renderer.setBaseRate(2)
        renderer.setRate(2)
        XCTAssertTrue(outputRunning(renderer))
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 2)
        XCTAssertGreaterThanOrEqual(CMTimebaseGetTime(renderer.audioTimebase).seconds, paused)
    }

    func testSeekingPastAudioDoesNotWaitForAPacketButBufferingDoes() throws {
        let renderer = makeRenderer(Tap())
        defer { renderer.stop() }
        let queue = DispatchQueue(label: "audio.pastEnd")
        for ended in [true, false] {
            let read = expectation(description: "Empty track read")
            renderer.setRate(0)
            renderer.flushBuffers(at: CMTime(value: 7, timescale: 1)) {}
            renderer.beginRequestingFrames(queue: queue) {
                read.fulfill()
                return ended ? .finished : .noFrames
            }
            wait(for: [read], timeout: 3)
            queue.sync {}
            renderer.setRate(1)
            _ = outputRunning(renderer)
            XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), ended ? 1 : 0)
        }
    }

    func testRateSelectedWhileOutputIsStoppedAnchorsFirstPacket() throws {
        let anchored = DispatchSemaphore(value: 0)
        let renderer = MediaPlayerAudioRenderer(playAndRecord: false, forceAudioToSpeaker: false, baseRate: 1, volume: 0, updatedRate: { anchored.signal() }, audioPaused: {})
        defer {
            renderer.endRequestingFrames()
            renderer.stop()
        }
        let packets = try (0 ..< 100).map { try packet(at: CMTime(value: Int64($0), timescale: 100)) }
        renderer.setRate(0)
        renderer.setBaseRate(1.5)
        renderer.setBaseRate(2)
        var iterator = packets.makeIterator()
        renderer.beginRequestingFrames(queue: DispatchQueue(label: "audio.rate")) {
            guard let packet = iterator.next() else {
                return .finished
            }
            return .frame(packet)
        }
        renderer.setRate(2)
        let started = expectation(description: "Checked audio output")
        var running = false
        renderer.isOutputRunning {
            running = $0
            started.fulfill()
        }
        wait(for: [started], timeout: 4)
        try XCTSkipUnless(running, "Audio output is unavailable")
        XCTAssertEqual(anchored.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 2)
        for _ in 0 ..< 440 {
            renderer.setRate(2)
        }
        XCTAssertTrue(outputRunning(renderer))
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 2)
        renderer.setRate(0)
        XCTAssertTrue(outputRunning(renderer))
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 0)
        renderer.stop()
        XCTAssertFalse(outputRunning(renderer))
    }

    func testRepeatedRateUpdatesPreservePauseSeekAndOutputRestart() throws {
        let anchored = DispatchSemaphore(value: 0)
        let renderer = MediaPlayerAudioRenderer(playAndRecord: false, forceAudioToSpeaker: false, baseRate: 1, volume: 0, updatedRate: { anchored.signal() }, audioPaused: {})
        let output = MediaPlayerAudioRendererContext(renderer: renderer)
        defer { output.stop() }
        func tick(_ rate: Double) {
            for _ in 0 ..< 440 {
                output.setRate(rate)
            }
        }

        tick(0)
        XCTAssertFalse(outputRunning(renderer))
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 0)
        try prefill(renderer)
        tick(1)
        try XCTSkipUnless(outputRunning(renderer), "Audio output is unavailable")
        XCTAssertEqual(anchored.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 1)
        tick(0)
        renderer.flushBuffers(at: CMTime(value: 7, timescale: 1)) {}
        tick(0)
        XCTAssertTrue(outputRunning(renderer))
        XCTAssertEqual(CMTimebaseGetTime(renderer.audioTimebase).seconds, 7, accuracy: 0.001)
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 0)
        renderer.setBaseRate(2)
        tick(2)
        XCTAssertTrue(outputRunning(renderer))
        output.stop()
        XCTAssertFalse(outputRunning(renderer))
        try prefill(renderer)
        tick(2)
        XCTAssertTrue(outputRunning(renderer))
        XCTAssertEqual(anchored.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(CMTimebaseGetRate(renderer.audioTimebase), 2)
    }

    func testInFlightAudioBeforeSeekCannotEnterFlushedBuffer() throws {
        let queue = DispatchQueue(label: "audio.seek")
        let tap = Tap()
        let renderer = makeRenderer(tap)
        let target = CMTime(value: 7, timescale: 1)
        let old = try packet(at: .zero)
        let current = try packet(at: target)
        let sought = expectation(description: "Seek during a read")
        renderer.beginRequestingFrames(queue: queue) {
            renderer.endRequestingFrames()
            renderer.flushBuffers(at: target) { sought.fulfill() }
            return .frame(old)
        }
        wait(for: [sought], timeout: 2)
        queue.sync {}
        var pending = true
        let drained = expectation(description: "Delivered the new packet")
        renderer.beginRequestingFrames(queue: queue) {
            if pending {
                pending = false
                return .frame(current)
            }
            renderer.isOutputRunning { _ in
                XCTAssertEqual(tap.indices, [7 * 44100])
                XCTAssertEqual(tap.restarts, [true])
                drained.fulfill()
            }
            return .finished
        }
        wait(for: [drained], timeout: 2)
    }

    func testEndingAudioRequestsCancelsQueuedRead() {
        let queue = DispatchQueue(label: "audio.cancel")
        let renderer = makeRenderer(Tap())
        let ended = expectation(description: "Stopped requesting audio")
        queue.suspend()
        renderer.beginRequestingFrames(queue: queue) {
            XCTFail("Read after the request ended")
            return .finished
        }
        renderer.endRequestingFrames()
        renderer.isOutputRunning { _ in ended.fulfill() }
        wait(for: [ended], timeout: 2)
        queue.resume()
        queue.sync {}
    }

    func testBlockedReadDoesNotRetainClosedAudioRendererResources() {
        let queue = DispatchQueue(label: "audio.close")
        let witness = makeRenderer(Tap())
        let ready = expectation(description: "Queued the read")
        let closed = expectation(description: "Drained renderer cleanup")
        weak var retained: Tap?
        queue.suspend()
        autoreleasepool {
            let tap = Tap()
            retained = tap
            let renderer = makeRenderer(tap)
            renderer.beginRequestingFrames(queue: queue) {
                XCTFail("Read after close")
                return .finished
            }
            witness.isOutputRunning { _ in ready.fulfill() }
            wait(for: [ready], timeout: 2)
        }
        witness.isOutputRunning { _ in closed.fulfill() }
        wait(for: [closed], timeout: 2)
        XCTAssertNil(retained)
        queue.resume()
        queue.sync {}
    }
}
