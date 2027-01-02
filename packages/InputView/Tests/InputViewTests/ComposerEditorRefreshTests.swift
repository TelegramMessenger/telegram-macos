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
    private func refresh(_ view: PlatformTextEditor, revealed: Bool = false) {
        refreshTextInputAttributes(textView: view, primaryTextColor: .black, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 13, spoilersRevealed: revealed)
    }

    private func draft(_ text: String, _ attributes: [ChatTextInputAttribute]) -> NSAttributedString {
        let state = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: attributes)
        return chatInputStateText(text, attributes: state.attributes)
    }

    private func detached(_ text: NSAttributedString) -> (PlatformTextEditor, NSMutableAttributedString) {
        let view = detachedEditor()
        view.textStorage.setAttributedString(text)
        return (view, view.textStorage)
    }

    private func composer(_ text: String? = nil, width: CGFloat = 300, height: CGFloat = 80) throws -> (ChatInputTextView, PlatformTextEditor, NSMutableAttributedString) {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, width, height))
        let storage = try XCTUnwrap(input.textView.textStorage)
        if let text { storage.setAttributedString(NSAttributedString(string: text, attributes: [.font: LoomFont.systemFont(ofSize: 13)])) }
        return (input, input.textView, storage)
    }

    private func updateTheme(_ input: ChatInputTextView, color: PlatformColor? = nil, size: CGFloat? = nil,
                             icons: (quote: PlatformImage, collapse: PlatformImage, expand: PlatformImage)? = nil) {
        let base = input.theme
        let quote = icons.map { .init(foreground: base.quote.foreground, icon: $0.quote, collapse: $0.collapse, expand: $0.expand) } ?? base.quote
        input.theme = .init(quote: quote, indicatorColor: base.indicatorColor, backgroundColor: base.backgroundColor,
                            selectingColor: base.selectingColor, textColor: color ?? base.textColor, accentColor: base.accentColor,
                            grayTextColor: base.grayTextColor, fontSize: size ?? base.fontSize)
    }

    func testUnchangedComposerLayoutLeavesTheBackgroundLayerAlone() throws {
        let (input, view, _) = try composer()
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
        let (view, _) = detached(text)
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
        let (view, _) = detached(draft("first\nsecond", [.quote(8 ..< 10, false)]))

        refresh(view)

        XCTAssertEqual(chatTextAttributes(from: view.attributedString()), [.quote(6 ..< 12, false)])
    }

    func testRefreshOnlyInvalidatesChangedRunsAndKeepsNativeAttributes() {
        let (view, storage) = detached(draft("one\nשם\nlink hide x", [
            .quote(0 ..< 3, true), .bold(0 ..< 3), .italic(4 ..< 6),
            .url(7 ..< 11, "https://example.org"), .spoiler(12 ..< 16)
        ]))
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

    func testRefreshClearsStaleDecorationsAndKeepsUnrelatedAttributesOnEachRun() {
        let (view, storage) = detached(draft("a😀bc", [
            .strikethrough(0 ..< 3), .underline(1 ..< 4), .spoiler(1 ..< 3), .analyticsExcluded(3 ..< 4)
        ]))
        let selection = NSRange(location: 1, length: 2)
        let original = NSAttributedString.Key("original")
        storage.addAttributes([.backgroundColor: PlatformColor(0xff0000).ink, .underlineStyle: 2, .strikethroughStyle: 2, original: "paste"], range: NSMakeRange(0, storage.length))
        storage.addAttribute(chatInputAnalyticsExcludedAttribute, value: false, range: NSMakeRange(3, 1))
        view.setSelectedRange(selection)

        refresh(view)

        XCTAssertEqual(view.selectedRange(), selection)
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

    func testRefreshDiscardsUnrecognizedPastedQuoteAndEmojiValues() {
        let (view, storage) = detached(NSAttributedString(string: "paste", attributes: [
            TextInputAttributes.quote: 1, TextInputAttributes.customEmoji: 1
        ]))
        refresh(view)
        XCTAssertNil(storage.attribute(TextInputAttributes.quote, at: 0, effectiveRange: nil))
        XCTAssertNil(storage.attribute(TextInputAttributes.customEmoji, at: 0, effectiveRange: nil))
        XCTAssertEqual(PlatformColor.attribute(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil)), PlatformColor.black)
    }

    func testTypingColorFollowsSpecialAttributesAnywhereInTheDraft() throws {
        let (editor, view, storage) = try composer()
        view.allowsHistoryChanges = { false }
        let text = String(repeating: "😀 link text ", count: 40) + "😀"
        let end = text.utf16.count
        let cursor = NSMakeRange(end, 0)
        let attributes: [ChatTextInputAttribute] = [.bold(0 ..< 2), .url(3 ..< 7, "https://example.org"), .italic(8 ..< 12)]
        let plain = draft(text, attributes)
        storage.setAttributedString(plain)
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
                storage.setAttributedString(draft(text, attributes + [attribute]))
                if case .spoiler = attribute {
                    storage.addAttribute(TextInputAttributes.spoiler, value: 0, range: NSRange(range))
                }
                check(PlatformColor(0x800080))
                storage.setAttributedString(plain)
                check(editor.theme.textColor)
            }
        }
    }

    func testRepeatedRefreshKeepsEntitiesSelectionAndEmojiIdentity() {
        let text = draft("Alice link hide 😀\ntail", [
            .uid(1 ..< 4, 42), .url(6 ..< 10, "https://example.org"), .bold(6 ..< 10),
            .spoiler(11 ..< 15), .animated(16 ..< 18, "😀", 123, nil, nil),
            .quote(20 ..< 21, true), .analyticsExcluded(19 ..< 23)
        ])
        let (view, _) = detached(text)
        let emoji = text.attribute(TextInputAttributes.customEmoji, at: 16, effectiveRange: nil) as? TextInputTextCustomEmojiAttribute
        let selection = NSRange(location: 6, length: 9)
        view.setSelectedRange(selection)

        for revealed in [false, true, false] {
            refresh(view, revealed: revealed)
            let result = view.attributedString()
            let entities = chatTextAttributes(from: result)
            XCTAssertEqual(result.string, "Alice link hide 😀\ntail")
            XCTAssertEqual(view.selectedRange(), selection)
            XCTAssertEqual(entities.sorted(), [
                .bold(6 ..< 10), .uid(0 ..< 5, 42), .url(6 ..< 10, "https://example.org"), .spoiler(11 ..< 15),
                .animated(16 ..< 18, "😀", 123, nil, nil), .quote(19 ..< 23, true), .analyticsExcluded(19 ..< 23)
            ])
            XCTAssertTrue(result.attribute(TextInputAttributes.customEmoji, at: 16, effectiveRange: nil) as? TextInputTextCustomEmojiAttribute === emoji)
            XCTAssertEqual(PlatformColor.attribute(result.attribute(.foregroundColor, at: 11, effectiveRange: nil)), revealed ? .black : .clear)
            XCTAssertEqual(PlatformColor.attribute(result.attribute(.foregroundColor, at: 6, effectiveRange: nil)), PlatformColor(0x0000ff))
        }
    }

    func testComposerRefreshMatchesFullRefreshThroughEditsAndThemeChanges() throws {
        let (input, view, storage) = try composer(width: 360, height: 120)
        defer { withExtendedLifetime(input) {} }
        storage.setAttributedString(draft("Alice hides 😀 and a link\nquote\ntail", [
            .uid(0 ..< 5, 123), .spoiler(6 ..< 11), .bold(6 ..< 14), .italic(12 ..< 18),
            .url(21 ..< 25, "https://example.org"), .quote(26 ..< 31, false)
        ]))

        func check(_ color: PlatformColor = .black, accent: PlatformColor = PlatformColor(0x0000ff), size: CGFloat = 13, reveal: Bool = false, line: UInt = #line) {
            let (reference, expected) = detached(storage)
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

        check()
        check()
        view.setSelectedRange(NSMakeRange(storage.length, 0))
        view.insertText("!", replacementRange: view.selectedRange())
        check()
        check(reveal: true)
        check(PlatformColor(0x0000ff), reveal: true)
        check(PlatformColor(0x0000ff), accent: PlatformColor(0xff0000), reveal: true)
        check(PlatformColor(0x0000ff), accent: PlatformColor(0xff0000), size: 17, reveal: true)
        check()
        storage.addAttribute(.foregroundColor, value: PlatformColor(0xff8000).ink, range: NSMakeRange(2, 1))
        storage.addAttribute(TextInputAttributes.underline, value: true, range: NSMakeRange(storage.length - 2, 2))
        storage.append(NSAttributedString(string: " pasted", attributes: [.backgroundColor: PlatformColor(0xffff00).ink]))
        check()
        storage.replaceCharacters(in: NSMakeRange(5, 1), with: "X")
        check()
        storage.deleteCharacters(in: NSMakeRange(25, 1))
        check()
        storage.setAttributedString(NSAttributedString(string: "next draft"))
        check()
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

    func testRefreshMatchesFreshRenderingForOverlappingStylesAndChangingPalette() {
        let state = draft("abcdefghijklmnop", [
            .bold(1 ..< 9), .italic(3 ..< 11), .code(5 ..< 13), .pre(13 ..< 16, "swift"),
            .underline(2 ..< 5), .strikethrough(4 ..< 10), .date(10 ..< 11, 123),
            .spoiler(7 ..< 12), .url(6 ..< 9, "https://example.org"), .analyticsExcluded(12 ..< 15)
        ])
        let (view, storage) = detached(state)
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
        let (input, _, storage) = try composer()
        let window = NSWindow(contentRect: input.scrollView.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = input.scrollView
        defer { window.close() }

        input.emojiFrameProvider = { _, _, _ in InputEmojiFrame(key: "k42", mode: "loop", tint: "#000000ff") }
        input.updateLayout(size: input.scrollView.frame.size, textHeight: 32)
        storage.setAttributedString(draft("😀", [.animated(0 ..< 2, "😀", 42, nil, nil)]))
        input.updateTextElements()
        let mounted = input.loomEditor.view
        let document = try XCTUnwrap(mounted.superview as? any LoomPageView)
        XCTAssertTrue(document === input.containerView && document.subviews.first === mounted)
        XCTAssertEqual(input.emojiFrames.map { [$0.key, $0.mode] }, [["k42", "loop"]])
        XCTAssertEqual(document.visualStyle(ofElement: "42:0")?.image, "frames:k42:loop")

        let below = NSView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        document.attachSlot(below, below: mounted)
        document.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        let drawn = try XCTUnwrap(document.attachmentLayer(id: "42:0")), plane = sequence(first: drawn, next: \.superlayer).first { $0.superlayer === document.layer }
        XCTAssertGreaterThan(try XCTUnwrap(plane).zPosition, try XCTUnwrap(mounted.layer).zPosition)
        XCTAssertTrue(document.accessibilityChildren()?.contains { ($0 as AnyObject) === mounted } == true)
        XCTAssertIdentical(mounted.documentTextInput, input.loomEditor.editor)
        let rect = try XCTUnwrap(document.pageRect(id: "42:0"))
        let point = document.convert(CGPoint(x: rect.midX, y: rect.midY), to: input.scrollView.superview)
        XCTAssertIdentical(input.scrollView.hitTest(point), mounted)

        storage.setAttributedString(NSAttributedString(string: ""))
        input.updateTextElements()
        XCTAssertTrue(input.emojiFrames.isEmpty)
        XCTAssertNil(document.visualStyle(ofElement: "42:0"))
    }
    #endif

    func testEmojiOverlaySpansFormattingAndStaysHiddenForPartialSpoilers() throws {
        let (input, _, storage) = try composer()
        var created = 0
        input.emojiFrameProvider = { attribute, _, _ in
            created += 1
            return InputEmojiFrame(key: "k\(attribute.fileId)-\(created)", mode: "loop")
        }
        let emoji = "👩‍💻"
        let length = emoji.utf16.count
        storage.setAttributedString(draft(emoji + emoji, [
            .animated(0 ..< length, emoji, 42, nil, nil),
            .animated(length ..< length * 2, emoji, 42, nil, nil)
        ]))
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
        storage.setAttributedString(draft("Hi 😀😀😀", [
            .italic(0 ..< 2), .animated(3 ..< 5, "😀", 123, nil, nil),
            .animated(5 ..< 7, "😀", 123, nil, nil), .animated(7 ..< 9, "😀", 123, nil, nil)
        ]))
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
        XCTAssertEqual(input.containerView.visualStyle(ofElement: "55:0")?.image, "frames:k55:loop")
        frame = nil
        input.invalidateEmojiFrames()
        XCTAssertNil(input.containerView.visualStyle(ofElement: "55:0"))
        frame = InputEmojiFrame(key: "k55", mode: "still")
        input.invalidateEmojiFrames()
        XCTAssertEqual(input.containerView.visualStyle(ofElement: "55:0")?.image, "frames:k55:still")
    }

    func testEmojiPlacementUsesTheSuppliedCurve() {
        let surface = LoomPlatformView.openPage(document: Document(), frame: .zero)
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
        storage.setAttributedString(chatInputStateText("a😀b", attributes: [.animated(1 ..< 3, "7", 55, nil, nil)]))
        input.updateTextElements()
        let initial = try XCTUnwrap(input.emojiFrames.first)
        let rendered = try XCTUnwrap(input.containerView.pageRect(id: "55:0"))
        XCTAssertEqual(input.containerView.visualStyle(ofElement: "55:0")?.image, "frames:k55:loop")
        XCTAssertGreaterThan(rendered.width, rendered.height)
        XCTAssertNotNil(input.containerView.visualStyle(ofElement: "55:0-p"))
        input.containerView.dispatch("settle", [.string("k55"), .string("failed")])
        input.containerView.updateNow()
        XCTAssertEqual(input.containerView.visualStyle(ofElement: "55:0-text")?.text, "😀")
        XCTAssertNil(input.containerView.visualStyle(ofElement: "55:0-p"))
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
        XCTAssertNil(input.containerView.visualStyle(ofElement: "55:0"))
        XCTAssertEqual(released, 1)
        view.undo()
        input.updateTextElements()
        XCTAssertEqual(input.containerView.visualStyle(ofElement: "55:0")?.image, "frames:k55:loop")
        XCTAssertNotNil(input.containerView.visualStyle(ofElement: "55:0-p"))
    }

    func testLinksNeverExposeSpoilersOrCustomEmojiFallbackText() {
        let url = "https://example.org"
        let state = draft("hide😀link", [
            .url(0 ..< 10, url), .spoiler(0 ..< 4), .animated(4 ..< 6, "😀", 123, nil, nil),
            .bold(1 ..< 3), .italic(2 ..< 4)
        ])
        let (view, storage) = detached(state)
        for revealed in [false, true, false] {
            let styled = textAttributedStringForStateText(state, fontSize: 13, textColor: .black, accentTextColor: PlatformColor(0x0000ff), spoilersRevealed: revealed)
            refresh(view, revealed: revealed)
            for text in [styled, storage] {
                let colors = (0 ..< text.length).map { PlatformColor.attribute(text.attribute(.foregroundColor, at: $0, effectiveRange: nil)) }
                XCTAssertEqual(Array(colors[0 ..< 4]), Array(repeating: revealed ? PlatformColor(0x0000ff) : .clear, count: 4))
                XCTAssertEqual(Array(colors[4 ..< 6]), Array(repeating: PlatformColor.clear, count: 2))
                XCTAssertEqual(Array(colors[6 ..< 10]), Array(repeating: PlatformColor(0x0000ff), count: 4))
            }
        }
    }

    private func typeBeforeASpoiler(in input: ChatInputTextView) throws -> CGRect {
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
        return before
    }

    private func spoilerRects(in input: ChatInputTextView) throws -> [CGRect] {
        try XCTUnwrap(hiddenTexts(in: input).first).rects
    }

    func testRepeatedSpoilerLayoutTracksWrappingEditsAndReveal() throws {
        let text = "prefix hidden 👩🏽‍🚀 אבגדה text that wraps at a narrow width and another secret"
        let (input, view, storage) = try composer(text, height: 160)
        let first = (text as NSString).range(of: "hidden 👩🏽‍🚀 אבגדה")
        let last = (text as NSString).range(of: "secret")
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
        let text = "hide visible 👩🏽‍🚀 secret"
        let (input, _, storage) = try composer(text)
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
        let block = String(repeating: "a line of hidden text\n", count: 100)
        let (input, _, storage) = try composer(block + "visible\n" + block)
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
        let (input, view, storage) = try composer("hide more")
        let range = NSRange(location: 0, length: 4)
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
        updateTheme(input, color: PlatformColor(0xff0000))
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
        let before = try typeBeforeASpoiler(in: input)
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
        let before = try typeBeforeASpoiler(in: input)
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
        let line = "office 👩🏽‍🚀 مرحبا e\u{301} 🇦🇪 "
        let (input, view, storage) = try composer(String(repeating: line, count: 8))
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
        let (input, _, storage) = try composer(height: 140)
        let quoteIcon = try makeTestImage(side: 12)
        let expandIcon = try makeTestImage(side: 16)
        let collapseIcon = try makeTestImage(side: 20)
        updateTheme(input, icons: (quoteIcon, collapseIcon, expandIcon))
        let quote = TextInputTextQuoteAttribute(collapsed: false)
        func setQuote(_ text: String) {
            storage.setAttributedString(NSAttributedString(string: text, attributes: [
                .font: LoomFont.systemFont(ofSize: 13), TextInputAttributes.quote: quote
            ]))
            input.updateTextContainerInset()
        }
        setQuote("line 1\nline 2\nline 3\nline 4\nline 5")

        let container = try XCTUnwrap(input.editorMount.view.superview)
        let quoteView = try XCTUnwrap(container.subviews.compactMap { $0 as? any LoomPageView }.first { $0.pageRect(id: "quote-0") != nil })
        let target = try XCTUnwrap(input.editorMount.view.subviews.compactMap { $0 as? any LoomPageView }.first { $0.pageRect(id: "quote-disclosure-0") != nil })
        let original = try XCTUnwrap(quoteView.runtime.value(of: "quotes"))
        guard case let .record(expanded)? = original.asList?.first else { return XCTFail("Expected quote presentation") }
        XCTAssertEqual(expanded["icon"]?.asString, "expand")
        XCTAssertEqual(expanded["iconWidth"]?.asDouble, Double(expandIcon.size.width))
        var redraws = 0
        target.onUpdate = { _ in redraws += 1 }
        input.updateTextElements()
        XCTAssertEqual(quoteView.runtime.value(of: "quotes"), original)
        XCTAssertEqual(redraws, 0)

        let collapsedQuote = TextInputTextQuoteAttribute(collapsed: true)
        storage.addAttribute(TextInputAttributes.quote, value: collapsedQuote, range: NSRange(location: 0, length: storage.length))
        input.updateTextElements()
        guard case let .record(collapsed)? = quoteView.runtime.value(of: "quotes")?.asList?.first else { return XCTFail("Expected collapsed quote") }
        XCTAssertEqual(collapsed["icon"]?.asString, "collapse")
        XCTAssertEqual(collapsed["iconWidth"]?.asDouble, Double(collapseIcon.size.width))
        XCTAssertNotNil(target.pageRect(id: "quote-disclosure-0"))

        setQuote("short")
        guard case let .record(short)? = quoteView.runtime.value(of: "quotes")?.asList?.first else { return XCTFail("Expected short quote") }
        XCTAssertEqual(short["icon"]?.asString, "quote")
        XCTAssertEqual(short["iconWidth"]?.asDouble, Double(quoteIcon.size.width))
        XCTAssertNil(target.superview)
    }

    func testTheDisclosureOfAQuoteKeepsItsPlaceInARightToLeftInterface() throws {
        LoomPlatformView.setInterfaceRightToLeft(true)
        defer { LoomPlatformView.setInterfaceRightToLeft(false) }
        let (input, _, storage) = try composer(height: 140)
        storage.setAttributedString(NSAttributedString(string: "line 1\nline 2\nline 3\nline 4\nline 5", attributes: [
            .font: LoomFont.systemFont(ofSize: 13), TextInputAttributes.quote: TextInputTextQuoteAttribute(collapsed: false)
        ]))
        input.updateTextContainerInset()
        let target = try XCTUnwrap(input.editorMount.view.subviews.compactMap { $0 as? any LoomPageView }.first { $0.pageRect(id: "quote-disclosure-0") != nil })
        guard case let .record(quote)? = target.value(of: "quotes")?.asList?.first else { return XCTFail("Expected quote presentation") }
        XCTAssertEqual(target.pageRect(id: "quote-disclosure-0")?.minX, quote["buttonX"]?.asDouble.map { CGFloat($0) })
    }

    func testTypingMovesQuoteAndEmojiBeforeReturningAndRespectsHorizontalInset() throws {
        let (input, view, storage) = try composer(height: 140)
        var createdEmojiViews = 0
        input.emojiFrameProvider = { _, _, _ in
            createdEmojiViews += 1
            return InputEmojiFrame(key: "k\(createdEmojiViews)", mode: "loop")
        }
        input.defaultTextContainerInset = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 0)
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
        let quoteView = try XCTUnwrap(container.subviews.compactMap { $0 as? any LoomPageView }.first { $0.pageRect(id: "quote-0") != nil })
        func quoteY() throws -> CGFloat {
            let quote = try XCTUnwrap(quoteView.pageRect(id: "quote-0"))
            return quoteView.convert(quote.origin, to: container).y
        }
        let initialEmoji = try XCTUnwrap(input.emojiFrames.first)
        let initialQuoteY = try quoteY()
        XCTAssertGreaterThanOrEqual(initialEmoji.frame.minX, 10)

        view.insertText("\n", replacementRange: view.selectedRange())
        let emojiYAfterInsert = try XCTUnwrap(input.emojiFrames.first).frame.minY
        let quoteYAfterInsert = try quoteY()
        XCTAssertGreaterThan(emojiYAfterInsert, initialEmoji.frame.minY)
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
        XCTAssertEqual(input.emojiFrames.first?.key, initialEmoji.key)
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
        updateTheme(input, color: .white, size: 16)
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
