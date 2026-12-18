import AppKit
import ColorPalette
import LoomNative
import XCTest

final class SearchClearLayoutTests: XCTestCase {
    func testClearButtonCentersOnTheBackingPixelGrid() {
        _ = NSApplication.shared
        let originalScale = System.backingScale
        defer { System.updateScaleFactor(originalScale) }

        let cases: [(height: CGFloat, scale: CGFloat, expectedY: CGFloat)] = [
            (30, 1, 9), (30, 2, 8.5),
            (40, 1, 14), (40, 2, 13.5)
        ]
        for (height, scale, expectedY) in cases {
            System.updateScaleFactor(scale)
            let search = testImage(CGSize(width: 12 * scale, height: 12 * scale))
            let clear = testImage(CGSize(width: 13 * scale, height: 13 * scale))
            let detachedField = SearchView(frame: NSRect(x: 0, y: 0, width: 300, height: height))
            detachedField.searchTheme = SearchTheme(.clear, search, clear, { "Search" }, .black, .gray)
            detachedField.setString("test")
            detachedField.updateClearVisibility(true)
            detachedField.updateLayout(size: detachedField.bounds.size, transition: .immediate)

            XCTAssertEqual(detachedField.rightAccessory.frame, NSRect(x: 277, y: expectedY, width: 13, height: 13),
                           "Field height \(height) pt at \(scale)×")
        }
    }
}
