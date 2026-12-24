import PlatformServices
import XCTest

final class PathWithSingleSlashesTests: XCTestCase {
    func testReceivedNamesWithRepeatedSlashesHaveAnExtension() {
        let names = [
            "a//é": "", "a///日": "", "///a//": "", "a///a//": "", "a//é.日//": "日", "a.b///🦋": "",
            "a//Отчёт.pdf": "pdf", "//.é": "", "archive.tar.gz////": "gz", "//": "",
        ]
        for (name, ext) in names {
            XCTAssertEqual(name.pathWithSingleSlashes.pathExtension, ext, name)
        }
        XCTAssertEqual("///a//é///".pathWithSingleSlashes, "/a/é/")
        XCTAssertEqual("a//é.日//".pathWithSingleSlashes.deletingPathExtension, "a/é")
        XCTAssertEqual("a\\\\é.pdf".pathWithSingleSlashes.pathExtension, "pdf")
    }

    func testOtherNamesStayAsTheyAre() {
        for name in ["", "/", "/é/", "a/b.c", "a/ /b", "C:\\a:/b", "/\u{301}/a"] {
            XCTAssertEqual(name.pathWithSingleSlashes as String, name)
        }
    }
}
