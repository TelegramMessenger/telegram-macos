import Foundation
import XCTest
import BuildConfig
#if canImport(CommonCrypto)
import CommonCrypto
import CryptoUtils
import MurMurHash32
#else
import ContentDigest
#endif
#if os(Windows)
import WinSDK
#endif

final class InMemoryDeviceKeys {
    private let lock = NSLock()
    private var keys: [String: Data] = [:]
    private var forced: DatabaseDeviceKeyStatus?
    private var requests: [(root: String, create: Bool)] = []
    private var scripted: [DatabaseDeviceKeyStatus] = []
    var perProfile = false

    private func failure(_ status: DatabaseDeviceKeyStatus) -> DatabaseDeviceKey {
        switch status {
        case .missing:
            return DatabaseDeviceKey.missing()
        case .damaged:
            return DatabaseDeviceKey.damaged()
        default:
            return DatabaseDeviceKey.unavailable()
        }
    }

    func provide(_ root: String, _ create: Bool) -> DatabaseDeviceKey {
        lock.lock()
        defer { lock.unlock() }
        requests.append((root, create))
        if !scripted.isEmpty { return failure(scripted.removeFirst()) }
        if let forced { return failure(forced) }
        let slot = perProfile ? root : "device"
        if let key = keys[slot] { return DatabaseDeviceKey.available(key) }
        guard create else { return DatabaseDeviceKey.missing() }
        let key = Data((0 ..< 32).map { _ in UInt8.random(in: .min ... .max) })
        keys[slot] = key
        return DatabaseDeviceKey.available(key)
    }

    var key: Data? {
        get { lock.lock(); defer { lock.unlock() }; return keys["device"] }
        set { lock.lock(); keys["device"] = newValue; lock.unlock() }
    }

    func force(_ status: DatabaseDeviceKeyStatus?) { lock.lock(); forced = status; lock.unlock() }

    func failNext(_ statuses: [DatabaseDeviceKeyStatus]) { lock.lock(); scripted = statuses; lock.unlock() }

    func resetRequests() { lock.lock(); requests = []; lock.unlock() }

    var calls: Int { lock.lock(); defer { lock.unlock() }; return requests.count }

    var creations: Int { lock.lock(); defer { lock.unlock() }; return requests.filter { $0.create }.count }
    var roots: [String] { lock.lock(); defer { lock.unlock() }; return requests.map { $0.root } }
}

class AppEncryptionParametersTests: XCTestCase {
    fileprivate var root: URL!
    fileprivate var committed: String?
    fileprivate let payload = Data((0..<48).map(UInt8.init))
    fileprivate var deviceKeys: InMemoryDeviceKeys?
    var envelopeLength: Int { 141 }

    func installDeviceKeys() {
        AppEncryptionParameters.setDeviceKeyProvider(nil, owner: false)
    }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("database-security-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        committed = ""
        AppEncryptionParameters.setTransactionResolver { [weak self] in self?.committed }
        installDeviceKeys()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        try FileManager.default.removeItem(at: root)
        AppEncryptionParameters.setTransactionResolver { nil }
        AppEncryptionParameters.setDeviceKeyProvider(nil, owner: false)
        deviceKeys = nil
        root = nil
    }

    fileprivate var encrypted: URL { root.appendingPathComponent(".tempkeyEncrypted.v2") }
    fileprivate var legacyEncrypted: URL { root.appendingPathComponent(".tempkeyEncrypted") }
    fileprivate var legacy: URL { root.appendingPathComponent(".tempkey") }
    fileprivate var pending: URL { root.appendingPathComponent(".tempkeyEncrypted.pending") }

    fileprivate func allowNewFiles(_ isAllowed: Bool) throws {
        #if os(Windows)
        throw XCTSkip("Windows closes a folder for new files only through its access list")
        #else
        try FileManager.default.setAttributes([.posixPermissions: isAllowed ? 0o700 : 0o500], ofItemAtPath: root.path)
        #endif
    }

    fileprivate func makeLink(at url: URL, to target: URL) throws {
        do {
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        } catch {
            #if os(Windows)
            throw XCTSkip("Windows creates links only for administrators or in developer mode")
            #else
            throw error
            #endif
        }
    }

    fileprivate func makeParameters(passcode: String? = nil) -> AppEncryptionParameters {
        let parameters = AppEncryptionParameters(path: root.path)
        if let passcode { parameters.applyPasscode(passcode) }
        return parameters
    }

    @discardableResult fileprivate func lockedOut(_ status: AppEncryptionStatus? = nil, file: StaticString = #filePath, line: UInt = #line) -> AppEncryptionParameters {
        let parameters = makeParameters()
        XCTAssertNil(parameters.decrypt(), file: file, line: line)
        XCTAssertTrue(parameters.hasPasscode(), file: file, line: line)
        if let status { XCTAssertEqual(parameters.status(), status, file: file, line: line) }
        return parameters
    }

    fileprivate func bytes(_ parameters: AppEncryptionParameters, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
        let decrypted = try XCTUnwrap(parameters.decrypt(), file: file, line: line)
        XCTAssertEqual(decrypted.key.count, 32, file: file, line: line)
        XCTAssertEqual(decrypted.salt.count, 16, file: file, line: line)
        return decrypted.key + decrypted.salt
    }

    fileprivate func encryptedLegacy(passcode: String, padding: Data = Data(count: 12)) throws -> Data {
        #if canImport(CommonCrypto)
        var plain = payload
        var hash = murMurHash32Data(payload)
        withUnsafeBytes(of: &hash) { plain.append(contentsOf: $0) }
        plain.append(padding)
        let password = Data(passcode.utf8)
        let digest = password.withUnsafeBytes { CryptoSHA512($0.baseAddress!, Int32($0.count)) }
        return try XCTUnwrap(CryptoAES(true, digest.subdata(in: 0..<32), digest.subdata(in: 48..<64), plain))
        #else
        let checksum = Data([0x5b, 0x6f, 0xd0, 0x47])
        let digest = SHA512Digest.hash([UInt8](passcode.utf8))
        return Data(AES256BlockChain(key: Array(digest[0 ..< 32])).encrypt([UInt8](payload + checksum + padding), vector: Array(digest[48 ..< 64])))
        #endif
    }

    fileprivate func holdsLegacyDigest(_ parameters: AppEncryptionParameters) -> Bool {
        let digest = Mirror(reflecting: parameters).children.first { $0.label == "legacyDigest" }
        XCTAssertNotNil(digest)
        return digest.flatMap { $0.value as? [UInt8] } != nil
    }

    func testFreshStoreSurvivesRestartWithPrivateFilePermissions() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        XCTAssertEqual(try Data(contentsOf: encrypted).count, envelopeLength)
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertFalse(parameters.hasPasscode())
        let permissions = try FileManager.default.attributesOfItem(atPath: encrypted.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }

    func testPlaintextLegacyMigrationPreservesExactDatabaseKeyAndSalt() throws {
        try payload.write(to: legacy)
        XCTAssertEqual(try bytes(makeParameters()), payload)
        XCTAssertEqual(try Data(contentsOf: encrypted).count, envelopeLength)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertEqual(try bytes(makeParameters()), payload)
    }

