#if os(Windows)
import Foundation
import PlatformServices
import WinSDK
import XCTest

final class WindowsLeftoverTests: XCTestCase {
    func testAStartRemovesOnlyOurFilesOlderThanADay() throws {
        let files = FileManager.default, earlier = ProcessInfo.processInfo.environment["TMP"] ?? ""
        let folder = files.temporaryDirectory.appendingPathComponent("leftovers-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder.appendingPathComponent("tg_image_2.png"), withIntermediateDirectories: true)
        defer {
            _wputenv_s("TMP".wide, earlier.wide)
            try? files.removeItem(at: folder)
        }
        for name in ["tg_image_1.png", "tg_avatar_7.jpg", "tg_image_3.png", "notes.txt", "edited_video_7.mp4", "ios_scan_7.pdf", "subject_sticker_7.webp", "avatar_1.jpg"] {
            let path = folder.appendingPathComponent(name).path
            XCTAssertTrue(files.createFile(atPath: path, contents: Data([1])))
            if name != "tg_image_3.png" { try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: path) }
        }
        _wputenv_s("TMP".wide, folder.path.wide)
        try PlatformFiles.usePrivateTemporaryDirectory()
        XCTAssertEqual(try Set(files.contentsOfDirectory(atPath: folder.path)), ["tg_image_2.png", "tg_image_3.png", "notes.txt", "avatar_1.jpg"])
    }
}

private extension String {
    var wide: [WCHAR] { Array(utf16) + [0] }
}
#endif
