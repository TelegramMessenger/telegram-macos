import Foundation
import PlatformServices
import XCTest

final class PlatformDownloadNameTests: XCTestCase {
    func testIllegalCharactersAndSeparatorsBecomeUnderscores() {
        XCTAssertEqual(PlatformFileComponent.sanitized("a<b>c:d\"e/f\\g|h?i*j"), "a_b_c_d_e_f_g_h_i_j")
        XCTAssertEqual(PlatformFileComponent.sanitized("normal file.mp4"), "normal file.mp4")
    }

    func testControlCharactersAreReplaced() {
        XCTAssertEqual(PlatformFileComponent.sanitized("ab\u{1}cd"), "ab_cd")
    }

    func testTrailingDotsAndSpacesAreStripped() {
        XCTAssertEqual(PlatformFileComponent.sanitized("name..."), "name")
        XCTAssertEqual(PlatformFileComponent.sanitized("name   "), "name")
        XCTAssertEqual(PlatformFileComponent.sanitized("name. ."), "name")
    }

    func testReservedDeviceNamesGetAPrefix() {
        XCTAssertEqual(PlatformFileComponent.sanitized("CON"), "_CON")
        XCTAssertEqual(PlatformFileComponent.sanitized("con.txt"), "_con.txt")
        XCTAssertEqual(PlatformFileComponent.sanitized("COM1"), "_COM1")
        XCTAssertEqual(PlatformFileComponent.sanitized("lpt3.png"), "_lpt3.png")
        XCTAssertEqual(PlatformFileComponent.sanitized("nul"), "_nul")
        XCTAssertEqual(PlatformFileComponent.sanitized("console.txt"), "console.txt")
    }

    func testTruncationKeepsTheExtensionAndCharacterBoundaries() {
        let longStem = String(repeating: "é", count: 200)
        let name = longStem + ".mp4"
        let truncated = PlatformFileComponent.truncatedToFit(name)
        XCTAssertLessThanOrEqual(truncated.utf8.count, 255)
        XCTAssertTrue(truncated.hasSuffix(".mp4"))
        XCTAssertEqual(String(truncated.dropLast(4)).last, "é")
        let short = "plain.txt"
        XCTAssertEqual(PlatformFileComponent.truncatedToFit(short), short)
    }

    func testCollisionCandidatesReserveRoomWithinTheByteCap() {
        let longStem = String(repeating: "a", count: 260)
        let candidates = Array(PlatformDownloadName.collisionCandidates(longStem + ".bin").prefix(3))
        XCTAssertEqual(candidates.count, 3)
        for candidate in candidates {
            XCTAssertLessThanOrEqual(candidate.utf8.count, 255)
            XCTAssertTrue(candidate.hasSuffix(".bin"))
        }
        XCTAssertTrue(candidates[1].contains(" (1)"))
        XCTAssertTrue(candidates[2].contains(" (2)"))
    }

    func testFileNameFallsBackToTheMIMEExtension() {
        XCTAssertEqual(PlatformDownloadName.fileName(rawName: "photo", mimeType: "image/jpeg"), "photo.jpg")
        XCTAssertEqual(PlatformDownloadName.fileName(rawName: "photo.png", mimeType: "image/jpeg"), "photo.png")
        XCTAssertEqual(PlatformDownloadName.fileName(rawName: "clip", mimeType: "video/mp4"), "clip.mp4")
        XCTAssertEqual(PlatformDownloadName.fileName(rawName: "data", mimeType: "application/octet-stream"), "data")
        XCTAssertEqual(PlatformDownloadName.fileName(rawName: "", mimeType: "image/png"), "download.png")
    }

    func testResolveCopyPreservesExistingFiles() throws {
        let directory = (NSTemporaryDirectory() as NSString).appendingPathComponent("download-name-tests-\(UUID().uuidString)") + "/"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: directory) }
        try "old".write(toFile: directory + "photo.jpg", atomically: true, encoding: .utf8)
        try "source".write(toFile: directory + "source.bin", atomically: true, encoding: .utf8)
        let resolved = PlatformDownloadName.resolveCopy(preferred: directory + "photo.jpg", exists: { FileManager.default.fileExists(atPath: $0) }, copy: { destination in
            try FileManager.default.copyItem(atPath: directory + "source.bin", toPath: destination)
        })
        XCTAssertEqual(resolved, directory + "photo (1).jpg")
        XCTAssertEqual(try String(contentsOfFile: directory + "photo.jpg", encoding: .utf8), "old")
        XCTAssertEqual(try String(contentsOfFile: directory + "photo (1).jpg", encoding: .utf8), "source")
    }

    func testResolveCopyRetriesAnInterveningCollision() {
        var attempts = 0
        let resolved = PlatformDownloadName.resolveCopy(preferred: "/downloads/a.jpg", exists: { _ in false }, copy: { destination in
            attempts += 1
            if attempts == 1 {
                throw CocoaError(.fileWriteFileExists)
            }
            XCTAssertEqual(destination, "/downloads/a (1).jpg")
        })
        XCTAssertEqual(resolved, "/downloads/a (1).jpg")
        XCTAssertEqual(attempts, 2)
    }

    func testResolveCopyStopsOnPermissionErrors() {
        struct Denied: Error {}
        var attempts = 0
        let resolved = PlatformDownloadName.resolveCopy(preferred: "/downloads/a.jpg", exists: { _ in false }, copy: { _ in
            attempts += 1
            throw Denied()
        })
        XCTAssertNil(resolved)
        XCTAssertEqual(attempts, 1)
    }
}
