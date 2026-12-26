import AppWiring
import FeatureNavigation
import Foundation
import LoomCore
import XCTest

final class SavedNoticeTests: WiringTestCase {
    func testASavedFileShowsTheNoticeOfTheActiveAccount() throws {
        watch("gallery.save")
        let context = try account()
        AppHooks.install { context }
        FeatureFilePanelsHooks.showSavedPathSuccess("/tmp/saved.pdf")
        XCTAssertEqual(OpenedScreen.opened.map(\.id), ["gallery.save"])
        XCTAssertEqual(OpenedScreen.opened.first?.state["kind"], .string("file"))
        XCTAssertTrue(OpenedScreen.opened.allSatisfy { $0.account === context })
    }

    func testWithoutAnAccountNoNoticeIsShown() {
        watch("gallery.save")
        AppHooks.install { nil }
        FeatureFilePanelsHooks.showSavedPathSuccess("/tmp/saved.pdf")
        XCTAssertEqual(OpenedScreen.opened.map(\.id), [])
    }
}
