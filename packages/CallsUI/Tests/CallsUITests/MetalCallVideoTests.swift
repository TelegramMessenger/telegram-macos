import XCTest
import AppKit
import LoomCore
import LoomUI
import Metal
import SwiftSignalKit
import LoomAppKit; import FoundationUtils
@testable import CallVideoLayer

final class MetalCallVideoTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }
    
    private func drainMainQueue(_ seconds: Double = 0.05) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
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
            currentOutput = CallVideoFrame(pixelLayout: .bgra(.init(width: texture.width, height: texture.height))).map {
                VideoSourceOutput(frame: $0, textureLayout: .bgra(.init(bgra: texture)), dataBuffer: .init())
            }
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
        let page = MetalVideoMakeView(video), view = page.platformView!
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
            let page = MetalVideoMakeView(video)
            page.platformView.frame = NSMakeRect(0, 0, 100, 100)
            (weakVideo, weakLayer) = (video, video.layer)
        }
        drainMainQueue()
        XCTAssertNil(weakVideo)
        XCTAssertNil(weakLayer)
    }
}
