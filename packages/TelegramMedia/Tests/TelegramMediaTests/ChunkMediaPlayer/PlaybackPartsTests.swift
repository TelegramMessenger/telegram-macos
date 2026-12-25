import MediaDecodeXPC
import MediaPlayerCore
import PlatformServices
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramMedia

final class PlaybackPartsTests: XCTestCase {
    private var files: [TempBoxFile] = []
    override func tearDown() { files.forEach { TempBox.shared.dispose($0) }; files.removeAll(); super.tearDown() }

    private func part(_ start: Double, _ end: Double, clipped: Double? = nil) -> ChunkMediaPlayerPart {
        ensureTestTempBox()
        let file = TempBox.shared.tempFile(fileName: UUID().uuidString); files.append(file)
        return ChunkMediaPlayerPart(startTime: start, clippedStartTime: clipped, endTime: end, content: .init(file: file), codecName: "h264", offsetTime: start)
    }

    #if canImport(AVFoundation)
    func testPausedSeekUsesIdleUpdates() {
        let source = StubPlayerSource(usePipe: true), ready = expectation(description: "Seek completed")
        let player = ChunkMediaPlayerV2(params: .init(useV2Reader: true), source: .custom(source), video: true, enableSound: false, onSeeked: { ready.fulfill() }, playerSurface: .init())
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
    #endif

    func testOrderingPreservesParameters() {
        let first = part(0, 2), second = part(2, 4), overlap = part(2, 5)
        let input = ChunkMediaPlayerPartsState(duration: 10, content: .parts([second, first, overlap]), startNotBefore: 65, minimumPlayableDuration: 0.2)
        let ordered = ChunkMediaPlayerV2.orderedPartsState(input)
        guard case let .parts(parts) = ordered.content else { return XCTFail() }
        XCTAssertEqual(parts.map(\.id), [first.id, second.id, overlap.id])
        XCTAssertEqual(ordered.duration, input.duration); XCTAssertEqual(ordered.startNotBefore, input.startNotBefore)
        XCTAssertEqual(ordered.minimumPlayableDuration, input.minimumPlayableDuration)
        XCTAssertTrue(ChunkMediaPlayerV2.orderedPartsState(ordered) === ordered)
    }

    func testBufferingThresholdsGapsOverlapsAndDeadlines() {
        let shouldCases: [(Double, Bool, Double?, Double, Bool)] = [
            (2, false, 5.5, 3.3, true), (1, false, 5.5, 5.49, true), (1, false, 5.5, 5.5, false),
            (1, true, 5.5, 3.3, false), (1, false, nil, 3.3, false), (0.99, true, 5.5, 3.3, true), (0.99, false, 5.5, 6, true),
        ]
        for (ahead, started, deadline, now, exp) in shouldCases {
            XCTAssertEqual(ChunkMediaPlayerV2.shouldBufferParts(playableDuration: ahead, minimumPlayableDuration: 1, hasStartedSinceSeek: started, startNotBefore: deadline, now: now), exp)
        }
        let first = part(0, 2), upcoming = part(2.375, 3.125), gapped = [part(0, 1), part(2, 4), part(4.5, 6), part(6.51, 8)]
        let bufCases: [([ChunkMediaPlayerPart], Double, Double, Double?)] = [
            ([first, part(2, 2.5)], 1.6, 0.9, 2.5), ([first, part(2, 3.5)], 2.4, 1.1, 3.5),
            ([upcoming], 2, 0.75, 3.125), ([part(1, 2), upcoming], 2, 0.75, 3.125), ([part(1, 1.875), upcoming], 2, 0.75, 3.125),
            ([upcoming, part(3.125, 3.375)], 2, 1, 3.375), ([part(0, 2), part(1, 3)], 0.5, 2.5, 3),
            ([part(0, 4), part(1, 2), part(4, 6)], 0.5, 5.5, 6),
            (gapped, 2.5, 3, 6), (gapped, 8, 0, 8), (gapped, 1.25, 0, 1), (gapped, 9, 0, nil), ([], 0, 0, nil),
        ]
        for (parts, at, expDur, expEnd) in bufCases {
            let b = ChunkMediaPlayerV2.playableBuffer(parts, at: at)
            XCTAssertEqual(b.duration, expDur, accuracy: 0.000001)
            if let expEnd { XCTAssertEqual(b.end ?? -1, expEnd, accuracy: 0.000001) } else { XCTAssertNil(b.end) }
        }
        XCTAssertTrue(ChunkMediaPlayerV2.shouldBufferParts(playableDuration: 0.9, minimumPlayableDuration: 1, hasStartedSinceSeek: false, startNotBefore: nil, now: 0))
        XCTAssertFalse(ChunkMediaPlayerV2.shouldBufferParts(playableDuration: 1.1, minimumPlayableDuration: 1, hasStartedSinceSeek: true, startNotBefore: nil, now: 0))
        XCTAssertTrue(ChunkMediaPlayerV2.shouldBufferParts(playableDuration: 0.75, minimumPlayableDuration: 1, hasStartedSinceSeek: true, startNotBefore: nil, now: 0))
        XCTAssertFalse(ChunkMediaPlayerV2.shouldBufferParts(playableDuration: 1, minimumPlayableDuration: 1, hasStartedSinceSeek: true, startNotBefore: nil, now: 0))
    }

    func testReaderUpdatesAndSoundDiscovery() {
        let first = part(0, 2), next = part(2, 4), repl = part(2, 4)
        let clipped = ChunkMediaPlayerPart(startTime: 2, clippedStartTime: 2.25, endTime: 4, content: next.content, codecName: next.codecName, offsetTime: next.offsetTime)
        func runSteps(_ steps: [([ChunkMediaPlayerPart]?, Bool, Bool?, Bool)]) -> ChunkMediaPlayerV2.PlaybackReaders {
            var r = ChunkMediaPlayerV2.PlaybackReaders()
            for (parts, sound, hasSound, exp) in steps {
                if let parts { XCTAssertEqual(r.update(parts, soundEnabled: sound, hasSound: hasSound), exp) } else { r.invalidate() }
            }
            return r
        }
        var r = runSteps([
            ([first], false, false, true), ([first], false, false, false),
            ([first, next], false, false, true), ([first, clipped], false, false, false),
        ])
        XCTAssertTrue(r.parts.last === next)
        for (parts, sound, hasSound, exp) in [([first, next], true, nil, true), ([first, next], true, nil, true), ([first, next], true, true, false), ([first, repl], true, true, true)] as [([ChunkMediaPlayerPart], Bool, Bool?, Bool)] {
            XCTAssertEqual(r.update(parts, soundEnabled: sound, hasSound: hasSound), exp)
        }
        XCTAssertTrue(r.parts.last === repl)
        XCTAssertTrue(r.update([repl], soundEnabled: true, hasSound: true)); XCTAssertEqual(r.parts.map(\.id), [repl.id])
        r.invalidate()
        for (parts, sound, hasSound, exp) in [([repl], true, true, true), ([repl], true, true, false), ([repl], false, true, true), ([next, first, clipped], false, true, true)] as [([ChunkMediaPlayerPart], Bool, Bool?, Bool)] {
            XCTAssertEqual(r.update(parts, soundEnabled: sound, hasSound: hasSound), exp)
        }
        XCTAssertEqual(r.parts.map(\.id), [first.id, next.id])
        XCTAssertTrue(r.update([], soundEnabled: false, hasSound: true)); XCTAssertTrue(r.parts.isEmpty)

        let d = runSteps([([], true, nil, true), ([], true, nil, false), ([first], true, nil, true), ([first], true, nil, true), ([], true, nil, true), ([], true, nil, false), (nil, true, nil, false), ([], true, nil, true), ([], true, nil, false), ([first], true, nil, true), ([first], true, true, false)])
        XCTAssertEqual(d.parts.map(\.id), [first.id])
        let s = runSteps([([first], true, nil, true), ([first], true, nil, true), ([first], true, false, false), ([next], true, false, true), ([next], true, false, false), (nil, true, false, false), ([next], true, false, true), ([], true, false, true)])
        XCTAssertTrue(s.parts.isEmpty)
    }

    func testSelectionReuseSeekTailAndOverlapClipping() throws {
        let reuse = [part(0, 2), part(1, 1.5), part(1.75, 4), part(4, 6), part(6.75, 8), part(12, 14)]
        var prev: ChunkMediaPlayerV2.PlaybackSelection?
        func compare(_ t: Double, playing: Bool) {
            let sel = ChunkMediaPlayerV2.playbackParts(reuse, at: t, isPlaying: playing, previous: prev)
            let fresh = ChunkMediaPlayerV2.playbackParts(reuse, at: t, isPlaying: playing)
            XCTAssertEqual(sel.parts.map(\.id), fresh.parts.map(\.id))
            XCTAssertEqual(sel.parts.map(\.clippedStartTime), fresh.parts.map(\.clippedStartTime))
            prev = sel
        }
        compare(1, playing: true); let cachedClip = try XCTUnwrap(prev?.parts.last)
        compare(1.25, playing: true); XCTAssertTrue(prev?.parts.last === cachedClip)
        for playing in [true, false, true] {
            for b in [0.0, 1.5, 2.5, 3.5, 4.5, 6.25, 6.5, 8.5, 11.5, 14.5, 2.5, 1.5] {
                for t in [b.nextDown, b, b.nextUp] { compare(t, playing: playing) }
            }
        }
        compare(1, playing: true); compare(1, playing: false); compare(1, playing: true)

        let p0 = part(0, 2), p1 = part(2, 4)
        for playing in [false, true] {
            let cached = ChunkMediaPlayerV2.playbackParts([p0], at: 1.8, isPlaying: playing)
            for target in [2.0, 2.18] {
                let old = ChunkMediaPlayerV2.playbackParts([p0], at: target, isPlaying: playing, previous: cached)
                XCTAssertEqual(old.parts.map(\.id), [p0.id])
                let waiting = old.forSeek(to: target, duration: 30); XCTAssertTrue(waiting.parts.isEmpty)
                XCTAssertEqual(ChunkMediaPlayerV2.playbackParts([p0], at: 1.95, isPlaying: playing, previous: waiting).parts.map(\.id), [p0.id])
                XCTAssertTrue(ChunkMediaPlayerV2.playbackParts([p0, p1], at: target, isPlaying: playing).forSeek(to: target, duration: 30).parts.last === p1)
                XCTAssertTrue(old.forSeek(to: target, duration: 2.2).parts.last === p0)
                XCTAssertTrue(old.forSeek(to: target, duration: 0).parts.last === p0)
            }
            XCTAssertTrue(cached.forSeek(to: 2.0.nextDown, duration: 30).parts.last === p0)
        }

        let first = part(0, 2), second = part(1.75, 4), third = part(4, 6, clipped: 5)
        let clipParts = [first, part(1, 1.5), second, third, part(7, 9)]
        for (t, playing, ids) in [(1.0, false, [first.id]), (1.0, true, [first.id, second.id]), (1.5, false, [first.id, second.id]), (2.5, false, [second.id]), (5.0, true, [third.id]), (10.0, true, [])] {
            XCTAssertEqual(ChunkMediaPlayerV2.playbackParts(clipParts, at: t, isPlaying: playing).parts.map(\.id), ids)
        }
        let adv = ChunkMediaPlayerV2.playbackParts(clipParts, at: 1.5, isPlaying: true).parts
        XCTAssertEqual(adv.map(\.id), [first.id, second.id, third.id]); XCTAssertTrue(adv.first === first)
        let clipped = try XCTUnwrap(adv.dropFirst().first)
        XCTAssertEqual(clipped.clippedStartTime, 2); XCTAssertEqual(clipped.offsetTime, second.offsetTime)
        XCTAssertEqual(clipped.codecName, second.codecName); XCTAssertTrue(clipped.content === second.content)
        XCTAssertNil(adv.last?.clippedStartTime); XCTAssertNil(second.clippedStartTime); XCTAssertEqual(third.clippedStartTime, 5)
    }

    func testIsolatedReaderClosesStreamAndReportsMissingTrackOnReadFailure() throws {
        final class FailingReadStream: IsolatedMediaReaderStream {
            let info: MediaDecodeInfo; let readError: MediaDecodeError; var closeCount = 0
            init(info: MediaDecodeInfo, readError: MediaDecodeError) { self.info = info; self.readError = readError }
            func read(completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) { completion(.failure(readError)) }
            func seek(toSeconds seconds: Double, preferredTimescale: Int32, completion: @escaping (Bool) -> Void) { completion(true) }
            func setStateHandler(_ handler: @escaping (MediaDecodeStreamState) -> Void) {}
            func close() { closeCount += 1 }
        }
        let wire = MediaDecodeWire.encode([0, 0, 44100, 2, 1, 1, Int64(bitPattern: Double(0).bitPattern), Int64(bitPattern: Double(1).bitPattern)])
        let stream = FailingReadStream(info: try XCTUnwrap(MediaDecodeInfo(wire: wire)), readError: .missingTrack)
        let queue = Queue(name: "test-isolated-chunk-reader"), ready = expectation(description: "Reader updated"); ready.assertForOverFulfill = false
        var reader: IsolatedChunkMediaDataReader?, result: IsolatedChunkMediaDataReader.ReadResult?, hasAudio = true, closed = 0
        queue.async {
            reader = IsolatedChunkMediaDataReader(queue: queue, isVideo: false, startAt: 0, appliesContentFilter: false, updated: {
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
        final class SleepWorkspace: PlatformWorkspace {
            private let lock = NSLock()
            private var handlers: [UUID: (PlatformWorkspaceEvent, () -> Void)] = [:]

            func count(_ event: PlatformWorkspaceEvent) -> Int {
                lock.withLock { handlers.values.filter { $0.0 == event }.count }
            }

            func fire(_ event: PlatformWorkspaceEvent) {
                let list = lock.withLock { handlers.values.filter { $0.0 == event }.map(\.1) }
                list.forEach { $0() }
            }

            func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { nil }
            var frontmostApplication: PlatformRunningApplication? { nil }
            func open(_ url: URL) -> Bool { false }
            func open(_ urls: [URL], withApplicationAt application: URL) {}
            func openFile(_ path: String) -> Bool { false }
            func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { false }
            func activateFileViewerSelecting(_ urls: [URL]) {}
            func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { nil }
            func urlForApplication(toOpen url: URL) -> URL? { nil }
            func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { nil }
            func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? { nil }
            func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) { completion?([:], nil) }
            func markDownloaded(_ file: URL) {}
            func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {}
            func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
                let id = UUID()
                lock.withLock { handlers[id] = (event, handler) }
                return PlatformBlockObservation { [weak self] in
                    _ = self?.lock.withLock { self?.handlers.removeValue(forKey: id) }
                }
            }
        }

        let previous = Platform.current
        let workspace = SleepWorkspace()
        Platform.install(Platform.headless(workspace: workspace, audio: UnavailableAudio()))
        defer { Platform.install(previous) }

        var sounding: ChunkMediaPlayerV2? = ChunkMediaPlayerV2(params: .init(useV2Reader: true), source: .externalParts(.never()), video: true, enableSound: true, playerSurface: .init())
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

        var muted: ChunkMediaPlayerV2? = ChunkMediaPlayerV2(params: .init(useV2Reader: true), source: .externalParts(.never()), video: true, enableSound: false, playerSurface: .init())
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
