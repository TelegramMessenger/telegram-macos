import AppKit
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import XCTest

final class LoomScreenReadinessTests: XCTestCase {
    func testScreenCanWaitForDataBeyondTheDefaultTimeout() throws {
        UITestBootstrap.install()
        let document = Document(
            state: [StateSlot(name: "prefs", initial: .bool(false))],
            nodes: [Node(kind: .text, props: [Prop(.text, .constant(.string("Notifications")))])],
            meta: ["ready": .string("prefs"), "readyWithoutTimeout": .bool(true)]
        )
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let screen = try LoomScreenController(.binary(document.encoded()), environment: environment)
        var ready = false
        let disposable = screen.ready.get().start(next: { ready = $0 })
        defer { disposable.dispose() }

        screen.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 300, height: 400))
        XCTAssertFalse(ready)
        let timeoutPassed = expectation(description: "Default readiness timeout passed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { timeoutPassed.fulfill() }
        wait(for: [timeoutPassed], timeout: 2.0)
        XCTAssertFalse(ready)

        screen.set("prefs", .bool(true))
        screen.loomView?.updateNow()
        XCTAssertTrue(ready)
    }
}
