import Foundation
import XCTest
@testable import LoomUpdates

final class LoomArchiveMemoryTests: XCTestCase {
    func testScreenAndSourceNamesKeepSeparateAlphabetsAndBoundaries() {
        let common = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"
        for scalar in (0...127).compactMap(UnicodeScalar.init) {
            let character = Character(scalar)
            let name = "a\(character)b"
            XCTAssertEqual(LoomUpdateFormat.isValidScreenId(name), common.contains(character), "ASCII \(scalar.value)")
            XCTAssertEqual(LoomUpdateFormat.isSafeSourcePath(name), (common + "+/").contains(character), "ASCII \(scalar.value)")
        }
        for name in ["", ".hidden", "é", "a\u{301}", "a\r\nb", "x／y", "a🐈b"] {
            XCTAssertFalse(LoomUpdateFormat.isValidScreenId(name))
            XCTAssertFalse(LoomUpdateFormat.isSafeSourcePath(name))
        }
        for name in ["components", "a..b", "chat.default", "a+b"] {
            XCTAssertFalse(LoomUpdateFormat.isValidScreenId(name))
            XCTAssertTrue(LoomUpdateFormat.isSafeSourcePath(name))
        }
        for path in ["/a", "a/", "a//b", "a/.", "a/../b", "a/.hidden", "a/b/.c"] {
            XCTAssertFalse(LoomUpdateFormat.isSafeSourcePath(path))
        }
        let id = String(repeating: "X", count: 96)
        let path = String(repeating: "A+/", count: 79) + "b.c"
        XCTAssertTrue(LoomUpdateFormat.isValidScreenId(id))
        XCTAssertFalse(LoomUpdateFormat.isValidScreenId(id + "a"))
        XCTAssertTrue(LoomUpdateFormat.isSafeSourcePath(path))
        XCTAssertFalse(LoomUpdateFormat.isSafeSourcePath(path + "z"))
        XCTAssertTrue(LoomUpdateFormat.isValidScreenId("a.default."))
        XCTAssertTrue(LoomUpdateArchive.isAllowedName(id + ".loomb"))
        XCTAssertTrue(LoomUpdateArchive.isAllowedSourceName("sources/" + path))
    }

    func testUpdateHashesKeepLowercaseAndLeadingZeros() {
        XCTAssertEqual(LoomUpdateFormat.sha256(Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        let bytes = Data("xabc".utf8).dropFirst()
        XCTAssertEqual(LoomUpdateFormat.sha256(bytes), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
