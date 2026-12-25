import AppKit
import XCTest
@testable import InputView
@testable import ChatInputText
import LoomAppKit; import Colors; import FoundationUtils
import LoomUI

class ComposerAttributeRefreshMacTests: XCTestCase {
    private final class EditRecorder: NSObject, NSTextStorageDelegate {
        var ranges: [NSRange] = []

        func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
            ranges.append(editedRange)
        }
    }

    private func refresh(_ view: PlatformTextEditor) {
        refreshTextInputAttributes(textView: view, primaryTextColor: .black, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 13, spoilersRevealed: false, availableEmojis: [])
    }

    func testUnchangedComposerLayoutLeavesTheBackgroundLayerAlone() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = input.loomEditor
        view.insertText("abc", replacementRange: view.selectedRange())
        view.setSelectedRange(NSMakeRange(1, 1))
        input.updateTextContainerInset()
        let layer = try XCTUnwrap(view.view.layer)
        var writes = 0
        let observation = layer.observe(\.backgroundColor) { _, _ in writes += 1 }
        defer { observation.invalidate() }
        for _ in 0 ..< 3 {
            input.updateTextElements()
        }
        XCTAssertEqual(writes, 0)

        let theme = input.theme
        let color: PlatformColor = theme.backgroundColor == PlatformColor(0xff0000) ? PlatformColor(0x0000ff) : PlatformColor(0xff0000)
        input.theme = .init(quote: theme.quote, indicatorColor: PlatformColor(0x00ff00), backgroundColor: color, selectingColor: PlatformColor(0xffff00), textColor: theme.textColor, accentColor: theme.accentColor, grayTextColor: theme.grayTextColor, fontSize: theme.fontSize)
        XCTAssertGreaterThan(writes, 0)
        XCTAssertEqual(view.backgroundColor, color.withAlphaComponent(0.01))
        XCTAssertEqual(view.caretColor, PlatformColor(0x00ff00))
        XCTAssertEqual(view.selectionColor, PlatformColor(0xffff00))
        let afterChange = writes
        input.updateTextElements()
        XCTAssertEqual(writes, afterChange)
        view.backgroundColor = PlatformColor(0x800080)
        view.caretColor = PlatformColor(0xff0000)
        view.selectionColor = .black
        input.updateTextElements()
        XCTAssertEqual(view.backgroundColor, color.withAlphaComponent(0.01))
        XCTAssertEqual(view.caretColor, PlatformColor(0x00ff00))
        XCTAssertEqual(view.selectionColor, PlatformColor(0xffff00))
        XCTAssertEqual(view.selectedRange(), NSMakeRange(1, 1))
    }

    func testPlainDraftKeepsSelectionAndAppliesTheComposerStyle() {
        let text = NSMutableAttributedString(string: "שלום World")
        let range = NSRange(location: 0, length: text.length)
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = .rightToLeft
        text.addAttribute(.paragraphStyle, value: style, range: range)
        text.addAttribute(.foregroundColor, value: PlatformColor(0xff0000).nsColor, range: NSRange(location: 0, length: 2))
        let view = detachedEditor()
        view.textStorage.setAttributedString(text)
        let selection = NSRange(location: 2, length: 3)
        view.setSelectedRange(selection)

        refresh(view)

        let result = view.attributedString()
        XCTAssertEqual(result.string, text.string)
        XCTAssertEqual(view.selectedRange(), selection)
        for index in [0, text.length - 1] {
            XCTAssertEqual(result.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor, PlatformColor.black.nsColor)
            XCTAssertEqual((result.attribute(.font, at: index, effectiveRange: nil) as? NSFont)?.pointSize, 13)
            XCTAssertEqual((result.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)?.baseWritingDirection, .rightToLeft)
        }
    }

    func testQuoteAfterPlainTextStillExpandsToTheWholeLine() {
        let draft = ChatTextInputState(inputText: "first\nsecond", selectionRange: 0 ..< 0, attributes: [.quote(8 ..< 10, false)])
        let view = detachedEditor()
        view.textStorage.setAttributedString(chatInputStateText(draft.inputText, attributes: draft.attributes))

        refresh(view)

        let quotes = chatTextAttributes(from: view.attributedString()).compactMap { attribute -> Range<Int>? in
            if case let .quote(range, _) = attribute { return range }
            return nil
        }
        XCTAssertEqual(quotes, [6 ..< 12])
    }

    func testRefreshOnlyInvalidatesChangedRunsAndKeepsNativeAttributes() throws {
        let draft = ChatTextInputState(inputText: "one\nשם\nlink hide x", selectionRange: 0 ..< 0, attributes: [
            .quote(0 ..< 3, true), .bold(0 ..< 3), .italic(4 ..< 6),
            .url(7 ..< 11, "https://example.org"), .spoiler(12 ..< 16)
        ])
        let view = detachedEditor()
        let storage = try XCTUnwrap(view.textStorage)
        storage.setAttributedString(chatInputStateText(draft.inputText, attributes: draft.attributes))
        let paragraph = NSMutableParagraphStyle()
        paragraph.baseWritingDirection = .rightToLeft
        paragraph.lineSpacing = 3
        storage.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 4, length: 3))
        storage.addAttribute(.kern, value: 2, range: NSRange(location: 7, length: 4))
        let selection = NSRange(location: 4, length: 2)
        view.setSelectedRange(selection)
        refresh(view)
        let before = NSAttributedString(attributedString: storage)
        let recorder = EditRecorder()
        view.editor.textStorage.delegate = recorder
        refresh(view)
        XCTAssertTrue(recorder.ranges.isEmpty)

        let last = NSRange(location: storage.length - 1, length: 1)
        storage.addAttributes([.foregroundColor: PlatformColor(0xff0000).nsColor, .underlineStyle: 1], range: last)
        recorder.ranges.removeAll()
        refresh(view)
        XCTAssertEqual(recorder.ranges, [last])
        XCTAssertEqual(view.selectedRange(), selection)
        XCTAssertEqual(storage, before)
        let kept = try XCTUnwrap(storage.attribute(.paragraphStyle, at: 4, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual([kept.lineSpacing, CGFloat(kept.baseWritingDirection.rawValue)], [3, CGFloat(NSWritingDirection.rightToLeft.rawValue)])
        XCTAssertEqual(storage.attribute(.kern, at: 8, effectiveRange: nil) as? NSNumber, 2)
    }

    func testRefreshKeepsTextKitFallbackFontsWithoutEditingTheEntireDraft() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = input.loomEditor
        let storage = try XCTUnwrap(view.textStorage)
        let text = "abc אבג 😃 中文测试 हिन्दी e\u{301} العربية xyz 😃 אבג abc"
        storage.setAttributedString(NSAttributedString(string: text, attributes: [.font: LoomFont.normal(13)]))
        let selection = (text as NSString).range(of: "😃")
        view.setSelectedRange(selection)
        refresh(view)
        let reference = NSAttributedString(attributedString: storage)
        let recorder = EditRecorder()
        view.editor.textStorage.delegate = recorder
        refresh(view)
        XCTAssertEqual(storage, reference)
        XCTAssertTrue(recorder.ranges.isEmpty)

        let pasted = NSMakeRange(0, 3)
        storage.addAttribute(.font, value: LoomFont.boldSystemFont(ofSize: 13), range: pasted)
        recorder.ranges.removeAll()
        refresh(view)
        XCTAssertEqual(storage, reference)
        XCTAssertEqual(recorder.ranges, [pasted])
        XCTAssertEqual(view.selectedRange(), selection)
    }

    func testRefreshClearsStaleDecorationsAndKeepsUnrelatedAttributesOnEachRun() throws {
        let view = detachedEditor()
        let storage = try XCTUnwrap(view.textStorage)
        let draft = ChatTextInputState(inputText: "a😀bc", selectionRange: 1 ..< 3, attributes: [
            .strikethrough(0 ..< 3), .underline(1 ..< 4), .spoiler(1 ..< 3), .analyticsExcluded(3 ..< 4)
        ])
        storage.setAttributedString(chatInputStateText(draft.inputText, attributes: draft.attributes))
        let original = NSAttributedString.Key("original")
        storage.addAttributes([.backgroundColor: PlatformColor(0xff0000).nsColor, .underlineStyle: 2, .strikethroughStyle: 2, original: "paste"], range: NSMakeRange(0, storage.length))
        storage.addAttribute(chatInputAnalyticsExcludedAttribute, value: false, range: NSMakeRange(3, 1))
        view.setSelectedRange(NSRange(draft.selectionRange))

        refresh(view)

        XCTAssertEqual(view.selectedRange(), NSRange(draft.selectionRange))
        for index in 0 ..< storage.length {
            let run = storage.attributes(at: index, effectiveRange: nil)
            XCTAssertNil(run[.backgroundColor])
            XCTAssertEqual(run[.strikethroughStyle] as? Int, index < 3 ? 1 : nil)
            XCTAssertEqual(run[.underlineStyle] as? Int, (1 ..< 4).contains(index) ? 1 : nil)
            XCTAssertEqual(run[.foregroundColor] as? NSColor, (1 ..< 3).contains(index) ? PlatformColor.clear.nsColor : PlatformColor.black.nsColor)
            XCTAssertEqual(run[chatInputAnalyticsExcludedAttribute] as? Bool, index == 3 ? true : nil)
            XCTAssertEqual(run[original] as? String, "paste")
        }
    }

    func testRefreshDiscardsUnrecognizedPastedQuoteAndEmojiValues() throws {
        let view = detachedEditor()
        let storage = try XCTUnwrap(view.textStorage)
        storage.setAttributedString(NSAttributedString(string: "paste", attributes: [
            TextInputAttributes.quote: 1, TextInputAttributes.customEmoji: 1
        ]))
        refresh(view)
        XCTAssertNil(storage.attribute(TextInputAttributes.quote, at: 0, effectiveRange: nil))
        XCTAssertNil(storage.attribute(TextInputAttributes.customEmoji, at: 0, effectiveRange: nil))
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, PlatformColor.black.nsColor)
    }

    func testTypingColorFollowsSpecialAttributesAnywhereInTheDraft() throws {
        let editor = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = editor.loomEditor
        editor.allowsUndoMutation = { false }
        let storage = try XCTUnwrap(view.textStorage)
        let text = String(repeating: "😀 link text ", count: 40) + "😀"
        let end = text.utf16.count
        let cursor = NSMakeRange(end, 0)
        let plain = ChatTextInputState(inputText: text, selectionRange: end ..< end, attributes: [
            .bold(0 ..< 2), .url(3 ..< 7, "https://example.org"), .italic(8 ..< 12)
        ])
        storage.setAttributedString(chatInputStateText(plain.inputText, attributes: plain.attributes))
        view.setSelectedRange(cursor)
        view.typingAttributes = [.foregroundColor: PlatformColor(0x800080).nsColor]
        func check(_ expected: PlatformColor) {
            XCTAssertTrue(view.shouldChangeText(in: cursor, replacementString: "x"))
            XCTAssertEqual(view.typingAttributes[.foregroundColor] as? NSColor, expected.nsColor)
            XCTAssertEqual(view.selectedRange(), cursor)
        }
        check(editor.theme.textColor)
        for start in [0, 13 * 20, end - 2] {
            let range = start ..< start + 2
            for attribute in [ChatTextInputAttribute.uid(range, 42), .quote(range, false), .spoiler(range), .animated(range, "😀", 123, nil, nil)] {
                let draft = ChatTextInputState(inputText: text, selectionRange: end ..< end, attributes: plain.attributes + [attribute])
                storage.setAttributedString(chatInputStateText(draft.inputText, attributes: draft.attributes))
                if case .spoiler = attribute {
                    storage.addAttribute(TextInputAttributes.spoiler, value: 0, range: NSRange(range))
                }
                check(PlatformColor(0x800080))
                storage.setAttributedString(chatInputStateText(plain.inputText, attributes: plain.attributes))
                check(editor.theme.textColor)
            }
        }
    }

    func testRepeatedRefreshKeepsEntitiesSelectionAndEmojiIdentity() {
        let draft = ChatTextInputState(inputText: "Alice link hide 😀\ntail", selectionRange: 0 ..< 0, attributes: [
            .uid(1 ..< 4, 42), .url(6 ..< 10, "https://example.org"), .bold(6 ..< 10),
            .spoiler(11 ..< 15), .animated(16 ..< 18, "😀", 123, nil, nil),
            .quote(20 ..< 21, true), .analyticsExcluded(19 ..< 23)
        ])
        let view = detachedEditor()
        let text = chatInputStateText(draft.inputText, attributes: draft.attributes)
        let emoji = text.attribute(TextInputAttributes.customEmoji, at: 16, effectiveRange: nil) as? TextInputTextCustomEmojiAttribute
        view.textStorage.setAttributedString(text)
        let selection = NSRange(location: 6, length: 9)
        view.setSelectedRange(selection)

        for revealed in [false, true, false] {
            refreshTextInputAttributes(textView: view, primaryTextColor: .black, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 13, spoilersRevealed: revealed, availableEmojis: [])
            let result = view.attributedString()
            let entities = chatTextAttributes(from: result)
            XCTAssertEqual(result.string, draft.inputText)
            XCTAssertEqual(view.selectedRange(), selection)
            XCTAssertEqual(entities.count, 7)
            XCTAssertTrue(entities.contains(.uid(0 ..< 5, 42)))
            XCTAssertTrue(entities.contains(.quote(19 ..< 23, true)))
            XCTAssertTrue(entities.contains(.analyticsExcluded(19 ..< 23)))
            XCTAssertTrue(entities.contains(.url(6 ..< 10, "https://example.org")))
            XCTAssertTrue(entities.contains(.bold(6 ..< 10)))
            XCTAssertTrue(entities.contains(.spoiler(11 ..< 15)))
            XCTAssertTrue(result.attribute(TextInputAttributes.customEmoji, at: 16, effectiveRange: nil) as? TextInputTextCustomEmojiAttribute === emoji)
            XCTAssertEqual(result.attribute(.foregroundColor, at: 11, effectiveRange: nil) as? NSColor, revealed ? PlatformColor.black.nsColor : PlatformColor.clear.nsColor)
            XCTAssertEqual(result.attribute(.foregroundColor, at: 6, effectiveRange: nil) as? NSColor, .blue)
        }
    }

    func testComposerRefreshMatchesFullRefreshThroughEditsAndThemeChanges() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 360, 120))
        let view = input.textView
        let storage = try XCTUnwrap(view.textStorage)
        let draft = ChatTextInputState(inputText: "Alice hides 😀 and a link\nquote\ntail", selectionRange: 0 ..< 0, attributes: [
            .uid(0 ..< 5, 123), .spoiler(6 ..< 11), .bold(6 ..< 14), .italic(12 ..< 18),
            .url(21 ..< 25, "https://example.org"), .quote(26 ..< 31, false)
        ])
        storage.setAttributedString(chatInputStateText(draft.inputText, attributes: draft.attributes))

        func check(_ color: PlatformColor = .black, accent: PlatformColor = PlatformColor(0x0000ff), size: CGFloat = 13, reveal: Bool = false, line: UInt = #line) throws {
            let reference = detachedEditor(.zero)
            let expected = try XCTUnwrap(reference.textStorage)
            expected.setAttributedString(storage)
            let selection = view.selectedRange()
            for target in [reference, view] {
                refreshTextInputAttributes(textView: target, primaryTextColor: color, accentTextColor: accent, baseFontSize: size, spoilersRevealed: reveal, availableEmojis: [])
            }
            XCTAssertEqual(view.selectedRange(), selection, line: line)
            XCTAssertEqual(chatTextAttributes(from: storage).sorted(), chatTextAttributes(from: expected).sorted(), line: line)
            let actualRuns = NSMutableAttributedString(attributedString: storage)
            let expectedRuns = NSMutableAttributedString(attributedString: expected)
            for runs in [actualRuns, expectedRuns] {
                runs.removeAttribute(TextInputAttributes.textMention, range: NSMakeRange(0, runs.length))
            }
            XCTAssertEqual(actualRuns, expectedRuns, line: line)
        }

        try check()
        try check()
        view.setSelectedRange(NSMakeRange(storage.length, 0))
        view.insertText("!", replacementRange: view.selectedRange())
        try check()
        try check(reveal: true)
        try check(PlatformColor(0x0000ff), reveal: true)
        try check(PlatformColor(0x0000ff), accent: PlatformColor(0xff0000), reveal: true)
        try check(PlatformColor(0x0000ff), accent: PlatformColor(0xff0000), size: 17, reveal: true)
        try check()
        storage.addAttribute(.foregroundColor, value: PlatformColor(0xff8000).nsColor, range: NSMakeRange(2, 1))
        storage.addAttribute(TextInputAttributes.underline, value: true, range: NSMakeRange(storage.length - 2, 2))
        storage.append(NSAttributedString(string: " pasted", attributes: [.backgroundColor: PlatformColor(0xffff00).nsColor]))
        try check()
        storage.replaceCharacters(in: NSMakeRange(5, 1), with: "X")
        try check()
        storage.deleteCharacters(in: NSMakeRange(25, 1))
        try check()
        storage.setAttributedString(NSAttributedString(string: "next draft"))
        try check()
    }

    func testForeignTextViewUsesFullStyleRefresh() throws {
        let owner = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let foreign = detachedEditor(owner.loomEditor.view.frame.size)
        XCTAssertIdentical(ChatInputTextView.owner(of: owner.textView), owner)
        XCTAssertNil(ChatInputTextView.owner(of: foreign))

        let storage = try XCTUnwrap(foreign.textStorage)
        let text = "prefix tail"
        storage.setAttributedString(NSAttributedString(string: text, attributes: [.foregroundColor: PlatformColor(0xff0000).nsColor]))
        refresh(foreign)
        let first = NSRange(location: 0, length: 1)
        storage.addAttribute(.foregroundColor, value: PlatformColor(0xff8000).nsColor, range: first)
        refresh(foreign)

        XCTAssertEqual(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, PlatformColor.black.nsColor)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: storage.length - 1, effectiveRange: nil) as? NSColor, PlatformColor.black.nsColor)
        XCTAssertEqual(storage.string, text)
    }

    func testRefreshMatchesFreshRenderingForOverlappingStylesAndChangingPalette() throws {
        let draft = ChatTextInputState(inputText: "abcdefghijklmnop", selectionRange: 0 ..< 0, attributes: [
            .bold(1 ..< 9), .italic(3 ..< 11), .code(5 ..< 13), .pre(13 ..< 16, "swift"),
            .underline(2 ..< 5), .strikethrough(4 ..< 10), .date(10 ..< 11, 123),
            .spoiler(7 ..< 12), .url(6 ..< 9, "https://example.org"), .analyticsExcluded(12 ..< 15)
        ])
        let state = chatInputStateText(draft.inputText, attributes: draft.attributes)
        let view = detachedEditor()
        let storage = try XCTUnwrap(view.textStorage)
        storage.setAttributedString(state)
        for revealed in [false, true, false] {
            let color: PlatformColor = revealed ? PlatformColor(0x0000ff) : .black
            let size: CGFloat = revealed ? 16 : 13
            refreshTextInputAttributes(textView: view, primaryTextColor: color, accentTextColor: PlatformColor(0x0000ff), baseFontSize: size, spoilersRevealed: revealed, availableEmojis: [])
            let expected = textAttributedStringForStateText(state, fontSize: size, textColor: color, accentTextColor: PlatformColor(0x0000ff), spoilersRevealed: revealed, availableEmojis: [])
            for index in 0 ..< state.length {
                var actualRun = storage.attributes(at: index, effectiveRange: nil)
                var expectedRun = expected.attributes(at: index, effectiveRange: nil)
                actualRun.removeValue(forKey: .paragraphStyle)
                expectedRun.removeValue(forKey: .paragraphStyle)
                XCTAssertEqual(actualRun as NSDictionary, expectedRun as NSDictionary, "UTF-16 offset \(index)")
            }
        }
    }

    func testEditableEmojiLayersStayAboveTextWithoutAnOverlayView() throws {
        final class Attachment: InputEmojiLayerAttachment {
            let attachmentLayer = SimpleLayer()
            let renderSize = CGSize(width: 22, height: 22)
            weak var host: PlatformHost? { didSet { hostUpdates.append(host != nil) } }
            var hostUpdates: [Bool] = []

            func hosted(in view: LoomView?) { host = view }

            func setRenderFrame(_ frame: CGRect) {}
        }
        let input = ChatInputTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        let window = NSWindow(contentRect: input.scrollView.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = input.scrollView
        defer { window.close() }

        let attachment = Attachment()
        input.emojiLayerProvider = { _, _, _ in attachment }
        input.updateLayout(size: input.scrollView.frame.size, textHeight: 32, transition: .immediate)
        let storage = try XCTUnwrap(input.textView.textStorage)
        let draft = ChatTextInputState(inputText: "😀", selectionRange: 0 ..< 0, attributes: [
            .animated(0 ..< 2, "😀", 42, nil, nil)
        ])
        storage.setAttributedString(chatInputStateText(draft.inputText, attributes: draft.attributes))
        input.updateTextElements()

        let mounted = input.loomEditor.view
        let document = try XCTUnwrap(mounted.superview)
        let viewport = try XCTUnwrap(attachment.attachmentLayer.superlayer)
        XCTAssertEqual(document.subviews, [mounted])
        XCTAssertTrue(attachment.host === document)
        XCTAssertTrue(attachment.host?.hostWindow === window)
        XCTAssertEqual(attachment.hostUpdates, [true])

        let below = NSView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        document.attachSlot(below, below: mounted)
        document.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        let mediaPlane = try XCTUnwrap(document.layer?.sublayers?.first { root in
            var layer: CALayer? = viewport
            while let current = layer {
                if current === root { return true }
                layer = current.superlayer
            }
            return false
        })
        XCTAssertGreaterThan(mediaPlane.zPosition, try XCTUnwrap(mounted.layer).zPosition)
        XCTAssertTrue(document.accessibilityChildren()?.contains { ($0 as? LoomView) === mounted } == true)
        XCTAssertIdentical(mounted.documentTextInput, input.loomEditor.editor)
        let emojiPoint = CGPoint(x: viewport.frame.minX + attachment.attachmentLayer.frame.midX,
                                 y: viewport.frame.minY + attachment.attachmentLayer.frame.midY)
        let point = document.convert(emojiPoint, to: input.scrollView.superview)
        XCTAssertTrue(input.scrollView.hitTest(point) === input.scrollView.contentView)

        storage.setAttributedString(NSAttributedString(string: ""))
        input.updateTextElements()
        XCTAssertEqual(attachment.hostUpdates, [true, false])
        XCTAssertNil(attachment.attachmentLayer.superlayer)
    }

    private final class TestEmojiOverlay: InputEmojiLayerAttachment {
        let attachmentLayer = SimpleLayer()
        let renderSize: CGSize
        var frameUpdates = 0
        init(size: CGSize) { renderSize = size }
        func hosted(in _: LoomView?) {}
        func setRenderFrame(_ _: CGRect) { frameUpdates += 1 }
    }

    func testEmojiOverlaySpansFormattingAndStaysHiddenForPartialSpoilers() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        input.emojiLayerProvider = { _, size, _ in TestEmojiOverlay(size: size) }
        let storage = try XCTUnwrap(input.textView.textStorage)
        let emoji = "👩‍💻"
        let length = emoji.utf16.count
        let draft = ChatTextInputState(inputText: emoji + emoji, selectionRange: 0 ..< 0, attributes: [
            .animated(0 ..< length, emoji, 42, nil, nil),
            .animated(length ..< length * 2, emoji, 42, nil, nil)
        ])
        storage.setAttributedString(chatInputStateText(draft.inputText, attributes: draft.attributes))
        input.updateTextElements()
        let original = input.emojiAttachments
        XCTAssertEqual(original.count, 2)
        let first = try XCTUnwrap(original.first as? TestEmojiOverlay)
        let updates = first.frameUpdates
        let frame = first.attachmentLayer.frame
        let part = NSRange(location: 2, length: length - 2)
        storage.addAttribute(TextInputAttributes.underline, value: true, range: part)
        input.updateTextElements()
        XCTAssertTrue(input.emojiAttachments.elementsEqual(original, by: { $0 === $1 }))
        XCTAssertEqual(first.attachmentLayer.frame, frame)
        XCTAssertEqual(first.frameUpdates, updates)
        storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: part)
        input.updateTextElements()
        XCTAssertEqual(input.emojiAttachments.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(input.emojiAttachments.first).attachmentLayer.frame.minX, frame.minX)
        storage.addAttribute(TextInputAttributes.spoiler, value: 0, range: part)
        input.updateTextElements()
        XCTAssertEqual(input.emojiAttachments.count, 2)
        XCTAssertEqual(try XCTUnwrap(input.emojiAttachments.first).attachmentLayer.frame, frame)
    }

    func testEmojiOverlaysFollowVisibleRunsAndReuseViewsAcrossLayout() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = input.textView
        let storage = try XCTUnwrap(view.textStorage)
        var created = 0
        input.emojiLayerProvider = { _, size, _ in
            created += 1
            return TestEmojiOverlay(size: size)
        }
        let draft = ChatTextInputState(inputText: "Hi 😀😀😀", selectionRange: 0 ..< 0, attributes: [
            .italic(0 ..< 2), .animated(3 ..< 5, "😀", 123, nil, nil),
            .animated(5 ..< 7, "😀", 123, nil, nil), .animated(7 ..< 9, "😀", 123, nil, nil)
        ])
        storage.setAttributedString(chatInputStateText(draft.inputText, attributes: draft.attributes))
        let hidden = NSRange(location: 7, length: 2)
        storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: hidden)
        let selection = NSRange(location: 3, length: 4)
        view.setSelectedRange(selection)
        input.updateTextElements()
        let original = input.emojiAttachments
        XCTAssertEqual(original.count, 2)
        let first = try XCTUnwrap(original.first)
        let last = try XCTUnwrap(original.last)
        XCTAssertLessThan(first.attachmentLayer.frame.minX, last.attachmentLayer.frame.minX)
        input.updateTextElements()
        XCTAssertEqual(view.selectedRange(), selection)
        XCTAssertEqual(created, 2)
        XCTAssertTrue(input.emojiAttachments.elementsEqual(original, by: { $0 === $1 }))

        storage.addAttribute(TextInputAttributes.spoiler, value: 0, range: hidden)
        input.updateTextElements()
        XCTAssertEqual(input.emojiAttachments.count, 3)
        XCTAssertTrue(input.emojiAttachments.prefix(2).elementsEqual(original, by: { $0 === $1 }))
        storage.removeAttribute(TextInputAttributes.customEmoji, range: NSRange(location: 0, length: storage.length))
        input.updateTextElements()
        XCTAssertTrue(input.emojiAttachments.isEmpty)
        XCTAssertNil(first.attachmentLayer.superlayer)
        XCTAssertNil(last.attachmentLayer.superlayer)
    }

    func testLinksNeverExposeSpoilersOrCustomEmojiFallbackText() throws {
        let url = "https://example.org"
        let view = detachedEditor()
        let storage = try XCTUnwrap(view.textStorage)
        let draft = ChatTextInputState(inputText: "hide😀link", selectionRange: 0 ..< 0, attributes: [
            .url(0 ..< 10, url), .spoiler(0 ..< 4), .animated(4 ..< 6, "😀", 123, nil, nil),
            .bold(1 ..< 3), .italic(2 ..< 4)
        ])
        let state = chatInputStateText(draft.inputText, attributes: draft.attributes)
        storage.setAttributedString(state)
        for revealed in [false, true, false] {
            let styled = textAttributedStringForStateText(state, fontSize: 13, textColor: .black, accentTextColor: PlatformColor(0x0000ff), spoilersRevealed: revealed, availableEmojis: [])
            refreshTextInputAttributes(textView: view, primaryTextColor: .black, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 13, spoilersRevealed: revealed, availableEmojis: [])
            for text in [styled, storage] {
                let colors = (0 ..< text.length).map { text.attribute(.foregroundColor, at: $0, effectiveRange: nil) as? NSColor }
                XCTAssertEqual(Array(colors[0 ..< 4]), Array(repeating: revealed ? PlatformColor(0x0000ff).nsColor : PlatformColor.clear.nsColor, count: 4))
                XCTAssertEqual(Array(colors[4 ..< 6]), Array(repeating: PlatformColor.clear.nsColor, count: 2))
                XCTAssertEqual(Array(colors[6 ..< 10]), Array(repeating: PlatformColor(0x0000ff).nsColor, count: 4))
            }
        }
    }

    private func emitters(in view: MacTextEditor) -> [CAEmitterLayer] {
        func dust(in layer: CALayer) -> [CAEmitterLayer] {
            if let emitter = layer as? CAEmitterLayer, emitter.emitterCells?.first?.name == "dustCell" {
                return [emitter]
            }
            return (layer.sublayers ?? []).flatMap(dust)
        }
        return view.view.subviews.compactMap { ($0 as? LoomView)?.layer }.flatMap(dust)
    }

    private func spoilerRects(in view: MacTextEditor) throws -> [CGRect] {
        let emitter = try XCTUnwrap(emitters(in: view).first)
        return try XCTUnwrap(emitter.value(forKey: "emitterRects") as? [CGRect])
    }

    func testRepeatedSpoilerLayoutTracksWrappingEditsAndReveal() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 160))
        let view = input.loomEditor
        let storage = try XCTUnwrap(view.textStorage)
        let text = "prefix hidden 👩🏽‍🚀 אבגדה text that wraps at a narrow width and another secret"
        let first = (text as NSString).range(of: "hidden 👩🏽‍🚀 אבגדה")
        let last = (text as NSString).range(of: "secret")
        storage.setAttributedString(NSAttributedString(string: text, attributes: [.font: LoomFont.systemFont(ofSize: 13)]))
        storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: first)
        storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: last)
        view.setSelectedRange(NSMakeRange(1, 2))

        func check(width: CGFloat, line: UInt = #line) throws {
            let size = NSSize(width: width, height: 160)
            let reference = ChatInputTextView(frame: CGRect(origin: .zero, size: size))
            reference.textView.textStorage.setAttributedString(storage)
            reference.updateTextLayout(size: size)
            let expected = try spoilerRects(in: reference.loomEditor)
            let selection = view.selectedRange()
            input.updateTextLayout(size: size)
            let layer = try XCTUnwrap(emitters(in: view).first)
            for _ in 0 ..< 3 {
                input.updateTextElements()
                XCTAssertEqual(try spoilerRects(in: view), expected, line: line)
                XCTAssertTrue(emitters(in: view).first === layer, line: line)
                XCTAssertEqual(view.selectedRange(), selection, line: line)
            }
        }

        try check(width: 290)
        try check(width: 115)
        storage.addAttribute(.font, value: LoomFont.systemFont(ofSize: 22), range: NSMakeRange(0, 6))
        try check(width: 115)
        storage.addAttribute(TextInputAttributes.spoiler, value: 0, range: first)
        try check(width: 115)
        storage.replaceCharacters(in: NSMakeRange(0, 6), with: "longer prefix")
        try check(width: 115)
        try check(width: 290)
        storage.removeAttribute(TextInputAttributes.spoiler, range: NSMakeRange(0, storage.length))
        input.updateTextElements()
        XCTAssertTrue(emitters(in: view).isEmpty)
    }

    func testDisjointSpoilersShareDustWithoutCoveringTheGap() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = input.loomEditor
        let storage = try XCTUnwrap(view.textStorage)
        let text = "hide visible 👩🏽‍🚀 secret"
        storage.setAttributedString(NSAttributedString(string: text, attributes: [.font: LoomFont.systemFont(ofSize: 13)]))
        let first = (text as NSString).range(of: "hide")
        let last = (text as NSString).range(of: "👩🏽‍🚀 secret")
        var expected = [CGRect]()
        var rate: Float = 0
        for range in [first, last] {
            storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: range)
            input.updateTextElements()
            expected += try spoilerRects(in: view)
            rate += try XCTUnwrap(emitters(in: view).first?.emitterCells?.first?.birthRate)
            storage.removeAttribute(TextInputAttributes.spoiler, range: range)
        }
        for range in [first, last] {
            storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: range)
        }
        input.updateTextElements()
        let layer = try XCTUnwrap(emitters(in: view).first)
        XCTAssertEqual(emitters(in: view).count, 1)
        XCTAssertEqual(try spoilerRects(in: view), expected)
        XCTAssertEqual(try XCTUnwrap(layer.emitterCells?.first?.birthRate), rate, accuracy: 0.01)
        storage.removeAttribute(TextInputAttributes.spoiler, range: last)
        input.updateTextElements()
        XCTAssertTrue(emitters(in: view).first === layer)
        XCTAssertEqual(try spoilerRects(in: view), Array(expected.prefix(1)))
    }

    func testLargeSpoilersKeepTheirParticleBudget() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = input.loomEditor
        let storage = try XCTUnwrap(view.textStorage)
        let block = String(repeating: "a line of hidden text\n", count: 100)
        let text = block + "visible\n" + block
        storage.setAttributedString(NSAttributedString(string: text, attributes: [.font: LoomFont.systemFont(ofSize: 13)]))
        for offset in [0, storage.length - block.utf16.count] {
            storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: NSMakeRange(offset, block.utf16.count))
        }
        input.updateTextElements()
        let rates = emitters(in: view).compactMap { $0.emitterCells?.first?.birthRate }
        XCTAssertGreaterThan(rates.reduce(0, +), 100_000)
        storage.deleteCharacters(in: NSMakeRange(0, block.utf16.count))
        input.updateTextElements()
        XCTAssertEqual(emitters(in: view).count, 1)
    }

    func testHiddenSpoilerKeepsItsEmitterAndTracksTextSizeAndColor() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = input.loomEditor
        let storage = try XCTUnwrap(view.textStorage)
        let range = NSRange(location: 0, length: 4)
        storage.setAttributedString(NSAttributedString(string: "hide more", attributes: [.font: LoomFont.systemFont(ofSize: 13)]))
        storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: range)
        input.updateTextElements()
        let layer = try XCTUnwrap(emitters(in: view).first)
        let rate = try XCTUnwrap(layer.emitterCells?.first?.birthRate)
        XCTAssertGreaterThan(rate, 0)
        input.updateTextElements()
        XCTAssertTrue(emitters(in: view).first === layer)
        XCTAssertEqual(layer.emitterCells?.first?.birthRate, rate)
        storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: NSRange(location: 0, length: storage.length))
        input.updateTextElements()
        XCTAssertGreaterThan(try XCTUnwrap(layer.emitterCells?.first?.birthRate), rate)
        let theme = input.theme
        input.theme = .init(quote: theme.quote, indicatorColor: theme.indicatorColor, backgroundColor: theme.backgroundColor, selectingColor: theme.selectingColor, textColor: PlatformColor(0xff0000), accentColor: theme.accentColor, grayTextColor: theme.grayTextColor, fontSize: theme.fontSize)
        XCTAssertEqual(layer.emitterCells?.first?.color, PlatformColor(0xff0000).cgColor)
        view.view.setFrameSize(NSSize(width: 330, height: 120))
        input.updateTextElements()
        XCTAssertEqual(layer.frame.size, view.view.bounds.size)
        storage.removeAttribute(TextInputAttributes.spoiler, range: NSRange(location: 0, length: storage.length))
        input.updateTextElements()
        XCTAssertTrue(emitters(in: view).isEmpty)
    }

    func testTypingRepositionsTheSameMaskBeforeReturningAndDeletingClearsIt() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = input.loomEditor
        let storage = try XCTUnwrap(view.textStorage)
        storage.setAttributedString(NSAttributedString(string: "a hide", attributes: [.font: LoomFont.systemFont(ofSize: 13)]))
        storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: NSRange(location: 2, length: 4))
        view.setSelectedRange(NSRange(location: 1, length: 0))
        input.updateTextContainerInset()
        let layer = try XCTUnwrap(emitters(in: view).first)
        let before = try XCTUnwrap(spoilerRects(in: view).first)

        view.insertText("bc", replacementRange: view.selectedRange())

        XCTAssertEqual(view.string, "abc hide")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 3, length: 0))
        XCTAssertTrue(emitters(in: view).first === layer)
        let after = try XCTUnwrap(spoilerRects(in: view).first)
        XCTAssertGreaterThan(after.minX, before.minX)
        XCTAssertEqual(after.width, before.width, accuracy: 0.01)
        view.insertText("", replacementRange: NSRange(location: 4, length: 4))
        XCTAssertEqual(view.string, "abc ")
        XCTAssertTrue(emitters(in: view).isEmpty)
    }

    func testInsertionUpdatesSpoilerGeometryWithoutAnEditDelegate() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = input.loomEditor
        view.editor.onTextChange = nil
        let storage = try XCTUnwrap(view.textStorage)
        storage.setAttributedString(NSAttributedString(string: "a hide", attributes: [.font: LoomFont.systemFont(ofSize: 13)]))
        storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: NSRange(location: 2, length: 4))
        view.setSelectedRange(NSRange(location: 1, length: 0))
        input.updateTextContainerInset()
        let layer = try XCTUnwrap(emitters(in: view).first)
        let before = try XCTUnwrap(spoilerRects(in: view).first)

        view.insertText("bc", replacementRange: view.selectedRange())

        XCTAssertEqual(view.string, "abc hide")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 3, length: 0))
        XCTAssertTrue(emitters(in: view).first === layer)
        XCTAssertGreaterThan(try XCTUnwrap(spoilerRects(in: view).first).minX, before.minX)
    }

    func testRightToLeftSpoilerCoversTheTextInsteadOfExtendingPastIt() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = input.loomEditor
        let manager = try XCTUnwrap(view.layoutManager)
        let storage = try XCTUnwrap(view.textStorage)
        storage.setAttributedString(NSAttributedString(string: "אבגדה", attributes: [.font: LoomFont.systemFont(ofSize: 13), TextInputAttributes.spoiler: 1]))
        manager.ensureLayout(for: try XCTUnwrap(view.textContainer))
        input.updateTextElements()

        let padding = try XCTUnwrap(view.textContainer).lineFragmentPadding
        let line = manager.lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: nil).insetBy(dx: padding, dy: 0)
        let rects = try spoilerRects(in: view)
        XCTAssertEqual(rects.count, 1)
        let rect = try XCTUnwrap(rects.first)
        XCTAssertEqual(rect.minX, line.minX + view.textContainerOrigin.x, accuracy: 0.5)
        XCTAssertEqual(rect.maxX, line.maxX + view.textContainerOrigin.x, accuracy: 0.5)
    }

    func testWrappedSpoilerUsesVisualRangesOnceAcrossScriptsAndCombinedEmoji() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = input.loomEditor
        let manager = try XCTUnwrap(view.layoutManager)
        let container = try XCTUnwrap(view.textContainer)
        let storage = try XCTUnwrap(view.textStorage)
        let line = "office 👩🏽‍🚀 مرحبا e\u{301} 🇦🇪 "
        storage.setAttributedString(NSAttributedString(string: String(repeating: line, count: 8), attributes: [.font: LoomFont.systemFont(ofSize: 13)]))
        for range in [NSRange(location: 7, length: "👩🏽‍🚀".utf16.count), NSRange(location: 0, length: storage.length)] {
            storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: range)
            manager.ensureLayout(for: container)
            input.updateTextElements()
            let rects = try spoilerRects(in: view)
            let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var lines: [CGRect] = []
            manager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, lineGlyphs, _ in
                if NSIntersectionRange(glyphs, lineGlyphs).length > 0 {
                    lines.append(used.offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y))
                }
            }
            XCTAssertFalse(lines.isEmpty)
            XCTAssertGreaterThanOrEqual(rects.count, lines.count)
            for line in lines {
                XCTAssertTrue(rects.contains { $0.midY >= line.minY && $0.midY <= line.maxY })
            }
            for rect in rects {
                let line = try XCTUnwrap(lines.first { rect.midY >= $0.minY && rect.midY <= $0.maxY })
                XCTAssertLessThanOrEqual(rect.height, line.height)
                XCTAssertLessThanOrEqual(rect.maxX, line.maxX + 0.5)
                XCTAssertGreaterThanOrEqual(rect.minX, line.minX - 0.5)
            }
        }
    }

    private func makeTestImage(width: Int, height: Int) throws -> NSImage {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ))
        context.setFillColor(PlatformColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = try XCTUnwrap(context.makeImage())
        return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
    }

    func testShorteningCollapsibleQuoteRestoresQuoteIconAndSkipsRedundantRedraws() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 140))
        let quoteIcon = try makeTestImage(width: 12, height: 12)
        let expandIcon = try makeTestImage(width: 16, height: 16)
        let collapseIcon = try makeTestImage(width: 20, height: 20)
        let baseTheme = input.theme
        input.theme = .init(
            quote: .init(
                foreground: baseTheme.quote.foreground,
                icon: PlatformImage(quoteIcon),
                collapse: PlatformImage(collapseIcon),
                expand: PlatformImage(expandIcon)
            ),
            indicatorColor: baseTheme.indicatorColor,
            backgroundColor: baseTheme.backgroundColor,
            selectingColor: baseTheme.selectingColor,
            textColor: baseTheme.textColor,
            accentColor: baseTheme.accentColor,
            grayTextColor: baseTheme.grayTextColor,
            fontSize: baseTheme.fontSize
        )

        let view = input.loomEditor
        let storage = try XCTUnwrap(view.textStorage)
        let quote = TextInputTextQuoteAttribute(collapsed: false)
        let fiveLines = "line 1\nline 2\nline 3\nline 4\nline 5"
        storage.setAttributedString(NSAttributedString(string: fiveLines, attributes: [
            .font: LoomFont.systemFont(ofSize: 13),
            TextInputAttributes.quote: quote
        ]))
        input.updateTextContainerInset()

        let container = try XCTUnwrap(view.view.superview)
        let quoteView = try XCTUnwrap(container.subviews.compactMap { $0 as? LoomView }.first { $0.element(id: "quote-0") != nil })
        let target = try XCTUnwrap(view.view.subviews.compactMap { $0 as? LoomView }.first { $0.element(id: "quote-disclosure-0") != nil })
        let original = try XCTUnwrap(quoteView.runtime.value(of: "quotes"))
        guard case let .record(expanded)? = original.asList?.first else { return XCTFail("Expected quote presentation") }
        XCTAssertEqual(expanded["icon"]?.asString, "expand")
        XCTAssertEqual(expanded["iconWidth"]?.asDouble, Double(expandIcon.size.width))
        let disclosure = try XCTUnwrap(target.element(id: "quote-disclosure-0"))
        input.updateTextElements()
        XCTAssertEqual(quoteView.runtime.value(of: "quotes"), original)
        XCTAssertIdentical(target.element(id: "quote-disclosure-0"), disclosure)

        let collapsedQuote = TextInputTextQuoteAttribute(collapsed: true)
        storage.addAttribute(TextInputAttributes.quote, value: collapsedQuote, range: NSRange(location: 0, length: storage.length))
        input.updateTextElements()
        guard case let .record(collapsed)? = quoteView.runtime.value(of: "quotes")?.asList?.first else { return XCTFail("Expected collapsed quote") }
        XCTAssertEqual(collapsed["icon"]?.asString, "collapse")
        XCTAssertEqual(collapsed["iconWidth"]?.asDouble, Double(collapseIcon.size.width))
        XCTAssertNotNil(target.element(id: "quote-disclosure-0"))

        storage.setAttributedString(NSAttributedString(string: "short", attributes: [
            .font: LoomFont.systemFont(ofSize: 13),
            TextInputAttributes.quote: quote
        ]))
        input.updateTextContainerInset()
        guard case let .record(short)? = quoteView.runtime.value(of: "quotes")?.asList?.first else { return XCTFail("Expected short quote") }
        XCTAssertEqual(short["icon"]?.asString, "quote")
        XCTAssertEqual(short["iconWidth"]?.asDouble, Double(quoteIcon.size.width))
        XCTAssertNil(target.superview)
    }

    func testTypingMovesQuoteAndEmojiBeforeReturningAndRespectsHorizontalInset() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 140))
        var createdEmojiViews = 0
        input.emojiLayerProvider = { _, size, _ in
            createdEmojiViews += 1
            return TestEmojiOverlay(size: size)
        }
        let view = input.loomEditor
        input.defaultTextContainerInset = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 0)
        let storage = try XCTUnwrap(view.textStorage)
        let emoji = TextInputTextCustomEmojiAttribute(fileId: 42, file: nil, emoji: "😀")
        let quote = TextInputTextQuoteAttribute(collapsed: false)
        let text = NSMutableAttributedString(string: "a\n😀\nquoted line", attributes: [.font: LoomFont.systemFont(ofSize: 13)])
        let emojiRange = (text.string as NSString).range(of: "😀")
        text.addAttribute(TextInputAttributes.customEmoji, value: emoji, range: emojiRange)
        let quoteRange = (text.string as NSString).range(of: "quoted line")
        text.addAttribute(TextInputAttributes.quote, value: quote, range: quoteRange)
        storage.setAttributedString(text)
        view.setSelectedRange(NSRange(location: 1, length: 0))
        input.updateTextContainerInset()

        let container = try XCTUnwrap(view.view.superview)
        let quoteView = try XCTUnwrap(container.subviews.compactMap { $0 as? LoomView }.first { $0.element(id: "quote-0") != nil })
        func quoteY() throws -> CGFloat {
            let quote = try XCTUnwrap(quoteView.element(id: "quote-0"))
            return quoteView.convert(quoteView.rect(of: quote).origin, to: container).y
        }
        let emojiAttachment = try XCTUnwrap(input.emojiAttachments.first)
        let initialEmojiX = emojiAttachment.attachmentLayer.frame.minX
        let initialEmojiY = emojiAttachment.attachmentLayer.frame.minY
        let initialQuoteY = try quoteY()
        XCTAssertGreaterThanOrEqual(initialEmojiX, 10)

        view.insertText("\n", replacementRange: view.selectedRange())
        let emojiYAfterInsert = emojiAttachment.attachmentLayer.frame.minY
        let quoteYAfterInsert = try quoteY()
        XCTAssertGreaterThan(emojiYAfterInsert, initialEmojiY)
        XCTAssertGreaterThan(quoteYAfterInsert, initialQuoteY)
        input.updateTextElements()
        XCTAssertEqual(emojiAttachment.attachmentLayer.frame.minY, emojiYAfterInsert, accuracy: 0.5)
        XCTAssertEqual(try quoteY(), quoteYAfterInsert, accuracy: 0.5)

        if let manager = view.layoutManager, let textContainer = view.textContainer {
            view.textLayout.layoutManager(manager, didCompleteLayoutFor: textContainer, atEnd: false)
        }
        XCTAssertEqual(createdEmojiViews, 1)
        XCTAssertTrue(input.emojiAttachments.first === emojiAttachment)
    }

    func testAutoSubstitutionSettersUpdateTheirOwnTextCheckingFlagsAndAttributedTextClampsSelection() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80)), view = input.loomEditor.editor
        let saved = (view.isAutomaticSpellingCorrectionEnabled, view.isAutomaticQuoteSubstitutionEnabled, view.isAutomaticLinkDetectionEnabled, view.isAutomaticDataDetectionEnabled, view.isAutomaticDashSubstitutionEnabled)
        defer { (view.isAutomaticSpellingCorrectionEnabled, view.isAutomaticQuoteSubstitutionEnabled, view.isAutomaticLinkDetectionEnabled, view.isAutomaticDataDetectionEnabled, view.isAutomaticDashSubstitutionEnabled) = saved }
        view.isAutomaticSpellingCorrectionEnabled = true; view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticLinkDetectionEnabled = true; view.isAutomaticDataDetectionEnabled = false; view.isAutomaticDashSubstitutionEnabled = true
        let restored = ChatInputTextView(frame: input.scrollView.frame).loomEditor.editor
        XCTAssertTrue(restored.isAutomaticSpellingCorrectionEnabled && restored.isAutomaticLinkDetectionEnabled && restored.isAutomaticDashSubstitutionEnabled)
        XCTAssertFalse(restored.isAutomaticQuoteSubstitutionEnabled || restored.isAutomaticDataDetectionEnabled)
        input.attributedText = NSAttributedString(string: "abcdefghij"); input.textView.setSelectedRange(NSRange(location: 5, length: 3))
        input.attributedText = NSAttributedString(string: "xy"); XCTAssertEqual(input.textView.selectedRange(), NSRange(location: 2, length: 0))
    }

    func testEmptyAndRefreshedTypingFontStaysRegularAcrossScaleThemeAndFormattedPaste() {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        XCTAssertTrue(input.loomEditor.editor.usesCalibratedTextDrawing)
        input.textView.typingAttributes = [.font: LoomFont.bold(13), TextInputAttributes.bold: true]
        refreshTextInputAttributes(textView: input.textView, primaryTextColor: .white, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 13, spoilersRevealed: false, availableEmojis: [])
        XCTAssertEqual(input.textView.font, LoomFont.normal(13))
        XCTAssertNil(input.textView.typingAttributes[TextInputAttributes.bold])
        let base = input.theme
        input.theme = .init(quote: base.quote, indicatorColor: base.indicatorColor, backgroundColor: base.backgroundColor, selectingColor: base.selectingColor, textColor: .white, accentColor: base.accentColor, grayTextColor: base.grayTextColor, fontSize: 16)
        XCTAssertEqual(input.textView.font, LoomFont.normal(16))
        input.textView.textStorage.setAttributedString(NSAttributedString(string: "qwefqwef", attributes: [.font: LoomFont.bold(16)]))
        input.textView.typingAttributes = [.font: LoomFont.bold(16), TextInputAttributes.bold: true]
        input.textView.setSelectedRange(NSRange(location: 8, length: 0))
        refreshTextInputAttributes(textView: input.textView, primaryTextColor: .white, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 16, spoilersRevealed: false, availableEmojis: [])
        XCTAssertEqual(input.textView.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont, LoomFont.normal(16))
        XCTAssertEqual(input.textView.typingAttributes[.font] as? NSFont, LoomFont.normal(16))
        XCTAssertNil(input.textView.typingAttributes[TextInputAttributes.bold])
    }
}
