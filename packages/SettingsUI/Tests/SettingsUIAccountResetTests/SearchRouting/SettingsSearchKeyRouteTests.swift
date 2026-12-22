import XCTest
@testable import SettingsUI

final class SettingsSearchKeyRouteTests: XCTestCase {
    func testRouteDependsOnlyOnFocusAndKey() {
        XCTAssertEqual(SettingsSearchKeyRoute.keys, [.Escape, .LeftArrow, .RightArrow])
        XCTAssertEqual(SettingsSearchKeyRoute(.Escape, isFocused: true), .dismiss)
        XCTAssertEqual(SettingsSearchKeyRoute(.LeftArrow, isFocused: true), .editor)
        XCTAssertEqual(SettingsSearchKeyRoute(.RightArrow, isFocused: true), .editor)
        XCTAssertEqual(SettingsSearchKeyRoute(.UpArrow, isFocused: true), .rejected)
        for key in SettingsSearchKeyRoute.keys {
            XCTAssertEqual(SettingsSearchKeyRoute(key, isFocused: false), .rejected, "\(key)")
        }
    }
}
