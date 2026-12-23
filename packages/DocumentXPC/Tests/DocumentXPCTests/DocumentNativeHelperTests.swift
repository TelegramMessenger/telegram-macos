import XCTest
import Foundation
import SQLite3
import BoundedMemory
import DocumentNative
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentNativeHelperTests: XCTestCase {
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