    func testMatchingLeftoverPlaintextIsRemovedAfterVerifiedOpen() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        try original.write(to: legacy)
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
    }

    func testConflictingLegacyKeyNeverOverridesOrDisappears() throws {
        let original = try bytes(makeParameters())
        try payload.write(to: legacy)
        let parameters = makeParameters()
        XCTAssertEqual(try bytes(parameters), original)
        XCTAssertTrue(parameters.change("different"))
        XCTAssertEqual(try Data(contentsOf: legacy), payload)
        XCTAssertEqual(try bytes(makeParameters(passcode: "different")), original)
    }

    func testProtectedLegacyMigrationRejectsWrongPasscodeWithoutChangingFiles() throws {
        let old = try encryptedLegacy(passcode: "1234")
        try old.write(to: legacyEncrypted)
        let parameters = makeParameters(passcode: "wrong")
        XCTAssertNil(parameters.decrypt())
        XCTAssertEqual(try Data(contentsOf: legacyEncrypted), old)
        parameters.applyPasscode("1234")
        XCTAssertEqual(try bytes(parameters), payload)
        XCTAssertEqual(try Data(contentsOf: encrypted).count, envelopeLength)
        XCTAssertTrue(try legacyEncrypted.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), payload)
    }

    func testWrongPasscodeInvalidatesPreviouslyAuthenticatedCredentials() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        XCTAssertTrue(parameters.change("reused-password-1234"))
        let envelope = try Data(contentsOf: encrypted)
        parameters.applyPasscode("wrong")
        XCTAssertNil(parameters.decrypt())
        XCTAssertFalse(parameters.change("replacement"))
        XCTAssertEqual(try Data(contentsOf: encrypted), envelope)
        parameters.applyPasscode("reused-password-1234")
        XCTAssertEqual(try bytes(parameters), original)
        XCTAssertEqual(try bytes(parameters), original)
    }

    #if canImport(ObjectiveC)
    func testApplyingPasscodeDoesNotRetainItsPlaintextString() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        weak var suppliedPasscode: NSString?
        try autoreleasepool {
            let passcode = NSString(format: "security-regression-%@", UUID().uuidString)
            suppliedPasscode = passcode
            XCTAssertTrue(parameters.change(passcode as String))
            parameters.applyPasscode(passcode as String)
            XCTAssertEqual(try bytes(parameters), original)
        }
        XCTAssertNil(suppliedPasscode)
        XCTAssertEqual(try bytes(parameters), original)
    }
    #endif

    func testModernCredentialsDoNotRetainLegacyPasswordDigest() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        XCTAssertFalse(holdsLegacyDigest(parameters))
        XCTAssertTrue(parameters.change("1234"))
        XCTAssertFalse(holdsLegacyDigest(parameters))
        parameters.applyPasscode("1234")
        XCTAssertFalse(holdsLegacyDigest(parameters))
        let unknown = root.appendingPathComponent(".tempkeyEncrypted.guard-unrelated")
        let unrelated = Data(repeating: 0x9a, count: 64)
        try unrelated.write(to: unknown)
        parameters.applyPasscode("1234")
        XCTAssertFalse(holdsLegacyDigest(parameters))
        XCTAssertEqual(try Data(contentsOf: unknown), unrelated)
        XCTAssertEqual(try bytes(parameters), original)
    }

    func testRetainedObjectRefreshesAfterAnotherInstanceChangesAndRemovesPasscode() throws {
        let retained = makeParameters()
        let original = try bytes(retained)
        XCTAssertTrue(makeParameters().change("1234"))
        XCTAssertNil(retained.decrypt())
        XCTAssertFalse(retained.change("stale"))
        retained.applyPasscode("1234")
        XCTAssertEqual(try bytes(retained), original)
        XCTAssertTrue(makeParameters(passcode: "1234").change("5678"))
        XCTAssertNil(retained.decrypt())
        retained.applyPasscode("5678")
        XCTAssertEqual(try bytes(retained), original)
        XCTAssertTrue(makeParameters(passcode: "5678").remove())
        XCTAssertNil(retained.decrypt())
        retained.applyPasscode(AppEncryptionParameters.defaultKey())
        XCTAssertEqual(try bytes(retained), original)
        XCTAssertFalse(retained.hasPasscode())
    }

    func testCachedCredentialsRejectTamperedDeletedAndRewrappedEnvelope() throws {
        let retained = makeParameters()
        let original = try bytes(retained)
        XCTAssertTrue(retained.change("1234"))
        let envelope = try Data(contentsOf: encrypted)
        var corrupted = envelope
        corrupted[45] ^= 1
        try corrupted.write(to: encrypted)
        XCTAssertNil(retained.decrypt())
        XCTAssertFalse(retained.change("replacement"))
        XCTAssertEqual(try Data(contentsOf: encrypted), corrupted)
        try envelope.write(to: encrypted)
        XCTAssertEqual(try bytes(retained), original)
        XCTAssertTrue(makeParameters(passcode: "1234").change("1234"))
        XCTAssertNil(retained.decrypt())
        retained.applyPasscode("1234")
        XCTAssertEqual(try bytes(retained), original)
        try FileManager.default.removeItem(at: encrypted)
        XCTAssertNil(retained.decrypt())
        XCTAssertFalse(retained.change("replacement"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: encrypted.path))
    }

    func testReadOnlyProtectedLegacyMigrationRetriesOnTheSameObject() throws {
        let old = try encryptedLegacy(passcode: "1234")
        try old.write(to: legacyEncrypted)
        try allowNewFiles(false)
        defer { try? allowNewFiles(true) }
        let parameters = makeParameters(passcode: "1234")
        XCTAssertEqual(try bytes(parameters), payload)
        XCTAssertTrue(holdsLegacyDigest(parameters))
        XCTAssertEqual(try Data(contentsOf: legacyEncrypted), old)
        XCTAssertFalse(FileManager.default.fileExists(atPath: encrypted.path))
        try allowNewFiles(true)
        XCTAssertEqual(try bytes(parameters), payload)
        XCTAssertFalse(holdsLegacyDigest(parameters))
        XCTAssertEqual(try bytes(parameters), payload)
        XCTAssertEqual(try Data(contentsOf: encrypted).count, envelopeLength)
        XCTAssertTrue(try legacyEncrypted.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), payload)
    }

    func testReadOnlyPlaintextLegacyMigrationRetriesOnTheSameObject() throws {
        try payload.write(to: legacy)
        try allowNewFiles(false)
        defer { try? allowNewFiles(true) }
        let parameters = makeParameters()
        XCTAssertEqual(try bytes(parameters), payload)
        XCTAssertEqual(try Data(contentsOf: legacy), payload)
        try allowNewFiles(true)
        XCTAssertEqual(try bytes(parameters), payload)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertEqual(try bytes(parameters), payload)
        XCTAssertEqual(try bytes(makeParameters()), payload)
    }

    func testDefaultLegacyEnvelopeMigratesWithoutChangingDatabaseData() throws {
        try encryptedLegacy(passcode: AppEncryptionParameters.defaultKey()).write(to: legacyEncrypted)
        XCTAssertEqual(try bytes(makeParameters()), payload)
        XCTAssertFalse(makeParameters().hasPasscode())
    }

    func testLegacyValidChecksumWithNonzeroPaddingCannotMigrateOrReplaceOriginal() throws {
        for index in 0..<12 {
            var padding = Data(count: 12)
            padding[index] = 0x80
            let original = try encryptedLegacy(passcode: "1234", padding: padding)
            try original.write(to: legacyEncrypted)
            let parameters = makeParameters(passcode: "1234")
            XCTAssertNil(parameters.decrypt(), "padding byte \(index)")
            XCTAssertTrue(parameters.hasPasscode())
            XCTAssertFalse(parameters.change("5678"))
            XCTAssertEqual(try Data(contentsOf: legacyEncrypted), original)
            XCTAssertFalse(FileManager.default.fileExists(atPath: encrypted.path))
        }
    }

    func testFailedLegacyMigrationWriteKeepsPlaintextAndAccountUsable() throws {
        try payload.write(to: legacy)
        let parameters = makeParameters()
        try allowNewFiles(false)
        defer { try? allowNewFiles(true) }
        XCTAssertEqual(try bytes(parameters), payload)
        XCTAssertEqual(try Data(contentsOf: legacy), payload)
        XCTAssertFalse(FileManager.default.fileExists(atPath: encrypted.path))
    }

    func testReadOnlyLegacyProfileOpensBeforeAnyLockFileExists() throws {
        let old = try encryptedLegacy(passcode: "1234")
        try old.write(to: legacyEncrypted)
        try allowNewFiles(false)
        defer { try? allowNewFiles(true) }
        let parameters = makeParameters(passcode: "1234")
        XCTAssertEqual(try bytes(parameters), payload)
        XCTAssertTrue(parameters.hasPasscode())
        XCTAssertFalse(parameters.change("different"))
        XCTAssertEqual(try Data(contentsOf: legacyEncrypted), old)
    }

    func testTruncatedExistingEnvelopeNeverGeneratesReplacementKey() throws {
        for size in [0, 1, 47, 63, 65, 140, 142] {
            let corrupted = Data(repeating: 0xa5, count: size)
            try corrupted.write(to: encrypted)
            let parameters = makeParameters()
            XCTAssertNil(parameters.decrypt(), "length \(size)")
            XCTAssertTrue(parameters.hasPasscode(), "length \(size)")
            XCTAssertEqual(try Data(contentsOf: encrypted), corrupted)
        }
    }

    func testMissingEnvelopeWithExistingAccountNeverCreatesReplacement() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("account-123"), withIntermediateDirectories: true)
        _ = lockedOut()
        XCTAssertFalse(FileManager.default.fileExists(atPath: encrypted.path))
    }

    func testAccountsMetadataAloneDoesNotBlockTheFirstDatabaseKey() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("accounts-metadata"), withIntermediateDirectories: true)
        let parameters = makeParameters()
        let original = try bytes(parameters)
        XCTAssertFalse(parameters.hasPasscode())
        XCTAssertEqual(try Data(contentsOf: encrypted).count, envelopeLength)
        XCTAssertEqual(try bytes(makeParameters()), original)
    }

    func testInterruptedWriteArtifactPreventsGeneratingNewDatabaseKey() throws {
        try Data("incomplete".utf8).write(to: root.appendingPathComponent(".tempkeyEncrypted.writing-interrupted"))
        XCTAssertNil(makeParameters().decrypt())
        XCTAssertFalse(FileManager.default.fileExists(atPath: encrypted.path))
    }

    func testKeyCutOffBeforeItsFirstWriteLandedDoesNotBlockTheFolder() throws {
        let leftover = root.appendingPathComponent(".tempkeyEncrypted.v2.writing-interrupted")
        for written in [Data(), Data("TGKEY002".utf8)] {
            try written.write(to: leftover)
            XCTAssertEqual(try bytes(makeParameters()), try bytes(makeParameters()))
            XCTAssertEqual(try Data(contentsOf: leftover), written)
            for made in [encrypted, legacyEncrypted] { try? FileManager.default.removeItem(at: made) }
        }
        for name in ["account-1", "accounts-metadata", ".tempkey", ".tempkeyEncrypted", ".tempkeyEncrypted.v2", ".tempkeyEncrypted.writing-x", ".tempkeyEncrypted.guard-x"] {
            let kept = root.appendingPathComponent(name)
            try Data("kept".utf8).write(to: kept)
            XCTAssertNil(makeParameters().decrypt(), name)
            XCTAssertEqual(try Data(contentsOf: kept), Data("kept".utf8), name)
            XCTAssertEqual(FileManager.default.fileExists(atPath: encrypted.path), name == encrypted.lastPathComponent, name)
            try FileManager.default.removeItem(at: kept)
        }
    }

    func testEnvelopeTamperingCannotBypassPasscodeOrReplaceTheKey() throws {
        let parameters = makeParameters()
        XCTAssertTrue(parameters.change("1234"))
        let valid = try Data(contentsOf: encrypted)
        for offset in [0, 8, 12, 13, 29, 45, 76, 108, 109, 140] {
            var corrupted = valid
            corrupted[offset] ^= 1
            try corrupted.write(to: encrypted)
            let restarted = makeParameters(passcode: "1234")
            XCTAssertNil(restarted.decrypt(), "offset \(offset)")
            XCTAssertTrue(restarted.hasPasscode(), "offset \(offset)")
            XCTAssertEqual(try Data(contentsOf: encrypted), corrupted)
        }
    }

    func testTransactionCommitPreservesDatabaseKeyAcrossPasscodeChangeAndRestart() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        XCTAssertTrue(parameters.change("1234", credentialUpdate: { marker in
            self.committed = marker
            return true
        }))
        XCTAssertEqual(try bytes(parameters), original)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
        XCTAssertNil(makeParameters().decrypt())
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
    }

    func testFailedCredentialWriteLeavesOldEnvelopeAndOldPasscodeUsable() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        let oldEnvelope = try Data(contentsOf: encrypted)
        XCTAssertFalse(parameters.change("1234", credentialUpdate: { _ in false }))
        XCTAssertEqual(try Data(contentsOf: encrypted), oldEnvelope)
        XCTAssertEqual(try bytes(parameters), original)
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
    }

    func testPersistedMarkerControlsCommitEvenWhenCallbackReturnsFalse() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        XCTAssertTrue(parameters.change("1234", credentialUpdate: { marker in
            self.committed = marker
            return false
        }))
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
    }

    func testCallbackSuccessWithoutPersistedMarkerCannotCommit() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        XCTAssertFalse(parameters.change("1234", credentialUpdate: { _ in true }))
        XCTAssertEqual(try bytes(makeParameters()), original)
    }

    func testRestartDiscardsUncommittedPendingEnvelope() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        let oldEnvelope = try Data(contentsOf: encrypted)
        XCTAssertFalse(parameters.change("1234", credentialUpdate: { _ in
            self.committed = nil
            return false
        }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path))
        XCTAssertEqual(try Data(contentsOf: encrypted), oldEnvelope)
        committed = ""
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertEqual(try Data(contentsOf: encrypted), oldEnvelope)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
    }

    func testRestartFinishesCommittedTransactionWhenResolverWasUnavailable() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        var persisted: String?
        XCTAssertFalse(parameters.change("1234", credentialUpdate: { marker in
            persisted = marker
            self.committed = nil
            return true
        }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path))
        committed = try XCTUnwrap(persisted)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
        XCTAssertNil(makeParameters().decrypt())
    }

    func testSameObjectRecoversCommittedPendingCredentialsAfterResolverReturns() throws {
        let writer = makeParameters()
        let original = try bytes(writer)
        var persisted: String?
        XCTAssertFalse(writer.change("1234", credentialUpdate: { identifier in
            persisted = identifier
            self.committed = nil
            return true
        }))
        let retained = makeParameters(passcode: "1234")
        XCTAssertEqual(try bytes(retained), original)
        XCTAssertEqual(try bytes(writer), original)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path))
        committed = try XCTUnwrap(persisted)
        XCTAssertEqual(try bytes(retained), original)
        XCTAssertEqual(try bytes(writer), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
        XCTAssertEqual(try bytes(retained), original)
    }

    func testAbortedPendingCredentialsCannotAuthorizeAnExternalReplacement() throws {
        let writer = makeParameters()
        let oldEnvelope = try Data(contentsOf: encrypted)
        XCTAssertFalse(writer.change("1234", credentialUpdate: { _ in
            self.committed = nil
            return false
        }))
        let transaction = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: pending), format: nil) as? [String: Any])
        let rejectedEnvelope = try XCTUnwrap(transaction["envelope"] as? Data)
        let retained = makeParameters(passcode: "1234")
        XCTAssertNotNil(retained.decrypt())
        committed = ""
        XCTAssertNil(retained.decrypt())
        XCTAssertEqual(try Data(contentsOf: encrypted), oldEnvelope)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
        try rejectedEnvelope.write(to: encrypted)
        XCTAssertNil(retained.decrypt())
        XCTAssertFalse(retained.change("replacement"))
        XCTAssertEqual(try Data(contentsOf: encrypted), rejectedEnvelope)
    }

    func testCommittedTransactionRemainsRecoverableAfterPromotionWriteFailure() throws {
        try allowNewFiles(true)
        let parameters = makeParameters()
        let original = try bytes(parameters)
        let oldEnvelope = try Data(contentsOf: encrypted)
        _ = parameters.change("1234", credentialUpdate: { marker in
            self.committed = marker
            try! self.allowNewFiles(false)
            return true
        })
        defer { try? allowNewFiles(true) }
        XCTAssertEqual(try Data(contentsOf: encrypted), oldEnvelope)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path))
        XCTAssertEqual(try bytes(parameters), original)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
        XCTAssertFalse(makeParameters(passcode: "1234").change("5678", credentialUpdate: { _ in
            XCTFail("Another credential must not commit before pending promotion finishes")
            return true
        }))
        try allowNewFiles(true)
        XCTAssertEqual(try bytes(parameters), original)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
    }

    func testCorruptPendingTransactionPreservesBothCopiesAndFailsClosed() throws {
        let parameters = makeParameters()
        let oldEnvelope = try Data(contentsOf: encrypted)
        XCTAssertFalse(parameters.change("1234", credentialUpdate: { _ in
            self.committed = nil
            return false
        }))
        let corrupt = Data("invalid transaction".utf8)
        try corrupt.write(to: pending)
        committed = ""
        let restarted = makeParameters()
        XCTAssertFalse(restarted.resolvePendingChange())
        XCTAssertNil(restarted.decrypt())
        XCTAssertTrue(restarted.hasPasscode())
        XCTAssertEqual(try Data(contentsOf: encrypted), oldEnvelope)
        XCTAssertEqual(try Data(contentsOf: pending), corrupt)
    }

    func testTamperedPendingEnvelopeCannotCommitUnderOriginalCredentialMarker() throws {
        let parameters = makeParameters()
        let oldEnvelope = try Data(contentsOf: encrypted)
        var marker: String?
        XCTAssertFalse(parameters.change("1234", credentialUpdate: { identifier in
            marker = identifier
            self.committed = nil
            return false
        }))
        var transaction = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: pending), format: nil) as? [String: Any])
        var envelope = try XCTUnwrap(transaction["envelope"] as? Data)
        envelope[45] ^= 1
        transaction["envelope"] = envelope
        try PropertyListSerialization.data(fromPropertyList: transaction, format: .binary, options: 0).write(to: pending)
        committed = marker
        let restarted = makeParameters(passcode: "1234")
        XCTAssertNil(restarted.decrypt())
        XCTAssertEqual(try Data(contentsOf: encrypted), oldEnvelope)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path))
    }

    func testConcurrentReadersRetainIdenticalDatabaseKey() throws {
        let original = try bytes(makeParameters())
        let resultLock = NSLock()
        var results: [Data?] = []
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            let decrypted = self.makeParameters().decrypt()
            let data = decrypted.map { $0.key + $0.salt }
            resultLock.lock()
            results.append(data)
            resultLock.unlock()
        }
        XCTAssertEqual(results.count, 8)
        XCTAssertTrue(results.allSatisfy { $0 == original })
    }

    func testConcurrentPasscodeChangesCannotCommitTwoDivergentCredentials() throws {
        let first = makeParameters()
        let second = makeParameters()
        let original = try bytes(first)
        let resultLock = NSLock()
        var successfulPasscodes: [String] = []
        DispatchQueue.concurrentPerform(iterations: 2) { index in
            let password = index == 0 ? "first" : "second"
            let parameters = index == 0 ? first : second
            let success = parameters.change(password, credentialUpdate: { marker in
                self.committed = marker
                return true
            })
            if success {
                resultLock.lock()
                successfulPasscodes.append(password)
                resultLock.unlock()
            }
        }
        XCTAssertEqual(successfulPasscodes.count, 1)
        XCTAssertEqual(try bytes(makeParameters(passcode: try XCTUnwrap(successfulPasscodes.first))), original)
    }

    func testAFileHeldForAMomentIsStillReplacedOrRemoved() throws {
        try payload.write(to: legacy)
        let parameters = makeParameters()
        try holding(legacy) { XCTAssertEqual(try bytes(parameters), payload) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        try holding(encrypted) { XCTAssertTrue(parameters.change("1234")) }
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), payload)
        XCTAssertNil(makeParameters().decrypt())
    }

    private func holding(_ file: URL, _ work: () throws -> Void) throws {
        #if os(Windows)
        var descriptor: Int32 = -1
        XCTAssertEqual(_wsopen_s(&descriptor, Array(file.path.utf16) + [0], _O_RDONLY, _SH_DENYNO, 0), 0)
        #else
        let descriptor = open(file.path, O_RDONLY)
        #endif
        let holder = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        let released = expectation(description: "released")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
            try? holder.close()
            released.fulfill()
        }
        try work()
        wait(for: [released], timeout: 5)
    }

    #if os(Windows)
    func testAProfileOnAMissingDriveIsUnavailable() throws {
        let drives = GetLogicalDrives()
        let free = try XCTUnwrap((UInt8(0) ..< 26).last { drives & (1 << $0) == 0 })
        let parameters = AppEncryptionParameters(path: "\(UnicodeScalar(UInt8(ascii: "A") + free)):\\profile")
        XCTAssertNil(parameters.decrypt())
        XCTAssertEqual(parameters.status(), .databaseUnavailable)
        XCTAssertEqual(parameters.passcodeState(), .notSet)
    }
    #endif

    func testLockSymlinkFailsClosedWithoutWritingThroughIt() throws {
        let target = root.appendingPathComponent("unrelated")
        let original = Data("do not modify".utf8)
        try original.write(to: target)
        try makeLink(at: root.appendingPathComponent(".tempkeyEncrypted.lock"), to: target)
        XCTAssertNil(makeParameters().decrypt())
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: encrypted.path))
    }

    func testPasscodeStateReadsTheEnvelopeHeaderWithoutKeys() throws {
        XCTAssertEqual(makeParameters().passcodeState(), .notSet)
        let parameters = makeParameters()
        let original = try bytes(parameters)
        XCTAssertTrue(parameters.change("1234"))
        let probe = AppEncryptionParameters(path: root.path)
        let derivations = AppEncryptionParameters.keyDerivationCount()
        XCTAssertEqual(probe.passcodeState(), .set)
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount(), derivations)
        XCTAssertTrue(makeParameters(passcode: "1234").remove())
        XCTAssertEqual(makeParameters().passcodeState(), .notSet)
        XCTAssertEqual(try bytes(makeParameters()), original)
    }

    func testPasscodeStateIsNotInferredFromALockFailure() throws {
        _ = try bytes(makeParameters())
        let lock = root.appendingPathComponent(".tempkeyEncrypted.lock")
        try? FileManager.default.removeItem(at: lock)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
        let parameters = lockedOut(.databaseUnavailable)
        XCTAssertEqual(parameters.passcodeState(), .notSet)
        try FileManager.default.removeItem(at: lock)
        XCTAssertTrue(makeParameters().change("1234"))
        try FileManager.default.removeItem(at: lock)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
        XCTAssertEqual(makeParameters().passcodeState(), .set)
    }

    func testPasscodeStateOfLegacyFilesFollowsTheLegacyRules() throws {
        try payload.write(to: legacy)
        XCTAssertEqual(AppEncryptionParameters(path: root.path).passcodeState(), .notSet)
        let wrapperRoot = root.appendingPathComponent("legacy-wrapper", isDirectory: true)
        try FileManager.default.createDirectory(at: wrapperRoot, withIntermediateDirectories: false)
        try encryptedLegacy(passcode: AppEncryptionParameters.defaultKey()).write(to: wrapperRoot.appendingPathComponent(".tempkeyEncrypted"))
        XCTAssertEqual(AppEncryptionParameters(path: wrapperRoot.path).passcodeState(), .notSet)
        try encryptedLegacy(passcode: "1234").write(to: wrapperRoot.appendingPathComponent(".tempkeyEncrypted"))
        XCTAssertEqual(AppEncryptionParameters(path: wrapperRoot.path).passcodeState(), .set)
    }

    func testPasscodeStateIsUnknownWhenOnlyTheGuardRemains() throws {
        _ = try bytes(makeParameters())
        XCTAssertTrue(try legacyEncrypted.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
        try FileManager.default.removeItem(at: encrypted)
        XCTAssertEqual(AppEncryptionParameters(path: root.path).passcodeState(), .unknown)
    }

    func testPasscodeStateCountsAPendingProtectedEnvelope() throws {
        let parameters = makeParameters()
        _ = try bytes(parameters)
        committed = nil
        XCTAssertFalse(parameters.change("1234", credentialUpdate: { _ in true }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path))
        XCTAssertEqual(AppEncryptionParameters(path: root.path).passcodeState(), .set)
    }

    func testFreshStoreInstallsDirectoryAtLegacyPath() throws {
        let original = try bytes(makeParameters())
        XCTAssertTrue(try legacyEncrypted.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: legacyEncrypted.path), [])
        XCTAssertEqual(try bytes(makeParameters()), original)
    }

    func testCrashBeforeGuardSwapRetainsKeyAndCompletesMigration() throws {
        try encryptedLegacy(passcode: "1234").write(to: legacyEncrypted)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), payload)
        let v2 = try Data(contentsOf: encrypted)
        try FileManager.default.removeItem(at: legacyEncrypted)
        try encryptedLegacy(passcode: "1234").write(to: legacyEncrypted)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".tempkeyEncrypted.guard-interrupted"), withIntermediateDirectories: false)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), payload)
        XCTAssertEqual(try Data(contentsOf: encrypted), v2)
        XCTAssertTrue(try legacyEncrypted.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".tempkeyEncrypted.guard-interrupted").path))
    }

    func testCrashAfterGuardSwapRemovesOnlyMatchingLegacyWrapper() throws {
        try encryptedLegacy(passcode: "1234").write(to: legacyEncrypted)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), payload)
        let matching = root.appendingPathComponent(".tempkeyEncrypted.guard-matching")
        let conflicting = root.appendingPathComponent(".tempkeyEncrypted.guard-conflicting")
        try encryptedLegacy(passcode: "1234").write(to: matching)
        let unknown = Data("unknown original data".utf8)
        try unknown.write(to: conflicting)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), payload)
        XCTAssertFalse(FileManager.default.fileExists(atPath: matching.path))
        XCTAssertEqual(try Data(contentsOf: conflicting), unknown)
    }

    func testMissingV2WithGuardNeverRegeneratesOrUsesConflictingPlaintext() throws {
        _ = try bytes(makeParameters())
        try FileManager.default.removeItem(at: encrypted)
        try payload.write(to: legacy)
        _ = lockedOut()
        XCTAssertFalse(FileManager.default.fileExists(atPath: encrypted.path))
        XCTAssertEqual(try Data(contentsOf: legacy), payload)
    }

    func testCorruptV2CannotFallBackToOldReadableWrapper() throws {
        try encryptedLegacy(passcode: AppEncryptionParameters.defaultKey()).write(to: legacyEncrypted)
        let corrupt = Data("damaged authoritative envelope".utf8)
        try corrupt.write(to: encrypted)
        XCTAssertNil(makeParameters().decrypt())
        XCTAssertTrue(makeParameters().hasPasscode())
        XCTAssertEqual(try Data(contentsOf: encrypted), corrupt)
        XCTAssertEqual(try Data(contentsOf: legacyEncrypted), try encryptedLegacy(passcode: AppEncryptionParameters.defaultKey()))
    }

    func testPreviousV2LocationAndPendingTransactionRemainRecoverable() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        var marker: String?
        XCTAssertFalse(parameters.change("1234", credentialUpdate: { identifier in
            marker = identifier
            self.committed = nil
            return true
        }))
        try FileManager.default.removeItem(at: legacyEncrypted)
        try FileManager.default.moveItem(at: encrypted, to: legacyEncrypted)
        committed = marker
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
        XCTAssertEqual(try Data(contentsOf: encrypted).count, envelopeLength)
        XCTAssertTrue(try legacyEncrypted.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
    }

    func testUnreadableV2NeverReportsUnprotectedFromLeftoverPlaintext() throws {
        try payload.write(to: legacy)
        try makeLink(at: encrypted, to: legacy)
        XCTAssertNil(makeParameters().decrypt())
        XCTAssertTrue(makeParameters().hasPasscode())
        XCTAssertEqual(try Data(contentsOf: legacy), payload)
    }

    fileprivate func sha256(_ data: Data) -> String {
        #if canImport(CommonCrypto)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &digest) }
        #else
        let digest = SHA256Digest.hash([UInt8](data))
        #endif
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    fileprivate func protect(_ passcode: String, from current: String? = nil) throws {
        XCTAssertTrue(makeParameters(passcode: current).change(passcode, credentialUpdate: { marker in
            self.committed = marker
            return true
        }))
    }

    func testUnprotectedProfileDerivesTheDefaultKeyOnlyOncePerProcess() throws {
        let original = try bytes(makeParameters())
        let before = AppEncryptionParameters.keyDerivationCount()
        for _ in 0 ..< 5 {
            let parameters = makeParameters()
            XCTAssertFalse(parameters.hasPasscode())
            XCTAssertEqual(try bytes(parameters), original)
        }
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 0)
    }

    func testEnvelopeFromAnEarlierProcessDerivesTheDefaultKeyOnce() throws {
        let original = try bytes(makeParameters())
        var others: [URL] = []
        defer { others.forEach { try? FileManager.default.removeItem(at: $0) } }
        for _ in 0 ..< 9 {
            let other = FileManager.default.temporaryDirectory.appendingPathComponent("database-security-evict-" + UUID().uuidString)
            others.append(other)
            XCTAssertNotNil(AppEncryptionParameters(path: other.path).decrypt())
        }
        let before = AppEncryptionParameters.keyDerivationCount()
        let first = makeParameters()
        XCTAssertFalse(first.hasPasscode())
        XCTAssertEqual(try bytes(first), original)
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 1)
        for _ in 0 ..< 4 {
            let parameters = makeParameters()
            XCTAssertFalse(parameters.hasPasscode())
            XCTAssertEqual(try bytes(parameters), original)
        }
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 1)
    }

    func testProtectedProfileNeverDerivesTheDefaultKey() throws {
        let original = try bytes(makeParameters())
        try protect("1234")
        let before = AppEncryptionParameters.keyDerivationCount()
        for _ in 0 ..< 5 {
            let parameters = makeParameters()
            XCTAssertTrue(parameters.hasPasscode())
            XCTAssertNil(parameters.decrypt())
        }
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 0)
        let unlocked = makeParameters(passcode: "1234")
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 1)
        XCTAssertEqual(try bytes(unlocked), original)
        XCTAssertTrue(unlocked.hasPasscode())
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 1)
    }

    func testDefaultKeyCacheCannotAuthorizeATamperedEnvelope() throws {
        _ = try bytes(makeParameters())
        var tampered = try Data(contentsOf: encrypted)
        tampered[50] ^= 1
        try tampered.write(to: encrypted)
        _ = lockedOut()
    }

    func testAdoptedCredentialsUnlockWithoutAnotherDerivation() throws {
        let original = try bytes(makeParameters())
        try protect("1234")
        let retained = makeParameters()
        XCTAssertNil(retained.decrypt())
        let verified = makeParameters(passcode: "1234")
        XCTAssertEqual(try bytes(verified), original)
        let before = AppEncryptionParameters.keyDerivationCount()
        XCTAssertTrue(retained.adoptCredentials(from: verified))
        XCTAssertEqual(try bytes(retained), original)
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 0)
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("database-security-other-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: other) }
        let foreign = AppEncryptionParameters(path: other.path)
        XCTAssertFalse(foreign.adoptCredentials(from: verified))
        XCTAssertNotEqual(try bytes(foreign), original)
    }

    func testUndecidedTransactionOpensWithEitherVerifiedPasscodeWithoutResolvingIt() throws {
        let original = try bytes(makeParameters())
        try protect("1111")
        let oldEnvelope = try Data(contentsOf: encrypted)
        var marker: String?
        XCTAssertFalse(makeParameters(passcode: "1111").change("2222", credentialUpdate: { identifier in
            marker = identifier
            self.committed = nil
            return true
        }))
        let journal = try Data(contentsOf: pending)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1111")), original)
        XCTAssertEqual(try bytes(makeParameters(passcode: "2222")), original)
        XCTAssertNil(makeParameters(passcode: "3333").decrypt())
        XCTAssertNil(makeParameters().decrypt())
        XCTAssertNil(makeParameters(passcode: AppEncryptionParameters.defaultKey()).decrypt())
        XCTAssertTrue(makeParameters(passcode: "2222").hasPasscode())
        XCTAssertFalse(makeParameters(passcode: "2222").change("4444"))
        XCTAssertFalse(makeParameters(passcode: "2222").change("4444", credentialUpdate: { _ in
            XCTFail("An undecided transaction must block another change")
            return true
        }))
        XCTAssertEqual(try Data(contentsOf: encrypted), oldEnvelope)
        XCTAssertEqual(try Data(contentsOf: pending), journal)
        committed = try XCTUnwrap(marker)
        XCTAssertEqual(try bytes(makeParameters(passcode: "2222")), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
        XCTAssertNil(makeParameters(passcode: "1111").decrypt())
    }

    func testUndecidedFirstPasscodeKeepsTheUnprotectedProfileReadable() throws {
        let original = try bytes(makeParameters())
        XCTAssertFalse(makeParameters().change("1234", credentialUpdate: { _ in
            self.committed = nil
            return false
        }))
        let launch = makeParameters()
        XCTAssertEqual(try bytes(launch), original)
        XCTAssertTrue(launch.hasPasscode())
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
        committed = ""
        XCTAssertFalse(makeParameters().hasPasscode())
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
        XCTAssertNil(makeParameters(passcode: "1234").decrypt())
    }

    func testUndecidedTransactionRejectsCandidatesWithDifferentDatabaseKeys() throws {
        let original = try bytes(makeParameters())
        try protect("1234")
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("database-security-foreign-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: other) }
        let foreign = AppEncryptionParameters(path: other.path)
        XCTAssertNotEqual(try bytes(foreign), original)
        XCTAssertTrue(foreign.change("1234"))
        let foreignEnvelope = try Data(contentsOf: other.appendingPathComponent(".tempkeyEncrypted.v2"))
        let source = try Data(contentsOf: encrypted)
        let transaction: [String: Any] = ["id": UUID().uuidString + ":" + sha256(foreignEnvelope), "envelope": foreignEnvelope, "source": sha256(source)]
        try PropertyListSerialization.data(fromPropertyList: transaction, format: .binary, options: 0).write(to: pending)
        committed = nil
        XCTAssertNil(makeParameters(passcode: "1234").decrypt())
        XCTAssertTrue(makeParameters(passcode: "1234").hasPasscode())
        XCTAssertEqual(try Data(contentsOf: encrypted), source)
        committed = ""
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
    }
}

private func hmac(_ key: Data, _ data: Data) -> Data {
    #if canImport(CommonCrypto)
    var result = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
    key.withUnsafeBytes { keyBytes in
        data.withUnsafeBytes { dataBytes in
            CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), keyBytes.baseAddress, key.count, dataBytes.baseAddress, data.count, &result)
        }
    }
    return Data(result)
    #else
    return Data(SHA256MAC(key: [UInt8](key)).authenticate([UInt8](data)))
    #endif
}

