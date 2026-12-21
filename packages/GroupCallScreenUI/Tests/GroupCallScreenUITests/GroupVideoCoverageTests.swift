import AppKit
import LoomAppKit; import FoundationUtils; import Colors
import TelegramCallsCore
import XCTest
@testable import GroupCallScreenUI

final class GroupVideoCoverageTests: XCTestCase {
    private final class OcclusionWindow: Window {
        private var reportedOcclusion: NSWindow.OcclusionState = .visible

        override var occlusionState: NSWindow.OcclusionState {
            reportedOcclusion
        }

        func setOccluded(_ occluded: Bool) {
            reportedOcclusion = occluded ? [] : .visible
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self)
        }
    }

    func testACoveredTilePausesAndRespectsOcclusion() {
        _ = NSApplication.shared
        var paused: [Bool] = []
        var renderSizes: [CGSize] = []
        let video = PresentationCallVideoView(
            holder: NSObject(),
            view: NSView(),
            setOnFirstFrameReceived: { _ in },
            getOrientation: { .rotation0 },
            getAspect: { 1 },
            setVideoContentMode: { _ in },
            setOnOrientationUpdated: { _ in },
            setOnIsMirroredUpdated: { _ in },
            setIsPaused: { paused.append($0) },
            renderToSize: { size, animated in
                XCTAssertFalse(animated)
                renderSizes.append(size)
            }
        )
        let view = GroupCallVideoRenderer(videoView: video)
        let tile = CGSize(width: 320, height: 180)
        let portrait = CGSize(width: 180, height: 320)
        view.updateLayout(size: tile)
        view.updateLayout(size: tile)
        view.updateLayout(size: portrait)
        XCTAssertEqual(renderSizes, [tile, portrait])

        let window = OcclusionWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        view.observeOcclusion(of: window)

        XCTAssertEqual(paused, [])
        view.isCovered = true
        XCTAssertEqual(paused, [true])
        window.setOccluded(true)
        view.isCovered = false
        XCTAssertEqual(paused, [true])
        window.setOccluded(false)
        XCTAssertEqual(paused, [true, false])
        view.isCovered = true
        view.isCovered = false
        XCTAssertEqual(paused, [true, false, true, false])
    }

    func testAMirroredCameraIsReportedOnceAndTheViewKeepsItsTransform() {
        _ = NSApplication.shared
        var report: ((Bool) -> Void)?
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        let video = PresentationCallVideoView(
            holder: NSObject(),
            view: host,
            setOnFirstFrameReceived: { _ in },
            getOrientation: { .rotation0 },
            getAspect: { 1 },
            setVideoContentMode: { _ in },
            setOnOrientationUpdated: { _ in },
            setOnIsMirroredUpdated: { report = $0 },
            setIsPaused: { _ in },
            renderToSize: { _, _ in }
        )
        let renderer = GroupCallVideoRenderer(videoView: video)
        var mirrored: [Bool] = []
        renderer.onMirrored = { mirrored.append($0) }
        report?(true)
        report?(true)
        renderer.updateLayout(size: CGSize(width: 200, height: 100))
        report?(false)
        XCTAssertEqual(mirrored, [true, false])
        XCTAssertTrue(CATransform3DIsIdentity(host.layer?.sublayerTransform ?? CATransform3DIdentity))
    }
}
