import AccountTestSupport
import Foundation
import InAppSettings
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import WebAppState

final class WebAppPermissionsStateTests: XCTestCase {
    private var folder: URL!
    private var engine: TelegramEngine!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("web-app-permissions-\(UUID().uuidString)")
        engine = TelegramEngine(account: try OfflineAccount.open(at: folder.path).account)
    }

    override func tearDown() {
        engine = nil
        OfflineAccount.removeAccountDirectory(folder)
    }

    private func entry(_ id: Int64) -> EngineCodableEntry? {
        let key = EngineDataBuffer(length: 8)
        key.setInt64(0, value: id)
        guard case let .value(entry) = outcome(engine.data.get(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.webAppPermissionsState, id: key))) else { return nil }
        return entry
    }

    private func update(_ id: Int64, _ change: @escaping (WebAppPermissionsState?) -> WebAppPermissionsState?) {
        _ = outcome(updateWebAppPermissionsStateInteractively(postbox: engine.account.postbox, peerId: personId(id), change))
    }

    func testPermissionsOfABotAreKeptInTheDatabase() {
        update(1) { .init(location: .init(isRequested: true, isAllowed: true), emojiStatus: $0?.emojiStatus) }
        update(1) { .init(location: $0?.location, emojiStatus: .init(isRequested: true)) }
        let state = entry(1)?.get(WebAppPermissionsState.self)
        XCTAssertEqual(state?.location?.isAllowed, true)
        XCTAssertEqual(state?.emojiStatus?.isRequested, true)
        XCTAssertNil(entry(2))
        update(1) { _ in nil }
        XCTAssertNil(entry(1))
    }

    func testACancelledChangeIsNotWritten() {
        let release = DispatchSemaphore(value: 0)
        _ = engine.account.postbox.transaction { _ in release.wait() }.start()
        let disposable = updateWebAppPermissionsStateInteractively(postbox: engine.account.postbox, peerId: personId(1)) { _ in .init(location: nil, emojiStatus: .init(isRequested: true)) }.start()
        disposable.dispose()
        release.signal()
        XCTAssertNil(entry(1))
    }
}
