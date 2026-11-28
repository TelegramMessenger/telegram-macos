import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramCore

final class AccountManagerReadOnlyTests: XCTestCase {
    private var basePath: String!

    override func setUp() {
        super.setUp()
        self.basePath = NSTemporaryDirectory() + "AccountManagerReadOnlyTests-" + UUID().uuidString + "/accounts-metadata"
    }

    override func tearDown() {
        for manager in self.managers {
            self.settle(manager)
        }
        self.managers = []
        let _ = try? FileManager.default.removeItem(atPath: (self.basePath as NSString).deletingLastPathComponent)
        super.tearDown()
    }

    private var managers: [AccountManager<TelegramAccountManagerTypes>] = []

    private func settle(_ manager: AccountManager<TelegramAccountManagerTypes>) {
        for storageBox in [manager.mediaBox.storageBox, manager.mediaBox.cacheStorageBox] {
            let opened = DispatchSemaphore(value: 0)
            let disposable = storageBox.get(ids: []).start(completed: {
                opened.signal()
            })
            let _ = opened.wait(timeout: .now() + 10.0)
            disposable.dispose()
        }
    }

    private func track(_ manager: AccountManager<TelegramAccountManagerTypes>) -> AccountManager<TelegramAccountManagerTypes> {
        self.managers.append(manager)
        return manager
    }

    private func track(_ manager: AccountManager<TelegramAccountManagerTypes>?) -> AccountManager<TelegramAccountManagerTypes>? {
        if let manager = manager {
            self.managers.append(manager)
        }
        return manager
    }

