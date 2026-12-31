import AppWiring
import Foundation
import InstantPageRendering
import LoomApp; import LoomCore
import LoomDesktop
import LoomUI
import PlatformServices
import XCTest

final class FormulaTextTests: XCTestCase {
    private func ink(_ image: LoomPixelImage) -> [[Int]] {
        let rows = (0..<image.height).map { y in (0..<image.width).map { Int(image.pixels[y * image.bytesPerRow + $0 * 4 + 3]) } }
        let high = rows.indices.filter { rows[$0].contains { $0 > 64 } }, wide = (0..<image.width).filter { x in rows.contains { $0[x] > 64 } }
        guard let top = high.first, let bottom = high.last, let left = wide.first, let right = wide.last else { return [] }
        return rows[top...bottom].map { Array($0[left...right]) }
    }

    private func difference(_ one: [[Int]], _ other: [[Int]]) -> Double {
        func level(_ rows: [[Int]], _ x: Int, _ y: Int) -> Int { rows.indices.contains(y) && rows[y].indices.contains(x) ? rows[y][x] : 0 }
        var apart = 0, whole = 0
        for y in 0..<max(one.count, other.count) {
            for x in 0..<max(one.first?.count ?? 0, other.first?.count ?? 0) {
                let levels = (level(one, x, y), level(other, x, y))
                apart += abs(levels.0 - levels.1)
                whole += max(levels.0, levels.1)
            }
        }
        return whole == 0 ? 1 : Double(apart) / Double(whole)
    }

    func testWordsInAFormulaLookLikeTheSameWordsInAMessage() throws {
        let pictures = try LoomHostPictures(size: CGSize(width: 100, height: 100), title: "Formulas")
        defer { withExtendedLifetime(pictures) {} }
        AppHooks.installTexts()
        func formula(_ words: String) throws -> [[Int]] {
            ink(try XCTUnwrap(instantPageMathImageForAuthoring(latex: "\\text{\(words)}", fontSize: 40 / 1.12, color: .black, mode: .inline), words))
        }
        func message(_ words: String) throws -> [[Int]] {
            let label = LoomCoreTextBackend.Label(words, font: .systemFont(ofSize: 40), color: .black), size = CGSize(width: label.size.width + 40, height: label.size.height + 40)
            return ink(try XCTUnwrap(LoomRaster.text(size: size, scale: System.backingScale) { label.draw(at: CGPoint(x: 20, y: 20)) }, words))
        }
        let words = ["\u{5E9}\u{5DC}\u{5D5}\u{5DD} \u{5E2}\u{5D5}\u{5DC}\u{5DD}", "\u{5E9}\u{5DC}\u{5D5}\u{5DD} 25 abc", "abc \u{5E9}\u{5DC}\u{5D5}\u{5DD}",
                     "\u{645}\u{633}\u{627}\u{62D}\u{629} \u{627}\u{644}\u{62F}\u{627}\u{626}\u{631}\u{629} (25)", "\u{43F}\u{43B}\u{43E}\u{449}\u{430}\u{434}\u{44C}"]
        for text in words {
            let shown = try formula(text), same = difference(shown, try message(text)), turned = difference(shown, try message(String(text.reversed())))
            XCTAssertLessThan(same, 0.15, text)
            XCTAssertGreaterThan(turned, 0.4, text)
        }
    }

    func testEmojiAndTextKeepTheirColorsInBothThemes() throws {
        let pictures = try LoomHostPictures(size: CGSize(width: 100, height: 100), title: "Formulas")
        defer { withExtendedLifetime(pictures) {} }
        AppHooks.installTexts()
        let font = LoomFont.systemFont(ofSize: 40)
        let colored = LoomTextShapers.current.clusters(of: "😀", style: LoomClusterStyle(font: font)).contains(where: \.hasColor)
        let done = expectation(description: "Article layout")
        DispatchQueue.global().async {
            defer { done.fulfill() }
            for words in ["ok 😀", "שלום 😀 עולם"] {
                for (color, ink) in [(LoomColor.black, UInt8(0)), (.white, 255)] {
                    guard let image = instantPageMathImageForAuthoring(latex: "\\text{\(words)}", fontSize: 40 / 1.12, color: color, mode: .inline) else { return XCTFail(words) }
                    let bytes = image.pixels
                    let solid = stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0 + 3] == 255 }
                    XCTAssertTrue(solid.contains { bytes[$0] == ink && bytes[$0 + 1] == ink && bytes[$0 + 2] == ink }, words)
                    XCTAssertEqual(solid.filter { bytes[$0 + 2] > bytes[$0] }.count > 20, colored, words)
                }
            }
        }
        wait(for: [done], timeout: 10)
    }
}
