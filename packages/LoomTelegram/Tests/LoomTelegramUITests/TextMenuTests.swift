import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class TextMenuTests: XCTestCase {
    struct Shown {
        let text: String
        let link: String?
        let type: NSEvent.EventType
        let menuEvent: NSEvent?
        let attributedText: NSAttributedString?
        let selectionRange: NSRange?
        let selectionOnly: Bool
    }

    func makeView(_ source: String, presenter: Bool = true, hostTextRegistry: LoomHostText? = nil) throws -> (any LoomPageView, NSWindow, Box) {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        var context = LoomUIContext(theme: .light, localize: { $0 })
        let box = Box()
        if presenter {
            context.textMenu = { [weak box] view, menu in box?.shown.append(Shown(text: menu.text, link: menu.link, type: menu.event.type, menuEvent: view.menuEvent, attributedText: menu.attributedText, selectionRange: menu.selectionRange, selectionOnly: menu.selectionOnly)) }
        }
        let view = LoomPlatformView.openPage(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 400, height: 300),
                            trust: hostTextRegistry == nil ? .untrusted : .app, hostTextRegistry: hostTextRegistry)
        let (_, window) = makeWindowedView(view)
        return (view, window, box)
    }

    final class Box {
        var shown: [Shown] = []
        var names: [String] = []
    }

    func point(_ view: any LoomPageView, _ e: Element, at needle: String, offset: Int = 1) throws -> CGPoint {
        let box = try XCTUnwrap(view.textBox(e))
        let index = box.string.range(of: needle).location + offset
        let line = try XCTUnwrap((0..<box.lines.count).first { NSLocationInRange(index, box.lineRange($0)) })
        let x = box.origins[line].x + CTLineGetOffsetForStringIndex(box.lines[line], index, nil) + 1
        let local = CGPoint(x: x, y: box.origins[line].y - 3)
        let zero = view.textPoint(e, box, root: .zero)
        return CGPoint(x: local.x - zero.x, y: local.y - zero.y)
    }

    func event(_ type: NSEvent.EventType, _ view: any LoomPageView, _ p: CGPoint, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: flags, timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testRightClickOnAFooterWordShowsTheMenuWithThatWordWithoutStoringIt() throws {
        let (view, window, box) = try makeView("Screen { Footer(text: \"Plain footer that cannot be selected\") }")
        view.onEmit = { [weak box] name, _ in box?.names.append(name) }
        let footer = try text(view, prefix: "Plain")
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, footer, at: "cannot")))
        XCTAssertEqual(box.shown.map(\.text), ["cannot"])
        XCTAssertNil(box.shown.first?.link)
        XCTAssertEqual(box.shown.first?.type, .rightMouseDown)
        XCTAssertEqual(box.shown.first?.menuEvent?.type, .rightMouseDown)
        XCTAssertNil(view.menuEvent)
        XCTAssertFalse(view.textSelection.hasSelection)
        XCTAssertEqual(box.names, [])
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, footer, at: "selected")))
        XCTAssertEqual(box.shown.map(\.text), ["cannot", "selected"])
        _ = window
    }

    func testOptedInNonselectableParagraphReportsTheExactMenuOccurrence() throws {
        let sentence = "Premium notice for Premium"
        let (view, window, recorded) = try makeView("Screen { Footer(text: \"\(sentence)\") }")
        let element = try text(view, prefix: "Premium")
        let target = try point(view, element, at: "for Premium", offset: 6)
        view.rightMouseDown(with: event(.rightMouseDown, view, target))
        XCTAssertEqual(recorded.shown.last?.text, "Premium")
        XCTAssertEqual(recorded.shown.last?.selectionRange, (sentence as NSString).range(of: "Premium", options: .backwards))
        XCTAssertFalse(view.textSelection.hasSelection)

        view.nativeParagraphText = LoomCoreTextBackend.Label(input: NSAttributedString(string: sentence))
        view.rightMouseDown(with: event(.rightMouseDown, view, target))
        XCTAssertEqual(recorded.shown.last?.selectionRange, (sentence as NSString).range(of: "Premium", options: .backwards))
        XCTAssertFalse(view.textSelection.hasSelection)
        _ = window
    }

    private final class MouseEventObserver: NSView {
        var downCount = 0
        var upCount = 0

        override func mouseDown(with event: NSEvent) { downCount += 1 }
        override func mouseUp(with event: NSEvent) { upCount += 1 }
    }

    func testPassiveSelectionOnlyMenuPreservesEditorOnOrdinaryClick() throws {
        let source = """
        VStack {
            Text("Passive caption").onLink { emit("link", url) }.id("passive")
            Text("Selectable caption").selectable().onLink { emit("link", url) }.id("active")
        }
        """
        let (view, window, _) = try makeView(source)
        let passive = try XCTUnwrap(view.element(withId: "passive"))
        let active = try XCTUnwrap(view.element(withId: "active"))
        let observer = MouseEventObserver(frame: view.frame)
        window.contentView = observer
        observer.addSubview(view)
        let editor = NSTextView(frame: .zero)
        view.addSubview(editor)

        XCTAssertTrue(window.makeFirstResponder(editor))
        view.mouseDown(with: event(.leftMouseDown, view, try point(view, passive, at: "Passive")))
        XCTAssertTrue(window.firstResponder === view)

        view.selectionOnlyTextMenu = { $0 === passive || $0 === active }
        XCTAssertTrue(window.makeFirstResponder(editor))
        let passivePoint = try point(view, passive, at: "Passive")
        view.mouseDown(with: event(.leftMouseDown, view, passivePoint))
        view.mouseUp(with: event(.leftMouseUp, view, passivePoint))
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(observer.downCount, 0)
        XCTAssertEqual(observer.upCount, 0)

        view.mouseDown(with: event(.leftMouseDown, view, try point(view, active, at: "Selectable")))
        XCTAssertTrue(window.firstResponder === view)
    }

    func testRightClickOverALinkCopiesTheTarget() throws {
        let (view, window, box) = try makeView("Screen { Footer(text: \"Read [the docs](https://telegram.org/faq) today\") }")
        let footer = try text(view, prefix: "Read")
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, footer, at: "docs")))
        XCTAssertEqual(box.shown.first?.text, "the docs")
        XCTAssertEqual(box.shown.first?.link, "https://telegram.org/faq")
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, footer, at: "today")))
        XCTAssertEqual(box.shown.last?.text, "today")
        XCTAssertNil(box.shown.last?.link)
        _ = window
    }

    func testPassiveSelectionOnlyMenuActivatesLinkWithoutTakingEditorFocus() throws {
        let source = """
        Text("Use [BotFather](bot) to manage this bot.").markdown().onLink { emit("link", url) }.id("footer")
        """
        let (view, window, recorded) = try makeView(source)
        let footer = try XCTUnwrap(view.element(withId: "footer"))
        let editor = NSTextView(frame: .zero)
        view.addSubview(editor)
        view.selectionOnlyTextMenu = { $0 === footer }
        view.onEmit = { [weak recorded] name, _ in recorded?.names.append(name) }
        XCTAssertTrue(window.makeFirstResponder(editor))

        let link = try point(view, footer, at: "BotFather")
        let body = try point(view, footer, at: "manage")
        view.mouseDown(with: event(.leftMouseDown, view, link))
        view.mouseUp(with: event(.leftMouseUp, view, body))
        XCTAssertTrue(window.firstResponder === editor)
        view.mouseDown(with: event(.leftMouseDown, view, link))
        view.mouseUp(with: event(.leftMouseUp, view, link))
        let dispatched = expectation(description: "Loom link dispatch")
        DispatchQueue.main.async { dispatched.fulfill() }
        wait(for: [dispatched], timeout: 2)
        XCTAssertEqual(recorded.names, ["link"])
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertFalse(view.textSelection.hasSelection)
    }

    func testPassiveSelectionOnlyMenuRevealsSpoilerBeforeActivatingItsLink() throws {
        let (view, window, recorded) = try makeView("""
        VStack {
            Text(spans: [["text": "Public "], ["text": "hidden", "spoiler": true, "link": "destination"]])
                .onLink { emit("link", url) }.id("caption")
            Text("Selected note").selectable().id("note")
        }
        """)
        let caption = try XCTUnwrap(view.element(withId: "caption"))
        let displayed = view.renderedTextSnapshot()
        XCTAssertEqual(displayed.matches("Public").count, 1)
        XCTAssertTrue(displayed.matches("hidden").isEmpty)
        let editor = NSTextView(frame: .zero)
        view.addSubview(editor)
        view.selectionOnlyTextMenu = { $0 === caption }
        view.onEmit = { [weak recorded] name, _ in recorded?.names.append(name) }
        XCTAssertTrue(window.makeFirstResponder(editor))
        let note = try XCTUnwrap(view.element(withId: "note"))
        view.setTextSelection(note, NSRange(location: 0, length: 8))
        XCTAssertEqual(view.selectedText, "Selected")

        let hidden = try point(view, caption, at: "hidden")
        view.mouseDown(with: event(.leftMouseDown, view, hidden))
        view.mouseUp(with: event(.leftMouseUp, view, hidden))
        XCTAssertEqual(view.renderedTextSnapshot().matches("Public hidden").count, 1)
        XCTAssertNil(view.selectedText)
        XCTAssertTrue(window.firstResponder === editor)
        let revealed = expectation(description: "No link action on reveal")
        DispatchQueue.main.async { revealed.fulfill() }
        wait(for: [revealed], timeout: 2)
        XCTAssertEqual(recorded.names, [])

        view.mouseDown(with: event(.leftMouseDown, view, hidden))
        view.mouseUp(with: event(.leftMouseUp, view, hidden))
        let dispatched = expectation(description: "Link action after reveal")
        DispatchQueue.main.async { dispatched.fulfill() }
        wait(for: [dispatched], timeout: 2)
        XCTAssertEqual(recorded.names, ["link"])
        XCTAssertTrue(window.firstResponder === editor)
    }

    func testPassiveSelectionOnlyMenuLetsAnOverlappingControlReceiveItsPress() throws {
        let (view, window, recorded) = try makeView("""
        ZStack(alignment: .topLeading) {
            Text("Passive code caption").onLink { emit("link", url) }.id("caption")
            Rect().frame(width: 24, height: 20).onTap { emit("copy") }.id("code")
        }
        """)
        let caption = try XCTUnwrap(view.element(withId: "caption"))
        let control = try XCTUnwrap(view.element(withId: "code"))
        view.selectionOnlyTextMenu = { $0 === caption }
        view.onEmit = { [weak recorded] name, _ in recorded?.names.append(name) }

        let frame = view.rect(of: control)
        let point = CGPoint(x: frame.midX, y: frame.midY)
        view.mouseDown(with: event(.leftMouseDown, view, point))
        view.mouseUp(with: event(.leftMouseUp, view, point))
        let dispatched = expectation(description: "Overlapping control dispatch")
        DispatchQueue.main.async { dispatched.fulfill() }
        wait(for: [dispatched], timeout: 2)
        XCTAssertEqual(recorded.names, ["copy"])
        XCTAssertFalse(view.textSelection.hasSelection)
        _ = window
    }

    func testSelectableFooterSelectsTheWordAndKeepsAnExistingSelection() throws {
        let (view, window, box) = try makeView("Screen { Footer(text: \"First words here and more\", selectable: true) }")
        let footer = try text(view, prefix: "First")
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, footer, at: "words")))
        XCTAssertEqual(box.shown.map(\.text), ["words"])
        XCTAssertTrue(view.textSelection.element === footer)
        XCTAssertEqual(view.selectedText, "words")
        XCTAssertNotNil(try drawnSelection(view, footer))
        view.setTextSelection(footer, NSRange(location: 0, length: 11))
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, footer, at: "more")))
        XCTAssertEqual(box.shown.last?.text, "First words")
        XCTAssertEqual(view.textSelection.range, NSRange(location: 0, length: 11))
        _ = window
    }

    func testPastTheEndOfALineTheMenuCopiesTheWholeText() throws {
        let (view, window, box) = try makeView("Screen { Footer(text: \"A long first line that wraps onto a second line because it is long enough for the width\") }")
        let footer = try text(view, prefix: "A long")
        let tb = try XCTUnwrap(view.textBox(footer))
        XCTAssertGreaterThan(tb.lines.count, 1)
        let last = tb.lines.count - 1
        let geometry = TextLineGeometry(lines: tb.lines, origins: tb.origins, lineHeight: tb.lineHeight, string: tb.string, skipsTokens: tb.truncationSource != nil)
        XCTAssertLessThan(geometry.frame(ofLine: last).width, tb.size.width - 10)
        let zero = view.textPoint(footer, tb, root: .zero)
        let p = CGPoint(x: tb.size.width - 2 - zero.x, y: tb.origins[last].y - 3 - zero.y)
        view.rightMouseDown(with: event(.rightMouseDown, view, p))
        XCTAssertEqual(box.shown.map(\.text), [tb.string as String])
        _ = window
    }

    func testSelectionOnlyMenuDoesNotCopyWholeTextFromWhitespace() throws {
        let (view, window, menus) = try makeView("""
        Text("A location on Long Market Street\\nSuite 4").selectable().id("address").onLink { emit("link", url) }
        """)
        let element = try XCTUnwrap(view.element(withId: "address"))
        let box = try XCTUnwrap(view.textBox(element))
        let zero = view.textPoint(element, box, root: .zero)
        let last = box.lines.count - 1
        XCTAssertGreaterThan(last, 0)
        let blank = CGPoint(x: box.size.width - 1 - zero.x, y: box.origins[last].y - 4 - zero.y)

        view.rightMouseDown(with: event(.rightMouseDown, view, blank))
        XCTAssertEqual(menus.shown.last?.text, "A location on Long Market Street\nSuite 4")
        XCTAssertEqual(menus.shown.last?.selectionOnly, false)
        let editor = NSTextView(frame: .zero)
        view.addSubview(editor)
        XCTAssertTrue(window.makeFirstResponder(editor))
        view.mouseDown(with: event(.leftMouseDown, view, blank, flags: .control))
        XCTAssertTrue(window.firstResponder === view)
        view.selectionOnlyTextMenu = { $0 === element }
        XCTAssertTrue(window.makeFirstResponder(editor))
        view.mouseDown(with: event(.leftMouseDown, view, blank, flags: .control))
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(menus.shown.last?.text, "")
        XCTAssertEqual(menus.shown.last?.selectionOnly, true)
        XCTAssertNil(menus.shown.last?.selectionRange)
        XCTAssertNil(menus.shown.last?.attributedText)

        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, element, at: "Market")))
        XCTAssertEqual(menus.shown.last?.text, "Market")
        XCTAssertEqual(menus.shown.last?.attributedText?.string, "Market")
        XCTAssertEqual(menus.shown.last?.selectionRange?.length, 6)
        view.rightMouseDown(with: event(.rightMouseDown, view, blank))
        XCTAssertEqual(menus.shown.last?.text, "Market")
        _ = window
    }

    func testOriginalCopySourceAndSelectionCleanupAreScopedToOneElement() throws {
        let (view, window, menus) = try makeView("""
        VStack {
            Text("October 14").selectable().id("date")
            Text("October 14").selectable().id("other")
        }
        """)
        let date = try XCTUnwrap(view.element(withId: "date")), other = try XCTUnwrap(view.element(withId: "other"))
        let color = NSColor(displayP3Red: 0.7, green: 0.4, blue: 0.2, alpha: 1)
        let original = NSAttributedString(string: "October 14", attributes: [.foregroundColor: color, .font: LoomFont.systemFont(ofSize: 18)])
        view.originalTextForCopy = { $0 === date ? original : nil }
        let range = NSRange(location: 0, length: 7)
        view.setTextSelection(date, range)
        XCTAssertTrue(view.hasTextSelection(in: date))
        XCTAssertFalse(view.hasTextSelection(in: other))
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, date, at: "October")))
        XCTAssertEqual(menus.shown.last?.attributedText, original.attributedSubstring(from: range))
        var copied: NSAttributedString?
        view.copyAttributedText = { copied = $0; return true }
        XCTAssertTrue(view.tryToPerform(NSSelectorFromString("copy:"), with: nil))
        XCTAssertEqual(copied, original.attributedSubstring(from: range))
        view.clearTextSelection(in: other)
        XCTAssertTrue(view.hasTextSelection(in: date))
        view.clearTextSelection(in: date)
        XCTAssertNil(view.selectedText)

        view.setTextSelection(other, range)
        XCTAssertNil(view.selectedAttributedText?.attribute(.foregroundColor, at: 0, effectiveRange: nil))
        view.setTextSelection(date, range)
        view.originalTextForCopy = { _ in NSAttributedString(string: "December 5", attributes: [.foregroundColor: color]) }
        XCTAssertEqual(view.selectedText, "October")
        XCTAssertNil(view.selectedAttributedText?.attribute(.foregroundColor, at: 0, effectiveRange: nil))
        XCTAssertFalse(view.usesNativeParagraphTextInteraction)
        _ = window
    }

    func testPreservedSelectionDoesNotSwallowTheOptedInGiftGesture() throws {
        let (view, window, events) = try makeView("""
        VStack {
            Text("Birthday date").selectable().id("date")
            Text("Other text").selectable().id("other")
            Button { Text("Gift") }.id("gift").onTap { emit("gift") }
        }
        """)
        let date = try XCTUnwrap(view.element(withId: "date")), other = try XCTUnwrap(view.element(withId: "other"))
        let gift = try XCTUnwrap(view.element(withId: "gift"))
        view.onEmit = { [weak events] name, _ in events?.names.append(name) }
        view.preservesTextSelectionOnPress = { $0 === date && $1 === gift }
        let center = CGPoint(x: view.rect(of: gift).midX, y: view.rect(of: gift).midY)
        let outside = CGPoint(x: view.rect(of: gift).maxX + 30, y: center.y)
        let range = NSRange(location: 0, length: 8)
        view.setTextSelection(date, range)
        view.mouseDown(with: event(.leftMouseDown, view, center))
        view.mouseDragged(with: event(.leftMouseDragged, view, outside))
        view.mouseUp(with: event(.leftMouseUp, view, outside))
        XCTAssertEqual(events.names, [])
        XCTAssertTrue(view.hasTextSelection(in: date))
        view.mouseDown(with: event(.leftMouseDown, view, center))
        view.mouseUp(with: event(.leftMouseUp, view, center))
        XCTAssertEqual(events.names, ["gift"])
        XCTAssertTrue(view.hasTextSelection(in: date))

        view.setTextSelection(other, range)
        view.mouseDown(with: event(.leftMouseDown, view, center))
        view.mouseUp(with: event(.leftMouseUp, view, center))
        XCTAssertNil(view.selectedText)
        view.setTextSelection(date, range)
        view.preservesTextSelectionOnPress = nil
        view.mouseDown(with: event(.leftMouseDown, view, center))
        view.mouseUp(with: event(.leftMouseUp, view, center))
        XCTAssertNil(view.selectedText)
        XCTAssertEqual(events.names, ["gift", "gift", "gift"])
        _ = window
    }

    func testHostedNativeParagraphOnlyCopiesAnActualSelection() throws {
        let contents = "A long first line that needs to wrap, followed by a short ending."
        let font = LoomFont.systemFont(ofSize: 13)
        let text = NSMutableAttributedString(string: contents, attributes: [.font: font, .foregroundColor: NSColor.black])
        let link = (contents as NSString).range(of: "long")
        text.addAttribute(.link, value: "example", range: link)
        let registry = LoomHostText(limit: 1)
        let (view, window, recordedMenu) = try makeView("""
        state content = []
        Text(spans: content).padding(h: 2, v: 3).selectable(true).id("paragraph").onLink { emit("link", url) }
        """, hostTextRegistry: registry)
        let shaped = try XCTUnwrap(TextSystem.shapeAttributedText(text, maxWidth: 240, alignment: .natural))
        let layout = try XCTUnwrap(LoomHostTextLayout(lines: shaped.lines, origins: shaped.origins, size: shaped.size,
                                                      lineHeight: shaped.lineHeight, string: text,
                                                      paletteIdentity: view.theme.identity, supported: true, links: [(link, "example")]))
        let generation = registry.register("fixture", layout)
        view.setAndUpdate("content", .list([.record(["text": .string(contents), "host": .string("fixture"), "gen": .int(Int(generation))])]))
        let element = try XCTUnwrap(view.element(withId: "paragraph"))
        let box = try XCTUnwrap(view.textBox(element))
        let last = box.lines.count - 1
        XCTAssertGreaterThan(last, 0)
        let zero = view.textPoint(element, box, root: .zero)
        let outside = CGPoint(x: box.size.width - 1 - zero.x, y: box.origins[last].y - 4 - zero.y)
        let geometry = TextLineGeometry(lines: box.lines, origins: box.origins, lineHeight: box.lineHeight, string: box.string, skipsTokens: box.truncationSource != nil)
        XCTAssertGreaterThan(outside.x + zero.x, geometry.frame(ofLine: last).maxX)
        view.rightMouseDown(with: event(.rightMouseDown, view, outside))
        XCTAssertEqual(recordedMenu.shown.last?.attributedText?.string, contents)
        XCTAssertFalse(view.usesNativeParagraphTextInteraction)

        let opaqueLink = NSObject()
        let original = NSMutableAttributedString(attributedString: text)
        let color = NSColor(displayP3Red: 0.72, green: 0.44, blue: 0.21, alpha: 1)
        original.addAttributes([.link: opaqueLink, .foregroundColor: color, .underlineStyle: NSUnderlineStyle.single.rawValue], range: link)
        view.nativeParagraphText = LoomCoreTextBackend.Label(input: original)
        view.rightMouseDown(with: event(.rightMouseDown, view, outside))
        XCTAssertEqual(recordedMenu.shown.count, 2)
        XCTAssertEqual(recordedMenu.shown.last?.text, contents)
        XCTAssertNil(recordedMenu.shown.last?.attributedText)
        XCTAssertNil(view.selectedText)

        final class PreviousResponder: NSView {
            override var acceptsFirstResponder: Bool { true }
        }
        let previousResponder = PreviousResponder(frame: .zero)
        view.addSubview(previousResponder)
        XCTAssertTrue(window.makeFirstResponder(previousResponder))
        view.mouseDown(with: event(.leftMouseDown, view, outside, flags: .control))
        XCTAssertTrue(window.firstResponder === previousResponder)
        view.mouseDown(with: event(.leftMouseDown, view, outside))
        XCTAssertTrue(window.firstResponder === window)

        let start = CTLineGetOffsetForStringIndex(box.lines[0], link.location, nil)
        let prior = CTLineGetOffsetForStringIndex(box.lines[0], link.location - 1, nil)
        let linkEdge = CGPoint(x: box.origins[0].x + start - (start - prior) / 4 - zero.x,
                               y: box.origins[0].y - 3 - zero.y)
        let linkStart = CGPoint(x: box.origins[0].x + start + 1 - zero.x, y: linkEdge.y)
        XCTAssertNil(view.link(at: linkEdge))
        XCTAssertNil(view.nativeParagraphLink(at: linkEdge))
        XCTAssertEqual(view.link(at: linkStart)?.1, "example")
        XCTAssertEqual(view.nativeParagraphLink(at: linkStart)?.target, "example")

        view.setTextSelection(element, link)
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, element, at: "ending")))
        let menuSelection = try XCTUnwrap(recordedMenu.shown.last?.attributedText)
        var clipboard: NSAttributedString?
        view.copyAttributedText = { clipboard = $0; return true }
        view.copyText = { _ in XCTFail("Expected attributed text"); return true }
        XCTAssertTrue(view.tryToPerform(NSSelectorFromString("copy:"), with: nil))
        let keyboardSelection = try XCTUnwrap(clipboard)
        for selection in [menuSelection, keyboardSelection] {
            XCTAssertEqual(selection.string, "long")
            XCTAssertEqual(selection.attribute(.font, at: 0, effectiveRange: nil) as? NSFont, font)
            XCTAssertEqual(selection.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, color)
            XCTAssertEqual(selection.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int, NSUnderlineStyle.single.rawValue)
            XCTAssertTrue(selection.attribute(.link, at: 0, effectiveRange: nil) as? NSObject === opaqueLink)
        }

        view.nativeParagraphText = nil
        XCTAssertNil(view.link(at: linkEdge))
        XCTAssertEqual(view.link(at: linkStart)?.1, "example")
        XCTAssertNil(view.nativeParagraphLink(at: linkStart))
        XCTAssertNil(view.selectedAttributedText?.attribute(.foregroundColor, at: 0, effectiveRange: nil))
        XCTAssertTrue(window.makeFirstResponder(previousResponder))
        view.mouseDown(with: event(.leftMouseDown, view, outside, flags: .control))
        XCTAssertTrue(window.firstResponder === view)
    }

    func testPaddingAndRowTitlesKeepTheirBehaviour() throws {
        let source = """
        Screen {
            Card { LinkRow(title: "Link", id: "link", value: "v") }
            Footer(text: "Footer words")
        }
        """
        let (view, window, box) = try makeView(source)
        var emitted: [(String, [Value])] = []
        view.onEmit = { name, args in emitted.append((name, args)) }
        let footer = try text(view, prefix: "Footer")
        let frame = view.frameInRoot(footer)
        view.rightMouseDown(with: event(.rightMouseDown, view, CGPoint(x: frame.minX + 10, y: frame.midY)))
        XCTAssertTrue(box.shown.isEmpty)
        XCTAssertTrue(emitted.isEmpty)
        let title = try text(view, prefix: "Link")
        let r = view.frameInRoot(title)
        view.rightMouseDown(with: event(.rightMouseDown, view, CGPoint(x: r.midX, y: r.midY)))
        XCTAssertTrue(box.shown.isEmpty)
        XCTAssertEqual(emitted.map(\.0), ["menu"])
        XCTAssertEqual(emitted.first?.1, [.string("link")])
        _ = window
    }

    func testControlClickTakesTheSamePathAndNeverOpensTheLink() throws {
        let (view, window, box) = try makeView("Screen { Footer(text: \"Read [the docs](https://telegram.org/faq) today\") }")
        view.onEmit = { [weak box] name, _ in box?.names.append(name) }
        let footer = try text(view, prefix: "Read")
        let p = try point(view, footer, at: "docs")
        view.mouseDown(with: event(.leftMouseDown, view, p, flags: .control))
        view.mouseUp(with: event(.leftMouseUp, view, p, flags: .control))
        XCTAssertEqual(box.shown.map(\.link), ["https://telegram.org/faq"])
        XCTAssertEqual(box.shown.first?.type, .leftMouseDown)
        XCTAssertEqual(box.names, [])
        _ = window
    }

    func testSelectableTextInAMenuRowShowsTheRowMenuUntilItHasASelectionOrALink() throws {
        let source = """
        Screen {
            VStack {
                Text("+1 555 0100 [site](https://telegram.org)").markdown().selectable().padding(16)
            }.onMenu { emit("menu", "row") }
        }
        """
        let (view, window, box) = try makeView(source)
        view.onEmit = { [weak box] name, _ in box?.names.append(name) }
        let value = try text(view, prefix: "+1")
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, value, at: "555")))
        XCTAssertTrue(box.shown.isEmpty)
        XCTAssertEqual(box.names, ["menu"])
        XCTAssertFalse(view.textSelection.hasSelection)
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, value, at: "site")))
        XCTAssertEqual(box.shown.map(\.link), ["https://telegram.org"])
        XCTAssertEqual(view.selectedText, "site")
        view.setTextSelection(value, NSRange(location: 0, length: 6))
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, value, at: "0100")))
        XCTAssertEqual(box.shown.last?.text, "+1 555")
        XCTAssertNil(box.shown.last?.link)
        XCTAssertEqual(box.names, ["menu"])
        _ = window
    }

    func testATextsOwnMenuWinsAndPlainTextsHaveNone() throws {
        let source = """
        Screen {
            Text("Custom words").onLink { emit("link", url) }.onMenu { emit("menu", "custom") }
            Text("Plain words")
        }
        """
        let (view, window, box) = try makeView(source)
        view.onEmit = { [weak box] name, _ in box?.names.append(name) }
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, text(view, prefix: "Custom"), at: "words")))
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, text(view, prefix: "Plain"), at: "words")))
        XCTAssertTrue(box.shown.isEmpty)
        XCTAssertEqual(box.names, ["menu"])
        _ = window
    }

    func testWithoutAPresenterNothingChanges() throws {
        let (view, window, box) = try makeView("Screen { Footer(text: \"First words here\", selectable: true) }", presenter: false)
        view.onEmit = { [weak box] name, _ in box?.names.append(name) }
        let footer = try text(view, prefix: "First")
        view.rightMouseDown(with: event(.rightMouseDown, view, try point(view, footer, at: "words")))
        XCTAssertFalse(view.textSelection.hasSelection)
        XCTAssertTrue(box.shown.isEmpty)
        XCTAssertEqual(box.names, [])
        _ = window
    }

    func testContextHooksReachTheViewAndCopyUsesThem() throws {
        let (view, window, _) = try makeView("Screen { Footer(text: \"First words here\", selectable: true) }", presenter: false)
        XCTAssertNil(view.textMenu)
        var copied: [String] = []
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.textMenu = { _, _ in }
        context.copyText = { copied.append($0); return true }
        view.update(context: context)
        XCTAssertNotNil(view.textMenu)
        view.setTextSelection(try text(view, prefix: "First"), NSRange(location: 6, length: 5))
        view.copy(nil)
        XCTAssertEqual(copied, ["words"])
        view.update(context: LoomUIContext(theme: .light, localize: { $0 }))
        XCTAssertNil(view.textMenu)
        XCTAssertNil(view.copyText)
        _ = window
    }
}
