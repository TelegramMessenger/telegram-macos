import XCTest
@testable import LocalAnimationsCore

final class RemoteAnimationsCacheTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        super.setUp()
        self.root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("remote-animations-cache-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: self.root); super.tearDown() }

    private let content = Data("lottie content".utf8)

    private lazy var cache = RemoteAnimationsCache(directory: root.appendingPathComponent("cache").path)
    private lazy var sha = remoteAnimationSha256(content)

    private func plantLink(at path: String, to destination: String) throws {
        do { try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: destination) } catch {
            #if os(Windows)
            throw XCTSkip("Creating symbolic links is unavailable on this host")
            #else
            throw error
            #endif
        }
    }

    func testVerifiedRoundTrip() {
        XCTAssertTrue(cache.write(content, sha256: sha))
        XCTAssertEqual(cache.read(size: Int64(content.count), sha256: sha), content)
        #if !os(Windows)
        var info = stat()
        XCTAssertEqual(lstat(cache.directory, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o700)
        XCTAssertEqual(lstat(cache.path(sha256: sha), &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        #endif
    }

    func testADamagedFileIsWrittenAgain() {
        XCTAssertTrue(cache.prepareDirectory())
        FileManager.default.createFile(atPath: cache.path(sha256: sha), contents: Data("cut".utf8))
        XCTAssertTrue(cache.write(content, sha256: sha))
        XCTAssertEqual(cache.read(size: Int64(content.count), sha256: sha), content)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.directory), ["\(sha).tgs"])
    }

    func testAFolderNamedInAnyAlphabet() {
        let cache = RemoteAnimationsCache(directory: root.appendingPathComponent("Кэш 動画 é").path)
        XCTAssertTrue(cache.write(content, sha256: sha))
        XCTAssertTrue(cache.write(content, sha256: sha))
        XCTAssertEqual(cache.read(size: Int64(content.count), sha256: sha), content)
        #if os(Linux)
        let slashed = RemoteAnimationsCache(directory: root.path + "//é")
        XCTAssertTrue(slashed.write(content, sha256: sha))
        XCTAssertEqual(slashed.read(size: Int64(content.count), sha256: sha), content)
        #endif
    }

    func testSameSizeDifferentBytesAreRejected() {
        XCTAssertTrue(cache.prepareDirectory())
        var forged = content; forged[0] ^= 0x01
        FileManager.default.createFile(atPath: cache.path(sha256: sha), contents: forged)
        XCTAssertNil(cache.read(size: Int64(content.count), sha256: sha))
    }

    func testSymlinkIsRejected() throws {
        XCTAssertTrue(cache.prepareDirectory())
        let target = self.root.appendingPathComponent("target").path
        FileManager.default.createFile(atPath: target, contents: content)
        try plantLink(at: cache.path(sha256: sha), to: target)
        XCTAssertNil(cache.read(size: Int64(content.count), sha256: sha))
    }

    func testOversizedAndNonRegularFilesAreRejected() {
        XCTAssertTrue(cache.prepareDirectory())
        FileManager.default.createFile(atPath: cache.path(sha256: sha), contents: content + Data(count: 1_000_000))
        XCTAssertNil(cache.read(size: Int64(content.count), sha256: sha))
        try? FileManager.default.removeItem(atPath: cache.path(sha256: sha))
        XCTAssertNoThrow(try FileManager.default.createDirectory(atPath: cache.path(sha256: sha), withIntermediateDirectories: false))
        XCTAssertNil(cache.read(size: Int64(content.count), sha256: sha))
    }

    func testSymlinkedCacheDirectoryIsRefused() throws {
        let elsewhere = self.root.appendingPathComponent("elsewhere").path
        XCTAssertNoThrow(try FileManager.default.createDirectory(atPath: elsewhere, withIntermediateDirectories: false))
        try plantLink(at: cache.directory, to: elsewhere)
        XCTAssertFalse(cache.prepareDirectory())
        XCTAssertFalse(cache.write(content, sha256: sha))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere), [])
    }

    func testWriteReplacesAPlantedSymlinkInsteadOfFollowingIt() throws {
        XCTAssertTrue(cache.prepareDirectory())
        let victim = self.root.appendingPathComponent("victim").path
        FileManager.default.createFile(atPath: victim, contents: Data("keep".utf8))
        try plantLink(at: cache.path(sha256: sha), to: victim)
        XCTAssertTrue(cache.write(content, sha256: sha))
        XCTAssertEqual(FileManager.default.contents(atPath: victim), Data("keep".utf8))
        XCTAssertEqual(cache.read(size: Int64(content.count), sha256: sha), content)
    }
}
