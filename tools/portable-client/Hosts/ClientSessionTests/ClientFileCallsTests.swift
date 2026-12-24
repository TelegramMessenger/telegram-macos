import PortableFoundation
import XCTest

final class ClientFileCallsTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("client-files-" + UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    func testFilesAreReplacedAndDeleted() throws {
        try check(root.path)
    }

    func testFilesAreReplacedAndDeletedOnANetworkVolume() throws {
        try check(share())
    }

    func testAnOpenFileOnANetworkVolumeIsNotLost() throws {
        let folder = try share(), fresh = folder + "/fresh", kept = folder + "/kept"
        try write("fresh", to: "fresh")
        try write("kept", to: "kept")
        let file = try FileHandle(forReadingFrom: root.appendingPathComponent("kept"))
        let result = posix_rename(fresh, kept)
        try file.close()
        XCTAssertEqual(try read("kept"), result == 0 ? "fresh" : "kept")
        XCTAssertEqual(try names(), result == 0 ? ["kept"] : ["fresh", "kept"])
    }

    func testAFolderOnANetworkVolumeNeverReplacesAFile() throws {
        let folder = try share()
        try write("kept", to: "file")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("folder"), withIntermediateDirectories: false)
        XCTAssertEqual(posix_rename(folder + "/folder", folder + "/file"), -1)
        XCTAssertEqual(try read("file"), "kept")
        XCTAssertEqual(posix_rename(folder + "/folder", folder + "/moved"), 0)
        XCTAssertEqual(try names(), ["file", "moved"])
    }

    private func check(_ folder: String) throws {
        let partial = folder + "/partial", complete = folder + "/complete"
        try write("first", to: "partial")
        XCTAssertEqual(posix_rename(partial, complete), 0)
        XCTAssertEqual(try read("complete"), "first")
        try write("second", to: "partial")
        XCTAssertEqual(posix_rename(partial, complete), 0)
        XCTAssertEqual(try read("complete"), "second")
        XCTAssertEqual(try names(), ["complete"])
        XCTAssertEqual(posix_chmod(complete, 0o400), 0)
        XCTAssertEqual(posix_unlink(complete), 0)
        XCTAssertEqual(try names(), [])
        XCTAssertEqual(posix_unlink(complete), -1)
        XCTAssertEqual(errno, ENOENT)
    }

    private func share() throws -> String {
        #if os(Windows)
        let path = root.path.replacingOccurrences(of: "\\", with: "/"), drive = path.drop { $0 == "/" }
        let shared = "//localhost/" + drive.prefix(1) + "$" + drive.dropFirst(2)
        var value = posix_stat()
        try XCTSkipIf(posix_statPath(shared, &value) != 0, "The administrative share is not available")
        return shared
        #else
        throw XCTSkip("Only Windows has administrative shares")
        #endif
    }

    private func write(_ text: String, to name: String) throws {
        try Data(text.utf8).write(to: root.appendingPathComponent(name))
    }

    private func read(_ name: String) throws -> String {
        String(decoding: try Data(contentsOf: root.appendingPathComponent(name)), as: UTF8.self)
    }

    private func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
    }
}
