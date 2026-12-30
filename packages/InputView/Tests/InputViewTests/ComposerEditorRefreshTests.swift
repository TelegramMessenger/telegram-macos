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

class ComposerEditorRefreshTests: ComposerEditorTestCase {
    private func refresh(_ view: PlatformTextEditor) {
        refreshTextInputAttributes(textView: view, primaryTextColor: .black, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 13, spoilersRevealed: false)
    }

    func testUnchangedComposerLayoutLeavesTheBackgroundLayerAlone() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = input.textView
        view.insertText("abc", replacementRange: view.selectedRange())
        view.setSelectedRange(NSMakeRange(1, 1))
        input.updateTextContainerInset()
        #if os(macOS)
        let layer = try XCTUnwrap(input.loomEditor.view.layer)
        var writes = 0
        let observation = layer.observe(\.backgroundColor) { _, _ in writes += 1 }
        defer { observation.invalidate() }
        #endif
        for _ in 0 ..< 3 {
            input.updateTextElements()
        }
        #if os(macOS)
        XCTAssertEqual(writes, 0)
        #endif

        let theme = input.theme
        let color: PlatformColor = theme.backgroundColor == PlatformColor(0xff0000) ? PlatformColor(0x0000ff) : PlatformColor(0xff0000)
        input.theme = .init(quote: theme.quote, indicatorColor: PlatformColor(0x00ff00), backgroundColor: color, selectingColor: PlatformColor(0xffff00), textColor: theme.textColor, accentColor: theme.accentColor, grayTextColor: theme.grayTextColor, fontSize: theme.fontSize)
        #if os(macOS)
        XCTAssertGreaterThan(writes, 0)
        #endif
        XCTAssertEqual(view.backgroundColor, color.withAlphaComponent(0.01))
        XCTAssertEqual(view.caretColor, PlatformColor(0x00ff00))
        XCTAssertEqual(view.selectionColor, PlatformColor(0xffff00))
        #if os(macOS)
        let afterChange = writes
        input.updateTextElements()
        XCTAssertEqual(writes, afterChange)
        #endif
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
        let style = RunParagraph.make(rightToLeft: true)
        text.addAttribute(.paragraphStyle, value: style, range: range)
        text.addAttribute(.foregroundColor, value: PlatformColor(0xff0000).ink, range: NSRange(location: 0, length: 2))
        let view = detachedEditor()
        view.textStorage.setAttributedString(text)
        let selection = NSRange(location: 2, length: 3)
        view.setSelectedRange(selection)

        refresh(view)

