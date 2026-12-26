import AccountTestSupport
import Foundation
import Postbox
import XCTest

extension XCTestCase {
    func openFixturePostbox() throws -> Postbox {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock {
            for _ in 0 ..< 200 where FileManager.default.fileExists(atPath: root.path) {
                if (try? FileManager.default.removeItem(at: root)) == nil { Thread.sleep(forTimeInterval: 0.01) }
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        }
        return try OfflineAccount.database(at: root.path)
    }
}
