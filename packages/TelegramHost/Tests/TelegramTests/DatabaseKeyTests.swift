import BuildConfig
import FeatureScreensUI
import Foundation
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import TelegramStart
import XCTest
#if os(Windows)
import WinSDK
#endif

final class DatabaseKeyTests: XCTestCase {
    final class Keyring: PlatformSecrets {
        var kept: [String: Data] = [:], failure: PlatformSecretsError?

        func services(prefix: String) throws -> [String] { try check(kept.isEmpty || !DatabaseKey.service.hasPrefix(prefix) ? [] : [DatabaseKey.service]) }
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
    private var nameFile: URL { folder.appendingPathComponent("device-key.id") }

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
        try FileManager.default.removeItem(at: nameFile)
        keyring.failure = nil
        XCTAssertEqual(try key(), made)
        XCTAssertEqual(keyring.kept.count, 1)
    }

    func testCompiledScreensOfTheLastStartAreKnownInTheSameFolderOnly() throws {
        func signer() throws -> LoomOverrideSigner { DatabaseKey.screenSigner(try XCTUnwrap(DatabaseKey.open(in: folder, secrets: keyring, warn: { _ in }).encryption)) }
        let screen = Data("screen".utf8), sidecar = LoomOverrideSigner.encode(try XCTUnwrap(try signer().signature(fileName: "a.loomc", data: screen)))
        XCTAssertEqual(try signer().verify(fileName: "a.loomc", data: screen, sidecar: sidecar), .signed)
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(try signer().verify(fileName: "a.loomc", data: screen, sidecar: sidecar), .mismatch)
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

    func testTheAppKnowsWhenThePasscodeIsTurnedOnAndOff() throws {
        initializeAccountManagement()
        let (key, encryption) = try DatabaseKey.open(in: folder, secrets: keyring) { XCTFail($0) }
        func challenges(_ changes: [(current: String?, code: String, challenge: PostboxAccessChallengeData)]) throws -> [PostboxAccessChallengeData] {
            let accounts = AccountManager<TelegramAccountManagerTypes>(basePath: folder.path + "/accounts-metadata", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                       accessChallenge: StartAccounts.accessChallenge(key), encryptionParameters: try XCTUnwrap(encryption))
            func current() -> PostboxAccessChallengeData? {
                let read = expectation(description: "The state is read")
                var value: PostboxAccessChallengeData?
                _ = (accounts.accessChallengeData() |> take(1)).start(next: { value = $0.data }, completed: { read.fulfill() })
                wait(for: [read], timeout: 10)
                return value
            }
            var seen = [try XCTUnwrap(current())]
            for change in changes {
                try updateDatabasePasscode(rootPath: folder.path, current: change.current, code: change.code)
                key.applyPasscode(change.code)
                let stored = expectation(description: "The change is stored")
                _ = accounts.transaction { $0.setAccessChallengeData(change.challenge) }.start(completed: { stored.fulfill() })
                wait(for: [stored], timeout: 10)
                seen.append(try XCTUnwrap(current()))
            }
            return seen
        }
        let on = PostboxAccessChallengeData.plaintextPassword(value: ""), off = PostboxAccessChallengeData.none
        XCTAssertEqual(try challenges([(nil, "1234", on), ("1234", AppEncryptionParameters.defaultKey(), off)]), [off, on, off])
        XCTAssertEqual(try challenges([(nil, "5678", on)]), [off, on])
    }

    func testAPasscodeKeepsTheDatabasesClosedUntilItIsEntered() throws {
        let made = try key()
        try updateDatabasePasscode(rootPath: folder.path, current: nil, code: "1234")
        let (locked, encryption) = try DatabaseKey.open(in: folder, secrets: keyring) { XCTFail($0) }
        XCTAssertNil(encryption)
        var opened: [Data] = []
        let flow = ColdStartLaunchFlow(encryption: locked, openAccountsMetadata: { .ok }, launch: { opened.append($0.key); return .ok }, passcodeAccepted: { _ in })
        XCTAssertNotEqual(flow.check("4321"), .ok)
        XCTAssertTrue(opened.isEmpty)
        XCTAssertEqual(flow.check("1234"), .ok)
        XCTAssertEqual(opened, [made])
        XCTAssertThrowsError(try updateDatabasePasscode(rootPath: folder.path, current: "4321", code: "5"))
        try updateDatabasePasscode(rootPath: folder.path, current: "1234", code: AppEncryptionParameters.defaultKey())
        XCTAssertNotNil(try DatabaseKey.open(in: folder, secrets: keyring) { XCTFail($0) }.encryption)
    }

    func testAnErasedKeyIsGoneFromTheKeyring() throws {
        let made = try key()
        XCTAssertTrue(writeLocalWipeMarker(rootPath: folder.path))
        XCTAssertTrue(shredLocalDatabaseKey(rootPath: folder.path) { _ in DatabaseKey.forget(in: folder, secrets: keyring) })
        XCTAssertTrue(keyring.kept.isEmpty)
        XCTAssertEqual(performPendingLocalWipe(rootPath: folder.path) { _ in DatabaseKey.forget(in: folder, secrets: keyring) }, .wiped(deviceKeyDeleted: true))
        XCTAssertNotEqual(try key(), made)
    }

    func testAnUnknownAccountFileIsNotOverwritten() throws {
        XCTAssertEqual(try key().count, 32)
        try Data("{".utf8).write(to: nameFile)
        assertFails(.damaged)
        XCTAssertEqual(try Data(contentsOf: nameFile), Data("{".utf8))
    }

    func testAKeyOfTheKeyringGetsNoNewName() throws {
        let made = try key(), kept = try Data(contentsOf: nameFile)
        try FileManager.default.removeItem(at: nameFile)
        assertFails(.nameless)
        XCTAssertFalse(FileManager.default.fileExists(atPath: nameFile.path))
        XCTAssertEqual(keyring.kept.count, 1)
        try kept.write(to: nameFile)
        XCTAssertEqual(try key(), made)
    }

    #if os(Windows)
    private func hold(_ url: URL, sharing: Int32 = 0) throws -> HANDLE {
        let handle = CreateFileW(Array(url.path.utf16) + [0], GENERIC_READ, DWORD(sharing), nil, DWORD(OPEN_EXISTING), 0, nil)
        guard let handle, handle != INVALID_HANDLE_VALUE else { throw CocoaError(.fileReadNoPermission) }
        return handle
    }

    func testAHeldNameIsWaitedForAndNeverReplaced() throws {
        let made = try key(), kept = try Data(contentsOf: nameFile)
        for sharing in [0, FILE_SHARE_WRITE | FILE_SHARE_DELETE] {
            let held = try hold(nameFile, sharing: sharing)
            assertFails(.unreadable)
            CloseHandle(held)
            XCTAssertEqual(try Data(contentsOf: nameFile), kept)
            let address = try UInt(bitPattern: hold(nameFile, sharing: sharing))
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { CloseHandle(HANDLE(bitPattern: address)) }
            XCTAssertEqual(try key(), made)
        }
        XCTAssertEqual(keyring.kept.count, 1)
    }

    func testAHeldFileOfTheEarlierClientIsRecognised() throws {
        try Data("{}".utf8).write(to: folder.appendingPathComponent("storage.key"))
        let held = try hold(folder.appendingPathComponent("storage.key"))
        defer { CloseHandle(held) }
        assertFails(.older)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["storage.key"])
    }
    #else
    func testANameThatCannotBeReadIsNotReplaced() throws {
        try XCTSkipIf(geteuid() == 0, "root reads every file")
        let made = try key()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: nameFile.path)
        assertFails(.unreadable)
        XCTAssertFalse(DatabaseKey.forget(in: folder, secrets: keyring))
        XCTAssertEqual(keyring.kept.count, 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: nameFile.path)
        XCTAssertEqual(try key(), made)
    }
    #endif
}
