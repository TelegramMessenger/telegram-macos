import BuildConfig
import XCTest

final class LocalWipeTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("wipe-\(UUID().uuidString)", isDirectory: true)

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: root.appendingPathComponent("account-1/db"), withIntermediateDirectories: true) }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func entries() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() }

    func testAWipeKeepsTheLockThatTheAppHolds() throws {
        for name in ["lock", ".tempkeyEncrypted.v2", "account-1/db/db_sqlite"] { try Data([1]).write(to: root.appendingPathComponent(name)) }
        XCTAssertEqual(performPendingLocalWipe(rootPath: root.path, keeping: ["lock"], deleteDeviceKey: { _ in XCTFail("Nothing is erased without a request"); return false }), .notPending)
        XCTAssertTrue(writeLocalWipeMarker(rootPath: root.path))
        XCTAssertTrue(shredLocalDatabaseKey(rootPath: root.path, deleteDeviceKey: { _ in true }))
        XCTAssertEqual(try entries(), [localWipeMarkerName, "account-1", "lock"])
        XCTAssertEqual(performPendingLocalWipe(rootPath: root.path, keeping: ["lock"], deleteDeviceKey: { _ in false }), .wiped(deviceKeyDeleted: false))
        XCTAssertEqual(removeLocalWipeLeftovers(rootPath: root.path), 0)
        XCTAssertEqual(try entries(), ["lock"])
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("lock")), Data([1]))
    }
}
