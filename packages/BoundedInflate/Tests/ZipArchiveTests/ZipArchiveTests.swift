import BoundedInflate
import Foundation
import XCTest
@testable import ZipArchive
#if os(Windows)
import WinSDK

private let oddName = "%20#&.zip"
#else
private let oddName = "%20#?.zip"
#endif

#if os(Linux)
private let fileSizeLimit = __rlimit_resource_t(RLIMIT_FSIZE.rawValue)
#elseif !os(Windows)
private let fileSizeLimit = RLIMIT_FSIZE
#endif

final class ZipArchiveTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")
    private var zip: URL { root.appendingPathComponent("archive.zip") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("zip-archive-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ path: String, _ data: Data = Data(), modified: Date? = nil) throws -> URL {
        let url = root.appendingPathComponent(path)
        try makeFolder(url.deletingLastPathComponent())
        try data.write(to: url)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        return url
    }

    private func local(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    func testFilesOfEverySizeComeBackWithTheirNames() throws {
        var expected: [String: Data] = [:]
        for (index, size) in [0, 1, 16383, 16384, 16385, 65536, 1_000_003].enumerated() {
            let name = ["empty", "Привет.txt", "日本語.bin", "👩‍👩‍👧 photo.jpg", "plain.txt", oddName, "noise"][index]
            var state = UInt32(size)
            expected[name] = index == 6 ? Data((0 ..< size).map { _ in state = state &* 1_664_525 &+ 1_013_904_223; return UInt8(state >> 24) }) : Data(repeating: 0x61, count: size)
        }
        let urls = try expected.sorted { $0.key < $1.key }.map { try file($0.key, $0.value) }
        try ZipArchive.write(urls, to: zip)
        let archive = try Archive(Data(contentsOf: zip))
        XCTAssertEqual(archive.entries.map(\.name), urls.map(\.lastPathComponent))
        for entry in archive.entries {
            XCTAssertEqual(entry.data, expected[entry.name], entry.name)
            XCTAssertEqual(entry.flags, entry.name.utf8.allSatisfy { $0 < 0x80 } ? 2 : 0x802, entry.name)
            XCTAssertEqual(entry.isText, !["empty", "noise"].contains(entry.name), entry.name)
        }
    }

    func testAFolderKeepsItsStructureWithoutEmptyFoldersAndLinks() throws {
        let secret = try file("outside/secret"), folder = root.appendingPathComponent("album")
        _ = try (file("album/1.txt", Data([1])), file("album/deep/er/2.txt", Data([2])), file("album/.hidden", Data([3])))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("nothing"), withIntermediateDirectories: true)
        for (name, target) in [("link", secret), ("folder link", secret.deletingLastPathComponent()), ("broken", root.appendingPathComponent("missing"))] {
            try link(folder.appendingPathComponent(name), to: target)
        }
        try ZipArchive.write([folder], to: zip)
        let entries = try Archive(Data(contentsOf: zip)).entries
        XCTAssertEqual(Set(entries.map(\.name)), ["album/1.txt", "album/deep/er/2.txt", "album/.hidden"])
        for name in ["deep", "link", "folder link", "broken"] { XCTAssertNil(try ZipFile(reading: folder.appendingPathComponent(name).path), name) }
    }

    func testAFolderDeeperThanAShortPathKeepsEveryFile() throws {
        let folders = (1 ... 6).map { String(repeating: "\($0)", count: 60) }
        let names = (0 ... 6).map { (["album"] + folders.prefix($0) + ["file"]).joined(separator: "/") }
        for name in names { _ = try file(name, Data(name.utf8)) }
        try ZipArchive.write([root.appendingPathComponent("album")], to: zip)
        let entries = try Archive(Data(contentsOf: zip)).entries
        XCTAssertEqual(entries.map(\.name).sorted(), names.sorted())
        for entry in entries { XCTAssertEqual(entry.data, Data(entry.name.utf8)) }
    }

    func testALinkThatIsPickedItselfStoresItsTargetUnderItsOwnName() throws {
        let link = root.appendingPathComponent("name of the link")
        do {
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file("target", Data([7])))
        } catch {
            #if os(Windows)
            throw XCTSkip("Creating symbolic links is unavailable on this host")
            #else
            throw error
            #endif
        }
        try ZipArchive.write([link], to: zip)
        let entries = try Archive(Data(contentsOf: zip)).entries
        XCTAssertEqual(entries.map(\.name), ["name of the link"])
        XCTAssertEqual(entries.map(\.data), [Data([7])])
    }

    func testALinkToAFolderThatIsPickedItselfStoresTheFilesOfTheFolder() throws {
        let picked = root.appendingPathComponent("name of the link")
        _ = try (file("album/1.txt", Data([1])), file("album/deep/2.txt", Data([2])))
        guard (try? FileManager.default.createSymbolicLink(at: picked, withDestinationURL: root.appendingPathComponent("album"))) != nil else { throw XCTSkip("Creating symbolic links is unavailable on this host") }
        try ZipArchive.write([picked], to: zip)
        let entries = try Archive(Data(contentsOf: zip)).entries.sorted { $0.name < $1.name }
        XCTAssertEqual(entries.map(\.name), ["name of the link/1.txt", "name of the link/deep/2.txt"])
        XCTAssertEqual(entries.map(\.data), [Data([1]), Data([2])])
    }

    func testDatesAreLocalAndThoseThatDoNotFitAreClamped() throws {
        XCTAssertEqual(ZipWriter.dosTime(local(1980, 1, 1)), 0x0021_0000)
        XCTAssertEqual(ZipWriter.dosTime(local(2024, 2, 29, 23, 59, 59)), (44 << 9 | 2 << 5 | 29) << 16 | 23 << 11 | 59 << 5 | 29)
        XCTAssertEqual(ZipWriter.dosTime(local(2107, 12, 31, 23, 59, 58)), 0xff9f_bf7d)
        for year in [1, 1970, 1979] { XCTAssertEqual(ZipWriter.dosTime(local(year, 6, 1)), 0x0021_0000, "\(year)") }
        for year in [2108, 9999] { XCTAssertEqual(ZipWriter.dosTime(local(year, 6, 1)), 0xff9f_bf7d, "\(year)") }
        XCTAssertEqual(ZipWriter.dosTime(.distantPast), 0x0021_0000)
        XCTAssertEqual(ZipWriter.dosTime(.distantFuture), 0xff9f_bf7d)
        XCTAssertEqual(ZipWriter.dosTime(nil), 0x0020_0000)

        try ZipArchive.write([file("dated", modified: local(2001, 9, 9, 1, 46, 40))], to: zip)
        XCTAssertEqual(try Archive(Data(contentsOf: zip)).entries.map(\.time), [(21 << 9 | 9 << 5 | 9) << 16 | 1 << 11 | 46 << 5 | 20])
    }

    func testFilesFromBeforeAndAfterTheRangeOfDatesKeepTheNearestDate() throws {
        let old = try file("old", modified: Date(timeIntervalSince1970: 0)), new = try file("new", modified: Date(timeIntervalSince1970: 7_258_118_400))
        try ZipArchive.write([old, new], to: zip)
        XCTAssertEqual(try Archive(Data(contentsOf: zip)).entries.map(\.time), [0x0021_0000, 0xff9f_bf7d])
    }

    func testProgressGrowsWithTheSizesAndEndsAtOne() throws {
        var progress: [Double] = []
        try ZipArchive.write([file("a", Data(count: 100)), file("b", Data(count: 300))], to: zip) { progress.append($0) }
        XCTAssertEqual(progress, [0, 0.25, 1, 1])
        progress = []
        try ZipArchive.write([file("empty")], to: zip) { progress.append($0) }
        XCTAssertEqual(progress, [0, 1, 1])
    }

    func testProgressStaysAtOneWhenAFileGrowsAfterTheListing() throws {
        let urls = try [file("a", Data(count: 100)), file("b", Data(count: 300))]
        var checks = 0, progress: [Double] = []
        try ZipArchive.write(urls, to: zip, progress: { progress.append($0) }) {
            checks += 1
            if checks == 3 { try? Data(count: 5000).write(to: urls[1]) }
            return false
        }
        XCTAssertEqual(progress, [0, 0.25, 1, 1])
        XCTAssertEqual(progress, progress.sorted())
    }

    func testCancellingLeavesNoArchiveAndIsReported() throws {
        let urls = try [file("a", Data(count: 100)), file("large", Data(count: 5 << 20))]
        for allowed in 0 ... 9 {
            var checks = 0, last = -1.0
            let finished = try ZipArchive.write(urls, to: zip, progress: { last = $0 }) {
                checks += 1
                return checks > allowed
            }
            XCTAssertEqual(finished, allowed == 9, "\(allowed)")
            XCTAssertEqual(checks, min(allowed + 1, 9), "two checks for the sizes, two for the files, one for each megabyte")
            XCTAssertEqual(FileManager.default.fileExists(atPath: zip.path), allowed == 9, "\(allowed)")
            XCTAssertEqual(last == 1, allowed == 9, "\(allowed)")
        }
    }

    #if !os(Windows)
    func testPipesAndDevicesInAFolderAreSkippedWithoutWaiting() throws {
        let folder = root.appendingPathComponent("mixed"), pipe = folder.appendingPathComponent("pipe")
        _ = try (file("mixed/first", Data([1])), file("mixed/deep/second", Data([2])))
        XCTAssertEqual(mkfifo(pipe.path, 0o600), 0)
        let target = zip, done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = try? ZipArchive.write([folder], to: target)
            done.signal()
        }
        let finished = done.wait(timeout: .now() + 20) == .success
        if !finished { close(open(pipe.path, O_WRONLY | O_NONBLOCK)) }
        XCTAssertTrue(finished, "the pipe blocked the archive")
        XCTAssertEqual(Set(try Archive(Data(contentsOf: zip)).entries.map(\.name)), ["mixed/first", "mixed/deep/second"])

        let deadline = Date().addingTimeInterval(2)
        XCTAssertTrue(try ZipArchive.write([URL(fileURLWithPath: "/dev/zero"), folder.appendingPathComponent("first")], to: zip, isCancelled: { Date() > deadline }))
        XCTAssertEqual(try Archive(Data(contentsOf: zip)).entries.map(\.name), ["first"])
    }

    func testASocketStillFailsTheArchiveAsItDidBefore() throws {
        let folder = root.appendingPathComponent("sockets")
        _ = try file("sockets/regular", Data([1]))
        guard mknod(folder.appendingPathComponent("socket").path, S_IFSOCK | 0o600, 0) == 0 else { return }
        XCTAssertThrowsError(try ZipArchive.write([folder], to: zip)) { XCTAssertEqual($0 as? ZipError, .zipFail) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: zip.path))
    }
    #endif

    func testAFolderThatCannotBeListedFailsWhereverItIsAndLeavesNoArchive() throws {
        let album = root.appendingPathComponent("album"), first = try file("album/1.txt", Data([1]))
        _ = try (file("album/closed/2.txt"), file("album/deep/er/closed/3.txt"), file("album/zz/4.txt", Data([4])))
        #if !os(Windows)
        try XCTSkipIf(geteuid() == 0, "root reads every folder")
        #endif
        for (closed, picked) in [("album/closed", [album]), ("album/deep/er/closed", [first, album]), ("album", [album])] {
            let open = try denyListing(root.appendingPathComponent(closed))
            defer { open() }
            XCTAssertThrowsError(try ZipArchive.write(picked, to: zip), closed) { XCTAssertEqual($0 as? ZipError, .zipFail) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: zip.path), closed)
        }
        try ZipArchive.write([album], to: zip)
        XCTAssertEqual(try Archive(Data(contentsOf: zip)).entries.count, 4)
    }

    func testClosedSystemFoldersAreLeftOutAtTheRootOfAVolumeOnly() throws {
        let volume = root.appendingPathComponent("volume"), listed = root.appendingPathComponent("volume/$RECYCLE.BIN/S-1-5-21")
        _ = try (file("volume/docs/1", Data([1])), file("volume/$RECYCLE.BIN/S-1-5-21/2"), file("volume/.fseventsd/3", Data([3])))
        let system = ["lost+found", ".Trashes", ".Spotlight-V100", ".DocumentRevisions-V100", ".TemporaryItems", ".Trash", ".Trash-1000", "System Volume Information"].map(volume.appendingPathComponent)
        for folder in system { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        #if !os(Windows)
        try XCTSkipIf(geteuid() == 0, "root reads every folder")
        #endif
        let isRoot = { (path: String) in path == volume.path + "/" }
        func names(_ picked: URL, _ isRoot: (String) -> Bool) throws -> Set<String> {
            Set(try ZipSource.files(in: [picked], isVolumeRoot: isRoot)?.map(\.name) ?? [])
        }
        for closed in system + [listed] {
            let open = try denyListing(closed)
            defer { open() }
            let rest: Set = ["volume/docs/1", "volume/.fseventsd/3"]
            XCTAssertEqual(try names(volume, isRoot), closed == listed ? rest : rest.union(["volume/$RECYCLE.BIN/S-1-5-21/2"]), closed.path)
            XCTAssertThrowsError(try names(volume) { _ in false }, closed.path)
            XCTAssertThrowsError(try names(root, { $0 == self.root.path + "/" }), closed.path)
            XCTAssertThrowsError(try names(closed, isRoot), closed.path)
        }
        for name in ["docs", ".Trash-", ".Trash-1000x", ".Trash-x"] {
            let folder = volume.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let open = try denyListing(folder)
            defer { open() }
            XCTAssertThrowsError(try names(volume, isRoot), name)
        }
    }

    func testTheRootOfAVolumeIsTold() {
        XCTAssertFalse(ZipSource.isVolumeRoot(root.path + "/"))
        #if os(Windows)
        XCTAssertTrue(ZipSource.isVolumeRoot("C:/"))
        #else
        for path in ["/", "/dev/"] { XCTAssertTrue(ZipSource.isVolumeRoot(path), path) }
        XCTAssertFalse(ZipSource.isVolumeRoot("/usr/bin/"))
        #endif
    }

    func testCancellingStopsTheWalkOfAFolder() throws {
        for index in 0 ..< 50 { _ = try file("album/\(index)/file") }
        var checks = 0
        XCTAssertFalse(try ZipArchive.write([root.appendingPathComponent("album")], to: zip) {
            checks += 1
            return checks == 3
        })
        XCTAssertEqual(checks, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: zip.path))
    }

    func testFilesThatCannotBeReadOrWrittenFailAndLeaveNoArchive() throws {
        let good = try file("good", Data([1]))
        XCTAssertThrowsError(try ZipArchive.write([good, root.appendingPathComponent("missing")], to: zip)) { XCTAssertEqual($0 as? ZipError, .zipFail) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: zip.path))
        XCTAssertThrowsError(try ZipArchive.write([good], to: root)) { XCTAssertEqual($0 as? ZipError, .zipFail) }
        XCTAssertThrowsError(try ZipArchive.write([good], to: root.appendingPathComponent("no/folder.zip"))) { XCTAssertEqual($0 as? ZipError, .zipFail) }
        #if os(Windows)
        let folder = try ZipFile(handle: FileHandle(forReadingFrom: root))
        #else
        let folder = ZipFile(descriptor: open(root.path, O_RDONLY))
        #endif
        defer { folder.close() }
        let writer = try ZipWriter(zip.path)
        XCTAssertThrowsError(try writer.add(folder, name: "a", modified: nil) { false }) { XCTAssertEqual($0 as? ZipError, .zipFail) }
    }

    #if os(Windows)
    private func longPath(_ url: URL) -> [UInt16] {
        Array(("\\\\?\\" + url.path.replacingOccurrences(of: "/", with: "\\")).utf16) + [0]
    }

    private func makeFolder(_ url: URL) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try makeFolder(url.deletingLastPathComponent())
        XCTAssertTrue(CreateDirectoryW(longPath(url), nil), url.path)
    }

    private func link(_ url: URL, to target: URL) throws {
        if (try? FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)) == nil {
            try run("cmd", ["/c", "mklink", "/J"], [url, target])
        }
    }

    private func run(_ program: String, _ options: [String], _ urls: [URL], _ rest: [String] = []) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\\(program).exe")
        process.arguments = options + urls.map { $0.path.replacingOccurrences(of: "/", with: "\\") } + rest
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(program) \(urls)")
    }

    private func denyListing(_ folder: URL) throws -> () -> Void {
        try run("icacls", [], [folder], ["/deny", "*S-1-1-0:(RD)", "/L"])
        return { try? self.run("icacls", [], [folder], ["/remove:d", "*S-1-1-0", "/L"]) }
    }

    func testADriveWithAClosedSystemFolderIsPacked() throws {
        _ = try (file("drive/docs/1", Data([1])), file("drive/System Volume Information/2"))
        let letter = try XCTUnwrap("PQRSTUVWXY".first { !FileManager.default.fileExists(atPath: "\($0):/") })
        try run("subst", ["\(letter):"], [root.appendingPathComponent("drive")])
        defer { try? run("subst", ["\(letter):", "/D"], []) }
        let open = try denyListing(root.appendingPathComponent("drive/System Volume Information"))
        defer { open() }
        try ZipArchive.write([URL(fileURLWithPath: "\(letter):\\")], to: zip)
        XCTAssertEqual(try Archive(Data(contentsOf: zip)).entries.map(\.name), ["\(letter)/docs/1"])
    }

    func testAJunctionWithoutReadRightsIsLeftOut() throws {
        let folder = root.appendingPathComponent("Documents"), junction = folder.appendingPathComponent("My Music")
        _ = try (file("Documents/1.txt"), file("Music/3.txt"))
        try run("cmd", ["/c", "mklink", "/J"], [junction, root.appendingPathComponent("Music")])
        let open = try denyListing(junction)
        defer { open() }
        try ZipArchive.write([folder], to: zip)
        XCTAssertEqual(try Archive(Data(contentsOf: zip)).entries.map(\.name), ["Documents/1.txt"])

        let parent = (1 ... 5).reduce(root) { $0.appendingPathComponent(String(repeating: "\($1)", count: 60)) }, deep = parent.appendingPathComponent("Documents")
        try makeFolder(parent)
        XCTAssertTrue(MoveFileExW(longPath(folder), longPath(deep), 0))
        defer { XCTAssertTrue(MoveFileExW(longPath(deep), longPath(folder), 0)) }
        try ZipArchive.write([deep], to: zip)
        XCTAssertEqual(try Archive(Data(contentsOf: zip)).entries.map(\.name), ["Documents/1.txt"])
    }

    private func write(_ urls: [URL], whenOnlyFit count: Int) throws {
        var other: HANDLE?
        defer { CloseHandle(other) }
        try ZipArchive.write(urls, to: zip, isCancelled: {
            guard other == nil, FileManager.default.fileExists(atPath: zip.path) else { return false }
            other = CreateFileW(Array(zip.path.utf16) + [0], GENERIC_READ, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING), 0, nil)
            var range = OVERLAPPED()
            range.Offset = DWORD(count)
            XCTAssertTrue(LockFileEx(other, DWORD(LOCKFILE_EXCLUSIVE_LOCK), 0, .max, 0, &range))
            return false
        })
    }
    #else
    private func denyListing(_ folder: URL) throws -> () -> Void {
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        return { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
    }

    private func makeFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    private func link(_ url: URL, to target: URL) throws {
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
    }

    private func write(_ urls: [URL], whenOnlyFit count: Int) throws {
        var limit = rlimit()
        XCTAssertEqual(getrlimit(fileSizeLimit, &limit), 0)
        let handler = signal(SIGXFSZ, SIG_IGN), original = limit
        defer {
            var original = original
            setrlimit(fileSizeLimit, &original)
            signal(SIGXFSZ, handler)
        }
        limit.rlim_cur = rlim_t(count)
        XCTAssertEqual(setrlimit(fileSizeLimit, &limit), 0)
        try ZipArchive.write(urls, to: zip)
    }
    #endif

    func testADiskThatFillsUpFailsAndLeavesNoArchive() throws {
        var state: UInt32 = 1
        let noise = Data((0 ..< 300_000).map { _ in state = state &* 1_664_525 &+ 1_013_904_223; return UInt8(state >> 24) })
        let urls = try [file("noise", noise), file("small", Data([1]))]
        try ZipArchive.write(urls, to: zip)
        let size = try Data(contentsOf: zip).count
        try FileManager.default.removeItem(at: zip)
        for available in [0, 20, 100_000, size - 100, size - 1, size] {
            let result = Result { try write(urls, whenOnlyFit: available) }
            if available == size {
                XCTAssertNoThrow(try result.get())
            } else {
                XCTAssertThrowsError(try result.get(), "\(available)") { XCTAssertEqual($0 as? ZipError, .zipFail) }
            }
            XCTAssertEqual(FileManager.default.fileExists(atPath: zip.path), available == size, "\(available)")
        }
    }

    func testMoreThanTheSizeLimitIsRefusedBeforeAnythingIsWritten() throws {
        let sparse = try file("sparse")
        let handle = try FileHandle(forWritingTo: sparse)
        handle.truncateFile(atOffset: UInt64(ZipArchive.sizeLimit))
        handle.closeFile()
        XCTAssertThrowsError(try ZipArchive.write([sparse, file("one more", Data([1]))], to: zip)) { XCTAssertEqual($0 as? ZipError, .sizeLimit) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: zip.path))
    }

    func testManyEntriesUseTheZip64Record() throws {
        let empty = try XCTUnwrap(ZipFile(reading: file("empty").path))
        defer { empty.close() }
        for count in [0, 1, 65534, 65535, 65537] {
            let writer = try ZipWriter(zip.path)
            for index in 0 ..< count { _ = try writer.add(empty, name: "\(index)", modified: nil) { false } }
            try writer.finish()
            let archive = try Archive(Data(contentsOf: zip))
            XCTAssertEqual(archive.isZip64, count >= 65535, "\(count)")
            XCTAssertEqual(archive.entries.count, count)
            XCTAssertEqual(archive.entries.last?.name, count == 0 ? nil : "\(count - 1)")
        }
    }
}

