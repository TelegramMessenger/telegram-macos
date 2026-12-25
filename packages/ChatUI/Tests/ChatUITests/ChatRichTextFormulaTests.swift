import Foundation
import InputDataUI
import InstantPageRendering
import LoomCore
import LoomUI
import XCTest
@testable import ChatUI

@available(macOS 12, *)
final class ChatRichTextFormulaTests: XCTestCase {
    private var previousHooks: InstantPageRenderHooks?

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        previousHooks = InstantPageRenderHooks.shared
        InstantPageRenderHooks.install(InstantPageRenderHooks(renderMath: { latex, _, textColor, _, _ in
            guard latex != "bad" else { return nil }
            let size = CGSize(width: 30, height: 18)
            var drawing = LoomPictureDrawing(size: size)
            drawing.fill(drawing.bounds, textColor.cgColor)
            return InstantPageMathRenderResult(image: LoomImage(drawing.image()!, size: size), size: size, width: size.width, ascent: 14, descent: 4)
        }))
    }

    override func tearDown() {
        if let previousHooks {
            InstantPageRenderHooks.install(previousHooks)
        }
        super.tearDown()
    }

    func testFormulaSizeIsTheNaturalRenderOrNil() {
        XCTAssertEqual(ChatLoomScreens.formulaSize("E=mc^2"), .list([.double(30), .double(18)]))
        XCTAssertEqual(ChatLoomScreens.formulaSize("bad"), .null)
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
        XCTAssertNil(images("richTextFormula:text:bad"))
        XCTAssertNil(images("richTextFormula:E=mc^2"))
    }

    private func maxAlpha(_ image: LoomPixelImage) throws -> CGFloat {
        let pixels = ChatDecorationProbe.pixels(image)
        return CGFloat(try XCTUnwrap(stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }.max())) / 255
    }
}
