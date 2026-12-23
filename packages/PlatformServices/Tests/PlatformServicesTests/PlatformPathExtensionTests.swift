import Foundation
@testable import PlatformServices
import XCTest

final class PlatformPathExtensionTests: XCTestCase {
    func testRepeatedSlashesAndUnicodeDoNotCrash() {
        let cases: [(String, String)] = [
            ("a//é", ""),
            ("a///a//", ""),
            ("a///é//", ""),
            ("é//é", ""),
            ("//a//é", ""),
            ("a//é.txt", "txt"),
            ("a//b.é", "é"),
            ("a//e\u{0301}", ""),
            ("a///a\u{0301}//", ""),
            ("a//😀", ""),
            ("a///😀//", ""),
            ("a//🇯🇵//", ""),
            ("a//é//b//é.png", "png"),
            ("a//é//b//é.png///", "png"),
            ("a//é.tar.gz", "gz"),
            ("a//é/.hidden", ""),
            ("a//é/..hidden", "hidden"),
            ("a//é/..", ""),
            ("a//é/.", ""),
            ("///é", ""),
            ("a\u{0301}//é", ""),
            ("a.b//é", ""),
            ("a/b/c//", "")
        ]
        for (input, expected) in cases {
            XCTAssertEqual(input.portablePathExtension, expected, input)
        }
    }

    func testStandardCasesMatchNSStringPathExtension() {
        let cases: [(String, String)] = [
            ("", ""),
            ("/", ""),
            ("///", ""),
            (".", ""),
            ("..", ""),
            (".gitignore", ""),
            ("/.hidden", ""),
            (".a.b", "b"),
            ("..a", "a"),
            ("..a.txt", "txt"),
            ("foo", ""),
            ("foo.", ""),
            ("foo..", ""),
            ("foo.txt", "txt"),
            ("foo.txt/", "txt"),
            ("foo.txt///", "txt"),
            ("a.tar.gz", "gz"),
            ("a.b/c", ""),
            ("a.b/.c", ""),
            ("a/b.png", "png"),
            ("a/b.c/d", ""),
            ("a/.", ""),
            ("a/..", ""),
            ("a/", ""),
            ("a.é", "é"),
            ("a.txt ", "txt ")
        ]
        for (input, expected) in cases {
            XCTAssertEqual(input.portablePathExtension, expected, input)
            XCTAssertEqual(input.portablePathExtension, (input as NSString).pathExtension, input)
        }
    }

    func testPortableAppendingPathExtension() {
        XCTAssertEqual("clip".portableAppendingPathExtension("mp4"), "clip.mp4")
        XCTAssertEqual("a//é".portableAppendingPathExtension("mp4"), "a//é.mp4")
        XCTAssertEqual("a///a//".portableAppendingPathExtension("mp4"), "a///a.mp4")
        XCTAssertEqual("foo.txt/".portableAppendingPathExtension("mp4"), "foo.txt.mp4")
        XCTAssertNil("".portableAppendingPathExtension("mp4"))
        XCTAssertNil("/".portableAppendingPathExtension("mp4"))
        XCTAssertNil("///".portableAppendingPathExtension("mp4"))
        XCTAssertNil("clip".portableAppendingPathExtension(""))
        XCTAssertNil("clip".portableAppendingPathExtension("a/b"))
        XCTAssertEqual("a///a//".portableAppendingPathExtension("mp4")?.portablePathExtension, "mp4")
    }

    func testBackslashSeparatesComponentsOnlyOnWindows() {
        let windows: Set<Unicode.Scalar> = ["/", "\\"]
        let cases = [
            ("C:\\Users\\john.doe\\cache\\document-2-123", ""),
            ("C:\\Users\\john.doe\\model.STL", "STL"),
            ("C:/Users\\john.doe/a.tar.gz\\", "gz"),
            ("C:\\", ""),
            ("folder\\.hidden", ""),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(input.pathExtension(separators: windows), expected, input)
        }
        XCTAssertEqual("notes\\a.b\\c".pathExtension(separators: ["/"]), "b\\c")
        XCTAssertEqual("C:\\clips\\one\\".appendingPathExtension("mp4", separators: windows), "C:\\clips\\one.mp4")
        XCTAssertNil("clip".appendingPathExtension("a\\b", separators: windows))
        #if os(Windows)
        XCTAssertEqual(cases.map(\.0.portablePathExtension), cases.map(\.1))
        #endif
    }
}
