import XCTest
import IOSurface
import SQLite3
import BoundedMemory
import DocumentNative
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentNativeHelperTests: XCTestCase {
    func testCrashLaneMarksOnlyValidBoardWords() throws {
        let board = try XCTUnwrap(DocumentLimits.makeBoard())
        let word = try XCTUnwrap(DocumentLimits.boardWord(board))
        XCTAssertEqual(document_crash_enter_lane(2, board as IOSurfaceRef, 0), 0)
        XCTAssertEqual(document_crash_enter_lane(-1, board as IOSurfaceRef, 0), 0)
        for offset in [2, board.allocationSize, board.allocationSize - 2, Int.max] {
            let previous = document_crash_enter_lane(0, board as IOSurfaceRef, offset)
            document_crash_mark_active()
            document_crash_leave_lane(0, previous)
            XCTAssertEqual(word.value, 0)
        }
        let previous = document_crash_enter_lane(0, board as IOSurfaceRef, 0)
        document_crash_mark_active()
        document_crash_leave_lane(0, previous)
        XCTAssertEqual(word.value, 2)
        word.value = 0
        let cleared = document_crash_enter_lane(0, nil, 0)
        document_crash_mark_active()
        document_crash_leave_lane(0, cleared)
        XCTAssertEqual(word.value, 0)
    }

    func testBoardWordRejectsForeignSurfaces() throws {
        let surface = try XCTUnwrap(DocumentLimits.makeSurface(width: 16, height: 16))
        XCTAssertNil(DocumentLimits.boardWord(surface))
        XCTAssertNil(DocumentMarker(surface))
        let board = try XCTUnwrap(DocumentLimits.makeBoard())
        XCTAssertEqual(DocumentLimits.boardWord(board)?.value, 0)
        XCTAssertTrue(DocumentLimits.mapIntoProcess(board))
    }

    func testAlternateSignalStackRejectsAnEmptySize() {
        XCTAssertFalse(document_crash_prepare_thread(0))
        XCTAssertTrue(document_crash_prepare_thread(DocumentCrashMarker.alternateStackSize))
        XCTAssertTrue(document_crash_prepare_thread(DocumentCrashMarker.alternateStackSize))
    }

    func testSQLiteBindCopiesTheWholeKey() throws {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(":memory:", &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(database, "SELECT length(?1), hex(?1), typeof(?1)", -1, &statement, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        for (key, length, hex, type) in [(Data([0xde, 0xad, 0xbe, 0xef]), 4, "DEADBEEF", "blob"), (Data(), 0, "", "null")] {
            var storage: Data? = key
            XCTAssertEqual(document_sqlite_bind_data(try XCTUnwrap(statement), 1, try XCTUnwrap(storage) as CFData), SQLITE_OK)
            storage = nil
            XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
            XCTAssertEqual(Int(sqlite3_column_int(statement, 0)), length)
            XCTAssertEqual(String(cString: sqlite3_column_text(statement, 1)), hex)
            XCTAssertEqual(String(cString: sqlite3_column_text(statement, 2)), type)
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
    }

    func testImageExtensionLookup() {
        XCTAssertTrue(document_extension_is_image("png" as CFString))
        XCTAssertTrue(document_extension_is_image("JPEG" as CFString))
        XCTAssertFalse(document_extension_is_image("txt" as CFString))
        XCTAssertFalse(document_extension_is_image("" as CFString))
    }
}
