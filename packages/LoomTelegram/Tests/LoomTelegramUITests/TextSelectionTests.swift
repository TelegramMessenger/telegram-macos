import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class TextSelectionTests: XCTestCase {
    let source = """
    Screen {
        Footer(text: "First words here\\nSecond **part** with [a link](tg://x) end", selectable: true)
        Footer(text: "Plain footer text")
    }
    """

    func makeView() throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    func text(_ view: LoomView, prefix: String) -> Element {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == .text, $0.style.text.hasPrefix(prefix) { found = $0 } }
        return found!
    }

    func point(_ view: LoomView, _ e: Element, index: Int, after: Bool = false) -> CGPoint {
        let box = e.textLayout as! TextBox
        let line = (0..<box.lines.count).first { NSLocationInRange(index, box.lineRange($0)) } ?? 0
        let x = CTLineGetOffsetForStringIndex(box.lines[line], index, nil) + (after ? 1 : 3)
        let frame = view.frameInRoot(e)
        return CGPoint(x: frame.minX + e.style.padding.leading + box.origins[line].x + x, y: frame.minY + e.style.padding.top + box.origins[line].y - 4)
    }

    func event(_ view: LoomView, _ type: NSEvent.EventType, _ p: CGPoint, count: Int = 1, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: flags, timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!
    }

    func drag(_ view: LoomView, from a: CGPoint, to b: CGPoint, count: Int = 1) {
        view.mouseDown(with: event(view, .leftMouseDown, a, count: count))
        view.mouseDragged(with: event(view, .leftMouseDragged, b, count: count))
        view.mouseUp(with: event(view, .leftMouseUp, b, count: count))
    }

    func click(_ view: LoomView, _ p: CGPoint, count: Int = 1, flags: NSEvent.ModifierFlags = []) {
        view.mouseDown(with: event(view, .leftMouseDown, p, count: count, flags: flags))
        view.mouseUp(with: event(view, .leftMouseUp, p, count: count, flags: flags))
    }

    func testDragSelectsAcrossLinesAndCopiesWithoutMarkers() throws {
        let (view, window) = try makeView()
        let footer = text(view, prefix: "First")
        let box = try XCTUnwrap(footer.textLayout as? TextBox)
        XCTAssertEqual(box.string, "First words here\nSecond part with a link end")
        drag(view, from: point(view, footer, index: 6, after: true), to: point(view, footer, index: 12, after: true))
        XCTAssertEqual(view.selectedText, "words ")
        drag(view, from: point(view, footer, index: 6, after: true), to: point(view, footer, index: 24, after: true))
        XCTAssertEqual(view.selectedText, "words here\nSecond ")
        XCTAssertTrue(view.responds(to: #selector(LoomView.copy(_:))))
        let layer = try XCTUnwrap(footer.renderObject as? TextLayer)
        XCTAssertEqual(layer.selection?.range, NSRange(location: 6, length: 18))
        _ = window
    }

    func testDoubleClickSelectsWordAndTripleClickTheParagraph() throws {
        let (view, window) = try makeView()
        let footer = text(view, prefix: "First")
        click(view, point(view, footer, index: 8), count: 2)
        XCTAssertEqual(view.selectedText, "words")
        click(view, point(view, footer, index: 26), count: 3)
        XCTAssertEqual(view.selectedText, "Second part with a link end")
        click(view, point(view, footer, index: 2), count: 3)
        XCTAssertEqual(view.selectedText, "First words here")
        _ = window
    }

    func testSelectableAllDoubleClickSelectsTheWholeField() throws {
        let doc = try Document(data: LoomCompiler.compile("VStack { Text(\"1 Infinite Loop, Cupertino\").selectable(\"all\") }").encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 100))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        let field = text(view, prefix: "1 Infinite")
        XCTAssertTrue(field.style.selectable)
        XCTAssertTrue(field.style.selectWhole)
        click(view, point(view, field, index: 4), count: 2)
        XCTAssertEqual(view.selectedText, "1 Infinite Loop, Cupertino")
        drag(view, from: point(view, field, index: 4), to: point(view, field, index: 6), count: 2)
        XCTAssertEqual(view.selectedText, "1 Infinite Loop, Cupertino")
        _ = window
    }

    func testOutsideClickResignAndPlainTextClearTheSelection() throws {
        let (view, window) = try makeView()
        let footer = text(view, prefix: "First")
        click(view, point(view, footer, index: 8), count: 2)
        XCTAssertNotNil(view.selectedText)
        click(view, CGPoint(x: 390, y: 290))
        XCTAssertNil(view.selectedText)
        XCTAssertNil((footer.renderObject as? TextLayer)?.selection)
        XCTAssertFalse(view.responds(to: #selector(LoomView.copy(_:))))

        click(view, point(view, footer, index: 8), count: 2)
        XCTAssertTrue(view.resignFirstResponder())
        XCTAssertNil(view.selectedText)

        let plain = text(view, prefix: "Plain")
        drag(view, from: point(view, plain, index: 0), to: point(view, plain, index: 10))
        click(view, point(view, plain, index: 3), count: 2)
        XCTAssertNil(view.selectedText)
        _ = window
    }

    func testShiftClickExtends() throws {
        let (view, window) = try makeView()
        let footer = text(view, prefix: "First")
        click(view, point(view, footer, index: 8), count: 2)
        click(view, point(view, footer, index: 14, after: true), flags: .shift)
        XCTAssertEqual(view.selectedText, "words he")
        _ = window
    }

    func testLinkOpensOnClickButNotAfterADragOrDoubleClick() throws {
        let (view, window) = try makeView()
        var events: [String] = []
        view.onEmit = { name, _ in events.append(name) }
        let footer = text(view, prefix: "First")
        let link = point(view, footer, index: 36)
        click(view, link)
        XCTAssertEqual(events, ["link"])
        XCTAssertNil(view.selectedText)
        drag(view, from: link, to: point(view, footer, index: 40))
        XCTAssertEqual(events, ["link"])
        XCTAssertNotNil(view.selectedText)
        click(view, link, count: 2)
        XCTAssertEqual(events, ["link"])
        XCTAssertEqual(view.selectedText, "a link")
        _ = window
    }

    func testSelectionRectsFollowLegacyGeometry() throws {
        let (view, window) = try makeView()
        let box = try XCTUnwrap(text(view, prefix: "First").textLayout as? TextBox)
        let rects = box.selectionRects(NSRange(location: 6, length: 18))
        XCTAssertEqual(rects.count, 2)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        CTLineGetTypographicBounds(box.lines[0], &ascent, &descent, &leading)
        let h = box.lineHeight
        XCTAssertEqual(rects[0].minY, box.origins[0].y - h + h * 0.12, accuracy: 0.001)
        XCTAssertEqual(rects[0].height, h + ceil(descent - leading), accuracy: 0.001)
        XCTAssertEqual(rects[0].minX, CTLineGetOffsetForStringIndex(box.lines[0], 6, nil), accuracy: 0.001)
        XCTAssertEqual(rects[1].minX, 0, accuracy: 0.001)
        XCTAssertTrue(box.selectionRects(NSRange(location: NSNotFound, length: 0)).isEmpty)
        _ = window
    }

    func testSelectableTextIsNotFlattenedAndElementSizeHolds() throws {
        let (view, window) = try makeView()
        XCTAssertFalse(Flattener.isFlattenable(text(view, prefix: "First")))
        XCTAssertTrue(Flattener.isFlattenable(text(view, prefix: "Plain")))
        XCTAssertLessThanOrEqual(class_getInstanceSize(Element.self), 600)
        _ = window
    }
}

extension TextSelectionTests {
    private func makeOccluderView(front: Bool = true, optIn: Bool = true, clip: Bool = false, trust: LoomTrust = .app,
                                  behindMenu: Bool = false, overlayMenu: Bool = false, overlayDepth: Int? = nil,
                                  frontText: Bool = false) throws -> (LoomView, NSWindow) {
        let paragraph = """
        Text("[Select this long linked paragraph to prove pointer precedence](route)").markdown()
            .font(size: 13).lineLimit(1).selectable(true).id("paragraph").onLink { emit("link") }
        """
        let overlayContextMenu = overlayMenu ? #".onMenu { emit("overlay menu") }"# : ""
        let stackContextMenu = behindMenu ? #".onMenu { emit("container menu") }"# : ""
        let depth = overlayDepth.map { ".zIndex(\($0))" } ?? ""
        let depthMeta = overlayDepth == nil ? "" : #"meta hitTestDepthContainer = "stack""#
        let button = """
        Button("Reveal") { emit("reveal") }.frame(width: 66, height: 20).id("occluder").hidden(!showOccluder)\(overlayContextMenu)\(depth)
        """
        let overlay = clip ? "ZStack(alignment: .topLeading) { \(button) }.frame(width: 76, height: 24).clip()" : button
        var elements = front ? [paragraph, overlay] : [overlay, paragraph]
        if frontText {
            elements.append(#"Text("Separate front paragraph").font(size: 13).selectable(true).id("frontText")"#)
        }
        let metadata = optIn ? "meta textInteractionOccluder = \"occluder\"" : ""
        let source = """
        \(metadata)
        \(depthMeta)
        state showOccluder = true
        ZStack(alignment: .topLeading) {
            \(elements.joined(separator: "\n"))
        }.frame(width: 340, height: 32).id("stack")\(stackContextMenu)
        """
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, trust: .app).encoded())
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 340, height: 48), trust: trust)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    func testFrontOccluderPreservesTextOutsideItsBounds() throws {
        let (view, window) = try makeOccluderView()
        let paragraph = try XCTUnwrap(view.element(id: "paragraph"))
        let overlay = try XCTUnwrap(view.element(id: "occluder"))
        let inside = point(view, paragraph, index: 4)
        let outside = point(view, paragraph, index: 27)
        XCTAssertTrue(view.frameInRoot(overlay).contains(inside))
        XCTAssertFalse(view.frameInRoot(overlay).contains(outside))
        var events: [String] = []
        view.onEmit = { name, _ in events.append(name) }

        XCTAssertNil(view.selectableText(at: inside))
        XCTAssertNil(view.link(at: inside))
        click(view, inside)
        XCTAssertEqual(events, ["reveal"])
        click(view, outside)
        XCTAssertEqual(events, ["reveal", "link"])

        drag(view, from: outside, to: point(view, paragraph, index: 34))
        XCTAssertNotNil(view.selectedText)
        XCTAssertEqual(events, ["reveal", "link"])

        let ax = try XCTUnwrap((view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
            .first { $0.accessibilityRole() == .button && $0.accessibilityLabel() == "Reveal" })
        XCTAssertTrue(ax.accessibilityPerformPress())
        XCTAssertEqual(events, ["reveal", "link", "reveal"])

        view.textMenu = { _, _ in events.append("text menu") }
        view.setTextSelection(paragraph, NSRange(location: 0, length: 10))
        view.rightMouseDown(with: event(view, .rightMouseDown, inside))
        view.mouseDown(with: event(view, .leftMouseDown, inside, flags: [.control]))
        XCTAssertEqual(events, ["reveal", "link", "reveal"])
        view.rightMouseDown(with: event(view, .rightMouseDown, outside))
        XCTAssertEqual(events, ["reveal", "link", "reveal", "text menu"])

        view.runtime.set("showOccluder", .bool(false))
        view.updateNow()
        XCTAssertTrue(try XCTUnwrap(view.element(id: "occluder")).style.hidden)
        XCTAssertTrue(view.selectableText(at: inside)?.0 === paragraph)
        XCTAssertEqual(view.link(at: inside)?.1, "route")
        _ = window
    }

    func testTextHitIgnoresOccluderBehindOrWithoutTrustedOptIn() throws {
        for (front, optIn, trust) in [(false, true, LoomTrust.app), (true, false, .app), (true, true, .user)] {
            let (view, window) = try makeOccluderView(front: front, optIn: optIn, trust: trust)
            let paragraph = try XCTUnwrap(view.element(id: "paragraph"))
            let inside = point(view, paragraph, index: 4)
            XCTAssertTrue(view.selectableText(at: inside)?.0 === paragraph)
            XCTAssertEqual(view.link(at: inside)?.1, "route")
            _ = window
        }
    }

    func testOccluderPreservesExplicitMenus() throws {
        for ownMenu in [false, true] {
            let (view, window) = try makeOccluderView(behindMenu: true, overlayMenu: ownMenu)
            let paragraph = try XCTUnwrap(view.element(id: "paragraph"))
            let inside = point(view, paragraph, index: 4)
            var events: [String] = []
            view.onEmit = { name, _ in events.append(name) }
            let expected = ownMenu ? "overlay menu" : "container menu"

            view.rightMouseDown(with: event(view, .rightMouseDown, inside))
            XCTAssertEqual(events, [expected])
            view.textMenu = { _, _ in events.append("implicit text menu") }
            view.setTextSelection(paragraph, NSRange(location: 0, length: 10))
            view.mouseDown(with: event(view, .leftMouseDown, inside, flags: [.control]))
            XCTAssertEqual(events, [expected, expected])
            _ = window
        }
    }

    func testShiftClickOverOccluderPreservesTheExistingSelection() throws {
        let (view, window) = try makeOccluderView()
        let paragraph = try XCTUnwrap(view.element(id: "paragraph"))
        let inside = point(view, paragraph, index: 4)
        let outside = point(view, paragraph, index: 29)
        var events: [String] = []
        view.onEmit = { name, _ in events.append(name) }

        view.setTextSelection(paragraph, NSRange(location: 20, length: 4))
        let before = try XCTUnwrap(view.selectedText)
        click(view, inside, flags: [.shift])
        XCTAssertEqual(view.selectedText, before)
        XCTAssertEqual(events, ["reveal"])

        click(view, outside, flags: [.shift])
        XCTAssertNotEqual(view.selectedText, before)
        XCTAssertEqual(events, ["reveal"])
        _ = window
    }

    func testShiftClickOnSeparateFrontTextDoesNotExtendTheCoveredSelection() throws {
        for optIn in [false, true] {
            let (view, window) = try makeOccluderView(optIn: optIn, frontText: true)
            let paragraph = try XCTUnwrap(view.element(id: "paragraph"))
            let front = try XCTUnwrap(view.element(id: "frontText"))
            let overlap = point(view, paragraph, index: 4)
            XCTAssertTrue(view.selectableText(at: overlap)?.0 === front)
            view.setTextSelection(paragraph, NSRange(location: 20, length: 4))
            let before = try XCTUnwrap(view.selectedText)
            click(view, overlap, flags: [.shift])
            XCTAssertEqual(view.selectedText == before, optIn)
            _ = window
        }
    }

    func testOccluderUsesConfiguredPointerDepthOrder() throws {
        for (front, depth) in [(false, 3), (true, -3)] {
            let (view, window) = try makeOccluderView(front: front, overlayDepth: depth)
            let paragraph = try XCTUnwrap(view.element(id: "paragraph"))
            let inside = point(view, paragraph, index: 4)
            XCTAssertEqual(view.selectableText(at: inside) == nil, depth > 0)
            XCTAssertEqual(view.link(at: inside) == nil, depth > 0)
            _ = window
        }
    }

    func testOccluderUsesTransformedAndClippedPointerGeometry() throws {
        for clip in [false, true] {
            let (view, window) = try makeOccluderView(clip: clip)
            let paragraph = try XCTUnwrap(view.element(id: "paragraph"))
            let overlay = try XCTUnwrap(view.element(id: "occluder"))
            let inside = point(view, paragraph, index: 4)
            let moved = CGPoint(x: inside.x + 100, y: inside.y)
            XCTAssertNil(view.selectableText(at: inside))
            XCTAssertTrue(view.selectableText(at: moved)?.0 === paragraph)

            let transform = OccluderTranslation()
            view.composer = LoomTransformComposer(host: view, transformers: [], hitters: [LoomTransformSource(transform)])
            view.hitTransforms = true
            XCTAssertTrue(view.selectableText(at: inside)?.0 === paragraph)
            if clip {
                XCTAssertTrue(view.selectableText(at: moved)?.0 === paragraph)
                XCTAssertNil(view.interactiveElement(at: moved))
            } else {
                XCTAssertNil(view.selectableText(at: moved))
                XCTAssertTrue(view.interactiveElement(at: moved) === overlay)
            }
            _ = window
        }
    }
}

private final class OccluderTranslation: LoomViewPlugin {
    func didRender(_ view: LoomView) {}
    func transform(for element: Element) -> CATransform3D? { nil }
    func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { false }
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
    func detach(_ view: LoomView) {}
    func hitTransform(for element: Element) -> CATransform3D? {
        element.style.id == "occluder" ? CATransform3DMakeTranslation(100, 0, 0) : nil
    }
}
