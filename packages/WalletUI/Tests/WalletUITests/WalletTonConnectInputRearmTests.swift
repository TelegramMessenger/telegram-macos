import XCTest
import Foundation
import InputDataUI
import LoomCore
import LoomUI
@testable import WalletUI

@available(macOS 10.15, *)
final class WalletTonConnectInputRearmTests: WalletUITestCase {
    override func setUp() {
        super.setUp()
        WalletTestTheme.install()
    }

    private func connectionPage() throws -> LoomScreenController {
        let environment = walletLoomEnvironment(LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
        return try LoomScreenController(XCTUnwrap(LoomScreenRegistry.entry("wallet.tonconnect")).source, environment: environment)
    }

    func testReturningFromTheConfirmationPageRearmsTheInputDelay() throws {
        let root = try connectionPage()
        let modal = LoomScreenModal(root, size: CGSize(width: 400, height: 300))
        var rearms = 0
        root.onEvent = { event, _ in if event == "rearm" { rearms += 1 } }
        _ = modal.view
        modal.viewWillAppear(false)
        modal.viewDidAppear(false)
        XCTAssertEqual(rearms, 1)

        let child = try XCTUnwrap(LoomScreens.page("wallet.tonconnect.preview", from: root, state: ["data": .record(["ready": true])]))
        let appeared = expectation(description: "Preview page appeared")
        var fulfilled = false
        let poll = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in
            if !fulfilled, modal.currentPage === child {
                fulfilled = true
                appeared.fulfill()
            }
        }
        modal.push(child, animated: false)
        wait(for: [appeared], timeout: 2)
        poll.invalidate()
        XCTAssertTrue(modal.currentPage === child)
        XCTAssertEqual(rearms, 1, "showing the preview page does not touch the gate")

        modal.pop(animated: false)
        XCTAssertTrue(modal.currentPage === root)
        XCTAssertEqual(rearms, 2, "back to the root re-arms the delay like beta's didAppear")
    }

    func testPopWithoutAPushedPageDoesNotRearm() throws {
        let root = try connectionPage()
        let modal = LoomScreenModal(root, size: CGSize(width: 400, height: 300))
        var rearms = 0
        root.onEvent = { event, _ in if event == "rearm" { rearms += 1 } }
        _ = modal.view
        modal.pop(animated: false)
        XCTAssertEqual(rearms, 0)
    }

    func testGateLocksAgainWhenRearmedAfterItOpened() {
        var gate = WalletTonConnectInputGate()
        gate.appear(now: 10, delay: 0.75)
        XCTAssertTrue(gate.allowsInput(now: 11))
        gate.appear(now: 11, delay: 0.75)
        XCTAssertFalse(gate.allowsInput(now: 11.5))
        XCTAssertTrue(gate.allowsInput(now: 11.75))
    }
}
