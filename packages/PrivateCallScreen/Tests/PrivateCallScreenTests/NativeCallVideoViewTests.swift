import XCTest
import AppKit
import LoomCore
import LoomUI
import Metal
import SwiftSignalKit
import LoomAppKit; import FoundationUtils; import Colors
import TelegramVoip
@testable import CallVideoLayer
@testable import PrivateCallScreen

private final class FakeTgcallsVideo {
    let view = NSView(frame: .zero)
    var firstFrame: ((Float) -> Void)?
    var aspect: CGFloat = 0
    var gravity: [CALayerContentsGravity] = []
    var paused: [Bool] = []
    var clearedFirstFrameHandler = false

    func make() -> OngoingCallContextPresentationCallVideoView {
        return OngoingCallContextPresentationCallVideoView(view: self.view, setOnFirstFrameReceived: { [weak self] f in
            self?.firstFrame = f
            if f == nil {
                self?.clearedFirstFrameHandler = true
            }
        }, getOrientation: {
            return .rotation90
        }, getAspect: { [weak self] in
            return self?.aspect ?? 0
        }, setOnOrientationUpdated: { _ in
        }, setVideoContentMode: { [weak self] gravity in
            self?.gravity.append(gravity)
        }, setOnIsMirroredUpdated: { _ in
        }, setIsPaused: { [weak self] value in
            self?.paused.append(value)
        }, renderToSize: { _, _ in
        })
    }
}

