import XCTest
@testable import InputDataUI
import LoomCompiler
import LoomCore
import LoomUI

final class LoomKeyRecordingTests: XCTestCase {
    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    private let source = LoomScreenSource.binary(Document(nodes: [Node(kind: .text)]).encoded())
    private final class Notice: LoomScreenModal { override var redirectMouseAfterClosing: Bool { true }; override var handleAllEvents: Bool { get { false } set {} } }
    override class func setUp() { UITestBootstrap.install() }

    func testKeysStayWithTheirWindowTheFieldWithTheCaretAndACoveringModal() throws {
        let window = UITestBootstrap.window(800, 600, key: true), other = UITestBootstrap.window(800, 600)
        for host in [window, other] { host.orderFront(nil) }
        defer { LoomModals.closeAll(in: window); window.close(); other.close() }
        func key(_ host: Window) -> PlatformInputEvent { UITestBootstrap.event(.keyDown, in: host, key: .A, "a") }
        let screens = try (0..<7).map { _ in try LoomScreenController(source, environment: environment) }, page = screens[0], screen = screens[1]
        let band = try XCTUnwrap(LoomSearchBand(environment: environment))
        let sections = ScreenSections(Array(screens[3...]), selected: 0, frame: page.view.bounds), view = sections.pager.view
        func tab() -> Int { UITestBootstrap.press(.Tab, "\t", in: window); return sections.pager.selectedIndex }
        page.view.addSubview(view); [page.view, band.view].forEach { window.contentView?.addSubview($0) }
        sections.appear(false, on: page); XCTAssertEqual(tab(), 1); XCTAssertTrue(window.makeFirstResponder(band.view)); XCTAssertEqual(tab(), 1, "a control outside the page keeps Tab")
        XCTAssertFalse(LoomModals.recordsKey(key(other), for: view))
        band.focus(); XCTAssertEqual(tab(), 1); band.focus()
        XCTAssertTrue(LoomInterfaceActions.leavesRecorder(key(window), in: window, view: view))
        XCTAssertTrue(LoomInterfaceActions.leavesRecorder(UITestBootstrap.event(.mouseDown, in: window, at: CGPoint(x: -1, y: -1)), in: window, view: view))
        page.view.addSubview(band.view); band.focus(); XCTAssertEqual(tab(), 2)
        XCTAssertTrue(LoomScreens.present(Notice(screens[2]), for: window, style: .overlay.animated(false))); XCTAssertEqual(tab(), 3)
        XCTAssertTrue(LoomScreens.present(LoomScreenModal(screen), for: window, style: .overlay.animated(false)))
        XCTAssertEqual(tab(), 3)
        XCTAssertTrue(LoomModals.recordsKey(key(window), for: try XCTUnwrap(screen.loomView)))
        let under = try LoomScreenController(.binary(LoomCompiler.compile("on key(name) {}\nText(\"Page\")").encoded()), environment: environment); var passed = 0
        window.contentView?.addSubview(under.view); under.installKeyHandlers(); window.set(.LeftArrow, nil, with: under, priority: .low) { _ in passed += 1; return .rejected }
        UITestBootstrap.press(.LeftArrow, "", in: window); XCTAssertEqual(passed, 1, "a page under a dialog leaves the arrows alone")
    }
}
