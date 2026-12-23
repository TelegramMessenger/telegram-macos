import PlatformServices
import XCTest

final class PathWithSingleSlashesTests: XCTestCase {
    func testReceivedNamesWithRepeatedSlashesHaveAnExtension() {
        let names = [
            "a//é": "", "a///日": "", "///a//": "", "a///a//": "", "a//é.日//": "日", "a.b///🦋": "",
            "a//Отчёт.pdf": "pdf", "//.é": "", "a//..é": "é", "archive.tar.gz////": "gz", "//": "",
        ]
        for (name, ext) in names {
            XCTAssertEqual(name.pathWithSingleSlashes.pathExtension, ext, name)
        }
        XCTAssertEqual("///a//é///".pathWithSingleSlashes, "/a/é/")
    }

    func testOtherNamesStayAsTheyAre() {
        for name in ["", "/", "/é/", "a/b.c", "a/ /b", "C:\\\\a:/b", "/\u{301}/a"] {
            XCTAssertEqual(name.pathWithSingleSlashes as String, name)
        }
    }
}
