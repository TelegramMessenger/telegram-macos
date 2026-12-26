import Foundation
@testable import InstantPageRendering
import LoomUI
import PlatformServices
import TelegramCore
import XCTest

final class InstantPageFormulaTests: XCTestCase {
    private func texts(_ items: [InstantPageV2LaidOutItem]) -> [InstantPageTextItem] {
        items.compactMap { if case let .text(item) = $0 { item.textItem } else { nil } }
    }

    private func check(_ formula: InstantPageMathRenderResult, line: UInt = #line) throws {
        let image = try XCTUnwrap(formula.image.cgImage, line: line)
        XCTAssertEqual(formula.image.size, formula.size, line: line)
        XCTAssertGreaterThan(formula.ascent, 0, line: line)
        let pixels = try XCTUnwrap(Platform.current.image(image)?.pixels(width: image.width, height: image.height, colorSpace: .sRGB)?.premultipliedRGBA, line: line)
        let ink = stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 128 }.count
        XCTAssertGreaterThan(ink, 20, line: line)
        XCTAssertLessThan(ink, pixels.count / 8, line: line)
    }

    func testAnArticleDrawsItsFormulas() throws {
        let items = instantPageTestLayout([.paragraph(.concat([.plain("Energy is "), .formula(latex: "E = mc^2"), .plain(".")])), .formula(latex: "\\frac{a + b}{c}")]).items
        let inline = texts(items).flatMap(\.lines).flatMap(\.formulaItems)
        XCTAssertEqual(inline.count, 1)
        try inline.forEach { try check($0.attachment.rendered) }
        let own = items.compactMap { if case let .formula(item) = $0 { item } else { nil } }
        XCTAssertEqual(own.count, 1)
        try own.forEach { try check($0.attachment.rendered) }
    }

    func testAFormulaThatCannotBeReadStaysText() {
        let items = instantPageTestLayout([.paragraph(.formula(latex: "\\frac{a")), .formula(latex: "\\nothing{b}")]).items
        XCTAssertEqual(texts(items).map(\.text.string), ["\\frac{a", "\\nothing{b}"])
        XCTAssertTrue(texts(items).flatMap(\.lines).flatMap(\.formulaItems).isEmpty)
    }
}
