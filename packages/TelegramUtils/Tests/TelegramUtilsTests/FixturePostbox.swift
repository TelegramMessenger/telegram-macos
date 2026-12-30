@_spi(Testing) import AccountTestSupport
import Foundation
import SwiftSignalKit
@_spi(Testing) import TelegramCore
import XCTest

extension XCTestCase {
    func openFixturePostbox() throws -> EngineTestDatabase {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock {
            for _ in 0 ..< 200 where FileManager.default.fileExists(atPath: root.path) {
                if (try? FileManager.default.removeItem(at: root)) == nil { Thread.sleep(forTimeInterval: 0.01) }
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        }
        return try OfflineAccount.database(at: root.path)
    }

    func awaitSignal<T>(_ signal: Signal<T, NoError>) -> T? {
        let done = expectation(description: "signal")
        var value: T?
        let request = (signal |> deliverOnMainQueue).start(next: { value = $0 }, completed: { done.fulfill() })
        wait(for: [done], timeout: 10)
        request.dispose()
        return value
    }
}
