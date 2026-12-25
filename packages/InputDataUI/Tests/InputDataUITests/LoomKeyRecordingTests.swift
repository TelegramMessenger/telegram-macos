import XCTest
@testable import InputDataUI
import LoomCore
import LoomUI

final class LoomKeyRecordingTests: XCTestCase {
    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    private let source = LoomScreenSource.binary(Document(nodes: [Node(kind: .text)]).encoded())
    override class func setUp() { UITestBootstrap.install() }

    func testRecordingLeavesOtherWindowsAndCoveringModalsTheirKeys() throws {
        let window = UITestBootstrap.window(800, 600), other = UITestBootstrap.window(800, 600)
        for host in [window, other] { host.orderFront(nil) }
        defer { LoomModals.closeAll(in: window); window.close(); other.close() }
        func key(_ host: Window) -> PlatformInputEvent { UITestBootstrap.event(.keyDown, in: host, key: .A, "a") }
        let view = LoomView(document: Document(nodes: [Node(kind: .text)]), context: LoomUIContext(theme: .light, localize: { $0 }), trust: .app)
        window.contentView?.addSubview(view)

        XCTAssertTrue(LoomModals.recordsKey(key(window), for: view))
        XCTAssertFalse(LoomModals.recordsKey(key(other), for: view))

        let screen = try LoomScreenController(source, environment: environment)
        XCTAssertTrue(LoomScreens.present(LoomScreenModal(screen), for: window, style: .overlay.animated(false)))

        XCTAssertFalse(LoomModals.recordsKey(key(window), for: view))
        XCTAssertTrue(screen.view.window === window)
        XCTAssertTrue(LoomModals.recordsKey(key(window), for: try XCTUnwrap(screen.loomView)))
    }
}
