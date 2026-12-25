import PlatformServices
import XCTest
@testable import PasscodeCore

private final class TestSecrets: PlatformSecrets {
    var items: [String: [String: Data]] = [:]
    var error: PlatformSecretsError?
    var refusesWrites = false
    var step = 0
    var failsAt: Range<Int>?
    var losesAnswers = false

    private func check(writing: Bool) throws {
        if let error = self.error {
            throw error
        }
        if writing, self.refusesWrites {
            throw PlatformSecretsError.failed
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
        try self.check(writing: false)
        return self.items.keys.filter { $0.hasPrefix(prefix) }.sorted()
    }

    func accounts(service: String) throws -> [String] {
        try self.check(writing: false)
        return (self.items[service] ?? [:]).keys.sorted()
    }

    func read(service: String, account: String) throws -> Data? {
        try self.check(writing: false)
        return self.items[service]?[account]
    }

    func add(_ secret: Data, service: String, account: String) throws {
        try self.check(writing: true)
        guard self.items[service]?[account] == nil else {
            throw PlatformSecretsError.duplicate
        }
        self.items[service, default: [:]][account] = secret
        try self.fail(answering: true)
    }

    func replace(_ secret: Data, service: String, account: String) throws -> Bool {
        try self.check(writing: true)
        guard self.items[service]?[account] != nil else {
            return false
        }
        self.items[service]?[account] = secret
        try self.fail(answering: true)
        return true
    }

    func remove(service: String, account: String) throws {
        try self.check(writing: true)
        self.items[service]?[account] = nil
        try self.fail(answering: true)
    }
}

final class PasscodeSecretsTests: XCTestCase {
    private let service = "org.telegram.passcode.v1"
    private let secrets = TestSecrets()
    private var time: (boot: Int64, uptime: TimeInterval) = (1, 1000)

    override func setUp() {
        super.setUp()
        PasscodeSession.setApplicationAvailable(true)
    }

    override func tearDown() {
        PasscodeSession.setApplicationAvailable(false)
        super.tearDown()
    }

    private func store(_ secrets: PlatformSecrets? = nil, scope: String? = nil) throws -> PasscodeCredentialStore {
        let environment = PasscodeEnvironment()
        try environment.configure(PasscodeConfiguration(appGroupIdentifier: "org.telegram.tests", processRole: .mainApp, biometricKeychainService: "tests", keychainScope: scope), privateAccessGroup: { "tests" })
        let secrets = secrets ?? self.secrets
        return PasscodeCredentialStore(storage: PasscodeKeychain(environment: environment, secrets: { secrets }), hash: PasscodeHash(kind: "argon2id", memory: 8, passes: 1, lanes: 1), clock: { self.time })
    }

    private func assertThrows<Value>(_ expected: PasscodeError, line: UInt = #line, _ body: () throws -> Value) {
        XCTAssertThrowsError(try body(), line: line) { error in
            XCTAssertEqual(error as? PasscodeError, expected, line: line)
        }
    }

    func testAPasscodeProtectsTheSameKeyAfterARestart() throws {
        let key = try self.store().unprotectedSession(namespace: "tests").withKey { $0 }
        _ = try self.store().setPasscode("1234", kind: .digits4, session: nil)
        XCTAssertEqual(self.secrets.items.keys.sorted(), [self.service])
        XCTAssertEqual(self.secrets.items[self.service]?.keys.sorted(), ["credential", "device"])
        let record = try JSONDecoder().decode(PasscodeCredentialStore.Record.self, from: XCTUnwrap(self.secrets.items[self.service]?["credential"]))
        XCTAssertNil(record.unprotectedKey)
        XCTAssertEqual(try self.store().verify("1234", scope: .resource(namespace: "tests")).withKey { $0 }, key)
        self.assertThrows(.authenticationRequired) { try self.store().unprotectedSession(namespace: "tests") }
    }

    func testAScopeKeepsItsOwnSecrets() throws {
        _ = try self.store(scope: "debug").setPasscode("1234", kind: .digits4, session: nil)
        XCTAssertEqual(self.secrets.items.keys.sorted(), ["org.telegram.scoped.debug/" + self.service])
        XCTAssertFalse(try self.store().hasStoredCredential())
        XCTAssertTrue(try self.store(scope: "debug").hasStoredCredential())
    }

    func testWrongCodesAreCountedAndSlowedDown() throws {
        _ = try self.store().setPasscode("1234", kind: .digits4, session: nil)
        for _ in 0 ..< 6 {
            self.assertThrows(.invalidCode) { try self.store().verify("4321", scope: .appUnlock) }
        }
        self.assertThrows(.cooldown(60)) { try self.store().verify("1234", scope: .appUnlock) }
        self.time = (2, 5)
        self.assertThrows(.cooldown(60)) { try self.store().verify("1234", scope: .appUnlock) }
        self.time.uptime += 61
        XCTAssertNoThrow(try self.store().verify("1234", scope: .appUnlock))
        XCTAssertNil(self.secrets.items[self.service]?["attempts"])
    }

