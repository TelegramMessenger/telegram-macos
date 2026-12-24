import BuildConfig
import Foundation
import PlatformServices
@testable import TelegramStart
import XCTest

final class DatabaseKeyTests: XCTestCase {
    private final class Keyring: PlatformSecrets {
        var kept: [String: Data] = [:], failure: PlatformSecretsError?

        func accounts(service: String) throws -> [String] { try check(kept.keys.sorted()) }
        func read(service: String, account: String) throws -> Data? { try check(kept[account]) }
        func add(_ secret: Data, service: String, account: String) throws { kept[account] = try check(secret) }
        func replace(_ secret: Data, service: String, account: String) throws -> Bool { try check(kept.updateValue(secret, forKey: account) != nil) }
        func remove(service: String, account: String) throws { kept[account] = try check(nil) }

        private func check<Result>(_ result: Result) throws -> Result {
            if let failure { throw failure }
            return result
        }
    }

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("database-key-" + UUID().uuidString), keyring = Keyring()

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    override func tearDown() {
        AppEncryptionParameters.setDeviceKeyProvider(nil, owner: false)
        try? FileManager.default.removeItem(at: folder)
    }

    private func key(_ warn: (String) -> Void = { XCTFail($0) }) throws -> Data { try DatabaseKey.open(in: folder, secrets: keyring, warn: warn).key.decrypt()?.key ?? Data() }

    private func assertFails(_ expected: DatabaseKey.Failure, line: UInt = #line) {
        XCTAssertThrowsError(try key { _ in }, line: line) { XCTAssertEqual($0 as? DatabaseKey.Failure, expected, line: line) }
    }

    func testTheKeyOpensOnlyWithTheKeyring() throws {
        let made = try key()
        XCTAssertEqual(made.count, 32)
        XCTAssertEqual(try key(), made)
        XCTAssertEqual(keyring.kept.count, 1)
        let kept = keyring.kept
        keyring.kept = [:]
        assertFails(.lost)
        XCTAssertTrue(keyring.kept.isEmpty)
        keyring.failure = .cancelled
        assertFails(.locked)
        (keyring.kept, keyring.failure) = (kept, nil)
        XCTAssertEqual(try key(), made)
    }

    func testWithoutAKeyringTheFolderHoldsTheKeyAndThatIsSaid() throws {
        keyring.failure = .unavailable
        var warnings = 0
        let made = try key { _ in warnings += 1 }
        XCTAssertEqual(warnings, 1)
        keyring.failure = nil
        XCTAssertEqual(try key(), made)
        XCTAssertEqual(keyring.kept.count, 1)
    }

    func testAFolderOfTheEarlierClientIsLeftAlone() throws {
        try Data("{}".utf8).write(to: folder.appendingPathComponent("storage.key"))
        assertFails(.older)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["storage.key"])
        XCTAssertTrue(keyring.kept.isEmpty)
    }

    func testALockedKeyringMakesNoKey() throws {
        keyring.failure = .cancelled
        assertFails(.locked)
        keyring.failure = nil
        XCTAssertEqual(try key().count, 32)
    }

    func testAPasscodeAndAnUnknownAccountFileAreNotOverwritten() throws {
        XCTAssertTrue(try DatabaseKey.open(in: folder, secrets: keyring) { XCTFail($0) }.key.change("1234"))
        assertFails(.passcode)
        let file = folder.appendingPathComponent("device-key.id")
        try Data("{".utf8).write(to: file)
        assertFails(.damaged)
        XCTAssertEqual(try Data(contentsOf: file), Data("{".utf8))
    }
}
