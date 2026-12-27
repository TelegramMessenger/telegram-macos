import Foundation
import PlatformServices
@testable import TelegramStart
import XCTest

final class DataRemovalTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("data-removal-" + UUID().uuidString), keyring = DatabaseKeyTests.Keyring()
    private var warnings: [String] = []

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try keyring.add(Data([1]), service: DatabaseKey.service, account: "another folder")
        _ = try DatabaseKey.open(in: folder, secrets: keyring) { XCTFail($0) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("account-1/postbox"), withIntermediateDirectories: true)
        for name in ["telegram.folder", "account-1/postbox/db", "wallet.secrets"] { try Data("x".utf8).write(to: folder.appendingPathComponent(name)) }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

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
        for file in ["org.telegram.desktop/Web/shared/Cookies", "org.telegram.loom.desktop/Web/Cookies", "org.telegram.loom.desktop/Secrets/key", "another/Web/Cookies", "org.telegram.desktop/secrets-from-org.telegram.loom.desktop"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(file).deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent(file))
        }
        for _ in 0 ... 1 { try DataRemoval.removeProgramFolders(in: folder) }
        XCTAssertEqual(try contents().filter { $0.hasPrefix("org") || $0.hasPrefix("another/Web/") }.map { $0.replacingOccurrences(of: "\\", with: "/") }.sorted(), ["another/Web/Cookies", "org.telegram.loom.desktop", "org.telegram.loom.desktop/Secrets", "org.telegram.loom.desktop/Secrets/key"])
    }

    func testThePagesOfAnEarlierLinuxVersionGoAndFilesBesideThemStay() throws {
        for file in ["telegram/web/shared/cookies", "telegram/another/file"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(file).deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent(file))
        }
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
