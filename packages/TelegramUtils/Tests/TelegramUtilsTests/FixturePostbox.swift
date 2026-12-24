import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

extension XCTestCase {
    func openFixturePostbox() throws -> Postbox {
        initializeAccountManagement()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock {
            for _ in 0 ..< 200 where FileManager.default.fileExists(atPath: root.path) {
                if (try? FileManager.default.removeItem(at: root)) == nil { Thread.sleep(forTimeInterval: 0.01) }
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        }
        let encryption = ValueBoxEncryptionParameters(
            forceEncryptionIfNoSet: false,
            key: try XCTUnwrap(ValueBoxEncryptionParameters.Key(data: Data(repeating: 7, count: 32))),
            salt: try XCTUnwrap(ValueBoxEncryptionParameters.Salt(data: Data(repeating: 9, count: 16)))
        )
        let opened = expectation(description: "Opened fixture storage")
        var storage: Postbox?
        let setup = (openPostbox(basePath: root.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> deliverOnMainQueue).start(next: { result in
                if case let .postbox(postbox) = result {
                    storage = postbox
                    opened.fulfill()
                }
            })
        addTeardownBlock { setup.dispose() }
        wait(for: [opened], timeout: 10)
        let postbox = try XCTUnwrap(storage)
        let indexed = expectation(description: "Opened fixture storage indexes")
        let indexes = (combineLatest(postbox.mediaBox.storageBox.totalSize(), postbox.mediaBox.cacheStorageBox.totalSize()) |> take(1)).start(completed: { indexed.fulfill() })
        addTeardownBlock { indexes.dispose() }
        wait(for: [indexed], timeout: 10)
        return postbox
    }
}
