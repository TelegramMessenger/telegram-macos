import AppKit
import InputDataUI
import LoomCore
import LoomUI
import XCTest
@testable import ChatListUI

final class MainConnectionPillMacTests: ChatListTestCase {
    func testSpinnerAnimatesInsideThePillWheneverItIsShown() throws {
        let environment = LoomUIEnvironment {
            LoomUIContext(theme: .light, localize: { $0 }).onLoomView
        }
        let frame = NSRect(x: 0, y: 0, width: 340, height: 80)
        let chrome = try XCTUnwrap(LoomEmbeddedScreen(.bundled(id: "main.connecting", bundle: Bundle.module), environment: environment, account: nil, frame: frame))
        let view = chrome.platformView
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = NSView(frame: frame)
        window.contentView = root
        defer { window.contentView = nil }

        root.addSubview(view)
        view.publish("status", .record(["state": .string("connecting")]))
        view.updateNow()
        let pill = try XCTUnwrap(view.pageRect(id: "connecting")), progress = try XCTUnwrap(view.pageRect(id: "progress"))
        XCTAssertTrue(pill.contains(progress))
        func arc(_ layer: CALayer) -> CAShapeLayer? { (layer as? CAShapeLayer) ?? layer.sublayers?.lazy.compactMap(arc).first }
        let indicator = try XCTUnwrap(arc(try XCTUnwrap(view.attachmentLayer(id: "progress"))))
        let rotation = try XCTUnwrap(indicator.animation(forKey: "progressRotation"))
        let pulse = try XCTUnwrap(indicator.animation(forKey: "progressIndefinite"))

        view.publish("status", .record(["state": .string("updating")]))
        view.updateNow()
        XCTAssertEqual(indicator.animation(forKey: "progressRotation")?.beginTime, rotation.beginTime)
        XCTAssertEqual(indicator.animation(forKey: "progressIndefinite")?.beginTime, pulse.beginTime)

        view.publish("status", .null)
        view.updateNow()

        view.publish("status", .record(["state": .string("connecting")]))
        view.updateNow()
        let shownIndicator = try XCTUnwrap(arc(try XCTUnwrap(view.attachmentLayer(id: "progress"))))
        XCTAssertNotNil(shownIndicator.animation(forKey: "progressRotation"))
        XCTAssertNotNil(shownIndicator.animation(forKey: "progressIndefinite"))
    }
}
