import XCTest
import AppKit
import LoomCompiler
import LoomCore
import LoomUI
import TGUIKit
@testable import InputDataUI

final class LoomTypeFocusTests: XCTestCase {
    private final class HostedSearch: LoomNativeTextInput {
        let search = LoomSearchView(frame: .zero, style: .init(background: NSColor.gray.cgColor, searchImage: HostedSearch.image(), clearImage: HostedSearch.image(), placeholder: "Search", textColor: .black, placeholderColor: .gray))
        var view: NSView { search }
        var onSubmit: ((String) -> Void)?
        var responder: NSResponder? { search.textInput }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        func shake() {}

        static func image() -> CGImage {
            let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            return context.makeImage()!
        }
    }

    private var window: Window?
    private var screen: LoomScreenController?

    override func tearDown() {
        screen?.viewWillDisappear(false)
        screen?.viewDidDisappear(false)
        window?.contentView = nil
        window?.close()
        screen = nil
        window = nil
        super.tearDown()
    }

    private func present(_ source: String, outsideEditor: NSTextView? = nil) throws -> (LoomScreenController, HostedSearch) {
        UITestBootstrap.install()
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let screen = try LoomScreenController(.binary(LoomCompiler.compile(source).encoded()), environment: environment)
        let hosted = HostedSearch()
        screen.media = { element, _ in element.style.image == "test:search" ? hosted : nil }
        let frame = NSRect(x: 0, y: 0, width: 360, height: 400)
        let window = Window(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        self.window = window
        self.screen = screen
        screen.loadViewIfNeeded(frame)
        if let outsideEditor {
            let container = NSView(frame: frame)
            outsideEditor.frame = NSRect(x: 0, y: 0, width: 360, height: 40)
            container.addSubview(outsideEditor)
            container.addSubview(screen.view)
            window.contentView = container
            window.makeFirstResponder(outsideEditor)
        } else {
            window.contentView = screen.view
        }
        window.makeKeyAndOrderFront(nil)
        screen.viewWillAppear(false)
        screen.viewDidAppear(false)
        screen.loomView?.updateNow()
        return (screen, hosted)
    }

    private func type(_ text: String, keyCode: UInt16, in window: Window) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: keyCode))
        window.sendEvent(event)
    }

    private let source = """
    meta typeFocus = "search"
    state query = ""
    VStack {
        Media("test:search").frame(height: 30).fillWidth().id("search")
        Text("Rows")
    }
    """

    func testTypingWithNothingFocusedGoesIntoAHostedSearch() throws {
        let (_, hosted) = try present(source)
        let window = try XCTUnwrap(self.window)
        XCTAssertFalse(window.firstResponder === hosted.search.textInput, "the search must not take focus on open")
        try type("a", keyCode: 0, in: window)
        XCTAssertTrue(window.firstResponder === hosted.search.textInput)
        XCTAssertEqual(hosted.search.query, "a")
        try type("b", keyCode: 11, in: window)
        XCTAssertEqual(hosted.search.query, "ab")
    }

    func testTypeFocusWorksWhenOpeningDoesNotAutofocus() throws {
        let (_, hosted) = try present("meta autoFocus = false\n" + source)
        let window = try XCTUnwrap(self.window)
        try type("q", keyCode: 12, in: window)
        XCTAssertTrue(window.firstResponder === hosted.search.textInput)
        XCTAssertEqual(hosted.search.query, "q")
    }

    func testModalHonorsAutoFocusOptOutWhileRoutingTyping() throws {
        let (screen, hosted) = try present("meta autoFocus = false\n" + source)
        let modal = LoomModalController(screen)
        XCTAssertEqual(modal.becomeFirstResponder(), false)
        XCTAssertTrue(modal.firstResponder() === hosted.search.textInput)
    }

    func testWithoutTypeFocusAHostedSearchIsLeftAlone() throws {
        let (_, hosted) = try present(source.replacingOccurrences(of: "meta typeFocus = \"search\"\n", with: ""))
        let window = try XCTUnwrap(self.window)
        try type("a", keyCode: 0, in: window)
        XCTAssertEqual(hosted.search.query, "")
    }

    func testTypingGoesIntoTheSearchWhenAnEditorOutsideTheScreenIsFocused() throws {
        let chatInput = NSTextView(frame: .zero)
        chatInput.isEditable = true
        let (screen, hosted) = try present(source, outsideEditor: chatInput)
        let window = try XCTUnwrap(self.window)
        XCTAssertTrue(window.firstResponder === chatInput)
        XCTAssertTrue(screen.firstResponder() === hosted.search.textInput)
    }
}
