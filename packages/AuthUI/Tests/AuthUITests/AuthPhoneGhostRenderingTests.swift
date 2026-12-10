import AppKit
import XCTest
import TGUIKit
@testable import PhoneInputComponents

final class AuthPhoneGhostRenderingTests: XCTestCase {
    private final class Backdrop: NSView {
        let color: NSColor

        init(frame: NSRect, color: NSColor) {
            self.color = color
            super.init(frame: frame)
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            color.setFill()
            dirtyRect.fill()
        }
    }

    private final class SmoothedText: NSView {
        let text: NSAttributedString
        let smooth: Bool

        init(frame: NSRect, text: NSAttributedString, smooth: Bool) {
            self.text = text
            self.smooth = smooth
            super.init(frame: frame)
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.setAllowsFontSmoothing(smooth)
            context.setShouldSmoothFonts(smooth)
            text.draw(at: .zero)
        }
    }

    private let background = NSColor(deviceRed: 0.1, green: 0.1, blue: 0.1, alpha: 1)

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func ghostText(_ string: String, hidden: Int = 0) -> NSAttributedString {
        let text = NSMutableAttributedString(string: string, attributes: [
            .font: NSFont.code(.title),
            .foregroundColor: NSColor(deviceRed: 0.7, green: 0.7, blue: 0.7, alpha: 1),
        ])
        if hidden > 0 {
            text.addAttribute(.foregroundColor, value: NSColor.clear, range: NSRange(location: 0, length: hidden))
        }
        return text
    }

    private func ink(of content: (NSRect) -> NSView, scale: Int) throws -> Double {
        let bounds = NSRect(x: 0, y: 0, width: 220, height: 30)
        let backdrop = Backdrop(frame: bounds, color: background)
        backdrop.addSubview(content(NSRect(x: 2, y: 2, width: 216, height: 22)))
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width) * scale, pixelsHigh: Int(bounds.height) * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = bounds.size
        backdrop.cacheDisplay(in: bounds, to: rep)
        let corner = try XCTUnwrap(rep.colorAt(x: 0, y: 0)?.usingColorSpace(.deviceRGB))
        var total = 0.0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                let color = try XCTUnwrap(rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                total += abs(Double(color.redComponent) - Double(corner.redComponent))
            }
        }
        return total
    }

    private func ghost(_ text: NSAttributedString) -> (NSRect) -> NSView {
        { frame in
            let view = AuthPhoneGhostView(frame: frame)
            view.text = text
            return view
        }
    }

    private func reference(_ text: NSAttributedString, smooth: Bool) -> (NSRect) -> NSView {
        { SmoothedText(frame: $0, text: text, smooth: smooth) }
    }

    func testThePlaceholderGhostIsDrawnWithoutFontSmoothingOnARetinaBacking() throws {
        let text = ghostText("phone number")
        let ghostInk = try ink(of: ghost(text), scale: 2)
        let unsmoothedInk = try ink(of: reference(text, smooth: false), scale: 2)
        let smoothedInk = try ink(of: reference(text, smooth: true), scale: 2)
        XCTAssertGreaterThan(unsmoothedInk, 0)
        try XCTSkipUnless(smoothedInk > unsmoothedInk * 1.1)
        XCTAssertEqual(ghostInk, unsmoothedInk, accuracy: unsmoothedInk * 0.005)
    }

    func testThePatternGhostIsDrawnWithoutFontSmoothingOnARetinaBacking() throws {
        let text = ghostText("--- --- ----", hidden: 2)
        let ghostInk = try ink(of: ghost(text), scale: 2)
        let unsmoothedInk = try ink(of: reference(text, smooth: false), scale: 2)
        XCTAssertGreaterThan(unsmoothedInk, 0)
        XCTAssertEqual(ghostInk, unsmoothedInk, accuracy: unsmoothedInk * 0.005)
    }

    func testTheGhostKeepsFontSmoothingOnAOneXBacking() throws {
        let text = ghostText("phone number")
        let ghostInk = try ink(of: ghost(text), scale: 1)
        let smoothedInk = try ink(of: reference(text, smooth: true), scale: 1)
        let unsmoothedInk = try ink(of: reference(text, smooth: false), scale: 1)
        XCTAssertGreaterThan(smoothedInk, 0)
        try XCTSkipUnless(smoothedInk > unsmoothedInk * 1.05)
        XCTAssertEqual(ghostInk, smoothedInk, accuracy: smoothedInk * 0.005)
    }

    func testTheHiddenPrefixOfTheGhostDrawsNothing() throws {
        let text = ghostText("--- --- ----", hidden: 12)
        XCTAssertEqual(try ink(of: ghost(text), scale: 2), 0, accuracy: 0.001)
    }

    func testTheGhostNeverTakesClicksAndIsNotAnAccessibilityElement() {
        let view = AuthPhoneGhostView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        XCTAssertNil(view.hitTest(NSPoint(x: 10, y: 10)))
        XCTAssertFalse(view.isAccessibilityElement())
    }
}
