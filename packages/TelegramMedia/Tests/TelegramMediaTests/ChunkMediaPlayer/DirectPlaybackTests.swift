#if canImport(AVFoundation)
import AVFoundation
#endif
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import MediaPlayerCore
@testable import TelegramMedia

final class DirectPlaybackTests: XCTestCase {
    private func withResource(size: Int64 = 0, _ body: (ChunkMediaPlayerV2.SourceDescription.ResourceDescription) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        initializeAccountManagement()
        let enc = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(repeating: 7, count: 32))), salt: try XCTUnwrap(.init(data: Data(repeating: 9, count: 16))))
        let prepared = expectation(description: "postbox"); var storage: Postbox?
        let setup = (openPostbox(basePath: root.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: enc, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true) |> deliverOnMainQueue).start(next: {
            if case let .postbox(p) = $0 { storage = p; prepared.fulfill() }
        })
        wait(for: [prepared], timeout: 15); setup.dispose()
        let postbox = try XCTUnwrap(storage)
        for box in [postbox.mediaBox.storageBox, postbox.mediaBox.cacheStorageBox] {
            let opened = expectation(description: "storage box"), probe = (box.totalSize() |> take(1)).start(completed: { opened.fulfill() })
            wait(for: [opened], timeout: 15); probe.dispose()
        }
        try body(.init(postbox: postbox, size: size, reference: .standalone(resource: LocalFileMediaResource(fileId: 42)), userLocation: .other, userContentType: .video, statsCategory: .video, fetchAutomatically: false))
    }

    func testAnEmptyVoiceMessageDoesNotBlockTheQueueOrRepeat() throws {
        try withResource { res in
            res.postbox.mediaBox.storeResourceData(res.reference.resource.id, data: Data(), synchronous: true)
            let player = MediaPlayer(postbox: res.postbox, userLocation: .other, userContentType: .audio, reference: res.reference,
                                     streamable: false, video: false, preferSoftwareDecoding: true, enableSound: true, fetchAutomatically: false, appliesContentFilter: false)
            let received = expectation(description: "The empty media file is rejected")
            var failure: MediaPlayerStatus?, ordinaryPause: MediaPlayerStatus?
            let watch = (player.status |> deliverOnMainQueue).start(next: { value in
                if value.isFailed {
                    failure = value
                    received.fulfill()
                } else if value.status == .paused {
                    ordinaryPause = value
                }
            })
            defer { watch.dispose(); player.pause() }
            player.play()
            wait(for: [received], timeout: 10)
            let failed = try XCTUnwrap(failure), paused = try XCTUnwrap(ordinaryPause)
            XCTAssertEqual(failed.status, .paused)
            XCTAssertFalse(paused.isFailed)

            let tracks = (0 ..< 2).map { APPlayback.Track(id: .id(AnyHashable($0)), resource: MediaResourceId("voice-\($0)")) }
            let subscription = UUID(), session = UUID()
            var queue = APPlayback(kind: .voice, rate: 1, volume: 1)
            _ = queue.reduce(.start, from: nil, request: subscription, choice: 0)
            _ = queue.reduce(.playlist(tracks, preferred: 1, updated: false), from: subscription, request: session, choice: 0)
            _ = queue.reduce(.authorized(session, true, paused), from: session, request: UUID(), choice: 0)
            _ = queue.reduce(.status(paused), from: session, request: session, choice: 0)
            XCTAssertEqual(queue.state.status, .playing)
            XCTAssertEqual(queue.session, session)

            for oneFirst in [true, false] {
                var repeating = queue
                _ = repeating.reduce(.cycleRepeat(oneFirst: oneFirst), from: nil, request: UUID(), choice: 0)
                let effects = try XCTUnwrap(repeating.reduce(.status(failed), from: session, request: UUID(), choice: 0))
                XCTAssertTrue(effects.contains { if case .advance(0) = $0 { return true }; return false })
                XCTAssertEqual(repeating.state.status, .stopped)
                XCTAssertNil(repeating.reduce(.status(failed), from: session, request: UUID(), choice: 0))
                let nextSession = UUID()
                _ = repeating.reduce(.select(0), from: nil, request: nextSession, choice: 0)
                _ = repeating.reduce(.authorized(nextSession, true, paused), from: nextSession, request: UUID(), choice: 0)
                let last = try XCTUnwrap(repeating.reduce(.status(failed), from: nextSession, request: UUID(), choice: 0))
                XCTAssertTrue(last.contains { if case .finish = $0 { return true }; return false })
                XCTAssertFalse(last.contains { if case .advance = $0 { return true }; return false })
            }

            _ = queue.reduce(.pause, from: nil, request: UUID(), choice: 0)
            let afterPause = try XCTUnwrap(queue.reduce(.status(failed), from: session, request: UUID(), choice: 0))
            XCTAssertTrue(afterPause.contains { if case .finish = $0 { return true }; return false })
            XCTAssertFalse(afterPause.contains { if case .advance = $0 { return true }; return false })
        }
    }

    private func makePlayer(_ res: ChunkMediaPlayerV2.SourceDescription.ResourceDescription, sound: Bool = false, autoplay: Bool = false, vol: Float = 0, surface: MediaPlayerSurface = .init()) -> ChunkMediaPlayerV2 {
        ChunkMediaPlayerV2(params: .init(useV2Reader: true), source: .directFetch(res), video: true, playAutomatically: autoplay, enableSound: sound, volume: vol, playerSurface: surface)
    }

    private func bufferingStatuses(for player: ChunkMediaPlayerV2, target: Double, drive: () -> Void) -> [MediaPlayerStatus] {
        let done = expectation(description: "target"); var updates: [MediaPlayerStatus] = []
        let disp = (player.status |> deliverOnMainQueue).start(next: { s in
            guard case .buffering = s.status else { return }
            updates.append(s); if s.timestamp == target { done.fulfill() }
        })
        drive(); wait(for: [done], timeout: 3); disp.dispose(); return updates
    }

    private func intents(_ list: [MediaPlayerStatus]) -> [Bool] {
        list.compactMap { if case let .buffering(_, p) = $0.status { return p }; return nil }
    }

    func testBufferingPlayPauseVisibilityAndControlsDuringPendingSeek() throws {
        try withResource { res in
            let p = makePlayer(res, sound: true)
            let u = bufferingStatuses(for: p, target: 12) {
                p.seek(timestamp: 7, play: true); p.pause(); p.pause(); p.play(); p.play()
                p.togglePlayPause(faded: false); p.seek(timestamp: 7, play: true); p.seek(timestamp: 7, play: nil); p.seek(timestamp: 12, play: nil)
            }
            XCTAssertEqual(u.map(\.timestamp), [7, 7, 7, 7, 7, 12]); XCTAssertEqual(intents(u), [true, false, true, false, true, true])

            let cases: [(Bool, Bool, [Bool], (ChunkMediaPlayerV2, MediaPlayerSurface) -> Void)] = [
                (false, false, [false, false], { _, _ in }),
                (false, true, [false, true, true], { _, _ in }),
                (true, false, [true, false, true, true], { _, s in s.isActive = false; s.isActive = true }),
                (true, false, [true, false, false], { p, s in p.pause(); s.isActive = false; s.isActive = true }),
                (true, false, [true, false, false], { p, s in s.isActive = false; p.pause(); s.isActive = true }),
                (true, false, [true, false, false, false], { p, s in s.isActive = false; p.seek(timestamp: 9, play: false); s.isActive = true }),
            ]
            for (playing, autoplay, expected, change) in cases {
                let s = MediaPlayerSurface(); s.isActive = false; let pl = makePlayer(res, autoplay: autoplay, surface: s)
                let started = expectation(description: "start"), finished = expectation(description: "end"); var seen: [Bool] = []
                let obs = (pl.status |> deliverOnMainQueue).start(next: { st in
                    guard case let .buffering(_, isP) = st.status else { return }
                    seen.append(isP); if seen.count == 1 { started.fulfill() }; if st.timestamp == 12 { finished.fulfill() }
                })
                pl.seek(timestamp: 7, play: playing); wait(for: [started], timeout: 3)
                s.isActive = true; change(pl, s); pl.seek(timestamp: 12, play: nil)
                wait(for: [finished], timeout: 3); obs.dispose(); XCTAssertEqual(seen, expected)
            }
            for playing in [false, true] {
                let pl = makePlayer(res, sound: true, vol: 0.25)
                let ctl = bufferingStatuses(for: pl, target: 12) {
                    pl.seek(timestamp: 7, play: playing); pl.setBaseRate(1.5); pl.setBaseRate(1.5)
                    pl.setVolume(volume: 0.75)
                    pl.setVolume(volume: 0.5); pl.setVolume(volume: 0.5); pl.seek(timestamp: 12, play: nil)
                }
                XCTAssertEqual(ctl.map(\.timestamp), [7, 7, 7, 7, 12]); XCTAssertEqual(ctl.map(\.volume), [0.25, 0.25, 0.75, 0.5, 0.5])
                XCTAssertEqual(ctl.map(\.baseRate), [1, 1.5, 1.5, 1.5, 1.5])
                XCTAssertTrue(ctl.allSatisfy { $0.status == .buffering(initial: false, whilePlaying: playing) })
            }
        }
    }

    #if canImport(AVFoundation)
    func testDirectFetchLeavesDisplayLayerCreationToTheSurface() throws {
        try withResource(size: 1024) { res in
            let s = MediaPlayerSurface()
            withExtendedLifetime(makePlayer(res, surface: s)) {
                XCTAssertTrue(s.layer.sublayers?.isEmpty ?? true); s.preventsCapture = true
                XCTAssertTrue(s.layer.sublayers?.first === s.videoLayer)
            }
            let hls = MediaPlayerSurface()
            withExtendedLifetime(ChunkMediaPlayerV2(params: .init(useV2Reader: true), source: .externalParts(.never()), video: true, enableSound: false, playerSurface: hls)) {
                XCTAssertTrue(hls.layer.sublayers?.first is AVSampleBufferDisplayLayer)
            }
        }
    }
    #endif
}
