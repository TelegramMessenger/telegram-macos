import AppKit
import InputDataUI
import LoomAppKit
import LoomCore
import LoomUI
import SwiftSignalKit
import XCTest

final class LoomScreenReadinessTests: XCTestCase {
    private func makeScreen() throws -> LoomScreenController {
        UITestBootstrap.install()
        let document = Document(
            state: [StateSlot(name: "prefs", initial: .bool(false))],
            nodes: [Node(kind: .text, props: [Prop(.text, .constant(.string("Notifications")))])],
            meta: ["ready": .string("prefs"), "readyWithoutTimeout": .bool(true)]
        )
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        return try LoomScreenController(.binary(document.encoded()), environment: environment)
    }

    func testModalPresentsInTheTurnAfterReadinessUnlessClosed() throws {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for closes in [false, true] {
            let screen = try makeScreen(), modal = LoomScreenModal(screen)
            LoomScreens.present(modal, for: window, style: .sheet.animated(false))
            screen.set("prefs", .bool(true))
            screen.loomView?.updateNow()
            XCTAssertNil(screen.view.window)
            if closes { modal.modal?.dismiss(.noneDelayed(duration: 0)) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertEqual(screen.view.window == nil, closes)
            modal.modal?.dismiss(.noneDelayed(duration: 0))
        }
    }

    func testScreenCanWaitForDataBeyondTheDefaultTimeout() throws {
        let screen = try makeScreen()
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
