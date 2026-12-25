import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class TextLinkValueTests: XCTestCase {
    private final class Box {
        var copied: [NSAttributedString] = []
        var menus: [LoomTextMenu] = []
    }

    private struct Native: Hashable {
        let url: String
    }

    private func makeView(_ source: String, linkValue: ((String) -> Any?)? = nil) throws -> (LoomView, NSWindow, Box) {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        var context = LoomUIContext(theme: .light, localize: { $0 })
        let screen = LoomLibraries()
        screen.linkValue = linkValue
        context.libraries = LoomLibraries.standard.merged(with: screen)
        let box = Box()
        context.copyAttributedText = { [weak box] in box?.copied.append($0); return true }
        context.textMenu = { [weak box] _, menu in box?.menus.append(menu) }
        let view = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        return (view, window, box)
    }

    private func text(_ view: LoomView) -> Element {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == .text { found = $0 } }
        return found!
    }

    private func rightClick(_ view: LoomView, _ window: NSWindow, on needle: String) {
        let e = text(view)
        let box = e.textLayout as! TextBox
        let index = box.string.range(of: needle).location + 1
        let line = (0..<box.lines.count).first { NSLocationInRange(index, box.lineRange($0)) }!
        let x = box.origins[line].x + CTLineGetOffsetForStringIndex(box.lines[line], index, nil) + 1
        let zero = view.textPoint(e, box, root: .zero)
        let p = CGPoint(x: x - zero.x, y: box.origins[line].y - 3 - zero.y)
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        view.rightMouseDown(with: event)
    }

    private func copyAll(_ view: LoomView) {
        let e = text(view)
        view.setTextSelection(e, NSRange(location: 0, length: (e.textLayout as! TextBox).string.length))
        view.copy(nil)
    }

    private let spans = "VStack { Text(spans: [[\"text\": \"Write to \"], [\"text\": \"the desk\", \"link\": \"link:0\"], [\"text\": \" or visit \"], [\"text\": \"the site\", \"link\": \"link:1\"]]).selectable().onLink { }.padding(16) }"

    func testAMarkdownLinkReachesTheMenuAsAMarkdownLinkWithItsText() throws {
        let (view, window, box) = try makeView("VStack { Text(\"Pay via [the site](https://telegram.org) today\").markdown().selectable().padding(16) }")
        rightClick(view, window, on: "site")
        let menu = try XCTUnwrap(box.menus.first)
        XCTAssertEqual(menu.link, "https://telegram.org")
        XCTAssertEqual(menu.linkValue as? LoomUI.LoomMarkdownLink, LoomUI.LoomMarkdownLink(target: "https://telegram.org"))
        XCTAssertEqual(menu.linkText, "the site")
        let site = ((menu.attributedText?.string ?? "") as NSString).range(of: "site")
        XCTAssertEqual(menu.attributedText?.attribute(.link, at: site.location, effectiveRange: nil) as? LoomUI.LoomMarkdownLink, LoomUI.LoomMarkdownLink(target: "https://telegram.org"))
    }

    func testTheScreenResolverTurnsSpanTokensIntoNativeLinksInTheMenu() throws {
        let natives = ["link:0": Native(url: "desk@telegram.org"), "link:1": Native(url: "https://telegram.org")]
        let (view, window, box) = try makeView(spans, linkValue: { natives[$0] })
        rightClick(view, window, on: "desk")
        let menu = try XCTUnwrap(box.menus.first)
        XCTAssertEqual(menu.link, "link:0")
        XCTAssertEqual(menu.linkValue as? Native, Native(url: "desk@telegram.org"))
        XCTAssertEqual(menu.linkText, "the desk")
        XCTAssertEqual(menu.text, "the desk")
    }

    func testCopyHandsTheResolvedNativeLinksToTheCopier() throws {
        let natives = ["link:0": Native(url: "desk@telegram.org"), "link:1": Native(url: "https://telegram.org")]
        let (view, _, box) = try makeView(spans, linkValue: { natives[$0] })
        copyAll(view)
        let copied = try XCTUnwrap(box.copied.first)
        XCTAssertEqual(copied.string, "Write to the desk or visit the site")
        let desk = (copied.string as NSString).range(of: "the desk")
        let site = (copied.string as NSString).range(of: "the site")
        var range = NSRange()
        XCTAssertEqual(copied.attribute(.link, at: desk.location, effectiveRange: &range) as? Native, Native(url: "desk@telegram.org"))
        XCTAssertEqual(range, desk)
        XCTAssertEqual(copied.attribute(.link, at: site.location, effectiveRange: nil) as? Native, Native(url: "https://telegram.org"))
        XCTAssertNil(copied.attribute(.link, at: 0, effectiveRange: nil))
    }

    func testWithoutAResolverSpanLinksStayTheirTargetString() throws {
        let (view, window, box) = try makeView(spans)
        rightClick(view, window, on: "site")
        let menu = try XCTUnwrap(box.menus.first)
        XCTAssertEqual(menu.linkValue as? String, "link:1")
        XCTAssertEqual(menu.linkText, "the site")
        view.clearTextSelection()
        copyAll(view)
        let copied = try XCTUnwrap(box.copied.first)
        let site = (copied.string as NSString).range(of: "the site")
        XCTAssertEqual(copied.attribute(.link, at: site.location, effectiveRange: nil) as? String, "link:1")
    }

    func testATargetTheResolverDoesNotKnowStaysItsString() throws {
        let (view, window, box) = try makeView(spans, linkValue: { $0 == "link:0" ? Native(url: "desk@telegram.org") : nil })
        rightClick(view, window, on: "site")
        let menu = try XCTUnwrap(box.menus.first)
        XCTAssertEqual(menu.linkValue as? String, "link:1")
    }

    func testOutsideALinkTheMenuHasNoLinkValue() throws {
        let (view, window, box) = try makeView(spans, linkValue: { _ in Native(url: "x") })
        let e = text(view)
        view.setTextSelection(e, NSRange(location: 0, length: 5))
        rightClick(view, window, on: "Write")
        let menu = try XCTUnwrap(box.menus.first)
        XCTAssertNil(menu.link)
        XCTAssertNil(menu.linkValue)
        XCTAssertNil(menu.linkText)
        XCTAssertEqual(menu.text, "Write")
    }

    func testMergingKeepsTheScreenResolverOverTheBaseOne() {
        let base = LoomLibraries()
        base.linkValue = { _ in "base" }
        let screen = LoomLibraries()
        screen.linkValue = { _ in "screen" }
        XCTAssertEqual(base.merged(with: screen).linkValue?("x") as? String, "screen")
        XCTAssertEqual(base.merged(with: LoomLibraries()).linkValue?("x") as? String, "base")
        XCTAssertNil(LoomLibraries().merged(with: LoomLibraries()).linkValue)
    }
}
