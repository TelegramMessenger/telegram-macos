import Foundation
import InputDataUI
import InstantPageRendering
import LoomCore
import LoomUI
import XCTest
@testable import ChatUI

@available(macOS 12, *)
final class ChatRichTextFormulaTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testFormulaSizeIsTheNaturalRenderOrNil() throws {
        let size = try XCTUnwrap(instantPageMathAttachmentForAuthoring(latex: "E=mc^2", fontSize: 24, textColor: .white, mode: .block)).rendered.size
        XCTAssertGreaterThan(size.width, size.height)
        XCTAssertEqual(ChatLoomScreens.formulaSize("E=mc^2"), .list([.double(Double(size.width)), .double(Double(size.height))]))
        XCTAssertEqual(ChatLoomScreens.formulaSize("\\frac{a"), .null)
    }

    func testFormulaImageDrawsTheInkTheDocumentNames() throws {
        let environment = ChatLoomScreens.formulaEnvironment(LoomUIEnvironment(overrideTrust: .untrusted) {
            LoomUIContext(theme: .light, localize: { $0 })
        })
        let images = try XCTUnwrap(environment.refresh().theme.images)
        let ink = try XCTUnwrap(images("richTextFormula:text:E=mc^2"))
        let ghost = try XCTUnwrap(images("richTextFormula:secondary@0.35:E=mc^2"))
        XCTAssertEqual(ink.width, ghost.width)
        XCTAssertEqual(ink.height, ghost.height)
        XCTAssertEqual(try maxAlpha(ink), 1, accuracy: 0.01)
        XCTAssertEqual(try maxAlpha(ghost), 0.35, accuracy: 0.02)
        XCTAssertNil(images("richTextFormula:text:\\frac{a"))
        XCTAssertNil(images("richTextFormula:E=mc^2"))
    }

    private func maxAlpha(_ image: LoomPixelImage) throws -> CGFloat {
        let pixels = ChatDecorationProbe.pixels(image)
        return CGFloat(try XCTUnwrap(stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }.max())) / 255
    }
}
