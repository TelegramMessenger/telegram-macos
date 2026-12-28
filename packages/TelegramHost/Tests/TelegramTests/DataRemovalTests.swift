import BuildConfig
import Foundation
import PlatformServices
@testable import TelegramStart
import XCTest

final class DataRemovalTests: XCTestCase {
    private var folder: URL!, keyring = DatabaseKeyTests.Keyring()
    private var warnings: [String] = []

    override func setUpWithError() throws {
        folder = try newFolder()
        try keyring.add(Data([1]), service: DatabaseKey.service, account: "another folder")
        _ = try DatabaseKey.open(in: folder, secrets: keyring) { XCTFail($0) }
        try write("telegram.folder", "account-1/postbox/db", "wallet.secrets")
    }

    private func write(_ files: String...) throws {
        for file in files.map(folder.appendingPathComponent) {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: file)
        }
    }

    private func remove() throws { try DataRemoval.remove(folder, secrets: keyring) { warnings.append($0) } }

    private func contents() throws -> Set<String> { Set(try FileManager.default.subpathsOfDirectory(atPath: folder.path)) }

    func testTheFolderAndItsKeyGoAndTheKeyOfAnotherFolderStays() throws {
        XCTAssertEqual(keyring.kept.count, 2)
        try remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(Array(keyring.kept.keys), ["another folder"])
        XCTAssertNoThrow(try remove())
        XCTAssertEqual(warnings, [])
    }

    func testAFolderThatTelegramDidNotMakeStays() throws {
        try FileManager.default.removeItem(at: folder.appendingPathComponent("telegram.folder"))
        let before = try contents()
        XCTAssertThrowsError(try remove()) { XCTAssertEqual($0 as? DataRemoval.Failure, .foreign(folder.path)) }
        XCTAssertEqual(try contents(), before)
        XCTAssertEqual(keyring.kept.count, 2)
    }

    func testNothingIsRemovedWhileTelegramRuns() throws {
        let running = try XCTUnwrap(PlatformFileLock.hold(folder.appendingPathComponent("lock").path)), before = try contents()
        try withExtendedLifetime(running) { XCTAssertThrowsError(try remove()) { XCTAssertTrue($0 is StartAccounts.AlreadyRunning) } }
        XCTAssertEqual(try contents(), before)
        XCTAssertEqual(keyring.kept.count, 2)
    }

    func testTheLoginsOfPagesGoAndTheKeysOfOtherFoldersStay() throws {
        try write("org.telegram.desktop/Web/shared/Cookies", "org.telegram.loom.desktop/Web/Cookies", "org.telegram.loom.desktop/Secrets/key", "another/Web/Cookies", "org.telegram.desktop/secrets-from-org.telegram.loom.desktop")
        for _ in 0 ... 1 { try DataRemoval.removeProgramFolders(in: folder) }
        XCTAssertEqual(try contents().filter { $0.hasPrefix("org") || $0.hasPrefix("another/Web/") }.map { $0.replacingOccurrences(of: "\\", with: "/") }.sorted(), ["another/Web/Cookies", "org.telegram.loom.desktop", "org.telegram.loom.desktop/Secrets", "org.telegram.loom.desktop/Secrets/key"])
    }

    func testAnEraseThatWasAskedForTakesTheLoginsOfPagesToo() throws {
        let home = folder.appendingPathComponent("home"), files = ["home/account", "org.telegram.desktop/Web/pages/Cookies"]
        for (isAsked, data, left) in [(false, folder, files), (true, nil, [files[1]]), (true, folder, [])] as [(Bool, URL?, [String])] {
            try files.forEach { try write($0) }
            if isAsked { XCTAssertTrue(writeLocalWipeMarker(rootPath: home.path)) }
            try StartFolder.finishErasing(home, secrets: keyring, pagesIn: data)
            XCTAssertEqual(files.filter { PlatformFiles.kind(folder.appendingPathComponent($0)) == .file }, left)
        }
    }

    #if os(Windows)
    func testPagesThatABrowserStillHoldsDoNotKeepTheAccountsAndAreRemovedNextTime() throws {
        let home = folder.appendingPathComponent("home"), page = "org.telegram.desktop/Web/pages/Cookies"
        try write("home/account", page)
        XCTAssertTrue(writeLocalWipeMarker(rootPath: home.path))
        for _ in 0 ... 1 {
            try withExtendedLifetime(PlatformFileLock.hold(folder.appendingPathComponent(page).path)) { XCTAssertThrowsError(try StartFolder.finishErasing(home, secrets: keyring, pagesIn: folder, attempts: 2)) }
            XCTAssertEqual(PlatformFiles.entries(home), [localWipeMarkerName])
        }
        try StartFolder.finishErasing(home, secrets: keyring, pagesIn: folder)
        XCTAssertEqual(PlatformFiles.entries(home), [])
        XCTAssertEqual(PlatformFiles.kind(folder.appendingPathComponent(page)), .missing)
    }
    #endif

    func testThePagesOfAnEarlierLinuxVersionGoAndFilesBesideThemStay() throws {
        try write("telegram/web/shared/cookies", "telegram/another/file")
        for _ in 0 ... 1 { try DataRemoval.removeEarlierPages(in: folder) }
        XCTAssertEqual(try contents().filter { $0.hasPrefix("telegram/") || $0.hasPrefix("telegram\\") }.count, 2)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("telegram/another"))
        try DataRemoval.removeEarlierPages(in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("telegram").path))
    }

    func testTheAccountsGoAlsoWhenTheKeyringDoesNotAnswer() throws {
        keyring.failure = .unavailable
        try remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(warnings.count, 1)
    }
}
