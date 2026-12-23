import Foundation
import Security
import JavaScriptCore
import LocalAuthentication
import PlatformServices
import XCTest
@testable import WebAppUI

private final class TestKeychain {
    struct Key: Hashable {
        let service: String
        let account: String
        var dataProtection = false
    }

    struct Operation {
        let kind: String
        let key: Key
        let query: [String: Any]
    }

    var values: [Key: Data] = [:]
    var operations: [Operation] = []
    var failAt: Int?
    var corruptAt: Int?
    var beforeOperation: ((Operation) -> Void)?

    func put(_ service: String, _ account: String, _ value: String, dataProtection: Bool = false) {
        values[Key(service: service, account: account, dataProtection: dataProtection)] = Data(value.utf8)
    }

    func value(_ service: String, _ account: String) -> Data? {
        return values[Key(service: service, account: account, dataProtection: true)] ?? values[Key(service: service, account: account)]
    }

    private func resolve(_ query: [String: Any], adding: Bool) -> Key {
        let service = query[kSecAttrService as String] as! String
        let account = query[kSecAttrAccount as String] as? String ?? ""
        let dataProtectionOnly = query[kSecUseDataProtectionKeychain as String] as? Bool == true
        if adding {
            return Key(service: service, account: account, dataProtection: dataProtectionOnly || query[kSecAttrAccessControl as String] != nil)
        }
        let protected = Key(service: service, account: account, dataProtection: true)
        if dataProtectionOnly || values[protected] != nil { return protected }
        return Key(service: service, account: account)
    }

    private func record(_ kind: String, _ query: [String: Any]) -> (Key, Bool) {
        let key = resolve(query, adding: kind == "add")
        let operation = Operation(kind: kind, key: key, query: query)
        operations.append(operation)
        beforeOperation?(operation)
        return (resolve(query, adding: kind == "add"), failAt == operations.count)
    }

    var adapter: WebAppKeychain {
        return WebAppKeychain(copy: { query in
            let (key, fail) = self.record("read", query)
            if fail { return (errSecIO, nil) }
            if query[kSecReturnAttributes as String] as? Bool == true {
                let items: [[String: Any]] = Set(self.values.keys.filter { $0.service == key.service }.map { $0.account }).map { [kSecAttrAccount as String: $0] }
                return items.isEmpty ? (errSecItemNotFound, nil) : (errSecSuccess, items)
            }
            guard let value = self.values[key] else { return (errSecItemNotFound, nil) }
            if query[kSecReturnData as String] as? Bool == true {
                return (errSecSuccess, self.corruptAt == self.operations.count ? Data("corrupt".utf8) : value)
            }
            return (errSecSuccess, nil)
        }, add: { query in
            let (key, fail) = self.record("add", query)
            if fail { return errSecIO }
            guard self.values[key] == nil else { return errSecDuplicateItem }
            self.values[key] = query[kSecValueData as String] as? Data
            return errSecSuccess
        }, update: { query, attributes in
            let (key, fail) = self.record("update", query)
            if fail { return errSecIO }
            guard self.values[key] != nil else { return errSecItemNotFound }
            self.values[key] = attributes[kSecValueData as String] as? Data
            return errSecSuccess
        }, delete: { query in
            let (key, fail) = self.record("delete", query)
            if fail { return errSecIO }
            return self.values.removeValue(forKey: key) == nil ? errSecItemNotFound : errSecSuccess
        })
    }
}

extension TestKeychain: PlatformSecrets {
    private func check(_ status: OSStatus, allowsMissing: Bool = false) throws -> Bool {
        if status == errSecSuccess { return true }
        if status == errSecItemNotFound, allowsMissing { return false }
        throw status == errSecDuplicateItem ? PlatformSecretsError.duplicate : PlatformSecretsError.failed
    }

    func accounts(service: String) throws -> [String] {
        let (status, items) = adapter.copy([kSecAttrService as String: service, kSecReturnAttributes as String: true])
        guard try check(status, allowsMissing: true) else { return [] }
        return try XCTUnwrap(items as? [[String: Any]]).compactMap { $0[kSecAttrAccount as String] as? String }
    }

    func read(service: String, account: String) throws -> Data? {
        var query = WebAppKeychain.query(service: service, account: account)
        query[kSecReturnData as String] = true
        let (status, data) = adapter.copy(query)
        return try check(status, allowsMissing: true) ? data as? Data : nil
    }

    func add(_ secret: Data, service: String, account: String) throws {
        var query = WebAppKeychain.query(service: service, account: account)
        query[kSecValueData as String] = secret
        _ = try check(adapter.add(query))
    }

    func replace(_ secret: Data, service: String, account: String) throws -> Bool {
        try check(adapter.update(WebAppKeychain.query(service: service, account: account), [kSecValueData as String: secret]), allowsMissing: true)
    }

    func remove(service: String, account: String) throws {
        _ = try check(adapter.delete(WebAppKeychain.query(service: service, account: account)), allowsMissing: true)
    }
}

private func onOtherThread<T>(_ body: @escaping () -> T) -> T {
    var result: T?
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        result = body()
        done.signal()
    }
    thread.start()
    done.wait()
    return result!
}

final class WebAppSecurityTests: XCTestCase {
    private let service = WebAppSecureStorageTransfer.service
    private let source = "WebBot100U111Key_"
    private let target = "WebBot100U222Key_"
    private let entries = ["a": "secret-a", "b": "secret-b", "c": "secret-c"]

    private func populatedKeychain() -> TestKeychain {
        let keychain = TestKeychain()
        for (key, value) in entries { keychain.put(service, source + key, value) }
        keychain.put(service, "WebBot200U111Key_a", "unrelated-bot")
        keychain.put(service, "WebBot100U333Key_b", "unrelated-account")
        return keychain
    }

    private func assertSourcePreserved(_ keychain: TestKeychain, file: StaticString = #filePath, line: UInt = #line) {
        for (key, value) in entries {
            XCTAssertEqual(keychain.value(service, source + key), Data(value.utf8), file: file, line: line)
        }
    }

    private func assertNoDataLoss(_ keychain: TestKeychain, file: StaticString = #filePath, line: UInt = #line) {
        for (key, value) in entries {
            let expected = Data(value.utf8)
            XCTAssertTrue(keychain.value(service, source + key) == expected || keychain.value(service, target + key) == expected, key, file: file, line: line)
        }
        XCTAssertEqual(keychain.value(service, "WebBot200U111Key_a"), Data("unrelated-bot".utf8), file: file, line: line)
        XCTAssertEqual(keychain.value(service, "WebBot100U333Key_b"), Data("unrelated-account".utf8), file: file, line: line)
    }

    func testTransferCopiesEveryByteBeforeDeletingAnySource() throws {
        let keychain = populatedKeychain()
        keychain.beforeOperation = { operation in
            if operation.kind == "delete", operation.key.service == self.service {
                for (key, value) in self.entries {
                    XCTAssertEqual(keychain.value(self.service, self.target + key), Data(value.utf8))
                }
            }
        }
        try WebAppSecureStorageTransfer(secrets: keychain).transfer(fromPrefix: source, toPrefix: target, activeUuids: [])
        for (key, value) in entries {
            XCTAssertNil(keychain.value(service, source + key))
            XCTAssertEqual(keychain.value(service, target + key), Data(value.utf8))
        }
        XCTAssertNil(keychain.value(WebAppSecureStorageTransfer.journalService, target))
        assertNoDataLoss(keychain)
        keychain.beforeOperation = nil
    }

