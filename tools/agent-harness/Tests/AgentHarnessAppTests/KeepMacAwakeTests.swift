import IOKit.pwr_mgt
import XCTest
@testable import AgentHarnessApp

@MainActor
final class KeepMacAwakeTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private var client: TestPowerAssertionClient!
    private var messages: [String] = []

    override func setUp() {
        super.setUp()
        suite = "KeepMacAwakeTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        client = TestPowerAssertionClient()
        messages = []
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        client = nil
        super.tearDown()
    }

    private func keeper() -> KeepMacAwake {
        return KeepMacAwake(defaults: defaults, client: client, log: { [weak self] in self?.messages.append($0) })
    }

    func testDefaultsToOffWithoutCreatingAnAssertion() {
        let awake = keeper()
        awake.refresh()
        XCTAssertFalse(awake.isEnabled)
        XCTAssertEqual(client.created, 0)
        XCTAssertTrue(client.live.isEmpty)
    }

    func testOnHoldsOneAssertionAcrossRepeatedRefreshes() {
        let awake = keeper()
        awake.setEnabled(true)
        awake.setEnabled(true)
        for _ in 0..<10 {
            awake.refresh()
        }
        XCTAssertTrue(awake.isEnabled)
        XCTAssertEqual(client.created, 1)
        XCTAssertEqual(client.live.count, 1)
        XCTAssertTrue(client.reasons.first?.contains("Dictator") == true)
        XCTAssertTrue(defaults.bool(forKey: KeepMacAwake.key))
    }

    func testOffReleasesTheAssertionAndPersistsTheChoice() {
        let awake = keeper()
        awake.setEnabled(true)
        awake.setEnabled(false)
        awake.refresh()
        XCTAssertFalse(awake.isEnabled)
        XCTAssertEqual(client.released, [1])
        XCTAssertTrue(client.live.isEmpty)
        XCTAssertFalse(defaults.bool(forKey: KeepMacAwake.key))
        XCTAssertTrue(messages.contains("keep Mac awake: on"))
        XCTAssertTrue(messages.contains("keep Mac awake: off"))
    }

    func testRepeatedTogglesNeverLeakOrHoldMoreThanOneAssertion() {
        let awake = keeper()
        for _ in 0..<100 {
            awake.setEnabled(true)
            awake.setEnabled(true)
            awake.refresh()
            awake.setEnabled(false)
            awake.setEnabled(false)
        }
        XCTAssertEqual(client.created, 100)
        XCTAssertEqual(client.released.count, 100)
        XCTAssertEqual(client.maximumLive, 1)
        XCTAssertTrue(client.live.isEmpty)
    }

    func testQuitReleasesWithoutChangingTheSavedChoiceOrReacquiring() {
        let awake = keeper()
        awake.setEnabled(true)
        awake.stop()
        awake.stop()
        awake.refresh()
        awake.setEnabled(true)
        XCTAssertEqual(client.released, [1])
        XCTAssertEqual(client.created, 1)
        XCTAssertTrue(client.live.isEmpty)
        XCTAssertTrue(defaults.bool(forKey: KeepMacAwake.key))
    }

    func testDeinitReleasesTheAssertion() {
        var awake: KeepMacAwake? = keeper()
        weak let weakAwake = awake
        awake?.setEnabled(true)
        awake = nil
        XCTAssertNil(weakAwake)
        XCTAssertEqual(client.released, [1])
        XCTAssertTrue(client.live.isEmpty)
    }

    func testPersistedChoiceIsAppliedImmediatelyAtLaunch() {
        let first = keeper()
        first.setEnabled(true)
        first.stop()
        let launched = keeper()
        XCTAssertTrue(launched.isEnabled)
        XCTAssertEqual(client.created, 2)
        XCTAssertEqual(client.live.count, 1)
        XCTAssertEqual(client.maximumLive, 1)
    }

    func testLostAssertionIsRecreatedOnce() {
        let awake = keeper()
        awake.setEnabled(true)
        client.live.remove(1)
        awake.refresh()
        awake.refresh()
        XCTAssertEqual(client.created, 2)
        XCTAssertEqual(client.live, [2])
        XCTAssertEqual(client.maximumLive, 1)
        XCTAssertTrue(messages.contains { $0.contains("lost") })
    }

    func testMissingAssertionWithBadArgumentIsRecreated() {
        let awake = keeper()
        awake.setEnabled(true)
        client.live.remove(1)
        client.missingStatus = kIOReturnBadArgument
        awake.refresh()
        XCTAssertEqual(client.live, [2])
        XCTAssertEqual(client.maximumLive, 1)
    }

    func testInactiveAssertionIsReleasedBeforeItIsRecreated() {
        let awake = keeper()
        awake.setEnabled(true)
        client.inactive.insert(1)
        awake.refresh()
        XCTAssertEqual(client.released, [1])
        XCTAssertEqual(client.live, [2])
        XCTAssertEqual(client.maximumLive, 1)
    }

    func testCreationFailureIsLoggedAndRetried() {
        let awake = keeper()
        client.createStatus = kIOReturnError
        awake.setEnabled(true)
        XCTAssertTrue(client.live.isEmpty)
        XCTAssertTrue(awake.isEnabled)
        XCTAssertTrue(defaults.bool(forKey: KeepMacAwake.key))
        XCTAssertTrue(messages.contains { $0.contains("create") && $0.contains("failed") && $0.contains("\(kIOReturnError)") })
        client.createStatus = kIOReturnSuccess
        awake.refresh()
        XCTAssertEqual(client.live.count, 1)
    }

    func testReleaseFailureIsLoggedAndRetriedWhileOff() {
        let awake = keeper()
        awake.setEnabled(true)
        client.releaseStatus = kIOReturnError
        awake.setEnabled(false)
        XCTAssertEqual(client.live, [1])
        XCTAssertTrue(messages.contains { $0.contains("release") && $0.contains("failed") && $0.contains("\(kIOReturnError)") })
        client.releaseStatus = kIOReturnSuccess
        awake.refresh()
        XCTAssertTrue(client.live.isEmpty)
    }

    func testFailedReleaseCannotCreateASecondAssertion() {
        let awake = keeper()
        awake.setEnabled(true)
        client.inactive.insert(1)
        client.releaseStatus = kIOReturnError
        awake.refresh()
        awake.setEnabled(false)
        awake.setEnabled(true)
        XCTAssertEqual(client.created, 1)
        XCTAssertEqual(client.live, [1])
        client.releaseStatus = kIOReturnSuccess
        awake.refresh()
        XCTAssertEqual(client.live, [2])
        XCTAssertEqual(client.maximumLive, 1)
    }

    func testQuitReleaseFailureCanRetryWithoutReacquiring() {
        let awake = keeper()
        awake.setEnabled(true)
        client.releaseStatus = kIOReturnError
        awake.stop()
        client.releaseStatus = kIOReturnSuccess
        awake.refresh()
        XCTAssertTrue(client.live.isEmpty)
        XCTAssertEqual(client.created, 1)
    }
}

private final class TestPowerAssertionClient: PowerAssertionClient {
    var live: Set<IOPMAssertionID> = []
    var inactive: Set<IOPMAssertionID> = []
    var created = 0
    var maximumLive = 0
    var released: [IOPMAssertionID] = []
    var reasons: [String] = []
    var createStatus = kIOReturnSuccess
    var releaseStatus = kIOReturnSuccess
    var missingStatus = kIOReturnNotFound

    func create(reason: String) -> (status: IOReturn, id: IOPMAssertionID) {
        reasons.append(reason)
        guard createStatus == kIOReturnSuccess else { return (createStatus, 0) }
        created += 1
        let id = IOPMAssertionID(created)
        live.insert(id)
        maximumLive = max(maximumLive, live.count)
        return (kIOReturnSuccess, id)
    }

    func isActive(_ id: IOPMAssertionID) -> Bool {
        return live.contains(id) && !inactive.contains(id)
    }

    func release(_ id: IOPMAssertionID) -> IOReturn {
        guard releaseStatus == kIOReturnSuccess else { return releaseStatus }
        guard live.remove(id) != nil else { return missingStatus }
        released.append(id)
        return kIOReturnSuccess
    }
}
