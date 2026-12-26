import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

extension XCTestCase {
    func firstText(_ view: LoomView) -> Element {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == .text { found = $0 } }
        return found!
    }
}

final class AttributedCopyTests: XCTestCase {
    private final class Box {
        var copied: [NSAttributedString] = []
        var plain: [String] = []
        var menus: [LoomTextMenu] = []
    }

    private func makeView(_ source: String, attributed: Bool = true) throws -> (LoomView, NSWindow, Box) {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        var context = LoomUIContext(theme: .light, localize: { $0 })
        let box = Box()
        context.copyText = { [weak box] in box?.plain.append($0); return true }
        if attributed { context.copyAttributedText = { [weak box] in box?.copied.append($0); return true } }
        context.textMenu = { [weak box] _, menu in box?.menus.append(menu) }
        let view = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        return (view, window, box)
    }

    private let source = "VStack { Text(\"Pay **now** via [the site](https://telegram.org) today\").markdown().selectable().padding(16) }"

    func testCopyHandsTheSelectionWithFontsAndLinks() throws {
        let (view, window, box) = try makeView(source)
        _ = window
        let e = firstText(view)
        let string = (e.textLayout as! TextBox).string
        view.setTextSelection(e, NSRange(location: 0, length: string.length))
        view.copy(nil)
        XCTAssertTrue(box.plain.isEmpty, "the attributed copier takes precedence")
        let copied = try XCTUnwrap(box.copied.first)
        XCTAssertEqual(copied.string, "Pay now via the site today")
        let site = (copied.string as NSString).range(of: "the site")
        XCTAssertEqual(copied.attribute(.link, at: site.location, effectiveRange: nil) as? LoomUI.LoomMarkdownLink, LoomUI.LoomMarkdownLink(target: "https://telegram.org"))
        var linkRange = NSRange()
        _ = copied.attribute(.link, at: site.location, effectiveRange: &linkRange)
        XCTAssertEqual(linkRange, site)
        XCTAssertNil(copied.attribute(.link, at: 0, effectiveRange: nil))
        let now = (copied.string as NSString).range(of: "now")
        let bold = try XCTUnwrap(copied.attribute(.font, at: now.location, effectiveRange: nil) as? NSFont)
        let plain = try XCTUnwrap(copied.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(bold.fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertFalse(plain.fontDescriptor.symbolicTraits.contains(.bold))
    }

    func testAPartialSelectionKeepsOnlyItsPartOfTheLink() throws {
        let (view, _, box) = try makeView(source)
        let e = firstText(view)
        let string = (e.textLayout as! TextBox).string
        let start = string.range(of: "site").location
        view.setTextSelection(e, NSRange(location: start, length: string.length - start))
        view.copy(nil)
        let copied = try XCTUnwrap(box.copied.first)
        XCTAssertEqual(copied.string, "site today")
        var range = NSRange()
        XCTAssertEqual(copied.attribute(.link, at: 0, effectiveRange: &range) as? LoomUI.LoomMarkdownLink, LoomUI.LoomMarkdownLink(target: "https://telegram.org"))
        XCTAssertEqual(range, NSRange(location: 0, length: 4))
    }

    func testWithoutAnAttributedCopierCopyStaysPlain() throws {
        let (view, _, box) = try makeView(source, attributed: false)
        let e = firstText(view)
        view.setTextSelection(e, NSRange(location: 0, length: 3))
        view.copy(nil)
        XCTAssertEqual(box.plain, ["Pay"])
        XCTAssertTrue(box.copied.isEmpty)
    }

    func testTheTextMenuCarriesTheAttributedSelection() throws {
        let (view, window, box) = try makeView(source)
        let e = firstText(view)
        let textBox = e.textLayout as! TextBox
        view.setTextSelection(e, NSRange(location: 0, length: 3))
        let index = 1
        let x = textBox.origins[0].x + CTLineGetOffsetForStringIndex(textBox.lines[0], index, nil) + 1
        let zero = view.textPoint(e, textBox, root: .zero)
        let p = CGPoint(x: x - zero.x, y: textBox.origins[0].y - 3 - zero.y)
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        view.rightMouseDown(with: event)
        let menu = try XCTUnwrap(box.menus.first)
        XCTAssertEqual(menu.text, "Pay")
        XCTAssertEqual(menu.attributedText?.string, "Pay")
        XCTAssertNil(menu.link)
    }
}
