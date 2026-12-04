import XCTest
@testable import PasscodeUI

final class ColdStartLockModelTests: XCTestCase {
    private final class Fixture {
        var time: CFTimeInterval = 0
        var scheduled: [(at: CFTimeInterval, action: () -> Void)] = []
        var events: [ColdStartLockModel.Event] = []
        var changes = 0
        var values: [String] = []
        lazy var model: ColdStartLockModel = {
            let model = ColdStartLockModel(clock: { [unowned self] in self.time }, schedule: { [unowned self] delay, action in
                self.scheduled.append((self.time + delay, action))
            })
            model.onEvent = { [unowned self] in self.events.append($0) }
            model.onChange = { [unowned self] in self.changes += 1 }
            model.onValue = { [unowned self] in self.values.append($0) }
            return model
        }()

        func advance(to time: CFTimeInterval) {
            self.time = time
            let due = scheduled.filter { $0.at <= time }
            scheduled.removeAll { $0.at <= time }
            due.forEach { $0.action() }
        }
    }

    func testARejectKeepsTheSpinnerForOneSecondThenShakes() {
        let fixture = Fixture()
        fixture.model.setVerifying(true, animated: true)
        fixture.advance(to: 0.3)
        fixture.model.rejectPasscode()
        XCTAssertTrue(fixture.model.isVerifying)
        XCTAssertEqual(fixture.events, [])
        XCTAssertEqual(fixture.scheduled.first?.at ?? 0, 1.0, accuracy: 0.0001)
        fixture.advance(to: 0.99)
        XCTAssertEqual(fixture.events, [])
        fixture.advance(to: 1.0)
        XCTAssertFalse(fixture.model.isVerifying)
        XCTAssertEqual(fixture.events, [.rejected])
    }

    func testARejectAfterTheHoldShakesAtOnce() {
        let fixture = Fixture()
        fixture.model.setVerifying(true, animated: true)
        fixture.advance(to: 2)
        fixture.model.rejectPasscode()
        XCTAssertFalse(fixture.model.isVerifying)
        XCTAssertEqual(fixture.events, [.rejected])
        XCTAssertTrue(fixture.scheduled.isEmpty)
    }

    func testARejectWithoutACheckShakesAtOnce() {
        let fixture = Fixture()
        fixture.model.rejectPasscode()
        XCTAssertEqual(fixture.events, [.rejected])
        XCTAssertTrue(fixture.scheduled.isEmpty)
    }

    func testANewCheckDropsAPendingReject() {
        let fixture = Fixture()
        fixture.model.setVerifying(true, animated: true)
        fixture.model.rejectPasscode()
        fixture.model.setVerifying(false, animated: false)
        fixture.model.setVerifying(true, animated: true)
        fixture.advance(to: 5)
        XCTAssertTrue(fixture.model.isVerifying)
        XCTAssertEqual(fixture.events, [])
    }

    func testSubmitsAreIgnoredWhileACheckRuns() {
        let fixture = Fixture()
        fixture.model.submit("1")
        fixture.model.setVerifying(true, animated: true)
        fixture.model.submit("2")
        fixture.model.setVerifying(false, animated: false)
        fixture.model.submit("3")
        XCTAssertEqual(fixture.values, ["1", "3"])
    }

    func testTheRecoveryPanelOffersOnlyAHandledRetryAndRunsActionsByIndex() {
        let fixture = Fixture()
        var ran: [String] = []
        fixture.model.setVerifying(true, animated: true)
        fixture.model.showRecovery(text: "Unavailable", retryTitle: "Try Again", retry: { ran.append("retry") }, actions: [(title: "Reset", action: { ran.append("reset") }), (title: "Quit", action: { ran.append("quit") })])
        XCTAssertFalse(fixture.model.isVerifying)
        XCTAssertTrue(fixture.model.isShowingRecovery)
        XCTAssertEqual(fixture.model.recoveryText, "Unavailable")
        XCTAssertEqual(fixture.model.visibleRetryTitle, "Try Again")
        XCTAssertEqual(fixture.model.actions.map { $0.title }, ["Reset", "Quit"])
        fixture.model.runRetry()
        fixture.model.runAction(at: 1)
        fixture.model.runAction(at: 0)
        fixture.model.runAction(at: 2)
        fixture.model.runAction(at: -1)
        XCTAssertEqual(ran, ["retry", "quit", "reset"])

        fixture.model.showRecovery(text: "Missing", retryTitle: nil, retry: nil, actions: [(title: "Reset", action: { ran.append("reset") })])
        XCTAssertNil(fixture.model.visibleRetryTitle)
        fixture.model.runRetry()
        XCTAssertEqual(ran, ["retry", "quit", "reset"])
    }

    func testClosingTheRecoveryPanelClearsTheFieldOnce() {
        let fixture = Fixture()
        fixture.model.hideRecovery()
        XCTAssertEqual(fixture.events, [])
        fixture.model.showRecovery(text: "Opening", retryTitle: nil, retry: nil)
        fixture.model.hideRecovery()
        fixture.model.hideRecovery()
        XCTAssertFalse(fixture.model.isShowingRecovery)
        XCTAssertTrue(fixture.model.actions.isEmpty)
        XCTAssertEqual(fixture.events, [.cleared])
    }

    func testFocusAndLogOutVisibilityReachTheScreen() {
        let fixture = Fixture()
        var logouts = 0
        fixture.model.logoutImpl = { logouts += 1 }
        fixture.model.focusInput()
        XCTAssertEqual(fixture.events, [.focus])
        let before = fixture.changes
        fixture.model.isLogoutVisible = false
        XCTAssertFalse(fixture.model.isLogoutVisible)
        XCTAssertEqual(fixture.changes, before + 1)
        fixture.model.logoutImpl()
        XCTAssertEqual(logouts, 1)
        XCTAssertEqual(ColdStartLockModel.Event.rejected.rawValue, "lockRejected")
        XCTAssertEqual(ColdStartLockModel.Event.focus.rawValue, "lockFocus")
        XCTAssertEqual(ColdStartLockModel.Event.cleared.rawValue, "lockCleared")
    }
}
