import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import LoomAppKit; import Colors
import XCTest
@testable import CallsUI

final class CallNoticesTests: XCTestCase {
    private var reply: ((Value) -> Void)?
    private var asked: [Value] = []

    override class func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func libraries() -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementAsync("ui.ask") { [weak self] args, call in
            call.waiveTimeout()
            self?.asked.append(args.first ?? .null)
            self?.reply = { call.reply($0) }
        }
        libraries.implementAction("ui.done") { args, call in
            (call.origin as? NSView).flatMap(LoomScreenController.owner(of:))?.finish(args.first ?? .null)
        }
        return libraries
    }

    private func makeWindow() -> Window {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        return window
    }

    private func spin(until done: () -> Bool) {
        let limit = Date().addingTimeInterval(3)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    private let arguments: [Value] = ["call", "voiceChat", "Alex", "Design"]

    func testReplacingACallReportsTheAnswerOnceAndThenCloses() {
        for (answer, expected) in [(true, Value.bool(true)), (false, Value.bool(false))] {
            let window = makeWindow()
            var events: [String] = []
            CallNotices.show("replaceCall", arguments, environment: environment, libraries: libraries(), for: window, onResult: { events.append("\($0 == expected)") }, onClose: { events.append("closed") })
            spin { reply != nil }
            XCTAssertEqual(events, [])
            reply?(.record(["ok": .bool(answer), "button": .string(answer ? "ok" : "cancel")]))
            reply = nil
            spin { events.contains("closed") }
            XCTAssertEqual(events, ["true", "closed"])
            window.close()
        }
        XCTAssertEqual(asked.count, 2)
    }

    func testAWindowThatClosesOrAMissingEnvironmentCountsAsRefused() {
        let window = makeWindow()
        var results: [Value] = []
        var closes = 0
        CallNotices.show("replaceCall", arguments, environment: environment, libraries: libraries(), for: window, onResult: { results.append($0) }, onClose: { closes += 1 })
        spin { reply != nil }
        window.close()
        XCTAssertEqual(closes, 1)
        reply?(.record(["ok": true]))
        XCTAssertEqual(results, [])
        XCTAssertEqual(closes, 1)
        CallNotices.show("replaceCall", arguments, environment: nil, for: makeWindow(), onResult: { results.append($0) }, onClose: { closes += 1 })
        XCTAssertEqual(results, [])
        XCTAssertEqual(closes, 2)
    }
}
