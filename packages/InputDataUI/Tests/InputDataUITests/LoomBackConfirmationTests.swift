import XCTest
import Cocoa
import TGUIKit
@testable import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram
import LoomCompiler

final class LoomBackConfirmationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func screen(_ name: String, events: @escaping (String) -> Void) throws -> LoomScreenController {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let binary = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(name)
        let screen = try LoomScreenController(.binary(try LoomScreenBuild.binary(at: binary, profile: .telegram)), environment: environment)
        screen.onEvent = { name, _ in events(name) }
        return screen
    }

    func testOnBackRunsInsteadOfLeavingUntilTheScreenLeavesItself() throws {
        var events: [String] = []
        let screen = try screen("Fixtures/back.confirm.loomb") { events.append($0) }
        _ = screen.view
        XCTAssertTrue(screen.handlesBack)
        XCTAssertFalse(screen.supportSwipes, "swipe-back would pop before the screen can ask")
        XCTAssertFalse(screen.invokeNavigationBack(), "the bar back button, Escape and the navigation's back() run on back() instead of popping")
        XCTAssertEqual(events, ["asked"])

        var allowedWhileLeaving: Bool?
        screen.popFromStack = { [weak screen] in allowedWhileLeaving = screen?.invokeNavigationBack() }
        screen.leave()
        XCTAssertEqual(allowedWhileLeaving, true, "navigate.back / ui.done leave without asking again")
        XCTAssertEqual(events, ["asked"])
        XCTAssertFalse(screen.invokeNavigationBack(), "after leaving, the hook is armed again")
    }

    func testEscapeGoesToOnKeyOnPushedScreensOnly() throws {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementAction("ui.pass") { _, call in
            guard let view = call.origin as? NSView else { return }
            LoomScreenController.owner(of: view)?.passKey()
        }
        var events: [String] = []
        let pushed = try screen("Fixtures/escape.keys.loomb") { events.append($0) }
        pushed.libraries = libraries
        _ = pushed.view
        XCTAssertEqual(pushed.escapeKeyAction(), .invoked, "a handler that takes Escape keeps the screen")
        XCTAssertEqual(events, ["left"])
        XCTAssertEqual(pushed.escapeKeyAction(), .rejected, "ui.pass() lets the navigation pop as before")
        XCTAssertEqual(events, ["left"])

        let modal = try screen("Fixtures/escape.keys.loomb") { events.append($0) }
        modal.libraries = libraries
        modal.isModalScreen = true
        _ = modal.view
        XCTAssertEqual(modal.escapeKeyAction(), .rejected, "modal screens get Escape from their modal, not here")
        XCTAssertEqual(events, ["left"])
    }

    func testScreenCanPassBackKeysThroughWithoutChangingOtherBackActions() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let defaultDocument = Document(nodes: [Node(kind: .text)])
        let defaultScreen = try LoomScreenController(.binary(defaultDocument.encoded()), environment: environment)
        XCTAssertEqual(defaultScreen.backKeyAction(), .rejected)

        let passThroughDocument = Document(nodes: [Node(kind: .text)], meta: ["backKeyPassThrough": .bool(true)])
        let passThroughScreen = try LoomScreenController(.binary(passThroughDocument.encoded()), environment: environment)
        XCTAssertEqual(passThroughScreen.backKeyAction(), .invokeNext)
        XCTAssertEqual(passThroughScreen.escapeKeyAction(), .rejected)
        XCTAssertTrue(passThroughScreen.invokeNavigationBack())
        XCTAssertTrue(passThroughScreen.supportSwipes)
    }

    func testAScreenWithoutOnBackLeavesAsBefore() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let binary = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/InputDataUI/Loom/input.options.loomb")
        let screen = try LoomScreenController(.binary(try LoomScreenBuild.binary(at: binary, profile: .telegram)), environment: environment)
        XCTAssertFalse(screen.handlesBack)
        XCTAssertTrue(screen.invokeNavigationBack())
        XCTAssertTrue(screen.supportSwipes)
    }
}
