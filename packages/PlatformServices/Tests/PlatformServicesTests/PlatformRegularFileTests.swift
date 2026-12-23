import Foundation
import PlatformServices
import XCTest
#if canImport(Glibc)
import Glibc
#endif

final class PlatformRegularFileTests: XCTestCase {
    private let files = Platform.headless().regularFiles
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testReadAcceptsExactlyTheLimitAndRejectsEmptyOrOversizeFiles() throws {
        let file = root.appendingPathComponent("пример 1.rtf")
        try Data().write(to: file)
        XCTAssertNil(files.readFile(file, maximumBytes: 4))
        try Data([0, 1, 2, 255]).write(to: file)
        XCTAssertNil(files.readFile(file, maximumBytes: 3))
        XCTAssertNil(files.readFile(file, maximumBytes: 0))
        let result = try XCTUnwrap(files.readFile(file, member: "TXT.rtf", maximumBytes: 4))
        XCTAssertEqual(result.bytes, [0, 1, 2, 255])
        XCTAssertFalse(result.isMember)
    }

    func testOnlyASingleRegularChildCanBeReadFromADirectory() throws {
        let bundle = root.appendingPathComponent("note.rtfd", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: false)
        XCTAssertNil(files.readFile(bundle, member: "TXT.rtf", maximumBytes: 7))
        let text = bundle.appendingPathComponent("TXT.rtf")
        try Data([2, 3]).write(to: text)
        let result = try XCTUnwrap(files.readFile(bundle, member: "TXT.rtf", maximumBytes: 2))
        XCTAssertTrue(result.isMember)
        XCTAssertEqual(result.bytes, [2, 3])
        XCTAssertNil(files.readFile(bundle, maximumBytes: 2))
        XCTAssertNil(files.readFile(bundle, member: "TXT.rtf", maximumBytes: 1))
        for name in ["", ".", "..", "note.rtfd/TXT.rtf", "note.rtfd\\TXT.rtf", "note.rtfd/TXT.rtf\0"] {
            XCTAssertNil(files.readFile(root, member: name, maximumBytes: 7))
        }
        try Data([7]).write(to: root.appendingPathComponent("outside"))
        XCTAssertNil(files.readFile(bundle, member: "../outside", maximumBytes: 7))
    }

    func testRemovingAFileNeverRemovesADirectoryOrItsChildren() throws {
        let content = root.appendingPathComponent("untouched")
        try Data([3, 5]).write(to: content)
        files.removeFile(root.path)
        XCTAssertEqual(try Data(contentsOf: content), Data([3, 5]))
        files.removeFile(content.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: content.path))
    }

    func testLinksAreNotFollowedWhenReadingOrRemoving() throws {
        let target = root.appendingPathComponent("target")
        let link = root.appendingPathComponent("TXT.rtf")
        try Data([5, 6]).write(to: target)
        do {
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        } catch {
            #if os(Windows)
            throw XCTSkip("Creating symbolic links is unavailable on this host")
            #else
            throw error
            #endif
        }
        XCTAssertFalse(files.isLink(target.path))
        XCTAssertTrue(files.isLink(link.path))
        XCTAssertNil(files.readFile(link, maximumBytes: 7))
        XCTAssertNil(files.readFile(root, member: "TXT.rtf", maximumBytes: 7))
        let path = try XCTUnwrap(files.resolvingParent(of: link))
        XCTAssertTrue(files.isLink(path))
        XCTAssertNotEqual(path, files.resolvingParent(of: target))
        files.removeFile(link.path)
        XCTAssertFalse(files.isLink(link.path))
        XCTAssertEqual(try Data(contentsOf: target), Data([5, 6]))
    }

    func testALockedDirectoryKeepsOthersWaitingUntilItsWorkEnds() throws {
        let entered = DispatchSemaphore(value: 0)
        let attempt = { [files, root] in
            DispatchQueue.global().async { files.withLockedDirectory(root.path) { _ = entered.signal() } }
        }
        let locked: Void? = files.withLockedDirectory(root.path) {
            attempt()
            XCTAssertEqual(entered.wait(timeout: .now() + 0.3), .timedOut)
        }
        XCTAssertNotNil(locked)
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
        XCTAssertThrowsError(try files.withLockedDirectory(root.path) { throw CocoaError(.fileReadUnknown) })
        attempt()
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
    }

    func testOnlyAnExistingDirectoryItselfCanBeLocked() throws {
        let file = root.appendingPathComponent("file")
        try Data([1]).write(to: file)
        var paths = [file.path, root.path + "/missing", root.path + "\0"]
        let link = root.appendingPathComponent("link")
        if (try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)) != nil { paths.append(link.path) }
        for path in paths {
            XCTAssertNil(files.withLockedDirectory(path) { XCTFail(path) })
        }
    }

    func testAProcessStopsRunningOnlyAfterItExits() throws {
        let process = Process()
        let input = Pipe()
        process.standardInput = input
        #if os(Windows)
        let protectedProcess: Int32 = 4
        process.executableURL = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["ComSpec"]))
        process.standardOutput = FileHandle.nullDevice
        #else
        let protectedProcess: Int32 = 1
        process.executableURL = URL(fileURLWithPath: "/bin/cat")
        #endif
        try process.run()
        XCTAssertTrue(files.isProcessRunning(process.processIdentifier))
        XCTAssertTrue(files.isProcessRunning(protectedProcess))
        input.fileHandleForWriting.closeFile()
        process.waitUntilExit()
        XCTAssertFalse(files.isProcessRunning(process.processIdentifier))
    }

    #if canImport(Glibc)
    func testNamedPipeIsRejectedWithoutWaitingForAWriter() throws {
        let pipe = root.appendingPathComponent("pipe")
        XCTAssertEqual(mkfifo(pipe.path, 0o600), 0)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            XCTAssertNil(Platform.headless().regularFiles.readFile(pipe, maximumBytes: 8))
            done.signal()
        }
        if done.wait(timeout: .now() + 2) != .success {
            let writer = open(pipe.path, O_WRONLY | O_NONBLOCK)
            if writer >= 0 { close(writer) }
            XCTFail("Opening a named pipe waited for a writer")
        }
    }
    #endif
}