    private var accessChallenge: AccountManagerAccessChallenge {
        return AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {})
    }

    private func parameters(_ seed: UInt8) -> ValueBoxEncryptionParameters {
        return ValueBoxEncryptionParameters(forceEncryptionIfNoSet: true, key: ValueBoxEncryptionParameters.Key(data: Data(repeating: seed, count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(repeating: seed &+ 1, count: 16))!)
    }

    private func createOwnerState(encryptionParameters: ValueBoxEncryptionParameters?) {
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: self.basePath, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: self.accessChallenge, encryptionParameters: encryptionParameters)
        let done = DispatchSemaphore(value: 0)
        let _ = manager.transaction { transaction -> Void in
            let _ = transaction.createRecord([])
        }.start(completed: {
            done.signal()
        })
        XCTAssertEqual(done.wait(timeout: .now() + 30.0), .success)
        XCTAssertEqual(manager._internalAccountRecordsSync().records.count, 1)
        self.settle(manager)
    }

    private func contents(_ path: String) -> Data? {
        return try? Data(contentsOf: URL(fileURLWithPath: path))
    }

    func testReadOnlyManagerOpensTheOwnersState() {
        self.createOwnerState(encryptionParameters: self.parameters(0x21))
        let manager = self.track(AccountManager<TelegramAccountManagerTypes>.openReadOnly(basePath: self.basePath, useCaches: false, removeDatabaseOnError: true, accessChallenge: self.accessChallenge, encryptionParameters: self.parameters(0x21).withForceEncryptionIfNoSet(false)))
        XCTAssertNotNil(manager)
        XCTAssertEqual(manager?._internalAccountRecordsSync().records.count, 1)
    }

    func testReadOnlyManagerNeverRemovesAnEncryptedGuardDatabase() {
        self.createOwnerState(encryptionParameters: self.parameters(0x21))
        XCTAssertEqual(SqliteValueBox.probeDatabaseKeyState(basePath: self.basePath + "/guard_db", encryptionParameters: self.parameters(0x21)), .current)
        let manager = self.track(AccountManager<TelegramAccountManagerTypes>.openReadOnly(basePath: self.basePath, useCaches: false, removeDatabaseOnError: true, accessChallenge: self.accessChallenge, encryptionParameters: nil))
        XCTAssertNil(manager, "a read-only manager without the key reports that it cannot open")
        XCTAssertEqual(SqliteValueBox.probeDatabaseKeyState(basePath: self.basePath + "/guard_db", encryptionParameters: self.parameters(0x21)), .current, "the owner's guard database is never removed or recreated by a read-only manager")
        XCTAssertNotNil(self.contents(self.basePath + "/db/db_sqlite"))
        XCTAssertNotNil(self.contents(self.basePath + "/atomic-state"))
    }

    func testReadOnlyManagerFailsGracefullyWhenTheDatabaseDoesNotOpen() {
        self.createOwnerState(encryptionParameters: nil)
        let owner = self.track(AccountManager<TelegramAccountManagerTypes>(basePath: self.basePath + "-encrypted", isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: self.accessChallenge, encryptionParameters: self.parameters(0x21)))
        XCTAssertEqual(owner._internalAccountRecordsSync().records.count, 0)
        try! FileManager.default.removeItem(atPath: self.basePath + "/db")
        try! FileManager.default.copyItem(atPath: self.basePath + "-encrypted/db", toPath: self.basePath + "/db")
        let databaseBefore = self.contents(self.basePath + "/db/db_sqlite")
        let manager = self.track(AccountManager<TelegramAccountManagerTypes>.openReadOnly(basePath: self.basePath, useCaches: false, removeDatabaseOnError: true, accessChallenge: self.accessChallenge, encryptionParameters: self.parameters(0x33).withForceEncryptionIfNoSet(false)))
        XCTAssertNil(manager)
        XCTAssertEqual(self.contents(self.basePath + "/db/db_sqlite"), databaseBefore)
    }

    func testReadOnlyManagerFailsGracefullyWithoutAtomicState() {
        self.createOwnerState(encryptionParameters: nil)
        try! FileManager.default.removeItem(atPath: self.basePath + "/atomic-state")
        let manager = self.track(AccountManager<TelegramAccountManagerTypes>.openReadOnly(basePath: self.basePath, useCaches: false, removeDatabaseOnError: true, accessChallenge: self.accessChallenge, encryptionParameters: nil))
        XCTAssertNil(manager)
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.basePath + "/atomic-state"), "a read-only manager does not write the owner's state")
    }

    func testReadOnlyManagerNeverWritesTheAtomicState() {
        let challenge = PostboxAccessChallengeData.secured(id: "read-only-test", kind: .digits4)
        let owner = self.track(AccountManager<TelegramAccountManagerTypes>(basePath: self.basePath, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in
            if let current = current {
                return current
            }
            return challenge
        }, finishInitialization: {})))
        let done = DispatchSemaphore(value: 0)
        let _ = owner.transaction { transaction -> Void in
            let _ = transaction.createRecord([])
            transaction.setAccessChallengeData(challenge)
        }.start(completed: {
            done.signal()
        })
        XCTAssertEqual(done.wait(timeout: .now() + 30.0), .success)
        let statePath = self.basePath + "/atomic-state"
        var state = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: statePath))) as! [String: Any]
        XCTAssertNotNil(state["accessChallengeData"])
        state.removeValue(forKey: "accessChallengeData")
        try! JSONSerialization.data(withJSONObject: state).write(to: URL(fileURLWithPath: statePath))
        let before = self.contents(statePath)

        let manager = self.track(AccountManager<TelegramAccountManagerTypes>.openReadOnly(basePath: self.basePath, useCaches: false, removeDatabaseOnError: true, accessChallenge: self.accessChallenge, encryptionParameters: nil))
        XCTAssertNotNil(manager)
        XCTAssertEqual(self.contents(statePath), before, "a read-only manager reconciles the challenge in memory and never writes the owner's state")
        XCTAssertEqual(manager?._internalAccountRecordsSync().records.count, 1)
    }

    func testReadOnlyManagerFailsGracefullyOnADamagedAtomicStateAndKeepsIt() {
        self.createOwnerState(encryptionParameters: nil)
        try! Data("{".utf8).write(to: URL(fileURLWithPath: self.basePath + "/atomic-state"))
        let manager = self.track(AccountManager<TelegramAccountManagerTypes>.openReadOnly(basePath: self.basePath, useCaches: false, removeDatabaseOnError: true, accessChallenge: self.accessChallenge, encryptionParameters: nil))
        XCTAssertNil(manager)
        XCTAssertEqual(self.contents(self.basePath + "/atomic-state"), Data("{".utf8))
    }
}
