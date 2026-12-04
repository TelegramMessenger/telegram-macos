import Foundation
import Localization
import XCTest

enum EnglishCatalog {
    private static let installed: Void = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("local-agent-english-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("en-catalog.lproj"), withDestinationURL: root.appendingPathComponent("Telegram-Mac/en.lproj"))
        setEnglishCatalogCopyDirectory(directory)
    }()

    static func install() {
        _ = installed
    }
}

class LocalAgentTestCase: XCTestCase {
    override class var defaultTestSuite: XCTestSuite {
        EnglishCatalog.install()
        return super.defaultTestSuite
    }

    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }
}
