#if !os(macOS)
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices
@testable import LoomSignalBridge
import XCTest

func event(_ kind: PlatformEventKind, key: UInt16? = nil, characters: String? = nil, modifiers: DesktopKeyModifiers = [], at point: CGPoint = CGPoint(x: 50, y: 50), in window: PortableWindow) -> PlatformInputEvent {
    DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: window, clickCount: 1, characters: characters, charactersIgnoringModifiers: characters, scrollingDeltaY: -10, hasPreciseScrollingDeltas: true, keyPress: key,
                      modifiers: modifiers, location: point)
}

final class PortableDeliveryTests: XCTestCase {
    private let returnKey: UInt16 = 36, escapeKey: UInt16 = 53

    private final class TextInput: LoomDocumentTextInput {
        var keys: [UInt16] = [], commands: [String] = []
        var string = ""
        var selection = NSRange(location: 0, length: 0)
        var markedRange = NSRange(location: NSNotFound, length: 0)
        var accessibility: LoomEditorAccessibility { .init(label: nil, placeholder: nil, value: "", selection: selection, selectedText: "", lines: []) }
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
        for kind in [PlatformEventKind.mouseDown, .mouseDragged, .mouseUp] { window.sendEvent(event(kind, in: window)) }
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
        window.sendEvent(event(.scroll, in: window))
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
        window.sendEvent(event(.mouseDown, in: window))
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
        window.sendEvent(event(.keyDown, key: returnKey, in: window))
        XCTAssertEqual(handled, 1)
        XCTAssertEqual(input.keys, [returnKey])

        for (key, kept) in [(returnKey, "ni"), (escapeKey, "")] {
            input.mark("ni", selecting: input.selection, replacing: input.selection)
            view.deliver(event(.keyDown, key: key, in: window))
            XCTAssertEqual([input.string, "\(input.markedRange.location)"], [kept, "\(NSNotFound)"])
        }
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
            window.sendEvent(event(.rightMouseDown, in: window))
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
        func copy() { window.sendEvent(event(.keyDown, key: 8, characters: "c", modifiers: .meta, in: window)) }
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
