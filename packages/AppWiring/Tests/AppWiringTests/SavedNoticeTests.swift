import AppWiring
import FeatureNavigation
import InputDataUI
import LoomUI
import PlatformServices
import XCTest

final class SavedNoticeTests: WiringTestCase {
    func testASavedFileShowsTheNoticeOfTheActiveAccount() throws {
        watch("gallery.save")
        let context = try account()
        AppHooks.install { context }
        FeatureFilePanelsHooks.showSavedPathSuccess("/tmp/saved.pdf", window)
        XCTAssertEqual(OpenedScreen.opened.map(\.id), ["gallery.save"])
        XCTAssertEqual(OpenedScreen.opened.first?.state["kind"], .string("file"))
        XCTAssertTrue(OpenedScreen.opened.allSatisfy { $0.account === context })
    }

    func testWithoutAnAccountNoNoticeIsShown() {
        watch("gallery.save")
        AppHooks.install { nil }
        FeatureFilePanelsHooks.showSavedPathSuccess("/tmp/saved.pdf", window)
        XCTAssertEqual(OpenedScreen.opened.map(\.id), [])
    }

    func testASavedFileShowsTheNoticeInItsWindowAndFallsBackAfterItCloses() throws {
        let context = try account()
        let source = PortableWindow(size: window.frame.size), windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        AppHooks.install { context }
        windows.update(source) { $0.isOrderedIn = true }
        FeatureFilePanelsHooks.showSavedPathSuccess("/tmp/saved.pdf", source)
        XCTAssertTrue(LoomDocumentModal.presented.last?.presentingWindow === source)
        windows.update(source) { $0.isOrderedIn = false }
        FeatureFilePanelsHooks.showSavedPathSuccess("/tmp/saved.pdf", source)
        XCTAssertTrue(LoomDocumentModal.presented.last?.presentingWindow === window)
    }
}