    func testEveryTransferOperationFailurePreservesDataAndCanResume() throws {
        let reference = populatedKeychain()
        try WebAppSecureStorageTransfer(secrets: reference).transfer(fromPrefix: source, toPrefix: target, activeUuids: [])
        let firstDeletion = try XCTUnwrap(reference.operations.firstIndex { $0.kind == "delete" }) + 1
        for failure in 1...reference.operations.count {
            let keychain = populatedKeychain()
            keychain.failAt = failure
            let transfer = WebAppSecureStorageTransfer(secrets: keychain)
            XCTAssertThrowsError(try transfer.transfer(fromPrefix: source, toPrefix: target, activeUuids: []), "operation \(failure)")
            if failure <= firstDeletion { assertSourcePreserved(keychain) }
            assertNoDataLoss(keychain)
            keychain.failAt = nil
            XCTAssertNoThrow(try transfer.transfer(fromPrefix: source, toPrefix: target, activeUuids: []), "retry \(failure)")
            for (key, value) in entries {
                XCTAssertEqual(keychain.value(service, target + key), Data(value.utf8))
            }
            XCTAssertNil(keychain.value(WebAppSecureStorageTransfer.journalService, target))
            assertNoDataLoss(keychain)
        }
    }

    func testEveryCorruptDestinationReadPreservesAllSources() throws {
        let reference = populatedKeychain()
        try WebAppSecureStorageTransfer(secrets: reference).transfer(fromPrefix: source, toPrefix: target, activeUuids: [])
        for (index, operation) in reference.operations.enumerated() where operation.kind == "read" && operation.key.account.hasPrefix(target) && operation.key.service == service {
            let keychain = populatedKeychain()
            keychain.corruptAt = index + 1
            let transfer = WebAppSecureStorageTransfer(secrets: keychain)
            XCTAssertThrowsError(try transfer.transfer(fromPrefix: source, toPrefix: target, activeUuids: []))
            assertSourcePreserved(keychain)
            keychain.corruptAt = nil
            XCTAssertNoThrow(try transfer.transfer(fromPrefix: source, toPrefix: target, activeUuids: []))
        }
    }

    func testTransferNeverOverwritesExistingTargetEvenWhenItMatches() {
        let keychain = populatedKeychain()
        keychain.put(service, target + "a", "secret-a")
        XCTAssertThrowsError(try WebAppSecureStorageTransfer(secrets: keychain).transfer(fromPrefix: source, toPrefix: target, activeUuids: []))
        assertSourcePreserved(keychain)
        XCTAssertNil(keychain.value(WebAppSecureStorageTransfer.journalService, target))
    }

    func testConflictingTargetDuringResumePreservesBothValuesAndClearsJournal() throws {
        let keychain = populatedKeychain()
        keychain.put(WebAppSecureStorageTransfer.journalService, target, source)
        keychain.put(service, target + "a", "different-secret")
        let transfer = WebAppSecureStorageTransfer(secrets: keychain)
        XCTAssertThrowsError(try transfer.transfer(fromPrefix: source, toPrefix: target, activeUuids: []))
        XCTAssertEqual(keychain.value(service, source + "a"), Data("secret-a".utf8))
        XCTAssertEqual(keychain.value(service, target + "a"), Data("different-secret".utf8))
        XCTAssertEqual(keychain.value(service, target + "b"), Data("secret-b".utf8))
        XCTAssertEqual(keychain.value(service, target + "c"), Data("secret-c".utf8))
        XCTAssertNil(keychain.value(WebAppSecureStorageTransfer.journalService, target))
        assertNoDataLoss(keychain)
        XCTAssertThrowsError(try transfer.transfer(fromPrefix: source, toPrefix: target, activeUuids: []))
        XCTAssertEqual(keychain.value(service, source + "a"), Data("secret-a".utf8))
    }

    func testStaleJournalOfAnotherSourceDoesNotBlockRestoreForever() throws {
        let keychain = populatedKeychain()
        keychain.put(WebAppSecureStorageTransfer.journalService, target, "WebBot100U444Key_")
        try WebAppSecureStorageTransfer(secrets: keychain).transfer(fromPrefix: source, toPrefix: target, activeUuids: [])
        for (key, value) in entries {
            XCTAssertEqual(keychain.value(service, target + key), Data(value.utf8))
        }
        XCTAssertNil(keychain.value(WebAppSecureStorageTransfer.journalService, target))
        assertNoDataLoss(keychain)
    }

    func testJournalOfAnotherSourceIsFinishedBeforeANewTransferIsRefused() throws {
        let keychain = populatedKeychain()
        keychain.put(service, "WebBot100U555Key_x", "earlier-x")
        keychain.put(WebAppSecureStorageTransfer.journalService, target, "WebBot100U555Key_")
        XCTAssertThrowsError(try WebAppSecureStorageTransfer(secrets: keychain).transfer(fromPrefix: source, toPrefix: target, activeUuids: []))
        assertSourcePreserved(keychain)
        XCTAssertEqual(keychain.value(service, target + "x"), Data("earlier-x".utf8))
        XCTAssertNil(keychain.value(service, "WebBot100U555Key_x"))
        XCTAssertNil(keychain.value(WebAppSecureStorageTransfer.journalService, target))
    }

    func testCrashAfterDeletingSourcesConvergesOnRecovery() throws {
        let keychain = populatedKeychain()
        keychain.beforeOperation = { operation in
            if operation.kind == "delete", operation.key.service == WebAppSecureStorageTransfer.journalService {
                keychain.failAt = keychain.operations.count
            }
        }
        let transfer = WebAppSecureStorageTransfer(secrets: keychain)
        XCTAssertThrowsError(try transfer.transfer(fromPrefix: source, toPrefix: target, activeUuids: []))
        keychain.beforeOperation = nil
        keychain.failAt = nil
        XCTAssertEqual(keychain.value(WebAppSecureStorageTransfer.journalService, target), Data(source.utf8))
        let recovered = try XCTUnwrap(try transfer.recover(toPrefix: target, activeUuids: []))
        XCTAssertEqual(recovered.source, source)
        XCTAssertEqual(recovered.conflicts, 0)
        XCTAssertNil(keychain.value(WebAppSecureStorageTransfer.journalService, target))
        for (key, value) in entries {
            XCTAssertEqual(keychain.value(service, target + key), Data(value.utf8))
        }
        XCTAssertNil(try transfer.recover(toPrefix: target, activeUuids: []))
    }

    func testPageWriteDuringResumedTransferKeepsBothValuesAndDropsJournal() throws {
        let keychain = populatedKeychain()
        keychain.failAt = 9
        let transfer = WebAppSecureStorageTransfer(secrets: keychain)
        XCTAssertThrowsError(try transfer.transfer(fromPrefix: source, toPrefix: target, activeUuids: []))
        keychain.failAt = nil
        XCTAssertEqual(keychain.value(WebAppSecureStorageTransfer.journalService, target), Data(source.utf8))
        keychain.values[TestKeychain.Key(service: service, account: target + "c")] = Data("page-wrote-this".utf8)
        let recovered = try XCTUnwrap(try transfer.recover(toPrefix: target, activeUuids: []))
        XCTAssertEqual(recovered.conflicts, 1)
        XCTAssertNil(keychain.value(WebAppSecureStorageTransfer.journalService, target))
        XCTAssertEqual(keychain.value(service, target + "c"), Data("page-wrote-this".utf8))
        XCTAssertEqual(keychain.value(service, source + "c"), Data("secret-c".utf8))
        assertNoDataLoss(keychain)
    }

