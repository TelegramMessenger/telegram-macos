import Foundation
import XCTest
@testable import AssistantStudio

final class StudioItemTests: XCTestCase {
    func testInstalledHistory() throws {
        var item = StudioItem(id: "assistant.demo", name: "Old", versions: [], removed: true)
        XCTAssertNil(item.defaultRollbackVersion)
        for i in 1...31 {
            let version = StudioItem.Version(version: "1.0.\(i)", date: Date(timeIntervalSince1970: Double(i)),
                                             summary: "Build \(i)", grants: ["read"], digest: "digest-\(i)")
            XCTAssertEqual(item.recordInstall(version, name: "Demo"), i == 31 ? ["1.0.1"] : [])
            XCTAssertEqual(item.current, version)
            XCTAssertEqual(item.defaultRollbackVersion, i == 1 ? nil : "1.0.\(i - 1)")
        }
        XCTAssertEqual(item.name, "Demo")
        XCTAssertFalse(item.removed)
        XCTAssertEqual(item.versions.map(\.version), (2...31).map { "1.0.\($0)" })
        XCTAssertNil(item.version(named: "1.0.1"))
        XCTAssertEqual(item.version(named: "1.0.2")?.digest, "digest-2")
        item.removed = true
        XCTAssertEqual(item.defaultRollbackVersion, "1.0.31")
        XCTAssertEqual(try JSONDecoder().decode(StudioItem.self, from: JSONEncoder().encode(item)), item)
    }
}
