import AppKit
import AVFoundation
import MediaPlayerCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramMediaPlayer
import XCTest
@testable import MediaDecodeServer
@testable import TelegramMedia

private final class SilentAudio: PlatformAudio {
    private let clocks: PlatformAudio
    init(clocks: PlatformAudio) { self.clocks = clocks }
    func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput? { nil }
    func makeOutputClock() -> PlatformMediaClock { clocks.makeOutputClock() }
    func makeHostClock() -> PlatformMediaClock { clocks.makeHostClock() }
    func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation? { nil }
}

final class ChunkPlayerIntegrationTests: XCTestCase {
    private static let helpers: HeadlessIsolatedHelpers = {
        let helpers = HeadlessIsolatedHelpers(), core = MediaDecodeHelperCore()
        helpers.handle(IsolatedHelper.mediaDecode.name) { request, answer in
            DispatchQueue.global(qos: .userInitiated).async {
                switch core.answer(request, isCancelled: { false }) {
                case let .success(message): answer(.message(message))
                case let .failure(code): answer(.failure(code))
                }
            }
        }
        return helpers
    }()

    private var previous: PlatformServicing?

    override func setUp() {
        previous = Platform.current
        Platform.install(Platform.headless(isolatedHelpers: Self.helpers, videoSamples: previous as? PlatformVideoSamples, audio: previous.map { SilentAudio(clocks: $0.audio) }))
    }

    override func tearDown() {
        if let previous { Platform.install(previous) }
    }

