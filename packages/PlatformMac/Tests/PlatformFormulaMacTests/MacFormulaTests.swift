import AppKit
@testable import PlatformFormulaMac
import PlatformServices
import XCTest

final class MacFormulaTests: XCTestCase {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf").standardizedFileURL
    private let canvas = CGSize(width: 60, height: 40)
    private let color = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 0.5)

    private func font() throws -> PlatformFormulaFont {
        try XCTUnwrap(MacFormulaFonts.shared.font(contentsOf: Self.file))
    }

    private func bitmap(_ draw: (CGContext) -> Void) throws -> [UInt8] {
        let width = Int(canvas.width), height = Int(canvas.height)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        draw(context)
        return Array(Data(bytes: try XCTUnwrap(context.data), count: width * height * 4))
    }

    private func painted(_ mark: PlatformFormulaMark) throws -> (box: CGRect, alpha: UInt8) {
        let drawing = PlatformFormulaDrawing(font: try font(), size: canvas, marks: [mark])
        let pixels = try bitmap { drawing.draw(in: $0, color: color.cgColor) }
        let width = Int(canvas.width), height = Int(canvas.height)
        var box = CGRect.null
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 0 {
                box = box.union(CGRect(x: x, y: height - 1 - y, width: 1, height: 1))
            }
        }
        return (box, stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }.max() ?? 0)
    }

    private func assertEqual(_ box: CGRect, _ expected: CGRect, line: UInt = #line) {
        for (edge, wanted) in [(box.minX, expected.minX), (box.maxX, expected.maxX), (box.minY, expected.minY), (box.maxY, expected.maxY)] {
            XCTAssertEqual(edge, wanted, accuracy: 1.5, "\(box) is not \(expected)", line: line)
        }
    }

    func testAFontFileIsLoadedOnceAndAMissingFileIsNoFont() throws {
        let fonts = MacFormulaFonts(), lock = NSLock()
        var loaded: [PlatformFormulaFont?] = []
        DispatchQueue.concurrentPerform(iterations: 12) { _ in
            let font = fonts.font(contentsOf: Self.file)
            lock.withLock { loaded.append(font) }
        }
        XCTAssertTrue(loaded.allSatisfy { $0 != nil && $0 === loaded[0] })
        XCTAssertEqual(try font().unitsPerEm, 1000)
        XCTAssertNil(MacFormulaFonts().font(contentsOf: Self.file.appendingPathExtension("missing")))
        XCTAssertNil(MacFormulaFonts().font(contentsOf: URL(fileURLWithPath: #filePath)))
    }

    func testAGlyphIsFoundByItsNameAndItsCharacter() throws {
        let font = try font(), glyph = font.glyph(named: "summation")
        XCTAssertNotEqual(glyph, 0)
        XCTAssertEqual(font.name(of: glyph), "summation")
        XCTAssertEqual(font.glyph(for: "\u{2211}"), glyph)
        XCTAssertEqual(font.glyph(for: "("), font.glyph(named: "parenleft"))
        XCTAssertEqual(font.name(of: font.glyph(for: "\u{1D465}")), "u1D465")
    }

    func testAMissingGlyphIsZero() throws {
        let font = try font()
        XCTAssertEqual(font.glyph(named: "no such glyph"), 0)
        XCTAssertEqual(font.glyph(for: "\u{6F22}"), 0)
        XCTAssertEqual(font.glyph(for: "\u{1F600}"), 0)
        XCTAssertEqual(font.name(of: .max), "")
    }

    func testMetricsAreTheFontValuesAtTheSize() throws {
        let font = try font(), glyph = font.glyph(named: "parenleft")
        for size in [CGFloat(10), 25] {
            for metrics in [font.metrics(of: glyph, size: size), font.metrics(of: "(", size: size)] {
                let expected = CGRect(x: 0.101 * size, y: -0.248 * size, width: 0.231 * size, height: 0.996 * size)
                XCTAssertEqual(metrics.advance, 0.389 * size, accuracy: 0.001)
                XCTAssertEqual(metrics.bounds.minX, expected.minX, accuracy: 0.001)
                XCTAssertEqual(metrics.bounds.minY, expected.minY, accuracy: 0.001)
                XCTAssertEqual(metrics.bounds.width, expected.width, accuracy: 0.001)
                XCTAssertEqual(metrics.bounds.height, expected.height, accuracy: 0.001)
            }
            XCTAssertEqual(font.metrics(of: "((", size: size).advance, 0.778 * size, accuracy: 0.001)
        }
    }

    func testEveryMarkPaintsAtItsOwnPlace() throws {
        let paren = try font().glyph(named: "parenleft")
        assertEqual(try painted(.glyphs([paren], offsets: [.zero], size: 20, stretch: 1, at: CGPoint(x: 10, y: 10))).box,
                    CGRect(x: 12.0, y: 5.0, width: 4.6, height: 19.9))
        assertEqual(try painted(.glyphs([paren, paren], offsets: [.zero, CGPoint(x: 0, y: 12)], size: 20, stretch: 3, at: CGPoint(x: 10, y: 8))).box,
                    CGRect(x: 16.1, y: 3.0, width: 13.9, height: 31.9))
        assertEqual(try painted(.text("((", size: 20, at: CGPoint(x: 3, y: 6), origin: CGPoint(x: 7, y: 4))).box, CGRect(x: 12.0, y: 5.0, width: 12.4, height: 19.9))
        let from = CGPoint(x: 20, y: 20), to = CGPoint(x: 40, y: 20)
        assertEqual(try painted(.line(from: from, to: to, thickness: 8, round: false)).box, CGRect(x: 20, y: 16, width: 20, height: 8))
        assertEqual(try painted(.line(from: from, to: to, thickness: 8, round: true)).box, CGRect(x: 16, y: 16, width: 28, height: 8))
    }

    func testAnEmojiMovesWithItsListAsOnePicture() throws {
        let font = try font(), at = CGPoint(x: 2.3, y: 1.4)
        for origin in [CGPoint(x: 5.45, y: 9.3), CGPoint(x: 11.7, y: 6.55), CGPoint(x: 17.25, y: 12.8)] {
            let moved = PlatformFormulaDrawing(font: font, size: canvas, marks: [.text("\u{1F44D}", size: 13, at: at, origin: origin)])
            let still = PlatformFormulaDrawing(font: font, size: canvas, marks: [.text("\u{1F44D}", size: 13, at: at, origin: .zero)])
            let expected = try bitmap { context in
                context.translateBy(x: origin.x, y: origin.y)
                still.draw(in: context, color: color.cgColor)
            }
            XCTAssertTrue(try bitmap { moved.draw(in: $0, color: color.cgColor) } == expected, "\(origin)")
        }
    }

    func testEveryMarkKeepsAHalfTransparentColor() throws {
        let block = CGPoint(x: 10, y: 10)
        for mark in [PlatformFormulaMark.glyphs([try font().glyph(named: "summation")], offsets: [.zero], size: 24, stretch: 1, at: block),
                     .text("\u{2211}", size: 24, at: .zero, origin: block), .line(from: block, to: CGPoint(x: 40, y: 10), thickness: 6, round: false)] {
            XCTAssertEqual(try painted(mark).alpha, 128, "\(mark)")
        }
    }

    func testAnImageDrawsTheSamePixelsOnEveryThread() throws {
        let font = try font()
        let marks: [PlatformFormulaMark] = [.glyphs([font.glyph(named: "radical")], offsets: [.zero], size: 24, stretch: 1, at: CGPoint(x: 5, y: 12)),
                                            .text("x+1", size: 13, at: .zero, origin: CGPoint(x: 26, y: 12)), .line(from: CGPoint(x: 26, y: 30), to: CGPoint(x: 55, y: 30), thickness: 0.8, round: true)]
        let drawing = PlatformFormulaDrawing(font: font, size: canvas, marks: marks)
        let expected = try bitmap { drawing.draw(in: $0, color: color.cgColor) }
        XCTAssertEqual(drawing.image(color: color).size, canvas)
        let lock = NSLock()
        var results: [[UInt8]] = []
        DispatchQueue.concurrentPerform(iterations: 24) { index in
            _ = font.metrics(of: "x", size: CGFloat(index + 1))
            let pixels = try? bitmap { context in
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                drawing.image(color: color).draw(in: CGRect(origin: .zero, size: canvas))
                NSGraphicsContext.restoreGraphicsState()
            }
            lock.withLock { results.append(pixels ?? []) }
        }
        XCTAssertEqual(results.count, 24)
        XCTAssertTrue(results.allSatisfy { $0 == expected })
    }
}
