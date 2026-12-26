import Foundation
import MediaPlayerCore
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import XCTest
@testable import GalleryPlayer

private final class FakeGalleryMediaBackend: GalleryMediaBackend {
    var events: [String] = []
    var status: Signal<MediaPlayerStatus, NoError> = .single(MediaPlayerStatus(generationTimestamp: 0, duration: 10, dimensions: CGSize(width: 640, height: 360), timestamp: 3, baseRate: 1, volume: 1, seekId: 0, status: .playing))

    func play() { events.append("play") }
    func pause() { events.append("pause") }
    func togglePlayPause() { events.append("toggle") }
    func seek(_ timestamp: Double) { events.append("seek:\(timestamp)") }
    func seek(_ timestamp: Double, play: Bool) { events.append("seek:\(timestamp):\(play)") }
    func setActionAtEnd(_ value: MediaPlayerActionAtEnd) {
        if case .loop = value {
            events.append("end:loop")
        } else {
            events.append("end:other")
        }
    }
    func setBaseRate(_ baseRate: Double) { events.append("rate:\(baseRate)") }
    func setVolume(_ value: Float) { events.append("volume:\(value)") }
}

final class GalleryPlayerTests: GalleryPlayerTestCase {
    private func player(_ file: TelegramMediaFile, isProtected: Bool = false) -> UniversalVideoContentView {
        makeGalleryPlayer(engine: engine, reference: .standalone(media: file), isProtected: isProtected)
    }

    func testTheFileChoosesItsPlayer() throws {
        XCTAssertTrue(player(adaptiveFile()).isAdaptive)
        for codec in [nil, "av1", "av01"] {
            let chunked = try XCTUnwrap(player(file(2, codec: codec)) as? NativeMediaPlayer)
            XCTAssertTrue(chunked.isChunked)
        }
        let plain = try XCTUnwrap(player(file(3)) as? NativeMediaPlayer)
        XCTAssertFalse(plain.isChunked)
        XCTAssertFalse(plain.isAdaptive)
        XCTAssertNil(plain.videoQualityState())
        XCTAssertEqual(plain.duration, 10)
    }

    func testAProtectedVideoIsHiddenFromCapture() {
        for file in [adaptiveFile(), file(2, codec: "av1"), file(3)] {
            XCTAssertTrue(player(file, isProtected: true).view.preventsCapture)
            XCTAssertFalse(player(file).view.preventsCapture)
        }
    }

    func testAnAdaptiveVideoKeepsItsColors() throws {
        let params = try XCTUnwrap(Mirror(reflecting: player(adaptiveFile())).descendant("player", "mediaDataReaderParams") as? ChunkMediaPlayerV2.MediaDataReaderParams)
        XCTAssertFalse(params.appliesContentFilter)
    }

    func testTheSameButtonPausesAndResumesAChunkedVideo() throws {
        let video = try XCTUnwrap(player(file(2, codec: "av1")) as? NativeMediaPlayer)
        XCTAssertTrue(video.isChunked)
        var isPlaying: Bool?
        let statuses = (video.status |> deliverOnMainQueue).start(next: { status in
            if case let .buffering(_, whilePlaying) = status.status { isPlaying = whilePlaying }
        })
        defer { statuses.dispose() }
        video.seek(7, play: true)
        wait("the video starts") { isPlaying == true }
        video.togglePlayPause()
        wait("the video pauses") { isPlaying == false }
        video.togglePlayPause()
        wait("the video goes on") { isPlaying == true }
    }

    func testNativeMediaPlayerForwardsPlaybackControlsToBackend() {
        let backend = FakeGalleryMediaBackend()
        let player = NativeMediaPlayer(postbox: engine.account.postbox, reference: .standalone(media: file(3)), backend: backend)
        var receivedTimestamp: Double?
        let disposable = (player.status |> take(1)).start(next: { receivedTimestamp = $0.timestamp })
        disposable.dispose()
        XCTAssertEqual(receivedTimestamp, 3)

        player.play()
        player.pause()
        player.togglePlayPause()
        player.seek(12.5)
        player.seek(20, play: true)
        player.setActionAtEnd(.loop(nil))
        player.setBaseRate(1.5)
        player.setVolume(0.4)
        XCTAssertEqual(backend.events, ["play", "pause", "toggle", "seek:12.5", "seek:20.0:true", "end:loop", "rate:1.5", "volume:0.4"])
    }
}
