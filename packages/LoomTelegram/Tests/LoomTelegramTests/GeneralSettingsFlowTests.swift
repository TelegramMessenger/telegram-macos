import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class GeneralSettingsFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.general.loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).map { $0.style.id }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    private static func state(predict: Bool = true, assistant: Bool = false, forceTouch: String = "reply", sending: String = "enter") -> Value {
        var fields: [String: Value] = ["ready": .bool(true), "predictEmoji": .bool(predict), "showAssistant": .bool(assistant), "forceTouch": .string(forceTouch), "sending": .string(sending), "liteMode": .bool(true)]
        for key in ["spellWhileTyping", "spellGrammar", "spellAuto", "emojiReplacements", "bigEmoji", "contactsTab", "callsTab", "statusBar", "previewChats", "rtf", "largePhotos", "profileId"] {
            fields[key] = .bool(false)
        }
        return .record(fields)
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        var menu: (items: [LoomMenuItem], pick: (Value) -> Void)?
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("generalSettings.state") { [unowned self] _, _, update in
                self.push = update
                return { self.push = nil }
            }
            for name in ["toggle", "setForceTouch", "setSending", "open"] {
                libraries.implementAction("generalSettings." + name) { [unowned self] args, _ in
                    self.calls.append(([name] + args.map { $0.text }).joined(separator: " "))
                }
            }
            libraries.implementAction("ui.menu") { [unowned self] args, call in
                self.menu = (LoomMenuItem.parse(args[1]), { value in call.send(args[0].text, [value]) })
            }
        }
    }

    private func runtime(_ h: Harness) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["commandBackKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        let runtime = LoomRuntime(document: doc, initialState: [:], libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func pump(_ runtime: LoomRuntime) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testRowsFollowTheSettings() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state())
        XCTAssertEqual(ids(runtime), ["liteMode", "spellWhileTyping", "spellGrammar", "spellAuto", "emojiReplacements", "bigEmoji", "contactsTab", "callsTab", "statusBar", "previewChats", "shortcuts", "rtf", "largePhotos", "forceClick", "sendWith", "calls", "profileId", "plugins"])
        h.push?(Self.state(predict: false, assistant: true))
        let all = ids(runtime)
        XCTAssertTrue(all.contains("predictEmoji"))
        XCTAssertFalse(all.contains("contactsTab"))
    }

    func testActions() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state())
        for id in ["liteMode", "spellGrammar", "callsTab", "shortcuts", "rtf"] {
            try tap(runtime, id)
        }
        try tap(runtime, "forceClick")
        let forceMenu = try XCTUnwrap(h.menu)
        XCTAssertEqual(forceMenu.items.map(\.reply), [.string("reply"), .string("edit"), .string("forward"), .string("react")])
        XCTAssertEqual(forceMenu.items.map(\.checked), [true, false, false, false])
        forceMenu.pick(.string("react"))
        pump(runtime)
        try tap(runtime, "sendWith")
        let sendMenu = try XCTUnwrap(h.menu)
        XCTAssertEqual(sendMenu.items.map(\.reply), [.string("enter"), .string("cmdEnter")])
        XCTAssertEqual(sendMenu.items.map(\.checked), [true, false])
        sendMenu.pick(.string("cmdEnter"))
        pump(runtime)
        for id in ["calls", "profileId", "plugins"] {
            try tap(runtime, id)
        }
        pump(runtime)
        XCTAssertEqual(h.calls, ["open liteMode", "toggle spellGrammar", "toggle callsTab", "open shortcuts", "toggle rtf", "setForceTouch react", "setSending cmdEnter", "open calls", "toggle profileId", "open plugins"])
    }
}
