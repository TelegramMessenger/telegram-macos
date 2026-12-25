import LoomUI
@testable import TelegramStart
import XCTest

final class NamedIconsTests: XCTestCase {
    func testTheNamesOfTheDocumentsGiveTheirPicturesInThisApp() {
        let before = LoomImageNames.named
        defer { LoomImageNames.named = before }
        LoomImageNames.named = { LoomImage(named: $0) }
        XCTAssertNil(LoomImageNames.named("Icon_Quote"), "the test starts without the app's pictures")
        StartTheme.install { .standart }
        for name in ["Icon_Quote", "Icon_Small_Chevron_Down", "Icon_Rating_Crown"] {
            XCTAssertNotNil(LoomImageNames.named(name), name)
        }
        XCTAssertNil(LoomImageNames.named("Icon_Not_In_The_App"))
    }
}