private func pbkdf2(_ password: String, salt: Data, rounds: UInt32) -> Data {
    #if canImport(CommonCrypto)
    var result = [UInt8](repeating: 0, count: 32)
    let passwordData = Data(password.utf8)
    passwordData.withUnsafeBytes { passwordBytes in
        salt.withUnsafeBytes { saltBytes in
            _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), passwordBytes.baseAddress?.assumingMemoryBound(to: Int8.self), passwordData.count, saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &result, result.count)
        }
    }
    return Data(result)
    #else
    return Data(SHA256MAC.derivedKey(password: [UInt8](password.utf8), salt: [UInt8](salt), iterations: Int(rounds)))
    #endif
}

private func openDeviceBound(_ envelope: Data, kek: Data) -> Data? {
    let body = envelope.prefix(envelope.count - 32)
    guard hmac(hmac(kek, Data("telegram.database.authentication.v2".utf8)), Data(body)) == Data(envelope.suffix(32)) else { return nil }
    let ciphertext = envelope.subdata(in: 49 ..< envelope.count - 32)
    let key = hmac(kek, Data("telegram.database.encryption.v2".utf8))
    let iv = envelope.subdata(in: 33 ..< 49)
    #if canImport(CommonCrypto)
    var result = [UInt8](repeating: 0, count: ciphertext.count + kCCBlockSizeAES128)
    var length = 0
    let status = ciphertext.withUnsafeBytes { ciphertextBytes in
        key.withUnsafeBytes { keyBytes in
            iv.withUnsafeBytes { ivBytes in
                CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), keyBytes.baseAddress, key.count, ivBytes.baseAddress, ciphertextBytes.baseAddress, ciphertext.count, &result, result.count, &length)
            }
        }
    }
    return status == kCCSuccess ? Data(result.prefix(length)) : nil
    #else
    let result = AES256BlockChain(key: [UInt8](key)).decrypt([UInt8](ciphertext), vector: [UInt8](iv))
    guard result.suffix(16) == ArraySlice(repeating: 16, count: 16) else { return nil }
    return Data(result.dropLast(16))
    #endif
}