private struct Archive {
    struct Entry {
        let name: String, flags: Int, time: Int, isText: Bool, data: Data
    }

    struct Malformed: Error {}

    private(set) var entries: [Entry] = []
    private(set) var isZip64 = false

    init(_ data: Data) throws {
        let bytes = [UInt8](data)
        func number(_ offset: Int, _ size: Int) throws -> Int {
            guard offset >= 0, offset + size <= bytes.count else { throw Malformed() }
            return bytes[offset ..< offset + size].reversed().reduce(0) { $0 << 8 | Int($1) }
        }
        let end = bytes.count - 22
        guard try number(end, 4) == 0x0605_4b50, try number(end + 20, 2) == 0 else { throw Malformed() }
        var count = try number(end + 10, 2), offset = try number(end + 16, 4), size = try number(end + 12, 4), record = end
        if count == 0xffff {
            record = try number(end - 12, 8)
            guard try number(end - 20, 4) == 0x0706_4b50, try number(record, 4) == 0x0606_4b50, try number(record + 4, 8) == 44, record + 56 == end - 20 else { throw Malformed() }
            (isZip64, count, size, offset) = try (true, number(record + 32, 8), number(record + 40, 8), number(record + 48, 8))
        }
        guard offset + size == record else { throw Malformed() }
        var next = 0
        for _ in 0 ..< count {
            guard try number(offset, 4) == 0x0201_4b50 else { throw Malformed() }
            let length = try number(offset + 28, 2), header = try number(offset + 42, 4), compressed = try number(offset + 20, 4), original = try number(offset + 24, 4)
            let start = header + 30 + length, name = bytes[offset + 46 ..< offset + 46 + length]
            guard header == next, try number(header, 4) == 0x0403_4b50, bytes[header + 6 ..< header + 30] == bytes[offset + 8 ..< offset + 32], bytes[header + 30 ..< start] == name else { throw Malformed() }
            guard let data = BoundedInflate.decompress(Data(bytes[start ..< start + compressed]), format: .raw, maximumOutputSize: original), data.count == original, Self.crc(data) == (try number(offset + 16, 4)) else { throw Malformed() }
            entries.append(try Entry(name: String(decoding: name, as: UTF8.self), flags: number(offset + 8, 2), time: number(offset + 12, 4), isText: number(offset + 36, 2) == 1, data: data))
            next = start + compressed
            offset += 46 + length
        }
        guard offset == record else { throw Malformed() }
    }

    private static func crc(_ data: Data) -> Int {
        var value: UInt32 = .max
        for byte in data {
            value ^= UInt32(byte)
            for _ in 0 ..< 8 { value = value >> 1 ^ (value & 1 == 1 ? 0xedb8_8320 : 0) }
        }
        return Int(~value)
    }
}
