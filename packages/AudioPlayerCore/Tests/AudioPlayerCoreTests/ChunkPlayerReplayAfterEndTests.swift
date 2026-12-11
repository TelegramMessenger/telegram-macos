import AppKit
import AVFoundation
import Postbox
import SwiftSignalKit
import MediaPlayerCore
import ChunkMediaPlayer
import TelegramMediaPlayer
import XCTest

final class ChunkPlayerReplayAfterEndTests: XCTestCase {
    private static let initializeTempBox: Void = {
        TempBox.initializeShared(basePath: NSTemporaryDirectory() + "ChunkPlayerReplayTests-" + UUID().uuidString, processType: "tests", launchSpecificId: Int64.random(in: 0 ... Int64.max))
    }()

    private let frameCount = 30
    private let frameRate: Int32 = 15
    private var duration: Double { Double(frameCount) / Double(frameRate) }

    private func waitUntil(timeout: Double = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return condition()
    }

    private func makeVideo() throws -> TempBoxFile {
        _ = Self.initializeTempBox
        let file = TempBox.shared.tempFile(fileName: UUID().uuidString + ".mp4")
        let writer = try AVAssetWriter(outputURL: URL(fileURLWithPath: file.path), fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 96,
            AVVideoHeightKey: 64
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 96,
            kCVPixelBufferHeightKey as String: 64
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        for index in 0 ..< frameCount {
            guard waitUntil({ input.isReadyForMoreMediaData || writer.status == .failed }) else {
                throw NSError(domain: "ChunkPlayerReplayTests", code: 1)
            }
            if let error = writer.error { throw error }
            var buffer: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer), kCVReturnSuccess)
            let pixelBuffer = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            let bytes = CVPixelBufferGetBaseAddress(pixelBuffer)!.assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
            for y in 0 ..< 64 {
                for x in 0 ..< 96 {
                    let offset = y * stride + x * 4
                    bytes[offset] = UInt8((x + index * 3) % 256)
                    bytes[offset + 1] = UInt8((y + index * 5) % 256)
                    bytes[offset + 2] = UInt8(index * 2 % 256)
                    bytes[offset + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            XCTAssertTrue(adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: Int64(index), timescale: frameRate)))
        }
        input.markAsFinished()
        let finished = expectation(description: "write video")
        writer.finishWriting { finished.fulfill() }
        wait(for: [finished], timeout: 10)
        if let error = writer.error { throw error }
        XCTAssertEqual(writer.status, .completed)
        return file
    }

    private func playToEnd(_ restart: (ChunkMediaPlayerV2) -> Void) throws {
        XCTAssertTrue(Thread.isMainThread)
        _ = NSApplication.shared
        let file = try makeVideo()
        defer { TempBox.shared.dispose(file) }
        let part = ChunkMediaPlayerPart(startTime: 0, endTime: duration, content: .init(file: file), codecName: "h264", offsetTime: 0)
        let view = MediaPlayerView()
        view.frame = CGRect(x: 0, y: 0, width: 96, height: 64)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFront(nil)
        defer { window.close() }
        let player = ChunkMediaPlayerV2(params: .init(useV2Reader: true), source: .externalParts(.single(.init(duration: duration, content: .parts([part])))), video: true, enableSound: false, playerNode: view)
        var ended = 0
        player.actionAtEnd = .action({ ended += 1 })
        var latest: MediaPlayerStatus?
        let disposable = (player.status |> deliverOnMainQueue).start(next: { latest = $0 })
        defer {
            disposable.dispose()
            player.pause()
        }
        player.play()
        XCTAssertTrue(waitUntil(timeout: duration + 5) { ended == 1 })
        XCTAssertTrue(waitUntil { latest?.status == .paused })

        restart(player)

        XCTAssertTrue(waitUntil { latest?.status == .playing && (latest?.timestamp ?? .infinity) < duration / 2 })
        XCTAssertTrue(waitUntil { (latest?.timestamp ?? 0) > 0.2 })
        XCTAssertTrue(waitUntil(timeout: duration + 5) { ended == 2 })
        XCTAssertLessThanOrEqual(latest?.timestamp ?? .infinity, duration + 0.5)
    }

    func testPlayAfterReachingTheEndRestartsFromTheBeginning() throws {
        try playToEnd { $0.play() }
    }

    func testToggleAfterReachingTheEndRestartsFromTheBeginning() throws {
        try playToEnd { $0.togglePlayPause(faded: false) }
    }
}
