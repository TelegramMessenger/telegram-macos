import AccountTestSupport
import MediaDecodeXPC
import MediaPlayerCore
import PlatformServices
import TelegramCore
import SwiftSignalKit
import XCTest
@testable import TelegramMedia

final class PlaybackPartsTests: XCTestCase {
    private var files: [EngineTempBoxFile] = []
    override func tearDown() { files.forEach { EngineTempBox.shared.dispose($0) }; files.removeAll(); super.tearDown() }

    private func part(_ start: Double, _ end: Double) -> ChunkMediaPlayerPart {
        ensureTestTempBox()
        let file = EngineTempBox.shared.tempFile(fileName: UUID().uuidString); files.append(file)
        return ChunkMediaPlayerPart(startTime: start, endTime: end, content: .init(file: file), codecName: "h264", offsetTime: start)
    }

    func testPausedSeekUsesIdleUpdates() {
        let source = StubPlayerSource(usePipe: true), ready = expectation(description: "Seek completed")
        let player = ChunkMediaPlayerV2(params: .init(), source: source, enableSound: false, onSeeked: { ready.fulfill() }, playerSurface: .init())
        player.seek(timestamp: 7, play: false)
        source.parts.putNext(.init(duration: 30, content: .parts([part(0, 2), part(10, 12)])))
        wait(for: [ready], timeout: 3)
        let initial = source.updateCount
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        XCTAssertLessThanOrEqual(source.updateCount - initial, 4)
        let idle = source.updateCount
        source.parts.putNext(.init(duration: 30, content: .parts([part(10, 12)])))
        XCTAssertGreaterThan(source.updateCount, idle); XCTAssertFalse(source.isPlaying)
        player.play(); XCTAssertTrue(source.isPlaying); player.pause()
    }

    func testIsolatedReaderClosesStreamAndReportsMissingTrackOnReadFailure() throws {
        final class FailingReadStream: IsolatedMediaReaderStream {
            let readError: MediaDecodeError; var closeCount = 0
            init(readError: MediaDecodeError) { self.readError = readError }
            func read(completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) { completion(.failure(readError)) }
            func seek(toSeconds seconds: Double, preferredTimescale: Int32, completion: @escaping (Bool) -> Void) { XCTFail("A file part starts at its beginning"); completion(false) }
            func setStateHandler(_ handler: @escaping (MediaDecodeStreamState) -> Void) {}
            func close() { closeCount += 1 }
        }
        let stream = FailingReadStream(readError: .missingTrack)
        let queue = Queue(name: "test-isolated-chunk-reader"), ready = expectation(description: "Reader updated"); ready.assertForOverFulfill = false
        var reader: IsolatedChunkMediaDataReader?, result: IsolatedChunkMediaDataReader.ReadResult?, hasAudio = true, closed = 0
        queue.async {
            reader = IsolatedChunkMediaDataReader(queue: queue, isVideo: false, appliesContentFilter: false, updated: {
                guard let current = reader else { return }
                let next = current.readSampleBuffer()
                if case .waitingForMoreData = next { return }
                result = next; hasAudio = current.hasAudio; closed = stream.closeCount; ready.fulfill()
            }, open: { c in DispatchQueue.global().async { c(.success(stream)) } })
        }
        wait(for: [ready], timeout: 2); queue.sync { reader = nil }
        guard case .endOfStream? = result else { return XCTFail("Expected .endOfStream, got \(String(describing: result))") }
        XCTAssertEqual(closed, 1); XCTAssertFalse(hasAudio)
    }

    func testChunkPlayerPausesOnSleepOnlyWhenSoundIsEnabledAndCancelsOnDeinit() {
        let previous = Platform.current
        let workspace = SleepWorkspace()
        Platform.install(Platform.headless(workspace: workspace, videoSamples: previous as? PlatformVideoSamples, audio: UnavailableAudio()))
        defer { Platform.install(previous) }

        var sounding: ChunkMediaPlayerV2? = ChunkMediaPlayerV2(params: .init(), source: StubPlayerSource(usePipe: true), enableSound: true, playerSurface: .init())
        var soundingStatus: MediaPlayerPlaybackStatus?
        let soundingWatch = sounding!.status.start(next: { soundingStatus = $0.status })
        defer { soundingWatch.dispose() }
        sounding?.play()
        XCTAssertEqual(soundingStatus, .buffering(initial: false, whilePlaying: true))
        XCTAssertEqual(workspace.count(.willSleep), 1)
        workspace.fire(.willSleep)
        XCTAssertEqual(soundingStatus, .buffering(initial: false, whilePlaying: false))

        sounding?.play()
        XCTAssertEqual(soundingStatus, .buffering(initial: false, whilePlaying: true))
        let bgSleep = expectation(description: "background chunk sleep")
        DispatchQueue.global().async {
            workspace.fire(.willSleep)
            DispatchQueue.main.async { bgSleep.fulfill() }
        }
        wait(for: [bgSleep], timeout: 5)
        XCTAssertEqual(soundingStatus, .buffering(initial: false, whilePlaying: false))
        sounding = nil
        XCTAssertEqual(workspace.count(.willSleep), 0)

        var muted: ChunkMediaPlayerV2? = ChunkMediaPlayerV2(params: .init(), source: StubPlayerSource(usePipe: true), enableSound: false, playerSurface: .init())
        var mutedStatus: MediaPlayerPlaybackStatus?
        let mutedWatch = muted!.status.start(next: { mutedStatus = $0.status })
        defer { mutedWatch.dispose() }
        muted?.play()
        XCTAssertEqual(mutedStatus, .buffering(initial: false, whilePlaying: true))
        workspace.fire(.willSleep)
        XCTAssertEqual(mutedStatus, .buffering(initial: false, whilePlaying: true))
        muted = nil
        XCTAssertEqual(workspace.count(.willSleep), 0)
    }
}
