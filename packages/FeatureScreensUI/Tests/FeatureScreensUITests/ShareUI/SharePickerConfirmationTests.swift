import InputDataUI
import LoomCore
import Localization
import LoomApp
import XCTest
@testable import AppAnalytics
@testable import FeatureScreensUI

final class SharePickerConfirmationTests: XCTestCase {
    private var shown: [(spec: Value, closed: (() -> Void)?, reply: (Value) -> Void)] = [], previous = LoomAsk.presentProvider, owner = NSObject()
    override func setUp() {
        super.setUp(); FeatureScreensTestTheme.install()
        LoomAsk.presentProvider = { [unowned self] _, spec, _, _, _, _, closed, reply in shown.append((spec, closed, reply)) }
    }

    override func tearDown() { LoomAsk.presentProvider = previous; shown = []; super.tearDown() }

    private func confirm() -> (values: () -> [Bool], completed: () -> Bool) {
        let context = Analytics(clock: { 0 }).captureContext(owner: owner, privacy: .ordinary)
        let window = FeatureTestWindow(CGSize(width: 400, height: 300))
        var values: [Bool] = [], completed = false
        _ = sharePickerConfirmation(context: context, window: window, header: "Send to Group", information: "Send **2** messages?", ok: "Send").start(next: { values.append($0) }, completed: { completed = true })
        return ({ values }, { completed })
    }

    func testAlertDataAndSendCancelDismissOutcomes() throws {
        func answer(_ index: Int, _ button: String, dismissed: Bool = false) { shown[index].reply(LoomAsk.answer(button: button, checked: false, dismissed: dismissed)); shown[index].closed?() }
        let sent = confirm(), question = LoomAsk.bounded(try XCTUnwrap(shown.first?.spec))
        XCTAssertEqual(["title", "text", "ok", "cancel", "third", "option", "single", "destructive"].map { question[$0] }, ["Send to Group", "Send **2** messages?", "Send", nil, nil, nil, false, false])
        answer(0, "ok")
        XCTAssertTrue(sent.values() == [true] && sent.completed())
        let cancelled = confirm(); answer(1, "cancel")
        XCTAssertTrue(cancelled.values() == [false] && cancelled.completed())
        let dismissed = confirm(); answer(2, "cancel", dismissed: true); XCTAssertFalse(dismissed.completed())
        let turn = expectation(description: "next main-queue turn"); DispatchQueue.main.async { turn.fulfill() }; wait(for: [turn], timeout: 2)
        XCTAssertTrue(dismissed.values().isEmpty && dismissed.completed())
    }
}
