import Foundation
import XCTest
@testable import FoundationUtils

final class UpdateDownloadsSweepTests: XCTestCase {
    private var scratch: URL!
    private var root: URL!
    private let fileManager = FileManager.default
    private var created: [String: Date] = [:]

    override func setUpWithError() throws {
        scratch = fileManager.temporaryDirectory.appendingPathComponent("UpdateDownloadsSweepTests-\(UUID().uuidString)", isDirectory: true)
        root = UpdateDownloadsSweep.directory(bundleIdentifier: "org.example.app", caches: scratch)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: scratch)
    }

    @discardableResult
    private func download(_ name: String, createdAgo seconds: TimeInterval) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try fileManager.createDirectory(at: folder.appendingPathComponent("Telegram", isDirectory: true), withIntermediateDirectories: true)
        try Data(count: 1024).write(to: folder.appendingPathComponent("Telegram/Telegram.zip"))
        created[name] = Date(timeIntervalSinceNow: -seconds)
        return folder
    }

    private func remaining() -> [String] {
        ((try? fileManager.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
    }

    func testDirectoryIsSparklesPersistentDownloadsFolder() {
        XCTAssertEqual(UpdateDownloadsSweep.directory(bundleIdentifier: "ru.keepcoder.Telegram", caches: URL(fileURLWithPath: "/Users/u/Library/Caches")).path,
                       "/Users/u/Library/Caches/ru.keepcoder.Telegram/org.sparkle-project.Sparkle/PersistentDownloads")
    }

    func testLaunchSweepRemovesEveryDownloadFromEarlierLaunches() throws {
        try download("AAAAAAAAA", createdAgo: 3 * 86400)
        try download("BBBBBBBBB", createdAgo: 3600)
        try download("CCCCCCCCC", createdAgo: 60)
        let removed = UpdateDownloadsSweep.sweep(root, createdBefore: Date(), keepingNewest: false)
        XCTAssertEqual(removed, ["AAAAAAAAA", "BBBBBBBBB", "CCCCCCCCC"])
        XCTAssertEqual(remaining(), [])
        XCTAssertTrue(fileManager.fileExists(atPath: root.path))
    }

    func testDownloadsCreatedAfterTheCutoffStay() throws {
        try download("OLD", createdAgo: 7200)
        try download("CURRENT", createdAgo: 10)
        UpdateDownloadsSweep.sweep(root, createdBefore: Date(timeIntervalSinceNow: -60), keepingNewest: false) { created[$0.lastPathComponent] }
        XCTAssertEqual(remaining(), ["CURRENT"])
    }

    func testPromotionKeepsOnlyTheNewestStagedDownload() throws {
        try download("FIRST", createdAgo: 7200)
        try download("READY", createdAgo: 3600)
        try download("STAGED", createdAgo: 5)
        UpdateDownloadsSweep.sweep(root, createdBefore: Date(), keepingNewest: true) { created[$0.lastPathComponent] }
        XCTAssertEqual(remaining(), ["STAGED"])
        XCTAssertTrue(fileManager.fileExists(atPath: root.appendingPathComponent("STAGED/Telegram/Telegram.zip").path))
    }

    func testMissingFolderIsANoOp() throws {
        try fileManager.removeItem(at: root)
        XCTAssertEqual(UpdateDownloadsSweep.sweep(root, createdBefore: Date(), keepingNewest: false), [])
        XCTAssertFalse(fileManager.fileExists(atPath: root.path))
    }

    func testNeverTouchesAnythingOutsideTheDownloadsFolder() throws {
        let sibling = root.deletingLastPathComponent().appendingPathComponent("Installation", isDirectory: true)
        try fileManager.createDirectory(at: sibling, withIntermediateDirectories: true)
        let outside = scratch.appendingPathComponent("outside", isDirectory: true)
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(count: 8).write(to: outside.appendingPathComponent("keep.txt"))
        #if os(Windows)
        var linkPath = root.appendingPathComponent("link").path
        if linkPath.hasPrefix("/"), linkPath.count >= 3, linkPath[linkPath.index(linkPath.startIndex, offsetBy: 2)] == ":" {
            linkPath.removeFirst()
        }
        var outsidePath = outside.path
        if outsidePath.hasPrefix("/"), outsidePath.count >= 3, outsidePath[outsidePath.index(outsidePath.startIndex, offsetBy: 2)] == ":" {
            outsidePath.removeFirst()
        }
        let mklink = Process()
        mklink.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\cmd.exe")
        mklink.arguments = ["/c", "mklink", "/J", linkPath.replacingOccurrences(of: "/", with: "\\"), outsidePath.replacingOccurrences(of: "/", with: "\\")]
        mklink.standardOutput = Pipe()
        mklink.standardError = Pipe()
        try mklink.run()
        mklink.waitUntilExit()
        XCTAssertEqual(mklink.terminationStatus, 0)
        _ = try? fileManager.createSymbolicLink(at: root.appendingPathComponent("symlink"), withDestinationURL: outside)
        #else
        try fileManager.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: outside)
        #endif
        try download("OLD", createdAgo: 7200)

        UpdateDownloadsSweep.sweep(root, createdBefore: Date(timeIntervalSinceNow: 60), keepingNewest: false)
        XCTAssertFalse(fileManager.fileExists(atPath: root.appendingPathComponent("OLD").path))
        XCTAssertTrue(fileManager.fileExists(atPath: sibling.path))
        XCTAssertTrue(fileManager.fileExists(atPath: outside.appendingPathComponent("keep.txt").path))

        let other = scratch.appendingPathComponent("Other", isDirectory: true)
        try fileManager.createDirectory(at: other.appendingPathComponent("child"), withIntermediateDirectories: true)
        XCTAssertEqual(UpdateDownloadsSweep.sweep(other, createdBefore: Date(timeIntervalSinceNow: 60), keepingNewest: false), [])
        XCTAssertEqual(UpdateDownloadsSweep.sweep(sibling.deletingLastPathComponent(), createdBefore: Date(timeIntervalSinceNow: 60), keepingNewest: false), [])
        XCTAssertTrue(fileManager.fileExists(atPath: other.appendingPathComponent("child").path))
        XCTAssertTrue(fileManager.fileExists(atPath: sibling.path))
    }
}
