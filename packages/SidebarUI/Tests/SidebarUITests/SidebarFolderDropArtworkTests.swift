import AppKit
import CoreText
import XCTest
import LoomCore
import LoomCompiler
import LoomUI
@testable import SidebarUI

private final class ColoredEmoji: LoomInlineMedia {
    let layer = CALayer()
    init() {
        layer.backgroundColor = NSColor.systemGreen.cgColor
        let mark = CALayer()
        mark.backgroundColor = NSColor.systemOrange.cgColor
        mark.frame = CGRect(x: 2, y: 1, width: 3, height: 5)
        layer.addSublayer(mark)
    }
    func hosted(in view: NSView?) {}
    func setPlayable(_ playable: Bool) {}
}

private final class EmojiImages: LoomImageSource {
    func handles(_ name: String) -> Bool { false }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? { nil }
    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? { ColoredEmoji() }
}

final class SidebarArtworkTests: XCTestCase {
    func testHostTextAlternateColorPreservesEmojiPixels() throws {
        let drawable = NSMutableAttributedString(string: "A xx Z", attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.systemBlue])
        let emojiRange = NSRange(location: 2, length: 2)
        drawable.addAttribute(.foregroundColor, value: NSColor.clear, range: emojiRange)
        let shape = TextSystem.shapeAttributedParagraph(drawable, width: 90)
        let origins = shape.lines.map { CGPoint(x: $0.frame.minX + CGFloat(CTLineGetPenOffsetForFlush($0.line, 0.5, Double(shape.size.width))), y: $0.frame.minY) }
        let base = try XCTUnwrap(LoomHostTextLayout(lines: shape.lines.map(\.line), origins: origins, size: shape.size, lineHeight: shape.lineHeight,
                                                 string: drawable, paletteIdentity: 0, supported: true))
        let rect = try XCTUnwrap(base.embeddedRect(for: emojiRange))
        let layout = try XCTUnwrap(LoomHostTextLayout(lines: base.lines, origins: origins, size: base.size, lineHeight: base.lineHeight,
                                                   string: drawable, paletteIdentity: 0, supported: true,
                                                   emojis: [(emojiRange, "test", rect)]))
        let registry = LoomHostText(limit: 4, keepsTextForRegistration: true)
        let generation = registry.register("title", layout.withFixedColors())
        let spans: Value = .list([.record(["text": .string(drawable.string), "host": .string("title"), "gen": .int(Int(generation))])])
        let document = try LoomCompiler.compile("state spans = []\nVStack { Text(spans: spans).frame(width: \(base.size.width), height: \(base.size.height)).id(\"title\") }.frame(width: 100, height: 40)")
        let view = LoomView(document: document, initialState: ["spans": spans], frame: CGRect(x: 0, y: 0, width: 100, height: 40), images: EmojiImages(), trust: .app, hostTextRegistry: registry)
        view.updateNow()
        let element = try XCTUnwrap(view.element(id: "title"))
        let layer = try XCTUnwrap(element.renderObject as? CALayer)
        let size = layer.bounds.size
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: 2, y: 2)
        if layer.contentsAreFlipped() || layer.isGeometryFlipped || layer.superlayer?.contentsAreFlipped() == true {
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
        }
        context.translateBy(x: -layer.bounds.minX, y: -layer.bounds.minY)
        layer.render(in: context)
        let snapshot = try XCTUnwrap(context.makeImage())
        let alternate = try XCTUnwrap(SidebarFolderDropArtwork.recoloredTitle(drawable, layout: layout, width: 90, color: .systemRed, snapshot: snapshot))
        XCTAssertEqual(alternate.width, snapshot.width)
        XCTAssertEqual(alternate.height, snapshot.height)
        let originalBitmap = NSBitmapImageRep(cgImage: snapshot)
        let alternateBitmap = NSBitmapImageRep(cgImage: alternate)
        var preserved = 0
        var recolored = 0
        for y in 0..<snapshot.height {
            for x in 0..<snapshot.width {
                let a = try XCTUnwrap(originalBitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                let b = try XCTUnwrap(alternateBitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                if a.alphaComponent > 0.8 && a.greenComponent > a.blueComponent + 0.1 {
                    XCTAssertEqual(a.redComponent, b.redComponent, accuracy: 0.02)
                    XCTAssertEqual(a.greenComponent, b.greenComponent, accuracy: 0.02)
                    XCTAssertEqual(a.blueComponent, b.blueComponent, accuracy: 0.02)
                    preserved += 1
                }
                if a.alphaComponent > 0.3 && a.blueComponent > a.redComponent + 0.2 && b.redComponent > b.blueComponent + 0.2 {
                    recolored += 1
                }
            }
        }
        XCTAssertGreaterThan(preserved, 0)
        XCTAssertGreaterThan(recolored, 0)
        var iconRequests = 0
        let artwork = SidebarFolderDropArtwork(selected: true, icons: { iconRequests += 1; return (snapshot, alternate, snapshot) }, badge: snapshot,
                                               drawable: drawable, layout: layout, width: 90, alternateColor: .systemRed)
        XCTAssertEqual(iconRequests, 0)
        var requests = 0
        let first = artwork.images { requests += 1; return snapshot }
        let second = artwork.images { requests += 1; return snapshot }
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(iconRequests, 1)
        XCTAssertTrue(first[1].0 === first[1].1 && first[1].1 === first[1].2)
        XCTAssertTrue(first[2].0 === first[2].2)
        XCTAssertTrue(first[2].1 === snapshot)
        XCTAssertTrue(first[0].0 === second[0].0)
    }
}
