#if !os(Windows)
import Foundation
@testable import PlatformLinux
import XCTest

final class DesktopTrashTests: XCTestCase {
    private let files = FileManager.default
    private let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
        .appendingPathComponent("desktop-trash-\(UUID().uuidString)").path
    private var data: String { root + "/data" }
    private lazy var trash = DesktopTrash(dataDirectory: data, userID: UInt32(getuid()))
    private var volumes: [String] = []
    private let volumeTop = "/dev/shm"
    private var createdTrash: [String] = []

    override func setUpWithError() throws {
        try files.createDirectory(atPath: root + "/home", withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for volume in volumes { try? files.removeItem(atPath: volume) }
        for path in createdTrash { try? files.removeItem(atPath: path) }
        try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: data + "/Trash/files")
        try? files.removeItem(atPath: root)
    }

    private func write(_ path: String, _ contents: String = "contents") throws {
        try files.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: URL(fileURLWithPath: path))
    }

    private func exists(_ path: String) -> Bool {
        (try? files.attributesOfItem(atPath: path)) != nil
    }

    private func recycle(_ paths: [String] = [], urls: [URL] = []) -> (moved: [URL: URL], error: Error?) {
        var result: ([URL: URL], Error?) = ([:], nil)
        trash.recycle(paths.map { URL(fileURLWithPath: $0) } + urls) { result = ($0, $1) }
        return result
    }

    private func info(_ directory: String, _ name: String) throws -> [String: String] {
        let text = try String(contentsOfFile: directory + "/info/" + name + ".trashinfo", encoding: .utf8)
        let lines = text.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "[Trash Info]")
        return lines.dropFirst().reduce(into: [:]) { values, line in
            guard let separator = line.firstIndex(of: "=") else { return }
            values[String(line[..<separator])] = String(line[line.index(after: separator)...])
        }
    }

    private func mountVolume() throws -> String {
        #if os(macOS)
        throw XCTSkip("A separate writable volume, /dev/shm, is used on Linux")
        #else
        let volume = volumeTop + "/" + (root as NSString).lastPathComponent
        try files.createDirectory(atPath: volume, withIntermediateDirectories: true)
        volumes.append(volume)
        for name in [".Trash", ".Trash-\(getuid())"] {
            let path = volumeTop + "/" + name
            if !exists(path) { createdTrash.append(path) }
        }
        let homeDevice = try files.attributesOfItem(atPath: root)[.systemNumber] as? NSNumber
        let volumeDevice = try files.attributesOfItem(atPath: volume)[.systemNumber] as? NSNumber
        XCTAssertNotEqual(homeDevice, volumeDevice)
        return volume
        #endif
    }

    func testCompletionCanRecycleAgainAfterFailure() throws {
        let missing = URL(fileURLWithPath: root + "/missing")
        let retry = URL(fileURLWithPath: root + "/home/retry.txt")
        try write(retry.path)
        let finished = expectation(description: "nested recycle completed")
        DispatchQueue.global().async { [trash] in
            trash.recycle([missing]) { _, error in
                XCTAssertNotNil(error)
                trash.recycle([retry]) { moved, error in
                    XCTAssertNil(error)
                    XCTAssertNotNil(moved[retry])
                    finished.fulfill()
                }
            }
        }
        wait(for: [finished], timeout: 5)
    }

    func testTrashReturnsTheNewPlaceAtOnce() throws {
        let item = URL(fileURLWithPath: root + "/home/project")
        try write(item.path + "/plugin.json", "first")
        let moved = try trash.trash(item)
        XCTAssertFalse(exists(item.path))
        XCTAssertEqual(try String(contentsOfFile: moved.path + "/plugin.json", encoding: .utf8), "first")
        XCTAssertEqual(moved.path, data + "/Trash/files/project")
        XCTAssertThrowsError(try trash.trash(item)) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileNoSuchFile) }
    }

    func testHomeTrashKeepsTheOriginalPathAndDate() throws {
        let path = root + "/home/Отчёт #1% draft.txt"
        try write(path, "hello")
        let before = Date().addingTimeInterval(-2)
        let result = recycle([path])
        XCTAssertNil(result.error)
        let destination = try XCTUnwrap(result.moved[URL(fileURLWithPath: path)])
        XCTAssertEqual(destination.path, data + "/Trash/files/Отчёт #1% draft.txt")
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "hello")
        XCTAssertFalse(exists(path))
        let values = try info(data + "/Trash", "Отчёт #1% draft.txt")
        #if os(macOS)
        let original = try XCTUnwrap(values["Path"]?.removingPercentEncoding)
        XCTAssertEqual(original, path)
        #else
        let original = path
        #endif
        XCTAssertEqual(values["Path"], original.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()/")))
        XCTAssertTrue(values["Path"]?.contains("%20%231%25%20") == true)
        let date = try XCTUnwrap(values["DeletionDate"])
        XCTAssertNotNil(date.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$"#, options: .regularExpression))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(formatter.date(from: date)), before.addingTimeInterval(-1))
        let permissions = try files.attributesOfItem(atPath: data + "/Trash")[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o700)
    }

    func testRecycleResolvesParentLinksButMovesTheFinalLink() throws {
        let original = root + "/home/same.txt"
        try write(original)
        try files.createSymbolicLink(atPath: root + "/home/link", withDestinationPath: ".")
        let path = "link/../same.txt"
        XCTAssertNotNil(recycle([root + "/home/" + path]).error)
        XCTAssertTrue(exists(original))
        try files.createSymbolicLink(atPath: root + "/same.txt", withDestinationPath: original)
        let base = URL(fileURLWithPath: root + "/home", isDirectory: true)
        XCTAssertNil(recycle(urls: [URL(fileURLWithPath: path, relativeTo: base)]).error)
        XCTAssertTrue(exists(original))
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: data + "/Trash/files/same.txt"), original)
        XCTAssertEqual(try info(data + "/Trash", "same.txt")["Path"]?.removingPercentEncoding, root + "/same.txt")
    }

    func testEqualNamesNeverReplaceEachOther() throws {
        let first = root + "/home/a/report.txt"
        let second = root + "/home/b/report.txt"
        try write(first, "first")
        try write(second, "second")
        try write(data + "/Trash/files/report.2.txt", "orphan")
        let reserved = data + "/Trash/info/report.3.txt.trashinfo"
        try write(reserved, "reserved")
        let result = recycle([first, second])
        XCTAssertNil(result.error)
        let names = try files.contentsOfDirectory(atPath: data + "/Trash/files").sorted()
        XCTAssertEqual(names, ["report.2.txt", "report.4.txt", "report.txt"])
        XCTAssertEqual(try String(contentsOfFile: reserved, encoding: .utf8), "reserved")
        XCTAssertEqual(try String(contentsOfFile: data + "/Trash/files/report.2.txt", encoding: .utf8), "orphan")
        XCTAssertEqual(try String(contentsOfFile: data + "/Trash/files/report.txt", encoding: .utf8), "first")
        XCTAssertEqual(try String(contentsOfFile: data + "/Trash/files/report.4.txt", encoding: .utf8), "second")
        XCTAssertEqual(try info(data + "/Trash", "report.txt")["Path"]?.removingPercentEncoding, first)
        XCTAssertEqual(try info(data + "/Trash", "report.4.txt")["Path"]?.removingPercentEncoding, second)
        XCTAssertEqual(Set(result.moved.values.map(\.lastPathComponent)), ["report.txt", "report.4.txt"])
    }

    func testDirectoriesAndSymbolicLinksMoveWithTheirContents() throws {
        let folder = root + "/home/folder"
        try write(folder + "/nested/file.txt", "nested")
        let link = root + "/home/link"
        try files.createSymbolicLink(atPath: link, withDestinationPath: "missing-target")
        let result = recycle([folder, link])
        XCTAssertNil(result.error)
        XCTAssertEqual(result.moved.count, 2)
        XCTAssertEqual(try String(contentsOfFile: data + "/Trash/files/folder/nested/file.txt", encoding: .utf8), "nested")
        XCTAssertFalse(exists(folder))
        XCTAssertEqual(try files.attributesOfItem(atPath: data + "/Trash/files/link")[.type] as? FileAttributeType, .typeSymbolicLink)
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: data + "/Trash/files/link"), "missing-target")
        XCTAssertEqual(try info(data + "/Trash", "link")["Path"]?.removingPercentEncoding, link)
    }

    func testUnusableTrashDirectoriesLeaveTheFileInPlace() throws {
        let path = root + "/home/keep.txt"
        let missing = root + "/home/missing.txt"
        try write(path, "keep")
        try write(data + "/Trash/files", "not a directory")
        let result = recycle([path, missing])
        XCTAssertNotNil(result.error)
        XCTAssertTrue(result.moved.isEmpty)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "keep")
        XCTAssertFalse(exists(data + "/Trash/info/keep.txt.trashinfo"))

        try files.removeItem(atPath: data + "/Trash/files")
        try write(data + "/Trash/info", "not a directory")
        XCTAssertNotNil(recycle([path]).error)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "keep")
    }

    func testFullDiskRollsBackTheInfoFile() throws {
        let size = try files.attributesOfFileSystem(forPath: root)[.systemSize] as? NSNumber
        guard size == 4096 else { throw XCTSkip("Set TMPDIR to a private 4096-byte tmpfs") }
        let path = root + "/home/keep.txt"
        try write(path, "keep")
        let result = recycle([path])
        XCTAssertEqual((result.error as? CocoaError)?.code, .fileWriteOutOfSpace)
        XCTAssertTrue(result.moved.isEmpty)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "keep")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: data + "/Trash/info"), [])
    }

    func testFailedMoveRollsBackOnlyItsOwnInfoFile() throws {
        guard geteuid() != 0 else { throw XCTSkip("Root can move files from a read-only directory") }
        let home = root + "/home"
        let path = home + "/keep.txt"
        let directory = data + "/Trash/info"
        try write(path, "keep")
        try write(directory + "/keep.txt.trashinfo", "reserved")
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: home)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home) }
        let result = recycle([path])
        XCTAssertNotNil(result.error)
        XCTAssertTrue(result.moved.isEmpty)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "keep")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: directory), ["keep.txt.trashinfo"])
        XCTAssertEqual(try String(contentsOfFile: directory + "/keep.txt.trashinfo", encoding: .utf8), "reserved")
    }

    func testPartialFailureKeepsSuccessfulMovesAndRejectsOtherInputs() throws {
        let path = root + "/home/ok.txt"
        try write(path)
        let remote = try XCTUnwrap(URL(string: "file://remote/home/file.txt"))
        let web = try XCTUnwrap(URL(string: "https://example.org/file.txt"))
        let result = recycle([path, root + "/home/missing", "/"], urls: [remote, web])
        XCTAssertNotNil(result.error)
        XCTAssertEqual(Array(result.moved.keys), [URL(fileURLWithPath: path)])
        XCTAssertTrue(exists(data + "/Trash/files/ok.txt"))
        var calls = 0
        trash.recycle([]) { result, error in
            calls += 1
            XCTAssertTrue(result.isEmpty)
            XCTAssertNil(error)
        }
        XCTAssertEqual(calls, 1)
    }

    func testAmbiguousFileURLsNeverMoveALocalFile() throws {
        let path = root + "/home/keep"
        let encodedSlash = root + "/home%2fkeep"
        try write(path)
        try write(encodedSlash)
        let file = URL(fileURLWithPath: path).absoluteString
        let invalid = [file + "?q", file + "#fragment", file + "%00.txt",
                       file.replacingOccurrences(of: "/home/keep", with: "/home%2fkeep"),
                       file.replacingOccurrences(of: "file://", with: "file://user@localhost"),
                       file.replacingOccurrences(of: "file://", with: "file://localhost:1234"), "file://localhost"]
        for raw in invalid {
            let result = recycle(urls: [try XCTUnwrap(URL(string: raw))])
            XCTAssertEqual((result.error as? CocoaError)?.code, .fileReadUnsupportedScheme, raw)
            XCTAssertTrue(result.moved.isEmpty, raw)
        }
        XCTAssertTrue(exists(path))
        XCTAssertTrue(exists(encodedSlash))
        XCTAssertFalse(exists(data))
    }

    func testFilesOnAnotherVolumeUseItsOwnTrashWithRelativePaths() throws {
        let volume = try mountVolume()
        let path = volume + "/docs/photo.jpg"
        try write(path, "photo")
        let result = recycle([path])
        XCTAssertNil(result.error)
        let directory = volumeTop + "/.Trash-\(getuid())"
        XCTAssertEqual(result.moved[URL(fileURLWithPath: path)]?.path, directory + "/files/photo.jpg")
        XCTAssertEqual(try String(contentsOfFile: directory + "/files/photo.jpg", encoding: .utf8), "photo")
        XCTAssertFalse(exists(path))
        XCTAssertEqual(try info(directory, "photo.jpg")["Path"], (volume as NSString).lastPathComponent + "/docs/photo.jpg")
        XCTAssertFalse(exists(data + "/Trash/files/photo.jpg"))
    }

    func testTheSharedVolumeTrashIsUsedOnlyWhenItIsStickyAndNotALink() throws {
        let volume = try mountVolume()
        let shared = volumeTop + "/.Trash"
        try files.createDirectory(atPath: shared, withIntermediateDirectories: false)
        try files.setAttributes([.posixPermissions: 0o1777], ofItemAtPath: shared)
        let first = volume + "/first.txt"
        try write(first)
        XCTAssertNil(recycle([first]).error)
        let userDirectory = shared + "/\(getuid())"
        XCTAssertTrue(exists(userDirectory + "/files/first.txt"))
        XCTAssertEqual(try info(userDirectory, "first.txt")["Path"], (volume as NSString).lastPathComponent + "/first.txt")

        try files.setAttributes([.posixPermissions: 0o777], ofItemAtPath: shared)
        let second = volume + "/second.txt"
        try write(second)
        XCTAssertNil(recycle([second]).error)
        XCTAssertTrue(exists(volumeTop + "/.Trash-\(getuid())/files/second.txt"))
        XCTAssertFalse(exists(userDirectory + "/files/second.txt"))

        try files.removeItem(atPath: shared)
        let elsewhere = root + "/elsewhere"
        try files.createDirectory(atPath: elsewhere + "/\(getuid())", withIntermediateDirectories: true)
        try files.setAttributes([.posixPermissions: 0o1777], ofItemAtPath: elsewhere)
        try files.createSymbolicLink(atPath: shared, withDestinationPath: elsewhere)
        let third = volume + "/third.txt"
        try write(third)
        XCTAssertNil(recycle([third]).error)
        XCTAssertTrue(exists(volumeTop + "/.Trash-\(getuid())/files/third.txt"))
        XCTAssertFalse(exists(elsewhere + "/\(getuid())/files/third.txt"))
    }

    func testAnUnusableVolumeTrashLeavesTheFileInPlace() throws {
        let volume = try mountVolume()
        try write(volumeTop + "/.Trash-\(getuid())", "not a directory")
        let path = volume + "/stay.txt"
        try write(path, "stay")
        let result = recycle([path])
        XCTAssertNotNil(result.error)
        XCTAssertTrue(result.moved.isEmpty)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "stay")
        XCTAssertFalse(exists(data + "/Trash/files/stay.txt"))
    }

    func testRepeatedSlashesBeforeNonASCIINameDoNotCrash() throws {
        let missing = try XCTUnwrap(URL(string: "file:///missing//%C3%A9"))
        let missingResult = recycle(urls: [missing])
        XCTAssertEqual((missingResult.error as? CocoaError)?.code, .fileNoSuchFile)
        XCTAssertTrue(missingResult.moved.isEmpty)

        let path = root + "/home/é"
        try write(path, "hello")
        let base = URL(fileURLWithPath: root + "/home", isDirectory: false).absoluteString
        let url = try XCTUnwrap(URL(string: base + "//%C3%A9"))
        let repeatedData = root + "/missing//é"
        let repeatedTrash = DesktopTrash(dataDirectory: repeatedData, userID: UInt32(getuid()))
        var result: (moved: [URL: URL], error: Error?) = ([:], nil)
        repeatedTrash.recycle([url]) { result = ($0, $1) }
        XCTAssertNil(result.error)
        let destination = try XCTUnwrap(result.moved[url])
        XCTAssertEqual(destination.path, repeatedData + "/Trash/files/é")
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "hello")
        XCTAssertFalse(exists(path))
    }

    func testLongNamesLeaveRoomForTheInfoSuffix() throws {
        var names = [String(repeating: "n", count: 250) + ".txt"]
        #if os(Linux)
        let limit = "a" + String(repeating: "\u{301}", count: 122)
        names += ["file", limit, limit, limit + "\u{301}", limit + ".", limit + ".."]
        #endif
        let paths = names.enumerated().map { root + "/home/\($0.offset)/" + $0.element }
        for path in paths { try write(path) }
        let result = recycle(paths)
        XCTAssertNil(result.error)
        for path in paths {
            let destination = try XCTUnwrap(result.moved[URL(fileURLWithPath: path)])
            XCTAssertLessThanOrEqual((destination.lastPathComponent + ".trashinfo").utf8.count, 255)
            XCTAssertEqual(try info(data + "/Trash", destination.lastPathComponent)["Path"]?.removingPercentEncoding, path)
        }
    }
}
#endif
