@_spi(Testing) import AccountTestSupport
import InputDataUI
import LoomCore
import LoomTelegramAPI
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import XCTest
@testable import NewsUI

final class NewsAppActionsTests: XCTestCase {
    func testNewsSettingsRoutesKeepTheirAccountRequirements() {
        let routes = ["": true, ".hidden": true, ".language": true, ".interests": false, ".folders": false]
        for (suffix, needsAccount) in routes {
            let id = "news.settings" + suffix
            XCTAssertEqual(LoomScreenRegistry.entry(id)?.header.requiresAccount, needsAccount)
        }
        XCTAssertTrue(NSClassFromString("NewsUI.NewsSettingsPage") is LoomBoundLibrary.Type)
    }

    func testNewsSettingsPageSelfHostedReadsAndWrites() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { OfflineAccount.removeAccountDirectory(folder) }
        let account = try OfflineAccount.open(at: folder.path).account
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in true }
        let backend = LoomAppDataAccountBackend(engine: TelegramEngine(account: account), hooks: LoomAppDataAccountHooks(visibility: .single(visibility)))
        let page = try XCTUnwrap(NewsSettingsPage(LoomScreenArguments()))
        let call = LoomCall(trust: .app) { _, _ in }

        func observeOnce(_ op: LoomAppDataRead, _ args: [Value] = []) throws -> Value? {
            let request = try XCTUnwrap(LoomReadRequest(op, args))
            var result: Value?
            let ready = expectation(description: op.rawValue)
            let stop = try XCTUnwrap(page.observe(request, call, backend) {
                result = $0.value
                ready.fulfill()
            })
            wait(for: [ready], timeout: 5)
            stop()
            return result
        }

        XCTAssertNil(page.observe(try XCTUnwrap(LoomReadRequest(.billing, [])), call, backend) { _ in })
        XCTAssertNil(page.observe(try XCTUnwrap(LoomReadRequest(.newsView, [])), call, backend) { _ in })
        XCTAssertFalse(page.perform(try XCTUnwrap(LoomActionRequest(.setNewsView, [0])), call, backend))

        XCTAssertEqual(try observeOnce(.newsSettings), .record(["excludeArchive": false, "filterIds": .list([]), "openAdded": false, "forYouTranslateToLanguage": .null, "forYouDoNotTranslateLanguages": .list([])]))
        XCTAssertEqual(try observeOnce(.newsInterests), .null)
        let hiddenReq = try XCTUnwrap(LoomReadRequest(.newsHiddenChannels, [["query": "", "offset": "", "attempt": 3]]))
        try XCTUnwrap(page.observe(hiddenReq, call, backend) { _ in })()

        for write in [
            try XCTUnwrap(LoomWriteRequest(.refreshNewsInterests, [])),
            try XCTUnwrap(LoomWriteRequest(.setNewsTranslation, ["de", ["en"]])),
            try XCTUnwrap(LoomWriteRequest(.setNewsInterests, [[1, 2]])),
        ] {
            let token = LoomCallToken { _ in }
            XCTAssertTrue(page.write(write, LoomCall(token: token) { _, _ in }, backend))
            token.cancel()
        }

        XCTAssertFalse(page.write(try XCTUnwrap(LoomWriteRequest(.setNewsArchive, [true])), call, backend))
        XCTAssertFalse(page.write(try XCTUnwrap(LoomWriteRequest(.setNewsFolders, [[1]])), call, backend))
        XCTAssertFalse(page.write(try XCTUnwrap(LoomWriteRequest(.setNewsChannelHidden, [10, false])), call, backend))
        XCTAssertFalse(page.write(try XCTUnwrap(LoomWriteRequest(.fulfilStarsSubscription, ["sub-1"])), call, backend))
    }

    override func tearDown() {
        AppActions.unregister(.newsMakePostContent)
        super.tearDown()
    }

    func testNewsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(EngineRawMessage, CGFloat, CGFloat, (EngineMessage.Id, EngineFeedAction) -> Void, (EnginePeer.Id, EngineMessage.Id?) -> Void), NewsNativePostContent?>.newsMakePostContent.name, "news.makePostContent")
        AppActions.register(.newsMakePostContent) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.newsMakePostContent))
    }
}
