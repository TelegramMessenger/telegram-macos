import AppKit
import TGUIKit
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

    func testCoverPausesOnlyTheLocalDisplayTileAndRespectsOcclusion() {
        _ = NSApplication.shared
        var paused: [Bool] = []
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
            renderToSize: { _, _ in }
        )
        let view = GroupVideoView(videoView: video)
        let window = OcclusionWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view

        view.updateScreencastCoverage(isMainVideo: false, isLocalScreencast: true, sourceDeviceId: "desktop_capturer_screen_1")
        view.updateScreencastCoverage(isMainVideo: true, isLocalScreencast: false, sourceDeviceId: "desktop_capturer_screen_1")
        XCTAssertEqual(paused, [])

        view.updateScreencastCoverage(isMainVideo: true, isLocalScreencast: true, sourceDeviceId: "desktop_capturer_screen_1")
        XCTAssertEqual(paused, [true])
        window.setOccluded(true)
        view.updateScreencastCoverage(isMainVideo: true, isLocalScreencast: true, sourceDeviceId: "desktop_capturer_window_1")
        XCTAssertEqual(paused, [true])
        window.setOccluded(false)
        XCTAssertEqual(paused, [true, false])

        view.updateScreencastCoverage(isMainVideo: true, isLocalScreencast: true, sourceDeviceId: "desktop_capturer_screen_1")
        view.updateScreencastCoverage(isMainVideo: true, isLocalScreencast: false, sourceDeviceId: nil)
        XCTAssertEqual(paused, [true, false, true, false])
    }
}
