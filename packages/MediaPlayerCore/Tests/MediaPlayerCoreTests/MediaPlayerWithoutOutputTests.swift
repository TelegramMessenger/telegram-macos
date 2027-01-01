import AccountTestSupport
import Foundation
import LottiePlayer
import MediaDecodeXPC
import MediaPlayerAudio
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramRust
import XCTest
@testable import MediaPlayerCore

final class MediaPlayerWithoutOutputTests: XCTestCase {
    private final class Clip {
        private let lock = NSLock()
        private let packets: Int
        private var sound: Int64?
        private var packetIndex = 0
        private var picture = 0
        private var opened: [Bool] = []
        var tracks: [Bool] { lock.withLock { opened } }

        init(_ seconds: Double) { packets = Int(seconds * 10) }

        func client() -> MediaDecodeClient {
            let backend = HeadlessIsolatedHelpers()
            backend.handle(IsolatedHelper.mediaDecode.name) { [self] request, send in
                guard let kind = MediaDecodeCommand.Kind(request.operation), let command = MediaDecodeCommand(kind, request.payload) else {
                    return send(.failure(.malformedInput))
                }
                let reply = lock.withLock { answer(command) }
                #if os(macOS)
                guard let message = clipMessage(reply) else { return send(.failure(.malformedInput)) }
                send(.message(message))
                #else
                let pixels = reply.status == .frame ? MediaPlaneBuffer(format: .bgra, width: 2, height: 2, bytes: Array(repeating: 40, count: 16)) : nil
                send(.message(MediaDecodeFrames.message(reply, pixels)))
                #endif
            }
            let platform = Platform.headless(isolatedHelpers: backend)
            return MediaDecodeClient(service: { platform.isolatedService(.mediaDecode) })
        }

        private func answer(_ command: MediaDecodeCommand) -> MediaDecodeReply {
            switch command {
            case let .open(id, _, audio, _, _, _):
                opened.append(audio)
                if audio { sound = id }
                var info: [Int64] = audio ? [0, 0, 44100, 2] : [2, 2, 0, 0]
                info += [Int64(packets), 10, 0, MediaDecodeWire.word(1)]
                info += Array(repeating: 0, count: 7)
                info.append(MediaDecodeWire.word(audio ? 0 : 30))
                return MediaDecodeReply(.opened, info: info)
            case let .read(id, _):
                if id != sound {
                    guard picture < 2 else { return MediaDecodeReply(.ended) }
                    let pts = Int64(picture * packets)
                    picture += 1
                    return MediaDecodeReply(.frame, values: [pts, Int64(packets), 20, Int64(picture), 0, 0, 0, 0, 0])
                }
                guard packetIndex < packets else { return MediaDecodeReply(.ended) }
                let packet = MediaDecodeAudioBatch.Packet(data: Data(count: 4410 * PCMAudioChunk.bytesPerFrame), sampleCount: 4410,
                                                         ptsValue: Int64(packetIndex * 4410), ptsTimescale: 44100)
                guard let bytes = MediaDecodeAudioBatch.encodePackets([packet], channels: 2) else { return MediaDecodeReply(.rejected) }
                packetIndex += 1
                return MediaDecodeReply(.audio, values: [1, 0], bytes: bytes)
            case .warmUp, .release, .close:
                return MediaDecodeReply(.done)
            default:
                XCTFail("Unexpected request")
                return MediaDecodeReply(.rejected)
            }
        }
    }

    private func openStorage() throws -> TelegramEngine {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return TelegramEngine(account: try OfflineAccount.open(at: root.path).account)
    }

