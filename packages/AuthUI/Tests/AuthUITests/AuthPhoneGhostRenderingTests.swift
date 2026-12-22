import AppKit
import XCTest
import InputDataUI
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomUI
import LoomAppKit; import Colors
@testable import AuthUI

final class AuthPhoneGhostRenderingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func hint(pattern: String?, length: Int) throws -> Element {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("Sources/AuthUI/Loom/auth.phone.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let base = LoomUIEnvironment {
            LoomUIContext(theme: .dark, localize: { $0 == "Login.phoneFieldPlaceholder" ? "phone number" : $0 })
        }
        let context = AuthPhoneFieldLoomControl.environment(base, fields: AuthPhoneFields()).context
        let data: Value = .record(["ready": .bool(true), "codeWidth": .int(24), "numberPattern": pattern.map(Value.string) ?? .null, "numberLength": .int(length)])
        let view = LoomView(document: document, context: context, initialState: ["data": data], frame: NSRect(x: 0, y: 0, width: 380, height: 600), trust: .app)
        view.updateNow()
        return try XCTUnwrap(view.element(id: "phoneHint"))
    }

    private func ink(scale: Int, draw: (CGContext) -> Void) throws -> Double {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 220 * scale, pixelsHigh: 30 * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep)).cgContext
        context.translateBy(x: 0, y: CGFloat(rep.pixelsHigh))
        context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        context.setFillColor(PlatformColor(white: 0.1, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 220, height: 30))
        context.translateBy(x: 2, y: 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(context)
        NSGraphicsContext.restoreGraphicsState()
        let background = try XCTUnwrap(rep.colorAt(x: 0, y: 0)).redComponent
        var total = 0.0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                let red = try XCTUnwrap(rep.colorAt(x: x, y: y)).redComponent
                total += abs(Double(red - background))
            }
        }
        return total
    }

    private func checkInk(_ box: TextBox, text: String, hidden: Int = 0) throws {
        let color = PlatformColor(white: 0.7, alpha: 1).nsColor
        let reference = NSMutableAttributedString(string: text, attributes: [.font: LoomFont.code(.title), .foregroundColor: color])
        if hidden > 0 {
            reference.addAttribute(.foregroundColor, value: PlatformColor.clear.nsColor, range: NSRange(location: 0, length: hidden))
        }
        for scale in 1...2 {
            let expected = try ink(scale: scale) { context in
                context.setAllowsFontSmoothing(scale == 1)
                context.setShouldSmoothFonts(scale == 1)
                reference.draw(at: .zero)
            }
            let actual = try ink(scale: scale) { context in
                box.draw(in: context, color: color.cgColor, height: box.size.height, backingScale: CGFloat(scale))
            }
            XCTAssertGreaterThan(expected, 0)
            XCTAssertEqual(actual, expected, accuracy: expected * 0.005)
        }
    }

    func testThePatternLeavesSpaceForDigitsAndUsesTheEditorsFontAndSmoothing() throws {
        let element = try hint(pattern: "XXX XXX XXXX", length: 2)
        XCTAssertEqual(element.style.text, "  - --- ----")
        let box = try XCTUnwrap(element.textLayout as? TextBox)
        XCTAssertTrue(box.smoothFonts(at: 1))
        XCTAssertFalse(box.smoothFonts(at: 2))
        let attributes = try XCTUnwrap(box.attributed(NSRange(location: 0, length: 12)))
        XCTAssertEqual(attributes.attribute(.font, at: 0, effectiveRange: nil) as? NSFont, LoomFont.code(.title) as NSFont)
        try checkInk(box, text: "--- --- ----", hidden: 2)
    }

    func testCompleteAndLongerNumbersHideTheHint() throws {
        XCTAssertEqual(try hint(pattern: "XXX XXX XXXX", length: 12).style.text, "")
        XCTAssertEqual(try hint(pattern: "XXX XXX XXXX", length: 13).style.text, "")
    }

    func testTheLocalizedPlaceholderOnlyAppearsWhenEmptyWithoutAPattern() throws {
        let element = try hint(pattern: nil, length: 0)
        XCTAssertEqual(element.style.text, "phone number")
        let box = try XCTUnwrap(element.textLayout as? TextBox)
        XCTAssertTrue(box.smoothFonts(at: 1))
        XCTAssertFalse(box.smoothFonts(at: 2))
        try checkInk(box, text: "phone number")
        XCTAssertEqual(try hint(pattern: nil, length: 1).style.text, "")
    }
}
