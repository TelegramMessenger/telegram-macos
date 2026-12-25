import Foundation
import PlatformServices
import XCTest
#if os(Windows)
import WinSDK
#endif

final class PlatformOpenFileTests: XCTestCase {
    private let files = Platform.headless().regularFiles
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func write(_ bytes: [UInt8], _ path: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: url)
        return url
    }

    private func members(_ folder: PlatformOpenFile) throws -> [String: PlatformOpenFile?] {
        var found: [String: PlatformOpenFile?] = [:]
        XCTAssertTrue(try folder.forEachMember { name, open in found[try XCTUnwrap(name)] = .some(open()) })
        return found
    }

    func testEveryMemberIsListedOnceAndOpened() throws {
        _ = try write([1, 2, 3], "sub/inner")
        _ = try write([], "empty")
        let names = (0 ..< 700).map { "\($0)-" + String(repeating: "я", count: 60) }
        for (index, name) in names.enumerated() { _ = try write([UInt8(index % 251), 7], name) }
        let folder = try files.openFolder(root.path)
        XCTAssertEqual(folder.kind, .folder)
        for _ in 0 ..< 2 {
            var seen: [String] = []
            XCTAssertTrue(try folder.forEachMember { name, open in
                seen.append(try XCTUnwrap(name))
                let member = try XCTUnwrap(open())
                switch name {
                case "sub":
                    XCTAssertEqual(member.kind, .folder)
                    let inner = try XCTUnwrap(try members(member)["inner"] ?? nil)
                    XCTAssertEqual(try inner.read(upTo: 9), Data([1, 2, 3]))
                case "empty":
                    XCTAssertEqual(member.size, 0)
                    XCTAssertEqual(try member.read(upTo: 1), Data())
                default:
                    let index = try XCTUnwrap(names.firstIndex(of: name ?? ""))
                    XCTAssertEqual(member.kind, .file)
                    XCTAssertEqual(try member.read(upTo: 3), Data([UInt8(index % 251), 7]))
                }
            })
            XCTAssertEqual(seen.sorted(), (names + ["sub", "empty"]).sorted())
        }
        XCTAssertThrowsError(try folder.forEachMember { _, _ in throw CocoaError(.userCancelled) })
    }

    func testReadingStopsAtTheLimitAndAtTheEnd() throws {
        let bytes = (0 ..< (2 << 20) + 5).map { UInt8(truncatingIfNeeded: $0 &* 31) }
        let url = try write(bytes, "large")
        let file = try files.openFile(url.path)
        XCTAssertEqual(file.size, bytes.count)
        XCTAssertEqual(try file.read(upTo: (1 << 20) + 1), Data(bytes.prefix((1 << 20) + 1)))
        XCTAssertEqual(try file.read(upTo: 1 << 22), Data(bytes.dropFirst((1 << 20) + 1)))
        XCTAssertEqual(try file.read(upTo: 1), Data())
    }

    func testMissingFilesAndFilesOpenedAsFoldersAreRefused() throws {
        let url = try write([1], "file")
        for path in [root.path + "/missing", root.path + "/no/folder", url.path + "\0"] {
            XCTAssertThrowsError(try files.openFile(path), path) { XCTAssertEqual(($0 as? POSIXError)?.code, .ENOENT, path) }
        }
        XCTAssertThrowsError(try files.openFolder(url.path)) { XCTAssertEqual(($0 as? POSIXError)?.code, .ENOTDIR) }
        XCTAssertEqual(try files.openFile(root.path).kind, .folder)
        XCTAssertFalse(try files.openFile(url.path).forEachMember { _, _ in XCTFail("a file has no members") })
    }

    func testHardLinksAreCountedAndSymbolicLinksAreNotOpened() throws {
        let url = try write([1], "target/file")
        XCTAssertEqual(try files.openFile(url.path).links, 1)
        #if os(Windows)
        XCTAssertTrue(CreateHardLinkW(extended(Array("second".utf16)), Array(url.path.utf16) + [0], nil))
        #else
        try FileManager.default.linkItem(at: url, to: root.appendingPathComponent("second"))
        #endif
        XCTAssertEqual(try files.openFile(url.path).links, 2)
        let links = ["file link", "folder link"].map { root.appendingPathComponent($0) }
        do {
            try FileManager.default.createSymbolicLink(at: links[0], withDestinationURL: url)
            try FileManager.default.createSymbolicLink(at: links[1], withDestinationURL: url.deletingLastPathComponent())
        } catch {
            #if os(Windows)
            throw XCTSkip("Creating symbolic links is unavailable on this host")
            #else
            throw error
            #endif
        }
        let found = try members(try files.openFolder(root.path))
        for link in links {
            XCTAssertThrowsError(try files.openFile(link.path)) { XCTAssertNotEqual(($0 as? POSIXError)?.code, .ENOENT) }
            XCTAssertThrowsError(try files.openFolder(link.path))
            XCTAssertNil(try XCTUnwrap(found[link.lastPathComponent]))
        }
        XCTAssertEqual(try XCTUnwrap(found["second"])?.links, 2)
    }

    #if os(Windows)
    private func extended(_ name: [WCHAR]) -> [WCHAR] {
        Array(("\\\\?\\" + root.path.replacingOccurrences(of: "/", with: "\\") + "\\").utf16) + name + [0]
    }

    private func create(_ name: [WCHAR], _ bytes: [UInt8]) throws {
        let handle = CreateFileW(extended(name), DWORD(GENERIC_WRITE), 0, nil, DWORD(CREATE_NEW), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        guard handle != INVALID_HANDLE_VALUE else { throw CocoaError(.fileWriteUnknown) }
        defer { CloseHandle(handle) }
        var count: DWORD = 0
        XCTAssertTrue(WriteFile(handle, bytes, DWORD(bytes.count), &count, nil))
    }

    private func open(_ url: URL, _ access: Int32) throws -> HANDLE {
        guard let handle = CreateFileW(Array(url.path.utf16) + [0], DWORD(access), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil,
                                       DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT), nil),
              handle != INVALID_HANDLE_VALUE else { throw CocoaError(.fileWriteUnknown) }
        return handle
    }

    private func makeJunction(_ folder: URL, to target: URL) throws {
        let path = Array(("\\??\\" + target.path.replacingOccurrences(of: "/", with: "\\")).utf16), length = UInt16(path.count * 2)
        try setReparsePoint(folder, [0x0003, 0xa000, length + 12, 0, 0, length, length + 2, 0] + path + [0, 0])
    }

    private func setReparsePoint(_ url: URL, _ words: [UInt16]) throws {
        let handle = try open(url, FILE_WRITE_ATTRIBUTES)
        defer { CloseHandle(handle) }
        var bytes = words.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }, count: DWORD = 0
        let setReparsePoint: DWORD = 0x0009_00a4
        guard DeviceIoControl(handle, setReparsePoint, &bytes, DWORD(bytes.count), nil, 0, &count, nil) else { throw CocoaError(.fileWriteUnknown) }
    }

    func testJunctionsAreNotOpened() throws {
        let target = try write([1], "target/file").deletingLastPathComponent(), junction = root.appendingPathComponent("junction")
        try FileManager.default.createDirectory(at: junction, withIntermediateDirectories: false)
        XCTAssertEqual(try files.openFolder(junction.path).kind, .folder)
        try makeJunction(junction, to: target)
        XCTAssertEqual(try Data(contentsOf: junction.appendingPathComponent("file")), Data([1]))
        XCTAssertThrowsError(try files.openFolder(junction.path)) { XCTAssertEqual(($0 as? POSIXError)?.code, .EACCES) }
        XCTAssertNil(try XCTUnwrap(try members(try files.openFolder(root.path))["junction"]))
        XCTAssertNil(files.readFile(junction, member: "file", maximumBytes: 9))
        XCTAssertFalse(files.isOwnedDirectory(junction.path))
        XCTAssertNil(files.withLockedDirectory(junction.path) {})
        try FileManager.default.removeItem(at: target)
        XCTAssertThrowsError(try files.openFolder(junction.path)) { XCTAssertEqual(($0 as? POSIXError)?.code, .EACCES) }
    }

    func testATagThatIsNotALinkIsLeftToWindows() throws {
        let file = try write([1], "file")
        try setReparsePoint(file, [0x0042, 0, 4, 0] + (1 ... 10))
        XCTAssertFalse(files.isLink(file.path))
        XCTAssertThrowsError(try files.openFile(file.path)) { XCTAssertEqual(($0 as? POSIXError)?.code, .EIO) }
    }

    func testAFileWithATagOfALinkIsNotOpenedByIdentity() throws {
        let file = try write([1, 2, 3], "file")
        XCTAssertNotNil(files.openReadOnlyWithIdentity(file.path, maximumBytes: 9))
        try setReparsePoint(file, [0x0042, 0x2000, 4, 0] + (1 ... 10))
        XCTAssertTrue(files.isLink(file.path))
        XCTAssertNil(files.openReadOnlyWithIdentity(file.path, maximumBytes: 9))
        XCTAssertNil(files.openReadOnly(file.path, maximumBytes: 9))
        let link = root.appendingPathComponent("link")
        guard (try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: try write([1], "target"))) != nil else { return }
        XCTAssertNil(files.openReadOnlyWithIdentity(link.path, maximumBytes: 9))
    }

    func testAFileThatWindowsKeepsCompressedIsOpenedByIdentity() throws {
        // A reparse point that is no link, like the placeholder of a synced folder: Windows has to open it, the app has not to refuse it.
        let file = try write([UInt8](repeating: 7, count: 1 << 20), "film.mp4")
        let handle = CreateFileW(Array(file.path.utf16) + [0], DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        guard let handle, handle != INVALID_HANDLE_VALUE else { throw XCTSkip("The file cannot be opened for writing") }
        // FSCTL_SET_EXTERNAL_BACKING with the file provider of Windows (WOF, tag 0x80000017): what compact.exe /exe does
        var backing: [UInt32] = [1, 2, 1, 0, 0], count: DWORD = 0 // WOF_EXTERNAL_INFO (version, file provider), FILE_PROVIDER_EXTERNAL_INFO_V1 (version, XPRESS4K, no flags)
        let isSet = DeviceIoControl(handle, 0x0009_030C, &backing, DWORD(backing.count * 4), nil, 0, &count, nil), error = GetLastError()
        CloseHandle(handle)
        let attributes = GetFileAttributesW(Array(file.path.utf16) + [0])
        guard isSet, attributes != INVALID_FILE_ATTRIBUTES, attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 else {
            throw XCTSkip("This volume does not keep files compressed with a reparse point (error \(isSet ? 0 : error))")
        }
        XCTAssertFalse(files.isLink(file.path))
        let first = try XCTUnwrap(files.openReadOnlyWithIdentity(file.path, maximumBytes: 1 << 21))
        XCTAssertEqual(first.size, 1 << 20)
        XCTAssertEqual(first.handle.readData(ofLength: 4), Data(repeating: 7, count: 4))
        XCTAssertEqual(files.openReadOnlyWithIdentity(file.path, maximumBytes: 1 << 21)?.identity, first.identity)
        XCTAssertEqual(files.readFile(file, maximumBytes: 1 << 20)?.bytes.count, 1 << 20)
    }

    func testAFileOpenedForDeletionElsewhereIsReadAndMayMoveMeanwhile() throws {
        let url = try write([1, 2, 3], "package/file"), folder = url.deletingLastPathComponent(), moved = root.appendingPathComponent("moved")
        let other = try open(url, DELETE)
        defer { CloseHandle(other) }
        XCTAssertEqual(files.readFile(url, maximumBytes: 9)?.bytes, [1, 2, 3])
        XCTAssertEqual(files.readFile(url.path) { 1 ..< $0 }?.bytes, [2, 3])
        XCTAssertNil(files.append([4], to: url.path))
        let file = try files.openFile(url.path)
        XCTAssertEqual(try members(try files.openFolder(folder.path))["file"]??.read(upTo: 9), Data([1, 2, 3]))
        try FileManager.default.moveItem(at: url, to: moved)
        try Data([9]).write(to: url)
        XCTAssertEqual(try file.read(upTo: 1), Data([1]))
        try FileManager.default.removeItem(at: moved)
        XCTAssertEqual(try file.read(upTo: 9), Data([2, 3]))
        XCTAssertEqual(try files.openFile(url.path).read(upTo: 9), Data([9]))
        let holder = try open(folder, DELETE)
        defer { CloseHandle(holder) }
        XCTAssertThrowsError(try files.openFolder(folder.path))
    }

    func testAFolderTurnedIntoAJunctionWhileListedDoesNotLeadOutside() throws {
        let inside = try write([1], "parent/package/file"), outside = try write([2], "outside/file")
        let folder = try files.openFolder(inside.deletingLastPathComponent().path)
        for name in ["parent/package", "parent"] {
            XCTAssertThrowsError(try FileManager.default.moveItem(at: root.appendingPathComponent(name), to: root.appendingPathComponent("moved")), name)
        }
        var visited = 0
        XCTAssertTrue(try folder.forEachMember { name, open in
            visited += 1
            XCTAssertEqual(name, "file")
            try FileManager.default.removeItem(at: inside)
            try makeJunction(inside.deletingLastPathComponent(), to: outside.deletingLastPathComponent())
            XCTAssertEqual(try Data(contentsOf: inside), Data([2]))
            XCTAssertNil(open())
        })
        XCTAssertEqual(visited, 1)
    }

    func testAMemberReplacedAfterItWasListedIsNotOpened() throws {
        let file = try write([1], "package/file"), other = try write([2], "other")
        let folder = try files.openFolder(file.deletingLastPathComponent().path)
        XCTAssertTrue(try folder.forEachMember { _, open in
            XCTAssertEqual(try open()?.read(upTo: 2), Data([1]))
            try FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: other, to: file)
            XCTAssertNil(open())
        })
        XCTAssertEqual(try Data(contentsOf: file), Data([2]))
    }

    func testAlternateStreamsAreNotOpenedOrListed() throws {
        let file = try write([1], "file")
        try create(Array("file:hidden".utf16), [2, 3])
        for name in ["file:hidden", "file::$DATA", "file:hidden:$DATA"] {
            XCTAssertThrowsError(try files.openFile(root.path + "/" + name), name)
        }
        XCTAssertEqual(try files.openFile(file.path).read(upTo: 9), Data([1]))
        XCTAssertEqual(try members(try files.openFolder(root.path)).keys.sorted(), ["file"])
    }

    func testMembersWithDeviceNamesTrailingDotsAndCaseAreOpenedExactly() throws {
        let names = ["a", "a.", "a ", "CON", "nul.loom", "COM1"]
        for (index, name) in names.enumerated() { try create(Array(name.utf16), [UInt8(index)]) }
        defer { for name in names { DeleteFileW(extended(Array(name.utf16))) } }
        let found = try members(try files.openFolder(root.path))
        XCTAssertEqual(found.keys.sorted(), names.sorted())
        for (index, name) in names.enumerated() {
            let member = try XCTUnwrap(try XCTUnwrap(found[name]), name)
            XCTAssertEqual(member.kind, .file)
            XCTAssertEqual(try member.read(upTo: 2), Data([UInt8(index)]), name)
        }
        XCTAssertNotEqual(try? files.openFile("NUL").kind, .file)
    }

    func testAMemberWithAnUnpairedSurrogateHasNoName() throws {
        try create([0x61, 0xd800], [1])
        defer { DeleteFileW(extended([0x61, 0xd800])) }
        var found: [String?] = []
        XCTAssertTrue(try files.openFolder(root.path).forEachMember { name, _ in found.append(name) })
        XCTAssertEqual(found, [nil])
    }
    #endif
}