    private func playToTheEnd(seconds: Double, video: Bool) throws {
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
        let clip = Clip(seconds)
        let started = PlatformClock.now
        queue.sync {
            player = MediaPlayerContext(queue: queue, playerStatus: status, engine: storage, userLocation: .other, userContentType: .audio,
                                        resourceReference: .standalone(resource: LocalFileMediaResource(fileId: 1)), streamable: false, video: video, preferSoftwareDecoding: true,
                                        playAutomatically: false, enableSound: true, baseRate: 1, volume: 1, fetchAutomatically: false, playAndRecord: false, audioFeatureTap: nil,
                                        resourceSize: 4096, appliesContentFilter: false, decoder: clip.client())
            player?.play()
        }
        wait(for: [ended], timeout: seconds + 5)
        XCTAssertGreaterThan(PlatformClock.now - started, seconds - 0.1)
        queue.sync {
            defer { player = nil }
            if video {
                guard let source = player?.source, case .frame(let first) = source.takeVideo(),
                      case .frame(let last) = source.takeVideo(), case .finished = source.takeVideo() else {
                    return XCTFail("The video did not reach its last frame")
                }
                XCTAssertEqual(first.positionSeconds, 0)
                XCTAssertEqual(last.positionSeconds, seconds / 2)
                XCTAssertEqual(last.endSeconds, seconds)
            }
        }
        XCTAssertEqual(clip.tracks, video ? [true, false] : [true])
    }

    func testAVoiceMessageEndsWithoutAnOutput() throws {
        try playToTheEnd(seconds: 1.5, video: false)
    }

    func testAVideoWithSoundGoesPastItsFirstFrameWithoutAnOutput() throws {
        try playToTheEnd(seconds: 3, video: true)
    }

    private func makePlayer(queue: Queue, status: ValuePromise<MediaPlayerStatus>, storage: TelegramEngine, enableSound: Bool, clip: Clip? = nil) -> MediaPlayerContext {
        MediaPlayerContext(queue: queue, playerStatus: status, engine: storage, userLocation: .other, userContentType: .video,
                           resourceReference: .standalone(resource: LocalFileMediaResource(fileId: 1)), streamable: false, video: true, preferSoftwareDecoding: true,
                           playAutomatically: false, enableSound: enableSound, baseRate: 1, volume: 1, fetchAutomatically: false, playAndRecord: false, audioFeatureTap: nil,
                           resourceSize: clip == nil ? nil : 4096, appliesContentFilter: false, decoder: clip?.client() ?? .shared)
    }

    func testSeekingWhilePublishingTheFirstStatusKeepsTheReplacementSource() throws {
        let queue = Queue(), storage = try openStorage()
        queue.sync {
            let status = ValuePromise<MediaPlayerStatus>(ignoreRepeated: true)
            let player = makePlayer(queue: queue, status: status, storage: storage, enableSound: false)
            weak var replacement: IsolatedMediaFrameSource?
            var received = false
            let watch = status.get().start(next: { value in
                guard !received, value.status == .buffering(initial: false, whilePlaying: true) else { return }
                received = true
                player.seek(timestamp: 5)
                replacement = player.source
            })
            player.play()
            watch.dispose()
            XCTAssertTrue(received)
            XCTAssertNotNil(replacement)
            XCTAssertTrue(player.source === replacement)
        }
    }

    func testALateEndDoesNotLoopAPausedVideo() throws {
        let queue = Queue(), storage = try openStorage()
        queue.sync {
            var loops = 0
            for action in [MediaPlayerActionAtEnd.loop({ loops += 1 }), .loopDisablingSound({ loops += 1 })] {
                let player = makePlayer(queue: queue, status: ValuePromise(ignoreRepeated: true), storage: storage, enableSound: false)
                player.actionAtEnd = action
                player.seek(timestamp: 3, play: true)
                guard let source = player.source else { return XCTFail("No video source") }
                source.reply(TelegramPlayerOpened, TelegramPlayerVideo, duration: 3)
                source.reply(TelegramPlayerSought, TelegramPlayerVideo)
                source.reply(TelegramPlayerFrame, TelegramPlayerVideo, start: 3, end: 3)
                player.pause()
                source.reply(TelegramPlayerEof, TelegramPlayerVideo)
                XCTAssertEqual(loops, 0)
                player.play()
                XCTAssertEqual(loops, 1)
                loops = 0
            }
        }
    }

