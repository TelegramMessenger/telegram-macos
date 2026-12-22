import QuartzCore
import XCTest
@testable import LoomAppKit

private final class RecordingLoop: PlatformVideoLoop {
    var isPlaying = false
    func play() { isPlaying = true }
    func pause() { isPlaying = false }
}

final class LoomVideoLoopLayerTests: XCTestCase {
    private var previous: PlatformServicing!
    private var windows: HeadlessWindows!
    private let loop = RecordingLoop()
    private let first = NSObject()
    private let second = NSObject()
    private var window: AnyObject?

    override func setUp() {
        super.setUp()
        previous = Platform.current
        windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        windows.update(first) { $0.isKey = true }
        window = first
    }

    override func tearDown() {
        Platform.install(previous)
        super.tearDown()
    }

    private func makeVideo() -> LoomVideoLoopLayer {
        LoomVideoLoopLayer(loop, layer: CALayer(), window: { [unowned self] in self.window }, isInViewport: { _ in true })
    }

    func testPlaysOnlyInTheKeyWindowInsideTheViewportWhilePlayable() {
        let video = makeVideo()
        XCTAssertTrue(video.playsMedia)
        XCTAssertFalse(loop.isPlaying)
        video.show { true }
        XCTAssertTrue(loop.isPlaying)
        windows.update(first) { $0.isKey = false }
        XCTAssertFalse(loop.isPlaying)
        windows.update(first) { $0.isKey = true }
        XCTAssertTrue(loop.isPlaying)
        video.setPlayable(false)
        XCTAssertFalse(loop.isPlaying)
        video.show { true }
        XCTAssertFalse(loop.isPlaying)
        video.setPlayable(true)
        XCTAssertTrue(loop.isPlaying)
        video.show { false }
        XCTAssertFalse(loop.isPlaying)
    }

    func testFollowsTheHostToAnotherWindow() {
        let video = makeVideo()
        video.show { true }
        window = second
        video.show { true }
        XCTAssertFalse(loop.isPlaying)
        XCTAssertEqual(windows.observationCount(of: first), 0)
        windows.update(second) { $0.isKey = true }
        XCTAssertTrue(loop.isPlaying)
        window = nil
        video.show { true }
        XCTAssertFalse(loop.isPlaying)
        XCTAssertEqual(windows.observationCount, 0)
    }

    func testReleaseStopsPlaybackAndObservation() {
        var video: LoomVideoLoopLayer? = makeVideo()
        video?.show { true }
        XCTAssertTrue(loop.isPlaying)
        video = nil
        XCTAssertFalse(loop.isPlaying)
        XCTAssertEqual(windows.observationCount, 0)
    }

    func testOnlyTheMacLoopIsHosted() throws {
        let native = try XCTUnwrap(MacPlatform().videoLoop(contentsOf: URL(fileURLWithPath: "/nonexistent/video.mp4"), cornerRadius: 20))
        XCTAssertNotNil(LoomVideoLoopLayer(native, window: { nil }, isInViewport: { _ in false }))
        XCTAssertNil(LoomVideoLoopLayer(loop, window: { nil }, isInViewport: { _ in false }))
    }
}
