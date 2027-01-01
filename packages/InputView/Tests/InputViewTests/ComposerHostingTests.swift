import Foundation
#if os(macOS)
import AppKit
import LoomAppKit
#endif
import XCTest
@testable import InputView
@testable import ChatInputText
import Colors; import FoundationUtils
import LoomCore
import LoomUI
import PlatformServices

class ComposerEditorTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        prepareEditors()
    }
}

final class ComposerHostingTests: ComposerEditorTestCase {
    func testTheLoomEditorOwnsFocusAndReleasesWithItsOwner() throws {
        weak var releasedOwner: ChatInputTextView?
        weak var releasedEditor: PlatformTextEditor?
        var retainedEditor: PlatformTextEditor?

        try autoreleasepool {
            let frame = NSRect(x: 0, y: 0, width: 300, height: 80)
            let window = EditorWindow(frame.size)
            defer { window.close() }
            let input = ChatInputTextView(frame: frame)
            let editor = input.textView
            let view = input.editorMount.view
            window.add(input.scrollView)
            releasedOwner = input
            releasedEditor = editor

            XCTAssertIdentical(ChatInputTextView.owner(of: editor), input)
            XCTAssertIdentical(ChatInputTextView.owner(of: view), input)
            let document = input.containerView
            XCTAssertTrue(view.isDescendant(of: document))
            XCTAssertNotNil((view as? any LoomPageView)?.documentTextInput)
            XCTAssertTrue(window.focus(input.editorResponder))
            XCTAssertTrue(window.focuses(view))
            XCTAssertTrue(window.takesTyping)
            editor.isEditable = false
            XCTAssertFalse(window.takesTyping)
            editor.isEditable = true

            XCTAssertTrue(window.focus(nil))
            XCTAssertFalse(window.takesTyping)
            input.scrollView.removeFromSuperview()
            view.removeFromSuperview()
            XCTAssertNil(view.window)
            retainedEditor = editor
        }

        XCTAssertNil(releasedOwner)
        XCTAssertNil(retainedEditor?.host)
        retainedEditor = nil

        let deadline = Date().addingTimeInterval(0.75)
        while releasedEditor != nil && Date() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        }
        XCTAssertNil(releasedEditor)
    }

    #if os(macOS)
    func testPasteIsOfferedForAClipboardThatHoldsOnlyAnImage() {
        let previous = Platform.current, native = NSPasteboard.withUniqueName(), pasteboard = MemoryPasteboard()
        defer { native.releaseGlobally(); Platform.install(previous) }
        let input = ChatInputTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        let host = StateEchoingInputHost(); input.delegate = host
        input.loomEditor.editor.pasteboard = native
        Platform.install(Platform.headless(pasteboard: pasteboard))
        let paste = NSMenuItem(title: "", action: #selector(NSText.paste(_:)), keyEquivalent: "")
        let page = input.loomEditor.view as? LoomPageHostView
        withExtendedLifetime(host) {
            XCTAssertEqual(page?.validateUserInterfaceItem(paste), false)
            XCTAssertTrue(pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png))
            XCTAssertEqual(pasteboard.types, [.png])
            XCTAssertEqual(page?.validateUserInterfaceItem(paste), true)
            input.loomEditor.isEditable = false
            XCTAssertEqual(page?.validateUserInterfaceItem(paste), false)
        }
    }
    #endif

    func testSendSnapshotDrawsTheDraftWithoutItsCaret() throws {
        let frame = NSRect(x: 0, y: 0, width: 180, height: 46)
        let window = EditorWindow(frame.size)
        defer { window.close() }
        let input = ChatInputTextView(frame: frame)
        window.add(input.scrollView)
        input.attributedText = NSAttributedString(string: "MMMM", attributes: [.font: LoomFont.systemFont(ofSize: 16), .foregroundColor: PlatformColor(0xff0000).ink])
        input.updateLayout(size: frame.size, textHeight: input.textHeightForWidth(frame.width))
        XCTAssertTrue(window.focus(input.editorResponder))
        input.textView.caretColor = PlatformColor(0x0000ff)
        var ink = 0
        var caret = 0
        for pixel in snapshotPixels(try XCTUnwrap(input.caretlessSnapshot())) where pixel.alpha > 0.5 {
            if pixel.red - pixel.blue > 0.5 { ink += 1 }
            if pixel.blue - pixel.red > 0.5 { caret += 1 }
        }
        XCTAssertGreaterThan(ink, 10)
        XCTAssertEqual(caret, 0)
        XCTAssertEqual(input.textView.caretColor, PlatformColor(0x0000ff))
    }
}
