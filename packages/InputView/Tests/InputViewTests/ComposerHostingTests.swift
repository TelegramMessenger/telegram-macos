import AppKit
import LoomAppKit; import Colors; import FoundationUtils
import XCTest
@testable import InputView
@testable import ChatInputText

final class ComposerHostingTests: XCTestCase {
    func testTheLoomEditorOwnsFocusAndReleasesWithItsOwner() throws {
        _ = NSApplication.shared
        weak var releasedOwner: ChatInputTextView?
        weak var releasedEditor: MacTextEditor?
        var retainedEditor: MacTextEditor?

        try autoreleasepool {
            let frame = NSRect(x: 0, y: 0, width: 300, height: 80)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let input = ChatInputTextView(frame: frame)
            let editor = input.loomEditor
            window.contentView?.addSubview(input.scrollView)
            releasedOwner = input
            releasedEditor = editor

            XCTAssertIdentical(ChatInputTextView.owner(of: editor), input)
            XCTAssertIdentical(ChatInputTextView.owner(of: editor.view), input)
            let document = try XCTUnwrap(input.scrollView.documentView)
            XCTAssertTrue(editor.view.isDescendant(of: document))
            XCTAssertIdentical(editor.view.documentTextInput, editor.editor)
            XCTAssertTrue(window.makeFirstResponder(input.editorResponder))
            XCTAssertIdentical(window.firstResponder, editor.view)
            XCTAssertTrue(window.hasEditableTextResponder)
            editor.isEditable = false
            XCTAssertFalse(window.hasEditableTextResponder)
            editor.isEditable = true

            XCTAssertTrue(window.makeFirstResponder(nil))
            XCTAssertFalse(window.hasEditableTextResponder)
            input.scrollView.removeFromSuperview()
            input.scrollView.documentView = nil
            editor.view.removeFromSuperview()
            XCTAssertNil(editor.view.window)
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

    func testPasteIsOfferedForAClipboardThatHoldsOnlyAnImage() {
        _ = NSApplication.shared
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)
        let input = ChatInputTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        let host = StateEchoingInputHost()
        input.delegate = host
        input.loomEditor.editor.pasteboard = pasteboard
        let paste = NSMenuItem(title: "", action: #selector(NSText.paste(_:)), keyEquivalent: "")

        withExtendedLifetime(host) {
            XCTAssertTrue(input.loomEditor.view.validateUserInterfaceItem(paste))
            input.loomEditor.isEditable = false
            XCTAssertFalse(input.loomEditor.view.validateUserInterfaceItem(paste))
        }
    }

    func testSendSnapshotDrawsTheDraftWithoutItsCaret() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 180, height: 46)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let input = ChatInputTextView(frame: frame)
        window.contentView?.addSubview(input.scrollView)
        input.attributedText = NSAttributedString(string: "MMMM", attributes: [.font: LoomFont.systemFont(ofSize: 16), .foregroundColor: PlatformColor(0xff0000).nsColor])
        input.updateLayout(size: frame.size, textHeight: input.textHeightForWidth(frame.width), transition: .immediate)
        XCTAssertTrue(window.makeFirstResponder(input.editorResponder))
        input.textView.caretColor = PlatformColor(0x0000ff)
        let image = NSBitmapImageRep(cgImage: try XCTUnwrap(input.caretlessSnapshot()))
        var ink = 0
        var caret = 0
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide {
                guard let pixel = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), pixel.alphaComponent > 0.5 else { continue }
                if pixel.redComponent - pixel.blueComponent > 0.5 { ink += 1 }
                if pixel.blueComponent - pixel.redComponent > 0.5 { caret += 1 }
            }
        }
        XCTAssertGreaterThan(ink, 10)
        XCTAssertEqual(caret, 0)
        XCTAssertEqual(input.textView.caretColor, PlatformColor(0x0000ff))
    }
}
