import XCTest
import AppKit
@testable import ColorPalette

final class AccessibilityHueTests: XCTestCase {
    private func key(_ hex: UInt32) -> String {
        return NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1).accessibilityHueKey
    }

    func testDrawingPresetsHaveDistinctNames() {
        XCTAssertEqual(key(0xFF453A), "VoiceOver.Color.Red")
        XCTAssertEqual(key(0xFF8A00), "VoiceOver.Color.Orange")
        XCTAssertEqual(key(0xFFD60A), "VoiceOver.Color.Yellow")
        XCTAssertEqual(key(0x34C759), "VoiceOver.Color.Green")
        XCTAssertEqual(key(0x63E6E2), "VoiceOver.Color.Cyan")
        XCTAssertEqual(key(0x0A84FF), "VoiceOver.Color.Blue")
        XCTAssertEqual(key(0xBF5AF2), "VoiceOver.Color.Violet")
        XCTAssertEqual(key(0xFFFFFF), "VoiceOver.Color.White")
    }

    func testCommonOrangesAreNotYellow() {
        XCTAssertEqual(key(0xFF9500), "VoiceOver.Color.Orange")
        XCTAssertEqual(key(0xFFA500), "VoiceOver.Color.Orange")
        XCTAssertEqual(key(0xFFCC00), "VoiceOver.Color.Yellow")
    }
}
