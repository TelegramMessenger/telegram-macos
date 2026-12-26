import Foundation
@testable import Postbox
import sqlcipher
import SwiftSignalKit
@testable import TelegramCore
#if os(Windows)
import WinSDK
#endif
import XCTest

final class UnavailableFilesTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("unavailable-files-" + UUID().uuidString)

    override func setUpWithError() throws {
        _ = testLogs
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    func testTrafficIsCounted() {
        let usage = MTNetworkUsageManager(info: .init(filePath: root.path + "/usage", incomingWWANKey: 0, outgoingWWANKey: 1, incomingOtherKey: 2, outgoingOtherKey: 3))
        for total in [Int64(700), 1400] {
            usage.addIncomingBytes(700, interface: .wifi)
            XCTAssertEqual(awaited(usage.currentStats(forKeys: [0, 1, 2, 3], reset: [], set: [:])), [0: 0, 1: 0, 2: total, 3: 0])
        }
    }

    func testADamagedDatabaseIsReplacedAtTheStart() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("db"), withIntermediateDirectories: true)
        try Data(repeating: 7, count: 1 << 16).write(to: root.appendingPathComponent("db/db_sqlite"))
        XCTAssertNotNil(testPostbox(root))
    }

    func testADatabaseFoundDamagedInTheMiddleOfAStatementIsRemoved() throws {
        let path = root.path + "/db_sqlite", database = try XCTUnwrap(Database(path, readOnly: false))
        XCTAssertTrue(database.execute("PRAGMA journal_mode=WAL; CREATE TABLE t (id INTEGER); INSERT INTO t VALUES (1), (2)"))
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(database.handle, "SELECT id FROM t", -1, &statement, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        SqliteValueBox.removeDatabaseFiles(databasePath: path, closing: database.handle)
        database.handle = nil
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["db_sqlite-guard"])
    }

    #if os(Windows)
    func testAccountsSurviveAStartWhileAnotherProgramHoldsTheirFile() throws {
        let account = awaited(accounts().transaction { $0.createRecord([]) }), kept = try Data(contentsOf: root.appendingPathComponent("atomic-state"))
        try holdForAMoment("atomic-state", sharing: FILE_SHARE_WRITE | FILE_SHARE_DELETE)
        let fresh = Atomic<Bool?>(value: nil)
        XCTAssertEqual(awaited(accounts { _ = fresh.swap($0) }.transaction { $0.getRecords().map(\.id) }), account.map { [$0] })
        XCTAssertEqual(fresh.with { $0 }, false)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("atomic-state")), kept)
    }

    func testChangesWaitForAFileAnotherProgramHolds() throws {
        let manager = accounts(), tokens = [Data([1, 2, 3])]
        _ = awaited(manager.transaction { $0.setStoredLoginTokens(tokens) })
        try holdForAMoment("login-tokens")
        XCTAssertEqual(awaited(manager.transaction { $0.getStoredLoginTokens() }), tokens)
        _ = awaited(manager.transaction { $0.createRecord([]) })
        try holdForAMoment("atomic-state")
        _ = awaited(manager.transaction { $0.createRecord([]) })
        XCTAssertEqual(awaited(accounts().transaction { $0.getRecords().count }), 2)
    }

    func testADatabaseAnotherProgramHoldsIsNotTakenForDamaged() throws {
        try Data().write(to: root.appendingPathComponent("db_sqlite"))
        let holder = try hold("db_sqlite")
        defer { CloseHandle(holder) }
        guard case let .failure(error) = Database.open(root.path + "/db_sqlite", readOnly: false) else { return XCTFail("the file is held") }
        for _ in 0 ... SqliteValueBox.openFailureWipeThreshold {
            XCTAssertFalse(SqliteValueBox.shouldWipeAfterOpenFailure(databasePath: root.path + "/db_sqlite", systemErrno: error.systemErrno))
        }
    }

    private func accounts(prepare: @escaping (Bool) -> Void = { _ in }) -> AccountManager<TelegramAccountManagerTypes> {
        AccountManager(basePath: root.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true,
                       accessChallenge: .init(prepare: prepare, resolve: { current, _ in current }, finishInitialization: {}))
    }

    private func hold(_ name: String, sharing: Int32 = 0) throws -> HANDLE {
        let handle = CreateFileW(Array(root.appendingPathComponent(name).path.utf16) + [0], GENERIC_READ, DWORD(sharing), nil, DWORD(OPEN_EXISTING), 0, nil)
        return try XCTUnwrap(handle == INVALID_HANDLE_VALUE ? nil : handle)
    }

    private func holdForAMoment(_ name: String, sharing: Int32 = 0) throws {
        let holder = try hold(name, sharing: sharing)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { CloseHandle(holder) }
    }
    #endif
}
