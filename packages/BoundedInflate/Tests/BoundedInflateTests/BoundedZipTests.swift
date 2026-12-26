import BoundedInflate
import Foundation
import XCTest

final class BoundedZipTests: XCTestCase {
    func testCrc32MatchesStandardVectorsAndSlices() {
        XCTAssertEqual(BoundedInflate.crc32(Data()), 0)
        let text = Data("123456789".utf8)
        XCTAssertEqual(BoundedInflate.crc32(text), 0xcbf4_3926)
        let padded = Data([0, 1, 2]) + text + Data([3, 4])
        XCTAssertEqual(BoundedInflate.crc32(padded[3 ..< 12]), 0xcbf4_3926)
        XCTAssertEqual(BoundedInflate.crc32(Data(repeating: 0x61, count: 64)), 0x89b4_6555)
    }

    func testStoreReadCommentAndSliceRoundTrip() throws {
        let a = Data("hello".utf8), b = Data(repeating: 0x42, count: 128)
        var archive = try BoundedZip.store([("a.txt", a), ("sub/b.bin", b)])
        let comment = Data([0x50, 0x4b, 0x05, 0x06, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 99, 0])
        archive[archive.endIndex - 2] = UInt8(comment.count)
        archive.append(comment)
        let slice = (Data(repeating: 9, count: 13) + archive + Data([7]))[13 ..< (13 + archive.count)]
        let entries = try BoundedZip.directory(slice, maxArchiveBytes: 4096, maxEntries: 8)
        XCTAssertEqual(entries.map(\.name), ["a.txt", "sub/b.bin"])
        XCTAssertEqual(try BoundedZip.read(entries[0], from: slice), a)
        let second = try BoundedZip.read(entries[1], from: slice)
        XCTAssertEqual(second, b)
        XCTAssertEqual(second.startIndex, 0)
    }

    func testRejectsHeaderMismatchDuplicatesUnsupportedAndLimits() throws {
        let data = Data("payload".utf8)
        let valid = try BoundedZip.store([("a.txt", data)])
        let entry = try XCTUnwrap(try BoundedZip.directory(valid, maxArchiveBytes: 4096, maxEntries: 8).first)
        XCTAssertThrowsError(try BoundedZip.store([("a.txt", data)], limit: valid.count - 1)) { XCTAssertEqual($0 as? BoundedZip.Failure, .sizeLimit) }
        var badFlags = [UInt8](valid); badFlags[6] ^= 1
        XCTAssertThrowsError(try BoundedZip.read(entry, from: Data(badFlags))) { XCTAssertEqual($0 as? BoundedZip.Failure, .malformed) }
        var badMethod = [UInt8](valid); badMethod[8] = 8
        XCTAssertThrowsError(try BoundedZip.read(entry, from: Data(badMethod))) { XCTAssertEqual($0 as? BoundedZip.Failure, .malformed) }
        let duplicate = try BoundedZip.store([("a.txt", data), ("a.txt", data)])
        XCTAssertThrowsError(try BoundedZip.directory(duplicate, maxArchiveBytes: 4096, maxEntries: 8)) { XCTAssertEqual($0 as? BoundedZip.Failure, .unexpectedEntry("a.txt")) }
        var multiDisk = [UInt8](valid); multiDisk[multiDisk.count - 18] = 1
        XCTAssertThrowsError(try BoundedZip.directory(multiDisk, maxArchiveBytes: 4096, maxEntries: 8)) { XCTAssertEqual($0 as? BoundedZip.Failure, .malformed) }
        var badUtf8 = [UInt8](valid); badUtf8[valid.count - 22 - 5] = 0xff
        XCTAssertThrowsError(try BoundedZip.directory(badUtf8, maxArchiveBytes: 4096, maxEntries: 8)) { XCTAssertEqual($0 as? BoundedZip.Failure, .malformed) }
    }
}
