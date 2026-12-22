import XCTest
@testable import FeatureScreensUI

final class FilePanelsTests: XCTestCase {
    func testSavingOverAnExistingFileReplacesIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FilePanelsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source").path, destination = directory.appendingPathComponent("destination").path
        try "new contents".write(toFile: source, atomically: true, encoding: .utf8)
        try "old contents".write(toFile: destination, atomically: true, encoding: .utf8)
        let saved = expectation(description: "saved")
        copyFile(source, to: destination) { path in
            XCTAssertEqual(path, destination)
            XCTAssertEqual(try? String(contentsOfFile: destination, encoding: .utf8), "new contents")
            saved.fulfill()
        }
        wait(for: [saved], timeout: 5)
    }
}
