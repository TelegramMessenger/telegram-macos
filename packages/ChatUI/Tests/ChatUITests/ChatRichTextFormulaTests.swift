import AppKit
import InputDataUI
import InstantPageRendering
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
            let image = NSImage(size: size, flipped: false) { rect in
                textColor.nsColor.setFill()
                rect.fill()
                return true
            }
            return InstantPageMathRenderResult(image: LoomImage(image), size: size, width: size.width, ascent: 14, descent: 4)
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
        XCTAssertEqual(maxAlpha(ink), 1, accuracy: 0.01)
        XCTAssertEqual(maxAlpha(ghost), 0.35, accuracy: 0.02)
        XCTAssertNil(images("richTextFormula:text:bad"))
        XCTAssertNil(images("richTextFormula:E=mc^2"))
    }

    private func maxAlpha(_ image: CGImage) -> CGFloat {
        let bitmap = NSBitmapImageRep(cgImage: image)
        var alpha: CGFloat = 0
        for y in 0 ..< bitmap.pixelsHigh {
            for x in 0 ..< bitmap.pixelsWide {
                alpha = max(alpha, bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0)
            }
        }
        return alpha
    }
}
