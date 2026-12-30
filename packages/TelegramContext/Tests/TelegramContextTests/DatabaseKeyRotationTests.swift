import BuildConfig
import Foundation
import PlatformServices
import sqlcipher
import SwiftSignalKit
@testable import TelegramContext
import TelegramCore
import XCTest

private extension DatabaseKeyRotationFinisher { func attemptNow() -> DatabaseKeyRotationAttempt { queue.sync { attempt() } } }

final class DatabaseKeyRotationTests: XCTestCase {
    private var queue: Queue!
    private var rootPath: String!
    private var outsidePath: String!
    private var openedBoxes: [Int: EngineSqliteValueBox] = [:]
    private var nextBoxId = 0
    private var deviceKey = Data(repeating: 0x5A, count: 32)
    private var lockedPaths: [String] = []
    private let table = EngineValueBoxTable(id: 1000, keyType: .int64, compactValuesOnCreation: false)

    override func setUp() {
        super.setUp()
        queue = Queue(name: "DatabaseKeyRotationTests")
        let base = NSTemporaryDirectory() + "DatabaseKeyRotationTests-" + UUID().uuidString
        rootPath = base + "/profile"
        outsidePath = base + "/outside"
        try! FileManager.default.createDirectory(atPath: rootPath, withIntermediateDirectories: true)
        try! FileManager.default.createDirectory(atPath: outsidePath, withIntermediateDirectories: true)
        let key = deviceKey
        AppEncryptionParameters.setDeviceKeyProvider({ _, _ in
            return DatabaseDeviceKey.available(key)
        }, owner: true)
    }

    override func tearDown() {
        AppEncryptionParameters.setDeviceKeyProvider(nil, owner: false)
        closeAll()
        for path in lockedPaths { setAccess(path, 0o755) }
        lockedPaths.removeAll()
        if let rootPath {
            let _ = try? FileManager.default.removeItem(atPath: (rootPath as NSString).deletingLastPathComponent)
        }
        super.tearDown()
    }

    private func closeAll() { queue.sync { self.openedBoxes.removeAll() } }

    private func open(_ basePath: String, isReadOnly: Bool = false, removeDatabaseOnError: Bool = true, encryptionParameters: EngineValueBoxEncryptionParameters?) -> Int? {
        var id: Int?
        queue.sync {
            if let box = EngineSqliteValueBox(basePath: basePath, queue: self.queue, isTemporary: false, isReadOnly: isReadOnly, useCaches: false, removeDatabaseOnError: removeDatabaseOnError, encryptionParameters: encryptionParameters, upgradeProgress: { _ in }) {
                self.nextBoxId += 1
                self.openedBoxes[self.nextBoxId] = box
                id = self.nextBoxId
            }
        }
        return id
    }

    private func close(_ id: Int?) { guard let id else { return }; queue.sync { self.openedBoxes.removeValue(forKey: id) } }

    private func withBox(_ id: Int?, _ body: (EngineSqliteValueBox) -> Void) { guard let id else { return }; queue.sync { if let box = self.openedBoxes[id] { body(box) } } }

    private func key(_ value: Int64) -> EngineRawValueBoxKey {
        let key = EngineRawValueBoxKey(length: 8)
        key.setInt64(0, value: value)
        return key
    }

    private func payload(_ basePath: String) -> Data {
        return Data(("payload of " + (basePath as NSString).lastPathComponent).utf8)
    }

    private func createDatabase(_ basePath: String, encryptionParameters: EngineValueBoxEncryptionParameters?) {
        let box = open(basePath, encryptionParameters: encryptionParameters)
        XCTAssertNotNil(box, basePath)
        guard let box else { return }
        let data = payload(basePath)
        withBox(box) { box in
            box.begin()
            box.set(self.table, key: self.key(1), value: EngineMemoryBuffer(data: data))
            box.commit()
        }
        close(box)
    }

    private func read(_ id: Int?) -> Data? {
        var result: Data?
        withBox(id) { box in
            box.begin()
            result = box.get(self.table, key: self.key(1))?.makeData()
            box.commit()
        }
        return result
    }

    private func parameters(_ seed: UInt8) -> EngineValueBoxEncryptionParameters {
        return EngineValueBoxEncryptionParameters(forceEncryptionIfNoSet: true, key: EngineValueBoxEncryptionParameters.Key(data: Data(repeating: seed, count: 32))!, salt: EngineValueBoxEncryptionParameters.Salt(data: Data(repeating: seed &+ 1, count: 16))!)
    }

    private func path(_ relative: String) -> String {
        return rootPath + "/" + relative
    }

    private func canonical(_ path: String) -> String { PlatformFiles.canonicalPath(path) ?? path }

