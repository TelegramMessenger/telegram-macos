import XCTest
import FeatureNavigation
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import CommunityUI

final class CommunityLoomScreensTests: XCTestCase {
    private let screenIds = [
        "community.intro",
        "community.add",
        "community.admins",
        "community.create",
        "community.edit",
        "community.requests",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.communitySelectChatToAdd)
        AppActions.unregister(.communitySelectAdmin)
        AppActions.unregister(.communityOpenMainApp)
        AppActions.unregister(.communityCropImage)
        AppActions.unregister(.featureShowCommunityView)
        AppActions.unregister(.featureCommunityViewSnapshot)
        super.tearDown()
    }

    func testRegisterPopulatesCommunityScreensWithBundledDocuments() throws {
        CommunityLoomScreens.register()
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
        XCTAssertTrue(AppActions.isRegistered(.featureShowCommunityView))
        XCTAssertTrue(AppActions.isRegistered(.featureCommunityViewSnapshot))
    }

    func testCommunityAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(String, [PeerId]), Signal<[PeerId], NoError>>.communitySelectChatToAdd.name, "community.selectChatToAdd")
        XCTAssertEqual(AppAction<(String, [PeerId]), Signal<[PeerId], NoError>>.communitySelectAdmin.name, "community.selectAdmin")
        XCTAssertEqual(AppAction<EnginePeer, Void>.communityOpenMainApp.name, "community.openMainApp")
        XCTAssertEqual(AppAction<(URL, (URL) -> Void, () -> Void), Void>.communityCropImage.name, "community.cropImage")
        AppActions.register(.communitySelectChatToAdd) { _, _ in .single([]) }
        AppActions.register(.communitySelectAdmin) { _, _ in .single([]) }
        AppActions.register(.communityOpenMainApp) { _, _ in }
        AppActions.register(.communityCropImage) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.communitySelectChatToAdd))
        XCTAssertTrue(AppActions.isRegistered(.communitySelectAdmin))
        XCTAssertTrue(AppActions.isRegistered(.communityOpenMainApp))
        XCTAssertTrue(AppActions.isRegistered(.communityCropImage))
    }
}
