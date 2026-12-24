import Cocoa
import Foundation; import LoomCore; import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramMedia
import XCTest
@testable import InstantPageUI

final class InstantPageGifFocusTests: XCTestCase {
    private var previous: PlatformServicing!
    private var windows: HeadlessWindows!
    private var first: NSWindow!
    private var second: NSWindow!
    private var host: NSView!
    private var file: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        _ = NSApplication.shared
        previous = Platform.current
        windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        first = makeWindow()
        second = makeWindow()
        host = NSView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try Data().write(to: file)
    }

    override func tearDown() {
        Platform.install(previous)
        try? FileManager.default.removeItem(at: file)
        super.tearDown()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        windows.update(window) { $0 = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true) }
        return window
    }

    private func makeLayer() throws -> InstantPageGifLayer {
        InstantPageGifLayer(data: .single(try XCTUnwrap(AVGifData.dataFrom(file.path))))
    }

    func testPlaybackFollowsFocusAndPlayabilityOnly() throws {
        first.contentView?.addSubview(host)
        let gif = try makeLayer()
        gif.hosted(in: host)
        XCTAssertNil(gif.playing)
        gif.setPlayable(true)
        XCTAssertNotNil(gif.playing)

        var trace: [Bool] = []
        func step(_ change: (inout PlatformWindowState) -> Void) {
            windows.update(first, change)
            trace.append(gif.playing != nil)
        }
        step { $0.isKey = false }
        step { $0.isMinimized = true; $0.isVisible = false }
        step { $0.isMinimized = false }
        step { $0.isVisible = true }
        step { $0.isKey = true }
        step { $0.isVisible = false }
        XCTAssertEqual(trace, [false, false, false, false, true, true])

        gif.setPlayable(false)
        XCTAssertNil(gif.playing)
        step { $0.isKey = false }
        step { $0.isKey = true }
        XCTAssertEqual(trace.suffix(2), [false, false])
    }

    func testTheOldWindowCannotRestartPlaybackAfterMovingOrDetaching() throws {
        first.contentView?.addSubview(host)
        let gif = try makeLayer()
        gif.hosted(in: host)
        gif.setPlayable(true)
        gif.hosted(in: host)
        XCTAssertEqual(windows.observationCount, 1)

        windows.update(second) { $0.isKey = false }
        second.contentView?.addSubview(host)
        gif.hosted(in: host)
        XCTAssertNil(gif.playing)
        XCTAssertEqual(windows.observationCount(of: first), 0)
        XCTAssertEqual(windows.observationCount(of: second), 1)
        windows.update(first) { $0.isKey = false }
        windows.update(first) { $0.isKey = true }
        XCTAssertNil(gif.playing)
        windows.update(second) { $0.isKey = true }
        XCTAssertNotNil(gif.playing)

        host.removeFromSuperview()
        gif.hosted(in: nil)
        gif.hosted(in: nil)
        XCTAssertNil(gif.playing)
        XCTAssertEqual(windows.observationCount, 0)
        for window in [first!, second!] {
            windows.update(window) { $0.isKey = false }
            windows.update(window) { $0.isKey = true }
        }
        XCTAssertNil(gif.playing)

        first.contentView?.addSubview(host)
        gif.hosted(in: host)
        XCTAssertNotNil(gif.playing)
        XCTAssertEqual(windows.observationCount(of: first), 1)
    }

    func testClosingTheWindowAndReleasingTheLayerLeaveNoObservation() throws {
        first.contentView?.addSubview(host)
        var gif: InstantPageGifLayer? = try makeLayer()
        gif?.hosted(in: host)
        gif?.setPlayable(true)
        windows.close(first)
        XCTAssertNil(gif?.playing)
        gif = nil
        XCTAssertEqual(windows.observationCount, 0)
    }
}
