import XCTest
import FeatureNavigation
import InputDataUI
import LoomCore
import TelegramContext
@testable import StoriesUI

final class StoriesLoomScreensTests: XCTestCase {
    private let screenIds = [
        "stories.stealthmode",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.featurePreloadStoryMedia)
        AppActions.unregister(.featureShowStoryCreator)
        AppActions.unregister(.featureMakeStoryFoundListController)
        AppActions.unregister(.featurePushMyStories)
        AppActions.unregister(.featurePushArchivedStories)
        super.tearDown()
    }

    func testRegisterPopulatesStoriesScreensWithBundledDocuments() throws {
        StoriesLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
        XCTAssertTrue(AppActions.isRegistered(.featurePreloadStoryMedia))
        XCTAssertTrue(AppActions.isRegistered(.featureShowStoryCreator))
        XCTAssertTrue(AppActions.isRegistered(.featureMakeStoryFoundListController))
        XCTAssertTrue(AppActions.isRegistered(.featurePushMyStories))
        XCTAssertTrue(AppActions.isRegistered(.featurePushArchivedStories))
    }
}
