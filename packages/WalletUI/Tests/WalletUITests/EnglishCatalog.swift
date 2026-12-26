import Foundation
import Localization
import XCTest

enum EnglishCatalog {
    private static let installed: Void = {
        let root = walletTestRepositoryRoot()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("wallet-ui-english-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("en-catalog.lproj"), withDestinationURL: root.appendingPathComponent("Telegram-Mac/en.lproj"))
        setEnglishCatalogCopyDirectory(directory)
    }()

    static func install() {
        _ = installed
    }
}

class WalletUITestCase: XCTestCase {
    #if canImport(ObjectiveC)
    override class var defaultTestSuite: XCTestSuite {
        EnglishCatalog.install()
        return super.defaultTestSuite
    }
    #endif

    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
        WalletTestSurface.install()
    }
}
