import PlatformServices
import WalletEngineFFI
import XCTest
@testable import PasscodeCore
@testable import WalletContext

private final class TestSecrets: PlatformSecrets {
    var items: [String: [String: Data]] = [:]
    var error: PlatformSecretsError?
    var removalsLeft = Int.max
    var step = 0
    var failsAt: Range<Int>?
    var losesAnswers = false

    private func check() throws {
        if let error = self.error {
            throw error
        }
        try self.fail(answering: false)
    }

    private func fail(answering: Bool) throws {
        if !answering {
            self.step += 1
        }
        if self.losesAnswers == answering, self.failsAt?.contains(self.step) == true {
            throw PlatformSecretsError.failed
        }
    }

    func services(prefix: String) throws -> [String] {
        try self.check()
        return self.items.filter { $0.key.hasPrefix(prefix) && !$0.value.isEmpty }.keys.sorted()
    }

    func accounts(service: String) throws -> [String] {
        try self.check()
        return (self.items[service] ?? [:]).keys.sorted()
    }

    func read(service: String, account: String) throws -> Data? {
        try self.check()
        return self.items[service]?[account]
    }

    func add(_ secret: Data, service: String, account: String) throws {
        try self.check()
        self.items[service, default: [:]][account] = secret
        try self.fail(answering: true)
    }

    func replace(_ secret: Data, service: String, account: String) throws -> Bool {
        try self.check()
        guard self.items[service]?[account] != nil else {
            return false
        }
        self.items[service]?[account] = secret
        try self.fail(answering: true)
        return true
    }

    func remove(service: String, account: String) throws {
        try self.check()
        guard self.removalsLeft > 0 else {
            throw PlatformSecretsError.failed
        }
        self.removalsLeft -= 1
        self.items[service]?[account] = nil
        try self.fail(answering: true)
    }
}

final class WalletSecretsTests: XCTestCase {
    private let phrase = Data("made up words that are no phrase".utf8)
    private let reference = ProtectedSecretRef(value: "wallet:made up")
    private let environment = PasscodeEnvironment()
    private var secrets = TestSecrets()
    private var wallets = WalletSecrets()

    override func setUpWithError() throws {
        PasscodeSession.setApplicationAvailable(true)
        try self.environment.configure(PasscodeConfiguration(appGroupIdentifier: "org.telegram.tests", processRole: .mainApp, biometricKeychainService: "tests"), privateAccessGroup: { "tests" })
        let secrets = TestSecrets()
        self.secrets = secrets
        self.wallets = WalletSecrets(secrets: secrets, services: secrets.services, credentials: PasscodeCredentialStore(storage: PasscodeKeychain(environment: self.environment, secrets: { secrets })))
    }

    private func reset() throws {
        try resetWalletLocalSecrets(environment: self.environment, credentials: self.wallets.credentials) {
            try WalletVault.removeAll(environment: self.environment, secrets: self.wallets)
        }
    }

    private func storage(_ namespace: String) -> WalletEngineStorage {
        return WalletEngineStorage(namespace: namespace, secrets: self.wallets)
    }

    override func tearDown() {
        PasscodeSession.setApplicationAvailable(false)
        super.tearDown()
    }

    private func assertThrows<Failure: Error & Equatable, Value>(_ expected: Failure, line: UInt = #line, _ body: () async throws -> Value) async {
        do {
            _ = try await body()
            XCTFail("nothing was thrown", line: line)
        } catch {
            XCTAssertEqual(error as? Failure, expected, "\(type(of: error))", line: line)
        }
    }

    private func store(_ namespace: String) async throws -> WalletEngineStorage {
        let storage = self.storage(namespace)
        try await storage.storeProtectedSecret(ProtectedSecretStore(secretRef: self.reference, bytes: self.phrase, requireUserPresence: false))
        try await storage.saveDescriptor(WalletEngineDescriptorRecord(recordId: "made up", address: "address", publicKey: Data(count: 32), secretRef: self.reference.value))
        return storage
    }

    private func read(_ storage: WalletEngineStorage) async throws -> Data {
        return try await storage.readProtectedSecret(ProtectedSecretRead(secretRef: self.reference, reason: .revealRecoveryPhrase, prompt: ""))
    }