    func testNewConflictBetweenPreflightAndAddDoesNotDeleteSource() {
        let keychain = populatedKeychain()
        keychain.beforeOperation = { operation in
            if operation.kind == "add", operation.key.account == self.target + "b" {
                keychain.put(self.service, self.target + "b", "other-value")
            }
        }
        XCTAssertThrowsError(try WebAppSecureStorageTransfer(secrets: keychain).transfer(fromPrefix: source, toPrefix: target, activeUuids: []))
        assertSourcePreserved(keychain)
        keychain.beforeOperation = nil
    }

    func testMissingSourceReadIsNotTreatedAsSuccessfulEmptyTransfer() {
        let keychain = populatedKeychain()
        keychain.beforeOperation = { operation in
            if operation.kind == "read", operation.key.account == self.source + "b" {
                keychain.values.removeValue(forKey: operation.key)
            }
        }
        XCTAssertThrowsError(try WebAppSecureStorageTransfer(secrets: keychain).transfer(fromPrefix: source, toPrefix: target, activeUuids: []))
        XCTAssertEqual(keychain.value(service, source + "a"), Data("secret-a".utf8))
        XCTAssertEqual(keychain.value(service, source + "c"), Data("secret-c".utf8))
        XCTAssertFalse(keychain.operations.contains { $0.kind == "delete" })
        keychain.beforeOperation = nil
    }

    func testEmptyOrIdenticalTransferPrefixesCannotDeleteData() {
        let keychain = populatedKeychain()
        let transfer = WebAppSecureStorageTransfer(secrets: keychain)
        XCTAssertThrowsError(try transfer.transfer(fromPrefix: source, toPrefix: source, activeUuids: []))
        XCTAssertThrowsError(try transfer.transfer(fromPrefix: "", toPrefix: target, activeUuids: []))
        XCTAssertThrowsError(try transfer.transfer(fromPrefix: source, toPrefix: "", activeUuids: []))
        XCTAssertThrowsError(try transfer.transfer(fromPrefix: source, toPrefix: source + "a", activeUuids: []))
        XCTAssertTrue(keychain.operations.isEmpty)
    }

