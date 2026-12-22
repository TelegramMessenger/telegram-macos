import XCTest
@testable import LocalAnimations

final class RemoteAnimationsCacheTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        super.setUp()
        self.root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("remote-animations-cache-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: self.root)
        super.tearDown()
    }

    private let content = Data("lottie content".utf8)

    private lazy var cache = RemoteAnimationsCache(directory: root.appendingPathComponent("cache").path)
    private lazy var sha = remoteAnimationSha256(content)

    func testVerifiedRoundTrip() {
        XCTAssertTrue(cache.write(content, sha256: sha))
        XCTAssertEqual(cache.read(size: Int64(content.count), sha256: sha), content)
        var info = stat()
        XCTAssertEqual(lstat(cache.directory, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o700)
        XCTAssertEqual(lstat(cache.path(sha256: sha), &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
    }

    func testSameSizeDifferentBytesAreRejected() {
        XCTAssertTrue(cache.prepareDirectory())
        var forged = content
        forged[0] ^= 0x01
        FileManager.default.createFile(atPath: cache.path(sha256: sha), contents: forged)
        XCTAssertNil(cache.read(size: Int64(content.count), sha256: sha))
    }

    func testSymlinkIsRejected() {
        XCTAssertTrue(cache.prepareDirectory())
        let target = self.root.appendingPathComponent("target").path
        FileManager.default.createFile(atPath: target, contents: content)
        XCTAssertEqual(symlink(target, cache.path(sha256: sha)), 0)
        XCTAssertNil(cache.read(size: Int64(content.count), sha256: sha))
    }

    func testOversizedAndNonRegularFilesAreRejected() {
        XCTAssertTrue(cache.prepareDirectory())
        FileManager.default.createFile(atPath: cache.path(sha256: sha), contents: content + Data(count: 1_000_000))
        XCTAssertNil(cache.read(size: Int64(content.count), sha256: sha))
        try? FileManager.default.removeItem(atPath: cache.path(sha256: sha))
        XCTAssertEqual(mkdir(cache.path(sha256: sha), 0o700), 0)
        XCTAssertNil(cache.read(size: Int64(content.count), sha256: sha))
    }

    func testSymlinkedCacheDirectoryIsRefused() {
        let elsewhere = self.root.appendingPathComponent("elsewhere").path
        XCTAssertEqual(mkdir(elsewhere, 0o700), 0)
        XCTAssertEqual(symlink(elsewhere, cache.directory), 0)
        XCTAssertFalse(cache.prepareDirectory())
        XCTAssertFalse(cache.write(content, sha256: sha))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere), [])
    }

    func testWriteReplacesAPlantedSymlinkInsteadOfFollowingIt() {
        XCTAssertTrue(cache.prepareDirectory())
        let victim = self.root.appendingPathComponent("victim").path
        FileManager.default.createFile(atPath: victim, contents: Data("keep".utf8))
        XCTAssertEqual(symlink(victim, cache.path(sha256: sha)), 0)
        XCTAssertTrue(cache.write(content, sha256: sha))
        XCTAssertEqual(FileManager.default.contents(atPath: victim), Data("keep".utf8))
        XCTAssertEqual(cache.read(size: Int64(content.count), sha256: sha), content)
    }
}

final class MenuIconFramesTests: XCTestCase {
    func testPaddedBGRAMaskRoundTrip() throws {
        let bytes: [UInt8] = [200, 100, 50, 255, 0, 0, 0, 0, 100, 50, 25, 128, 0, 0, 0, 0]
        let (plane, frame) = try XCTUnwrap(MenuIconFrame<Void>.capture(Data(bytes), width: 1, height: 2, bytesPerRow: 8, space: ()))
        guard case .mask = frame.pixels else { return XCTFail("Expected a shared alpha mask") }
        XCTAssertEqual(plane, [255, 128])
        XCTAssertEqual(frame.bytes(plane: plane), bytes)
        XCTAssertEqual(frame.layout.template.bytes(plane: plane), [0, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0, 128, 0, 0, 0, 0])
    }
}
