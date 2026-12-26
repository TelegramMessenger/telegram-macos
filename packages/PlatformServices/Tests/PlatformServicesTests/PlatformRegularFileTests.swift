import Foundation
@testable import PlatformServices
import XCTest
#if os(Windows)
import WinSDK
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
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

    func testARangeIsReadThroughALinkOnlyWhenTheCallerAsksForIt() throws {
        let file = root.appendingPathComponent("font.ttf"), link = root.appendingPathComponent("link.ttf")
        try Data(0 ..< 9).write(to: file)
        do { try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file) } catch {
            #if os(Windows)
            throw XCTSkip("Creating symbolic links is unavailable on this host")
            #else
            throw error
            #endif
        }
        XCTAssertNil(files.readFile(link.path) { _ in 2 ..< 4 })
        XCTAssertNil(files.readFile(link.path, followLinks: false) { _ in 2 ..< 4 })
        let read = try XCTUnwrap(files.readFile(link.path, followLinks: true) { _ in 2 ..< 4 })
        XCTAssertEqual(read.bytes, [2, 3])
        XCTAssertEqual(read.length, 9)
        XCTAssertEqual(files.readFile(file.path) { _ in 2 ..< 4 }?.bytes, [2, 3])
    }

    func testAStoredFileReplacesTheOneBeingReadAndLeavesNothingBeside() throws {
        let folder = root.appendingPathComponent(String(repeating: "long", count: 50)), file = folder.appendingPathComponent("picture"), large = Data(repeating: 1, count: 300_000)
        XCTAssertThrowsError(try PlatformFiles.store(large, to: file))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for data in [large, Data([2]), Data(), Data([3])] {
            try files.withContents(of: file) { _ in try PlatformFiles.store(data, to: file) }
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
        #if os(Windows)
        XCTAssertTrue(try files.withContents(of: file) { _ in PlatformFiles.storeLeavingTheDiskCache(Data([4]), to: file) })
        #endif
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: file.path)
        try PlatformFiles.store(large, to: file)
        XCTAssertEqual(try Data(contentsOf: file), large)
        XCTAssertEqual(PlatformFiles.entries(folder), ["picture"])
    }

    func testOnlyTagsOfLinksAreRefusedWhenAFileIsOpened() {
        let links: [UInt32] = [0xA000_000C, 0xA000_0003, 0x2000_0042, 0xA000_001D, 0xE000_0000]
        let others: [UInt32] = [0x9000_001A, 0x9000_701A, 0x9000_F01A, 0x8000_0017, 0x8000_0013, 0x8000_001B, 0x8000_0023, 0x0000_0042, 0]
        for tag in links { XCTAssertTrue(PlatformRegularFiles.isLinkTag(tag), String(tag, radix: 16)) }
        for tag in others { XCTAssertFalse(PlatformRegularFiles.isLinkTag(tag), String(tag, radix: 16)) }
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

    #if !os(Windows)
    func testFailedAssetCloneKeepsTheDestinationAndReadsOnlyTheOpenFile() throws {
        let file = root.appendingPathComponent("source"), target = root.appendingPathComponent("existing")
        try Data([1, 2, 3]).write(to: file)
        try Data([4]).write(to: target)
        let reader = try FileHandle(forReadingFrom: file)
        reader.seek(toFileOffset: 2)
        var input = PlatformRegularFiles.AssetInput(file: reader, maximumBytes: 3, snapshot: target) { _, read in read }
        XCTAssertNil(try XCTUnwrap(input).snapshotURL(fileExtension: "mp4"))
        try Data([0]).write(to: file, options: .atomic)
        XCTAssertEqual(input?.source(1, 2), Data([2, 3]))
        XCTAssertNil(input?.source(2, 2))
        XCTAssertNil(input?.source(-1, 1))
        input = nil
        XCTAssertEqual(reader.offsetInFile, 2)
        XCTAssertEqual(try Data(contentsOf: target), Data([4]))
    }
    #endif

    func testAStagedFileIsOnTheVolumeOfItsTargetAndLeavesNothingBehind() throws {
        let long = String(repeating: "я", count: 125) + ".txt"
        for name in ["photo.jpg", "README", long] {
            let file = root.appendingPathComponent(name)
            for isTaken in [false, true] {
                try files.withStagedFile(for: file) { staged in
                    #if !canImport(Darwin)
                    XCTAssertEqual(staged.deletingLastPathComponent().path, root.path)
                    XCTAssertTrue(staged.lastPathComponent.hasPrefix(".") && staged.lastPathComponent.utf8.count < 64)
                    #endif
                    XCTAssertNotEqual(staged.path, file.path)
                    try Data([2]).write(to: staged)
                    if isTaken { try files.replaceItem(at: file, with: staged) } else { try files.moveFile(staged.path, toUnused: file.path) }
                }
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [name])
                XCTAssertEqual(try Data(contentsOf: file), Data([2]))
                XCTAssertThrowsError(try files.withStagedFile(for: file) { staged in
                    try Data([3]).write(to: staged)
                    throw CocoaError(.fileWriteOutOfSpace)
                }) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteOutOfSpace) }
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [name])
            }
            try FileManager.default.removeItem(at: file)
        }
    }

    #if !canImport(Darwin)
    func testAFileNeverReplacesAFolder() throws {
        let folder = root.appendingPathComponent("folder"), file = root.appendingPathComponent("file")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data([1]).write(to: folder.appendingPathComponent("kept"))
        try Data([2]).write(to: file)
        XCTAssertThrowsError(try files.replaceItem(at: folder, with: file))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["file", "folder"])
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("kept")), Data([1]))
    }
    #endif

    func testMovedFileNeverReplacesAnotherOne() throws {
        let source = root.appendingPathComponent("source"), taken = root.appendingPathComponent("taken"), link = root.appendingPathComponent("link")
        try Data([1]).write(to: source)
        try Data([2]).write(to: taken)
        do {
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("missing"))
        } catch {
            #if os(Windows)
            try FileManager.default.createDirectory(at: link, withIntermediateDirectories: false)
            #else
            throw error
            #endif
        }
        for url in [taken, link] {
            XCTAssertThrowsError(try files.moveFile(source.path, toUnused: url.path)) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteFileExists) }
        }
        for path in [root.path + "/no/folder", root.path + "/free\0"] { XCTAssertThrowsError(try files.moveFile(source.path, toUnused: path)) }
        XCTAssertEqual(try Data(contentsOf: taken), Data([2]))
        try files.moveFile(source.path, toUnused: root.appendingPathComponent("free").path)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["free", "link", "taken"])
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("free")), Data([1]))
    }

    func testAReplacedItemHoldsWhatItsReplacementHeld() throws {
        let manager = FileManager.default
        let file = root.appendingPathComponent("file"), folder = root.appendingPathComponent("folder"), next = root.appendingPathComponent("next")
        try Data([1]).write(to: file)
        try Data([2]).write(to: next)
        #if !canImport(Darwin)
        XCTAssertThrowsError(try files.replaceItem(at: folder, with: next))
        XCTAssertFalse(manager.fileExists(atPath: folder.path))
        #endif
        #if !os(Windows)
        try manager.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: next.path)
        #endif
        try files.replaceItem(at: file, with: next)
        XCTAssertEqual(try Data(contentsOf: file), Data([2]))
        #if !os(Windows)
        XCTAssertEqual(try manager.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o640)
        #endif
        let copies: [(place: URL, member: String)] = [(folder, "old"), (next, "new")]
        for (place, member) in copies {
            try manager.createDirectory(at: place, withIntermediateDirectories: true)
            try Data([3]).write(to: place.appendingPathComponent(member))
        }
        try files.replaceItem(at: folder, with: next)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path), ["new"])
        XCTAssertThrowsError(try files.replaceItem(at: folder, with: next))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path), ["new"])
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.path).sorted(), ["file", "folder"])
    }

    func testAFileMovedOverAnotherReplacesItButNeverAFolder() throws {
        let manager = FileManager.default
        let source = root.appendingPathComponent("source"), target = root.appendingPathComponent("target"), folder = root.appendingPathComponent("folder")
        for bytes in [Data([1]), Data([2])] {
            try bytes.write(to: source)
            XCTAssertTrue(files.moveFile(source.path, replacing: target.path))
            XCTAssertEqual(try Data(contentsOf: target), bytes)
            XCTAssertFalse(manager.fileExists(atPath: source.path))
        }
        try Data([3]).write(to: source)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        XCTAssertFalse(files.moveFile(source.path, replacing: folder.path))
        try Data([4]).write(to: folder.appendingPathComponent("member"))
        XCTAssertFalse(files.moveFile(source.path, replacing: folder.path))
        XCTAssertFalse(files.moveFile(root.path + "/missing", replacing: target.path))
        XCTAssertFalse(files.moveFile(source.path + "\0", replacing: target.path))
        XCTAssertFalse(files.moveFile(source.path, replacing: target.path + "\0"))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.path).sorted(), ["folder", "source", "target"])
        XCTAssertEqual(try Data(contentsOf: source), Data([3]))
        XCTAssertEqual(try Data(contentsOf: target), Data([2]))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("member")), Data([4]))
    }

    func testAFileMovedOverALinkLeavesWhatItPointedAt() throws {
        let source = root.appendingPathComponent("source"), target = root.appendingPathComponent("target"), link = root.appendingPathComponent("link")
        try Data([1]).write(to: source)
        try Data([2]).write(to: target)
        do {
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        } catch {
            #if os(Windows)
            throw XCTSkip("Creating symbolic links is unavailable on this host")
            #else
            throw error
            #endif
        }
        XCTAssertTrue(files.moveFile(source.path, replacing: link.path))
        XCTAssertFalse(files.isLink(link.path))
        XCTAssertEqual(try Data(contentsOf: link), Data([1]))
        XCTAssertEqual(try Data(contentsOf: target), Data([2]))
    }

    func testOnlyBoundedReadOnlyRegularFilesAreAccepted() throws {
        let file = root.appendingPathComponent("input")
        try Data().write(to: file)
        XCTAssertNil(files.openReadOnly(file.path, maximumBytes: 1))
        XCTAssertNil(files.openReadOnly(root.path, maximumBytes: .max))
        try Data([1]).write(to: file)
        XCTAssertNil(files.openReadOnly(file.path + "\0suffix", maximumBytes: 1))
        XCTAssertNil(files.openReadOnly(file.path, maximumBytes: 0))
        let input = try XCTUnwrap(files.openReadOnly(file.path, maximumBytes: 1))
        defer { input.closeFile() }
        XCTAssertEqual(files.readOnlySize(input, maximumBytes: 1), 1)
        #if !os(Windows)
        XCTAssertNotEqual(fcntl(input.fileDescriptor, F_GETFD) & FD_CLOEXEC, 0)
        XCTAssertNotEqual(fcntl(input.fileDescriptor, F_GETFL) & O_NONBLOCK, 0)
        #endif
        for writable in [try FileHandle(forWritingTo: file), try FileHandle(forUpdating: file)] {
            defer { writable.closeFile() }
            XCTAssertNil(files.readOnlySize(writable, maximumBytes: 1))
            XCTAssertFalse(files.readChunks(writable, size: 1) { _ in XCTFail() })
        }
    }

    func testReadOnlyMayFollowSymbolicLinksOnlyWhenRequested() throws {
        let file = root.appendingPathComponent("input"), link = root.appendingPathComponent("link")
        try Data([1]).write(to: file)
        #if os(Windows)
        let linkPath = Array(link.displayPath.utf16) + [0], filePath = Array(file.displayPath.utf16) + [0]
        if CreateSymbolicLinkW(linkPath, filePath, DWORD(SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE)) == 0 {
            let code = GetLastError()
            if code == DWORD(ERROR_PRIVILEGE_NOT_HELD) {
                throw XCTSkip("Creating symbolic links requires a privilege on this Windows host")
            }
            XCTFail("CreateSymbolicLinkW failed with \(code)")
            return
        }
        #else
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #endif
        XCTAssertNil(files.openReadOnly(link.path, maximumBytes: 1))
        let input = try XCTUnwrap(files.openReadOnly(link.path, maximumBytes: 1, followLinks: true))
        defer { input.closeFile() }
        XCTAssertEqual(files.readOnlySize(input, maximumBytes: 1), 1)
        #if !os(Windows)
        XCTAssertNotEqual(fcntl(input.fileDescriptor, F_GETFD) & FD_CLOEXEC, 0)
        XCTAssertNotEqual(fcntl(input.fileDescriptor, F_GETFL) & O_NONBLOCK, 0)
        #endif
    }

    #if !os(Windows)
    func testOnlyTheAccessModeDecidesWhetherADescriptorIsReadOnly() throws {
        let file = root.appendingPathComponent("input")
        try Data([1, 2]).write(to: file)
        for (mode, size) in [(O_RDONLY, 2), (O_WRONLY, nil), (O_RDWR, nil)] as [(Int32, Int64?)] {
            for status in [0, O_APPEND, O_NONBLOCK, O_APPEND | O_NONBLOCK] {
                let descriptor = open(file.path, mode | status)
                XCTAssertGreaterThanOrEqual(descriptor, 0)
                defer { close(descriptor) }
                XCTAssertEqual(files.readOnlySize(descriptor, maximumBytes: 2), size, "\(mode) \(status)")
            }
        }
        XCTAssertNil(files.readOnlySize(-1, maximumBytes: 2))
    }
    #endif

    func testChunkReadsPreserveTheOffsetAndFailOnTruncation() throws {
        let file = root.appendingPathComponent("input")
        let bytes = Data(repeating: 42, count: 65_536) + Data([1])
        try bytes.write(to: file)
        let size = Int64(bytes.count)
        XCTAssertNil(files.openReadOnly(file.path, maximumBytes: size - 1))
        let input = try XCTUnwrap(files.openReadOnly(file.path, maximumBytes: size))
        defer { input.closeFile() }
        input.seek(toFileOffset: 12)
        var chunks: [[UInt8]] = []
        XCTAssertTrue(files.readChunks(input, size: size) { chunks.append($0) })
        XCTAssertEqual(chunks.map(\.count), [65_536, 1])
        XCTAssertEqual(Data(chunks.joined()), bytes)
        for invalid in [-1, 0, size - 1, size + 1, .max] {
            XCTAssertFalse(files.readChunks(input, size: invalid) { _ in XCTFail() })
        }
        XCTAssertEqual(input.offsetInFile, 12)
        let writer = try FileHandle(forWritingTo: file)
        defer { writer.closeFile() }
        XCTAssertFalse(files.readChunks(input, size: size) { _ in writer.truncateFile(atOffset: 0) })
        XCTAssertEqual(input.offsetInFile, 12)
    }

    func testAnOpenFileIsReadInPiecesAndItsIdentityFollowsItsContents() throws {
        let file = root.appendingPathComponent("видео 1.mp4")
        XCTAssertNil(files.openReadOnlyWithIdentity(file.path, maximumBytes: 9))
        try Data().write(to: file)
        XCTAssertNil(files.openReadOnlyWithIdentity(file.path, maximumBytes: 9))
        try Data(0 ..< 9).write(to: file)
        XCTAssertNil(files.openReadOnlyWithIdentity(file.path, maximumBytes: 8))
        XCTAssertNil(files.openReadOnlyWithIdentity(root.path, maximumBytes: 9))
        let first = try XCTUnwrap(files.openReadOnlyWithIdentity(file.path, maximumBytes: 9))
        XCTAssertEqual(first.size, 9)
        XCTAssertEqual(files.openReadOnlyWithIdentity(file.path, maximumBytes: .max)?.identity, first.identity)
        var bytes = [UInt8](repeating: 0xFF, count: 4)
        XCTAssertEqual(files.readChunk(first.handle, at: 6, count: 2, into: &bytes), 2)
        XCTAssertEqual(bytes, [6, 7, 0xFF, 0xFF])
        XCTAssertEqual(files.readChunk(first.handle, at: 7, count: 4, into: &bytes), 2)
        XCTAssertEqual(bytes, [7, 8, 0xFF, 0xFF])
        XCTAssertEqual(files.readChunk(first.handle, at: 0, count: 4, into: &bytes), 4)
        XCTAssertEqual(bytes, [0, 1, 2, 3])
        for end in [9, 1 << 33] as [Int64] { XCTAssertEqual(files.readChunk(first.handle, at: end, count: 1, into: &bytes), 0) }
        XCTAssertNil(files.readChunk(first.handle, at: -1, count: 1, into: &bytes))
        XCTAssertNil(files.readChunk(first.handle, at: 0, count: 5, into: &bytes))
        Thread.sleep(forTimeInterval: 0.05)
        try Data(1 ..< 10).write(to: file)
        let second = try XCTUnwrap(files.openReadOnlyWithIdentity(file.path, maximumBytes: 9))
        XCTAssertNotEqual(second.identity, first.identity)
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(files.readChunk(second.handle, at: 0, count: 4, into: &bytes), 4)
        XCTAssertEqual(bytes, [1, 2, 3, 4])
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

    func testAppendingAndRangeReadsStayInsideOneRegularFile() throws {
        let file = root.appendingPathComponent("записи.bin")
        XCTAssertNil(files.append([1], to: file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try Data().write(to: file)
        let empty = try XCTUnwrap(files.readFile(file.path) { 0 ..< $0 })
        XCTAssertEqual(empty.bytes, [])
        XCTAssertEqual(empty.length, 0)
        XCTAssertEqual(files.append([1, 2, 3], to: file.path), 3)
        XCTAssertEqual(files.append([4, 5], to: file.path), 2)
        let tail = try XCTUnwrap(files.readFile(file.path) { $0 - 3 ..< $0 })
        XCTAssertEqual(tail.bytes, [3, 4, 5])
        XCTAssertEqual(tail.length, 5)
        XCTAssertEqual(files.readFile(file.path) { _ in 4 ..< 9 }?.bytes, [5])
        for path in [root.path, root.path + "/missing", file.path + "\0"] {
            XCTAssertNil(files.readFile(path) { 0 ..< $0 })
            XCTAssertNil(files.append([6], to: path))
        }
        XCTAssertEqual(try Data(contentsOf: file), Data([1, 2, 3, 4, 5]))
    }

    func testAPrivateDirectoryIsCreatedOnceAndFilesAreNotDirectories() throws {
        let directory = root.appendingPathComponent("private")
        XCTAssertFalse(files.isOwnedDirectory(directory.path))
        XCTAssertTrue(files.createPrivateDirectory(directory.path))
        XCTAssertTrue(files.isOwnedDirectory(directory.path))
        XCTAssertFalse(files.createPrivateDirectory(directory.path))
        XCTAssertFalse(files.createPrivateDirectory(root.path + "/missing/private"))
        XCTAssertFalse(files.createPrivateDirectory(root.path + "/other\0"))
        XCTAssertFalse(files.isOwnedDirectory(directory.path + "\0"))
        let file = directory.appendingPathComponent("file")
        try Data([1]).write(to: file)
        XCTAssertFalse(files.isOwnedDirectory(file.path))
        #if !os(Windows)
        let mode = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o700)
        #endif
    }

    func testFilesAndFoldersWorkAtEveryPathLength() throws {
        for length in [240, 246, 247, 248, 249, 258, 259, 260, 261, 400] {
            var parent = root.appendingPathComponent(String(length))
            while length - parent.path.utf16.count > 202 { parent.appendPathComponent(String(repeating: "p", count: 100)) }
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let folder = parent.appendingPathComponent(String(repeating: "f", count: length - parent.path.utf16.count - 1)).path
            let file = parent.appendingPathComponent(String(repeating: "d", count: length - parent.path.utf16.count - 1)).path
            XCTAssertEqual([folder.utf16.count, file.utf16.count], [length, length])

            XCTAssertTrue(files.createPrivateDirectory(folder), "\(length)")
            XCTAssertFalse(files.createPrivateDirectory(folder), "\(length)")
            XCTAssertTrue(files.isOwnedDirectory(folder), "\(length)")
            XCTAssertFalse(files.isLink(folder), "\(length)")
            XCTAssertEqual(files.withLockedDirectory(folder) { length }, length)
            XCTAssertEqual(try files.openFolder(folder).kind, .folder, "\(length)")
            try Data([1, 2]).write(to: URL(fileURLWithPath: folder).appendingPathComponent("member"))
            XCTAssertEqual(files.readFile(URL(fileURLWithPath: folder), member: "member", maximumBytes: 2)?.bytes, [1, 2], "\(length)")
            var members: [String: Data] = [:]
            XCTAssertTrue(try files.openFolder(folder).forEachMember { name, open in members[name ?? ""] = try open()?.read(upTo: 9) })
            XCTAssertEqual(members["member"], Data([1, 2]), "\(length)")

            try Data([3]).write(to: URL(fileURLWithPath: file))
            XCTAssertEqual(files.append([4, 5], to: file), 2, "\(length)")
            XCTAssertEqual(files.readFile(file) { 1 ..< $0 }?.bytes, [4, 5], "\(length)")
            XCTAssertEqual(files.readFile(URL(fileURLWithPath: file), maximumBytes: 3)?.bytes, [3, 4, 5], "\(length)")
            XCTAssertEqual(try files.openFile(file).read(upTo: 9), Data([3, 4, 5]), "\(length)")
            XCTAssertEqual(try files.withContents(of: URL(fileURLWithPath: file)) { $0 }, Data([3, 4, 5]), "\(length)")
            XCTAssertEqual(files.version(ofFile: file)?.size, 3, "\(length)")
            let saved = root.appendingPathComponent("saved").path
            try files.moveFile(file, toUnused: saved)
            XCTAssertNoThrow(try files.moveFile(saved, toUnused: file), "\(length)")
            try Data([6]).write(to: URL(fileURLWithPath: saved))
            try files.replaceItem(at: URL(fileURLWithPath: file), with: URL(fileURLWithPath: saved))
            XCTAssertEqual(files.readFile(URL(fileURLWithPath: file), maximumBytes: 1)?.bytes, [6], "\(length)")
            files.removeFile(file)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file), "\(length)")
            XCTAssertNil(try files.withContents(of: URL(fileURLWithPath: file)) { $0 }, "\(length)")
        }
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
        XCTAssertNil(files.readFile(link.path) { 0 ..< $0 })
        XCTAssertNil(files.append([7], to: link.path))
        XCTAssertNil(files.readFile(root, member: "TXT.rtf", maximumBytes: 7))
        XCTAssertEqual(link.followingLinks.path, target.followingLinks.path)
        files.removeFile(link.path)
        XCTAssertFalse(files.isLink(link.path))
        XCTAssertEqual(try Data(contentsOf: target), Data([5, 6]))
    }

    #if os(Windows)
    func testAFinishedDownloadHeldForAMomentKeepsItsName() throws {
        let staged = root.appendingPathComponent("staged"), name = try XCTUnwrap(PlatformDownloadName("report.pdf", fallbackExtension: nil))
        for expected in ["report.pdf", "report (1).pdf"] {
            try Data(expected.utf8).write(to: staged)
            try release(hold(staged, sharing: FILE_SHARE_READ), after: 0.3)
            let saved = root.appendingPathComponent(expected)
            XCTAssertEqual(name.copy(in: root.path) { try files.moveFile(staged.path, toUnused: $0) }, saved.path)
            XCTAssertEqual(try? Data(contentsOf: saved), Data(expected.utf8))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["report (1).pdf", "report.pdf"])
    }

    func testAFileSavedOverAnotherWaitsForEitherOfThem() throws {
        let file = root.appendingPathComponent("file"), next = root.appendingPathComponent("next")
        for held in [next, file] {
            try Data([1]).write(to: file)
            try Data([2]).write(to: next)
            try release(hold(held, sharing: FILE_SHARE_READ), after: 0.3)
            XCTAssertNoThrow(try files.replaceItem(at: file, with: next), held.lastPathComponent)
            XCTAssertEqual(try? Data(contentsOf: file), Data([2]), held.lastPathComponent)
        }
    }

    func testAFileHeldForLongIsLeftAsItWas() throws {
        let file = root.appendingPathComponent("file"), next = root.appendingPathComponent("next"), unused = root.appendingPathComponent("unused")
        try Data([1]).write(to: file)
        try Data([2]).write(to: next)
        let held = try hold(next, sharing: FILE_SHARE_READ)
        defer { CloseHandle(held) }
        XCTAssertThrowsError(try files.moveFile(next.path, toUnused: unused.path)) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteNoPermission) }
        XCTAssertThrowsError(try files.replaceItem(at: file, with: next))
        XCTAssertEqual(try [file, next].map { try Data(contentsOf: $0) }, [Data([1]), Data([2])])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["file", "next"])
    }

    func testAFileOnAShareKeepsItsServer() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "//localhost/C$"), "this computer has no administrative share")
        let file = root.appendingPathComponent("target")
        try Data([5, 6]).write(to: file)
        func share(_ url: URL) -> String { "//localhost/" + url.path.replacingOccurrences(of: ":", with: "$") }
        let paths = [share(file), share(file.resolvingSymlinksInPath())]
        let path = URL(fileURLWithPath: paths[0]).followingLinks.path
        let target = try XCTUnwrap(paths.first { $0 == path }, path)
        XCTAssertEqual(files.readFile(URL(fileURLWithPath: target), maximumBytes: 2)?.bytes, [5, 6])
        XCTAssertEqual(URL(fileURLWithPath: paths[0] + ".gone").followingLinks.path, paths[0] + ".gone")
    }
    #endif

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
        XCTAssertFalse(files.isOwnedDirectory(link.path))
        for path in paths {
            XCTAssertNil(files.withLockedDirectory(path) { XCTFail(path) })
        }
    }

    func testVersionChangesWithTheContentsTheDateAndTheFile() throws {
        let file = root.appendingPathComponent("picture-\u{e9}"), other = root.appendingPathComponent("other")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try Data([1, 2, 3]).write(to: file)
        try Data([4, 5, 6]).write(to: other)
        for path in [file.path, other.path] { try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path) }
        let first = try XCTUnwrap(files.version(ofFile: file.path))
        XCTAssertEqual(first.size, 3)
        XCTAssertEqual(files.version(ofFile: file.path)?.stamp, first.stamp)
        XCTAssertNotEqual(files.version(ofFile: other.path)?.stamp, first.stamp)

        try FileManager.default.setAttributes([.modificationDate: date.addingTimeInterval(1)], ofItemAtPath: file.path)
        XCTAssertNotEqual(files.version(ofFile: file.path)?.stamp, first.stamp)
        try FileManager.default.removeItem(at: file)
        XCTAssertNil(files.version(ofFile: file.path))
        try FileManager.default.moveItem(at: other, to: file)
        XCTAssertNotEqual(files.version(ofFile: file.path)?.stamp, first.stamp)
        XCTAssertNil(files.version(ofFile: file.path + "\0"))
    }

    func testOnlyAnExistingProcessIsRunning() {
        #if os(Windows)
        let system: Int32 = 4
        #else
        let system: Int32 = 1
        #endif
        XCTAssertTrue(files.isProcessRunning(ProcessInfo.processInfo.processIdentifier))
        XCTAssertTrue(files.isProcessRunning(system))
        XCTAssertFalse(files.isProcessRunning(.max))
    }

    #if canImport(Glibc)
    func testNamedPipeIsRejectedWithoutWaitingForAWriter() throws {
        let pipe = root.appendingPathComponent("pipe")
        XCTAssertEqual(mkfifo(pipe.path, 0o600), 0)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            let files = Platform.headless().regularFiles
            XCTAssertNil(files.readFile(pipe, maximumBytes: 8))
            XCTAssertNil(files.openReadOnly(pipe.path, maximumBytes: 8, followLinks: true))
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