    private func makeVideo(frameCount: Int) throws -> TempBoxFile {
        ensureTestTempBox()
        let file = TempBox.shared.tempFile(fileName: UUID().uuidString + ".mp4")
        let writer = try AVAssetWriter(outputURL: URL(fileURLWithPath: file.path), fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 96, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 96, kCVPixelBufferHeightKey as String: 64])
        writer.add(input); XCTAssertTrue(writer.startWriting()); writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        for index in 0 ..< frameCount {
            guard waitUntil({ input.isReadyForMoreMediaData || writer.status == .failed }) else { throw NSError(domain: "ChunkPlayerIntegrationTests", code: 1) }
            if let error = writer.error { throw error }
            var buffer: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer), kCVReturnSuccess)
            let px = try XCTUnwrap(buffer); CVPixelBufferLockBaseAddress(px, [])
            var bytes = try XCTUnwrap(lockedPixelBufferBytes(px)); let stride = CVPixelBufferGetBytesPerRow(px)
            for y in 0 ..< 64 {
                for x in 0 ..< 96 {
                    let o = y * stride + x * 4
                    bytes[o] = UInt8((x + index * 3) % 256); bytes[o + 1] = UInt8((y + index * 5) % 256); bytes[o + 2] = UInt8(index * 2 % 256); bytes[o + 3] = 255
                }
            }
            XCTAssertTrue(writeLockedPixelBufferBytes(px, bytes)); CVPixelBufferUnlockBaseAddress(px, [])
            XCTAssertTrue(adaptor.append(px, withPresentationTime: CMTime(value: Int64(index), timescale: 15)))
        }
        input.markAsFinished()
        let done = expectation(description: "write video"); writer.finishWriting { done.fulfill() }; wait(for: [done], timeout: 10)
        if let error = writer.error { throw error }
        XCTAssertEqual(writer.status, .completed)
        return file
    }

    private func withPlayer(frameCount: Int, body: (ChunkMediaPlayerV2, MediaPlayerView, Double) throws -> Void) throws {
        XCTAssertTrue(Thread.isMainThread); _ = NSApplication.shared
        let duration = Double(frameCount) / 15.0, file = try makeVideo(frameCount: frameCount)
        defer { TempBox.shared.dispose(file) }
        let part = ChunkMediaPlayerPart(startTime: 0, endTime: duration, content: .init(file: file), codecName: "h264", offsetTime: 0)
        let view = MediaPlayerView(); view.frame = CGRect(x: 0, y: 0, width: 96, height: 64)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view; window.orderFront(nil); defer { window.close() }
        let player = ChunkMediaPlayerV2(params: .init(useV2Reader: true), source: .externalParts(.single(.init(duration: duration, content: .parts([part])))), video: true, enableSound: false, playerNode: view)
        defer { player.pause() }
        try body(player, view, duration)
    }

    private func playToEnd(_ restart: @escaping (ChunkMediaPlayerV2) -> Void) throws {
        try withPlayer(frameCount: 30) { player, _, duration in
            var ended = 0, latest: MediaPlayerStatus?
            player.actionAtEnd = .action({ ended += 1 })
            let d = (player.status |> deliverOnMainQueue).start(next: { latest = $0 }); defer { d.dispose() }
            player.play()
            XCTAssertTrue(waitUntil(timeout: duration + 5) { ended == 1 })
            XCTAssertTrue(waitUntil { latest?.status == .paused })
            restart(player)
            XCTAssertTrue(waitUntil { latest?.status == .playing && (latest?.timestamp ?? .infinity) < duration / 2 })
            XCTAssertTrue(waitUntil { (latest?.timestamp ?? 0) > 0.2 })
            XCTAssertTrue(waitUntil(timeout: duration + 5) { ended == 2 })
            XCTAssertLessThanOrEqual(latest?.timestamp ?? .infinity, duration + 0.5)
        }
    }

    func testPlayAfterReachingTheEndRestartsFromTheBeginning() throws { try playToEnd { $0.play() } }
    func testToggleAfterReachingTheEndRestartsFromTheBeginning() throws { try playToEnd { $0.togglePlayPause(faded: false) } }

    func testAGifPlaysARealFileAndLoops() throws {
        let file = try makeVideo(frameCount: 9)
        defer { TempBox.shared.dispose(file) }
        let surface = GIFPlayerSurface()
        func seconds() -> Double? { surface.controlTimebase?.seconds }
        surface.set(data: AVGifData.dataFrom(file.path))
        XCTAssertTrue(waitUntil { (seconds() ?? 0) > 0.3 })
        let first = try XCTUnwrap(surface.controlTimebase)
        XCTAssertTrue(waitUntil { surface.controlTimebase.map { $0 !== first } == true })
        XCTAssertLessThan(try XCTUnwrap(seconds()), 0.6)
        XCTAssertNotEqual(surface.layer.status, .failed)
        surface.set(data: nil)
        XCTAssertTrue(waitUntil { surface.controlTimebase == nil })
    }

    func testPausedSeekOnlyFinishesForTheLatestFrame() throws {
        try withPlayer(frameCount: 45) { player, view, _ in
            var latest: MediaPlayerStatus?
            var completed: [Int] = []
            let subscription = player.status.start(next: { status in
                latest = status
                if status.status == .paused { completed.append(status.seekId) }
            })
            defer { subscription.dispose() }
            XCTAssertTrue(waitUntil { latest?.status == .paused })
            let initial = try XCTUnwrap(latest).seekId
            player.onVideoFrameDimensions = { [weak player] _ in
                player?.onVideoFrameDimensions = nil
                player?.seek(timestamp: 1.5, play: false)
            }
            player.seek(timestamp: 0.5, play: false)
            XCTAssertTrue(waitUntil { completed.last == initial + 2 })
            XCTAssertFalse(completed.contains(initial + 1))
            XCTAssertEqual(try XCTUnwrap(latest).timestamp, 1.5, accuracy: 0.01)
            view.preventsCapture = true
            player.seek(timestamp: 1, play: false)
            XCTAssertTrue(waitUntil { completed.last == initial + 3 })
            XCTAssertEqual(try XCTUnwrap(latest).timestamp, 1, accuracy: 0.01)
        }
    }

    func testMediaCommandsPauseAndResumeRealVideoPlayback() throws {
        try withPlayer(frameCount: 120) { player, view, _ in
            let controls = try XCTUnwrap(Platform.current.mediaControls as? MemoryMediaControls)
            let owner = MediaPlaybackControlCenter()
            owner.play = { player.play(); return true }; owner.pause = { player.pause(); return true }
            owner.togglePlayPause = { player.togglePlayPause(faded: false); return true }
            owner.activate(); owner.updateControlsAvaiability(nextEnabled: false, prevEnabled: false, seekEnabled: false)
            var latest: MediaPlayerStatus?
            let d = (player.status |> deliverOnMainQueue).start(next: { latest = $0; owner.setupNowPlaying(videoTitle: "Generated video", status: $0) })
            defer { d.dispose(); owner.clearNowPlaying() }
            player.play()
            XCTAssertTrue(waitUntil { latest?.status == .playing && (latest?.timestamp ?? 0) > 0.2 })
            if #available(macOS 14.4, *) { XCTAssertTrue(waitUntil { view.videoLayer?.sampleBufferRenderer.displayedPixelBuffer() != nil }) }
            XCTAssertEqual(controls.item?.state, .playing)
            let gen = owner.commandGeneration
            XCTAssertTrue(owner.performCommand(generation: gen) { $0.togglePlayPause() })
            XCTAssertTrue(waitUntil { latest?.status == .paused })
            let paused = try XCTUnwrap(latest?.timestamp)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            XCTAssertEqual(try XCTUnwrap(latest?.timestamp), paused, accuracy: 0.03)
            XCTAssertEqual(controls.item?.state, .paused)
            XCTAssertTrue(owner.performCommand(generation: gen) { $0.togglePlayPause() })
            XCTAssertTrue(waitUntil { latest?.status == .playing && (latest?.timestamp ?? 0) > paused + 0.2 })
            XCTAssertTrue(owner.performCommand(generation: gen) { $0.pause() })
            XCTAssertTrue(waitUntil { latest?.status == .paused })
            XCTAssertTrue(owner.performCommand(generation: gen) { $0.play() })
            XCTAssertTrue(waitUntil { latest?.status == .playing })
            player.pause(); XCTAssertTrue(waitUntil { latest?.status == .paused })
            owner.clearNowPlaying()
            XCTAssertFalse(owner.performCommand(generation: gen) { $0.play() })
            XCTAssertEqual(latest?.status, .paused); XCTAssertNil(controls.item)
        }
    }
}
