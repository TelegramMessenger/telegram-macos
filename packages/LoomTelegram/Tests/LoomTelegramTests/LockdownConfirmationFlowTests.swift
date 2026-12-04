import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram
import LoomUI

final class LockdownConfirmationFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "1. Opens with the caller's title (17 pt bold) and information (13 pt, selectable, scrollable within a 24–150 pt viewport), the bundled LockdownWarning animation above them (56 pt top gap instead when the resource is missing), the slide-to-confirm control (its accessibility label is the caller's action, held by the library) and a glass close button; headerless 370 pt modal on the card background, sized to its content: testOpensWithCallerTextWarningSliderAndClose",
        "2. The slider reaching the end (drag, scroll or arrows + Return) starts the dissolve once: the sheet stops being closable (no outside click, Escape swallowed) and lockdownConfirm.dissolve runs: testSliderConfirmStartsDissolveOnceAndLocksTheSheet",
        "3. While dissolving, a second confirm, the close button, Escape/outside click (close) and Return do nothing: testEverythingIsIgnoredWhileDissolving",
        "4. When the dissolve finishes the sheet closes and the caller gets true once (the library closes it without animation before answering, as legacy): testDissolveFinishedAnswersTrueOnce",
        "5. The close button answers false once and closes (the library stops the particles and closes before answering, as legacy finish(false)): testCloseButtonAnswersFalse",
        "6. Escape and an outside click reach close() through the modal and answer false: testEscapeAnswersFalse",
        "7. Return presses the slider (it confirms only when the arrows already moved it to the end), through meta returnKey: testReturnPressesTheSlider",
        "8. Closing the sheet any other way (window closed, closeAllModals) answers false once, stops the particles and cancels a running dissolve: library side, LockdownConfirmationSession.closed (onClose) and deinit, not reachable from LoomTests",
        "9. The capability is app-only: testCapabilitiesRequireAppTrust",
        "10. The slider is the first responder when the sheet opens (arrow keys reach it): library side, LockdownConfirmationSession.focus from the modal factory's onAppear, not reachable from LoomTests",
        "11. The warning animation plays once, or shows one frame under Reduce Motion: library side, LockdownConfirmationWarningControl, not reachable from LoomTests",
        "12. Without a Loom environment the caller gets false at once instead of a sheet: library side, confirmLockdownAction calls the session's onClose, not reachable from LoomTests",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("AlertsUI/Sources/AlertsUI/Loom/alerts.lockdown_confirm.loom"), encoding: .utf8)
    }

    private final class Harness {
        var calls: [String] = []
        var results: [Value] = []
        var pendingDissolve: (() -> Void)?
        let document: Document
        let runtime: LoomRuntime

        init(_ test: LockdownConfirmationFlowTests, state: [String: Value] = [:]) throws {
            let libraries = LoomTelegramLibraries.registry()
            var box: Harness?
            libraries.implementAction("lockdownConfirm.dissolve") { args, call in
                let event = args[0].text
                box?.calls.append("dissolve:\(event)")
                box?.pendingDissolve = { call.send(event, []) }
            }
            libraries.implementAction("lockdownConfirm.press") { _, _ in
                box?.calls.append("press")
            }
            libraries.implementAction("ui.done") { args, _ in
                let value = args.first ?? .null
                box?.results.append(value)
                box?.calls.append("ui.done:\(value.text)")
            }
            document = try LoomCompiler.compile(try test.source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            runtime = LoomRuntime(document: document, initialState: state, libraries: libraries, trust: .app)
            box = self
            runtime.activateSources()
            _ = runtime.flush()
        }

        func find(_ id: String) -> Element? {
            var found: Element?
            func walk(_ e: Element) {
                if found != nil { return }
                if e.style.id == id { found = e; return }
                e.children.forEach(walk)
            }
            walk(runtime.root)
            return found
        }

        func texts(in id: String) -> [String] {
            var out: [String] = []
            func walk(_ e: Element) {
                if e.kind == .text { out.append(e.style.text) }
                e.children.forEach(walk)
            }
            find(id).map(walk)
            return out
        }

        func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
            guard let el = find(id), let action = el.style.onTap else {
                XCTFail("no tappable \(id)", file: file, line: line)
                return
            }
            runtime.perform(action: action, on: el)
            drain()
        }

        func confirmSlider(file: StaticString = #filePath, line: UInt = #line) {
            guard let el = find("slider"), let action = el.style.onChange else {
                XCTFail("slider has no onChange", file: file, line: line)
                return
            }
            runtime.perform(action: action, on: el, arguments: [.bool(true)])
            drain()
        }

        func send(_ name: String, _ args: [Value] = []) {
            _ = runtime.handle(name, args)
            drain()
        }

        func finishDissolve() {
            pendingDissolve?()
            pendingDissolve = nil
            drain()
        }

        func drain() {
            var drained = false
            DispatchQueue.main.async { drained = true }
            while !drained {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
            }
            _ = runtime.flush()
        }

        func state(_ name: String) -> Value { runtime.value(of: name) ?? .null }
    }

    private func make(hasWarning: Bool = true) throws -> Harness {
        try Harness(self, state: [
            "title": .string("Disable Lockdown Mode?"),
            "information": .string("Media, links and files go back to your normal settings."),
            "hasWarning": .bool(hasWarning),
        ])
    }

    func testOpensWithCallerTextWarningSliderAndClose() throws {
        XCTAssertEqual(Self.legacyBehaviour.count, 12)
        let h = try make()
        XCTAssertEqual(h.document.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(h.document.meta["width"]?.asDouble, 370)
        XCTAssertEqual(h.document.meta["header"], .bool(false))
        XCTAssertEqual(h.document.meta["modalBackground"]?.asString, "card")
        XCTAssertEqual(h.find("information")?.style.minHeight, 24)
        XCTAssertEqual(h.document.meta["closable"]?.asString, "open")
        XCTAssertEqual(h.document.meta["returnKey"]?.asString, "press")
        XCTAssertEqual(h.texts(in: "title"), ["Disable Lockdown Mode?"])
        XCTAssertEqual(h.texts(in: "information"), ["Media, links and files go back to your normal settings."])
        XCTAssertEqual(h.find("warning")?.style.image, "lockdownConfirm:warning")
        XCTAssertEqual(h.find("slider")?.style.image, "lockdownConfirm:slider")
        XCTAssertNotNil(h.find("close")?.style.onTap)
        XCTAssertTrue(h.state("open").isTruthy)
        XCTAssertFalse(h.state("destroying").isTruthy)
        XCTAssertTrue(h.calls.isEmpty)

        let bare = try make(hasWarning: false)
        XCTAssertNil(bare.find("warning"))
        XCTAssertEqual(bare.find("slider")?.style.image, "lockdownConfirm:slider")
    }

    func testInformationScrollsInsideThePanelWithoutMovingTheControls() throws {
        let short = try make()
        let long = try Harness(self, state: [
            "title": .string("Disable Lockdown Mode?"),
            "information": .string(String(repeating: "Media, links and files\n", count: 20)),
            "informationHeight": .int(150),
        ])
        let layout = LayoutEngine(measurer: TextSystem(theme: .light))
        for harness in [short, long] {
            layout.layout(harness.runtime.root, in: CGSize(width: 370, height: CGFloat.infinity))
        }

        let shortViewport = try XCTUnwrap(short.find("informationViewport"))
        let longViewport = try XCTUnwrap(long.find("informationViewport"))
        let viewportGrowth = longViewport.frame.height - shortViewport.frame.height
        XCTAssertEqual(shortViewport.frame.height, 24)
        XCTAssertEqual(longViewport.frame.height, 150)
        XCTAssertEqual(longViewport.kind, .scroll)
        XCTAssertEqual(shortViewport.contentSize.height, shortViewport.frame.height)
        XCTAssertGreaterThan(longViewport.contentSize.height, longViewport.frame.height)
        XCTAssertTrue(try XCTUnwrap(long.find("information")).style.selectable)

        let shortSlider = try XCTUnwrap(short.find("slider"))
        let longSlider = try XCTUnwrap(long.find("slider"))
        XCTAssertEqual(longSlider.frame.minY, shortSlider.frame.minY + viewportGrowth)
        XCTAssertEqual(try XCTUnwrap(long.find("close")).frame, try XCTUnwrap(short.find("close")).frame)
        XCTAssertEqual(long.runtime.root.frame.height, short.runtime.root.frame.height + viewportGrowth)
    }

    func testSliderConfirmStartsDissolveOnceAndLocksTheSheet() throws {
        let h = try make()
        h.confirmSlider()
        XCTAssertTrue(h.state("destroying").isTruthy)
        XCTAssertFalse(h.state("open").isTruthy)
        XCTAssertEqual(h.calls, ["dissolve:dissolved"])
        XCTAssertTrue(h.results.isEmpty)
    }

    func testEverythingIsIgnoredWhileDissolving() throws {
        let h = try make()
        h.confirmSlider()
        h.confirmSlider()
        h.tap("close")
        h.send("close")
        h.send("press")
        XCTAssertEqual(h.calls, ["dissolve:dissolved"])
        XCTAssertTrue(h.results.isEmpty)
        XCTAssertFalse(h.state("open").isTruthy)
    }

    func testDissolveFinishedAnswersTrueOnce() throws {
        let h = try make()
        h.confirmSlider()
        h.finishDissolve()
        XCTAssertEqual(h.results, [.bool(true)])
        XCTAssertEqual(h.calls, ["dissolve:dissolved", "ui.done:true"])
        XCTAssertTrue(h.state("finished").isTruthy)
        h.send("dissolved")
        h.tap("close")
        h.send("close")
        h.send("press")
        XCTAssertEqual(h.results, [.bool(true)])
        XCTAssertEqual(h.calls, ["dissolve:dissolved", "ui.done:true"])
    }

    func testCloseButtonAnswersFalse() throws {
        let h = try make()
        h.tap("close")
        XCTAssertEqual(h.results, [.bool(false)])
        XCTAssertEqual(h.calls, ["ui.done:false"])
        XCTAssertTrue(h.state("open").isTruthy)
        h.tap("close")
        h.send("close")
        h.confirmSlider()
        h.send("press")
        XCTAssertEqual(h.results, [.bool(false)])
        XCTAssertEqual(h.calls, ["ui.done:false"])
    }

    func testEscapeAnswersFalse() throws {
        let h = try make()
        h.send("close")
        XCTAssertEqual(h.results, [.bool(false)])
        XCTAssertEqual(h.calls, ["ui.done:false"])
    }

    func testReturnPressesTheSlider() throws {
        let h = try make()
        h.send("press")
        XCTAssertEqual(h.calls, ["press"])
        XCTAssertTrue(h.results.isEmpty)
        XCTAssertFalse(h.state("destroying").isTruthy)
    }

    func testCapabilitiesRequireAppTrust() throws {
        let src = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(src, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
        let declared = Set(LoomTelegramLibraries.lockdownConfirm.functions.map { $0.name })
        XCTAssertEqual(declared, ["lockdownConfirm.dissolve", "lockdownConfirm.press"])
        XCTAssertTrue(LoomTelegramLibraries.lockdownConfirm.functions.allSatisfy { $0.access == .app })
    }
}
