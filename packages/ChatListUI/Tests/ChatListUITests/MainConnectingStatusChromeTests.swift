import AppKit
import InputDataUI
import LoomCore
import LoomUI
import XCTest
@testable import ChatListUI

final class MainConnectionPillTests: XCTestCase {
    func testSpinnerAnimatesInsideThePillWheneverItIsShown() throws {
        UITestBootstrap.install()
        let environment = LoomUIEnvironment {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        let frame = NSRect(x: 0, y: 0, width: 340, height: 80)
        let chrome = try XCTUnwrap(LoomEmbeddedScreen(.bundled(id: "main.connecting", bundle: Bundle.module), environment: environment, account: nil, frame: frame))
        let view = chrome.view
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = NSView(frame: frame)
        window.contentView = root
        defer { window.contentView = nil }

        root.addSubview(view)
        XCTAssertNil(view.element(id: "progress"))
        XCTAssertNil(view.element(id: "connecting"))

        view.publish("status", .record(["state": .string("connecting")]))
        view.updateNow()
        let pill = try XCTUnwrap(view.element(id: "connecting"))
        let progress = try XCTUnwrap(view.element(id: "progress", within: pill))
        XCTAssertEqual(progress.style.opacity, 1)
        let layer = try XCTUnwrap(progress.renderObject as? CALayer)
        let indicator = try XCTUnwrap(layer.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        let rotation = try XCTUnwrap(indicator.animation(forKey: "progressRotation"))
        let pulse = try XCTUnwrap(indicator.animation(forKey: "progressIndefinite"))

        view.publish("status", .record(["state": .string("updating")]))
        view.updateNow()
        XCTAssertTrue(view.element(id: "progress") === progress)
        XCTAssertEqual(indicator.animation(forKey: "progressRotation")?.beginTime, rotation.beginTime)
        XCTAssertEqual(indicator.animation(forKey: "progressIndefinite")?.beginTime, pulse.beginTime)

        view.publish("status", .null)
        view.updateNow()
        XCTAssertNil(view.element(id: "progress"))

        view.publish("status", .record(["state": .string("connecting")]))
        view.updateNow()
        let shownAgain = try XCTUnwrap(view.element(id: "progress"))
        let shownLayer = try XCTUnwrap(shownAgain.renderObject as? CALayer)
        let shownIndicator = try XCTUnwrap(shownLayer.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        XCTAssertNotNil(shownIndicator.animation(forKey: "progressRotation"))
        XCTAssertNotNil(shownIndicator.animation(forKey: "progressIndefinite"))
    }
}
