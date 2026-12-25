import Foundation
import LottiePlayer
import MediaPlayerAudio
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import MediaPlayerCore

final class MediaPlayerWithoutOutputTests: XCTestCase {
    private final class Sound: DecodedMediaFrameSource {
        private let sinks = Bag<(DecodedMediaTrackEvent) -> Void>()
        private let seconds: Double
        private var made = 0

        init(seconds: Double) { self.seconds = seconds }

        func addEventSink(_ f: @escaping (DecodedMediaTrackEvent) -> Void) -> Int { sinks.add(f) }
        func removeEventSink(_ index: Int) { sinks.remove(index) }
        func seek(timestamp: Double) -> Signal<QueueLocalObject<DecodedMediaFrameSourceSeekResult>, MediaFrameSourceSeekError> { .fail(.generic) }

        func generateFrames(until timestamp: Double, types: [MediaTrackFrameType]) {
            var chunks: [DecodedMediaFrame] = []
            while Double(made) / 10 < min(seconds, timestamp) {
                chunks.append(PCMAudioChunk(samples: Data(count: 4410 * PCMAudioChunk.bytesPerFrame), sampleIndex: Int64(made * 4410),
                                            startSeconds: Double(made) / 10, endSeconds: Double(made + 1) / 10))
                made += 1
            }
            if !chunks.isEmpty { sinks.copyItems().forEach { $0(.decodedFrames(chunks)) } }
            if Double(made) / 10 >= seconds { sinks.copyItems().forEach { $0(.decodedEndOfStream(.audio)) } }
        }
    }

    private final class Picture: MediaPlayerTrackFrameBuffer {
        let duration = 3.0
        let rotationAngle = 0.0
        let aspect = 1.0
        let hasFrames = false
        let hasFailed = false
        var statusUpdated: () -> Void = {}
        private(set) var shownUntil = 0.0

        func takeFrame() -> DecodedMediaFrameResult { .noFrames }
        func status(at timestamp: Double) -> MediaTrackFrameBufferStatus {
            shownUntil = max(shownUntil, timestamp)
            return timestamp < 3 ? .full(until: min(3, timestamp + 1 / 30)) : .finished(at: 3)
        }
    }

    private func openStorage() throws -> Postbox {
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
        return try XCTUnwrap(storage)
    }

    private func playToTheEnd(seconds: Double, picture: Picture?) throws {
        let previous = Platform.current
        Platform.install(Platform.headless(audio: UnavailableAudio()))
        defer { Platform.install(previous) }
        let storage = try openStorage()
        let queue = Queue()
        let status = ValuePromise<MediaPlayerStatus>(ignoreRepeated: true)
        let ended = expectation(description: "Played to the end")
        ended.assertForOverFulfill = false
        var hasPlayed = false
        let watch = status.get().start(next: { status in
            hasPlayed = hasPlayed || status.status == .playing
            if hasPlayed, status.status == .paused, status.timestamp >= seconds - 0.01 { ended.fulfill() }
        })
        defer { watch.dispose() }
        var player: MediaPlayerContext?
        let started = PlatformClock.now
        queue.sync {
            player = MediaPlayerContext(queue: queue, playerStatus: status, postbox: storage, userLocation: .other, userContentType: .audio,
                                        resourceReference: .standalone(resource: LocalFileMediaResource(fileId: 1)), streamable: false, video: picture != nil, preferSoftwareDecoding: true,
                                        playAutomatically: false, enableSound: true, baseRate: 1, volume: 1, fetchAutomatically: false, playAndRecord: false, audioFeatureTap: nil,
                                        resourceSize: nil, appliesContentFilter: false)
            player?.play()
            let sound = DecodedMediaTrackFrameBuffer(decodedFrameSource: Sound(seconds: seconds), type: .audio, duration: seconds, rotationAngle: 0, aspect: 1, maximumDecodedFrames: 64, consumed: {})
            player?.seekingCompleted(seekResult: DecodedMediaFrameSourceSeekResult(buffers: DecodedMediaPlaybackBuffers(audioBuffer: sound, videoBuffer: picture), timestamp: 0))
        }
        wait(for: [ended], timeout: seconds + 5)
        XCTAssertGreaterThan(PlatformClock.now - started, seconds - 0.1)
        queue.sync { player = nil }
    }

    func testAVoiceMessageEndsWithoutAnOutput() throws {
        try playToTheEnd(seconds: 1.5, picture: nil)
    }

    func testAVideoWithSoundGoesPastItsFirstFrameWithoutAnOutput() throws {
        let picture = Picture()
        try playToTheEnd(seconds: 3, picture: picture)
        XCTAssertGreaterThanOrEqual(picture.shownUntil, 3)
    }
}