    func testBiometricTokensAreIsolatedByAccountBotAndEnvironment() throws {
        let keychain = TestKeychain()
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter)
        let testingStore = WebAppBiometricTokenStore(keychain: keychain.adapter, testingEnvironment: true)
        try store.set(Data("alice".utf8), accountId: 1, botId: 10, accessGranted: true)
        try store.set(Data("bob".utf8), accountId: 2, botId: 10, accessGranted: true)
        try store.set(Data("other-bot".utf8), accountId: 1, botId: 20, accessGranted: true)
        try testingStore.set(Data("test".utf8), accountId: 1, botId: 10, accessGranted: true)
        XCTAssertEqual(try store.read(accountId: 1, botId: 10, accessGranted: true), Data("alice".utf8))
        XCTAssertEqual(try store.read(accountId: 2, botId: 10, accessGranted: true), Data("bob".utf8))
        XCTAssertEqual(try store.read(accountId: 1, botId: 20, accessGranted: true), Data("other-bot".utf8))
        XCTAssertEqual(try testingStore.read(accountId: 1, botId: 10, accessGranted: true), Data("test".utf8))
    }

    func testBiometricTokenUpdateActuallyReplacesValue() throws {
        let keychain = TestKeychain()
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter)
        try store.set(Data("old".utf8), accountId: 1, botId: 10, accessGranted: true)
        try store.set(Data("new".utf8), accountId: 1, botId: 10, accessGranted: true)
        XCTAssertEqual(try store.read(accountId: 1, botId: 10, accessGranted: true), Data("new".utf8))
    }

    func testBiometricPermissionDenialDoesNotTouchKeychain() {
        let keychain = TestKeychain()
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter)
        XCTAssertThrowsError(try store.read(accountId: 1, botId: 10, accessGranted: false))
        XCTAssertThrowsError(try store.set(Data("token".utf8), accountId: 1, botId: 10, accessGranted: false))
        XCTAssertThrowsError(try store.set(nil, accountId: 1, botId: 10, accessGranted: false))
        XCTAssertThrowsError(try store.importLegacy(accountId: 1, botId: 10, reason: "Example Bot", accessGranted: false, userConfirmed: true))
        XCTAssertThrowsError(try store.importLegacy(accountId: 1, botId: 10, reason: "Example Bot", accessGranted: true, userConfirmed: false))
        XCTAssertTrue(keychain.operations.isEmpty)
    }

    func testLegacyTokenIsNeverReadAutomaticallyOrDeletedDuringExplicitImport() throws {
        let keychain = TestKeychain()
        keychain.put(WebAppBiometricTokenStore.legacyService, "bot_id_10", "legacy")
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter, state: WebAppBiometricTokenState())
        XCTAssertNil(try store.read(accountId: 1, botId: 10, accessGranted: true))
        XCTAssertFalse(keychain.operations.contains { $0.key.service == WebAppBiometricTokenStore.legacyService })
        XCTAssertEqual(try store.importLegacy(accountId: 1, botId: 10, reason: "Example Bot", accessGranted: true, userConfirmed: true), Data("legacy".utf8))
        XCTAssertEqual(keychain.value(WebAppBiometricTokenStore.legacyService, "bot_id_10"), Data("legacy".utf8))
        XCTAssertNil(try store.read(accountId: 2, botId: 10, accessGranted: true))
        XCTAssertFalse(store.saved(accountId: 1, botId: 10).legacyPending)
        XCTAssertTrue(store.saved(accountId: 2, botId: 10).legacyPending)
    }

    func testEveryLegacyImportFailurePreservesOriginalToken() throws {
        let reference = TestKeychain()
        reference.put(WebAppBiometricTokenStore.legacyService, "bot_id_10", "legacy")
        _ = try WebAppBiometricTokenStore(keychain: reference.adapter).importLegacy(accountId: 1, botId: 10, reason: "Example Bot", accessGranted: true, userConfirmed: true)
        for failure in 1...reference.operations.count {
            let keychain = TestKeychain()
            keychain.put(WebAppBiometricTokenStore.legacyService, "bot_id_10", "legacy")
            keychain.failAt = failure
            let store = WebAppBiometricTokenStore(keychain: keychain.adapter)
            XCTAssertThrowsError(try store.importLegacy(accountId: 1, botId: 10, reason: "Example Bot", accessGranted: true, userConfirmed: true))
            XCTAssertEqual(keychain.value(WebAppBiometricTokenStore.legacyService, "bot_id_10"), Data("legacy".utf8))
            keychain.failAt = nil
            XCTAssertEqual(try store.importLegacy(accountId: 1, botId: 10, reason: "Example Bot", accessGranted: true, userConfirmed: true), Data("legacy".utf8))
        }
    }

    func testLegacyTokensAboveNewInputLimitRemainRecoverable() throws {
        let keychain = TestKeychain()
        let legacy = String(repeating: "x", count: 2048)
        keychain.put(WebAppBiometricTokenStore.legacyService, "bot_id_10", legacy)
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter)
        XCTAssertEqual(try store.importLegacy(accountId: 1, botId: 10, reason: "Example Bot", accessGranted: true, userConfirmed: true), Data(legacy.utf8))
        XCTAssertEqual(keychain.value(WebAppBiometricTokenStore.legacyService, "bot_id_10"), Data(legacy.utf8))
    }

    func testFailedBiometricUpdateDoesNotDestroyOldToken() throws {
        let keychain = TestKeychain()
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter)
        try store.set(Data("old".utf8), accountId: 1, botId: 10, accessGranted: true)
        keychain.failAt = keychain.operations.count + 1
        XCTAssertThrowsError(try store.set(Data("new".utf8), accountId: 1, botId: 10, accessGranted: true))
        XCTAssertEqual(try store.read(accountId: 1, botId: 10, accessGranted: true), Data("old".utf8))
    }

    func testExplicitTokenRemovalDoesNotOfferLegacyTokenAgain() throws {
        let keychain = TestKeychain()
        keychain.put(WebAppBiometricTokenStore.legacyService, "bot_id_10", "legacy")
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter, state: WebAppBiometricTokenState())
        _ = try store.importLegacy(accountId: 1, botId: 10, reason: "Example Bot", accessGranted: true, userConfirmed: true)
        try store.set(nil, accountId: 1, botId: 10, accessGranted: true)
        XCTAssertNil(try store.read(accountId: 1, botId: 10, accessGranted: true))
        XCTAssertFalse(store.saved(accountId: 1, botId: 10).legacyPending)
        XCTAssertTrue(store.saved(accountId: 2, botId: 10).legacyPending)
        XCTAssertEqual(keychain.value(WebAppBiometricTokenStore.legacyService, "bot_id_10"), Data("legacy".utf8))
    }

    func testOversizedTokenIsRejectedBeforeChangingExistingData() throws {
        let keychain = TestKeychain()
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter)
        try store.set(Data("old".utf8), accountId: 1, botId: 10, accessGranted: true)
        let operationCount = keychain.operations.count
        XCTAssertThrowsError(try store.set(Data(count: 1025), accountId: 1, botId: 10, accessGranted: true))
        XCTAssertEqual(keychain.operations.count, operationCount)
        XCTAssertEqual(try store.read(accountId: 1, botId: 10, accessGranted: true), Data("old".utf8))
    }

    func testCancelledBiometricOperationCannotCompleteNewRequest() throws {
        let operation = WebAppBiometricOperation()
        let first = try XCTUnwrap(operation.begin())
        XCTAssertNil(operation.begin())
        operation.cancel()
        let second = try XCTUnwrap(operation.begin())
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(operation.finish(first))
        XCTAssertTrue(operation.isCurrent(second))
        XCTAssertTrue(operation.finish(second))
        XCTAssertFalse(operation.finish(second))
    }

    func testSensitiveEventsRequireTrustedMainFrameEvenWithoutSameOriginFlag() {
        let events = ["web_app_biometry_request_auth", "web_app_biometry_update_token", "web_app_secure_storage_get_key", "web_app_device_storage_get_key", "web_app_request_phone", "web_app_read_text_from_clipboard", "web_app_invoke_custom_method", "web_app_open_tg_link", "web_app_verify_age", "web_app_request_chat", "web_app_request_location"]
        let trusted = "https://bot.example"
        for event in events {
            for sameOrigin in [false, true] {
                XCTAssertTrue(WebAppBridgeSecurity.accepts(event: event, sameOrigin: sameOrigin, mainFrame: true, trustedOrigins: [trusted], messageOrigin: trusted, currentOrigin: trusted), event)
                XCTAssertFalse(WebAppBridgeSecurity.accepts(event: event, sameOrigin: sameOrigin, mainFrame: false, trustedOrigins: [trusted], messageOrigin: trusted, currentOrigin: trusted), event)
                XCTAssertFalse(WebAppBridgeSecurity.accepts(event: event, sameOrigin: sameOrigin, mainFrame: true, trustedOrigins: [trusted], messageOrigin: "https://other.example", currentOrigin: trusted), event)
                XCTAssertFalse(WebAppBridgeSecurity.accepts(event: event, sameOrigin: sameOrigin, mainFrame: true, trustedOrigins: [trusted], messageOrigin: trusted, currentOrigin: "https://other.example"), event)
                XCTAssertFalse(WebAppBridgeSecurity.accepts(event: event, sameOrigin: sameOrigin, mainFrame: true, trustedOrigins: [], messageOrigin: nil, currentOrigin: nil), event)
            }
        }
    }

    func testExternalNavigationRetainsNonSensitiveBridgeEvents() {
        for event in ["web_app_close", "web_app_ready", "web_app_open_link", "web_app_request_viewport"] {
            XCTAssertTrue(WebAppBridgeSecurity.accepts(event: event, sameOrigin: false, mainFrame: true, trustedOrigins: ["https://bot.example"], messageOrigin: "https://external.example", currentOrigin: "https://external.example"))
            XCTAssertFalse(WebAppBridgeSecurity.accepts(event: event, sameOrigin: true, mainFrame: true, trustedOrigins: ["https://bot.example"], messageOrigin: "https://external.example", currentOrigin: "https://external.example"))
        }
    }

    func testSensitiveResponseCannotLeakAfterNavigationRace() throws {
        let trusted = "https://bot.example"
        for event in ["biometry_auth_requested", "biometry_info_received", "secure_storage_key_received", "device_storage_key_received", "clipboard_text_received", "custom_method_invoked", "location_requested"] {
            XCTAssertFalse(WebAppBridgeSecurity.permitsResponse(event: event, sameOrigin: false, trustedOrigins: [trusted], currentOrigin: "https://external.example"))
            XCTAssertNil(WebAppBridgeSecurity.responseScript(event: event, data: "{}", sameOrigin: false, origin: nil))
            let script = try XCTUnwrap(WebAppBridgeSecurity.responseScript(event: event, data: "{token: 'private'}", sameOrigin: false, origin: trusted))
            for origin in [trusted, "https://external.example", "null"] {
                let context = try XCTUnwrap(JSContext())
                context.evaluateScript("var received = null; var window = {location: {origin: \(WebAppBridgeSecurity.javaScriptString(origin))}, TelegramGameProxy: {receiveEvent: function(name, data) { received = data; }}};")
                context.evaluateScript(script)
                XCTAssertNil(context.exception)
                if origin == trusted {
                    XCTAssertEqual(context.evaluateScript("received.token")?.toString(), "private")
                } else {
                    XCTAssertTrue(context.evaluateScript("received === null")?.toBool() == true)
                }
            }
        }
    }

    func testOriginsNormalizeDefaultPortsAndRejectOpaqueOrigins() {
        XCTAssertEqual(WebAppBridgeSecurity.origin(url: URL(string: "HTTPS://BOT.EXAMPLE:443/path")!), "https://bot.example")
        XCTAssertEqual(WebAppBridgeSecurity.origin(url: URL(string: "https://bot.example:8443/path")!), "https://bot.example:8443")
        XCTAssertEqual(WebAppBridgeSecurity.origin(scheme: "https", host: "::1", port: 443), "https://[::1]")
        XCTAssertNil(WebAppBridgeSecurity.origin(url: URL(string: "file:///tmp/bot.html")!))
        XCTAssertNil(WebAppBridgeSecurity.origin(url: URL(string: "data:text/html,hello")!))
        XCTAssertNil(WebAppBridgeSecurity.origin(scheme: "", host: "bot.example", port: nil))
    }

    private func trust(launch: String, sameOrigin: Bool = false, redirects: [String], commit: String) -> WebAppTrustedOrigin {
        let navigation = NSObject()
        let trust = WebAppTrustedOrigin(launchUrl: URL(string: launch), followsRedirects: !sameOrigin)
        trust.beginInitialNavigation(navigation)
        for redirect in redirects {
            trust.redirect(navigation, to: URL(string: redirect))
        }
        trust.commit(navigation, url: URL(string: commit))
        XCTAssertTrue(trust.isPinned)
        return trust
    }

    private func acceptsSensitive(_ trust: WebAppTrustedOrigin, from origin: String, current: String? = nil) -> Bool {
        return WebAppBridgeSecurity.accepts(event: "web_app_secure_storage_get_key", sameOrigin: false, mainFrame: true, trustedOrigins: trust.origins, messageOrigin: origin, currentOrigin: current ?? origin)
    }

    func testApexAndWwwRedirectOfInitialNavigationAreBothTrusted() throws {
        for (launch, target) in [("https://example.com/app#tgWebAppData=1", "https://www.example.com/app"), ("https://www.example.com/app", "https://example.com/app")] {
            let trust = trust(launch: launch, redirects: [target], commit: target)
            let launchOrigin = try XCTUnwrap(WebAppBridgeSecurity.origin(url: URL(string: launch)!))
            let targetOrigin = try XCTUnwrap(WebAppBridgeSecurity.origin(url: URL(string: target)!))
            XCTAssertEqual(trust.origins, [launchOrigin, targetOrigin])
            XCTAssertTrue(acceptsSensitive(trust, from: targetOrigin))
            XCTAssertTrue(acceptsSensitive(trust, from: launchOrigin))
            XCTAssertFalse(acceptsSensitive(trust, from: launchOrigin, current: targetOrigin))
            XCTAssertFalse(acceptsSensitive(trust, from: "https://evil.example"))
            let later = NSObject()
            trust.beginInitialNavigation(later)
            trust.redirect(later, to: URL(string: "https://evil.example/"))
            XCTAssertFalse(trust.commit(later, url: URL(string: "https://evil.example/")))
            XCTAssertEqual(trust.origins, [launchOrigin, targetOrigin])
        }
        for event in ["web_app_data_send", "web_app_open_invoice", "web_app_device_storage_save_key", "web_app_biometry_request_auth"] {
            let trust = trust(launch: "https://example.com/app", redirects: ["https://www.example.com/app"], commit: "https://www.example.com/app")
            XCTAssertTrue(WebAppBridgeSecurity.accepts(event: event, sameOrigin: false, mainFrame: true, trustedOrigins: trust.origins, messageOrigin: "https://www.example.com", currentOrigin: "https://www.example.com"), event)
        }
    }

    func testRedirectBounceBackToTheLaunchOriginStaysTrusted() {
        for (launch, login, back) in [("https://example.com/app", "https://auth.example.com/login", "https://example.com/app"), ("https://app.example.com/", "https://example.com/login", "https://app.example.com/"), ("https://app.example/", "https://sso.example/login", "https://app.example/")] {
            let trust = trust(launch: launch, redirects: [login], commit: login)
            let launchOrigin = WebAppBridgeSecurity.origin(url: URL(string: launch)!)!
            XCTAssertEqual(trust.origins, [launchOrigin], login)
            XCTAssertFalse(acceptsSensitive(trust, from: WebAppBridgeSecurity.origin(url: URL(string: login)!)!), login)
            let navigation = NSObject()
            trust.beginInitialNavigation(navigation)
            trust.commit(navigation, url: URL(string: back))
            XCTAssertTrue(acceptsSensitive(trust, from: WebAppBridgeSecurity.origin(url: URL(string: back)!)!), back)
        }
    }

    func testOnlyTheWwwCounterpartIsEverAdopted() {
        let cases: [(String, String)] = [
            ("https://bot.example/app", "http://bot.example/app"),
            ("https://bot.example/app", "http://www.bot.example/app"),
            ("https://bot.example/r?to=evil", "https://evil.example/"),
            ("https://bot.github.io/", "https://github.io/"),
            ("https://example.co.uk/", "https://co.uk/"),
            ("https://bucket.s3.amazonaws.com/", "https://s3.amazonaws.com/"),
            ("https://example.com/", "https://evil.example.com/"),
            ("https://app.example.com/", "https://login.example.com/"),
            ("https://example.com/", "https://www.example.com:8443/"),
            ("https://example.com/", "https://www.www.example.com/"),
            ("https://example.com/", "https://wwwexample.com/"),
            ("https://example.com/", "https://notexample.com/"),
            ("https://bot.example:8443/", "https://bot.example/"),
        ]
        for (launch, target) in cases {
            let launchOrigin = WebAppBridgeSecurity.origin(url: URL(string: launch)!)!
            let targetOrigin = WebAppBridgeSecurity.origin(url: URL(string: target)!)!
            let trust = trust(launch: launch, redirects: [target], commit: target)
            XCTAssertEqual(trust.origins, [launchOrigin], target)
            XCTAssertFalse(acceptsSensitive(trust, from: targetOrigin), target)
            XCTAssertTrue(acceptsSensitive(trust, from: launchOrigin), target)
        }
        XCTAssertEqual(trust(launch: "https://bot.example/", redirects: ["https://www.bot.example/", "https://evil.example/"], commit: "https://evil.example/").origins, ["https://bot.example"])
        XCTAssertEqual(trust(launch: "https://bot.example/", redirects: [], commit: "https://www.bot.example/").origins, ["https://bot.example"])
        XCTAssertEqual(trust(launch: "https://bot.example:8443/", redirects: ["https://www.bot.example:8443/"], commit: "https://www.bot.example:8443/").origins, ["https://bot.example:8443", "https://www.bot.example:8443"])
    }

    func testSameOriginLaunchNeverFollowsRedirects() {
        let trust = trust(launch: "https://example.com/app", sameOrigin: true, redirects: ["https://www.example.com/app"], commit: "https://www.example.com/app")
        XCTAssertEqual(trust.origins, ["https://example.com"])
    }

    func testTrustedOriginIsUnchangedWithoutRedirectOrForOtherNavigations() {
        let initial = NSObject()
        let trust = WebAppTrustedOrigin(launchUrl: URL(string: "https://bot.example/app"), followsRedirects: true)
        trust.beginInitialNavigation(initial)
        XCTAssertEqual(trust.origins, ["https://bot.example"])
        trust.redirect(NSObject(), to: URL(string: "https://www.bot.example/app"))
        XCTAssertFalse(trust.commit(initial, url: URL(string: "https://www.bot.example/app")))
        XCTAssertEqual(trust.origins, ["https://bot.example"])
        let failed = WebAppTrustedOrigin(launchUrl: URL(string: "https://bot.example/app"), followsRedirects: true)
        failed.beginInitialNavigation(NSObject())
        XCTAssertFalse(failed.commit(NSObject(), url: URL(string: "https://www.bot.example")))
        XCTAssertEqual(failed.origins, ["https://bot.example"])
        XCTAssertFalse(failed.isPinned)
    }

    func testResponsesAreScopedToTheCurrentTrustedOrigin() throws {
        let trusted = ["https://example.com", "https://www.example.com"]
        XCTAssertTrue(WebAppBridgeSecurity.permitsResponse(event: "secure_storage_key_received", sameOrigin: false, trustedOrigins: trusted, currentOrigin: "https://www.example.com"))
        XCTAssertFalse(WebAppBridgeSecurity.permitsResponse(event: "secure_storage_key_received", sameOrigin: false, trustedOrigins: trusted, currentOrigin: "https://auth.example.com"))
        XCTAssertFalse(WebAppBridgeSecurity.permitsResponse(event: "secure_storage_key_received", sameOrigin: false, trustedOrigins: trusted, currentOrigin: nil))
        let script = try XCTUnwrap(WebAppBridgeSecurity.responseScript(event: "secure_storage_key_received", data: "{value: 'private'}", sameOrigin: false, origin: "https://www.example.com"))
        for (origin, delivered) in [("https://www.example.com", true), ("https://example.com", false), ("https://evil.example", false)] {
            let context = try XCTUnwrap(JSContext())
            context.evaluateScript("var received = null; var window = {location: {origin: \(WebAppBridgeSecurity.javaScriptString(origin))}, TelegramGameProxy: {receiveEvent: function(name, data) { received = data; }}};")
            context.evaluateScript(script)
            XCTAssertEqual(context.evaluateScript("received === null")?.toBool(), !delivered, origin)
        }
    }

    func testRejectedSensitiveRequestsResolveWithFailureEventsWithoutSecrets() throws {
        let cases: [(String, [String: Any], String)] = [
            ("web_app_biometry_request_auth", [:], "biometry_auth_requested"),
            ("web_app_biometry_update_token", ["token": "secret"], "biometry_token_updated"),
            ("web_app_secure_storage_get_key", ["req_id": "r1", "key": "k"], "secure_storage_failed"),
            ("web_app_device_storage_save_key", ["req_id": "r2", "key": "k", "value": "v"], "device_storage_failed"),
            ("web_app_read_text_from_clipboard", ["req_id": "r3"], "clipboard_text_received"),
            ("web_app_invoke_custom_method", ["req_id": "r4", "method": "m"], "custom_method_invoked"),
            ("web_app_request_chat", ["req_id": "r5"], "requested_chat_failed"),
            ("web_app_request_phone", [:], "phone_requested"),
            ("web_app_open_invoice", ["slug": "s"], "invoice_closed"),
            ("web_app_send_prepared_message", ["id": "x"], "prepared_message_failed"),
        ]
        for (event, data, response) in cases {
            let rejection = try XCTUnwrap(WebAppBridgeSecurity.rejection(event: event, eventData: data), event)
            XCTAssertEqual(rejection.name, response)
            XCTAssertFalse(rejection.data.contains("secret"))
            XCTAssertFalse(rejection.data.contains("\"v\""))
            if let requestId = data["req_id"] as? String {
                XCTAssertTrue(rejection.data.contains(requestId), event)
            }
            let script = try XCTUnwrap(WebAppBridgeSecurity.rejectionScript(event: event, eventData: data, sameOrigin: false, mainFrame: true, senderOrigin: "https://external.example"))
            for (origin, delivered) in [("https://external.example", true), ("https://bot.example", false), ("null", false)] {
                let context = try XCTUnwrap(JSContext())
                context.evaluateScript("var name = null; var received = null; var window = {location: {origin: \(WebAppBridgeSecurity.javaScriptString(origin))}, TelegramGameProxy: {receiveEvent: function(n, data) { name = n; received = data; }}};")
                context.evaluateScript(script)
                XCTAssertNil(context.exception)
                XCTAssertEqual(context.evaluateScript("name")?.toString(), delivered ? response : "null", origin)
            }
            XCTAssertNil(WebAppBridgeSecurity.rejectionScript(event: event, eventData: data, sameOrigin: true, mainFrame: true, senderOrigin: "https://external.example"))
            XCTAssertNil(WebAppBridgeSecurity.rejectionScript(event: event, eventData: data, sameOrigin: false, mainFrame: false, senderOrigin: "https://external.example"))
            XCTAssertNil(WebAppBridgeSecurity.rejectionScript(event: event, eventData: data, sameOrigin: false, mainFrame: true, senderOrigin: nil))
        }
        XCTAssertNil(WebAppBridgeSecurity.rejection(event: "web_app_secure_storage_get_key", eventData: ["key": "k"]))
        XCTAssertNil(WebAppBridgeSecurity.rejection(event: "web_app_data_send", eventData: [:]))
        let injection = try XCTUnwrap(WebAppBridgeSecurity.rejectionScript(event: "web_app_secure_storage_get_key", eventData: ["req_id": "\"); throw 1; (\""], sameOrigin: false, mainFrame: true, senderOrigin: "https://external.example"))
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("var received = null; var window = {location: {origin: 'https://external.example'}, TelegramGameProxy: {receiveEvent: function(n, data) { received = data; }}};")
        context.evaluateScript(injection)
        XCTAssertNil(context.exception)
        XCTAssertEqual(context.evaluateScript("received.req_id")?.toString(), "\"); throw 1; (\"")
    }

    func testATokenReadShowsItsReason() throws {
        let keychain = TestKeychain()
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter, state: WebAppBiometricTokenState())
        try store.set(Data("token".utf8), accountId: 1, botId: 10, accessGranted: true)
        let start = keychain.operations.count
        XCTAssertEqual(try store.read(accountId: 1, botId: 10, accessGranted: true, reason: "access Example Bot"), Data("token".utf8))
        XCTAssertEqual(try store.read(accountId: 1, botId: 10, accessGranted: true), Data("token".utf8))
        let contexts = keychain.operations[start...].filter { $0.kind == "read" }.map { $0.query[kSecUseAuthenticationContext as String] as? LAContext }
        XCTAssertEqual(contexts.map { $0?.localizedReason }, ["access Example Bot", nil])
        XCTAssertEqual(contexts.first??.interactionNotAllowed, false)
    }

    func testLegacyImportAuthenticatesOutsideTheLockWithOneContext() throws {
        let keychain = TestKeychain()
        keychain.put(WebAppBiometricTokenStore.legacyService, "bot_id_10", "legacy", dataProtection: true)
        var lockFreeDuringLegacyRead = false
        var secureStorageFreeDuringLegacyRead = false
        var interaction: [(service: String, allowed: Bool)] = []
        keychain.beforeOperation = { operation in
            if operation.kind == "read", let context = operation.query[kSecUseAuthenticationContext as String] as? LAContext {
                interaction.append((operation.key.service, !context.interactionNotAllowed))
            }
            if operation.kind == "read", operation.key.service == WebAppBiometricTokenStore.legacyService {
                lockFreeDuringLegacyRead = onOtherThread {
                    let acquired = WebAppBiometricTokenStore.lock.try()
                    if acquired { WebAppBiometricTokenStore.lock.unlock() }
                    return acquired
                }
            }
        }
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter, state: WebAppBiometricTokenState())
        XCTAssertEqual(try store.importLegacy(accountId: 1, botId: 10, reason: "access Example Bot", accessGranted: true, userConfirmed: true), Data("legacy".utf8))
        XCTAssertTrue(lockFreeDuringLegacyRead)
        let contexts = keychain.operations.filter { $0.kind == "read" && $0.query[kSecReturnData as String] as? Bool == true && $0.key.service != WebAppBiometricTokenStore.migrationService }.map { $0.query[kSecUseAuthenticationContext as String] as? LAContext }
        XCTAssertGreaterThanOrEqual(contexts.count, 3)
        let first = try XCTUnwrap(contexts.first ?? nil)
        XCTAssertTrue(contexts.allSatisfy { $0 === first })
        XCTAssertEqual(first.localizedReason, "access Example Bot")
        XCTAssertEqual(interaction.map { $0.service }, [WebAppBiometricTokenStore.service, WebAppBiometricTokenStore.legacyService, WebAppBiometricTokenStore.service, WebAppBiometricTokenStore.service])
        XCTAssertEqual(interaction.map { $0.allowed }, [true, true, false, false])

        WebAppBiometricTokenStore.lock.lock()
        let secureStorage = populatedKeychain()
        secureStorageFreeDuringLegacyRead = onOtherThread {
            (try? WebAppSecureStorageTransfer(secrets: secureStorage).transfer(fromPrefix: self.source, toPrefix: self.target, activeUuids: [])) != nil
        }
        WebAppBiometricTokenStore.lock.unlock()
        XCTAssertTrue(secureStorageFreeDuringLegacyRead)
        keychain.beforeOperation = nil
    }

    func testCancelledTokenWriteDoesNotLandAfterWaitingForTheLock() throws {
        let keychain = TestKeychain()
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter, state: WebAppBiometricTokenState())
        try store.set(Data("old".utf8), accountId: 1, botId: 10, accessGranted: true)
        let operation = WebAppBiometricOperation()
        let generation = try XCTUnwrap(operation.begin())
        WebAppBiometricTokenStore.lock.lock()
        let started = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        var result: Result<Void, Error>?
        Thread {
            started.signal()
            result = Result { try store.set(Data("new".utf8), accountId: 1, botId: 10, accessGranted: true, isCurrent: { operation.isCurrent(generation) }) }
            finished.signal()
        }.start()
        started.wait()
        Thread.sleep(forTimeInterval: 0.05)
        operation.cancel()
        WebAppBiometricTokenStore.lock.unlock()
        finished.wait()
        XCTAssertThrowsError(try result?.get())
        XCTAssertEqual(try store.read(accountId: 1, botId: 10, accessGranted: true), Data("old".utf8))
        XCTAssertFalse(operation.finish(generation))
    }

    func testTokenSavedIsPerAccountAndCachedAfterTheFirstLookup() throws {
        let keychain = TestKeychain()
        keychain.put(WebAppBiometricTokenStore.legacyService, "bot_id_10", "legacy", dataProtection: true)
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter, state: WebAppBiometricTokenState())
        XCTAssertTrue(store.tokenSaved(accountId: 1, botId: 10, legacyOwner: true))
        XCTAssertFalse(store.tokenSaved(accountId: 2, botId: 10, legacyOwner: false))
        XCTAssertFalse(store.tokenSaved(accountId: 1, botId: 20, legacyOwner: true))
        let lookups = keychain.operations.count
        for _ in 0 ..< 100 {
            XCTAssertTrue(store.tokenSaved(accountId: 1, botId: 10, legacyOwner: true))
            XCTAssertFalse(store.tokenSaved(accountId: 2, botId: 10, legacyOwner: false))
        }
        XCTAssertEqual(keychain.operations.count, lookups)
        try store.set(Data("scoped".utf8), accountId: 2, botId: 10, accessGranted: true)
        XCTAssertTrue(store.tokenSaved(accountId: 2, botId: 10, legacyOwner: false))
        try store.set(nil, accountId: 1, botId: 10, accessGranted: true)
        XCTAssertFalse(store.tokenSaved(accountId: 1, botId: 10, legacyOwner: true))
        let other = WebAppBiometricTokenStore(keychain: keychain.adapter, state: WebAppBiometricTokenState())
        XCTAssertTrue(other.saved(accountId: 3, botId: 10).legacyPending)
        _ = try other.importLegacy(accountId: 3, botId: 10, reason: "Example Bot", accessGranted: true, userConfirmed: true)
        XCTAssertEqual(other.saved(accountId: 3, botId: 10), .init(scoped: true, legacyPending: false))
    }

    func testRestoreCandidatesAreParsedStrictly() {
        XCTAssertEqual(WebAppSecureStorageKey.parse(account: "WebBot100U12Key_k", botId: 100)?.uuid, "12")
        XCTAssertEqual(WebAppSecureStorageKey.parse(account: "WebBot100U12Key_k", botId: 100)?.key, "k")
        let planted = WebAppSecureStorageKey.parse(account: "WebBot100U1Key_zKey_k", botId: 100)
        XCTAssertEqual(planted?.uuid, "1")
        XCTAssertEqual(planted?.key, "zKey_k")
        XCTAssertNil(WebAppSecureStorageKey.parse(account: "XWebBot100U1Key_k", botId: 100))
        XCTAssertNil(WebAppSecureStorageKey.parse(account: "WebBot1000U1Key_k", botId: 100))
        XCTAssertNil(WebAppSecureStorageKey.parse(account: "WebBot100U1Key_k", botId: 10))
        XCTAssertNil(WebAppSecureStorageKey.parse(account: "WebBot100UKey_k", botId: 100))
        XCTAssertNil(WebAppSecureStorageKey.parse(account: "WebBot100U-1Key_k", botId: 100))
        XCTAssertNil(WebAppSecureStorageKey.parse(account: "WebBot100U1xKey_k", botId: 100))
        XCTAssertNil(WebAppSecureStorageKey.parse(account: "WebBot100U99999999999999999999Key_k", botId: 100))
        XCTAssertNil(WebAppSecureStorageKey.parse(account: "WebBot100U\u{0661}Key_k", botId: 100))
        XCTAssertEqual(WebAppSecureStorageKey.prefix(uuid: "12", botId: 100), "WebBot100U12Key_")
        XCTAssertFalse(WebAppSecureStorageKey.isValidUuid("1Key_z"))
        XCTAssertFalse(WebAppSecureStorageKey.isValidUuid("0111"))
        XCTAssertFalse(WebAppSecureStorageKey.isValidUuid("00"))
        XCTAssertTrue(WebAppSecureStorageKey.isValidUuid("0"))
        XCTAssertNil(WebAppSecureStorageKey.parse(account: "WebBot100U012Key_k", botId: 100))
        XCTAssertNil(WebAppSecureStorageKey.parse(prefix: "WebBot100U012Key_"))
        XCTAssertTrue(WebAppSecureStorageKey.isValidUuid("\(Int64.max)"))
    }

    func testSecureStorageSizeCapsAreSanityLimitsAndNeverBlockDeletion() {
        XCTAssertEqual(WebAppSecureStorageKey.maxKeyLength, 1024)
        XCTAssertEqual(WebAppSecureStorageKey.maxValueLength, 1024 * 1024)
        XCTAssertNil(WebAppSecureStorageKey.validate(key: String(repeating: "k", count: WebAppSecureStorageKey.maxKeyLength), value: String(repeating: "v", count: WebAppSecureStorageKey.maxValueLength)))
        XCTAssertNil(WebAppSecureStorageKey.validate(key: "", value: "v"))
        XCTAssertNil(WebAppSecureStorageKey.validate(key: String(repeating: "k", count: 4096), value: nil))
        XCTAssertNil(WebAppSecureStorageKey.validate(key: "", value: nil))
        XCTAssertEqual(WebAppSecureStorageKey.validate(key: String(repeating: "k", count: WebAppSecureStorageKey.maxKeyLength + 1), value: "v"), .key)
        XCTAssertEqual(WebAppSecureStorageKey.validate(key: "k", value: String(repeating: "v", count: WebAppSecureStorageKey.maxValueLength + 1)), .value)
    }

    func testPlantedJournalForAnotherBotIsDroppedWithoutMovingAnything() throws {
        let keychain = TestKeychain()
        let victim = WebAppSecureStorageKey.prefix(uuid: "111", botId: 999)
        let attacker = WebAppSecureStorageKey.prefix(uuid: "222", botId: 100)
        keychain.put(service, victim + "seed", "victim-seed")
        let transfer = WebAppSecureStorageTransfer(secrets: keychain)
        for planted in [victim, "WebBot", "WebBot100U2", "WebBot100UKey_", "WebBot100U222Key_", "WebBot100U01x1Key_", "WebBot0100U111Key_", "WebBot100U-1Key_"] {
            keychain.put(WebAppSecureStorageTransfer.journalService, attacker, planted)
            keychain.put(service, "WebBot100UKey_x", "wildcard")
            keychain.put(service, "WebBot100U22Key_y", "prefix-sibling")
            XCTAssertNil(try transfer.recover(toPrefix: attacker, activeUuids: []), planted)
            XCTAssertNil(keychain.value(WebAppSecureStorageTransfer.journalService, attacker), planted)
            XCTAssertEqual(keychain.value(service, victim + "seed"), Data("victim-seed".utf8), planted)
            XCTAssertEqual(keychain.value(service, "WebBot100UKey_x"), Data("wildcard".utf8), planted)
            XCTAssertEqual(keychain.value(service, "WebBot100U22Key_y"), Data("prefix-sibling".utf8), planted)
            XCTAssertFalse(keychain.values.keys.contains { $0.service == service && $0.account.hasPrefix(attacker) }, planted)
        }
        XCTAssertThrowsError(try transfer.transfer(fromPrefix: victim, toPrefix: attacker, activeUuids: []))
        XCTAssertThrowsError(try transfer.transfer(fromPrefix: "WebBot100UKey_", toPrefix: attacker, activeUuids: []))
        XCTAssertEqual(keychain.value(service, victim + "seed"), Data("victim-seed".utf8))
        XCTAssertNotNil(WebAppSecureStorageKey.parse(prefix: attacker))
        XCTAssertTrue(WebAppSecureStorageKey.isTransfer(from: WebAppSecureStorageKey.prefix(uuid: "111", botId: 100), to: attacker, activeUuids: ["222"]))
    }

    func testJournalFromALoggedInAccountIsDroppedWithoutMovingAnything() throws {
        let keychain = TestKeychain()
        let active = WebAppSecureStorageKey.prefix(uuid: "111", botId: 100)
        let destination = WebAppSecureStorageKey.prefix(uuid: "222", botId: 100)
        keychain.put(service, active + "seed", "active-account-seed")
        keychain.put(WebAppSecureStorageTransfer.journalService, destination, active)
        let transfer = WebAppSecureStorageTransfer(secrets: keychain)
        XCTAssertNil(try transfer.recover(toPrefix: destination, activeUuids: ["111", "222"]))
        XCTAssertNil(keychain.value(WebAppSecureStorageTransfer.journalService, destination))
        XCTAssertEqual(keychain.value(service, active + "seed"), Data("active-account-seed".utf8))
        XCTAssertNil(keychain.value(service, destination + "seed"))
        XCTAssertThrowsError(try transfer.transfer(fromPrefix: active, toPrefix: destination, activeUuids: ["111", "222"]))
        XCTAssertEqual(keychain.value(service, active + "seed"), Data("active-account-seed".utf8))
        keychain.put(WebAppSecureStorageTransfer.journalService, destination, WebAppSecureStorageKey.prefix(uuid: "0111", botId: 100) )
        XCTAssertNil(try transfer.recover(toPrefix: destination, activeUuids: ["222"]))
        XCTAssertNil(keychain.value(WebAppSecureStorageTransfer.journalService, destination))
        XCTAssertNoThrow(try transfer.transfer(fromPrefix: active, toPrefix: destination, activeUuids: ["222"]))
        XCTAssertEqual(keychain.value(service, destination + "seed"), Data("active-account-seed".utf8))
    }

    func testFailedLegacyLookupIsNotCachedAsNoToken() throws {
        let keychain = TestKeychain()
        keychain.put(WebAppBiometricTokenStore.legacyService, "bot_id_10", "legacy", dataProtection: true)
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter, state: WebAppBiometricTokenState())
        keychain.beforeOperation = { operation in
            if operation.key.service == WebAppBiometricTokenStore.migrationService || operation.key.service == WebAppBiometricTokenStore.legacyService {
                keychain.failAt = keychain.operations.count
            }
        }
        XCTAssertFalse(store.tokenSaved(accountId: 1, botId: 10, legacyOwner: true))
        keychain.beforeOperation = nil
        keychain.failAt = nil
        XCTAssertTrue(store.tokenSaved(accountId: 1, botId: 10, legacyOwner: true))
        keychain.beforeOperation = { operation in
            if operation.key.service == WebAppBiometricTokenStore.service {
                keychain.failAt = keychain.operations.count
            }
        }
        XCTAssertFalse(store.tokenSaved(accountId: 2, botId: 10, legacyOwner: false))
        keychain.beforeOperation = nil
        keychain.failAt = nil
        try store.set(Data("scoped".utf8), accountId: 3, botId: 10, accessGranted: true)
        let other = WebAppBiometricTokenStore(keychain: keychain.adapter, state: WebAppBiometricTokenState())
        keychain.beforeOperation = { operation in
            if operation.key.service == WebAppBiometricTokenStore.service {
                keychain.failAt = keychain.operations.count
            }
        }
        XCTAssertFalse(other.tokenSaved(accountId: 3, botId: 10, legacyOwner: false))
        keychain.beforeOperation = nil
        keychain.failAt = nil
        XCTAssertTrue(other.tokenSaved(accountId: 3, botId: 10, legacyOwner: false))
    }

    func testScopedTokensUseOnlyTheDataProtectionKeychain() throws {
        let keychain = TestKeychain()
        let account = WebAppBiometricTokenStore.account(accountId: 1, botId: 10)
        keychain.put(WebAppBiometricTokenStore.service, account, "planted-in-login-keychain")
        let store = WebAppBiometricTokenStore(keychain: keychain.adapter, state: WebAppBiometricTokenState())
        XCTAssertNil(try store.read(accountId: 1, botId: 10, accessGranted: true))
        XCTAssertFalse(store.keychain.lookup(service: WebAppBiometricTokenStore.service, account: account, store: .dataProtection) ?? false)
        try store.set(Data("real".utf8), accountId: 1, botId: 10, accessGranted: true)
        XCTAssertEqual(keychain.values[TestKeychain.Key(service: WebAppBiometricTokenStore.service, account: account, dataProtection: true)], Data("real".utf8))
        XCTAssertEqual(keychain.values[TestKeychain.Key(service: WebAppBiometricTokenStore.service, account: account)], Data("planted-in-login-keychain".utf8))
        XCTAssertEqual(try store.read(accountId: 1, botId: 10, accessGranted: true), Data("real".utf8))
        for operation in keychain.operations {
            let flagged = operation.query[kSecUseDataProtectionKeychain as String] as? Bool == true
            XCTAssertEqual(flagged, operation.key.service == WebAppBiometricTokenStore.service, "\(operation.kind) \(operation.key.service)")
        }
        let legacy = TestKeychain()
        legacy.put(WebAppBiometricTokenStore.legacyService, "bot_id_10", "legacy", dataProtection: true)
        let legacyStore = WebAppBiometricTokenStore(keychain: legacy.adapter, state: WebAppBiometricTokenState())
        XCTAssertEqual(try legacyStore.importLegacy(accountId: 1, botId: 10, reason: "Example Bot", accessGranted: true, userConfirmed: true), Data("legacy".utf8))
        for operation in legacy.operations where operation.key.service != WebAppBiometricTokenStore.service {
            XCTAssertNil(operation.query[kSecUseDataProtectionKeychain as String], "\(operation.kind) \(operation.key.service)")
        }
        XCTAssertFalse(keychain.operations.contains { $0.query[kSecReturnData as String] as? Bool == true && $0.query[kSecMatchLimit as String] as? String == kSecMatchLimitAll as String })
    }
}
