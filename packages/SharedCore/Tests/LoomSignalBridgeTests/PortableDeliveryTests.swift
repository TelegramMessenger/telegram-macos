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

    private func makeView(in parent: LoomHostView) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile("Rect().frame(width: 100, height: 100)"), frame: CGRect(x: 0, y: 0, width: 100, height: 100), trust: .app)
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

    func testPasteMenuAndFocusedCommandOfferFilesToTheEditor() throws {
        final class Host: PlatformTextEditorHost {
            var acceptsPastedImages = true
            var paste: PlatformTextCommand?
            var files = [[URL]]()
            func showEditorMenu(_ commands: [PlatformTextCommand], event: PlatformInputEvent) -> Bool {
                paste = commands.first { $0.kind == .paste }
                return true
            }
            func pasteSelection(native: () -> Void) {
                let urls = Platform.current.pasteboard.pasteboardItems.compactMap(\.fileURL)
                if acceptsPastedImages, !urls.isEmpty { files.append(urls) } else { native() }
            }
        }
        let services = Platform.current, board = MemoryPasteboard()
        Platform.install(Platform.headless(pasteboard: board))
        defer { Platform.install(services) }
        let host = Host(), window = makeWindow()
        defer { window.close() }
        let editor = PortableTextEditor(size: window.root.bounds.size, attributes: [:], rules: host)
        editor.host = host
        editor.view.frame = window.root.bounds
        window.root.addSubview(editor.view)
        func pasteCommand() -> PlatformTextCommand? {
            host.paste = nil
            _ = window.send(Event(.secondaryDown, in: window))
            return host.paste
        }
        let files = ["a.txt", "b.txt"].map { FileManager.default.temporaryDirectory.appendingPathComponent($0) }
        XCTAssertTrue(board.writeFileURLs(files))
        let paste = pasteCommand()
        XCTAssertNotNil(paste)
        paste?.perform()
        let input = try XCTUnwrap(window.focusedTextInput?.documentTextInput)
        XCTAssertTrue(input.performCommand("paste:"))
        XCTAssertEqual(host.files, [files, files])
        XCTAssertEqual(editor.string, "")
        host.acceptsPastedImages = false
        XCTAssertNil(pasteCommand())
        board.clearContents()
        board.setData(Data([1]), forType: .png)
        XCTAssertNil(pasteCommand())
        host.acceptsPastedImages = true
        XCTAssertNotNil(pasteCommand())
        host.acceptsPastedImages = false
        board.setString("plain", forType: .string)
        try XCTUnwrap(pasteCommand()).perform()
        XCTAssertEqual(editor.string, "plain")
        editor.isEditable = false
        XCTAssertNil(pasteCommand())
        _ = input.performCommand("paste:")
        XCTAssertEqual(editor.string, "plain")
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
