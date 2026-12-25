import Foundation
import PlatformServices
import XCTest
@testable import AvatarEditorUI

final class AvatarVideoSessionTests: XCTestCase {
    private var previous: PlatformServicing?

    override func setUp() {
        previous = Platform.current
        Platform.install(Platform.headless())
    }

    override func tearDown() {
        if let previous { Platform.install(previous) }
        previous = nil
    }

    func testVideoEditorIsNotOfferedWhenThePlatformCannotOpenTheFile() {
        XCTAssertNil(EditedAvatarVideo(path: NSTemporaryDirectory() + "avatar_missing_\(UUID().uuidString).mp4"))
    }

    func testFilesAreRemovedUnlessTransferred() throws {
        let kept = AvatarVideoFiles()
        let dropped = AvatarVideoFiles()
        let paths = [kept.videoPath, kept.thumbnailPath, dropped.videoPath, dropped.thumbnailPath]
        for path in paths { XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: Data([1]))) }
        defer { for path in paths { try? FileManager.default.removeItem(atPath: path) } }
        kept.transfer()
        kept.removeUnclaimed()
        dropped.removeUnclaimed()
        XCTAssertEqual(paths.map { FileManager.default.fileExists(atPath: $0) }, [true, true, false, false])
    }
}
