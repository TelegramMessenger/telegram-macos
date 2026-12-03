import AppKit
import InputDataUI
import LoomUI
import XCTest
@testable import ChatListUI

final class MainConnectingStatusChromeTests: XCTestCase {
    func testSpinnerAnimatesInsideThePillWheneverItIsShown() throws {
        UITestBootstrap.install()
        let environment = LoomUIEnvironment {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        let chrome = try XCTUnwrap(MainConnectingStatusChrome(context: nil, environment: environment, initial: nil))
        XCTAssertTrue(chrome.isHidden)
        XCTAssertTrue(chrome.subviews.isEmpty)

        let frame = NSRect(x: 0, y: 0, width: 340, height: 80)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = NSView(frame: frame)
        window.contentView = root
        defer { window.contentView = nil }

        root.addSubview(chrome)
        let view = try XCTUnwrap(chrome.subviews.first as? LoomView)
        XCTAssertNil(view.element(id: "progress"))
        XCTAssertNil(view.element(id: "connecting"))
        XCTAssertTrue(chrome.isHidden)

        chrome.update(status: MainConnectingStatus(text: "Connecting...", progress: true))
        view.updateNow()
        XCTAssertFalse(chrome.isHidden)
        let pill = try XCTUnwrap(view.element(id: "connecting"))
        let progress = try XCTUnwrap(view.element(id: "progress", within: pill))
        XCTAssertEqual(progress.style.opacity, 1)
        let layer = try XCTUnwrap(progress.renderObject as? CALayer)
        let indicator = try XCTUnwrap(layer.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        let rotation = try XCTUnwrap(indicator.animation(forKey: "progressRotation"))
        let pulse = try XCTUnwrap(indicator.animation(forKey: "progressIndefinite"))

        chrome.update(status: MainConnectingStatus(text: "Updating...", progress: true))
        view.updateNow()
        XCTAssertTrue(view.element(id: "progress") === progress)
        XCTAssertEqual(indicator.animation(forKey: "progressRotation")?.beginTime, rotation.beginTime)
        XCTAssertEqual(indicator.animation(forKey: "progressIndefinite")?.beginTime, pulse.beginTime)

        chrome.update(status: nil)
        view.updateNow()
        XCTAssertTrue(chrome.isHidden)
        XCTAssertNil(view.element(id: "progress"))

        chrome.update(status: MainConnectingStatus(text: "Connecting...", progress: true))
        view.updateNow()
        XCTAssertFalse(chrome.isHidden)
        let shownAgain = try XCTUnwrap(view.element(id: "progress"))
        let shownLayer = try XCTUnwrap(shownAgain.renderObject as? CALayer)
        let shownIndicator = try XCTUnwrap(shownLayer.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        XCTAssertNotNil(shownIndicator.animation(forKey: "progressRotation"))
        XCTAssertNotNil(shownIndicator.animation(forKey: "progressIndefinite"))
    }
}
