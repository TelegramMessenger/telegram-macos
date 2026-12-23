import XCTest
import Cocoa
import LoomAppKit; import FoundationUtils; import Colors
@testable import InputDataUI
import LoomCore
import LoomUI

final class LoomKeyRecordingTests: XCTestCase {
    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    private let source = LoomScreenSource.binary(Document(nodes: [Node(kind: .text)]).encoded())
    override class func setUp() { UITestBootstrap.install() }

    func testRecordingLeavesOtherWindowsAndCoveringModalsTheirKeys() throws {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        let other = Window(contentRect: window.frame, styleMask: .borderless, backing: .buffered, defer: false)
        for host in [window, other] { host.isReleasedWhenClosed = false; host.orderFront(nil) }
        defer { LoomModals.closeAll(in: window); window.close(); other.close() }
        func key(_ host: NSWindow) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: host.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        }
        let view = LoomView(document: Document(nodes: [Node(kind: .text)]), context: LoomUIContext(theme: .light, localize: { $0 }), trust: .app)
        window.contentView?.addSubview(view)

        XCTAssertTrue(LoomModals.recordsKey(try key(window), for: view))
        XCTAssertFalse(LoomModals.recordsKey(try key(other), for: view))

        let screen = try LoomScreenController(source, environment: environment)
        XCTAssertTrue(LoomScreens.present(LoomScreenModal(screen), for: window, style: .overlay.animated(false)))

        XCTAssertFalse(LoomModals.recordsKey(try key(window), for: view))
        XCTAssertTrue(screen.view.window === window)
        XCTAssertTrue(LoomModals.recordsKey(try key(window), for: try XCTUnwrap(screen.loomView)))
    }
}
