import XCTest
import TGUIKit
import ColorPalette
@testable import LoomUI
@testable import ChatListUI

final class ChatListSearchFieldTests: XCTestCase {
    func testTheLoomFieldFillsTheContainerAfterLayout() {
        let field = ChatListSearchField(frame: NSMakeRect(10, 0, 0, 0))
        XCTAssertFalse(field.searchView is SearchView)
        field.frame = NSMakeRect(10, 0, 280, 30)
        XCTAssertEqual(field.searchView.frame, NSMakeRect(0, 0, 280, 30))
        field.updateLayout(size: NSMakeSize(300, 30), transition: .immediate)
        XCTAssertEqual(field.searchView.frame, NSMakeRect(0, 0, 300, 30))
    }

    func testTheFieldReportsQueryAndFocusThroughLoom() {
        let field = ChatListSearchField(frame: NSMakeRect(0, 0, 280, 30))
        field.setString("hello")
        XCTAssertEqual(field.query, "hello")
        XCTAssertFalse(field.isEmpty)
        field.change(state: .Focus, false)
        XCTAssertEqual(field.state, .Focus)
        field.cancelSearch()
        XCTAssertEqual(field.query, "")
        field.cancel(false)
        XCTAssertEqual(field.state, .None)
    }

    private func glyph(pixels: Int) -> CGImage {
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let unit = CGFloat(pixels) / 12
        context.setStrokeColor(NSColor(white: 0.62, alpha: 1).cgColor)
        context.setLineWidth(1.4 * unit)
        context.strokeEllipse(in: CGRect(x: 1 * unit, y: 4 * unit, width: 6.5 * unit, height: 6.5 * unit))
        context.move(to: CGPoint(x: 6.2 * unit, y: 5 * unit))
        context.addLine(to: CGPoint(x: 11 * unit, y: 0.6 * unit))
        context.strokePath()
        return context.makeImage()!
    }

    private func searchTheme(pixels: Int) -> SearchTheme {
        let image = glyph(pixels: pixels)
        return SearchTheme(NSColor(white: 0.12, alpha: 1), image, image, { "Search (\u{2318}K)" }, .white, NSColor(white: 0.62, alpha: 1))
    }

    private func iconSize(pixels: Int, scale: CGFloat) -> NSSize {
        let style = ChatListSearchField.style(searchTheme(pixels: pixels), imageScale: scale)
        XCTAssertEqual(style.imageScale, scale)
        let view = LoomSearchView(frame: NSMakeRect(0, 0, 280, 30), style: style)
        XCTAssertEqual(view.clear.frame.size, view.icon.frame.size)
        return view.icon.frame.size
    }

    func testTheMagnifierKeepsItsPointSizeAtEveryBackingScale() {
        XCTAssertEqual(iconSize(pixels: 12, scale: 1), NSMakeSize(12, 12))
        XCTAssertEqual(iconSize(pixels: 24, scale: 2), NSMakeSize(12, 12))
    }
}
