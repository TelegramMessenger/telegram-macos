import AppKit
import InputDataUI
import Localization
import LoomAppKit; import Colors; import LoomUI
import SwiftSignalKit
import XCTest
@testable import AppAnalytics
@testable import FeatureScreensUI

final class SharePickerConfirmationTests: XCTestCase {
    private struct Shown { let data: ModalAlertData; let completion: (ModalAlertResult) -> Void; let cancel: () -> Void; let onDeinit: (() -> Void)? }
    private var shown: [Shown] = [], previous = AlertsLoomScreens.environment, owner = NSObject()
    override func setUp() {
        super.setUp(); FeatureScreensTestTheme.install()
        AlertsLoomScreens.environment = { _ in LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) } }
        LoomScreenRegistry.registerScreen("alerts.modal", bundle: .main) { [unowned self] _, args in
            self.shown.append(Shown(data: args.native("data")!, completion: args.native("completion")!, cancel: args.native("cancel")!, onDeinit: args.native("onDeinit"))); return nil
        }
    }

    override func tearDown() { AlertsLoomScreens.environment = previous; LoomScreenRegistry.unregister("alerts.modal"); AlertsLoomScreens.register(); shown = []; super.tearDown() }

    private func confirm() -> (values: () -> [Bool], completed: () -> Bool) {
        let context = Analytics(clock: { 0 }).captureContext(owner: owner, privacy: .ordinary)
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        var values: [Bool] = [], completed = false
        _ = sharePickerConfirmation(context: context, window: window, header: "Send to Group", information: "Send **2** messages?", ok: "Send").start(next: { values.append($0) }, completed: { completed = true })
        return ({ values }, { completed })
    }

    func testAlertDataAndSendCancelDismissOutcomes() throws {
        let sent = confirm(), data = try XCTUnwrap(shown.first?.data)
        XCTAssertTrue(data.title == "Send to Group" && data.info == "Send **2** messages?" && data.ok == "Send" && data.mode == .confirm(text: translate(key: "Alert.Cancel", []), isThird: false) && data.options.isEmpty && !data.isDestructive)
        shown[0].completion(ModalAlertResult()); shown[0].onDeinit?()
        XCTAssertTrue(sent.values() == [true] && sent.completed())
        let cancelled = confirm(); shown[1].cancel(); shown[1].onDeinit?()
        XCTAssertTrue(cancelled.values() == [false] && cancelled.completed())
        let dismissed = confirm(); shown[2].onDeinit?(); XCTAssertFalse(dismissed.completed())
        let turn = expectation(description: "next main-queue turn"); DispatchQueue.main.async { turn.fulfill() }; wait(for: [turn], timeout: 2)
        XCTAssertTrue(dismissed.values().isEmpty && dismissed.completed())
    }
}
