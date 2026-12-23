@testable import ClientSecurity
import Foundation
import XCTest

final class ClientVaultTests: XCTestCase {
    private var root = ""
    private var now: TimeInterval = 1000

    override func setUp() {
        root = NSTemporaryDirectory() + "vault-" + UUID().uuidString
        now = 1000
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: root) }

    private func vault() throws -> ClientVault { try ClientVault(root: root, rounds: 2, uptime: { [unowned self] in self.now }) }

    private func bytes(_ name: String = ClientVault.keyName) throws -> Data { try Data(contentsOf: URL(fileURLWithPath: root + "/" + name)) }

    private func contains(_ secret: Data, in data: Data) -> Bool { data.range(of: secret) != nil || data.range(of: secret.base64EncodedData()) != nil }

    func testKeySurvivesRestartWithoutPasscode() throws {
        let key = try XCTUnwrap(vault().key)
        XCTAssertEqual([key.key.count, key.salt.count], [32, 16])
        XCTAssertEqual(try vault().key, key)
        XCTAssertNil(try vault().passcode)
    }

    func testOpensAKeyFromBeforeThePasscode() throws {
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        let old = ClientStorageKey(key: Data(repeating: 5, count: 32), salt: Data(repeating: 6, count: 16))
        try ClientFile.protected(JSONEncoder().encode(old)).write(to: URL(fileURLWithPath: root + "/" + ClientVault.keyName))
        XCTAssertEqual(try vault().key, old)
    }

    func testPasscodeSealsTheKeyUntilItIsEntered() throws {
        let first = try vault(), key = try XCTUnwrap(first.key)
        try first.enable("correct horse")
        XCTAssertNotNil(first.passcode)
        XCTAssertEqual(first.key, key)
        let second = try vault()
        XCTAssertNil(second.key)
        XCTAssertEqual(second.passcode, first.passcode)
        XCTAssertEqual(second.unlock("Correct horse"), .rejected)
        XCTAssertNil(second.key)
        XCTAssertEqual(second.unlock("correct horse"), .accepted)
        XCTAssertEqual(second.key, key)
    }

    func testFilesHoldNeitherThePasscodeNorTheKey() throws {
        let vault = try vault(), key = try XCTUnwrap(vault.key)
        try vault.enable("correct horse")
        XCTAssertEqual(vault.unlock("wrong horse"), .rejected)
        for name in try FileManager.default.contentsOfDirectory(atPath: root) {
            let data = try bytes(name)
            for secret in [Data("correct horse".utf8), Data("wrong horse".utf8), key.key, key.salt] { XCTAssertFalse(contains(secret, in: data), name) }
        }
    }

    #if !os(Windows)
    func testOnlyTheUserCanReadTheFiles() throws {
        let vault = try vault()
        try vault.enable("1234")
        _ = vault.unlock("4321")
        let names = try FileManager.default.contentsOfDirectory(atPath: root)
        XCTAssertEqual(Set(names), [ClientVault.keyName, ClientVault.attemptsName])
        for name in names { XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: root + "/" + name)[.posixPermissions] as? Int, 0o600, name) }
    }

    func testTheReplacedKeyFileIsOverwritten() throws {
        let vault = try vault(), before = try bytes()
        try FileManager.default.linkItem(atPath: root + "/" + ClientVault.keyName, toPath: root + "/old")
        try vault.enable("1234")
        let old = try bytes("old")
        XCTAssertEqual(old.count, before.count)
        XCTAssertFalse(contains(try XCTUnwrap(vault.key).key, in: old))
    }
    #endif

    func testComposedAndDecomposedLettersAreTheSamePasscode() throws {
        try vault().enable("caf\u{e9}")
        XCTAssertEqual(try vault().unlock("cafe\u{301}"), .accepted)
    }

    func testChangeNeedsTheCurrentPasscode() throws {
        let vault = try vault(), key = vault.key
        try vault.enable("first")
        let id = vault.passcode
        XCTAssertEqual(try vault.change("wrong", to: "second"), .rejected)
        XCTAssertEqual(vault.passcode, id)
        XCTAssertEqual(try vault.change("first", to: "second"), .accepted)
        XCTAssertNotEqual(vault.passcode, id)
        let next = try self.vault()
        XCTAssertEqual(next.unlock("first"), .rejected)
        XCTAssertEqual(next.unlock("second"), .accepted)
        XCTAssertEqual(next.key, key)
    }

    func testDisableNeedsTheCurrentPasscode() throws {
        let vault = try vault(), key = vault.key
        try vault.enable("first")
        XCTAssertEqual(try vault.disable("wrong"), .rejected)
        XCTAssertNil(try self.vault().key)
        XCTAssertEqual(try vault.disable("first"), .accepted)
        XCTAssertNil(vault.passcode)
        XCTAssertEqual(try self.vault().key, key)
    }

    func testAPasscodeCannotReplaceAnotherOneOrBeEmpty() throws {
        let vault = try vault()
        XCTAssertThrowsError(try vault.enable(""))
        try vault.enable("first")
        XCTAssertThrowsError(try vault.enable("second"))
        XCTAssertThrowsError(try self.vault().enable("second"))
        XCTAssertEqual(try self.vault().unlock("first"), .accepted)
        XCTAssertThrowsError(try vault.change("first", to: ""))
        XCTAssertEqual(try self.vault().unlock("first"), .accepted)
    }

    func testWrongPasscodesWaitLongerAndLonger() throws {
        let vault = try vault()
        try vault.enable("right")
        for _ in 0 ..< ClientAttempts.free { XCTAssertEqual(vault.unlock("wrong"), .rejected) }
        for seconds in [5, 10, 20, 40, 80] {
            XCTAssertEqual(vault.unlock("right"), .waiting(seconds))
            now += TimeInterval(seconds) - 0.5
            XCTAssertEqual(vault.unlock("right"), .waiting(1))
            now += 0.5
            XCTAssertEqual(vault.unlock("wrong"), .rejected)
        }
        XCTAssertEqual(vault.wait, 160)
        now += 160
        XCTAssertEqual(vault.unlock("right"), .accepted)
        XCTAssertEqual(vault.unlock("wrong"), .rejected)
        XCTAssertEqual(vault.wait, 0)
    }

    func testTheWaitSurvivesARestartAndAReboot() throws {
        try vault().enable("right")
        for _ in 0 ..< 5 {
            _ = try vault().unlock("wrong")
            now += 60
        }
        now -= 60
        XCTAssertEqual(try vault().unlock("right"), .waiting(20))
        now = 3
        XCTAssertEqual(try vault().wait, 17)
        now = 20
        XCTAssertEqual(try vault().unlock("right"), .accepted)
    }

    func testChangeAndDisableShareTheWait() throws {
        let vault = try vault()
        try vault.enable("right")
        XCTAssertEqual(try vault.change("wrong", to: "next"), .rejected)
        XCTAssertEqual(try vault.disable("wrong"), .rejected)
        XCTAssertEqual(vault.unlock("wrong"), .rejected)
        XCTAssertEqual(try vault.disable("right"), .waiting(5))
        XCTAssertEqual(try vault.change("right", to: "next"), .waiting(5))
        XCTAssertNotNil(vault.passcode)
    }

    func testTheWaitHasALimit() {
        XCTAssertEqual((0 ... 4).map(ClientAttempts.delay), [0, 0, 0, 5, 10])
        XCTAssertEqual(ClientAttempts.delay(after: 40), ClientAttempts.longest)
        XCTAssertEqual(ClientAttempts.delay(after: .max), ClientAttempts.longest)
    }

    func testADamagedFileIsNeverReplaced() throws {
        try vault().enable("right")
        let path = URL(fileURLWithPath: root + "/" + ClientVault.keyName)
        for damaged in [Data(), Data("{}".utf8), Data(#"{"id":"1","sealed":"AAAA"}"#.utf8), Data(#"{"key":"AAAA","salt":"AAAA"}"#.utf8)] {
            try damaged.write(to: path)
            XCTAssertThrowsError(try vault())
            XCTAssertEqual(try Data(contentsOf: path), damaged)
        }
    }

    func testARecordSealedWithTheKeyOpensOnlyWithTheKey() throws {
        let key = ClientFile.random(32), data = Data("login key".utf8), record = try XCTUnwrap(ClientSeal.seal(data, key: key))
        XCTAssertFalse(contains(data, in: record))
        XCTAssertEqual(ClientSeal.open(record, key: key), data)
        XCTAssertNil(ClientSeal.open(record, key: ClientFile.random(32)))
        XCTAssertNil(ClientSeal.open(data, key: key))
        XCTAssertNil(ClientSeal.open(record.dropLast(), key: key))
    }

    func testDerivingTheKeyTakesNoticeableTime() throws {
        let start = Date()
        _ = try XCTUnwrap(ClientSeal.seal(Data(count: 48), passcode: "1234", rounds: ClientVault.rounds))
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 0.05)
        print("one attempt: \(Date().timeIntervalSince(start)) s")
    }
}