    func testSleepPausesOnlySoundingMediaPlayerAndCancelsOnDeinit() throws {
        let previous = Platform.current
        let workspace = SleepWorkspace()
        Platform.install(Platform.headless(workspace: workspace, audio: UnavailableAudio()))
        defer { Platform.install(previous) }
        let storage = try openStorage()
        let queue = Queue()

        let soundStatus = ValuePromise<MediaPlayerStatus>(ignoreRepeated: true)
        let soundPlaying = expectation(description: "Sounding player playing")
        soundPlaying.assertForOverFulfill = false
        let soundPaused = expectation(description: "Sounding player paused on sleep")
        soundPaused.assertForOverFulfill = false
        var soundStarted = false
        let soundWatch = soundStatus.get().start(next: { value in
            if value.status == .playing {
                soundStarted = true
                soundPlaying.fulfill()
            } else if soundStarted, value.status == .paused {
                soundPaused.fulfill()
            }
        })
        defer { soundWatch.dispose() }
        var sounding: MediaPlayerContext?
        queue.sync {
            sounding = makePlayer(queue: queue, status: soundStatus, storage: storage, enableSound: true, clip: Clip(5))
            sounding?.play()
        }
        wait(for: [soundPlaying], timeout: 5)
        XCTAssertEqual(workspace.count(.willSleep), 1)
        workspace.fire(.willSleep)
        wait(for: [soundPaused], timeout: 5)
        queue.sync { sounding = nil }
        XCTAssertEqual(workspace.count(.willSleep), 0)

        let mutedStatus = ValuePromise<MediaPlayerStatus>(ignoreRepeated: true)
        let mutedPlaying = expectation(description: "Muted player playing")
        mutedPlaying.assertForOverFulfill = false
        var latestMuted: MediaPlayerPlaybackStatus?
        let mutedWatch = mutedStatus.get().start(next: { value in
            latestMuted = value.status
            if value.status == .playing { mutedPlaying.fulfill() }
        })
        defer { mutedWatch.dispose() }
        var muted: MediaPlayerContext?
        queue.sync {
            muted = makePlayer(queue: queue, status: mutedStatus, storage: storage, enableSound: false, clip: Clip(3))
            muted?.play()
        }
        wait(for: [mutedPlaying], timeout: 5)
        workspace.fire(.willSleep)
        queue.sync {}
        XCTAssertEqual(latestMuted, .playing)
        queue.sync { muted = nil }
        XCTAssertEqual(workspace.count(.willSleep), 0)

        let enabledStatus = ValuePromise<MediaPlayerStatus>(ignoreRepeated: true)
        let enabledSeekingPlay = expectation(description: "Enabled seeking play")
        enabledSeekingPlay.assertForOverFulfill = false
        let enabledSeekingPause = expectation(description: "Enabled seeking paused on sleep")
        enabledSeekingPause.assertForOverFulfill = false
        let enabledWatch = enabledStatus.get().start(next: { value in
            if value.status == .buffering(initial: false, whilePlaying: true) { enabledSeekingPlay.fulfill() }
            if value.status == .buffering(initial: false, whilePlaying: false) { enabledSeekingPause.fulfill() }
        })
        defer { enabledWatch.dispose() }
        var switched: MediaPlayerContext?
        queue.sync {
            switched = makePlayer(queue: queue, status: enabledStatus, storage: storage, enableSound: false)
            switched?.setSoundEnabled(true)
            switched?.play()
        }
        wait(for: [enabledSeekingPlay], timeout: 5)
        workspace.fire(.willSleep)
        wait(for: [enabledSeekingPause], timeout: 5)
        queue.sync { switched = nil }
        XCTAssertEqual(workspace.count(.willSleep), 0)
    }
}
