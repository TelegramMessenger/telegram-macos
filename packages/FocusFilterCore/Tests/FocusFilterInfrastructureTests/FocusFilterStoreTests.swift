import Foundation
import XCTest
import FocusFilterCore
@testable import FocusFilterInfrastructure

final class FocusFilterStoreTests: XCTestCase {
    private var directory: URL!
    private var notificationName: String!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("FocusFilterCoreTests-\(UUID().uuidString)", isDirectory: true)
        notificationName = "org.telegram.FocusFilterCoreTests.\(UUID().uuidString)"
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func makeStore(onReadFailure: @escaping (Error) -> Void = { _ in }) -> FocusFilterStore {
        FocusFilterStore(
            persistence: FocusFilterFilePersistence(directory: directory),
            changes: DistributedFocusFilterChanges(name: notificationName),
            onReadFailure: onReadFailure
        )
    }

    func testTwoStoresPreserveEachOthersConfigurationAndCatalogWrites() throws {
        let app = makeStore()
        let system = makeStore()
        let chat = FocusChatIdentifier(accountId: Int64.min, peerId: Int64.max)
        let configuration = FocusFilterConfiguration(accountIds: [chat.accountId], chatIds: [chat], effect: .both)
        let catalog = FocusFilterCatalog(accounts: [.init(id: chat.accountId, title: "Работа", telegramUserId: 6_123_456_789)], chats: [.init(id: chat, title: "Чат")])

        try system.updateConfiguration(configuration)
        app.reload()
        XCTAssertEqual(app.policy.configuration, configuration)
        try app.updateCatalog(catalog)
        system.reload()
        XCTAssertEqual(system.policy.configuration, configuration)
        XCTAssertEqual(system.policy.catalog, catalog)

        let restored = makeStore()
        XCTAssertEqual(restored.policy, FocusFilterPolicy(configuration: configuration, catalog: catalog))
        try system.updateConfiguration(.init())
        app.reload()
        XCTAssertEqual(app.policy.catalog, catalog)
        XCTAssertNil(app.policy.selection(accountId: chat.accountId, effect: .chatList))
    }

    func testObservationsDeliverInitialAndChangedPoliciesOnceAndCancelIdempotently() throws {
        let store = makeStore()
        let recorder = PolicyRecorder()
        let observation = store.observe(recorder.append)
        XCTAssertEqual(recorder.values, [.init()])
        let configuration = FocusFilterConfiguration(accountIds: [10], effect: .both)

        try store.updateConfiguration(configuration)
        try store.updateConfiguration(configuration)
        store.reload()
        XCTAssertEqual(recorder.values.count, 2)
        XCTAssertEqual(recorder.values.last?.configuration, configuration)

        let catalog = FocusFilterCatalog(accounts: [.init(id: 10, title: "Work")])
        try store.updateCatalog(catalog)
        try store.updateCatalog(catalog)
        XCTAssertEqual(recorder.values.count, 3)
        observation.invalidate()
        observation.invalidate()
        try store.updateConfiguration(.init())
        XCTAssertEqual(recorder.values.count, 3)
    }

    func testReleasingObservationStopsDelivery() throws {
        let store = makeStore()
        let recorder = PolicyRecorder()
        var observation: FocusFilterObservation? = store.observe(recorder.append)
        XCTAssertNotNil(observation)
        XCTAssertEqual(recorder.values.count, 1)
        observation = nil

        try store.updateConfiguration(.init(accountIds: [10]))
        XCTAssertEqual(recorder.values.count, 1)
    }

    func testReentrantObserverUpdatesNeverDeliverAnOlderPolicyAfterANewerOne() throws {
        let store = makeStore()
        let first = FocusFilterConfiguration(accountIds: [10], effect: .notifications)
        let second = FocusFilterConfiguration(accountIds: [100], effect: .both)
        let recorders = [PolicyRecorder(), PolicyRecorder()]
        let observations = recorders.map { recorder in
            store.observe { policy in
                recorder.append(policy)
                if policy.configuration == first {
                    do {
                        try store.updateConfiguration(second)
                    } catch {
                        XCTFail("Unable to persist observer update: \(error)")
                    }
                }
            }
        }

        try store.updateConfiguration(first)

        XCTAssertEqual(store.policy.configuration, second)
        for recorder in recorders {
            XCTAssertEqual(recorder.values.last?.configuration, second)
        }
        observations.forEach { $0.invalidate() }
    }

