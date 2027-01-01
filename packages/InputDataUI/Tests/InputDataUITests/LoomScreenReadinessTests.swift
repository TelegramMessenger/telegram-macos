@testable import InputDataUI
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
        return try LoomScreenController(.binary(document.encoded()), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
    }

    func testModalPresentsInTheTurnAfterReadinessUnlessClosed() throws {
        UITestBootstrap.install()
        let previous = Platform.current
        if Platform.isHeadless { Platform.install(Platform.headless(input: DesktopInput(host: HeadlessInputHost()))) }
        defer { Platform.install(previous) }
        let window = UITestBootstrap.window(800, 600), provider = LoomAsk.presentProvider
        func takes(_ point: CGPoint) -> Bool { UITestBootstrap.event(.mouseDown, in: window, at: point).loomEvent.map { window.router.pointer($0, blocksSwipe: { false }) } == true }
        var covered: [Bool] = []
        defer { LoomAsk.presentProvider = provider; window.close() }
        for closes in [false, true] {
            let screen = try makeScreen(), modal = LoomScreenModal(screen), place = window.pointerLocation
            LoomScreens.present(modal, for: window, style: .sheet.animated(false))
            XCTAssertTrue(takes(place) && !takes(CGPoint(x: place.x + 30, y: place.y)))
            LoomAsk.presentProvider = { _, _, _, _, _, _, _, _ in covered.append(screen.view.window != nil) }
            if !closes { LoomAppUI.infoAbove("late", for: window) }
            screen.set("prefs", .bool(true))
            screen.platformView?.updateNow()
            XCTAssertNil(screen.view.window)
            if closes { modal.modal?.dismiss(.noneDelayed(duration: 0)) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertTrue((screen.view.window == nil) == closes && !takes(place))
            if !closes { LoomAppUI.infoAbove("ready", for: window); RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            XCTAssertEqual(covered, [true, true])
            modal.modal?.dismiss(.noneDelayed(duration: 0))
        }
        let waiting = LoomScreenModal(try makeScreen()), place = window.pointerLocation
        LoomScreens.present(waiting, for: window, style: .sheet.animated(false))
        RunLoop.main.run(until: Date().addingTimeInterval(2.2))
        XCTAssertTrue(waiting.view.window == nil && !takes(place))
        waiting.modal?.dismiss(.noneDelayed(duration: 0))
    }

    private func shownModal() throws -> (window: Window, modal: LoomScreenModal) {
        let modal = LoomScreenModal(try makeScreen()), window = UITestBootstrap.window(800, 600)
        modal.screen.set("prefs", .bool(true))
        LoomScreens.present(modal, for: window, style: .sheet.animated(false))
        return (window, modal)
    }

    #if os(macOS)
    func testAClickBesideAModalAfterAKeyPressClosesIt() throws {
        let (window, modal) = try shownModal()
        defer { window.close() }
        NSApp.postEvent(try XCTUnwrap(UITestBootstrap.event(.keyDown, in: window, key: .Space, " ").native()), atStart: true)
        XCTAssertNotNil(NSApp.nextEvent(matching: .keyDown, until: nil, inMode: .default, dequeue: true))
        XCTAssertEqual(NSApp.currentEvent?.type, .keyDown)
        let box = try XCTUnwrap(modal.modal)
        _ = modal.modalPerform("background", [], in: box)
        XCTAssertTrue(box.isClosing)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    }
    #else
    func testSecondClickOfADoubleClickDoesNotCloseTheBoxItOpened() throws {
        UITestBootstrap.install()
        let previous = Platform.current, host = HeadlessInputHost()
        Platform.install(Platform.headless(input: DesktopInput(host: host)))
        defer { Platform.install(previous) }
        let (window, modal) = try shownModal()
        defer { window.close() }
        modal.screen.platformView?.updateNow()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let box = try XCTUnwrap(modal.modal)
        func clickBeside(_ count: Int) {
            host.currentEvent = DesktopInputEvent(typeMask: PlatformEventKind.mouseUp.mask, kind: .mouseUp, hostWindow: window, clickCount: count, location: .zero)
            _ = modal.modalPerform("background", [], in: box)
        }
        clickBeside(2)
        XCTAssertFalse(box.isClosing)
        clickBeside(1)
        XCTAssertTrue(box.isClosing)
    }
    #endif

    func testScreenCanWaitForDataBeyondTheDefaultTimeout() throws {
        let screen = try makeScreen()
        var ready = false
        let disposable = screen.ready.get().start(next: { ready = $0 })
        defer { disposable.dispose() }
        screen.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 300, height: 400))
        XCTAssertFalse(ready)
        RunLoop.main.run(until: Date().addingTimeInterval(1.1))
        XCTAssertFalse(ready)
        screen.set("prefs", .bool(true))
        screen.platformView?.updateNow()
        XCTAssertTrue(ready)
    }
}
