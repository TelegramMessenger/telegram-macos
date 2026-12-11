import Foundation
import LoomCompiler
@testable import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class PluginEditedCopyFlowTests: XCTestCase {
    private final class Sink: LoomRuntimeDelegate {
        var events: [String] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            events.append(([name] + args.map(\.text)).joined(separator: ":"))
        }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private final class Screen {
        let runtime: LoomRuntime
        let sink = Sink()

        init(_ id: String, state: [String: Value]) throws {
            var folder = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { folder.deleteLastPathComponent() }
            folder.appendPathComponent("LoomPlugins/Sources/LoomPlugins/Loom", isDirectory: true)
            let source = try String(contentsOf: folder.appendingPathComponent(id + ".loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            var menus: [[Value]] = []
            libraries.implementAction("ui.menu") { args, _ in menus.append(args.dropFirst().first?.asList ?? []) }
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                    modules: LoomModules.fileResolver(root: folder))
            runtime = LoomRuntime(document: try Document(data: compiled.encoded()), initialState: state, libraries: libraries, trust: .app)
            runtime.delegate = sink
            _ = runtime.flush()
            self.menuSource = { menus }
        }

        private var menuSource: () -> [[Value]] = { [] }

        func menu(_ id: String) throws -> [String] {
            try tap("more:\(id)")
            let items = try XCTUnwrap(menuSource().last, "no menu for \(id)")
            return items.map { item in
                guard case let .record(fields) = item else { return "?" }
                if fields["separator"]?.isTruthy == true { return "-" }
                let title = fields["title"]?.text ?? ""
                return fields["destructive"]?.isTruthy == true ? title + "!" : title
            }
        }

        func pick(_ action: String, _ id: String) {
            _ = runtime.handle("pluginMenu", [.list([.string(action), .string(id)])])
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? { find(id, in: runtime.root) }

        private func find(_ id: String, in root: Element) -> Element? {
            if root.style.id == id { return root }
            return root.children.lazy.compactMap { self.find(id, in: $0) }.first
        }

        func text(_ id: String) -> String? {
            guard let element = element(id) else { return nil }
            if element.kind == .text { return element.style.text }
            var out: [String] = []
            func visit(_ element: Element) {
                if element.kind == .text { out.append(element.style.text) }
                element.children.forEach(visit)
            }
            visit(element)
            return out.joined(separator: " ")
        }

        func tap(_ id: String) throws {
            let target = try XCTUnwrap(element(id), "missing element \(id)")
            let action = try XCTUnwrap(target.style.onTap, "element \(id) has no tap handler")
            runtime.perform(action: action, on: target)
            _ = runtime.flush()
        }
    }

    private let id = "org.example.timer"

    private func plugin(modified: Bool, editable: Bool = true, update: String = "", dismissed: Bool = false) -> Value {
        .record([
            "id": .string(id), "name": .string("Timer"), "initial": .string("T"), "icon": .string(""),
            "publisher": .string("Publisher: Example · Version 1.0.0"), "signer": .string("Signed by Telegram · 1a2b"),
            "places": .string(""), "enabled": .bool(true), "notice": .string(""), "origin": .string(""), "undoable": .bool(false),
            "editable": .bool(editable), "modified": .bool(modified),
            "editedFrom": .string(modified ? "Edited copy of version 1.0.0 · Signed by Telegram · 1a2b" : ""),
            "pendingUpdate": .string(update), "updateDismissed": .bool(dismissed),
            "granted": .string("Granted permissions: Read messages"), "grants": .list([]), "requiredExplanation": .string(""),
            "pages": .list([]), "opens": .string("")
        ])
    }

    func testAnInstalledPluginOffersEditInLoomDeveloperAndNoRestore() throws {
        let screen = try Screen("plugin.settings", state: ["plugins": .list([plugin(modified: false)])])
        XCTAssertNil(screen.element("modified:\(id)"))
        XCTAssertNil(screen.element("editedFrom:\(id)"))
        XCTAssertNil(screen.element("details:\(id)"))
        XCTAssertNil(screen.element("remove:\(id)"))
        XCTAssertEqual(try screen.menu(id), ["Plugins.Details", "Plugins.EditInDeveloper", "-", "Plugins.Uninstall!"])
        screen.pick("edit", id)
        screen.pick("details", id)
        screen.pick("remove", id)
        XCTAssertEqual(screen.sink.events, ["edit:\(id)", "details:\(id)", "remove:\(id)"])

        let hidden = try Screen("plugin.settings", state: ["plugins": .list([plugin(modified: false, editable: false)])])
        XCTAssertEqual(try hidden.menu(id), ["Plugins.Details", "-", "Plugins.Uninstall!"])
    }

    func testTheCardKeepsOnlyOpenBelowItsHeader() throws {
        var openable = plugin(modified: false)
        if case var .record(fields) = openable { fields["opens"] = .string("page"); openable = .record(fields) }
        let screen = try Screen("plugin.settings", state: ["plugins": .list([openable])])
        XCTAssertEqual(screen.text("open:\(id)"), "Plugins.Open")
        try screen.tap("open:\(id)")
        XCTAssertEqual(screen.sink.events, ["open:\(id)"])
        let closed = try Screen("plugin.settings", state: ["plugins": .list([plugin(modified: false)])])
        XCTAssertNil(closed.element("open:\(id)"))
    }

    func testTheCreatedCopyIsMarkedModifiedAndOffersRestore() throws {
        let screen = try Screen("plugin.settings", state: ["plugins": .list([plugin(modified: true)])])
        XCTAssertEqual(screen.text("modified:\(id)"), "Plugins.Modified")
        XCTAssertEqual(screen.text("editedFrom:\(id)"), "Edited copy of version 1.0.0 · Signed by Telegram · 1a2b")
        XCTAssertNil(screen.element("copyUpdate:\(id)"))
        XCTAssertEqual(try screen.menu(id), ["Plugins.Details", "Plugins.EditInDeveloper", "Plugins.Restore", "-", "Plugins.Uninstall!"])
        screen.pick("restore", id)
        screen.pick("edit", id)
        XCTAssertEqual(screen.sink.events, ["restore:\(id)", "edit:\(id)"])

        let details = try Screen("plugin.details", state: ["selected": plugin(modified: true)])
        XCTAssertEqual(details.text("modified:\(id)"), "Plugins.Modified")
        try details.tap("restore:\(id)")
        XCTAssertEqual(details.sink.events, ["restore:\(id)"])
    }

    func testAPublisherUpdateShowsTheKeptEditsNoticeWithItsThreeActions() throws {
        let notice = "Timer 1.1.0 is available; your edited copy is kept."
        let screen = try Screen("plugin.settings", state: ["plugins": .list([plugin(modified: true, update: notice)])])
        XCTAssertEqual(screen.text("copyUpdate:\(id)"), notice)
        XCTAssertEqual(try screen.menu(id), ["Plugins.Details", "Plugins.ShowChanges", "Plugins.UseUpdate", "Plugins.KeepEditing",
                                             "Plugins.EditInDeveloper", "Plugins.Restore", "-", "Plugins.Uninstall!"])
        screen.pick("showChanges", id)
        screen.pick("useUpdate", id)
        screen.pick("keepEditing", id)
        XCTAssertEqual(screen.sink.events, ["showChanges:\(id)", "useUpdate:\(id)", "keepEditing:\(id)"])

        let dismissed = try Screen("plugin.settings", state: ["plugins": .list([plugin(modified: true, update: notice, dismissed: true)])])
        XCTAssertNil(dismissed.element("copyUpdate:\(id)"))
        XCTAssertTrue(try dismissed.menu(id).contains("Plugins.Restore"))
        let details = try Screen("plugin.details", state: ["selected": plugin(modified: true, update: notice, dismissed: true)])
        XCTAssertEqual(details.text("copyUpdate:\(id)"), notice)
    }

    func testTheUpdateNotificationSheetOffersChangesSwitchAndKeepEditing() throws {
        let sheet = try Screen("plugin.copyUpdate", state: [
            "heading": .string("Timer has an update; your edited copy is kept"),
            "detail": .string("Version 1.1.0 is ready.")
        ])
        XCTAssertEqual(sheet.runtime.document.meta["titleState"]?.asString, "heading")
        XCTAssertEqual(sheet.runtime.value(of: "heading")?.asString, "Timer has an update; your edited copy is kept")
        XCTAssertEqual(sheet.text("detail"), "Version 1.1.0 is ready.")
        XCTAssertEqual(sheet.runtime.document.meta["button"]?.asString, "Plugins.UseUpdate")
        XCTAssertNil(sheet.element("switch"), "Use New Version is the modal's pinned button")
        try sheet.tap("changes")
        XCTAssertTrue(sheet.runtime.handle("primary"))
        try sheet.tap("keep")
        XCTAssertEqual(sheet.sink.events, ["changes", "switch", "keep"])
    }
}
