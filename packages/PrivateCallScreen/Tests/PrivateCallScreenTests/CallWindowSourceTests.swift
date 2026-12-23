import AppKit
import XCTest
@testable import CallVideoLayer
import InputDataUI
import LoomAppKit
import LoomUI
@testable import PrivateCallScreen

final class CallWindowSourceTests: XCTestCase {
    private var window: NSWindow?
    private var surface: PeerCallSurface?
    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    private let size = NSSize(width: 720, height: 560)

    override class func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    override func tearDown() {
        window?.contentView = nil
        window?.close()
        window = nil
        surface = nil
        super.tearDown()
    }

    private func stage() throws -> (NSWindow, LoomView) {
        let surface = try XCTUnwrap(PeerCallSurface(environment: environment))
        let frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = surface.view
        surface.resize(to: size)
        var state = makeState(makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: "")), peer: makeUser(id: 305, firstName: "Alice"))
        state.hasExternalState = true
        surface.media.chrome.update(state, arguments: Arguments(openSettings: {}, addMembers: { _ in }), size: size, animated: false, appearance: PeerCallSurfaceAppearance(metal: false, avatar: ""))
        let view = try XCTUnwrap(surface.loomView)
        view.updateNow()
        (self.window, self.surface) = (window, surface)
        return (window, view)
    }

    func testALoomButtonIsTheSourceOfTheCallWindow() throws {
        let (window, view) = try stage()
        let button = view.rect(of: try XCTUnwrap(view.element(withId: "action_end")))
        let source = try XCTUnwrap(CallWindowSource.at(view.convert(NSPoint(x: button.midX, y: button.midY), to: nil), in: window))
        XCTAssertEqual(source.rect, button)
        XCTAssertNotNil(source.snapshot(maximumPointSize: 72))
    }

    func testAPointWithoutAButtonStaysAPoint() throws {
        let (window, view) = try stage()
        let source = try XCTUnwrap(CallWindowSource.at(view.convert(NSPoint(x: 40, y: 400), to: nil), in: window))
        XCTAssertEqual(source.rect?.size, .zero)
        XCTAssertNil(source.snapshot(maximumPointSize: 72))
    }

    func testAStateUpdateLeavesTheHostedCallWhereTheTransitionPutIt() throws {
        _ = try stage()
        let surface = try XCTUnwrap(surface)
        let overlay = NSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 1200))
        overlay.addSubview(surface.view)
        surface.view.setFrameOrigin(NSPoint(x: 100, y: 366))
        surface.resize(to: size)
        XCTAssertEqual(surface.view.frame, NSRect(origin: NSPoint(x: 100, y: 366), size: size))
        surface.resize(to: NSSize(width: 800, height: 600))
        XCTAssertEqual(surface.view.frame, NSRect(x: 100, y: 366, width: 800, height: 600))
    }

    func testTheContentTravelsInTheOverlayAndIsReleasedForItsWindow() throws {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 60, width: 320, height: 240), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        let stage = LoomWindowStage(window: window, content: content)
        XCTAssertFalse(stage.isShown)
        XCTAssertFalse(stage.holdsContent)
        XCTAssertEqual(stage.contentFrame.size, CGSize(width: 320, height: 240))
        let plan = CallWindowFlightPlan(opening: true, source: nil, frame: stage.frame, content: stage.contentFrame, cornerRadius: 10,
                                        background: stage.background, hasSnapshot: false)
        let screen = stage.frame.insetBy(dx: -100, dy: -100)
        let flight = stage.makeFlight(try XCTUnwrap(CallWindowTransition.document), frame: screen, state: plan.state(in: screen), images: LoomSnapshotImages())
        flight.carry(into: "content") {}
        let overlay = try XCTUnwrap(content.window)
        XCTAssertFalse(overlay === window)
        XCTAssertEqual(overlay.convertToScreen(content.convert(content.bounds, to: nil)).size, stage.contentFrame.size)
        flight.releaseContent()
        XCTAssertNil(content.superview)
        window.contentView = content
        XCTAssertTrue(stage.holdsContent)
        flight.close()
        XCTAssertTrue(stage.holdsContent)
    }
}
