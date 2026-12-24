import Foundation
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import WebAppState

final class WebAppPermissionsStateTests: XCTestCase {
    private var folder: URL!
    private var postbox: Postbox!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("web-app-permissions-\(UUID().uuidString)")
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 1, count: 32))!, salt: .init(data: Data(repeating: 2, count: 16))!)
        let opened = openPostbox(basePath: folder.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0,
                                 isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<Postbox, NoError> in if case let .postbox(postbox) = result { return .single(postbox) } else { return .complete() } }
        guard case let .value(postbox) = outcome(opened |> take(1)) else { return XCTFail("no database") }
        self.postbox = postbox
    }

    override func tearDown() {
        if let box = postbox?.mediaBox { for storage in [box.storageBox, box.cacheStorageBox] { _ = outcome(storage.totalSize() |> take(1)) } }
        postbox = nil
        let folder = self.folder!
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: folder) }
    }

    private func entry(_ id: Int64) -> CodableEntry? {
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: id)
        guard case let .value(entry) = outcome(postbox.transaction { $0.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: ApplicationSpecificItemCacheCollectionId.webAppPermissionsState, key: key)) }) else { return nil }
        return entry
    }

    private func update(_ id: Int64, _ change: @escaping (WebAppPermissionsState?) -> WebAppPermissionsState?) {
        _ = outcome(updateWebAppPermissionsStateInteractively(postbox: postbox, peerId: personId(id), change))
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
        let queue = Postbox.sharedQueue
        let release = DispatchSemaphore(value: 0)
        queue.async { release.wait() }
        let disposable = updateWebAppPermissionsStateInteractively(postbox: postbox, peerId: personId(1)) { _ in .init(location: nil, emojiStatus: .init(isRequested: true)) }.start()
        disposable.dispose()
        release.signal()
        XCTAssertNil(entry(1))
    }
}
