import XCTest
import Cocoa
import InputDataUI
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
@testable import WalletUI

@available(macOS 10.15, *)
final class WalletTonConnectInputRearmTests: WalletUITestCase {
    override func setUp() {
        super.setUp()
        WalletTestTheme.install()
    }

    private func page(_ title: String) throws -> LoomScreenController {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let document = try LoomCompiler.compile("title \"\(title)\"\nScreen { Text(\"Page\") }", prelude: LoomPrelude.telegram)
        return try LoomScreenController(.binary(document.encoded()), environment: environment)
    }

    func testReturningFromTheConfirmationPageRearmsTheInputDelay() throws {
        let root = try page("Root")
        let modal = WalletTonConnectLoomModalController(root, size: NSMakeSize(400, 300))
        var rearms = 0
        modal.onRootAppear = { rearms += 1 }
        _ = modal.view
        modal.viewWillAppear(false)
        modal.viewDidAppear(false)
        XCTAssertEqual(rearms, 1)

        let child = try page("Confirm Action")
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
        let root = try page("Root")
        let modal = WalletTonConnectLoomModalController(root, size: NSMakeSize(400, 300))
        var rearms = 0
        modal.onRootAppear = { rearms += 1 }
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
