import BoundedInflate
import Foundation
import XCTest
@testable import ZipArchive

#if os(Linux)
private let fileSizeLimit = __rlimit_resource_t(RLIMIT_FSIZE.rawValue)
#else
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
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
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
            let name = ["empty", "Привет.txt", "日本語.bin", "👩‍👩‍👧 photo.jpg", "plain.txt", "%20#?.zip", "noise"][index]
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
            try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent(name), withDestinationURL: target)
        }
        try ZipArchive.write([folder], to: zip)
        let entries = try Archive(Data(contentsOf: zip)).entries
        XCTAssertEqual(Set(entries.map(\.name)), ["album/1.txt", "album/deep/er/2.txt", "album/.hidden"])
    }

    func testALinkThatIsPickedItselfStoresItsTargetUnderItsOwnName() throws {
        let link = root.appendingPathComponent("name of the link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file("target", Data([7])))
        try ZipArchive.write([link], to: zip)
        let entries = try Archive(Data(contentsOf: zip)).entries
        XCTAssertEqual(entries.map(\.name), ["name of the link"])
        XCTAssertEqual(entries.map(\.data), [Data([7])])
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
        XCTAssertNil(try ZipSource(path: root.path, name: "folder").open())
    }

    func testASocketStillFailsTheArchiveAsItDidBefore() throws {
        let folder = root.appendingPathComponent("sockets")
        _ = try file("sockets/regular", Data([1]))
        guard mknod(folder.appendingPathComponent("socket").path, S_IFSOCK | 0o600, 0) == 0 else { return }
        XCTAssertThrowsError(try ZipArchive.write([folder], to: zip)) { XCTAssertEqual($0 as? ZipError, .zipFail) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: zip.path))
    }

    func testFilesThatCannotBeReadOrWrittenFailAndLeaveNoArchive() throws {
        let good = try file("good", Data([1]))
        XCTAssertThrowsError(try ZipArchive.write([good, root.appendingPathComponent("missing")], to: zip)) { XCTAssertEqual($0 as? ZipError, .zipFail) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: zip.path))
        XCTAssertThrowsError(try ZipArchive.write([good], to: root)) { XCTAssertEqual($0 as? ZipError, .zipFail) }
        XCTAssertThrowsError(try ZipArchive.write([good], to: root.appendingPathComponent("no/folder.zip"))) { XCTAssertEqual($0 as? ZipError, .zipFail) }
        let folder = open(root.path, O_RDONLY)
        defer { close(folder) }
        let writer = try ZipWriter(zip.path)
        XCTAssertThrowsError(try writer.add(folder, name: "a", modified: nil) { false }) { XCTAssertEqual($0 as? ZipError, .zipFail) }
    }

    func testADiskThatFillsUpFailsAndLeavesNoArchive() throws {
        var state: UInt32 = 1
        let noise = Data((0 ..< 300_000).map { _ in state = state &* 1_664_525 &+ 1_013_904_223; return UInt8(state >> 24) })
        let urls = try [file("noise", noise), file("small", Data([1]))]
        try ZipArchive.write(urls, to: zip)
        let size = try Data(contentsOf: zip).count
        var limit = rlimit()
        XCTAssertEqual(getrlimit(fileSizeLimit, &limit), 0)
        let handler = signal(SIGXFSZ, SIG_IGN), original = limit
        defer {
            var original = original
            setrlimit(fileSizeLimit, &original)
            signal(SIGXFSZ, handler)
        }
        for available in [0, 20, 100_000, size - 100, size - 1, size] {
            limit.rlim_cur = rlim_t(available)
            XCTAssertEqual(setrlimit(fileSizeLimit, &limit), 0)
            let result = Result { try ZipArchive.write(urls, to: zip) }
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
        XCTAssertEqual(truncate(sparse.path, off_t(ZipArchive.sizeLimit)), 0)
        XCTAssertThrowsError(try ZipArchive.write([sparse, file("one more", Data([1]))], to: zip)) { XCTAssertEqual($0 as? ZipError, .sizeLimit) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: zip.path))
    }

    func testManyEntriesUseTheZip64Record() throws {
        let empty = open(try file("empty").path, O_RDONLY)
        defer { close(empty) }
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