    func testDamagedSecretsAreRefused() throws {
        _ = try self.store().setPasscode("1234", kind: .digits4, session: nil)
        let credential = try XCTUnwrap(self.secrets.items[self.service]?["credential"])
        var record = try JSONDecoder().decode(PasscodeCredentialStore.Record.self, from: credential)
        record.wrappedKey?[20] ^= 1
        self.secrets.items[self.service]?["credential"] = try JSONEncoder().encode(record)
        self.assertThrows(.invalidCode) { try self.store().verify("1234", scope: .appUnlock) }
        for damaged in [Data(), credential.dropLast(), Data("{}".utf8)] {
            self.secrets.items[self.service]?["credential"] = Data(damaged)
            self.assertThrows(.corrupted) { try self.store().verify("1234", scope: .appUnlock) }
            self.assertThrows(.corrupted) { try self.store().unprotectedSession(namespace: "tests") }
        }
        self.secrets.items[self.service]?["credential"] = credential
        self.secrets.items[self.service]?["device"] = Data(count: 31)
        self.assertThrows(.unavailable) { try self.store().verify("1234", scope: .appUnlock) }
    }

    func testWithoutASecretStoreNothingWorks() throws {
        let store = try self.store(UnavailableSecrets())
        self.assertThrows(.unavailable) { try store.hasStoredCredential() }
        self.assertThrows(.unavailable) { try store.protectionSettings() }
        self.assertThrows(.unavailable) { try store.unprotectedSession(namespace: "tests") }
        self.assertThrows(.unavailable) { try store.setPasscode("1234", kind: .digits4, session: nil) }
        self.assertThrows(.unavailable) { try store.migrateLegacy(code: "1234", kind: .digits4) }
        self.assertThrows(.unavailable) { try store.verify("1234", scope: .appUnlock) }
        self.assertThrows(.unavailable) { try store.resetCredential(removingProtectedData: {}) }
    }

    func testTheAppHasNoStoreForThePasscodeYet() throws {
        self.assertThrows(.unavailable) { try PasscodeKeychain().read("credential") }
        self.assertThrows(.unavailable) { try PasscodeKeychain().write(Data(count: 32), account: "device") }
        self.assertThrows(.unavailable) { try PasscodeKeychain().remove("credential") }
        self.assertThrows(.unavailable) { try PasscodeCredentialStore.shared.unprotectedSession(namespace: "tests") }
    }

    func testARefusedWriteLeavesNothingBehind() throws {
        self.secrets.refusesWrites = true
        self.assertThrows(.keychain(-1)) { try self.store().unprotectedSession(namespace: "tests") }
        self.assertThrows(.keychain(-1)) { try self.store().setPasscode("1234", kind: .digits4, session: nil) }
        XCTAssertEqual(self.secrets.items, [:])
    }

    private func failingAtEachStep(_ operation: (PasscodeCredentialStore) throws -> Void, line: UInt = #line, check: (Bool) throws -> Void) throws {
        let start = self.secrets.items
        for (losesAnswers, once) in [(false, true), (false, false), (true, true), (true, false)] {
            self.secrets.losesAnswers = losesAnswers
            for step in 1 ... 50 {
                self.secrets.items = start
                self.secrets.step = 0
                self.secrets.failsAt = step ..< (once ? step + 1 : .max)
                let store = try self.store()
                let succeeded = Result { try operation(store) }
                let wasReached = self.secrets.step >= step
                self.secrets.failsAt = nil
                if case .success = succeeded {
                    try check(true)
                } else {
                    XCTAssertTrue(wasReached, line: line)
                    try check(false)
                }
                if !wasReached {
                    XCTAssertGreaterThan(step, 1, line: line)
                    break
                }
                XCTAssertLessThan(step, 50, line: line)
            }
        }
        self.secrets.items = start
    }

    private func key(_ code: String) -> Data? {
        self.secrets.items[self.service]?["attempts"] = nil
        return try? self.store().verify(code, scope: .resource(namespace: "tests")).withKey { $0 }
    }

    func testAStoreThatFailsAtAnyStepNeverLosesTheKey() throws {
        let key = try self.store().unprotectedSession(namespace: "tests").withKey { $0 }
        try self.failingAtEachStep({ _ = try $0.setPasscode("1234", kind: .digits4, session: nil) }, check: { succeeded in
            let isProtected = self.key("1234") == key
            XCTAssertTrue(isProtected || (try? self.store().unprotectedSession(namespace: "tests").withKey { $0 }) == key)
            XCTAssertTrue(isProtected || !succeeded)
        })
        _ = try self.store().setPasscode("1234", kind: .digits4, session: nil)
        try self.failingAtEachStep({ store in
            _ = try store.setPasscode("123456", kind: .digits6, session: store.verify("1234", scope: .managePasscode))
        }, check: { succeeded in
            let isChanged = self.key("123456") == key
            XCTAssertTrue(isChanged || self.key("1234") == key)
            XCTAssertTrue(isChanged || !succeeded)
        })
        try self.failingAtEachStep({ store in
            try store.disablePasscode(session: store.verify("1234", scope: .managePasscode))
        }, check: { succeeded in
            let isOpen = (try? self.store().unprotectedSession(namespace: "tests").withKey { $0 }) == key
            XCTAssertTrue(isOpen || self.key("1234") == key)
            XCTAssertTrue(isOpen || !succeeded)
        })
    }

