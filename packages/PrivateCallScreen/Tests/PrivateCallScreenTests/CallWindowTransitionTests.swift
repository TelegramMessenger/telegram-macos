import Foundation
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import CallVideoLayer

private class FakeHost: PlatformHost {
    var frame: CGRect
    var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    var exposedBounds: CGRect { bounds }
    var isConcealed = false
    let isFlipped = false
    var isHidden = false
    var alphaValue: CGFloat = 1
    let subhosts: [PlatformHost] = []
    weak var parentHost: PlatformHost?
    weak var hostWindow: PlatformWindow?

    init(_ frame: CGRect, in parent: FakeHost? = nil) {
        self.frame = frame
        parentHost = parent
        hostWindow = parent?.hostWindow
    }

    func isWithin(_ ancestor: PlatformHost) -> Bool { false }
    func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { CGPoint(x: point.x + frame.minX, y: point.y + frame.minY) }
    func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { CGPoint(x: point.x - frame.minX, y: point.y - frame.minY) }
    func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { rect.offsetBy(dx: frame.minX, dy: frame.minY) }
    func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { rect.offsetBy(dx: -frame.minX, dy: -frame.minY) }
    func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {}
    func removeFromSuperview() {}
    func deliver(_ event: PlatformInputEvent) {}
    func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
}

private final class FakeControl: FakeHost, PlatformControlHost {}

private final class FakeWindow: PlatformWindow {
    let frame = CGRect(x: 100, y: 200, width: 400, height: 300)
    let isKeyWindow = false, canBecomeKey = false
    let windowNumber = 1
    let backingScaleFactor: CGFloat = 2
    let visibleScreenFrame: CGRect? = nil
    let contentHost: PlatformHost? = nil
    let pointerLocation = CGPoint.zero
    var isExposed = true
    var hit: PlatformHost?
    lazy var root: FakeHost = {
        let host = FakeHost(CGRect(x: 0, y: 0, width: 400, height: 300))
        host.hostWindow = self
        return host
    }()

    func hasFocus(in host: PlatformHost) -> Bool { false }
    func orderFrontRegardless() {}
    func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
    func convertToScreen(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: frame.minX, dy: frame.minY) }
    func convertFromScreen(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -frame.minX, dy: -frame.minY) }
    func host(at point: CGPoint) -> PlatformHost? { hit }
}

private final class FakeFlight: CallWindowFlight {
    var log: (String) -> Void
    var landed: (() -> Void)?

    init(_ log: @escaping (String) -> Void) { self.log = log }
    func show(aboveWindow: Bool) { log("show above \(aboveWindow)") }
    func carry(into id: String, landed: @escaping () -> Void) {
        log("carry \(id)")
        self.landed = landed
    }
    func releaseContent() { log("release") }
    func mirror(_ id: String, onto target: LoomKeyframeTarget) { log("mirror \(id)") }
    func finish() { log("finish") }
    func close() { log("close") }
}

private final class FakeStage: CallWindowStage {
    let frame = CGRect(x: 500, y: 100, width: 720, height: 560)
    let contentFrame = CGRect(x: 500, y: 100, width: 720, height: 530)
    let background = PlatformColor(red: 1, green: 0.5, blue: 0, alpha: 1)
    var isShown = false, holdsContent = false, reducesMotion = false
    var trace: [String] = []
    var state: [String: Value] = [:]
    lazy var flight = FakeFlight { [unowned self] in trace.append($0) }

    func flightFrame(spanning rects: [CGRect], margin: CGFloat) -> CGRect? { rects.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -margin, dy: -margin) }
    func raise() { trace.append("raise") }
    func popIn() { trace.append("pop in") }
    func popOut(_ completion: (() -> Void)?) {
        trace.append("pop out")
        completion?()
    }
    func detachContent() { trace.append("detach") }
    func orderOut() { trace.append("order out") }
    func holdUpdates() { trace.append("hold") }
    func holdUpdates(of other: PlatformWindow?) { trace.append(other == nil ? "hold nothing" : "hold source") }
    func land() { trace.append("land") }
    func makeFlight(_ document: Document, frame: CGRect, state: [String: Value], images: LoomImageSource) -> FakeFlight {
        self.state = state
        return flight
    }

    func present(source: CallWindowSource? = nil) -> CallWindowTransition? {
        CallWindowTransition.present(on: self, source: source, cornerRadius: 10, attach: { self.trace.append("attach"); self.holdsContent = true },
                                     completion: { self.trace.append("done") })
    }

    func dismiss(source: CallWindowSource?) {
        CallWindowTransition.dismiss(self, source: source, cornerRadius: 10) { self.trace.append("done") }
    }
}