final class DeviceBoundAppEncryptionParametersTests: AppEncryptionParametersTests {
    override var envelopeLength: Int { 145 }

    override func installDeviceKeys() {
        let keys = InMemoryDeviceKeys()
        deviceKeys = keys
        AppEncryptionParameters.setDeviceKeyProvider({ root, create in keys.provide(root, create) }, owner: true)
    }

    private var keys: InMemoryDeviceKeys { deviceKeys! }

    private func withoutDeviceKeys<T>(_ body: () throws -> T) rethrows -> T {
        AppEncryptionParameters.setDeviceKeyProvider(nil, owner: false)
        defer { installDeviceKeys(keys) }
        return try body()
    }

    private func installDeviceKeys(_ keys: InMemoryDeviceKeys, owner: Bool = true) {
        AppEncryptionParameters.setDeviceKeyProvider({ root, create in keys.provide(root, create) }, owner: owner)
    }

    private func envelope() throws -> Data { try Data(contentsOf: encrypted) }

    private func magic(_ data: Data) -> String { String(decoding: data.prefix(8), as: UTF8.self) }

    private func rounds(_ data: Data) -> UInt32 { data.subdata(in: 8 ..< 12).reduce(0) { $0 << 8 | UInt32($1) } }

    private func full(_ parameters: AppEncryptionParameters, file: StaticString = #filePath, line: UInt = #line) throws -> (current: Data, previous: Data?) {
        let decrypted = try XCTUnwrap(parameters.decrypt(), file: file, line: line)
        guard let previousKey = decrypted.previousKey else {
            XCTAssertNil(decrypted.previousSalt, file: file, line: line)
            return (decrypted.key + decrypted.salt, nil)
        }
        return (decrypted.key + decrypted.salt, previousKey + (try XCTUnwrap(decrypted.previousSalt, file: file, line: line)))
    }

