import AppKit
@testable import LoomUI
@testable import ChatUI

extension ChatLoomTextBubbleTests {
    func assertInkAndSpokenText(_ el: Element, expectedText: String, in view: any LoomPageView) throws {
        let layer = try XCTUnwrap(view.attachmentLayer(for: el)), root = try XCTUnwrap(view.layer)
        let bounds = layer.bounds.insetBy(dx: -2, dy: -3).integral, scale = max(1, layer.contentsScale)
        let w = Int(ceil(bounds.width * scale)), h = Int(ceil(bounds.height * scale))
        let bmp = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bmp.translateBy(x: 0, y: CGFloat(h)); bmp.scaleBy(x: scale, y: -scale); bmp.translateBy(x: -bounds.minX, y: -bounds.minY); layer.render(in: bmp)
        let data = try XCTUnwrap(bmp.makeImage()?.dataProvider?.data as Data?)
        let hasInk = (0 ..< Int(ceil(bounds.height * scale - 0.5))).contains { y in
            (0 ..< Int(ceil(bounds.width * scale - 0.5))).contains { x in data[y * bmp.bytesPerRow + x * 4 + 3] > 2 }
        }
        XCTAssertTrue(hasInk && !layer.convert(layer.bounds, to: root).intersection(view.bounds).isEmpty)
        let frame = try XCTUnwrap(view.window).convertToScreen(view.convert(view.rect(of: el).intersection(view.bounds), to: nil))
        let labels = (view.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement).flatMap { $0.accessibilityRole() == .staticText && $0.accessibilityFrame() == frame ? $0.accessibilityLabel() : nil } }
        XCTAssertTrue(labels.contains(expectedText))
    }

    func testTranslationFadesUnmatchedQuoteAtItsOwnFrame() throws {
        let row = try TranslatedRow(self), view = row.view
        row.step(1, row.source, morph: false)
        let page = try XCTUnwrap(view as? LoomMacPageView), root = try XCTUnwrap(view.layer)
        func layer(_ text: String) throws -> CALayer { try XCTUnwrap(row.element(text).flatMap(view.attachmentLayer(for:))) }
        func ink(_ l: CALayer) -> CALayer? { l.contents != nil ? l : l.sublayers?.lazy.compactMap(ink).first }
        func alpha(_ l: CALayer) throws -> CGFloat { LoomLayerSnapshot.opacity(of: try XCTUnwrap(ink(l)), relativeTo: root) }
        let initial = try layer(row.quoteText), finalFrame = initial.frame, quoteID = try XCTUnwrap(row.element(row.quoteText)).style.id
        func stationary(_ l: CALayer) -> Bool { l.convert(l.bounds, to: root) == finalFrame && !(l.animationKeys() ?? []).contains { (l.animation(forKey: $0) as? CAPropertyAnimation)?.keyPath?.hasPrefix("position") == true } }
        page.advanceMotion(by: 0); row.step(2, row.translation, morph: true); page.advanceMotion(by: 0.1)
        let plain = try layer(row.translatedText), preview = try layer("Link preview"), outgoing = try alpha(initial)
        XCTAssertTrue(row.element(row.quoteText) == nil && stationary(initial) && outgoing > 0 && outgoing < 1)
        XCTAssertEqual(try alpha(plain), 1 - outgoing, accuracy: 0.001)
        page.advanceMotion(by: 0.2); row.step(3, row.source, morph: true); page.advanceMotion(by: 0.1)
        let restored = try layer(row.quoteText), incoming = try alpha(restored)
        XCTAssertTrue(row.element(row.quoteText)?.style.id == quoteID && restored !== preview && stationary(restored) && incoming > 0 && incoming < 1)
        page.advanceMotion(by: 0.2); row.step(4, row.original(nil, 110), morph: true); page.advanceMotion(by: 0.1)
        let halfway = restored.frame.minY; page.advanceMotion(by: 0.2)
        XCTAssertTrue(try layer(row.quoteText) === restored && restored.frame.minY < halfway && halfway < finalFrame.minY)
    }
}
