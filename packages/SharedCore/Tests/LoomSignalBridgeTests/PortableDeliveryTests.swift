#if !os(macOS)
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices
@testable import LoomSignalBridge
import XCTest

final class PortableDeliveryTests: XCTestCase {
    private let returnKey: UInt16 = 36, escapeKey: UInt16 = 53

    private final class Event: LoomInputEvent {
        let eventKind: LoomEventKind
        let eventWindow: LoomHostWindow?
        let locationInWindow: CGPoint
        let keyCode: UInt16
        var eventPhase: LoomEventPhase { [] }
        var eventMomentum: LoomEventPhase { [] }
        let eventModifiers: LoomModifierFlags
        var rawScrollDelta: (x: Double, y: Double, count: Int) { (0, 0, 0) }
        var timestamp: TimeInterval { 0 }
        var eventNumber: Int { 0 }
        var clickCount: Int { 1 }
        var deltaX: CGFloat { 0 }
        var deltaY: CGFloat { 0 }
        var scrollingDeltaX: CGFloat { 0 }
        var scrollingDeltaY: CGFloat { -10 }
        var hasPreciseScrollingDeltas: Bool { true }
        var isDirectionInvertedFromDevice: Bool { false }
        var magnification: CGFloat { 0 }
        var rotation: Float { 0 }
        var isARepeat: Bool { false }
        let characters: String?
        var charactersIgnoringModifiers: String? { characters }

        init(_ kind: LoomEventKind, key: UInt16 = 0, characters: String? = nil, modifiers: LoomModifierFlags = [], in window: LoomViewWindow) {
            (eventKind, eventWindow, locationInWindow, keyCode) = (kind, window, CGPoint(x: 50, y: 50), key)
            (self.characters, eventModifiers) = (characters, modifiers)
        }
    }

    private final class TextInput: LoomDocumentTextInput {
        var keys: [UInt16] = [], commands: [String] = []
        var string = ""
        var selection = NSRange(location: 0, length: 0)
        var markedRange = NSRange(location: NSNotFound, length: 0)
        func insert(_ text: String, replacing range: NSRange) {}
        func mark(_ text: String, selecting selection: NSRange, replacing range: NSRange) { (string, markedRange) = (text, NSRange(location: text.isEmpty ? NSNotFound : 0, length: text.utf16.count)) }
        func unmark() { markedRange = NSRange(location: NSNotFound, length: 0) }
        func paste(_ text: String) {}
        func select(_ range: NSRange) {}
        func rect(for proposedRange: NSRange) -> (rect: CGRect, range: NSRange)? { nil }
        func index(at point: CGPoint) -> Int { 0 }
        func handleKey(_ event: LoomInputEvent) -> Bool {
            guard event.eventModifiers.isEmpty else { return false }
            keys.append(event.keyCode)
            return true
        }
        func performCommand(_ name: String) -> Bool { commands.append(name); return true }
    }

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private final class ScrollingSurface: LoomViewSurface {
        let session: LoomLayoutSession
        var inputCaptureHint: String?
        var points: [CGPoint] = [], scrolls = true

        init(_ request: LoomViewSurfaceRequest) {
            session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                        libraries: request.context.libraries, trust: request.trust)
        }

