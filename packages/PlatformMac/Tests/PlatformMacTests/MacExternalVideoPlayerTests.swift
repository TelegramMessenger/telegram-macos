import AVKit
import PlatformMac
import XCTest

final class MacExternalVideoPlayerTests: XCTestCase {
    func testLocalPlaybackAndRelease() throws {
        _ = NSApplication.shared
        weak var released: PlatformExternalVideoPlayer?
        try autoreleasepool {
            let video = try XCTUnwrap(MacPlatform().makeExternalVideoPlayer())
            released = video
            let view = try XCTUnwrap(video.host as? AVPlayerView)
            XCTAssertTrue(view.showsFullScreenToggleButton)
            XCTAssertTrue(view.showsFrameSteppingButtons)
            XCTAssertEqual(view.controlsStyle, .floating)
            XCTAssertTrue(view.autoresizingMask.isEmpty)
            XCTAssertFalse(view.autoresizesSubviews)
            XCTAssertFalse(video.play())
            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..")
            var buffering: Bool?
            video.load(url: root.appendingPathComponent("packages/MediaDecodeXPC/Tests/MediaDecodeSessionTests/media/tone.mp4")) {
                if buffering == nil { buffering = $0 }
            }
            XCTAssertEqual(buffering, true)
            let player = try XCTUnwrap(view.player)
            player.isMuted = true
            let deadline = Date(timeIntervalSinceNow: 5)
            while player.status == .unknown, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
            XCTAssertEqual(player.status, .readyToPlay)
            XCTAssertTrue(video.play())
            XCTAssertEqual(player.rate, 1)
            video.pause()
            XCTAssertEqual(player.rate, 0)
            video.togglePlayPause()
            XCTAssertEqual(player.rate, 1)
            video.togglePlayPause()
            XCTAssertEqual(player.rate, 0)
        }
        XCTAssertNil(released)
    }
}
