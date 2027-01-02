import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler

final class ButtonStateTests: WindowTestCase {
    override func tearDown() { LoomPlatformView.longPressDelay = 0.35; super.tearDown() }

    private func background(_ view: any LoomPageView, _ e: Element) -> CGColor? { displayLayers(view, e).compactMap(\.backgroundColor).first }

    func testNewPropertiesSurviveTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Button { Text(\"A\") }.hoverColor(.track).pressOpacity(1).onLongPress { emit(\"long\") }")
        let decoded = try Document(data: doc.encoded())
        for key in [PropKey.hoverColor, .pressOpacity, .onLongPress] {
            XCTAssertTrue(decoded.uses(key), "\(key)")
        }
    }

    func testHoverPressAndReleaseFollowTGUIKitStates() throws {
        let view = try makeButtonTestView("VStack { TextButton(title: \"Send\", width: 200, height: 40, background: \"card\", hover: \"track\", highlight: \"surface\").onTap { emit(\"tap\") } }")
        let b = try firstElement(view, .button)
        let theme = view.theme
        XCTAssertEqual(background(view, b), theme.colors["card"])
        view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view))
        XCTAssertEqual(background(view, b), theme.colors["track"])
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        XCTAssertEqual(background(view, b), theme.colors["surface"])
        XCTAssertEqual(displayLayers(view, b).first?.opacity, 1)
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        XCTAssertEqual(background(view, b), theme.colors["track"])
        view.mouseExited(with: mouse(.mouseMoved, at: b, in: view, dx: 500))
        XCTAssertEqual(background(view, b), theme.colors["card"])
    }

    func testPressColorAndPressScaleApplyTogether() throws {
        let view = try makeButtonTestView("VStack { TextButton(title: \"Send\", width: 200, height: 40, highlight: \"surface\", scale: 1.03).onTap { emit(\"tap\") } }")
        let b = try firstElement(view, .button)
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        let layer = try XCTUnwrap(displayLayers(view, b).first)
        XCTAssertEqual(layer.sublayers?.first?.backgroundColor, view.theme.colors["surface"])
        XCTAssertEqual(pressMotion(view, b)?.dropFirst().first, 1.03)
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
    }

    func testDisabledButtonIgnoresHoverPressAndTap() throws {
        let view = try makeButtonTestView("state taps = 0\nVStack { TextButton(title: \"Send\", width: 200, height: 40, background: \"card\", hover: \"track\", highlight: \"surface\", enabled: false).onTap { taps += 1 } }")
        let b = try firstElement(view, .button)
        view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view))
        XCTAssertEqual(background(view, b), view.theme.colors["card"])
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        XCTAssertEqual(background(view, b), view.theme.colors["card"])
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(0))
    }

    func testSelectedShowsTheHighlightBackground() throws {
        let view = try makeButtonTestView("VStack { ImageButton(image: \"x\", width: 40, height: 40, background: \"card\", highlight: \"surface\", selected: true) }")
        XCTAssertEqual(background(view, try firstElement(view, .button)), view.theme.colors["surface"])
    }

    private var pendingLongPress: DispatchWorkItem?
    private func beginLongPress() throws -> (any LoomPageView, Element) {
        let savedSchedule = LoomPlatformView.scheduleLongPressWork
        LoomPlatformView.scheduleLongPressWork = { [weak self] _, item in self?.pendingLongPress = item }
        addTeardownBlock { LoomPlatformView.scheduleLongPressWork = savedSchedule }
        let view = try makeButtonTestView("state taps = 0\nstate longs = 0\nVStack { TextButton(title: \"Send\", width: 200, height: 40).onTap { taps += 1 }.onLongPress { longs += 1 } }")
        let b = try firstElement(view, .button)
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        return (view, b)
    }

    func testLongPressRunsOnceAndSkipsTheTap() throws {
        let (view, b) = try beginLongPress()
        if let item = pendingLongPress, !item.isCancelled { item.perform() }
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "longs"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(0))
        pendingLongPress = nil
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "longs"), .int(1))
    }

    func testLongPressCancelsWhenThePointerMoves() throws {
        let (view, b) = try beginLongPress()
        view.mouseDragged(with: mouse(.leftMouseDragged, at: b, in: view, dx: 10))
        if let item = pendingLongPress, !item.isCancelled { item.perform() }
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view, dx: 10))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "longs"), .int(0))
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(0))
    }

    func testButtonViewIsReleased() throws {
        try assertPressedViewReleased {
            try makeButtonTestView("VStack { TextButton(title: \"Send\", width: 200, height: 40, hover: \"track\").onTap { emit(\"tap\") }.onLongPress { emit(\"long\") } }")
        }
    }
}
