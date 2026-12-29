import Foundation
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import AvatarEditorUI

final class AvatarVideoSessionTests: XCTestCase {
    private let platform = Platform.current

    override func setUp() { Platform.install(Platform.headless()) }
    override func tearDown() { Platform.install(platform) }

    func testVideoEditorIsNotOfferedWhenThePlatformCannotOpenTheFile() {
        XCTAssertNil(EditedAvatarVideo(path: NSTemporaryDirectory() + "avatar_missing_\(UUID().uuidString).mp4"))
    }

    func testTheExportIsHandedOverOnlyWhenTheEditorApprovesIt() {
        var handed = 0
        var approval = VideoAvatarApproval(approved: { _ in handed += 1 })
        approval.pending = (1, Promise())
        approval.complete(nil)
        XCTAssertEqual(handed, 0)
        approval.pending = (2, Promise())
        approval.complete(2)
        XCTAssertEqual(handed, 1)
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
