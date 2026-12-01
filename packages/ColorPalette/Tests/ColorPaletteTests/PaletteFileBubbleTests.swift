import XCTest
import AppKit
@testable import ColorPalette

final class PaletteFileBubbleTests: XCTestCase {
    func testThePaletteFileKeepsTheOutgoingBubbleGradient() {
        let colors = [NSColor(srgbRed: 0.6, green: 0.1, blue: 0.2, alpha: 1), NSColor(srgbRed: 0.2, green: 0.1, blue: 0.6, alpha: 1)]
        let palette = nightAccentPalette.withAccentColor(PaletteAccentColor(NSColor(srgbRed: 0.9, green: 0.3, blue: 0.4, alpha: 1), colors))
        let line = palette.toString.split(separator: "\n").first { $0.hasPrefix("bubbleBackground_outgoing = ") }
        XCTAssertNotNil(line, "theme files and exports carry the user's own bubble colors, which are a list, not a single color")
        XCTAssertEqual(line.map { String($0.dropFirst("bubbleBackground_outgoing = ".count)).split(separator: ",").count }, palette.bubbleBackground_outgoing.count)
        XCTAssertEqual(line.map { String($0.dropFirst("bubbleBackground_outgoing = ".count)).split(separator: ",").map(String.init) }, palette.bubbleBackground_outgoing.map { $0.hexString.lowercased() })
    }
}