        let result = view.attributedString()
        XCTAssertEqual(result.string, text.string)
        XCTAssertEqual(view.selectedRange(), selection)
        for index in [0, text.length - 1] {
            XCTAssertEqual(PlatformColor.attribute(result.attribute(.foregroundColor, at: index, effectiveRange: nil)), PlatformColor.black)
            XCTAssertEqual(LoomFont.attribute(result.attribute(.font, at: index, effectiveRange: nil))?.pointSize, 13)
            XCTAssertTrue(RunParagraph.isRightToLeft(result.attribute(.paragraphStyle, at: index, effectiveRange: nil)))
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
        let paragraph = RunParagraph.make(rightToLeft: true, lineSpacing: 3)
        storage.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 4, length: 3))
        storage.addAttribute(.kern, value: 2, range: NSRange(location: 7, length: 4))
        let selection = NSRange(location: 4, length: 2)
        view.setSelectedRange(selection)
        refresh(view)
        let before = NSAttributedString(attributedString: storage)
        let recorder = EditRecorder(view)
        refresh(view)
        XCTAssertTrue(recorder.ranges.isEmpty)

        let last = NSRange(location: storage.length - 1, length: 1)
        storage.addAttributes([.foregroundColor: PlatformColor(0xff0000).ink, .underlineStyle: 1], range: last)
        recorder.ranges.removeAll()
        refresh(view)
        XCTAssertEqual(recorder.ranges, [last])
        XCTAssertEqual(view.selectedRange(), selection)
        XCTAssertEqual(storage, before)
        let kept = storage.attribute(.paragraphStyle, at: 4, effectiveRange: nil)
        XCTAssertTrue(RunParagraph.isRightToLeft(kept))
        XCTAssertEqual(RunParagraph.lineSpacing(kept), 3)
        XCTAssertEqual(storage.attribute(.kern, at: 8, effectiveRange: nil) as? NSNumber, 2)
    }

    func testRefreshKeepsTextKitFallbackFontsWithoutEditingTheEntireDraft() throws {
        let (_, view, storage) = try composer()
        let text = "abc אבג 😃 中文测试 हिन्दी e\u{301} العربية xyz 😃 אבג abc"
        storage.setAttributedString(NSAttributedString(string: text, attributes: [.font: LoomFont.normal(13)]))
        let selection = (text as NSString).range(of: "😃")
        view.setSelectedRange(selection)
        refresh(view)
        let reference = NSAttributedString(attributedString: storage)
        let recorder = EditRecorder(view)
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
        storage.addAttributes([.backgroundColor: PlatformColor(0xff0000).ink, .underlineStyle: 2, .strikethroughStyle: 2, original: "paste"], range: NSMakeRange(0, storage.length))
        storage.addAttribute(chatInputAnalyticsExcludedAttribute, value: false, range: NSMakeRange(3, 1))
        view.setSelectedRange(NSRange(draft.selectionRange))

        refresh(view)

        XCTAssertEqual(view.selectedRange(), NSRange(draft.selectionRange))
        for index in 0 ..< storage.length {
            let run = storage.attributes(at: index, effectiveRange: nil)
            XCTAssertNil(run[.backgroundColor])
            XCTAssertEqual(run[.strikethroughStyle] as? Int, index < 3 ? 1 : nil)
            XCTAssertEqual(run[.underlineStyle] as? Int, (1 ..< 4).contains(index) ? 1 : nil)
            XCTAssertEqual(PlatformColor.attribute(run[.foregroundColor]), (1 ..< 3).contains(index) ? PlatformColor.clear : .black)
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
        XCTAssertEqual(PlatformColor.attribute(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil)), PlatformColor.black)
    }

    func testTypingColorFollowsSpecialAttributesAnywhereInTheDraft() throws {
        let editor = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = editor.textView
        editor.textView.allowsHistoryChanges = { false }
        let storage = try XCTUnwrap(view.textStorage)
        let text = String(repeating: "😀 link text ", count: 40) + "😀"
        let end = text.utf16.count
        let cursor = NSMakeRange(end, 0)
        let plain = ChatTextInputState(inputText: text, selectionRange: end ..< end, attributes: [
            .bold(0 ..< 2), .url(3 ..< 7, "https://example.org"), .italic(8 ..< 12)
        ])
        storage.setAttributedString(chatInputStateText(plain.inputText, attributes: plain.attributes))
        view.setSelectedRange(cursor)
        view.typingAttributes = [.foregroundColor: PlatformColor(0x800080).ink]
        func check(_ expected: PlatformColor) {
            XCTAssertTrue(view.shouldChangeText(in: cursor, replacementString: "x"))
            XCTAssertEqual(PlatformColor.attribute(view.typingAttributes[.foregroundColor]), expected)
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
            refreshTextInputAttributes(textView: view, primaryTextColor: .black, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 13, spoilersRevealed: revealed)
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
            XCTAssertEqual(PlatformColor.attribute(result.attribute(.foregroundColor, at: 11, effectiveRange: nil)), revealed ? .black : .clear)
            XCTAssertEqual(PlatformColor.attribute(result.attribute(.foregroundColor, at: 6, effectiveRange: nil)), PlatformColor(0x0000ff))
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
                refreshTextInputAttributes(textView: target, primaryTextColor: color, accentTextColor: accent, baseFontSize: size, spoilersRevealed: reveal)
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
        storage.addAttribute(.foregroundColor, value: PlatformColor(0xff8000).ink, range: NSMakeRange(2, 1))
        storage.addAttribute(TextInputAttributes.underline, value: true, range: NSMakeRange(storage.length - 2, 2))
        storage.append(NSAttributedString(string: " pasted", attributes: [.backgroundColor: PlatformColor(0xffff00).ink]))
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
        let foreign = detachedEditor(owner.textView.surface.frame.size)
        XCTAssertIdentical(ChatInputTextView.owner(of: owner.textView), owner)
        XCTAssertNil(ChatInputTextView.owner(of: foreign))

        let storage = try XCTUnwrap(foreign.textStorage)
        let text = "prefix tail"
        storage.setAttributedString(NSAttributedString(string: text, attributes: [.foregroundColor: PlatformColor(0xff0000).ink]))
        refresh(foreign)
        let first = NSRange(location: 0, length: 1)
        storage.addAttribute(.foregroundColor, value: PlatformColor(0xff8000).ink, range: first)
        refresh(foreign)

        XCTAssertEqual(PlatformColor.attribute(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil)), PlatformColor.black)
        XCTAssertEqual(PlatformColor.attribute(storage.attribute(.foregroundColor, at: storage.length - 1, effectiveRange: nil)), .black)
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
            refreshTextInputAttributes(textView: view, primaryTextColor: color, accentTextColor: PlatformColor(0x0000ff), baseFontSize: size, spoilersRevealed: revealed)
            let expected = textAttributedStringForStateText(state, fontSize: size, textColor: color, accentTextColor: PlatformColor(0x0000ff), spoilersRevealed: revealed)
            for index in 0 ..< state.length {
                var actualRun = storage.attributes(at: index, effectiveRange: nil)
                var expectedRun = expected.attributes(at: index, effectiveRange: nil)
                actualRun.removeValue(forKey: .paragraphStyle)
                expectedRun.removeValue(forKey: .paragraphStyle)
                XCTAssertEqual(actualRun as NSDictionary, expectedRun as NSDictionary, "UTF-16 offset \(index)")
            }
        }
    }

    #if os(macOS)
    func testEditableEmojiFramesUseTheSharedPlaneAboveText() throws {
        let input = ChatInputTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        let window = NSWindow(contentRect: input.scrollView.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = input.scrollView
        defer { window.close() }

        input.emojiFrameProvider = { _, _, _ in InputEmojiFrame(key: "k42", mode: "loop", tint: "#000000ff") }
        input.updateLayout(size: input.scrollView.frame.size, textHeight: 32)
        let storage = try XCTUnwrap(input.textView.textStorage)
        let draft = ChatTextInputState(inputText: "😀", selectionRange: 0 ..< 0, attributes: [
            .animated(0 ..< 2, "😀", 42, nil, nil)
        ])
        storage.setAttributedString(chatInputStateText(draft.inputText, attributes: draft.attributes))
        input.updateTextElements()
        let mounted = input.loomEditor.view
        let document = try XCTUnwrap(mounted.superview as? LoomView)
        XCTAssertTrue(document.subviews.first === mounted)
        XCTAssertEqual(document.subviews.dropFirst().map { NSStringFromClass(type(of: $0)) }, ["LoomCoreAnimationCA.LoomRaisedView"])
        XCTAssertEqual(input.emojiFrames.count, 1)
        let frame = try XCTUnwrap(input.emojiFrames.first)
        XCTAssertEqual(frame.key, "k42")
        XCTAssertEqual(frame.mode, "loop")
        let element = try XCTUnwrap(document.element(id: "42:0"))
        XCTAssertEqual(element.style.image, "frames:k42:loop")

        let below = NSView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        document.attachSlot(below, below: mounted)
        document.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        XCTAssertGreaterThan(document.contentLayer.zPosition, try XCTUnwrap(mounted.layer).zPosition)
        XCTAssertTrue(document.accessibilityChildren()?.contains { ($0 as? LoomView) === mounted } == true)
        XCTAssertIdentical(mounted.documentTextInput, input.loomEditor.editor)
        let rect = document.rect(of: element)
        let point = document.convert(CGPoint(x: rect.midX, y: rect.midY), to: input.scrollView.superview)
        XCTAssertIdentical(input.scrollView.hitTest(point), mounted)

        storage.setAttributedString(NSAttributedString(string: ""))
        input.updateTextElements()
        XCTAssertTrue(input.emojiFrames.isEmpty)
        XCTAssertNil(document.element(id: "42:0"))
    }
    #endif

    func testEmojiOverlaySpansFormattingAndStaysHiddenForPartialSpoilers() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        var created = 0
        input.emojiFrameProvider = { attribute, _, _ in
            created += 1
            return InputEmojiFrame(key: "k\(attribute.fileId)-\(created)", mode: "loop")
        }
        let storage = try XCTUnwrap(input.textView.textStorage)
        let emoji = "👩‍💻"
        let length = emoji.utf16.count
        let draft = ChatTextInputState(inputText: emoji + emoji, selectionRange: 0 ..< 0, attributes: [
            .animated(0 ..< length, emoji, 42, nil, nil),
            .animated(length ..< length * 2, emoji, 42, nil, nil)
        ])
        storage.setAttributedString(chatInputStateText(draft.inputText, attributes: draft.attributes))
        input.updateTextElements()
        let original = input.emojiFrames
        XCTAssertEqual(original.count, 2)
        let first = try XCTUnwrap(original.first)
        let createdBefore = created
        let part = NSRange(location: 2, length: length - 2)
        storage.addAttribute(TextInputAttributes.underline, value: true, range: part)
        input.updateTextElements()
        XCTAssertEqual(input.emojiFrames.map(\.key), original.map(\.key))
        XCTAssertEqual(input.emojiFrames.first?.frame, first.frame)
        XCTAssertEqual(created, createdBefore)
        storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: part)
        input.updateTextElements()
        XCTAssertEqual(input.emojiFrames.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(input.emojiFrames.first).frame.minX, first.frame.minX)
        storage.addAttribute(TextInputAttributes.spoiler, value: 0, range: part)
        input.updateTextElements()
        XCTAssertEqual(input.emojiFrames.count, 2)
        XCTAssertEqual(try XCTUnwrap(input.emojiFrames.first).frame, first.frame)
    }

    func testEmojiOverlaysFollowVisibleRunsAndReuseViewsAcrossLayout() throws {
        let (input, view, storage) = try composer()
        var created = 0
        var mode = "loop"
        input.emojiFrameProvider = { _, _, _ in
            created += 1
            return InputEmojiFrame(key: "k\(created)", mode: mode)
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
        let original = input.emojiFrames
        XCTAssertEqual(original.count, 2)
        let first = try XCTUnwrap(original.first)
        let last = try XCTUnwrap(original.last)
        XCTAssertLessThan(first.frame.minX, last.frame.minX)
        input.containerView.dispatch("reset")
        input.updateTextElements()
        XCTAssertEqual(input.containerView.value(of: "counts"), .record([:]))
        XCTAssertEqual(view.selectedRange(), selection)
        XCTAssertEqual(created, 2)
        XCTAssertEqual(input.emojiFrames.map(\.key), original.map(\.key))

        storage.addAttribute(TextInputAttributes.spoiler, value: 0, range: hidden)
        input.updateTextElements()
        XCTAssertEqual(input.emojiFrames.count, 3)
        XCTAssertEqual(Array(input.emojiFrames.prefix(2).map(\.key)), original.map(\.key))

        mode = "still"
        input.invalidateEmojiFrames()
        XCTAssertEqual(input.emojiFrames.map(\.mode), ["still", "still", "still"])

        storage.removeAttribute(TextInputAttributes.customEmoji, range: NSRange(location: 0, length: storage.length))
        input.updateTextElements()
        XCTAssertTrue(input.emojiFrames.isEmpty)
    }

    func testAnEmojiLeavesWhenItsFramesCannotBeRegisteredAgain() throws {
        let (input, _, storage) = try composer()
        var frame: InputEmojiFrame? = InputEmojiFrame(key: "k55", mode: "loop")
        input.emojiFrameProvider = { _, _, _ in frame }
        storage.setAttributedString(chatInputStateText("😀", attributes: [.animated(0 ..< 2, "😀", 55, nil, nil)]))
        input.updateTextElements()
        XCTAssertEqual(input.containerView.element(id: "55:0")?.style.image, "frames:k55:loop")
        frame = nil
        input.invalidateEmojiFrames()
        XCTAssertNil(input.containerView.element(id: "55:0"))
        frame = InputEmojiFrame(key: "k55", mode: "still")
        input.invalidateEmojiFrames()
        XCTAssertEqual(input.containerView.element(id: "55:0")?.style.image, "frames:k55:still")
    }

    func testEmojiPlacementUsesTheSuppliedCurve() {
        let surface = LoomView(document: Document(nodes: [Node(kind: .spacer)]), frame: .zero)
        let overlay = EditableEmojiOverlay(editorMount: EditableEditorNativeMount(surface))
        let curve = LoomCurve(kind: .timing("easeOut"), duration: 0.2, delay: 0)
        overlay.place(at: CGRect(x: 0, y: 20, width: 300, height: 40), curve: curve)
        guard case let .record(motion)? = overlay.documentView.value(of: "motion") else { return XCTFail("Missing motion") }
        XCTAssertEqual(motion["duration"]?.asDouble, 0.2)
    }

    func testEmojiFrameMovesWithMarkedTextDeletionAndUndo() throws {
        let (input, view, storage) = try composer()
        var released = 0
        input.emojiFrameProvider = { attr, _, _ in
            InputEmojiFrame(key: "k\(attr.fileId)", mode: "loop", tint: "#112233ff", dimensions: CGSize(width: 100, height: 60),
                            registration: FrameSourceRegistration(key: "k\(attr.fileId)", onRelease: { released += 1 }))
        }
        storage.setAttributedString(chatInputStateText("a😀b", attributes: [.animated(1 ..< 3, "😀", 55, nil, nil)]))
        input.updateTextElements()
        let initial = try XCTUnwrap(input.emojiFrames.first)
        let rendered = try XCTUnwrap(input.containerView.element(id: "55:0"))
        XCTAssertEqual(rendered.style.image, "frames:k55:loop")
        XCTAssertGreaterThan(input.containerView.rect(of: rendered).width, input.containerView.rect(of: rendered).height)
        XCTAssertNotNil(input.containerView.element(id: "55:0-p"))
        input.containerView.dispatch("settle", [.string("k55")])
        input.containerView.updateNow()
        XCTAssertNil(input.containerView.element(id: "55:0-p"))
        input.updateLayout(size: CGSize(width: 300, height: 80), textHeight: 40, curve: LoomCurve(kind: .timing("easeOut"), duration: 0.2, delay: 0))
        XCTAssertEqual(input.containerView.value(of: "motion")?.asDouble, 0)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.setMarkedText("kanji", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: 0, length: 0))
        input.updateTextElements()
        XCTAssertGreaterThan(try XCTUnwrap(input.emojiFrames.first).frame.minX, initial.frame.minX)
        XCTAssertEqual(released, 0)
        view.unmarkText()
        view.setSelectedRange(NSRange(location: 0, length: storage.length))
        view.insertText("", replacementRange: view.selectedRange())
        input.updateTextElements()
        XCTAssertNil(input.containerView.element(id: "55:0"))
        XCTAssertEqual(released, 1)
        view.undo()
        input.updateTextElements()
        XCTAssertEqual(input.containerView.element(id: "55:0")?.style.image, "frames:k55:loop")
        XCTAssertNotNil(input.containerView.element(id: "55:0-p"))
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
            let styled = textAttributedStringForStateText(state, fontSize: 13, textColor: .black, accentTextColor: PlatformColor(0x0000ff), spoilersRevealed: revealed)
            refreshTextInputAttributes(textView: view, primaryTextColor: .black, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 13, spoilersRevealed: revealed)
            for text in [styled, storage] {
                let colors = (0 ..< text.length).map { PlatformColor.attribute(text.attribute(.foregroundColor, at: $0, effectiveRange: nil)) }
                XCTAssertEqual(Array(colors[0 ..< 4]), Array(repeating: revealed ? PlatformColor(0x0000ff) : .clear, count: 4))
                XCTAssertEqual(Array(colors[4 ..< 6]), Array(repeating: PlatformColor.clear, count: 2))
                XCTAssertEqual(Array(colors[6 ..< 10]), Array(repeating: PlatformColor(0x0000ff), count: 4))
            }
        }
    }

    private func composer(_ text: String? = nil) throws -> (ChatInputTextView, PlatformTextEditor, NSMutableAttributedString) {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let storage = try XCTUnwrap(input.textView.textStorage)
        if let text { storage.setAttributedString(NSAttributedString(string: text, attributes: [.font: LoomFont.systemFont(ofSize: 13)])) }
        return (input, input.textView, storage)
    }

    private func typeBeforeASpoiler(in input: ChatInputTextView) throws -> (LoomHostLayer, CGRect) {
        let view = input.textView
        try XCTUnwrap(view.textStorage).addAttribute(TextInputAttributes.spoiler, value: 1, range: NSRange(location: 2, length: 4))
        view.setSelectedRange(NSRange(location: 1, length: 0))
        input.updateTextContainerInset()
        let layer = try XCTUnwrap(hiddenTexts(in: input).first).layer
        let before = try XCTUnwrap(spoilerRects(in: input).first)
        view.insertText("bc", replacementRange: view.selectedRange())
        XCTAssertEqual(view.string, "abc hide")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 3, length: 0))
        XCTAssertTrue(hiddenTexts(in: input).first?.layer === layer)
        return (layer, before)
    }

    private func spoilerRects(in input: ChatInputTextView) throws -> [CGRect] {
        try XCTUnwrap(hiddenTexts(in: input).first).rects
    }

    func testRepeatedSpoilerLayoutTracksWrappingEditsAndReveal() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 160))
        let view = input.textView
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
            let expected = try spoilerRects(in: reference)
            let selection = view.selectedRange()
            input.updateTextLayout(size: size)
            let layer = try XCTUnwrap(hiddenTexts(in: input).first).layer
            for _ in 0 ..< 3 {
                input.updateTextElements()
                XCTAssertEqual(try spoilerRects(in: input), expected, line: line)
                XCTAssertTrue(hiddenTexts(in: input).first?.layer === layer, line: line)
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
        XCTAssertTrue(hiddenTexts(in: input).isEmpty)
    }

    func testDisjointSpoilersShareDustWithoutCoveringTheGap() throws {
        let (input, _, storage) = try composer()
        let text = "hide visible 👩🏽‍🚀 secret"
        storage.setAttributedString(NSAttributedString(string: text, attributes: [.font: LoomFont.systemFont(ofSize: 13)]))
        let first = (text as NSString).range(of: "hide")
        let last = (text as NSString).range(of: "👩🏽‍🚀 secret")
        var expected = [CGRect]()
        var rate: Float = 0
        for range in [first, last] {
            storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: range)
            input.updateTextElements()
            expected += try spoilerRects(in: input)
            rate += try XCTUnwrap(hiddenTexts(in: input).first).rate
            storage.removeAttribute(TextInputAttributes.spoiler, range: range)
        }
        for range in [first, last] {
            storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: range)
        }
        input.updateTextElements()
        let layer = try XCTUnwrap(hiddenTexts(in: input).first).layer
        XCTAssertEqual(hiddenTexts(in: input).count, 1)
        XCTAssertEqual(try spoilerRects(in: input), expected)
        XCTAssertEqual(try XCTUnwrap(hiddenTexts(in: input).first).rate, rate, accuracy: 0.01)
        storage.removeAttribute(TextInputAttributes.spoiler, range: last)
        input.updateTextElements()
        XCTAssertTrue(hiddenTexts(in: input).first?.layer === layer)
        XCTAssertEqual(try spoilerRects(in: input), Array(expected.prefix(1)))
    }

    func testLargeSpoilersKeepTheirParticleBudget() throws {
        let (input, _, storage) = try composer()
        let block = String(repeating: "a line of hidden text\n", count: 100)
        let text = block + "visible\n" + block
        storage.setAttributedString(NSAttributedString(string: text, attributes: [.font: LoomFont.systemFont(ofSize: 13)]))
        for offset in [0, storage.length - block.utf16.count] {
            storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: NSMakeRange(offset, block.utf16.count))
        }
        input.updateTextElements()
        let rates = hiddenTexts(in: input).map(\.rate)
        XCTAssertGreaterThan(rates.reduce(0, +), 100_000)
        storage.deleteCharacters(in: NSMakeRange(0, block.utf16.count))
        input.updateTextElements()
        XCTAssertEqual(hiddenTexts(in: input).count, 1)
    }

    func testHiddenSpoilerKeepsItsEmitterAndTracksTextSizeAndColor() throws {
        let (input, view, storage) = try composer()
        let range = NSRange(location: 0, length: 4)
        storage.setAttributedString(NSAttributedString(string: "hide more", attributes: [.font: LoomFont.systemFont(ofSize: 13)]))
        storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: range)
        input.updateTextElements()
        let layer = try XCTUnwrap(hiddenTexts(in: input).first).layer
        let rate = try XCTUnwrap(hiddenTexts(in: input).first).rate
        XCTAssertGreaterThan(rate, 0)
        input.updateTextElements()
        XCTAssertTrue(hiddenTexts(in: input).first?.layer === layer)
        XCTAssertEqual(hiddenTexts(in: input).first?.rate, rate)
        storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: NSRange(location: 0, length: storage.length))
        input.updateTextElements()
        XCTAssertGreaterThan(try XCTUnwrap(hiddenTexts(in: input).first).rate, rate)
        let theme = input.theme
        input.theme = .init(quote: theme.quote, indicatorColor: theme.indicatorColor, backgroundColor: theme.backgroundColor, selectingColor: theme.selectingColor, textColor: PlatformColor(0xff0000), accentColor: theme.accentColor, grayTextColor: theme.grayTextColor, fontSize: theme.fontSize)
        XCTAssertEqual(hiddenTexts(in: input).first?.color, PlatformColor(0xff0000).cgColor)
        view.surface.frame.size = CGSize(width: 330, height: 120)
        input.updateTextElements()
        XCTAssertEqual(layer.frame.size, view.surface.bounds.size)
        storage.removeAttribute(TextInputAttributes.spoiler, range: NSRange(location: 0, length: storage.length))
        input.updateTextElements()
        XCTAssertTrue(hiddenTexts(in: input).isEmpty)
    }

    func testTypingRepositionsTheSameMaskBeforeReturningAndDeletingClearsIt() throws {
        let (input, view, _) = try composer("a hide")
        let (layer, before) = try typeBeforeASpoiler(in: input)
        let after = try XCTUnwrap(spoilerRects(in: input).first)
        XCTAssertGreaterThan(after.minX, before.minX)
        XCTAssertEqual(after.width, before.width, accuracy: 0.01)
        view.insertText("", replacementRange: NSRange(location: 4, length: 4))
        XCTAssertEqual(view.string, "abc ")
        XCTAssertTrue(hiddenTexts(in: input).isEmpty)
    }

    func testInsertionUpdatesSpoilerGeometryWithoutAnEditDelegate() throws {
        let (input, view, _) = try composer("a hide")
        withoutTextChanges(view)
        let (layer, before) = try typeBeforeASpoiler(in: input)
        XCTAssertGreaterThan(try XCTUnwrap(spoilerRects(in: input).first).minX, before.minX)
    }

    func testRightToLeftSpoilerCoversTheTextInsteadOfExtendingPastIt() throws {
        let (input, view, storage) = try composer()
        storage.setAttributedString(NSAttributedString(string: "אבגדה", attributes: [.font: LoomFont.systemFont(ofSize: 13), TextInputAttributes.spoiler: 1]))
        view.layout.complete()
        input.updateTextElements()

        let line = try XCTUnwrap(view.layout.lineFragments.first).frame.insetBy(dx: view.layout.linePadding, dy: 0)
        let rects = try spoilerRects(in: input)
        XCTAssertEqual(rects.count, 1)
        let rect = try XCTUnwrap(rects.first)
        XCTAssertEqual(rect.minX, line.minX + view.textContainerOrigin.x, accuracy: 0.5)
        XCTAssertEqual(rect.maxX, line.maxX + view.textContainerOrigin.x, accuracy: 0.5)
    }

    func testWrappedSpoilerUsesVisualRangesOnceAcrossScriptsAndCombinedEmoji() throws {
        let (input, view, storage) = try composer()
        let line = "office 👩🏽‍🚀 مرحبا e\u{301} 🇦🇪 "
        storage.setAttributedString(NSAttributedString(string: String(repeating: line, count: 8), attributes: [.font: LoomFont.systemFont(ofSize: 13)]))
        for range in [NSRange(location: 7, length: "👩🏽‍🚀".utf16.count), NSRange(location: 0, length: storage.length)] {
            storage.addAttribute(TextInputAttributes.spoiler, value: 1, range: range)
            view.layout.complete()
            input.updateTextElements()
            let rects = try spoilerRects(in: input)
            var end = 0
            let lines = view.layout.lineFragments.compactMap { line -> CGRect? in
                let part = NSRange(location: end, length: line.text.utf16.count)
                end = NSMaxRange(part)
                return NSIntersectionRange(part, range).length > 0 ? line.frame.offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y) : nil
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

    private func makeTestImage(side: Int) throws -> PlatformImage {
        try XCTUnwrap(PlatformImage(width: side, height: side, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: 255, count: side * side * 4))))
    }

    func testShorteningCollapsibleQuoteRestoresQuoteIconAndSkipsRedundantRedraws() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 140))
        let quoteIcon = try makeTestImage(side: 12)
        let expandIcon = try makeTestImage(side: 16)
        let collapseIcon = try makeTestImage(side: 20)
        let baseTheme = input.theme
        input.theme = .init(
            quote: .init(
                foreground: baseTheme.quote.foreground,
                icon: quoteIcon,
                collapse: collapseIcon,
                expand: expandIcon
            ),
            indicatorColor: baseTheme.indicatorColor,
            backgroundColor: baseTheme.backgroundColor,
            selectingColor: baseTheme.selectingColor,
            textColor: baseTheme.textColor,
            accentColor: baseTheme.accentColor,
            grayTextColor: baseTheme.grayTextColor,
            fontSize: baseTheme.fontSize
        )

        let view = input.textView
        let storage = try XCTUnwrap(view.textStorage)
        let quote = TextInputTextQuoteAttribute(collapsed: false)
        let fiveLines = "line 1\nline 2\nline 3\nline 4\nline 5"
        storage.setAttributedString(NSAttributedString(string: fiveLines, attributes: [
            .font: LoomFont.systemFont(ofSize: 13),
            TextInputAttributes.quote: quote
        ]))
        input.updateTextContainerInset()

        let container = try XCTUnwrap(input.editorMount.view.superview)
        let quoteView = try XCTUnwrap(container.subviews.compactMap { $0 as? LoomView }.first { $0.element(id: "quote-0") != nil })
        let target = try XCTUnwrap(input.editorMount.view.subviews.compactMap { $0 as? LoomView }.first { $0.element(id: "quote-disclosure-0") != nil })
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
        input.emojiFrameProvider = { _, _, _ in
            createdEmojiViews += 1
            return InputEmojiFrame(key: "k\(createdEmojiViews)", mode: "loop")
        }
        let view = input.textView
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

        let container = try XCTUnwrap(input.editorMount.view.superview)
        let quoteView = try XCTUnwrap(container.subviews.compactMap { $0 as? LoomView }.first { $0.element(id: "quote-0") != nil })
        func quoteY() throws -> CGFloat {
            let quote = try XCTUnwrap(quoteView.element(id: "quote-0"))
            return quoteView.convert(quoteView.rect(of: quote).origin, to: container).y
        }
        let emojiAttachment = try XCTUnwrap(input.emojiFrames.first)
        let initialEmojiX = emojiAttachment.frame.minX
        let initialEmojiY = emojiAttachment.frame.minY
        let initialQuoteY = try quoteY()
        XCTAssertGreaterThanOrEqual(initialEmojiX, 10)

        view.insertText("\n", replacementRange: view.selectedRange())
        let emojiYAfterInsert = try XCTUnwrap(input.emojiFrames.first).frame.minY
        let quoteYAfterInsert = try quoteY()
        XCTAssertGreaterThan(emojiYAfterInsert, initialEmojiY)
        XCTAssertGreaterThan(quoteYAfterInsert, initialQuoteY)
        input.updateTextElements()
        XCTAssertEqual(try XCTUnwrap(input.emojiFrames.first).frame.minY, emojiYAfterInsert, accuracy: 0.5)
        XCTAssertEqual(try quoteY(), quoteYAfterInsert, accuracy: 0.5)

        #if os(macOS)
        if let manager = view.layoutManager, let textContainer = view.textContainer {
            input.loomEditor.textLayout.layoutManager(manager, didCompleteLayoutFor: textContainer, atEnd: false)
        }
        #endif
        XCTAssertEqual(createdEmojiViews, 1)
        XCTAssertEqual(input.emojiFrames.first?.key, emojiAttachment.key)
    }

    #if os(macOS)
    func testAutoSubstitutionSettersUpdateTheirOwnTextCheckingFlags() throws {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80)), view = input.loomEditor.editor
        let saved = (view.isAutomaticSpellingCorrectionEnabled, view.isAutomaticQuoteSubstitutionEnabled, view.isAutomaticLinkDetectionEnabled, view.isAutomaticDataDetectionEnabled, view.isAutomaticDashSubstitutionEnabled)
        defer { (view.isAutomaticSpellingCorrectionEnabled, view.isAutomaticQuoteSubstitutionEnabled, view.isAutomaticLinkDetectionEnabled, view.isAutomaticDataDetectionEnabled, view.isAutomaticDashSubstitutionEnabled) = saved }
        view.isAutomaticSpellingCorrectionEnabled = true; view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticLinkDetectionEnabled = true; view.isAutomaticDataDetectionEnabled = false; view.isAutomaticDashSubstitutionEnabled = true
        let restored = ChatInputTextView(frame: input.scrollView.frame).loomEditor.editor
        XCTAssertTrue(restored.isAutomaticSpellingCorrectionEnabled && restored.isAutomaticLinkDetectionEnabled && restored.isAutomaticDashSubstitutionEnabled)
        XCTAssertFalse(restored.isAutomaticQuoteSubstitutionEnabled || restored.isAutomaticDataDetectionEnabled)
    }
    #endif

    func testAttributedTextClampsTheSelection() {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        input.attributedText = NSAttributedString(string: "abcdefghij")
        input.textView.setSelectedRange(NSRange(location: 5, length: 3))
        input.attributedText = NSAttributedString(string: "xy")
        XCTAssertEqual(input.textView.selectedRange(), NSRange(location: 2, length: 0))
    }

    func testEmptyAndRefreshedTypingFontStaysRegularAcrossScaleThemeAndFormattedPaste() {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        #if os(macOS)
        XCTAssertTrue(input.loomEditor.editor.usesCalibratedTextDrawing)
        #endif
        input.textView.typingAttributes = [.font: LoomFont.bold(13), TextInputAttributes.bold: true]
        refreshTextInputAttributes(textView: input.textView, primaryTextColor: .white, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 13, spoilersRevealed: false)
        XCTAssertEqual(LoomFont.attribute(input.textView.typingAttributes[.font]), LoomFont.normal(13))
        XCTAssertNil(input.textView.typingAttributes[TextInputAttributes.bold])
        let base = input.theme
        input.theme = .init(quote: base.quote, indicatorColor: base.indicatorColor, backgroundColor: base.backgroundColor, selectingColor: base.selectingColor, textColor: .white, accentColor: base.accentColor, grayTextColor: base.grayTextColor, fontSize: 16)
        XCTAssertEqual(LoomFont.attribute(input.textView.typingAttributes[.font]), LoomFont.normal(16))
        input.textView.textStorage.setAttributedString(NSAttributedString(string: "qwefqwef", attributes: [.font: LoomFont.bold(16)]))
        input.textView.typingAttributes = [.font: LoomFont.bold(16), TextInputAttributes.bold: true]
        input.textView.setSelectedRange(NSRange(location: 8, length: 0))
        refreshTextInputAttributes(textView: input.textView, primaryTextColor: .white, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 16, spoilersRevealed: false)
        XCTAssertEqual(LoomFont.attribute(input.textView.textStorage.attribute(.font, at: 0, effectiveRange: nil)), LoomFont.normal(16))
        XCTAssertEqual(LoomFont.attribute(input.textView.typingAttributes[.font]), LoomFont.normal(16))
        XCTAssertNil(input.textView.typingAttributes[TextInputAttributes.bold])
    }
}