    func testDistributedChangeReloadsOtherStoreWithoutPolling() throws {
        let app = makeStore()
        let system = makeStore()
        let configuration = FocusFilterConfiguration(accountIds: [10], mode: .excludeSelected, effect: .both)
        let received = expectation(description: "The other process receives the active configuration")
        received.assertForOverFulfill = true
        let observation = app.observe { policy in
            if policy.configuration == configuration {
                received.fulfill()
            }
        }

        try system.updateConfiguration(configuration)
        wait(for: [received], timeout: 3)
        observation.invalidate()
        XCTAssertEqual(app.policy.configuration, configuration)
    }

    func testPersistenceRestrictsCatalogAndConfigurationPermissions() throws {
        let store = makeStore()
        try store.updateConfiguration(.init(accountIds: [10]))
        try store.updateCatalog(.init(accounts: [.init(id: 10, title: "Work")]))

        let directoryPermissions = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(directoryPermissions?.intValue, 0o700)
        for file in ["configuration.json", "catalog.json"] {
            let permissions = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(file).path)[.posixPermissions] as? NSNumber
            XCTAssertEqual(permissions?.intValue, 0o600, file)
        }
    }

    func testUnreadableConfigurationPausesNotificationFilteringUntilReloaded() throws {
        let store = makeStore()
        let chat = FocusChatIdentifier(accountId: 10, peerId: 42)
        let configuration = FocusFilterConfiguration(accountIds: [10], chatIds: [chat], mode: .excludeSelected, effect: .both)
        try store.updateConfiguration(configuration)
        let url = directory.appendingPathComponent("configuration.json")
        try Data("not json".utf8).write(to: url, options: .atomic)

        store.reload()
        XCTAssertTrue(store.policy.isNotificationFilteringUnavailable)
        XCTAssertTrue(store.policy.includes(accountId: 10, peerId: 42, effect: .notifications))
        XCTAssertFalse(store.policy.includes(accountId: 10, peerId: 42, effect: .chatList))

        let catalog = FocusFilterCatalog(accounts: [.init(id: 10, title: "Work")])
        try store.updateCatalog(catalog)
        XCTAssertTrue(store.policy.includes(accountId: 10, peerId: 42, effect: .notifications))
        XCTAssertEqual(store.policy.catalog, catalog)
        try FileManager.default.removeItem(at: url)
        store.reload()
        XCTAssertTrue(store.policy.isNotificationFilteringUnavailable)

        try FocusFilterFilePersistence(directory: directory).saveConfiguration(configuration)
        store.reload()
        XCTAssertEqual(store.policy, FocusFilterPolicy(configuration: configuration, catalog: catalog))
        XCTAssertFalse(store.policy.includes(accountId: 10, peerId: 42, effect: .notifications))
    }

    func testMissingSavedConfigurationOnRestartWarnsAndRestoredRuleResumes() throws {
        let chat = FocusChatIdentifier(accountId: 10, peerId: 42)
        let configuration = FocusFilterConfiguration(accountIds: [10], chatIds: [chat], mode: .excludeSelected)
        try makeStore().updateConfiguration(configuration)
        try FileManager.default.removeItem(at: directory.appendingPathComponent("configuration.json"))

        var failures: [Error] = []
        let restarted = makeStore { failures.append($0) }
        XCTAssertEqual(failures.count, 1)
        XCTAssertTrue(restarted.policy.isNotificationFilteringUnavailable)
        XCTAssertTrue(restarted.policy.includes(accountId: 10, peerId: 42, effect: .notifications))

        try FocusFilterFilePersistence(directory: directory).saveConfiguration(configuration)
        restarted.reload()
        XCTAssertFalse(restarted.policy.isNotificationFilteringUnavailable)
        XCTAssertFalse(restarted.policy.includes(accountId: 10, peerId: 42, effect: .notifications))

        try restarted.updateConfiguration(.init())
        XCTAssertEqual(makeStore().policy, FocusFilterPolicy())
    }

    func testFailedMarkerCreationDoesNotReplaceThePreviouslyVisibleConfiguration() throws {
        let previous = FocusFilterConfiguration(accountIds: [10])
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("configuration.saved"), withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("configuration.json")
        try JSONEncoder().encode(previous).write(to: url)
        let store = makeStore()
        XCTAssertThrowsError(try store.updateConfiguration(.init(accountIds: [42])))
        XCTAssertEqual(store.policy.configuration, previous)
        XCTAssertEqual(makeStore().policy.configuration, previous)
    }

    func testReadingLegacyConfigurationDetectsLaterLossAcrossRestarts() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("configuration.json")
        let configuration = FocusFilterConfiguration(accountIds: [42])
        try JSONEncoder().encode(configuration).write(to: url)
        XCTAssertEqual(makeStore().policy.configuration, configuration)
        try FileManager.default.removeItem(at: url)
        XCTAssertTrue(makeStore().policy.isNotificationFilteringUnavailable)
    }

    func testCorruptConfigurationOnStartupAllowsNotificationsUntilRepaired() throws {
        let persistence = FocusFilterFilePersistence(directory: directory)
        let catalog = FocusFilterCatalog(accounts: [.init(id: 10, title: "Work")])
        try persistence.saveCatalog(catalog)
        let cleanPolicy = makeStore { error in XCTFail("Unexpected read failure: \(error)") }.policy
        XCTAssertEqual(cleanPolicy, FocusFilterPolicy(catalog: catalog))

        try Data("not json".utf8).write(to: directory.appendingPathComponent("configuration.json"), options: .atomic)
        let store = makeStore()
        XCTAssertTrue(store.policy.isNotificationFilteringUnavailable)
        XCTAssertTrue(store.policy.includes(accountId: 10, peerId: 42, effect: .notifications))
        XCTAssertTrue(store.policy.includes(accountId: 99, peerId: 42, effect: .notifications))
        XCTAssertEqual(store.policy.catalog, catalog)

        try store.updateConfiguration(.init(accountIds: [10]))
        XCTAssertFalse(store.policy.isNotificationFilteringUnavailable)
        XCTAssertFalse(store.policy.includes(accountId: 10, peerId: 42, effect: .notifications))
    }

    func testUnreadableCatalogBypassesFolderNotificationRuleAndRetainsChatListMembership() throws {
        let store = makeStore()
        let folder = FocusFolderIdentifier(accountId: 10, folderId: 1)
        let catalog = FocusFilterCatalog(folders: [.init(id: folder, title: "Work", peerIds: [42])])
        let configuration = FocusFilterConfiguration(accountIds: [10], folderIds: [folder], mode: .excludeSelected, effect: .both)
        try store.updateCatalog(catalog)
        try store.updateConfiguration(configuration)
        try Data("not json".utf8).write(to: directory.appendingPathComponent("catalog.json"), options: .atomic)

        store.reload()
        XCTAssertTrue(store.policy.includes(accountId: 10, peerId: 42, effect: .notifications))
        XCTAssertFalse(store.policy.includes(accountId: 10, peerId: 42, effect: .chatList))

        try store.updateConfiguration(.init(accountIds: [10], chatIds: [.init(accountId: 10, peerId: 42)], mode: .excludeSelected))
        XCTAssertFalse(store.policy.isNotificationFilteringUnavailable)
        XCTAssertFalse(store.policy.includes(accountId: 10, peerId: 42, effect: .notifications))

        try store.updateConfiguration(configuration)
        XCTAssertTrue(store.policy.isNotificationFilteringUnavailable)
        try store.updateCatalog(catalog)
        XCTAssertEqual(store.policy, FocusFilterPolicy(configuration: configuration, catalog: catalog))
        XCTAssertFalse(store.policy.includes(accountId: 10, peerId: 42, effect: .notifications))
    }

    func testFolderRuleWithoutInitialCatalogAllowsNotificationsUntilCatalogArrives() throws {
        let folder = FocusFolderIdentifier(accountId: 10, folderId: 1)
        let persistence = FocusFilterFilePersistence(directory: directory)
        try persistence.saveConfiguration(.init(accountIds: [10], folderIds: [folder], mode: .allowSelected))
        var readFailures: [Error] = []
        let store = makeStore { readFailures.append($0) }

        XCTAssertFalse(readFailures.isEmpty)
        XCTAssertTrue(store.policy.isNotificationFilteringUnavailable)
        XCTAssertTrue(store.policy.includes(accountId: 10, peerId: 42, effect: .notifications))

        try store.updateCatalog(.init())
        XCTAssertFalse(store.policy.isNotificationFilteringUnavailable)
        XCTAssertFalse(store.policy.includes(accountId: 10, peerId: 42, effect: .notifications))
    }
}

private final class PolicyRecorder {
    private let lock = NSLock()
    private var policies: [FocusFilterPolicy] = []

    var values: [FocusFilterPolicy] {
        lock.lock()
        defer { lock.unlock() }
        return policies
    }

    func append(_ policy: FocusFilterPolicy) {
        lock.lock()
        policies.append(policy)
        lock.unlock()
    }
}
