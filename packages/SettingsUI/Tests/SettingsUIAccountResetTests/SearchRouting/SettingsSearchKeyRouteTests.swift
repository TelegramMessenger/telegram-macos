import XCTest
@testable import SettingsUI

final class SettingsSearchKeyRouteTests: XCTestCase {
    func testRouteDependsOnlyOnFocusAndKey() {
        XCTAssertEqual(SettingsSearchKeyRoute.keys, [.Escape, .Return, .LeftArrow, .RightArrow])
        XCTAssertEqual(SettingsSearchKeyRoute.keys.map { SettingsSearchKeyRoute($0, isFocused: true) }, [.dismiss, .submit, .editor, .editor])
        XCTAssertEqual(SettingsSearchKeyRoute(.UpArrow, isFocused: true), .rejected)
        for key in SettingsSearchKeyRoute.keys {
            XCTAssertEqual(SettingsSearchKeyRoute(key, isFocused: false), .rejected, "\(key)")
        }
    }
}
