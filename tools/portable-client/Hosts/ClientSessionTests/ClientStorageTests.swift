@testable import ClientSession
import Foundation
import PlatformServices
import XCTest

final class ClientStorageTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("client-storage-" + UUID().uuidString)
    private var file: URL { root.appendingPathComponent("storage.key") }
    private var warnings: [String] = []

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func load(_ secrets: PlatformSecrets?, root: URL? = nil) throws -> ClientStorageKey {
        try ClientStorageKey.load(root: (root ?? self.root).path, secrets: secrets) { warnings.append($0) }
    }

    func testANewKeyLivesOnlyInTheKeyring() throws {
        let keyring = Keyring(), made = try load(keyring)
        XCTAssertEqual(try load(keyring), made)
        XCTAssertEqual(keyring.kept.count, 1)
        XCTAssertThrowsError(try load(Keyring()))
        XCTAssertThrowsError(try load(nil))
        XCTAssertNil(try? JSONDecoder().decode(ClientStorageKey.self, from: Data(contentsOf: file)))
        XCTAssertEqual(warnings, [])
    }

    func testFoldersHaveTheirOwnKeys() throws {
        let keyring = Keyring(), other = root.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let first = try load(keyring), second = try load(keyring, root: other)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try load(keyring), first)
        XCTAssertEqual(try load(keyring, root: other), second)
    }

    func testAPlainKeyMovesToTheKeyring() throws {
        let plain = try load(nil), keyring = Keyring()
        XCTAssertEqual(try load(nil), plain)
        XCTAssertEqual(try load(keyring), plain)
        XCTAssertThrowsError(try load(nil))
        XCTAssertEqual(try load(keyring), plain)
        XCTAssertEqual(keyring.kept.count, 1)
    }

    func testAPlainKeyStaysWhenTheKeyringDoesNotTakeIt() throws {
        let plain = try load(nil), before = try Data(contentsOf: file)
        for error in [PlatformSecretsError.unavailable, .cancelled, .failed] {
            XCTAssertEqual(try load(Keyring(error)), plain)
        }
        let forgetful = Keyring()
        forgetful.forgets = true
        XCTAssertEqual(try load(forgetful), plain)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(warnings.count, 4)
    }

    func testWithoutAKeyringANewKeyIsAFileWithAWarning() throws {
        let made = try load(UnavailableSecrets())
        XCTAssertEqual(warnings.count, 1)
        XCTAssertEqual(try load(nil), made)
    }

    func testALockedKeyringMakesNoKey() throws {
        XCTAssertThrowsError(try load(Keyring(.cancelled)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAMissingOrSilentKeyringNeverReplacesTheKey() throws {
        let keyring = Keyring(), made = try load(keyring), before = try Data(contentsOf: file)
        for other in [Keyring(), Keyring(.cancelled), Keyring(.unavailable), Keyring(.failed)] {
            XCTAssertThrowsError(try load(other))
            XCTAssertEqual(other.kept, [:])
        }
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try load(keyring), made)
    }
}

private final class Keyring: PlatformSecrets {
    var kept: [String: Data] = [:]
    var forgets = false
    private let error: PlatformSecretsError?

    init(_ error: PlatformSecretsError? = nil) {
        self.error = error
    }

    private func answer() throws {
        if let error { throw error }
    }

    func accounts(service: String) throws -> [String] {
        try answer()
        return kept.keys.filter { $0.hasPrefix(service + "/") }.map { String($0.dropFirst(service.count + 1)) }
    }

    func read(service: String, account: String) throws -> Data? {
        try answer()
        return kept[service + "/" + account]
    }

    func add(_ secret: Data, service: String, account: String) throws {
        try answer()
        if !forgets { kept[service + "/" + account] = secret }
    }

    func replace(_ secret: Data, service: String, account: String) throws -> Bool {
        try answer()
        guard kept[service + "/" + account] != nil else { return false }
        kept[service + "/" + account] = secret
        return true
    }

    func remove(service: String, account: String) throws {
        try answer()
        kept[service + "/" + account] = nil
    }
}
