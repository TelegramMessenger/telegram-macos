import AppKit
import InputTextView
import LoomAppKit
import LoomUI
import XCTest
@testable import ChatInputPanel

extension ChatHistoryMediaModeTests {
    func testRevealedLettersHideBehindSymbolsAndThenShowTheText() throws {
        UITestBootstrap.install()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let editor = InputEditingSession(size: NSSize(width: 300, height: 80)), content = try XCTUnwrap(window.contentView)
        content.wantsLayer = true
        editor.scrollView.frame = content.bounds
        content.addSubview(editor.scrollView)
        let text = editor.inputView as! MacTextEditor, effect = ChatDictationTextEffect(editor: editor, animationsEnabled: true)
        try XCTSkipUnless(effect.canAnimate)
        text.insertText("ab", replacementRange: NSRange(location: 0, length: 0))
        func alpha(_ index: Int) -> CGFloat? { (text.textLayout.manager.temporaryAttribute(.foregroundColor, atCharacterIndex: index, effectiveRange: nil) as? NSColor)?.alphaComponent }
        func symbols(_ layer: CALayer?) -> Int { (layer?.name == "dictationScramble" ? 1 : 0) + (layer?.sublayers ?? []).reduce(0) { $0 + symbols($1) } }
        effect.revealChange(from: "", to: "ab")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        effect.redraw()
        XCTAssertEqual(alpha(0), 0)
        XCTAssertEqual(alpha(1), 0)
        XCTAssertEqual(symbols(content.layer), 2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        effect.redraw()
        XCTAssertNil(alpha(0))
        XCTAssertNil(alpha(1))
        XCTAssertEqual(symbols(content.layer), 0)
    }
}
