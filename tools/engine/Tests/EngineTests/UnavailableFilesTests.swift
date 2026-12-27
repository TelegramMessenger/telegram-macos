import Foundation
@testable import Postbox
import sqlcipher
import SwiftSignalKit
@testable import TelegramCore
#if os(Windows)
import WinSDK
#endif
import XCTest

final class UnavailableFilesTests: FolderTests {
    func testSettingsAreSavedAndLookedUpUnderOneKey() {
        for key in [PreferencesKeys.secureBotStorageState, PreferencesKeys.serverSuggestionInfo] {
            (0 ..< 1000).map { _ in ValueBoxKey(length: 12) }.forEach { $0.setInt64(4, value: -1) }
            XCTAssertEqual(key().getInt64(4), 0)
        }
    }

    private func usage(_ name: String = "usage") -> MTNetworkUsageManager {
        MTNetworkUsageManager(info: .init(filePath: root.path + "/" + name, incomingWWANKey: 0, outgoingWWANKey: 1, incomingOtherKey: 2, outgoingOtherKey: 3))
    }

    func testTrafficIsCounted() throws {
        XCTAssertEqual(awaited(usage("missing/usage").currentStats(forKeys: [0, 1], reset: [], set: [:])), [0: 0, 1: 0])
        let file = root.appendingPathComponent("usage"), usage = usage()
        try Data([0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01, 0x34, 0x12]).write(to: file)
        for total in [Int64(0), 700, 1400] {
            if total > 0 { usage.addIncomingBytes(700, interface: .wifi) }
            XCTAssertEqual(awaited(usage.currentStats(forKeys: [0, 1, 2, 3], reset: [], set: [:])), [0: 0x0102030405060708, 1: 0x1234, 2: total, 3: 0])
        }
        XCTAssertEqual(awaited(usage.currentStats(forKeys: [0, 2, 3], reset: [0], set: [3: 99])), [0: 0, 2: 1400, 3: 99])
        XCTAssertEqual(try Data(contentsOf: file).subdata(in: 16 ..< 24), Data([0x78, 0x05, 0, 0, 0, 0, 0, 0]))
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
    func testTrafficDoesNotDoubleCloseItsHandle() {
        if IsDebuggerPresent() {
            XCTAssertEqual(awaited(usage().currentStats(forKeys: [0], reset: [], set: [:])), [0: 0])
            return
        }
        var command = Array("\"\(CommandLine.arguments[0])\" EngineTests.UnavailableFilesTests/testTrafficDoesNotDoubleCloseItsHandle".utf16) + [0]
        var startup = STARTUPINFOW(), process = PROCESS_INFORMATION(), event = DEBUG_EVENT(), exitCode: DWORD = 1
        startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        startup.dwFlags = DWORD(STARTF_USESTDHANDLES)
        XCTAssertTrue(CreateProcessW(nil, &command, nil, nil, false, DWORD(DEBUG_ONLY_THIS_PROCESS | CREATE_NO_WINDOW), nil, nil, &startup, &process))
        defer {
            CloseHandle(process.hThread)
            CloseHandle(process.hProcess)
        }
        while WaitForDebugEvent(&event, 30_000) {
            var reply = DWORD(DBG_CONTINUE)
            switch Int32(event.dwDebugEventCode) {
            case EXCEPTION_DEBUG_EVENT where event.u.Exception.ExceptionRecord.ExceptionCode != 0x8000_0003: reply = DWORD(DBG_EXCEPTION_NOT_HANDLED)
            case CREATE_PROCESS_DEBUG_EVENT: _ = event.u.CreateProcessInfo.hFile.map(CloseHandle)
            case LOAD_DLL_DEBUG_EVENT: _ = event.u.LoadDll.hFile.map(CloseHandle)
            case EXIT_PROCESS_DEBUG_EVENT: exitCode = event.u.ExitProcess.dwExitCode
            default: break
            }
            ContinueDebugEvent(event.dwProcessId, event.dwThreadId, reply)
            if event.dwDebugEventCode == DWORD(EXIT_PROCESS_DEBUG_EVENT) { break }
        }
        XCTAssertEqual(exitCode, 0)
    }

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