    func testASecretIsSealedAndOpensOnlyInItsWallet() async throws {
        let storage = try await self.store("a")
        let service = "org.telegram.ton-wallet.vault.v1.envelope."
        let sealed = try XCTUnwrap(self.secrets.items[service + "a"]?[self.reference.value])
        XCTAssertNil(sealed.range(of: self.phrase))
        let envelope = try JSONDecoder().decode(WalletSecretEnvelope.self, from: sealed)
        XCTAssertNil(envelope.ciphertext.range(of: self.phrase))
        let opened = try await self.read(storage)
        XCTAssertEqual(opened, self.phrase)
        let isStored = try await storage.containsProtectedSecret(self.reference)
        XCTAssertTrue(isStored)
        self.secrets.items[service + "b"] = [self.reference.value: sealed]
        await self.assertThrows(PasscodeError.corrupted) { try await self.read(self.storage("b")) }
        try await storage.deleteProtectedSecret(self.reference)
        let isLeft = try await storage.containsProtectedSecret(self.reference)
        XCTAssertFalse(isLeft)
    }

    func testDamagedSecretsAreRefused() async throws {
        let storage = try await self.store("a")
        let service = "org.telegram.ton-wallet.vault.v1.envelope.a"
        let sealed = try XCTUnwrap(self.secrets.items[service]?[self.reference.value])
        let envelope = try JSONDecoder().decode(WalletSecretEnvelope.self, from: sealed)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: sealed) as? [String: Any])
        for (name, value) in [("wrappedDek", envelope.wrappedDek), ("ciphertext", envelope.ciphertext)] {
            for position in [0, 12, value.count - 1] {
                var damaged = value
                damaged[position] ^= 1
                fields[name] = damaged.base64EncodedString()
                self.secrets.items[service]?[self.reference.value] = try JSONSerialization.data(withJSONObject: fields)
                await self.assertThrows(PasscodeError.corrupted) { try await self.read(storage) }
            }
            fields[name] = value.base64EncodedString()
        }
        self.secrets.items[service]?[self.reference.value] = Data(sealed.dropLast())
        await self.assertThrows(PasscodeError.corrupted) { try await self.read(storage) }
        self.secrets.items["org.telegram.ton-wallet.engine.v2.descriptor.a"]?["wallet"] = Data("{}".utf8)
        await self.assertThrows(WalletEngineStorageError.corrupted) { try await storage.loadDescriptor() }
    }

    func testWithoutASecretStoreNothingWorks() async throws {
        let storage = try await self.store("a")
        let items = self.secrets.items
        self.secrets.error = .unavailable
        await self.assertThrows(PasscodeError.unavailable) { try await self.store("b") }
        await self.assertThrows(WalletEngineStorageError.keychainStatus(-25291)) { try await storage.loadDescriptor() }
        await self.assertThrows(WalletEngineStorageError.keychainStatus(-25291)) { try await self.read(storage) }
        await self.assertThrows(WalletEngineStorageError.keychainStatus(-25291)) { try await storage.containsProtectedSecret(self.reference) }
        await self.assertThrows(WalletEngineStorageError.keychainStatus(-25291)) { try await storage.deleteProtectedSecret(self.reference) }
        await self.assertThrows(PasscodeError.unavailable) { try self.reset() }
        XCTAssertEqual(self.secrets.items, items)
    }

    func testTheAppHasNoStoreForWalletsYet() async throws {
        let storage = WalletEngineStorage(namespace: "a")
        await self.assertThrows(PasscodeError.unavailable) { try await storage.storeProtectedSecret(ProtectedSecretStore(secretRef: self.reference, bytes: self.phrase, requireUserPresence: false)) }
        await self.assertThrows(WalletEngineStorageError.keychainStatus(-25291)) { try await storage.loadDescriptor() }
        await self.assertThrows(WalletEngineStorageError.keychainStatus(-25291)) { try await storage.saveDescriptor(WalletEngineDescriptorRecord(recordId: "made up", address: "address", publicKey: Data(count: 32), secretRef: self.reference.value)) }
        await self.assertThrows(PasscodeError.unavailable) { try WalletVault.removeAll(environment: self.environment) }
    }

    func testNothingIsWrittenOverASecretThatCannotBeRead() async throws {
        let storage = try await self.store("a")
        let items = self.secrets.items
        let descriptor = WalletEngineDescriptorRecord(recordId: "other", address: "other", publicKey: Data(count: 32), secretRef: "other")
        self.secrets.step = 0
        self.secrets.failsAt = 1 ..< 2
        await self.assertThrows(WalletEngineStorageError.keychainStatus(-1)) { try await storage.saveDescriptor(descriptor) }
        XCTAssertEqual(self.secrets.step, 1)
        XCTAssertEqual(self.secrets.items, items)
        try await storage.saveDescriptor(descriptor)
        let saved = try await storage.loadDescriptor()
        XCTAssertEqual(saved, descriptor)
    }

    func testAResetRemovesEveryWalletAndNothingElse() async throws {
        for namespace in ["a", "b"] {
            let storage = try await self.store(namespace)
            let mutation = JournalCompareExchange(key: JournalKey(recordId: "made up", slot: "send"), expectedVersion: nil, replacement: JournalRecord(version: 1, payload: Data([1])))
            let result = try await storage.compareExchangeJournal(mutation)
            XCTAssertTrue(result.applied)
        }
        let others = ["org.telegram.ton-walletx.a": ["1": Data([1])], "org.telegram.ton-wallet": ["1": Data([2])], "org.telegram.scoped.debug/org.telegram.ton-wallet.a": ["1": Data([3])]]
        self.secrets.items.merge(others) { $1 }
        let credential = try XCTUnwrap(self.secrets.items["org.telegram.passcode.v1"]?["credential"])
        try self.reset()
        XCTAssertEqual(try self.secrets.services(prefix: "org.telegram.ton-wallet."), [])
        for (service, accounts) in others {
            XCTAssertEqual(self.secrets.items[service], accounts)
        }
        XCTAssertNotEqual(self.secrets.items["org.telegram.passcode.v1"]?["credential"], credential)
    }

    func testAResetThatStopsInTheMiddleIsAnErrorAndKeepsTheCredential() async throws {
        let storage = try await self.store("a")
        _ = try await self.store("b")
        let credential = try XCTUnwrap(self.secrets.items["org.telegram.passcode.v1"])
        self.secrets.removalsLeft = 1
        await self.assertThrows(PasscodeError.keychain(-1)) { try self.reset() }
        XCTAssertEqual(self.secrets.items["org.telegram.passcode.v1"], credential)
        XCTAssertEqual(try self.secrets.services(prefix: "org.telegram.ton-wallet.").count, 3)
        let opened = try await self.read(storage)
        XCTAssertEqual(opened, self.phrase)
        self.secrets.removalsLeft = .max
        try self.reset()
        XCTAssertEqual(try self.secrets.services(prefix: "org.telegram.ton-wallet."), [])
    }

    private func failingAtEachStep(_ operation: () async throws -> Void, line: UInt = #line, check: (Bool) async throws -> Void) async throws {
        let start = self.secrets.items
        for (losesAnswers, once) in [(false, true), (false, false), (true, true), (true, false)] {
            self.secrets.losesAnswers = losesAnswers
            for step in 1 ... 100 {
                self.secrets.items = start
                self.secrets.step = 0
                self.secrets.failsAt = step ..< (once ? step + 1 : .max)
                var succeeded = true
                do {
                    try await operation()
                } catch {
                    succeeded = false
                }
                let wasReached = self.secrets.step >= step
                self.secrets.failsAt = nil
                try await check(succeeded)
                if !wasReached {
                    XCTAssertGreaterThan(step, 1, line: line)
                    break
                }
                XCTAssertLessThan(step, 100, line: line)
            }
        }
        self.secrets.items = start
    }

    func testAStoreThatFailsAtAnyStepNeverLosesAWallet() async throws {
        let storage = try await self.store("a")
        let other = Data("other made up words".utf8)
        let reference = ProtectedSecretRef(value: "wallet:other")
        let descriptor = WalletEngineDescriptorRecord(recordId: "other", address: "other", publicKey: Data(count: 32), secretRef: reference.value)
        try await self.failingAtEachStep({
            try await storage.installReplacementCandidate(descriptor, secret: other)
        }, check: { succeeded in
            let opened = try await self.read(storage)
            XCTAssertEqual(opened, self.phrase)
            let isStored = try await storage.containsProtectedSecret(reference)
            XCTAssertTrue(isStored || !succeeded)
            if isStored {
                let candidate = try await storage.readProtectedSecret(ProtectedSecretRead(secretRef: reference, reason: .revealRecoveryPhrase, prompt: ""))
                XCTAssertEqual(candidate, other)
            }
            try await storage.discardReplacementCandidate(recordId: "other")
            let left = try await storage.loadReplacementCandidate()
            XCTAssertNil(left)
        })
    }

    func testAKeyRotationThatFailsAtAnyStepKeepsAKeyThatSigns() async throws {
        let storage = try await self.store("a")
        let newPhrase = Data("other made up words".utf8)
        let (oldKey, newKey) = (Data(count: 32), Data(repeating: 1, count: 32))
        let wallet = try await storage.loadDescriptor()
        let descriptor = try XCTUnwrap(wallet)
        func rotate() async throws {
            _ = try await storage.installKeyRotationCandidate(operationId: "1", descriptor: descriptor, previousPublicKey: oldKey, newPublicKey: newKey, validUntil: 1, candidateSecret: newPhrase)
            _ = try await storage.markKeyRotationSubmissionStarted(operationId: "1")
        }
        try await self.failingAtEachStep(rotate, check: { _ in
            let opened = try await self.read(storage)
            XCTAssertEqual(opened, self.phrase)
        })
        try await rotate()
        try await self.failingAtEachStep({
            _ = try await storage.markKeyRotationChainApplied(operationId: "1", verifiedPublicKey: newKey)
            try await storage.completeKeyRotation(operationId: "1")
        }, check: { _ in
            if let record = try await storage.loadKeyRotation(), record.phase == .submissionStarted {
                let candidate = try await storage.keyRotationCandidateSecret(operationId: "1")
                XCTAssertEqual(candidate, newPhrase)
                _ = try await storage.markKeyRotationChainApplied(operationId: "1", verifiedPublicKey: newKey)
            }
            let opened = try await self.read(storage)
            XCTAssertEqual(opened, newPhrase)
            try await storage.completeKeyRotation(operationId: "1")
            let left = try await storage.loadKeyRotation()
            XCTAssertNil(left)
        })
        try await self.failingAtEachStep({
            try await storage.restorePreviousKeyRotationSecret(operationId: "1", verifiedPublicKey: oldKey, removeRecord: true)
        }, check: { _ in
            if let record = try await storage.loadKeyRotation(), record.phase != .previousRestored {
                try await storage.restorePreviousKeyRotationSecret(operationId: "1", verifiedPublicKey: oldKey, removeRecord: true)
            }
            let opened = try await self.read(storage)
            XCTAssertEqual(opened, self.phrase)
            try await storage.cleanupRestoredKeyRotation(operationId: "1")
        })
    }

    func testAJournalKeepsItsVersions() async throws {
        let storage = self.storage("a")
        let key = JournalKey(recordId: "made up", slot: "send")
        let first = JournalRecord(version: 1, payload: Data([1]))
        let second = JournalRecord(version: 2, payload: Data([2]))
        let missing = try await storage.compareExchangeJournal(JournalCompareExchange(key: key, expectedVersion: 1, replacement: second))
        XCTAssertFalse(missing.applied)
        let added = try await storage.compareExchangeJournal(JournalCompareExchange(key: key, expectedVersion: nil, replacement: first))
        XCTAssertTrue(added.applied)
        let stale = try await storage.compareExchangeJournal(JournalCompareExchange(key: key, expectedVersion: nil, replacement: second))
        XCTAssertFalse(stale.applied)
        XCTAssertEqual(stale.current, first)
        let replaced = try await storage.compareExchangeJournal(JournalCompareExchange(key: key, expectedVersion: 1, replacement: second))
        XCTAssertTrue(replaced.applied)
        let loaded = try await storage.loadJournal(key)
        XCTAssertEqual(loaded, second)
    }

    func testAChainStateIsReadFromNumbersOnly() throws {
        func parse(_ time: String) throws -> WalletTransferChainState {
            return try WalletTransferChainState.parse(account: Data(#"{"ok":true,"result":{"sync_utime":\#(time),"state":"uninitialized"}}"#.utf8), seqno: nil)
        }
        XCTAssertEqual(try parse("1790000000").providerTime, 1790000000)
        XCTAssertEqual(try parse("1").providerTime, 1)
        for time in ["true", "false", "-1", "1.5", "\"1\"", "null"] {
            XCTAssertThrowsError(try parse(time), time)
        }
    }
}