    func testAFirstKeyIsOnlyUsedOnceItIsStored() throws {
        var used: Data?
        try self.failingAtEachStep({ store in
            used = nil
            used = try store.unprotectedSession(namespace: "tests").withKey { $0 }
        }, check: { succeeded in
            XCTAssertEqual(used != nil, succeeded)
            let stored = try self.store().unprotectedSession(namespace: "tests").withKey { $0 }
            XCTAssertTrue(used == nil || used == stored)
        })
    }

    func testAResetThatFailsAtAnyStepCanBeRepeated() throws {
        _ = try self.store().setPasscode("1234", kind: .digits4, session: nil)
        let before = self.secrets.items
        try self.failingAtEachStep({ try $0.resetCredential(removingProtectedData: {}) }, check: { succeeded in
            if !succeeded {
                try self.store().resetCredential(removingProtectedData: {})
            }
            XCTAssertNoThrow(try self.store().unprotectedSession(namespace: "tests"))
            XCTAssertNotEqual(self.secrets.items[self.service]?["device"], before[self.service]?["device"])
        })
        self.assertThrows(.cancelled) { try self.store().resetCredential(removingProtectedData: { throw PasscodeError.cancelled }) }
        XCTAssertEqual(self.secrets.items, before)
    }

    func testACancelledUnlockIsACancellation() throws {
        self.secrets.error = .cancelled
        self.assertThrows(.cancelled) { try self.store().verify("1234", scope: .appUnlock) }
        self.assertThrows(.cancelled) { try self.store().setPasscode("1234", kind: .digits4, session: nil) }
    }

    func testBiometricsAreRefusedAndNothingIsWritten() throws {
        let store = try self.store()
        _ = try store.setPasscode("1234", kind: .digits4, session: nil)
        let session = try store.verify("1234", scope: .settings)
        let before = self.secrets.items
        self.assertThrows(.biometricsUnavailable) { try store.enableBiometrics(session: session, context: LAContext()) }
        self.assertThrows(.biometricsUnavailable) { try store.authenticateBiometrics(context: LAContext(), scope: .resource(namespace: "tests")) }
        self.assertThrows(.biometricsUnavailable) { try PasscodeKeychain(secrets: { self.secrets }).write(Data(count: 32), account: "credential", biometric: true) }
        self.assertThrows(.biometricsUnavailable) { try PasscodeKeychain(secrets: { self.secrets }).write(Data(count: 32), account: "biometric.1") }
        self.assertThrows(.biometricsUnavailable) { try PasscodeKeychain(secrets: { self.secrets }).read("biometric.1") }
        XCTAssertEqual(self.secrets.items, before)
        XCTAssertFalse(try store.protectionSettings().biometricsEnabled)
    }

    func testOnlyLiveSessionsAreKept() throws {
        let store = try self.store()
        var session: PasscodeSession? = try store.unprotectedSession(namespace: "tests")
        weak var released = session
        session = nil
        XCTAssertNil(released)
        let standard = try store.unprotectedSession(namespace: "tests")
        let managed = try store.unprotectedSession(namespace: "tests", lifetime: .ownerManaged)
        PasscodeSession.setApplicationAvailable(false)
        XCTAssertFalse(standard.isValid)
        XCTAssertTrue(managed.isValid)
        self.assertThrows(.unavailable) { try managed.withKey { $0 } }
        PasscodeSession.invalidateAll()
        XCTAssertFalse(managed.isValid)
    }

    func testAnotherStoreWaitsForTheLock() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let (first, second) = (try self.store(), try self.store())
        first.configureLock(directory: folder.path)
        second.configureLock(directory: folder.path)
        _ = try first.unprotectedSession(namespace: "tests")
        let entered = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        try first.resetCredential {
            DispatchQueue.global().async {
                entered.signal()
                _ = try? second.hasStoredCredential()
                finished.signal()
            }
            entered.wait()
            XCTAssertEqual(finished.wait(timeout: .now() + 0.3), .timedOut)
        }
        XCTAssertEqual(finished.wait(timeout: .now() + 10), .success)
        second.configureLock(directory: folder.appendingPathComponent("missing").path)
        self.assertThrows(.unavailable) { try second.hasStoredCredential() }
    }

    func testTheSystemGivesABootIdentityAndRandomBytes() throws {
        XCTAssertNotEqual(posix_boot_identity(), 0)
        XCTAssertEqual(posix_boot_identity(), posix_boot_identity())
        XCTAssertNotEqual(try PasscodeCrypto.random(32), try PasscodeCrypto.random(32))
        XCTAssertTrue((PasscodeCrypto.minimumIterations ... PasscodeCrypto.maximumIterations).contains(PasscodeCrypto.iterations()))
    }
}
