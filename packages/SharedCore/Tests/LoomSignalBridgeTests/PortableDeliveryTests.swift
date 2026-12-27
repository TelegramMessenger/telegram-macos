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

class WindowPresenter: LoomWindowPresenter {
    var presented: [LoomPresentedWindow] = [], carried: [LoomPresentedWindow] = []
    func present(_ window: LoomPresentedWindow) { presented.append(window) }
    func withdraw(_ window: LoomPresentedWindow) {}
    func place(_ window: LoomPresentedWindow, _ frame: CGRect) {}
    func setFullScreen(_ window: LoomPresentedWindow, _ full: Bool) {}
    func setTitle(_ window: LoomPresentedWindow, _ title: String) {}
    func drag(_ window: LoomPresentedWindow) { carried.append(window) }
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
        func accessibilitySelect(_ range: NSRange) {}
        func accessibilityRect(for range: NSRange) -> CGRect { .zero }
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
        var preview: (image: LoomPixelImage, frame: CGRect)?

        func dragFiles(_ paths: [String], picture: (image: LoomPixelImage, frame: CGRect)?) -> Bool {
            preview = picture
            return paths == ["photo.jpg"]
        }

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

    func testFileDragPassesThePictureWithoutKeepingItsOwner() throws {
        LoomView.makeSurface = { ScrollingSurface($0) }
        defer { LoomView.makeSurface = nil }
        let window = makeWindow(), view = try makeView(in: window.root), down = event(.mouseDown, in: window)
        let image = try XCTUnwrap(LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 0, 255]))
        weak var owner: NSObject?
        func start(_ path: String) -> AnyObject? {
            let source = NSObject()
            owner = source
            return Hosts.current.dragFile(path, from: view, owner: source, event: down, frame: view.bounds, image: image, ended: {})
        }
        let session = try XCTUnwrap(start("photo.jpg"))
        withExtendedLifetime(session) { XCTAssertNil(owner) }
        let preview = (view.surface as? ScrollingSurface)?.preview
        XCTAssertEqual(preview?.image.width, image.width)
        XCTAssertEqual(preview?.frame, view.bounds)
        XCTAssertNil(start("missing"))
        view.removeFromSuperview()
        XCTAssertNil(Hosts.current.dragToken("chat", PlatformPasteboardType("chat"), from: view, owner: view, event: down, frame: view.bounds, image: image,
                                           size: view.bounds.size, moved: { _ in }, ended: { _, _ in }))
    }

    private final class MenuHost: PlatformTextEditorHost {
        var acceptsPastedImages = true
        var offered: [PlatformTextCommand] = []
        var files = [[URL]]()
        func showEditorMenu(_ commands: [PlatformTextCommand], event: PlatformInputEvent) -> Bool {
            offered = commands
            return true
        }
        func pasteSelection(native: () -> Void) {
            let urls = Platform.current.pasteboard.pasteboardItems.compactMap(\.fileURL)
            if acceptsPastedImages, !urls.isEmpty { files.append(urls) } else { native() }
        }
    }

    private func makeEditor(_ host: MenuHost, in window: PortableWindow) -> PortableTextEditor {
        let editor = PortableTextEditor(size: window.root.bounds.size, attributes: [:], rules: host)
        editor.host = host
        editor.view.frame = window.root.bounds
        window.root.addSubview(editor.view)
        return editor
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
        list.scrollWheel(with: try XCTUnwrap(event(.scroll, in: window).loomEvent))
        XCTAssertEqual(handed, 1)
        XCTAssertEqual(surface.points.count, 2)
    }

    func testAWheelTurnGivenToAListScrollsItWithThePointerBesideIt() throws {
        LoomView.makeSurface = { ScrollingSurface($0) }
        defer { LoomView.makeSurface = nil }
        let window = makeWindow()
        let page = try makeView("VStack(spacing: 0) { Rect().frame(height: 60)\nScrollView { Rect().frame(width: 100, height: 400) }.fillWidth().frame(height: 40).id(\"list\") }", in: window.root)
        page.updateNow()
        let scroll = try XCTUnwrap(page.element(id: "list")), turn = event(.scroll, in: window)
        XCTAssertEqual(page.rect(of: scroll), CGRect(x: 0, y: 60, width: 100, height: 40))
        page.scroll(turn, in: scroll)
        page.shouldScroll = { _ in false }
        page.scroll(turn, in: scroll)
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
        let services = Platform.current, board = MemoryPasteboard()
        Platform.install(Platform.headless(pasteboard: board))
        defer { Platform.install(services) }
        let host = MenuHost(), window = makeWindow(), editor = makeEditor(host, in: window)
        defer { window.close() }
        func pasteCommand() -> PlatformTextCommand? {
            host.offered = []
            window.sendEvent(event(.rightMouseDown, in: window))
            return host.offered.first { $0.kind == .paste }
        }
        let files = ["a.txt", "b.txt"].map { FileManager.default.temporaryDirectory.appendingPathComponent($0) }
        XCTAssertTrue(board.writeFileURLs(files))
        try XCTUnwrap(pasteCommand()).perform()
        let input = try XCTUnwrap(window.focusedTextInput?.documentTextInput)
        XCTAssertTrue(input.performCommand("paste:"))
        input.paste("picked")
        XCTAssertEqual(host.files, [files, files])
        XCTAssertEqual(editor.string, "picked")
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
        XCTAssertEqual(editor.string, "pickedplain")
        editor.isEditable = false
        XCTAssertNil(pasteCommand())
        _ = input.performCommand("paste:")
        input.paste("blocked")
        XCTAssertEqual(editor.string, "pickedplain")
    }

    func testARightClickKeepsTheSelectionUnderTheMouse() {
        let host = MenuHost(), window = makeWindow(), editor = makeEditor(host, in: window)
        defer { window.close() }
        editor.textInset = CGSize(width: 12, height: 6)
        for (text, letter, part, line, selected, kept) in [("one two", 0, 0.2, 0, 0 ..< 3, 0 ..< 3), ("one two", 2, 0.8, 0, 0 ..< 3, 0 ..< 3), ("one two", 5, 0.2, 0, 0 ..< 3, 5 ..< 5), ("one two", 5, 0.8, 0, 0 ..< 3, 6 ..< 6),
                                                           ("one two", 6, 0.8, 0, 0 ..< 7, 0 ..< 7), ("one two", 6, 3, 0, 0 ..< 7, 0 ..< 7), ("one two\n", 6, 3, 0, 0 ..< 8, 0 ..< 8),
                                                           ("one two\n", 3, 0.5, 1, 0 ..< 8, 8 ..< 8)] as [(String, Int, CGFloat, CGFloat, Range<Int>, Range<Int>)] {
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.textStorage.length))
            let frame = editor.layout.rect(of: NSRange(location: letter, length: 1)).offsetBy(dx: 12, dy: 6)
            editor.setSelectedRange(NSRange(selected))
            window.sendEvent(event(.rightMouseDown, at: editor.view.convert(CGPoint(x: frame.minX + frame.width * part, y: frame.midY + frame.height * line), to: nil), in: window))
            XCTAssertEqual(editor.selectedRange(), NSRange(kept), "\(text) \(letter) \(part)")
            XCTAssertEqual(host.offered.map(\.kind).contains(.cut), !kept.isEmpty)
        }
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