final class CallWindowTransitionTests: XCTestCase {
    private func rect(_ value: Value?) -> [Double]? {
        guard case let .list(values)? = value else { return nil }
        return values.compactMap { if case let .double(number) = $0 { return number } else { return nil } }
    }

    func testTheNearestSmallControlIsTheSource() {
        let window = FakeWindow()
        let panel = FakeControl(CGRect(x: 0, y: 0, width: 300, height: 200), in: window.root)
        let button = FakeControl(CGRect(x: 10, y: 20, width: 80, height: 30), in: window.root)
        window.hit = FakeHost(CGRect(x: 12, y: 22, width: 16, height: 16), in: button)
        XCTAssertEqual(CallWindowSource.at(CGPoint(x: 15, y: 25), in: window)?.screenRect, CGRect(x: 110, y: 220, width: 80, height: 30))
        window.hit = FakeHost(CGRect(x: 12, y: 22, width: 16, height: 16), in: panel)
        XCTAssertEqual(CallWindowSource.at(CGPoint(x: 15, y: 25), in: window)?.screenRect, CGRect(x: 115, y: 225, width: 0, height: 0))
        window.hit = nil
        XCTAssertNil(CallWindowSource.at(CGPoint(x: 15, y: 25), in: window))
    }

    func testAHiddenSourceHasNoPlaceOnTheScreen() throws {
        let window = FakeWindow()
        let button = FakeControl(CGRect(x: 10, y: 20, width: 80, height: 30), in: window.root)
        window.hit = button
        let source = try XCTUnwrap(CallWindowSource.at(CGPoint(x: 15, y: 25), in: window))
        button.isConcealed = true
        XCTAssertNil(source.screenRect)
        button.isConcealed = false
        window.isExposed = false
        XCTAssertNil(source.screenRect)
    }

    func testOpeningWithoutASourceLandsTheContentInTheWindow() throws {
        let stage = FakeStage()
        XCTAssertNotNil(stage.present())
        XCTAssertEqual(stage.trace, ["hold nothing", "show above false", "carry content"])
        XCTAssertEqual(stage.state["opening"], .bool(true))
        XCTAssertEqual(stage.state["source"], .null)
        XCTAssertEqual(rect(stage.state["frame"]), [100, 100, 720, 560])
        XCTAssertEqual(rect(stage.state["content"]), [100, 130, 720, 530])
        XCTAssertEqual(stage.state["background"], .string("#ff8000ff"))
        XCTAssertEqual(stage.state["snapshot"], .bool(false))
        try XCTUnwrap(stage.flight.landed)()
        XCTAssertEqual(stage.trace.suffix(6), ["hold", "release", "attach", "land", "finish", "done"])
    }

    func testReducedMotionAndAnAttachedContentSkipTheFlight() {
        let quiet = FakeStage()
        quiet.reducesMotion = true
        XCTAssertNil(quiet.present())
        XCTAssertEqual(quiet.trace, ["detach", "attach", "pop in", "done"])
        let attached = FakeStage()
        attached.holdsContent = true
        XCTAssertNil(attached.present())
        attached.isShown = true
        XCTAssertNil(attached.present())
        XCTAssertEqual(attached.trace, ["pop in", "done", "raise", "done"])
    }

    func testClosingFliesBackOnlyToAVisibleSource() throws {
        let window = FakeWindow()
        window.hit = FakeControl(CGRect(x: 10, y: 20, width: 80, height: 30), in: window.root)
        let source = try XCTUnwrap(CallWindowSource.at(CGPoint(x: 15, y: 25), in: window))
        let stage = FakeStage()
        stage.isShown = true
        stage.dismiss(source: source)
        XCTAssertEqual(stage.trace, ["show above true", "carry content", "order out"])
        XCTAssertEqual(stage.state["opening"], .bool(false))
        XCTAssertEqual(rect(stage.state["source"]), [100, 510, 80, 30])
        try XCTUnwrap(stage.flight.landed)()
        XCTAssertEqual(stage.trace.suffix(3), ["release", "finish", "done"])
        window.isExposed = false
        stage.trace = []
        stage.dismiss(source: source)
        stage.isShown = false
        stage.dismiss(source: source)
        XCTAssertEqual(stage.trace, ["pop out", "done", "order out", "done"])
    }

    func testCancellingGivesTheContentBack() {
        let stage = FakeStage()
        stage.present()?.cancel()
        XCTAssertEqual(stage.trace.suffix(2), ["release", "close"])
        stage.flight.landed?()
        XCTAssertEqual(stage.trace.last, "close")
    }
}
