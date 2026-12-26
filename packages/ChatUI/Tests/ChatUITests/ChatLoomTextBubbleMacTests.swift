import AppKit
import LoomCore
import LoomUI
import XCTest
@testable import ChatCompactRows
@testable import ChatUI

extension ChatLoomTextBubbleTests {
    func assertInkAndSpokenText(_ el: Element, expectedText: String, in view: LoomView) throws {
        let layer = try XCTUnwrap(el.renderObject as? CALayer), root = try XCTUnwrap(view.layer)
        let bounds = layer.bounds.insetBy(dx: -2, dy: -3).integral, scale = max(1, layer.contentsScale)
        let w = Int(ceil(bounds.width * scale)), h = Int(ceil(bounds.height * scale))
        let bmp = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bmp.translateBy(x: 0, y: CGFloat(h)); bmp.scaleBy(x: scale, y: -scale); bmp.translateBy(x: -bounds.minX, y: -bounds.minY); layer.render(in: bmp)
        let data = try XCTUnwrap(bmp.makeImage()?.dataProvider?.data as Data?)
        var hasInk = false
        for y in 0 ..< Int(ceil(bounds.height * scale - 0.5)) where !hasInk {
            for x in 0 ..< Int(ceil(bounds.width * scale - 0.5)) where data[y * bmp.bytesPerRow + x * 4 + 3] > 2 { hasInk = true; break }
        }
        XCTAssertTrue(hasInk && !layer.convert(layer.bounds, to: root).intersection(view.bounds).isEmpty)
        let frame = try XCTUnwrap(view.window).convertToScreen(view.convert(view.rect(of: el).intersection(view.bounds), to: nil))
        let labels = (view.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement).flatMap { $0.accessibilityRole() == .staticText && $0.accessibilityFrame() == frame ? $0.accessibilityLabel() : nil } }
        XCTAssertTrue(labels.contains(expectedText))
    }

    func testTranslationFadesUnmatchedQuoteAtItsOwnFrame() throws {
        let row = try TranslatedRow(self)
        let posAnims: (CALayer) -> [String] = { layer in (layer.animationKeys() ?? []).filter { (layer.animation(forKey: $0) as? CAPropertyAnimation)?.keyPath?.hasPrefix("position") == true } }

        row.step(1, row.source, morph: false)
        let initial = try XCTUnwrap(row.element(row.quoteText)), initialLayer = try XCTUnwrap(initial.renderObject as? CALayer), finalFrame = initialLayer.frame, quoteID = initial.style.id
        row.step(2, row.translation, morph: true)
        XCTAssertTrue(row.element(row.quoteText) == nil && initialLayer.frame == finalFrame && posAnims(initialLayer).isEmpty && (initialLayer.animation(forKey: "retire") as? CAPropertyAnimation)?.keyPath == "opacity")
        let plain = try XCTUnwrap(row.element(row.translatedText)?.renderObject as? CALayer), preview = try XCTUnwrap(row.element("Link preview")?.renderObject as? CALayer)
        XCTAssertEqual((plain.animation(forKey: "appear") as? CAPropertyAnimation)?.keyPath, "opacity")
        row.step(3, row.source, morph: true)
        let restored = try XCTUnwrap(row.element(row.quoteText)), restoredLayer = try XCTUnwrap(restored.renderObject as? CALayer)
        XCTAssertTrue(restored.style.id == quoteID && restoredLayer !== preview && restoredLayer.frame == finalFrame && posAnims(restoredLayer).isEmpty && (restoredLayer.animation(forKey: "appear") as? CAPropertyAnimation)?.keyPath == "opacity")
        row.step(4, row.original(opening: nil, width: 110), morph: true)
        XCTAssertTrue(try XCTUnwrap(row.element(row.quoteText)).renderObject === restoredLayer && restoredLayer.frame.minY < finalFrame.minY && !posAnims(restoredLayer).isEmpty)
    }
}
