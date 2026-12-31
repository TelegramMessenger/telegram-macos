import Foundation
import Localization
import XCTest

class EnglishTestCase: XCTestCase {
    private static let installed: Void = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("stars-ui-english-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("en-catalog.lproj"), withDestinationURL: root.appendingPathComponent("Telegram-Mac/en.lproj"))
        setEnglishCatalogCopyDirectory(directory)
    }()

    override class func setUp() {
        super.setUp()
        _ = installed
    }
}
