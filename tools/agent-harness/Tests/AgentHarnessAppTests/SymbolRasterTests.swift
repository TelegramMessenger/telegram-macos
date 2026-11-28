import XCTest
import AppKit
import TGUIKit
@testable import AgentHarnessApp

@MainActor
final class SymbolRasterTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
    }

    func testASymbolIsDrawnAtTheScaleTheInterfaceAssumesOnAnyScreen() throws {
        for (name, size) in [("magnifyingglass", CGFloat(13)), ("chevron.right", 10), ("info.circle.fill", 16)] {
            let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
            let symbol = try XCTUnwrap(NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration))
            let image = try XCTUnwrap(symbol.raster)
            XCTAssertEqual(CGFloat(image.width), symbol.size.width * System.backingScale, accuracy: 1, name)
            XCTAssertEqual(CGFloat(image.height), symbol.size.height * System.backingScale, accuracy: 1, name)
            XCTAssertEqual(image.backingSize.width, symbol.size.width, accuracy: 0.5, name)
            XCTAssertEqual(image.backingSize.height, symbol.size.height, accuracy: 0.5, name)
        }
    }

    func testARowMarkKeepsItsPointSize() throws {
        let icon = try XCTUnwrap(SettingsTheme.mark("checkmark.circle.fill", .systemGreen))
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        let symbol = try XCTUnwrap(NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(configuration))
        XCTAssertEqual(icon.backingSize.width, symbol.size.width, accuracy: 0.5)
    }
}
