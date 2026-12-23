import XCTest
@testable import MediaPlayerCore

private final class TestVideoSurface: VideoPlayerSurface {
    weak var playerContext: VideoPlayerProxyContext<TestVideoSurface>?
    var videoInHierarchy = true
    var updateVideoInHierarchy: ((Bool) -> Void)?
    var takeFrameAndQueue: (() -> Int)?
    var state: Int? { didSet { states.append(state) } }
    var states: [Int?] = []
    var resets: [Bool] = []
    func reset(removeImage: Bool) { resets.append(removeImage) }
}

final class VideoPlayerProxyTests: XCTestCase {
    func testReusingSurfaceDisconnectsPreviousPlayer() {
        let surface = TestVideoSurface()
        let first = VideoPlayerProxyContext<TestVideoSurface>()
        let second = VideoPlayerProxyContext<TestVideoSurface>()
        first.node = surface
        second.state = 2
        second.node = surface
        first.state = 1
        XCTAssertNil(first.node)
        XCTAssertEqual(surface.state, 2)
        XCTAssertTrue(surface.playerContext === second)
    }

    func testQueuedPlaybackAndTeardown() {
        var main: [() -> Void] = [], playback: [() -> Void] = [], visibility: [Bool] = []
        let surface = TestVideoSurface()
        var player: VideoPlayerProxy<TestVideoSurface>? = VideoPlayerProxy(onMain: { main.append($0) }, onPlayer: { playback.append($0) })
        player?.visibilityUpdated = { visibility.append($0) }
        player?.takeFrameAndQueue = { 42 }
        player?.state = 1
        player?.attachNode(QueueHandoff(surface))
        player?.state = 2
        player?.flush()
        player?.flush(removeImage: true)
        XCTAssertNil(surface.playerContext)
        while !main.isEmpty { main.removeFirst()() }
        XCTAssertEqual(surface.states, [1, 2])
        XCTAssertEqual(surface.takeFrameAndQueue?(), 42)
        XCTAssertEqual(surface.resets, [false, true])
        surface.updateVideoInHierarchy?(true)
        surface.updateVideoInHierarchy?(false)
        XCTAssertTrue(visibility.isEmpty)
        while !playback.isEmpty { playback.removeFirst()() }
        XCTAssertEqual(visibility, [true, false])
        player = nil
        XCTAssertNotNil(surface.playerContext)
        while !main.isEmpty { main.removeFirst()() }
        XCTAssertNil(surface.playerContext)
        XCTAssertNil(surface.state)
        XCTAssertNil(surface.takeFrameAndQueue)
        XCTAssertNil(surface.updateVideoInHierarchy)
    }
}