final class NativeCallVideoViewTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }
    
    private func drainMainQueue(_ seconds: Double = 0.05) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    private func waitUntil(timeout: Double, _ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition() {
            if Date() > deadline {
                return false
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        return true
    }

    func testHostsTgcallsViewWithAspectFit() {
        let fake = FakeTgcallsVideo()
        let video = NativeCallVideo(video: fake.make())
        XCTAssertTrue(PeerCallVideoControl(video: video).view === fake.view)
        XCTAssertEqual(fake.gravity, [.resizeAspect])
        XCTAssertNil(video.videoMetrics)
        XCTAssertEqual(PeerCallVideoControl(video: video).hitPolicy, .none)
    }

    func testFirstFrameUsesDisplayAspectNotRawFrameAspect() {
        let fake = FakeTgcallsVideo()
        let view = NativeCallVideo(video: fake.make())
        var metricsUpdates = 0
        var firstFrameCalls = 0
        view.videoMetricsDidUpdate = { _ in metricsUpdates += 1 }
        view.firstFrameRendered = { firstFrameCalls += 1 }
        fake.aspect = 720.0 / 1280.0
        fake.firstFrame?(1280.0 / 720.0)
        drainMainQueue()
        let resolution = try! XCTUnwrap(view.videoMetrics?.displayResolution)
        XCTAssertEqual(Double(resolution.width / resolution.height), 720.0 / 1280.0, accuracy: 0.001)
        XCTAssertEqual(view.videoMetrics?.rotationAngle, 0)
        XCTAssertEqual(metricsUpdates, 1)
        XCTAssertEqual(firstFrameCalls, 1)
        XCTAssertNil(view.firstFrameRendered)
    }

    func testFirstFrameFallsBackToRawAspect() {
        let fake = FakeTgcallsVideo()
        let view = NativeCallVideo(video: fake.make())
        fake.aspect = 0
        fake.firstFrame?(4.0 / 3.0)
        drainMainQueue()
        let resolution = try! XCTUnwrap(view.videoMetrics?.displayResolution)
        XCTAssertEqual(Double(resolution.width / resolution.height), 4.0 / 3.0, accuracy: 0.001)
    }

    func testInvalidFirstFrameKeepsViewHidden() {
        let fake = FakeTgcallsVideo()
        let view = NativeCallVideo(video: fake.make())
        fake.aspect = 0
        fake.firstFrame?(0)
        drainMainQueue()
        XCTAssertNil(view.videoMetrics)
    }

    func testAspectPollingFollowsRotationWhileOnScreen() {
        let fake = FakeTgcallsVideo()
        let view = NativeCallVideo(video: fake.make())
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 400, 400), styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView?.addSubview(view.video.view)
        fake.aspect = 16.0 / 9.0
        fake.firstFrame?(16.0 / 9.0)
        drainMainQueue()
        let landscape = try! XCTUnwrap(view.videoMetrics?.displayResolution)
        XCTAssertGreaterThan(landscape.width, landscape.height)
        fake.aspect = 9.0 / 16.0
        XCTAssertTrue(waitUntil(timeout: 5) {
            guard let resolution = view.videoMetrics?.displayResolution else {
                return false
            }
            return resolution.width < resolution.height
        })
        view.video.view.removeFromSuperview()
        fake.aspect = 16.0 / 9.0
        drainMainQueue(1.5)
        let afterRemoval = try! XCTUnwrap(view.videoMetrics?.displayResolution)
        XCTAssertLessThan(afterRemoval.width, afterRemoval.height)
    }

    func testPauseForwardsOnlyChanges() {
        let fake = FakeTgcallsVideo()
        let view = NativeCallVideo(video: fake.make())
        view.isPaused = true
        view.isPaused = true
        view.isPaused = false
        XCTAssertEqual(fake.paused, [true, false])
    }

    func testReleasingViewClearsTgcallsCallback() {
        let fake = FakeTgcallsVideo()
        weak var weakView: NativeCallVideo?
        autoreleasepool {
            let view = NativeCallVideo(video: fake.make())
            weakView = view
            XCTAssertNotNil(fake.firstFrame)
        }
        XCTAssertNil(weakView)
        XCTAssertTrue(fake.clearedFirstFrameHandler)
    }

    private final class FakeSource: VideoSource {
        var currentOutput: VideoSourceOutput?
        private var listeners: [Int: () -> Void] = [:]
        private var next = 0
        var isWatched: Bool { !listeners.isEmpty }

        func addOnUpdated(_ f: @escaping () -> Void) -> Disposable {
            next += 1
            let id = next
            listeners[id] = f
            return ActionDisposable { [weak self] in self?.listeners[id] = nil }
        }

        func publish(_ texture: MTLTexture) {
            currentOutput = VideoSourceOutput(resolution: CGSize(width: texture.width, height: texture.height), textureLayout: .bgra(.init(bgra: texture)), dataBuffer: .init(), rotationAngle: 0, followsDeviceOrientation: false, mirrorDirection: [], sourceId: 0)
            listeners.values.forEach { $0() }
        }
    }

    private func texture() throws -> MTLTexture {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        return try XCTUnwrap(device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 36, mipmapped: false)))
    }

    func testAHiddenVideoWaitsForItsFirstFrameOnlyAndACoveredOneReturnsWithTheNewestFrame() throws {
        let source = FakeSource()
        let video = MetalVideoMakeVideo(videoSource: source)
        XCTAssertTrue(source.isWatched)
        XCTAssertNil(video.videoMetrics)
        source.publish(try texture())
        XCTAssertNotNil(video.videoMetrics)
        XCTAssertFalse(source.isWatched)

        video.resize(to: CGSize(width: 190, height: 106), curve: nil)
        video.setShown(true)
        XCTAssertTrue(source.isWatched)
        video.setShown(false)
        XCTAssertFalse(source.isWatched)

        let newest = try texture()
        source.publish(newest)
        XCTAssertFalse(shownTexture(video) === newest)
        video.setShown(true)
        XCTAssertTrue(source.isWatched)
        XCTAssertTrue(shownTexture(video) === newest)

        video.isPaused = true
        XCTAssertFalse(source.isWatched)
        video.isPaused = false
        XCTAssertTrue(source.isWatched)
    }

    func testTheFirstFrameIsPreparedAtItsPlaceSizeEvenWhenTheSourceDropsIt() throws {
        let source = FakeSource()
        let video = MetalVideoMakeVideo(videoSource: source)
        let layer = try XCTUnwrap(video.layer.sublayers?.compactMap { $0 as? PrivateCallVideoLayer }.first)
        source.publish(try texture())
        XCTAssertGreaterThan(try XCTUnwrap(layer.renderSpec).size.width, 1)
        source.currentOutput = nil
        video.resize(to: CGSize(width: 20, height: 12), curve: nil)
        video.setShown(true)
        let size = try XCTUnwrap(layer.renderSpec).size
        let expected = CGSize(width: 64, height: 36).aspectFitted(CGSize(width: 20, height: 12)) * System.backingScale
        XCTAssertEqual(size.width, min(64, Int(expected.width)))
        XCTAssertGreaterThan(size.height, 1)
        XCTAssertNotNil(layer.video)
    }

    private func shownTexture(_ video: MetalCallVideo) -> MTLTexture? {
        let layer = video.layer.sublayers?.compactMap { $0 as? PrivateCallVideoLayer }.first
        guard case let .bgra(layout)? = layer?.video?.textureLayout else { return nil }
        return layout.bgra
    }

    func testMetalVideoClipsAndMovesItsLayersOnTheCurve() {
        let video = MetalCallVideo()
        XCTAssertTrue(video.layer.masksToBounds)
        video.resize(to: CGSize(width: 190, height: 106), curve: nil)
        let layers = [video.layer] + (video.layer.sublayers ?? [])
        XCTAssertEqual(layers.count, 3)
        for layer in layers {
            XCTAssertEqual(layer.frame, CGRect(x: 0, y: 0, width: 190, height: 106))
            XCTAssertNil(layer.animation(forKey: "bounds"))
        }
        video.resize(to: CGSize(width: 720, height: 560), curve: LoomCurve(kind: .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), duration: 0.2, delay: 0))
        for layer in layers {
            XCTAssertEqual(layer.bounds.size, CGSize(width: 720, height: 560))
            XCTAssertNotNil(layer.animation(forKey: "bounds"))
        }
    }

    func testAViewForLibraryCallersFollowsItsFrameAndACoveredTileStopsRendering() throws {
        let source = FakeSource()
        let video = MetalVideoMakeVideo(videoSource: source)
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 700, 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = MetalVideoMakeView(video)
        window.contentView?.addSubview(view)
        view.frame = NSMakeRect(0, 0, 640, 360)
        XCTAssertEqual(video.layer.bounds.size, CGSize(width: 640, height: 360))
        XCTAssertNil(view.hitTest(NSPoint(x: 20, y: 20)))
        view.frame = NSMakeRect(0, 0, 320, 180)
        XCTAssertEqual(video.layer.bounds.size, CGSize(width: 320, height: 180))

        source.publish(try texture())
        video.setShown(true)
        XCTAssertTrue(source.isWatched)
        video.isCovered = true
        XCTAssertFalse(source.isWatched)
        video.isCovered = false
        XCTAssertTrue(source.isWatched)
    }

    func testMetalViewDeallocates() {
        weak var weakVideo: MetalCallVideo?
        weak var weakLayer: CALayer?
        autoreleasepool {
            let video = MetalCallVideo()
            let view = MetalVideoMakeView(video)
            view.frame = NSMakeRect(0, 0, 100, 100)
            (weakVideo, weakLayer) = (video, video.layer)
        }
        drainMainQueue()
        XCTAssertNil(weakVideo)
        XCTAssertNil(weakLayer)
    }
}
