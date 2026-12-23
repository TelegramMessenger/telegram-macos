import ClientDownloads
import XCTest

final class DownloadNameTests: XCTestCase {
    func testReceivedNamesNeverLeaveTheFolder() {
        for name in ["../../etc/passwd", "..\\..\\boot.ini", "/etc/passwd", "C:\\Windows\\win.ini", "..", ".", "", "   ", "\u{0}"] {
            for system in [DownloadName.System.windows, .other] {
                let text = DownloadName(name, system: system).text()
                XCTAssertFalse(text.contains { "/\\:\u{0}".contains($0) }, name)
                XCTAssertFalse(text.hasPrefix("."), name)
                XCTAssertFalse(text.isEmpty, name)
                XCTAssertEqual(URL(fileURLWithPath: "/downloads").appendingPathComponent(text).standardizedFileURL.deletingLastPathComponent().path, "/downloads", name)
            }
        }
    }

    func testNamesWithoutContentUseTheFallback() {
        for name in ["", "...", "///", " . "] { XCTAssertEqual(DownloadName(name, fallback: "document").text(), "document", name) }
    }

    func testForbiddenAndMisleadingCharactersAreReplaced() {
        XCTAssertEqual(DownloadName("a<b>c:d\"e/f\\g|h?i*j.txt").text(), "a_b_c_d_e_f_g_h_i_j.txt")
        XCTAssertEqual(DownloadName("line\nbreak\u{7}.txt").text(), "line_break_.txt")
        XCTAssertEqual(DownloadName("invoice\u{202e}fdp.exe").text(), "invoice_fdp.exe")
        XCTAssertEqual(DownloadName(".bashrc").text(), "_bashrc")
        for mark in ["\u{fe0f}", "\u{200d}", "\u{301}"] { XCTAssertEqual(DownloadName("." + mark + "a.txt").text().unicodeScalars.first, "_") }
        XCTAssertEqual(DownloadName("report.pdf. . ").text(), "report.pdf")
        XCTAssertEqual(DownloadName("Отчёт 👩‍💻 (итог).pdf").text(), "Отчёт 👩‍💻 (итог).pdf")
    }

    func testWindowsDeviceNamesAreEscapedOnlyThere() {
        for name in ["con", "NUL.txt", "com1.tar.gz", "LPT9.log", "COM¹", "conout$"] {
            XCTAssertEqual(DownloadName(name, system: .windows).text(), "_" + name)
            XCTAssertEqual(DownloadName(name, system: .other).text(), name)
        }
        XCTAssertEqual(DownloadName("LPT9 .log", system: .windows).text(), "_LPT9.log")
        XCTAssertEqual(DownloadName("NUL \u{301}.txt", system: .windows).text(), "_NUL.txt")
        XCTAssertEqual(DownloadName("NUL" + String(repeating: " ", count: 300) + "a.txt", system: .windows).text(), "_NUL.txt")
        for name in ["console.txt", "com10.txt", "null"] { XCTAssertEqual(DownloadName(name, system: .windows).text(), name) }
    }

    func testLongNamesFitTheFileSystemAndKeepTheirExtension() {
        for (unit, count) in [("a", 400), ("ж", 400), ("👩‍💻", 120)] {
            for system in [DownloadName.System.windows, .other] {
                let name = DownloadName(String(repeating: unit, count: count) + ".pdf", system: system)
                for text in [name.text(), name.text(12)] {
                    let length = system == .windows ? text.utf16.count : text.utf8.count
                    XCTAssertLessThanOrEqual(length, 255)
                    XCTAssertGreaterThan(length, 230)
                    XCTAssertTrue(text.hasSuffix(".pdf"))
                    XCTAssertTrue(text.dropLast(4).replacingOccurrences(of: " (12)", with: "").allSatisfy { String($0) == unit })
                }
            }
        }
    }

    func testCuttingALongNameNeverMakesANewExtension() {
        let folder = URL(fileURLWithPath: "/" + String(repeating: "f", count: 24)), name = "Invoice " + String(repeating: "x", count: 190) + ".exe" + String(repeating: " ", count: 36) + "scan.pdf copy"
        XCTAssertTrue(DownloadName(name, system: .windows).text(in: folder).hasSuffix("x_exe"))
        XCTAssertLessThanOrEqual(DownloadName("a.x" + String(repeating: "\u{301}", count: 300)).text().utf8.count, 255)
    }

    func testWindowsNamesLeaveRoomForTheFolder() {
        let folder = URL(fileURLWithPath: "/" + String(repeating: "f", count: 119)), name = DownloadName(String(repeating: "a", count: 300) + ".zip", system: .windows)
        XCTAssertEqual(name.text(3, in: folder).utf16.count + folder.path.utf16.count, 258)
        XCTAssertEqual(DownloadName(String(repeating: "a", count: 300) + ".zip", system: .other).text(3, in: folder).utf8.count, 255)
    }

    func testCopiesAreNumberedBeforeTheExtension() {
        XCTAssertEqual(DownloadName("photo.jpg").text(1), "photo (1).jpg")
        XCTAssertEqual(DownloadName("README").text(2), "README (2)")
        XCTAssertEqual(DownloadName("Dr. No, act two").text(1), "Dr. No, act two (1)")
    }
}