        func wear(_ theme: LoomTheme) {}
        func scroll(_ event: LoomInputEvent, at point: CGPoint) -> Bool {
            points.append(point)
            return scrolls
        }
    }

    private func makeView(_ source: String = "Rect().frame(width: 100, height: 100)", in parent: LoomHostView) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 100, height: 100), trust: .app)
        parent.addSubview(view)
        return view
    }

    private func makeWindow() -> PortableWindow {
        let window = PortableWindow(size: CGSize(width: 100, height: 100))
        window.makeKeyAndOrderFront(nil)
        return window
    }

    func testAPressAViewHandsOnReachesItsParentOnce() throws {
        let window = makeWindow(), parent = try makeView(in: window.root), child = try makeView(in: parent)
        var offered = 0, received: [LoomEventKind] = []
        parent.onHostPrimaryPointer = { event, _ in received.append(event.eventKind); return true }
        child.onHostPrimaryPointer = { [weak child] event, _ in
            offered += 1
            event.platformEvent.map { child?.parentHost?.deliver($0) }
            return true
        }
        for kind in [LoomEventKind.primaryDown, .primaryDragged, .primaryUp] { _ = window.send(Event(kind, in: window)) }
        XCTAssertEqual(offered, 3)
        XCTAssertEqual(received, [.primaryDown, .primaryDragged, .primaryUp])
    }

    func testAWheelTurnAViewHandsOnReachesItsParentOnce() throws {
        let window = makeWindow(), parent = try makeView(in: window.root), child = try makeView(in: parent)
        var offered = 0, received = 0
        parent.onHostScrollWheel = { _ in received += 1; return true }
        child.onHostScrollWheel = { [weak child] event in
            offered += 1
            event.platformEvent.map { child?.parentHost?.deliver($0) }
            return true
        }
        _ = window.send(Event(.scroll, in: window))
        XCTAssertEqual([offered, received], [1, 1])
    }

    func testAWheelTurnGivenToAListDoesNotComeBack() throws {
        LoomView.makeSurface = { ScrollingSurface($0) }
        defer { LoomView.makeSurface = nil }
        let window = makeWindow(), chat = try makeView(in: window.root), list = try makeView("ScrollView { Rect().frame(width: 100, height: 400) }.fillWidth().fillHeight().id(\"list\")", in: chat)
        list.updateNow()
        let scroll = try XCTUnwrap(list.element(id: "list")), surface = try XCTUnwrap(list.surface as? ScrollingSurface)
        (chat.surface as? ScrollingSurface)?.scrolls = false
        surface.scrolls = false
        var handed = 0
        chat.onUnconsumedScrollWheel = { [weak list] event in
            handed += 1
            if handed < 3 { event.platformEvent.map { list?.scroll($0, in: scroll) } }
            return true
        }
        list.scrollWheel(with: Event(.scroll, in: window))
        XCTAssertEqual(handed, 1)
        XCTAssertEqual(surface.points.count, 2)
    }

    func testAWheelTurnGivenToAListScrollsItWithThePointerBesideIt() throws {
        LoomView.makeSurface = { ScrollingSurface($0) }
        defer { LoomView.makeSurface = nil }
        let window = makeWindow()
        let page = try makeView("VStack(spacing: 0) { Rect().frame(height: 60)\nScrollView { Rect().frame(width: 100, height: 400) }.fillWidth().frame(height: 40).id(\"list\") }", in: window.root)
        page.updateNow()
        let scroll = try XCTUnwrap(page.element(id: "list")), event = try XCTUnwrap(Event(.scroll, in: window).platformEvent)
        XCTAssertEqual(page.rect(of: scroll), CGRect(x: 0, y: 60, width: 100, height: 40))
        page.scroll(event, in: scroll)
        page.shouldScroll = { _ in false }
        page.scroll(event, in: scroll)
        let points = try XCTUnwrap(page.surface as? ScrollingSurface).points
        XCTAssertEqual(points.count, 1)
        XCTAssertTrue(points.allSatisfy(page.rect(of: scroll).contains))
    }

    func testAWindowHandlerHandsAPressToAView() throws {
        let window = makeWindow(), view = try makeView(in: window.root)
        var handled = 0, received = 0
        view.onHostPrimaryPointer = { _, _ in received += 1; return true }
        window.set(.mouseDown, with: self, priority: .supreme) { event in
            handled += 1
            view.deliver(event)
            return .invoked
        }
        _ = window.send(Event(.primaryDown, in: window))
        XCTAssertEqual([handled, received], [1, 1])
    }

    func testAKeyIsTypedInTheViewItIsDeliveredTo() throws {
        let window = makeWindow(), view = try makeView(in: window.root), input = TextInput()
        view.documentTextInput = input
        var handled = 0
        window.set(.Return, nil, with: self, priority: .modal) { event in
            handled += 1
            view.deliver(event)
            return .invoked
        }
        _ = window.send(Event(.keyDown, key: returnKey, in: window))
        XCTAssertEqual(handled, 1)
        XCTAssertEqual(input.keys, [returnKey])

        input.mark("ni", selecting: input.selection, replacing: input.selection)
        view.deliver(try XCTUnwrap(Event(.keyDown, key: returnKey, in: window).platformEvent))
        XCTAssertEqual([input.string, "\(input.markedRange.location)"], ["ni", "\(NSNotFound)"])
        input.mark("ni", selecting: input.selection, replacing: input.selection)
        view.deliver(try XCTUnwrap(Event(.keyDown, key: escapeKey, in: window).platformEvent))
        XCTAssertEqual([input.string, "\(input.markedRange.location)"], ["", "\(NSNotFound)"])
        XCTAssertEqual(input.keys, [returnKey])
    }

    func testCopyTakesTheSelectionThatHasTheFocus() throws {
        let window = makeWindow(), view = try makeView(in: window.root), input = TextInput(), board = Platform.current.pasteboard
        view.documentTextInput = input
        var selected: String? = "from a message"
        let selection = Hosts.current.focusAnchor(copied: { selected.map { _ = board.copy($0) } }, resigned: { selected = nil })
        func copy() { _ = window.send(Event(.keyDown, key: 8, characters: "c", modifiers: .command, in: window)) }
        board.copy("before")
        copy()
        XCTAssertEqual(board.string(forType: .string), "before")

        window.makeFirstResponder(selection)
        copy()
        XCTAssertEqual(board.string(forType: .string), "from a message")
        XCTAssertEqual(input.commands, [])

        board.copy("before")
        window.makeFirstResponder(view)
        XCTAssertNil(selected)
        copy()
        XCTAssertEqual(board.string(forType: .string), "before")
        XCTAssertEqual(input.commands, ["copy:"])

        selected = nil
        window.makeFirstResponder(selection)
        copy()
        XCTAssertEqual(board.string(forType: .string), "before")
    }
}
#endif