    private func setAccess(_ path: String, _ mode: Int) { try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: path) }

    private func hide(_ path: String) throws {
        lockedPaths.append(path)
        setAccess(path, 0)
        try XCTSkipIf(FileManager.default.isReadableFile(atPath: path), "Permissions don't hide a folder here")
    }

    private func link(_ path: String, to destination: String) throws {
        guard (try? FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: destination)) != nil else { throw XCTSkip("No symbolic links here") }
    }

    private func resolved(_ relative: String) -> String {
        return canonical(path(relative))
    }

    private struct Fixture {
        let keyed: [String]
        let plaintext: [String]
        let metadata: [String]
        let unlistable: [String]
    }

    private func makeContainer(databaseKey: EngineValueBoxEncryptionParameters, metadataKey: EngineValueBoxEncryptionParameters) -> Fixture {
        let keyed = [
            "account-1/postbox/db",
            "account-2/postbox/db",
            "account-1/developer-reset-backup",
            "account-1/developer-reset-backup.preparing-\(UUID().uuidString)",
            "account-3/some/future/feature/db",
            "logs/unexpected"
        ]
        for relative in keyed {
            createDatabase(path(relative), encryptionParameters: databaseKey)
        }
        let plaintext = [
            "account-1/postbox/media/storage/db",
            "account-1/postbox/media/cache-storage/db"
        ]
        for relative in plaintext {
            createDatabase(path(relative), encryptionParameters: nil)
        }
        let metadata = ["accounts-metadata/db", "accounts-metadata/guard_db"]
        for relative in metadata {
            createDatabase(path(relative), encryptionParameters: metadataKey)
        }
        try! FileManager.default.createDirectory(atPath: path("account-1/postbox/media/db_sqlite"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path("account-1/postbox/media/12345.jpg"), contents: Data(count: 16))
        createDatabase(path("account-1/postbox/media/cache/never-a-keyed-database"), encryptionParameters: nil)
        createDatabase(path("account-1/postbox/db/db_sqlite-reencrypt"), encryptionParameters: databaseKey)
        return Fixture(keyed: keyed, plaintext: plaintext, metadata: metadata, unlistable: [path("account-1/postbox/media/cache/never-a-keyed-database"), path("account-1/postbox/db/db_sqlite-reencrypt")])
    }

    private func beginRotation() -> (encryption: AppEncryptionParameters, old: DeviceSpecificEncryptionParameters, rotated: DeviceSpecificEncryptionParameters) {
        let encryption = AppEncryptionParameters(path: rootPath)
        let old = encryption.decrypt()!
        XCTAssertNil(old.previousKey)
        XCTAssertTrue(encryption.beginRotation())
        let rotated = encryption.decrypt()!
        XCTAssertEqual(rotated.previousKey, old.key)
        XCTAssertEqual(rotated.previousSalt, old.salt)
        XCTAssertNotEqual(rotated.key, old.key)
        return (encryption, old, rotated)
    }

    func testEncryptionParametersCarryThePreviousKeyOnlyDuringARotation() {
        let encryption = AppEncryptionParameters(path: rootPath)
        let old = encryption.decrypt()!
        let plain = databaseEncryptionParameters(old)!
        XCTAssertNil(plain.previous)
        XCTAssertEqual(plain.key.data, old.key)
        XCTAssertTrue(plain.forceEncryptionIfNoSet)
        XCTAssertTrue(encryption.beginRotation())
        let rotated = databaseEncryptionParameters(encryption.decrypt()!)!
        XCTAssertEqual(rotated.previous?.key.data, old.key)
        XCTAssertEqual(rotated.previous?.salt.data, old.salt)
        XCTAssertFalse(databaseEncryptionParameters(encryption.decrypt()!, forceEncryptionIfNoSet: false)!.forceEncryptionIfNoSet)
        let sweep = databaseKeySweepParameters(rotated)
        XCTAssertFalse(sweep.forceEncryptionIfNoSet)
        XCTAssertEqual(sweep.key.data, rotated.key.data)
        XCTAssertEqual(sweep.previous?.key.data, old.key)
        let truncated = DeviceSpecificEncryptionParameters()
        truncated.key = old.key
        truncated.salt = old.salt
        truncated.previousKey = old.key
        XCTAssertNil(databaseEncryptionParameters(truncated))
    }

    func testEnumerationFindsEveryDatabaseUnderTheContainerExceptAccountsMetadata() {
        let databaseKey = parameters(0x11)
        let fixture = makeContainer(databaseKey: databaseKey, metadataKey: parameters(0x22))
        let databases = databaseKeyDatabases(rootPath: rootPath)
        XCTAssertTrue(databases.complete)
        let found = databases.basePaths.map(canonical)
        XCTAssertEqual(found.count, databases.basePaths.count)
        XCTAssertEqual(Set(found), Set((fixture.keyed + fixture.plaintext).map(resolved)))
        for relative in fixture.metadata {
            XCTAssertFalse(found.contains(resolved(relative)))
        }
        XCTAssertFalse(found.contains(resolved("account-1/postbox/media")))
        for unlisted in fixture.unlistable {
            XCTAssertFalse(found.contains(canonical(unlisted)), unlisted)
        }
    }

    func testEnumerationThroughASymlinkedContainerAndAnUnreadableFolder() throws {
        let databaseKey = parameters(0x11)
        let fixture = makeContainer(databaseKey: databaseKey, metadataKey: parameters(0x22))
        let link = (rootPath as NSString).deletingLastPathComponent + "/profile-link"
        try self.link(link, to: rootPath)
        XCTAssertEqual(Set(databaseKeyDatabases(rootPath: link).basePaths.map(canonical)), Set((fixture.keyed + fixture.plaintext).map(resolved)))
        try hide(path("account-2/postbox"))
        XCTAssertFalse(databaseKeyDatabases(rootPath: rootPath).complete)
        XCTAssertNil(databaseKeyStates(rootPath: rootPath, encryptionParameters: databaseKey))
        XCTAssertFalse(databaseKeyDatabases(rootPath: rootPath + "/missing").complete)
    }

    func testFinishPredicateAcceptsOnlyStatesThatNoLongerNeedThePreviousKey() {
        XCTAssertTrue(databaseKeyRotationCanFinish([]))
        XCTAssertTrue(databaseKeyRotationCanFinish([.missing, .plaintext, .current, .unreadable]))
        XCTAssertFalse(databaseKeyRotationCanFinish([.current, .previous]))
        XCTAssertFalse(databaseKeyRotationCanFinish([.current, .unavailable(5)]))
    }

    func testLaunchMigrationAndFinishLeaveEveryDatabaseOpeningWithTheNewKeyAlone() {
        let encryption = AppEncryptionParameters(path: rootPath)
        let old = databaseEncryptionParameters(encryption.decrypt()!)!
        let metadataKey = parameters(0x22)
        let fixture = makeContainer(databaseKey: old, metadataKey: metadataKey)
        XCTAssertTrue(encryption.beginRotation())
        let rotated = databaseEncryptionParameters(encryption.decrypt()!)!
        XCTAssertNotNil(rotated.previous)

        let reported = Atomic<[Float]>(value: [])
        let report = migrateDatabaseKeyDatabases(rootPath: rootPath, encryptionParameters: rotated, progress: { value in
            let _ = reported.modify { $0 + [value] }
        })
        let progress = reported.with { $0 }
        XCTAssertTrue(report.complete)
        XCTAssertEqual(report.skipped, [:])
        XCTAssertFalse(FileManager.default.fileExists(atPath: path(".database-key-migration-failures")))
        XCTAssertEqual(Set(report.results.keys.map(canonical)), Set(fixture.keyed.map(resolved)))
        for result in report.results.values {
            XCTAssertEqual(result, .migrated(from: .previous))
        }
        XCTAssertEqual(progress.last, 1.0)
        XCTAssertEqual(progress, progress.sorted())

        let states = Dictionary(uniqueKeysWithValues: databaseKeyStates(rootPath: rootPath, encryptionParameters: rotated)!.map { (canonical($0.key), $0.value) })
        for relative in fixture.keyed {
            XCTAssertEqual(states[resolved(relative)], .current, relative)
        }
        for relative in fixture.plaintext {
            XCTAssertEqual(states[resolved(relative)], .plaintext, relative)
        }

        var finished = 0
        let finisher = DatabaseKeyRotationFinisher(rootPath: rootPath, encryptionParameters: rotated, environment: .init(isLocked: { false }, assistantComplete: { true }, finishRotation: { encryption.finishRotation() }, log: { _ in }), finished: { finished += 1 })
        XCTAssertEqual(finisher.attemptNow(), .finished)
        XCTAssertEqual(finisher.attemptNow(), .alreadyFinished)
        XCTAssertEqual(finished, 1)
        let after = AppEncryptionParameters(path: rootPath).decrypt()!
        XCTAssertNil(after.previousKey)
        XCTAssertEqual(after.key, rotated.key.data)

        let current = databaseEncryptionParameters(after)!
        for relative in fixture.keyed {
            let box = open(path(relative), encryptionParameters: current)
            XCTAssertEqual(read(box), payload(path(relative)), relative)
            close(box)
        }
        for relative in fixture.plaintext {
            let box = open(path(relative), encryptionParameters: nil)
            XCTAssertEqual(read(box), payload(path(relative)), relative)
            close(box)
            XCTAssertEqual(EngineSqliteValueBox.probeDatabaseKeyState(basePath: path(relative), encryptionParameters: current), .plaintext)
        }
        for relative in fixture.metadata {
            XCTAssertEqual(EngineSqliteValueBox.probeDatabaseKeyState(basePath: path(relative), encryptionParameters: metadataKey), .current)
        }
    }

    func testFinisherWaitsForEveryDatabaseTheAssistantAndTheLock() {
        let encryption = AppEncryptionParameters(path: rootPath)
        let old = databaseEncryptionParameters(encryption.decrypt()!)!
        let fixture = makeContainer(databaseKey: old, metadataKey: parameters(0x22))
        XCTAssertTrue(encryption.beginRotation())
        let rotated = databaseEncryptionParameters(encryption.decrypt()!)!

        let busy = path("account-2/postbox/db")
        let reader = open(busy, isReadOnly: true, removeDatabaseOnError: false, encryptionParameters: rotated.withForceEncryptionIfNoSet(false))
        XCTAssertEqual(read(reader), payload(busy))

        var locked = true
        var assistantComplete = false
        var finishCalls = 0
        let finisher = DatabaseKeyRotationFinisher(rootPath: rootPath, encryptionParameters: rotated, environment: .init(isLocked: { locked }, assistantComplete: { assistantComplete }, finishRotation: {
            finishCalls += 1
            return encryption.finishRotation()
        }, log: { _ in }), finished: {})

        XCTAssertEqual(finisher.attemptNow(), .locked)
        for relative in fixture.keyed {
            XCTAssertEqual(EngineSqliteValueBox.probeDatabaseKeyState(basePath: path(relative), encryptionParameters: rotated), .previous, relative)
        }
        locked = false
        if case let .databasesPending(paths) = finisher.attemptNow() {
            XCTAssertEqual(paths.map(canonical), [resolved("account-2/postbox/db")])
        } else {
            XCTFail("the busy database did not keep the rotation pending")
        }
        XCTAssertEqual(EngineSqliteValueBox.probeDatabaseKeyState(basePath: busy, encryptionParameters: rotated), .previous)
        for relative in fixture.keyed where relative != "account-2/postbox/db" {
            XCTAssertEqual(EngineSqliteValueBox.probeDatabaseKeyState(basePath: path(relative), encryptionParameters: rotated), .current, relative)
        }
        XCTAssertNotNil(AppEncryptionParameters(path: rootPath).decrypt()!.previousKey)
        XCTAssertEqual(finishCalls, 0)

        close(reader)
        XCTAssertEqual(finisher.attemptNow(), .assistantPending)
        XCTAssertEqual(EngineSqliteValueBox.probeDatabaseKeyState(basePath: busy, encryptionParameters: rotated), .current)
        XCTAssertNotNil(AppEncryptionParameters(path: rootPath).decrypt()!.previousKey)

        createDatabase(path("account-4/postbox/db"), encryptionParameters: old)
        assistantComplete = true
        XCTAssertEqual(finisher.attemptNow(), .finished)
        XCTAssertEqual(finishCalls, 1)
        XCTAssertEqual(EngineSqliteValueBox.probeDatabaseKeyState(basePath: path("account-4/postbox/db"), encryptionParameters: rotated), .current)

        let current = databaseEncryptionParameters(AppEncryptionParameters(path: rootPath).decrypt()!)!
        XCTAssertNil(current.previous)
        for relative in fixture.keyed + ["account-4/postbox/db"] {
            let box = open(path(relative), encryptionParameters: current)
            XCTAssertEqual(read(box), payload(path(relative)), relative)
            close(box)
        }
    }

    func testFinisherNeverFinishesWhileADatabaseOnlyOpensWithThePreviousKey() throws {
        let encryption = AppEncryptionParameters(path: rootPath)
        let old = databaseEncryptionParameters(encryption.decrypt()!)!
        createDatabase(path("account-1/postbox/db"), encryptionParameters: old)
        XCTAssertTrue(encryption.beginRotation())
        let rotated = databaseEncryptionParameters(encryption.decrypt()!)!
        var finishCalls = 0
        let finisher = DatabaseKeyRotationFinisher(rootPath: rootPath, encryptionParameters: rotated, environment: .init(isLocked: { false }, assistantComplete: { true }, finishRotation: {
            finishCalls += 1
            return encryption.finishRotation()
        }, log: { _ in }), finished: {})
        let hidden = path("account-1/postbox")
        try hide(hidden)
        XCTAssertEqual(finisher.attemptNow(), .enumerationIncomplete)
        XCTAssertEqual(finishCalls, 0)
        XCTAssertNotNil(AppEncryptionParameters(path: rootPath).decrypt()!.previousKey)
        setAccess(hidden, 0o755)
        XCTAssertEqual(finisher.attemptNow(), .finished)
        XCTAssertEqual(finishCalls, 1)
    }

    func testFinishRefusedKeepsThePreviousKeyAndRetries() {
        let encryption = AppEncryptionParameters(path: rootPath)
        let old = databaseEncryptionParameters(encryption.decrypt()!)!
        createDatabase(path("account-1/postbox/db"), encryptionParameters: old)
        XCTAssertTrue(encryption.beginRotation())
        let rotated = databaseEncryptionParameters(encryption.decrypt()!)!
        var allowFinish = false
        let finisher = DatabaseKeyRotationFinisher(rootPath: rootPath, encryptionParameters: rotated, environment: .init(isLocked: { false }, assistantComplete: { true }, finishRotation: {
            return allowFinish && encryption.finishRotation()
        }, log: { _ in }), finished: {})
        XCTAssertEqual(finisher.attemptNow(), .finishRefused)
        XCTAssertNotNil(AppEncryptionParameters(path: rootPath).decrypt()!.previousKey)
        allowFinish = true
        XCTAssertEqual(finisher.attemptNow(), .finished)
        XCTAssertNil(AppEncryptionParameters(path: rootPath).decrypt()!.previousKey)
    }

    func testFinisherRetriesOnTheAssistantNotification() {
        let encryption = AppEncryptionParameters(path: rootPath)
        let old = databaseEncryptionParameters(encryption.decrypt()!)!
        createDatabase(path("account-1/postbox/db"), encryptionParameters: old)
        XCTAssertTrue(encryption.beginRotation())
        let rotated = databaseEncryptionParameters(encryption.decrypt()!)!
        let assistantComplete = Atomic<Bool>(value: false)
        let notification = Notification.Name("DatabaseKeyRotationTests.assistant")
        let done = expectation(description: "finished after the notification")
        let finisher = DatabaseKeyRotationFinisher(rootPath: rootPath, encryptionParameters: rotated, minimumRetryDelay: 3600, environment: .init(isLocked: { false }, assistantComplete: { assistantComplete.with { $0 } }, finishRotation: { encryption.finishRotation() }, log: { _ in }), finished: { done.fulfill() })
        finisher.start(retryingOn: notification)
        let deadline = Date().addingTimeInterval(10)
        while EngineSqliteValueBox.probeDatabaseKeyState(basePath: path("account-1/postbox/db"), encryptionParameters: rotated) != .current, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertNotNil(AppEncryptionParameters(path: rootPath).decrypt()!.previousKey)
        let _ = assistantComplete.swap(true)
        NotificationCenter.default.post(name: notification, object: nil)
        wait(for: [done], timeout: 10)
        finisher.stop()
        XCTAssertNil(AppEncryptionParameters(path: rootPath).decrypt()!.previousKey)
    }

    private func rotatedProfile() -> (encryption: AppEncryptionParameters, old: EngineValueBoxEncryptionParameters, rotated: EngineValueBoxEncryptionParameters) {
        let encryption = AppEncryptionParameters(path: rootPath)
        let old = databaseEncryptionParameters(encryption.decrypt()!)!
        createDatabase(path("account-1/postbox/db"), encryptionParameters: old)
        XCTAssertTrue(encryption.beginRotation())
        return (encryption, old, databaseEncryptionParameters(encryption.decrypt()!)!)
    }

    private func finisher(_ rotated: EngineValueBoxEncryptionParameters, _ encryption: AppEncryptionParameters) -> DatabaseKeyRotationFinisher {
        return DatabaseKeyRotationFinisher(rootPath: rootPath, encryptionParameters: rotated, environment: .init(isLocked: { false }, assistantComplete: { true }, finishRotation: { encryption.finishRotation() }, log: { _ in }), finished: {})
    }

    func testAStaleEnvelopeAfterAFinishedRotationBlocksTheLaunchAndNeverWipes() throws {
        let envelopePath = rootPath + "/.tempkeyEncrypted.v2"
        let encryption = AppEncryptionParameters(path: rootPath)
        let old = databaseEncryptionParameters(encryption.decrypt()!)!
        createDatabase(path("account-1/postbox/db"), encryptionParameters: old)
        createDatabase(path("account-2/postbox/db"), encryptionParameters: old)
        let staleEnvelope = try Data(contentsOf: URL(fileURLWithPath: envelopePath))
        XCTAssertTrue(encryption.beginRotation())
        let rotated = databaseEncryptionParameters(encryption.decrypt()!)!
        XCTAssertTrue(migrateDatabaseKeyDatabases(rootPath: rootPath, encryptionParameters: rotated).complete)
        XCTAssertEqual(finisher(rotated, encryption).attemptNow(), .finished)

        try staleEnvelope.write(to: URL(fileURLWithPath: envelopePath))
        let restored = try XCTUnwrap(AppEncryptionParameters(path: rootPath).decrypt())
        XCTAssertNil(restored.previousKey)
        var rotateCalls = 0
        let plan = prepareDatabaseKeyLaunch(rootPath: rootPath, unlocked: restored, rotate: { rotateCalls += 1; return $0 })
        guard case let .blocked(status) = plan else {
            return XCTFail("a stale envelope launched: \(plan)")
        }
        XCTAssertEqual(status, .deviceKeyMismatch)
        XCTAssertEqual(rotateCalls, 0)
        for relative in ["account-1/postbox/db", "account-2/postbox/db"] {
            XCTAssertEqual(EngineSqliteValueBox.probeDatabaseKeyState(basePath: path(relative), encryptionParameters: rotated.withForceEncryptionIfNoSet(false)), .current)
            let box = open(path(relative), encryptionParameters: rotated)
            XCTAssertEqual(read(box), payload(path(relative)), relative)
            close(box)
        }
    }

    func testTheLaunchCheckKeepsTodaysBehaviourWhenSomeAccountDatabaseOpens() throws {
        let encryption = AppEncryptionParameters(path: rootPath)
        let unlocked = encryption.decrypt()!
        let current = databaseEncryptionParameters(unlocked)!
        guard case .launch = prepareDatabaseKeyLaunch(rootPath: rootPath, unlocked: unlocked, rotate: { $0 }) else {
            return XCTFail("a profile without account databases did not launch")
        }
        try FileManager.default.createDirectory(atPath: path("account-9/postbox/db"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path("account-9/postbox/db/db_sqlite"), contents: Data())
        createDatabase(path("account-1/postbox/db"), encryptionParameters: parameters(0x44))
        guard case let .blocked(status) = prepareDatabaseKeyLaunch(rootPath: rootPath, unlocked: unlocked, rotate: { $0 }) else {
            return XCTFail("the only non-empty database is unreadable but the launch went ahead")
        }
        XCTAssertEqual(status, .deviceKeyMismatch)
        createDatabase(path("account-2/postbox/db"), encryptionParameters: current)
        guard case let .launch(launchParameters) = prepareDatabaseKeyLaunch(rootPath: rootPath, unlocked: unlocked, rotate: { $0 }) else {
            return XCTFail("one readable account database did not launch")
        }
        XCTAssertNil(launchParameters.previous)
        XCTAssertEqual(databaseKeyLaunchVerdict([.keyMismatch, .unknown(5)]), .databaseUnavailable)
        XCTAssertEqual(databaseKeyLaunchVerdict([.keyMismatch, .keyMismatch]), .deviceKeyMismatch)
        XCTAssertNil(databaseKeyLaunchVerdict([.keyMismatch, .opens]))
        XCTAssertNil(databaseKeyLaunchVerdict([.unknown(5), .opens]))
        XCTAssertNil(databaseKeyLaunchVerdict([]))
    }

    func testTheLaunchPlanRotatesOnlyAfterTheCheckAndMigratesWithThePreviousKey() {
        let encryption = AppEncryptionParameters(path: rootPath)
        let unlocked = encryption.decrypt()!
        let old = databaseEncryptionParameters(unlocked)!
        createDatabase(path("account-1/postbox/db"), encryptionParameters: old)
        let plan = prepareDatabaseKeyLaunch(rootPath: rootPath, unlocked: unlocked, rotate: { _ in
            XCTAssertTrue(encryption.beginRotation())
            return encryption.decrypt()!
        })
        guard case let .migrate(parameters) = plan else {
            return XCTFail("a rotation did not migrate: \(plan)")
        }
        XCTAssertEqual(parameters.previous?.key.data, old.key.data)
        XCTAssertNotEqual(parameters.key.data, old.key.data)
    }

    func testAnAccountsListUnderTheRotatedKeyIsMovedBeforeTheOldKeyIsDropped() throws {
        let (encryption, old, rotated) = rotatedProfile()
        let metadata = path("accounts-metadata/db")
        createDatabase(metadata, encryptionParameters: old)
        XCTAssertFalse(databaseKeyDatabases(rootPath: rootPath).basePaths.contains(resolved("accounts-metadata/db")))
        let finisher = DatabaseKeyRotationFinisher(rootPath: rootPath, encryptionParameters: rotated, accountsMetadata: true, environment: .init(isLocked: { false }, assistantComplete: { true }, finishRotation: { encryption.finishRotation() }, log: { _ in }), finished: {})
        let full = migrateDatabaseKeyDatabases(rootPath: rootPath, encryptionParameters: rotated, accountsMetadata: true, availableSpace: { _ in 0 }, progress: { _ in })
        XCTAssertFalse(full.complete)
        XCTAssertTrue(full.skipped.keys.contains(resolved("accounts-metadata/db")))
        XCTAssertEqual(databaseKeyState(basePath: metadata, encryptionParameters: rotated), .previous)
        XCTAssertEqual(finisher.attemptNow(), .finished)
        let current = databaseEncryptionParameters(AppEncryptionParameters(path: rootPath).decrypt()!)!
        XCTAssertNil(current.previous)
        XCTAssertEqual(read(open(metadata, removeDatabaseOnError: false, encryptionParameters: current)), payload(metadata))
    }

    func testOnlyANotADatabaseResultForEveryKeyLetsTheRotationFinish() throws {
        let (encryption, old, rotated) = rotatedProfile()
        createDatabase(path("account-2/postbox/db"), encryptionParameters: parameters(0x44))
        XCTAssertEqual(databaseKeyState(basePath: path("account-2/postbox/db"), encryptionParameters: rotated), .unreadable)
        let corrupt = path("account-3/postbox/db")
        corruptSchema(corrupt, old)
        let codes = EngineSqliteValueBox.probeDatabaseKeyCodes(basePath: corrupt, encryptionParameters: rotated.withForceEncryptionIfNoSet(false))
        XCTAssertEqual(codes.state, .unreadable)
        XCTAssertEqual((codes.previousKeyCode ?? 0) & 0xff, SQLITE_CORRUPT)
        XCTAssertTrue(EngineSqliteValueBox.isKeyMismatchCode(codes.currentKeyCode ?? 0))
        XCTAssertEqual(EngineSqliteValueBox.probeDatabaseKeyState(basePath: corrupt, encryptionParameters: rotated.withForceEncryptionIfNoSet(false)), .unreadable)
        guard case .unavailable = databaseKeyState(basePath: corrupt, encryptionParameters: rotated) else {
            return XCTFail("a corrupt database counted as unreadable by both keys")
        }
        let finisher = finisher(rotated, encryption)
        if case let .databasesPending(paths) = finisher.attemptNow() {
            XCTAssertEqual(paths.map(canonical), [canonical(corrupt)])
        } else {
            XCTFail("a corrupt database did not keep the rotation pending")
        }
        XCTAssertNotNil(AppEncryptionParameters(path: rootPath).decrypt()!.previousKey)
        try FileManager.default.removeItem(atPath: path("account-3"))
        XCTAssertEqual(finisher.attemptNow(), .finished)
    }

    func testSymlinksOutsideTheProfileOrDanglingBlockTheFinish() throws {
        let (encryption, _, rotated) = rotatedProfile()
        createDatabase(path("account-2/postbox/db"), encryptionParameters: rotated)
        try link(path("account-1/inside"), to: path("account-2/postbox"))
        FileManager.default.createFile(atPath: outsidePath + "/note.txt", contents: Data("x".utf8))
        try link(path("account-1/note.txt"), to: outsidePath + "/note.txt")
        var databases = databaseKeyDatabases(rootPath: rootPath)
        XCTAssertTrue(databases.complete)
        XCTAssertEqual(Set(databases.basePaths.map(canonical)), Set([resolved("account-1/postbox/db"), resolved("account-2/postbox/db")]))

        createDatabase(outsidePath + "/linked/db", encryptionParameters: rotated)
        try link(path("account-3"), to: outsidePath + "/linked")
        databases = databaseKeyDatabases(rootPath: rootPath)
        XCTAssertFalse(databases.complete)
        let finisher = finisher(rotated, encryption)
        XCTAssertEqual(finisher.attemptNow(), .enumerationIncomplete)
        try FileManager.default.removeItem(atPath: path("account-3"))
        try link(path("account-4"), to: path("missing-target"))
        XCTAssertFalse(databaseKeyDatabases(rootPath: rootPath).complete)
        try FileManager.default.removeItem(atPath: path("account-4"))
        XCTAssertEqual(finisher.attemptNow(), .finished)
    }

    func testTheLaunchMigrationSkipsDatabasesThatDoNotFitAndBacksOffAfterAFailure() throws {
        let (encryption, _, rotated) = rotatedProfile()
        let database = path("account-1/postbox/db")
        let size = Int64((try FileManager.default.attributesOfItem(atPath: database + "/db_sqlite")[.size] as? NSNumber)?.int64Value ?? 0)
        var report = migrateDatabaseKeyDatabases(rootPath: rootPath, encryptionParameters: rotated, availableSpace: { _ in size + databaseKeyMigrationSpaceMargin - 1 })
        XCTAssertFalse(report.complete)
        XCTAssertEqual(report.results, [:])
        XCTAssertEqual(report.skipped.values.first, .space(needed: size + databaseKeyMigrationSpaceMargin, available: size + databaseKeyMigrationSpaceMargin - 1))
        XCTAssertEqual(databaseKeyState(basePath: database, encryptionParameters: rotated), .previous)

        let reader = open(database, isReadOnly: true, removeDatabaseOnError: false, encryptionParameters: rotated.withForceEncryptionIfNoSet(false))
        XCTAssertEqual(read(reader), payload(database))
        let start = Date()
        report = migrateDatabaseKeyDatabases(rootPath: rootPath, encryptionParameters: rotated, now: start)
        XCTAssertEqual(report.results.count, 1)
        XCTAssertFalse(report.complete)
        var failures = loadDatabaseKeyMigrationFailures(rootPath: rootPath)
        XCTAssertEqual(failures["account-1/postbox/db"]?.count, 1)
        close(reader)

        report = migrateDatabaseKeyDatabases(rootPath: rootPath, encryptionParameters: rotated, now: start.addingTimeInterval(60))
        XCTAssertEqual(report.results, [:])
        XCTAssertEqual(report.skipped.values.first, .backoff(failures: 1))
        XCTAssertEqual(databaseKeyState(basePath: database, encryptionParameters: rotated), .previous)

        XCTAssertEqual(databaseKeyMigrationBackoff(failures: 1), 3600)
        XCTAssertEqual(databaseKeyMigrationBackoff(failures: 3), 4 * 3600)
        XCTAssertEqual(databaseKeyMigrationBackoff(failures: 40), 7 * 24 * 3600)
        report = migrateDatabaseKeyDatabases(rootPath: rootPath, encryptionParameters: rotated, now: start.addingTimeInterval(3601))
        XCTAssertTrue(report.complete)
        XCTAssertEqual(databaseKeyState(basePath: database, encryptionParameters: rotated), .current)
        failures = loadDatabaseKeyMigrationFailures(rootPath: rootPath)
        XCTAssertEqual(failures, [:])
        XCTAssertFalse(FileManager.default.fileExists(atPath: path(".database-key-migration-failures")))
        XCTAssertEqual(finisher(rotated, encryption).attemptNow(), .finished)
    }

    private func writeGarbage(_ basePath: String) throws {
        try FileManager.default.createDirectory(atPath: basePath, withIntermediateDirectories: true)
        try Data((0 ..< 8192).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 3) }).write(to: URL(fileURLWithPath: basePath + "/db_sqlite"))
    }

    private func hexKey(_ parameters: EngineValueBoxEncryptionParameters) -> String {
        (parameters.key.data + parameters.salt.data).map { String(format: "%02x", $0) }.joined()
    }

    private func corruptSchema(_ basePath: String, _ parameters: EngineValueBoxEncryptionParameters) {
        createDatabase(basePath, encryptionParameters: parameters)
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(basePath + "/db_sqlite", &handle, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        let hex = hexKey(parameters)
        for statement in ["PRAGMA cipher_plaintext_header_size=32", "PRAGMA cipher_default_plaintext_header_size=32", "PRAGMA key=\"x'\(hex)'\"", "PRAGMA writable_schema=ON", "UPDATE sqlite_master SET sql='CREATE TABLE broken(' WHERE type='table'", "PRAGMA writable_schema=OFF"] {
            XCTAssertEqual(sqlite3_exec(handle, statement, nil, nil, nil), SQLITE_OK, statement)
        }
        sqlite3_close(handle)
    }

    private func probeMainFileCode(_ databasePath: String, _ parameters: EngineValueBoxEncryptionParameters) -> Int32 {
        guard let encoded = databasePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return SQLITE_CANTOPEN }
        var handle: OpaquePointer?, statement: OpaquePointer?
        var code = sqlite3_open_v2("file:\(encoded)?immutable=1", &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        defer { sqlite3_finalize(statement); sqlite3_close(handle) }
        guard code == SQLITE_OK else { return code }
        for sql in ["PRAGMA cipher_plaintext_header_size=32", "PRAGMA cipher_default_plaintext_header_size=32", "PRAGMA key=\"x'\(hexKey(parameters))'\""] {
            code = sqlite3_exec(handle, sql, nil, nil, nil); if code != SQLITE_OK { return code }
        }
        code = sqlite3_prepare_v2(handle, "SELECT * FROM sqlite_master LIMIT 1", -1, &statement, nil)
        guard code == SQLITE_OK, let statement else { return code }
        code = sqlite3_step(statement)
        return (code == SQLITE_ROW || code == SQLITE_DONE) ? SQLITE_OK : code
    }

    func testTheLaunchStorageCheckWritesOnlyWhenSpaceIsLowAndLeavesNothingBehind() throws {
        let path = rootPath + "/" + launchStorageCheckFileName
        XCTAssertTrue(profileStorageAcceptsWrites(rootPath: rootPath, availableSpace: { _ in 0 }))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))

        setAccess(rootPath, 0o500)
        defer { setAccess(rootPath, 0o700) }
        try XCTSkipIf(FileManager.default.createFile(atPath: path, contents: nil), "Permissions don't protect a folder here")
        XCTAssertFalse(profileStorageAcceptsWrites(rootPath: rootPath, availableSpace: { _ in 0 }))
        XCTAssertFalse(profileStorageAcceptsWrites(rootPath: rootPath, availableSpace: { _ in nil }))
        XCTAssertTrue(profileStorageAcceptsWrites(rootPath: rootPath, availableSpace: { _ in launchStorageAmpleSpace }))
    }

    func testAGarbageFileIsClassifiedTheSameWayByTheLaunchCheckTheFinishAndTheMetadataProbe() throws {
        let (encryption, _, rotated) = rotatedProfile()
        let garbage = path("account-2/postbox/db")
        try writeGarbage(garbage)
        XCTAssertEqual(EngineSqliteValueBox.probeDatabaseKeyState(basePath: garbage, encryptionParameters: rotated.withForceEncryptionIfNoSet(false)), .unreadable)
        XCTAssertEqual(databaseKeyState(basePath: garbage, encryptionParameters: rotated), .unreadable)
        XCTAssertEqual(databaseKeyLaunchProbe(basePath: garbage, encryptionParameters: rotated), .keyMismatch)
        XCTAssertEqual(databaseKeyLaunchProbe(basePath: path("account-1/postbox/db"), encryptionParameters: rotated), .opens)
        guard case .migrate = prepareDatabaseKeyLaunch(rootPath: rootPath, unlocked: encryption.decrypt()!, rotate: { $0 }) else {
            return XCTFail("a garbage database beside a readable one blocked the launch")
        }
        XCTAssertEqual(finisher(rotated, encryption).attemptNow(), .finished)

        let alone = NSTemporaryDirectory() + "DatabaseKeyRotationTests-garbage-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: alone) }
        let aloneEncryption = AppEncryptionParameters(path: alone)
        let aloneKey = aloneEncryption.decrypt()!
        try writeGarbage(alone + "/account-1/postbox/db")
        guard case let .blocked(status) = prepareDatabaseKeyLaunch(rootPath: alone, unlocked: aloneKey, rotate: { $0 }) else {
            return XCTFail("a profile whose only database is garbage launched")
        }
        XCTAssertEqual(status, .deviceKeyMismatch)

        let metadata = path("accounts-metadata")
        try writeGarbage(metadata + "/db")
        createDatabase(metadata + "/guard_db", encryptionParameters: accountsMetadataEncryptionParameters(rootPath: rootPath, owner: true).1)
        let probe = probeAccountsMetadata(rootPath: rootPath, basePath: metadata, owner: true)
        XCTAssertEqual(probe.deviceKey, .available)
        XCTAssertEqual(probe.database, .unreadable)
        XCTAssertEqual(probe.guardDatabase, .current)
        let recreated = open(metadata + "/db", encryptionParameters: probe.encryptionParameters)
        XCTAssertNotNil(recreated)
        close(recreated)
        XCTAssertEqual(probeAccountsMetadata(rootPath: rootPath, basePath: metadata, owner: true).database, .current)
    }

    func testACorruptAccountDatabaseNeverCountsAsOpening() {
        let encryption = AppEncryptionParameters(path: rootPath)
        let unlocked = encryption.decrypt()!
        let current = databaseEncryptionParameters(unlocked)!
        corruptSchema(path("account-1/postbox/db"), current)
        guard case .unknown = databaseKeyLaunchProbe(basePath: path("account-1/postbox/db"), encryptionParameters: current) else {
            return XCTFail("a corrupt database counted as opening")
        }
        guard case .unavailable = databaseKeyState(basePath: path("account-1/postbox/db"), encryptionParameters: current) else {
            return XCTFail("a corrupt database counted as unreadable by its own key")
        }
        guard case let .blocked(status) = prepareDatabaseKeyLaunch(rootPath: rootPath, unlocked: unlocked, rotate: { $0 }) else {
            return XCTFail("a profile whose only database is corrupt launched")
        }
        XCTAssertEqual(status, .databaseUnavailable)
        createDatabase(path("account-2/postbox/db"), encryptionParameters: current)
        guard case .launch = prepareDatabaseKeyLaunch(rootPath: rootPath, unlocked: unlocked, rotate: { $0 }) else {
            return XCTFail("a readable database beside a corrupt one did not launch")
        }
    }

    private func crashLeftDatabase(_ basePath: String, encryptionParameters: EngineValueBoxEncryptionParameters) {
        let staging = outsidePath + "/staging-" + UUID().uuidString
        let box = open(staging, encryptionParameters: encryptionParameters)
        XCTAssertNotNil(box)
        guard let box else { return }
        let data = payload(basePath)
        withBox(box) { box in
            for index in 1 ... 40 {
                box.begin()
                box.set(self.table, key: self.key(Int64(index)), value: EngineMemoryBuffer(data: data))
                box.commit()
            }
        }
        try! FileManager.default.createDirectory(atPath: (basePath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! FileManager.default.copyItem(atPath: staging, toPath: basePath)
        close(box)
        var attributes = stat()
        XCTAssertEqual(stat(basePath + "/db_sqlite-wal", &attributes), 0)
        XCTAssertGreaterThan(attributes.st_size, 0)
    }

    func testAWrongKeyOverACrashLeftWalBlocksTheLaunchAndTheRightKeyStillReadsEverything() {
        let encryption = AppEncryptionParameters(path: rootPath)
        let unlocked = encryption.decrypt()!
        let right = parameters(0x66)
        crashLeftDatabase(path("account-1/postbox/db"), encryptionParameters: right)
        let probe = databaseKeyLaunchProbe(basePath: path("account-1/postbox/db"), encryptionParameters: databaseEncryptionParameters(unlocked)!)
        XCTAssertNotEqual(probe, .opens)
        guard case let .blocked(status) = prepareDatabaseKeyLaunch(rootPath: rootPath, unlocked: unlocked, rotate: { $0 }) else {
            return XCTFail("a wrong key over a crash-left WAL launched")
        }
        XCTAssertEqual(status, .databaseUnavailable)
        XCTAssertNotEqual(databaseKeyState(basePath: path("account-1/postbox/db"), encryptionParameters: databaseEncryptionParameters(unlocked)!), .current)
        let box = open(path("account-1/postbox/db"), encryptionParameters: right)
        XCTAssertEqual(read(box), payload(path("account-1/postbox/db")))
        close(box)
    }

    func testACrashLeftWalOnThePreviousKeyIsMigratedBeforeTheFinishAndKeepsItsRows() {
        let encryption = AppEncryptionParameters(path: rootPath)
        let old = databaseEncryptionParameters(encryption.decrypt()!)!
        crashLeftDatabase(path("account-1/postbox/db"), encryptionParameters: old)
        crashLeftDatabase(path("account-2/postbox/db"), encryptionParameters: parameters(0x66))
        XCTAssertTrue(encryption.beginRotation())
        let rotated = databaseEncryptionParameters(encryption.decrypt()!)!
        XCTAssertEqual(databaseKeyState(basePath: path("account-1/postbox/db"), encryptionParameters: rotated), .previous)
        XCTAssertEqual(databaseKeyLaunchProbe(basePath: path("account-1/postbox/db"), encryptionParameters: rotated), .opens)
        let other = databaseKeyState(basePath: path("account-2/postbox/db"), encryptionParameters: rotated)
        XCTAssertTrue(other == .unreadable || { if case .unavailable = other { return true }; return false }(), "\(other)")
        try? FileManager.default.removeItem(atPath: path("account-2"))
        XCTAssertEqual(finisher(rotated, encryption).attemptNow(), .finished)
        let current = databaseEncryptionParameters(AppEncryptionParameters(path: rootPath).decrypt()!)!
        XCTAssertNil(current.previous)
        let box = open(path("account-1/postbox/db"), encryptionParameters: current)
        var rows = 0
        withBox(box) { box in
            box.begin()
            for index in 1 ... 40 {
                if box.get(self.table, key: self.key(Int64(index))) != nil {
                    rows += 1
                }
            }
            box.commit()
        }
        XCTAssertEqual(rows, 40)
        close(box)
    }

    @discardableResult
    private func partiallyCheckpointedDatabase(_ basePath: String, encryptionParameters: EngineValueBoxEncryptionParameters?) -> Data {
        let staging = outsidePath + "/staging-" + UUID().uuidString
        createDatabase(staging, encryptionParameters: encryptionParameters)
        let expected = payload(staging)
        let box = open(staging, encryptionParameters: encryptionParameters)
        XCTAssertNotNil(box)
        guard let box else { return expected }
        withBox(box) { box in
            for index in 0 ..< 40 {
                box.begin()
                box.set(EngineValueBoxTable(id: Int32(3000 + index), keyType: .int64, compactValuesOnCreation: false), key: self.key(1), value: EngineMemoryBuffer(data: Data(repeating: 7, count: 1000)))
                box.commit()
            }
        }
        try! FileManager.default.createDirectory(atPath: (basePath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! FileManager.default.copyItem(atPath: staging, toPath: basePath)
        close(box)
        let wal = try! Data(contentsOf: URL(fileURLWithPath: basePath + "/db_sqlite-wal"))
        var offset = 32
        var pageOne: Data?
        while offset + 24 + 4096 <= wal.count {
            let number = wal.subdata(in: offset ..< offset + 4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            if number == 1 {
                pageOne = wal.subdata(in: offset + 24 ..< offset + 24 + 4096)
            }
            offset += 24 + 4096
        }
        guard let pageOne else {
            XCTFail("page 1 is not in the WAL")
            return expected
        }
        let handle = FileHandle(forUpdatingAtPath: basePath + "/db_sqlite")!
        handle.seek(toFileOffset: 0)
        handle.write(pageOne)
        handle.closeFile()
        return expected
    }

    func testAPartialCheckpointLeftByACrashNeitherBlocksTheLaunchNorTheMetadata() {
        let encryption = AppEncryptionParameters(path: rootPath)
        let unlocked = encryption.decrypt()!
        let current = databaseEncryptionParameters(unlocked)!
        let account = path("account-1/postbox/db")
        let expected = partiallyCheckpointedDatabase(account, encryptionParameters: current)
        XCTAssertNotEqual(probeMainFileCode(account + "/db_sqlite", current), SQLITE_OK, "the main file alone does not read")
        XCTAssertEqual(databaseKeyLaunchProbe(basePath: account, encryptionParameters: current), .opens)
        for _ in 0 ..< 2 {
            guard case .launch = prepareDatabaseKeyLaunch(rootPath: rootPath, unlocked: unlocked, rotate: { $0 }) else {
                return XCTFail("a readable database left by a crash mid-checkpoint blocked the launch")
            }
        }
        XCTAssertEqual(databaseKeyState(basePath: account, encryptionParameters: current), .current)

        let metadata = path("accounts-metadata")
        partiallyCheckpointedDatabase(metadata + "/db", encryptionParameters: nil)
        AppEncryptionParameters.setDeviceKeyProvider({ _, _ in DatabaseDeviceKey.missing() }, owner: true)
        XCTAssertEqual(probeAccountsMetadata(rootPath: rootPath, basePath: metadata, owner: true).database, .plaintext, "a plaintext metadata database left mid-checkpoint is still plaintext, not a missing key")
        let key = deviceKey
        AppEncryptionParameters.setDeviceKeyProvider({ _, _ in DatabaseDeviceKey.available(key) }, owner: true)
        XCTAssertEqual(probeAccountsMetadata(rootPath: rootPath, basePath: metadata, owner: true).database, .plaintext)

        let box = open(account, encryptionParameters: current)
        XCTAssertEqual(read(box), expected, "the owner reads the database the check let through")
        close(box)
    }

    func testAKeyMismatchWithANonEmptyWalIsNeitherFinishableNorAConfirmedMismatch() {
        let (encryption, _, rotated) = rotatedProfile()
        let other = path("account-2/postbox/db")
        crashLeftDatabase(other, encryptionParameters: parameters(0x66))
        let codes = EngineSqliteValueBox.probeDatabaseKeyCodes(basePath: other, encryptionParameters: rotated.withForceEncryptionIfNoSet(false))
        XCTAssertEqual(codes.state, .unreadable)
        XCTAssertTrue(EngineSqliteValueBox.isKeyMismatchCode(codes.currentKeyCode ?? 0))
        XCTAssertTrue(EngineSqliteValueBox.isKeyMismatchCode(codes.previousKeyCode ?? 0))
        XCTAssertTrue(databaseKeyWalPending(basePath: other))
        XCTAssertEqual(databaseKeyState(basePath: other, encryptionParameters: rotated), .unavailable(databaseKeyWalPendingCode))
        XCTAssertEqual(databaseKeyLaunchProbe(basePath: other, encryptionParameters: rotated), .unknown(databaseKeyWalPendingCode))
        let finisher = finisher(rotated, encryption)
        if case let .databasesPending(paths) = finisher.attemptNow() {
            XCTAssertEqual(paths.map(canonical), [canonical(other)])
        } else {
            XCTFail("a mismatch beside a non-empty WAL let the rotation finish")
        }
        XCTAssertNotNil(AppEncryptionParameters(path: rootPath).decrypt()!.previousKey)

        let alone = NSTemporaryDirectory() + "DatabaseKeyRotationTests-wal-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: alone) }
        let aloneKey = AppEncryptionParameters(path: alone).decrypt()!
        crashLeftDatabase(alone + "/account-1/postbox/db", encryptionParameters: parameters(0x66))
        guard case let .blocked(status) = prepareDatabaseKeyLaunch(rootPath: alone, unlocked: aloneKey, rotate: { $0 }) else {
            return XCTFail("a mismatch beside a non-empty WAL launched")
        }
        XCTAssertEqual(status, .databaseUnavailable)

        let box = open(other, encryptionParameters: parameters(0x66))
        XCTAssertEqual(read(box), payload(other))
        close(box)
        XCTAssertFalse(databaseKeyWalPending(basePath: other))
        XCTAssertEqual(databaseKeyState(basePath: other, encryptionParameters: rotated), .unreadable)
        XCTAssertEqual(finisher.attemptNow(), .finished)
    }

    func testTheSystemLibraryFolderAtTheProfileTopLevelIsNeverEnumerated() throws {
        let (encryption, _, rotated) = rotatedProfile()
        let scripts = path("Library/Application Scripts")
        try FileManager.default.createDirectory(atPath: scripts, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: path("Library/Caches"), withIntermediateDirectories: true)
        try link(scripts + "/6N38VWS5BX.ru.keepcoder.Telegram", to: "../../../../Application Scripts/6N38VWS5BX.ru.keepcoder.Telegram")
        try link(path("Library/Caches/outside"), to: outsidePath)
        let databases = databaseKeyDatabases(rootPath: rootPath)
        XCTAssertTrue(databases.complete)
        XCTAssertEqual(Set(databases.basePaths.map(canonical)), Set([resolved("account-1/postbox/db")]))
        XCTAssertEqual(finisher(rotated, encryption).attemptNow(), .finished)
        try FileManager.default.createDirectory(atPath: path("account-1/Library"), withIntermediateDirectories: true)
        try link(path("account-1/Library/dangling"), to: path("missing-target"))
        XCTAssertFalse(databaseKeyDatabases(rootPath: rootPath).complete)
    }

    func testWipeLeftoversAtTheProfileTopLevelAreNeverEnumerated() throws {
        let (encryption, old, rotated) = rotatedProfile()
        let leftover = path(".wipe-leftover-\(UUID().uuidString)")
        createDatabase(leftover + "/account-1/postbox/db", encryptionParameters: old)
        createDatabase(leftover + "/accounts-metadata/db", encryptionParameters: parameters(0x22))
        try FileManager.default.createDirectory(atPath: leftover + "/stuck", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: leftover + "/stuck/db_sqlite", contents: Data())
        FileManager.default.createFile(atPath: leftover + "/stuck/db_sqlite-wal", contents: Data(repeating: 1, count: 4096))
        try link(leftover + "/outside", to: outsidePath)
        FileManager.default.createFile(atPath: path(".wipe-leftover-\(UUID().uuidString)"), contents: Data(count: 8))
        createDatabase(path("account-1/.wipe-leftover-nested/db"), encryptionParameters: rotated)
        let databases = databaseKeyDatabases(rootPath: rootPath)
        XCTAssertTrue(databases.complete)
        XCTAssertEqual(Set(databases.basePaths.map(canonical)), Set([resolved("account-1/postbox/db"), resolved("account-1/.wipe-leftover-nested/db")]))
        XCTAssertEqual(finisher(rotated, encryption).attemptNow(), .finished)
        XCTAssertEqual(EngineSqliteValueBox.probeDatabaseKeyState(basePath: leftover + "/account-1/postbox/db", encryptionParameters: old.withForceEncryptionIfNoSet(false)), .current)
    }

    func testAccountsMetadataWithACrashLeftWalProbesByItsOwnKeyOnly() {
        let basePath = path("accounts-metadata")
        let metadataKey = accountsMetadataEncryptionParameters(rootPath: rootPath, owner: true).1!
        crashLeftDatabase(basePath + "/db", encryptionParameters: metadataKey)
        crashLeftDatabase(basePath + "/guard_db", encryptionParameters: metadataKey)
        var probe = probeAccountsMetadata(rootPath: rootPath, basePath: basePath, owner: true)
        XCTAssertEqual(probe.database, .current)
        XCTAssertEqual(probe.guardDatabase, .current)
        let otherDevice = Data(repeating: 0x33, count: 32)
        AppEncryptionParameters.setDeviceKeyProvider({ _, _ in DatabaseDeviceKey.available(otherDevice) }, owner: true)
        probe = probeAccountsMetadata(rootPath: rootPath, basePath: basePath, owner: true)
        XCTAssertNotEqual(probe.database, .current)
        XCTAssertNotEqual(probe.database, .plaintext)
        XCTAssertNotEqual(probe.guardDatabase, .current)
        AppEncryptionParameters.setDeviceKeyProvider({ _, _ in DatabaseDeviceKey.unavailable() }, owner: true)
        probe = probeAccountsMetadata(rootPath: rootPath, basePath: basePath, owner: true)
        XCTAssertNotEqual(probe.database, .plaintext)
        XCTAssertNotEqual(probe.database, .missing)
    }

    func testAccountsMetadataProbeUsesTheDeviceDerivedKeyAndNeverNeedsIt() {
        let basePath = path("accounts-metadata")
        let (status, metadataKey) = accountsMetadataEncryptionParameters(rootPath: rootPath, owner: true)
        XCTAssertEqual(status, .available)
        XCTAssertTrue(metadataKey!.forceEncryptionIfNoSet)
        XCTAssertFalse(accountsMetadataEncryptionParameters(rootPath: rootPath, owner: false).1!.forceEncryptionIfNoSet)
        var probe = probeAccountsMetadata(rootPath: rootPath, basePath: basePath, owner: true)
        XCTAssertEqual(probe.database, .missing)
        XCTAssertEqual(probe.guardDatabase, .missing)

        createDatabase(basePath + "/db", encryptionParameters: nil)
        createDatabase(basePath + "/guard_db", encryptionParameters: metadataKey)
        probe = probeAccountsMetadata(rootPath: rootPath, basePath: basePath, owner: true)
        XCTAssertEqual(probe.deviceKey, .available)
        XCTAssertEqual(probe.database, .plaintext)
        XCTAssertEqual(probe.guardDatabase, .current)

        let otherDevice = Data(repeating: 0x33, count: 32)
        AppEncryptionParameters.setDeviceKeyProvider({ _, _ in DatabaseDeviceKey.available(otherDevice) }, owner: true)
        probe = probeAccountsMetadata(rootPath: rootPath, basePath: basePath, owner: true)
        XCTAssertEqual(probe.database, .plaintext)
        XCTAssertEqual(probe.guardDatabase, .unreadable)

        AppEncryptionParameters.setDeviceKeyProvider({ _, _ in DatabaseDeviceKey.unavailable() }, owner: true)
        probe = probeAccountsMetadata(rootPath: rootPath, basePath: basePath, owner: true)
        XCTAssertEqual(probe.deviceKey, .unavailable)
        XCTAssertNil(probe.encryptionParameters)
        XCTAssertEqual(probe.database, .plaintext)
        XCTAssertEqual(probe.guardDatabase, .unreadable)

        AppEncryptionParameters.setDeviceKeyProvider({ _, _ in DatabaseDeviceKey.missing() }, owner: true)
        XCTAssertEqual(probeAccountsMetadata(rootPath: rootPath, basePath: basePath, owner: true).deviceKey, .missing)
        AppEncryptionParameters.setDeviceKeyProvider({ _, _ in DatabaseDeviceKey.damaged() }, owner: true)
        XCTAssertEqual(probeAccountsMetadata(rootPath: rootPath, basePath: basePath, owner: true).deviceKey, .damaged)
        AppEncryptionParameters.setDeviceKeyProvider(nil, owner: false)
        XCTAssertEqual(probeAccountsMetadata(rootPath: rootPath, basePath: basePath, owner: true).deviceKey, .unavailable)

        let key = deviceKey
        AppEncryptionParameters.setDeviceKeyProvider({ _, _ in DatabaseDeviceKey.available(key) }, owner: true)
        let box = open(basePath + "/guard_db", encryptionParameters: metadataKey)
        XCTAssertEqual(read(box), payload(basePath + "/guard_db"))
        close(box)
        let owner = open(basePath + "/db", encryptionParameters: metadataKey)
        XCTAssertEqual(read(owner), payload(basePath + "/db"))
        close(owner)
        probe = probeAccountsMetadata(rootPath: rootPath, basePath: basePath, owner: true)
        XCTAssertEqual(probe.database, .current)
        XCTAssertEqual(probe.guardDatabase, .current)
    }
}