    private func commit(_ parameters: AppEncryptionParameters, _ passcode: String, rotation: Bool = false) -> Bool {
        return parameters.change(passcode, requestingRotation: rotation, credentialUpdate: { marker in
            self.committed = marker
            return true
        })
    }

    override func testEnvelopeFromAnEarlierProcessDerivesTheDefaultKeyOnce() throws {
        let original = try bytes(makeParameters())
        let before = AppEncryptionParameters.keyDerivationCount()
        for _ in 0 ..< 5 {
            let parameters = makeParameters()
            XCTAssertFalse(parameters.hasPasscode())
            XCTAssertEqual(try bytes(parameters), original)
        }
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 0)
    }

    func testUnprotectedEnvelopeFormatBindsTheDeviceKeyWithoutKeyDerivation() throws {
        let before = AppEncryptionParameters.keyDerivationCount()
        let original = try bytes(makeParameters())
        let sealed = try envelope()
        XCTAssertEqual(sealed.count, 145)
        XCTAssertEqual(magic(sealed), "TGKEY003")
        XCTAssertEqual(rounds(sealed), 0)
        XCTAssertEqual(sealed[12], 0)
        let deviceKey = try XCTUnwrap(keys.key)
        XCTAssertEqual(openDeviceBound(sealed, kek: hmac(deviceKey, Data("telegram.database.kek.v3".utf8))), original)
        XCTAssertNil(openDeviceBound(sealed, kek: hmac(Data(repeating: 1, count: 32), Data("telegram.database.kek.v3".utf8))))
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 0)
        XCTAssertFalse(makeParameters().rotationRequested())
    }

    func testProtectedEnvelopeFormatBindsPasscodeAndDeviceKey() throws {
        let original = try bytes(makeParameters())
        try protect("1234")
        let sealed = try envelope()
        XCTAssertEqual(sealed.count, 145)
        XCTAssertEqual(magic(sealed), "TGKEY003")
        XCTAssertEqual(rounds(sealed), 600000)
        XCTAssertEqual(sealed[12], 1)
        let deviceKey = try XCTUnwrap(keys.key)
        XCTAssertEqual(sealed.subdata(in: 13 ..< 17), hmac(deviceKey, Data("telegram.database.device-key-check.v3".utf8)).prefix(4))
        let passcodeKey = pbkdf2("1234", salt: sealed.subdata(in: 17 ..< 33), rounds: 600000)
        XCTAssertEqual(openDeviceBound(sealed, kek: hmac(deviceKey, Data("telegram.database.kek.v3".utf8) + passcodeKey)), original)
        XCTAssertNil(openDeviceBound(sealed, kek: hmac(Data(repeating: 1, count: 32), Data("telegram.database.kek.v3".utf8) + passcodeKey)))
        XCTAssertEqual(makeParameters().status(), .wrongPasscode)
        XCTAssertEqual(makeParameters(passcode: "4321").status(), .wrongPasscode)
        XCTAssertEqual(makeParameters(passcode: "1234").status(), .ok)
    }

    func testMissingDeviceKeyBlocksAccessAndIsNeverRecreated() throws {
        _ = try bytes(makeParameters())
        try protect("1234")
        let sealed = try envelope()
        let created = keys.creations
        keys.key = nil
        for code in [nil, "1234"] as [String?] {
            let parameters = makeParameters(passcode: code)
            XCTAssertNil(parameters.decrypt())
            XCTAssertEqual(parameters.status(), .deviceKeyMissing)
            XCTAssertTrue(parameters.hasPasscode())
            XCTAssertFalse(parameters.change("5678"))
            XCTAssertFalse(commit(parameters, "5678"))
        }
        XCTAssertNil(keys.key)
        XCTAssertEqual(keys.creations, created)
        XCTAssertEqual(try envelope(), sealed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
    }

    func testUnavailableDeviceKeyDoesNotReportAPasscodeThatWasNeverSet() throws {
        _ = try bytes(makeParameters())
        keys.force(.unavailable)
        let parameters = lockedOut(.deviceKeyUnavailable)
        XCTAssertEqual(parameters.passcodeState(), .notSet)
        keys.force(nil)
        XCTAssertTrue(makeParameters().change("1234"))
        keys.force(.unavailable)
        XCTAssertEqual(makeParameters().passcodeState(), .set)
        keys.key = nil
        keys.force(nil)
        XCTAssertEqual(makeParameters().passcodeState(), .set)
    }

    func testMissingDeviceKeyForUnprotectedEnvelopeIsReportedWithoutReplacement() throws {
        _ = try bytes(makeParameters())
        let sealed = try envelope()
        keys.key = nil
        _ = lockedOut(.deviceKeyMissing)
        XCTAssertNil(keys.key)
        XCTAssertEqual(try envelope(), sealed)
    }

    func testUnavailableDeviceKeyFailsClosedAndRecoversOnRetry() throws {
        let original = try bytes(makeParameters())
        let sealed = try envelope()
        keys.force(.unavailable)
        let parameters = lockedOut(.deviceKeyUnavailable)
        XCTAssertEqual(try envelope(), sealed)
        keys.force(nil)
        XCTAssertEqual(try bytes(parameters), original)
        keys.force(.unavailable)
        let retried = makeParameters()
        keys.force(nil)
        retried.applyPasscode(AppEncryptionParameters.defaultKey())
        XCTAssertEqual(try bytes(retried), original)
        XCTAssertFalse(retried.hasPasscode())
        XCTAssertEqual(try envelope(), sealed)
    }

    func testUnavailableDeviceKeyIsNotReportedAsWrongPasscode() throws {
        let original = try bytes(makeParameters())
        try protect("1234")
        let sealed = try envelope()
        keys.force(.unavailable)
        let before = AppEncryptionParameters.keyDerivationCount()
        let parameters = makeParameters(passcode: "1234")
        XCTAssertNil(parameters.decrypt())
        XCTAssertEqual(parameters.status(), .deviceKeyUnavailable)
        XCTAssertTrue(parameters.hasPasscode())
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 0)
        keys.force(nil)
        XCTAssertEqual(parameters.status(), .wrongPasscode)
        parameters.applyPasscode("1234")
        XCTAssertEqual(try bytes(parameters), original)
        XCTAssertEqual(try envelope(), sealed)
    }

    func testUnavailableDeviceKeyNeverDowngradesAnOpenedEnvelope() throws {
        let verified = makeParameters()
        let original = try bytes(verified)
        let sealed = try envelope()
        keys.force(.unavailable)
        let parameters = makeParameters()
        XCTAssertNil(parameters.decrypt())
        XCTAssertTrue(parameters.adoptCredentials(from: verified))
        XCTAssertEqual(try bytes(parameters), original)
        XCTAssertFalse(parameters.change("1234"))
        XCTAssertFalse(commit(parameters, "1234"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
        XCTAssertEqual(try envelope(), sealed)
        keys.force(nil)
        XCTAssertTrue(commit(parameters, "1234"))
        XCTAssertEqual(magic(try envelope()), "TGKEY003")
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
    }

    func testHeldDeviceKeyLetsAnUnlockedInstanceChangeThePasscodeDuringAnOutage() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        keys.force(.unavailable)
        XCTAssertTrue(commit(parameters, "1234"))
        XCTAssertEqual(magic(try envelope()), "TGKEY003")
        keys.force(nil)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
    }

    func testHeldCredentialsKeepWorkingWhileTheDeviceKeyIsUnavailable() throws {
        let original = try bytes(makeParameters())
        try protect("1234")
        let unlocked = makeParameters(passcode: "1234")
        XCTAssertEqual(try bytes(unlocked), original)
        keys.force(.unavailable)
        let before = AppEncryptionParameters.keyDerivationCount()
        XCTAssertEqual(try bytes(unlocked), original)
        XCTAssertEqual(unlocked.status(), .ok)
        XCTAssertTrue(unlocked.hasPasscode())
        keys.force(nil)
        XCTAssertEqual(try bytes(unlocked), original)
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 0)
    }

    func testTransientOutageGivesConsistentAnswersForAProfileWithoutPasscode() throws {
        let original = try bytes(makeParameters())
        keys.failNext([.unavailable, .unavailable])
        let parameters = makeParameters()
        XCTAssertTrue(parameters.hasPasscode())
        XCTAssertEqual(parameters.status(), .ok)
        XCTAssertFalse(parameters.hasPasscode())
        XCTAssertEqual(try bytes(parameters), original)
        parameters.applyPasscode("1111")
        XCTAssertNil(parameters.decrypt())
        XCTAssertEqual(parameters.status(), .ok)
        parameters.applyPasscode(AppEncryptionParameters.defaultKey())
        XCTAssertFalse(parameters.hasPasscode())
        XCTAssertEqual(try bytes(parameters), original)
    }

    func testDeviceKeyIsReadOncePerOperationAndHeldByTheInstance() throws {
        _ = try bytes(makeParameters())
        keys.resetRequests()
        let launch = makeParameters()
        XCTAssertFalse(launch.hasPasscode())
        XCTAssertNotNil(launch.decrypt())
        XCTAssertEqual(launch.status(), .ok)
        XCTAssertEqual(keys.calls, 1)
        try protect("1234")
        keys.resetRequests()
        let locked = makeParameters()
        XCTAssertTrue(locked.hasPasscode())
        XCTAssertEqual(locked.status(), .wrongPasscode)
        XCTAssertEqual(keys.calls, 1)
        locked.applyPasscode("1234")
        XCTAssertNotNil(locked.decrypt())
        XCTAssertEqual(locked.status(), .ok)
        XCTAssertEqual(keys.calls, 2)
        keys.resetRequests()
        keys.force(.unavailable)
        let outage = makeParameters(passcode: "1234")
        XCTAssertNil(outage.decrypt())
        XCTAssertEqual(outage.status(), .deviceKeyUnavailable)
        XCTAssertEqual(keys.calls, 2)
        keys.force(nil)
        XCTAssertFalse(makeParameters(passcode: "1234").change("5678", credentialUpdate: { _ in
            self.committed = nil
            return true
        }))
        keys.force(.unavailable)
        let pending = makeParameters()
        keys.resetRequests()
        pending.applyPasscode("5678")
        XCTAssertEqual(keys.calls, 1)
        XCTAssertNil(pending.decrypt())
        XCTAssertEqual(pending.status(), .deviceKeyUnavailable)
        XCTAssertEqual(keys.calls, 2)
    }

    func testDifferentDeviceKeyOnProtectedEnvelopeIsAMismatchWithoutKeyDerivation() throws {
        _ = try bytes(makeParameters())
        try protect("1234")
        let sealed = try envelope()
        keys.key = Data(repeating: 9, count: 32)
        let before = AppEncryptionParameters.keyDerivationCount()
        let parameters = makeParameters(passcode: "1234")
        XCTAssertNil(parameters.decrypt())
        XCTAssertEqual(parameters.status(), .deviceKeyMismatch)
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 0)
        XCTAssertTrue(parameters.hasPasscode())
        XCTAssertFalse(parameters.change("5678"))
        XCTAssertEqual(try envelope(), sealed)
    }

    func testDamagedDeviceKeyItemHasItsOwnStatusAndIsNeverReplaced() throws {
        let original = try bytes(makeParameters())
        let sealed = try envelope()
        let deviceKey = keys.key
        keys.key = Data(repeating: 1, count: 16)
        _ = lockedOut(.deviceKeyDamaged)
        XCTAssertEqual(keys.key, Data(repeating: 1, count: 16))
        keys.force(.damaged)
        XCTAssertEqual(makeParameters().status(), .deviceKeyDamaged)
        keys.force(nil)
        keys.key = deviceKey
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertEqual(try envelope(), sealed)
    }

    func testExplicitRetryClearsCreationBackoff() throws {
        let original = try withoutDeviceKeys { try bytes(makeParameters()) }
        keys.force(.unavailable)
        let parameters = makeParameters()
        XCTAssertEqual(try bytes(parameters), original)
        keys.force(nil)
        parameters.retryAccess()
        XCTAssertEqual(try bytes(parameters), original)
        XCTAssertEqual(magic(try envelope()), "TGKEY003")
    }

    func testExplicitRetryReinitializesAfterTheFirstDiskFailure() throws {
        try FileManager.default.removeItem(at: root)
        try Data().write(to: root)
        let parameters = makeParameters()
        XCTAssertEqual(parameters.status(), .databaseUnavailable)
        XCTAssertEqual(parameters.passcodeState(), .unknown)
        try FileManager.default.removeItem(at: root)
        parameters.retryAccess()
        XCTAssertEqual(parameters.status(), .ok)
        XCTAssertNotNil(parameters.decrypt())
    }

    func testExplicitRetryInvalidatesAHeldDeviceKey() throws {
        let parameters = makeParameters()
        let original = try bytes(parameters)
        keys.force(.unavailable)
        XCTAssertEqual(try bytes(parameters), original)
        parameters.retryAccess()
        XCTAssertEqual(parameters.status(), .deviceKeyUnavailable)
        keys.force(nil)
        parameters.retryAccess()
        XCTAssertEqual(try bytes(parameters), original)
    }

    func testExplicitRetryNeverCreatesAReplacementForADeviceBoundEnvelope() throws {
        _ = try bytes(makeParameters())
        let original = try envelope()
        for status in [DatabaseDeviceKeyStatus.missing, .unavailable, .damaged] {
            keys.force(status)
            keys.resetRequests()
            let parameters = makeParameters()
            parameters.retryAccess()
            XCTAssertNil(parameters.decrypt())
            XCTAssertNotEqual(parameters.status(), .ok)
            XCTAssertEqual(keys.creations, 0)
            XCTAssertEqual(try envelope(), original)
        }
    }

    func testExplicitRetryLeavesOtherProfilesCreationBackoffIntact() throws {
        let secondRoot = root.appendingPathComponent("second-profile")
        let original = try withoutDeviceKeys { try bytes(makeParameters()) }
        let second = try withoutDeviceKeys { try bytes(AppEncryptionParameters(path: secondRoot.path)) }
        keys.force(.unavailable)
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertEqual(try bytes(AppEncryptionParameters(path: secondRoot.path)), second)
        keys.force(nil)
        keys.resetRequests()
        let parameters = makeParameters()
        parameters.retryAccess()
        XCTAssertEqual(try bytes(parameters), original)
        XCTAssertEqual(keys.creations, 1)
        XCTAssertEqual(try bytes(AppEncryptionParameters(path: secondRoot.path)), second)
        XCTAssertEqual(keys.creations, 1)
        XCTAssertEqual(magic(try Data(contentsOf: secondRoot.appendingPathComponent(".tempkeyEncrypted.v2"))), "TGKEY002")
    }

    func testFailedDeviceKeyCreationBacksOffInsteadOfRetryingOnEveryOpen() throws {
        let original = try withoutDeviceKeys { try bytes(makeParameters()) }
        let old = try envelope()
        keys.force(.unavailable)
        keys.resetRequests()
        for _ in 0 ..< 5 {
            XCTAssertEqual(try bytes(makeParameters()), original)
        }
        XCTAssertEqual(keys.creations, 1)
        XCTAssertEqual(try envelope(), old)
        keys.force(nil)
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertEqual(try envelope(), old)
        installDeviceKeys(keys)
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertEqual(magic(try envelope()), "TGKEY003")
    }

    func testPasscodeEnvelopeCopiedBackOverDeviceBoundIsMigratedAgainWithTheSameKeys() throws {
        let original = try withoutDeviceKeys { try bytes(makeParameters()) }
        let old = try envelope()
        XCTAssertEqual(try bytes(makeParameters()), original)
        let deviceKey = keys.key
        try old.write(to: encrypted)
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertEqual(keys.key, deviceKey)
        XCTAssertEqual(magic(try envelope()), "TGKEY003")
    }

    func testDifferentDeviceKeyCannotOpenOrReplaceTheEnvelope() throws {
        _ = try bytes(makeParameters())
        let sealed = try envelope()
        keys.key = Data(repeating: 7, count: 32)
        let parameters = lockedOut(.deviceKeyMismatch)
        XCTAssertFalse(parameters.change("1234"))
        XCTAssertEqual(try envelope(), sealed)
    }

    func testEnvelopeWithoutProviderIsUnavailableAndPreserved() throws {
        let original = try bytes(makeParameters())
        let sealed = try envelope()
        try withoutDeviceKeys {
            let parameters = lockedOut(.deviceKeyUnavailable)
            XCTAssertFalse(parameters.change("1234"))
            XCTAssertEqual(try envelope(), sealed)
        }
        XCTAssertEqual(try bytes(makeParameters()), original)
    }

    func testUnprotectedPasscodeEnvelopeMigratesPreservingKeyAndRequestingRotation() throws {
        let original = try withoutDeviceKeys { try bytes(makeParameters()) }
        XCTAssertEqual(magic(try envelope()), "TGKEY002")
        XCTAssertNil(keys.key)
        let parameters = makeParameters()
        XCTAssertFalse(parameters.hasPasscode())
        XCTAssertEqual(try bytes(parameters), original)
        let migrated = try envelope()
        XCTAssertEqual(magic(migrated), "TGKEY003")
        XCTAssertEqual(migrated[12], 2)
        XCTAssertEqual(rounds(migrated), 0)
        XCTAssertNotNil(keys.key)
        XCTAssertTrue(parameters.rotationRequested())
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertFalse(makeParameters().hasPasscode())
        XCTAssertEqual(try envelope(), migrated)
        XCTAssertTrue(try legacyEncrypted.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
    }

    func testProtectedPasscodeEnvelopeMigratesWithoutAnotherKeyDerivation() throws {
        let original = try withoutDeviceKeys { () throws -> Data in
            let value = try bytes(makeParameters())
            XCTAssertTrue(makeParameters().change("1234"))
            return value
        }
        let old = try envelope()
        XCTAssertEqual(magic(old), "TGKEY002")
        XCTAssertNil(makeParameters().decrypt())
        XCTAssertEqual(try envelope(), old)
        let before = AppEncryptionParameters.keyDerivationCount()
        let parameters = makeParameters(passcode: "1234")
        XCTAssertEqual(try bytes(parameters), original)
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 1)
        let migrated = try envelope()
        XCTAssertEqual(magic(migrated), "TGKEY003")
        XCTAssertEqual(migrated[12], 3)
        XCTAssertEqual(rounds(migrated), 600000)
        XCTAssertEqual(migrated.subdata(in: 17 ..< 33), old.subdata(in: 13 ..< 29))
        XCTAssertTrue(parameters.rotationRequested())
        XCTAssertTrue(parameters.hasPasscode())
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
        XCTAssertNil(makeParameters().decrypt())
        XCTAssertNil(makeParameters(passcode: "4321").decrypt())
        XCTAssertEqual(try envelope(), migrated)
    }

    func testLegacyFormatsMigrateDirectlyToDeviceBoundEnvelope() throws {
        try encryptedLegacy(passcode: "1234").write(to: legacyEncrypted)
        let parameters = makeParameters(passcode: "1234")
        XCTAssertEqual(try bytes(parameters), payload)
        XCTAssertEqual(magic(try envelope()), "TGKEY003")
        XCTAssertEqual(try envelope()[12], 3)
        XCTAssertTrue(parameters.rotationRequested())
        XCTAssertTrue(try legacyEncrypted.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), payload)

        try FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try payload.write(to: legacy)
        let plaintext = makeParameters()
        XCTAssertEqual(try bytes(plaintext), payload)
        XCTAssertEqual(magic(try envelope()), "TGKEY003")
        XCTAssertEqual(try envelope()[12], 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertEqual(try bytes(makeParameters()), payload)
    }

    func testUnavailableDeviceKeyKeepsPasscodeEnvelopeUntilItCanMigrate() throws {
        let original = try withoutDeviceKeys { try bytes(makeParameters()) }
        let old = try envelope()
        keys.force(.unavailable)
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertEqual(try envelope(), old)
        keys.force(nil)
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertEqual(try envelope(), old)
        installDeviceKeys(keys)
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertEqual(magic(try envelope()), "TGKEY003")
    }

    func testFreshStoreFallsBackToPasscodeEnvelopeWhileDeviceKeyIsUnavailable() throws {
        keys.force(.unavailable)
        let original = try bytes(makeParameters())
        XCTAssertEqual(magic(try envelope()), "TGKEY002")
        keys.force(nil)
        installDeviceKeys(keys)
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertEqual(magic(try envelope()), "TGKEY003")
        XCTAssertTrue(makeParameters().rotationRequested())
    }

    func testCommittedJournalFromPasscodeEnvelopeIsPromotedThenMigrated() throws {
        var marker: String?
        let original = try withoutDeviceKeys { () throws -> Data in
            let parameters = makeParameters()
            let value = try bytes(parameters)
            XCTAssertFalse(parameters.change("1234", credentialUpdate: { identifier in
                marker = identifier
                self.committed = nil
                return true
            }))
            return value
        }
        let old = try envelope()
        let journal = try Data(contentsOf: pending)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertEqual(try envelope(), old)
        XCTAssertEqual(try Data(contentsOf: pending), journal)
        XCTAssertEqual(makeParameters(passcode: "4321").status(), .recoveryPending)
        committed = try XCTUnwrap(marker)
        let parameters = makeParameters(passcode: "1234")
        XCTAssertEqual(try bytes(parameters), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
        let migrated = try envelope()
        XCTAssertEqual(magic(migrated), "TGKEY003")
        XCTAssertEqual(migrated[12], 3)
        XCTAssertTrue(parameters.rotationRequested())
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
        XCTAssertNil(makeParameters().decrypt())
    }

    func testAbortedJournalFromPasscodeEnvelopeKeepsTheOldPasscodeAndMigrates() throws {
        let original = try withoutDeviceKeys { () throws -> Data in
            let parameters = makeParameters()
            let value = try bytes(parameters)
            XCTAssertFalse(parameters.change("1234", credentialUpdate: { _ in
                self.committed = nil
                return true
            }))
            return value
        }
        committed = ""
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
        XCTAssertEqual(magic(try envelope()), "TGKEY003")
        XCTAssertNil(makeParameters(passcode: "1234").decrypt())
    }

    func testDeviceBoundJournalKeepsTheTransactionProtocol() throws {
        let original = try bytes(makeParameters())
        var marker: String?
        XCTAssertFalse(makeParameters().change("1234", credentialUpdate: { identifier in
            marker = identifier
            self.committed = nil
            return true
        }))
        let transaction = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: pending), format: nil) as? [String: Any])
        XCTAssertEqual(magic(try XCTUnwrap(transaction["envelope"] as? Data)), "TGKEY003")
        let deviceKey = keys.key
        keys.key = nil
        XCTAssertEqual(makeParameters(passcode: "1234").status(), .deviceKeyMissing)
        XCTAssertEqual(keys.creations, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path))
        keys.key = deviceKey
        committed = try XCTUnwrap(marker)
        XCTAssertEqual(try bytes(makeParameters(passcode: "1234")), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
        XCTAssertNil(makeParameters().decrypt())
    }

    func testRotationKeepsThePreviousKeyUntilFinished() throws {
        let original = try bytes(makeParameters())
        try protect("1234")
        let parameters = makeParameters(passcode: "1234")
        XCTAssertEqual(try bytes(parameters), original)
        XCTAssertFalse(makeParameters().beginRotation())
        let before = AppEncryptionParameters.keyDerivationCount()
        XCTAssertTrue(parameters.beginRotation())
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - before, 0)
        let rotating = try envelope()
        XCTAssertEqual(rotating.count, 193)
        XCTAssertEqual(rotating[12], 1)
        let rotated = try full(parameters)
        XCTAssertNotEqual(rotated.current, original)
        XCTAssertEqual(rotated.previous, original)
        let restarted = try full(makeParameters(passcode: "1234"))
        XCTAssertEqual(restarted.current, rotated.current)
        XCTAssertEqual(restarted.previous, original)
        XCTAssertFalse(parameters.beginRotation())
        XCTAssertEqual(try envelope(), rotating)
        XCTAssertNil(makeParameters().decrypt())
        XCTAssertNil(makeParameters(passcode: "4321").decrypt())
        XCTAssertTrue(commit(makeParameters(passcode: "1234"), "5678"))
        let changed = try full(makeParameters(passcode: "5678"))
        XCTAssertEqual(changed.current, rotated.current)
        XCTAssertEqual(changed.previous, original)
        let finisher = makeParameters(passcode: "5678")
        let finishing = AppEncryptionParameters.keyDerivationCount()
        XCTAssertTrue(finisher.finishRotation())
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount() - finishing, 0)
        XCTAssertEqual(try envelope().count, 145)
        let finished = try full(makeParameters(passcode: "5678"))
        XCTAssertEqual(finished.current, rotated.current)
        XCTAssertNil(finished.previous)
        XCTAssertFalse(finisher.finishRotation())
        XCTAssertTrue(finisher.hasPasscode())
        XCTAssertFalse(finisher.rotationRequested())
        XCTAssertFalse(makeParameters(passcode: "5678").rotationRequested())
    }

    func testUnprotectedRotationAndRequestFlag() throws {
        let original = try bytes(makeParameters())
        XCTAssertFalse(makeParameters().rotationRequested())
        XCTAssertTrue(commit(makeParameters(), "1234", rotation: true))
        XCTAssertTrue(makeParameters(passcode: "1234").rotationRequested())
        XCTAssertTrue(commit(makeParameters(passcode: "1234"), "5678"))
        XCTAssertTrue(makeParameters(passcode: "5678").rotationRequested())
        XCTAssertTrue(makeParameters(passcode: "5678").remove())
        let parameters = makeParameters()
        XCTAssertTrue(parameters.rotationRequested())
        XCTAssertFalse(parameters.hasPasscode())
        XCTAssertTrue(parameters.beginRotation())
        XCTAssertFalse(parameters.rotationRequested())
        XCTAssertFalse(makeParameters().hasPasscode())
        let rotated = try full(makeParameters())
        XCTAssertEqual(rotated.previous, original)
        XCTAssertTrue(commit(makeParameters(), "1234", rotation: true))
        XCTAssertEqual(try full(makeParameters(passcode: "1234")).previous, original)
        let finisher = makeParameters(passcode: "1234")
        XCTAssertTrue(finisher.finishRotation())
        XCTAssertTrue(finisher.rotationRequested())
        XCTAssertNil(try full(makeParameters(passcode: "1234")).previous)
        XCTAssertEqual(try full(makeParameters(passcode: "1234")).current, rotated.current)
    }

    func testNonOwnerNeverCreatesDeviceKeyMigratesOrRotates() throws {
        let original = try withoutDeviceKeys { try bytes(makeParameters()) }
        let old = try envelope()
        installDeviceKeys(keys, owner: false)
        let reader = makeParameters()
        XCTAssertEqual(try bytes(reader), original)
        XCTAssertEqual(try envelope(), old)
        XCTAssertEqual(keys.creations, 0)
        XCTAssertNil(keys.key)
        XCTAssertFalse(reader.beginRotation())
        keys.key = Data(repeating: 5, count: 32)
        XCTAssertEqual(try bytes(makeParameters()), original)
        XCTAssertEqual(try envelope(), old)
        installDeviceKeys(keys)
        XCTAssertEqual(try bytes(makeParameters()), original)
        let migrated = try envelope()
        XCTAssertEqual(magic(migrated), "TGKEY003")
        installDeviceKeys(keys, owner: false)
        let shared = makeParameters()
        XCTAssertEqual(try bytes(shared), original)
        XCTAssertFalse(shared.beginRotation())
        XCTAssertFalse(shared.finishRotation())
        XCTAssertEqual(try envelope(), migrated)
        try FileManager.default.removeItem(at: root)
        keys.key = nil
        let fresh = makeParameters()
        XCTAssertNotNil(fresh.decrypt())
        XCTAssertEqual(magic(try envelope()), "TGKEY002")
        XCTAssertNil(keys.key)
    }

    func testStatusDistinguishesDamageFromPasscodeFailures() throws {
        _ = try bytes(makeParameters())
        try protect("1234")
        let sealed = try envelope()
        XCTAssertEqual(makeParameters(passcode: "1234").status(), .ok)
        XCTAssertEqual(makeParameters(passcode: "1111").status(), .wrongPasscode)
        try Data("damaged".utf8).write(to: encrypted)
        XCTAssertEqual(makeParameters(passcode: "1234").status(), .damaged)
        try sealed.write(to: encrypted)
        try Data("invalid transaction".utf8).write(to: pending)
        XCTAssertEqual(makeParameters(passcode: "1234").status(), .damaged)
        try FileManager.default.removeItem(at: pending)
        try FileManager.default.removeItem(at: encrypted)
        XCTAssertEqual(makeParameters(passcode: "1234").status(), .damaged)
    }

    func testAccountsMetadataKeyIsDerivedFromTheDeviceKeyWithoutCreatingIt() throws {
        var status = DatabaseDeviceKeyStatus.available
        XCTAssertNil(AppEncryptionParameters.accountsMetadataEncryption(withPath: root.path, status: &status))
        XCTAssertEqual(status, .missing)
        XCTAssertEqual(keys.creations, 0)
        _ = try bytes(makeParameters())
        let deviceKey = try XCTUnwrap(keys.key)
        let metadata = try XCTUnwrap(AppEncryptionParameters.accountsMetadataEncryption(withPath: root.path, status: &status))
        XCTAssertEqual(status, .available)
        XCTAssertEqual(metadata.key, hmac(deviceKey, Data("telegram.accounts-metadata.v1".utf8)))
        XCTAssertEqual(metadata.salt, hmac(deviceKey, Data("telegram.accounts-metadata.salt.v1".utf8)).prefix(16))
        let databaseKey = try bytes(makeParameters()).prefix(32)
        XCTAssertNotEqual(metadata.key, databaseKey)
        keys.force(.unavailable)
        XCTAssertNil(AppEncryptionParameters.accountsMetadataEncryption(withPath: root.path, status: &status))
        XCTAssertEqual(status, .unavailable)
        keys.force(nil)
        withoutDeviceKeys {
            XCTAssertNil(AppEncryptionParameters.accountsMetadataEncryption(withPath: root.path, status: &status))
            XCTAssertEqual(status, .unavailable)
        }
    }

    func testDeviceKeyIsRequestedForTheProfileRoot() throws {
        keys.perProfile = true
        let original = try bytes(makeParameters())
        XCTAssertEqual(Set(keys.roots), [root.path])
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("database-security-profile-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: other) }
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: encrypted, to: other.appendingPathComponent(".tempkeyEncrypted.v2"))
        let copied = AppEncryptionParameters(path: other.path)
        XCTAssertNil(copied.decrypt())
        XCTAssertEqual(copied.status(), .deviceKeyMissing)
        XCTAssertEqual(try bytes(makeParameters()), original)
    }
}
