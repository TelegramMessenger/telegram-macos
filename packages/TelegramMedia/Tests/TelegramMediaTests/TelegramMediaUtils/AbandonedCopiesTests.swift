import Foundation
import Postbox
@testable import TelegramMedia
import XCTest

final class AbandonedCopiesTests: XCTestCase {
    private let files = FileManager.default, folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var copies: URL { folder.appendingPathComponent("copies") }
    private var file: URL { copies.appendingPathComponent("2147483647-1/film.mp4") }

    override func setUpWithError() throws {
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("film".utf8).write(to: file)
    }

    override func tearDown() {
        try? files.removeItem(at: folder)
    }

    func testCopiesOfAProcessThatIsGoneAreRemoved() {
        removeAbandonedCopies(in: MediaBoxPlaintextLeaseStore(rootPath: copies.path))
        XCTAssertFalse(files.fileExists(atPath: file.path))
        XCTAssertTrue(files.fileExists(atPath: copies.path))
    }

    func testNothingIsRemovedThroughALink() throws {
        let link = folder.appendingPathComponent("link")
        try files.createSymbolicLink(at: link, withDestinationURL: copies)
        removeAbandonedCopies(in: MediaBoxPlaintextLeaseStore(rootPath: link.path))
        XCTAssertTrue(files.fileExists(atPath: file.path))
    }
}
