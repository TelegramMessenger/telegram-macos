import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class LockdownFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.lockdown.loom"), encoding: .utf8)
    }

    private func rule(_ id: String, _ supported: [String], _ current: String, _ defaultRule: String) -> Value {
        .record(["id": .string(id), "supported": .list(supported.map { .string($0) }), "rule": .string(current), "defaultRule": .string(defaultRule)])
    }

    private var restrictedPrivacy: Value {
        .record(["voiceCallsEveryone": .bool(false), "groupInvitationsEveryone": .bool(false), "nonContactChatsEverybody": .bool(false)])
    }

    func testSwitchRulesAndContactsGoThroughTheLockdownLibrary() throws {
        let source = try source()
        let libraries = LoomTelegramLibraries.registry()
        var state: [String: Value] = ["enabled": .bool(false), "rules": .list([rule("bots", ["allow", "ask", "never"], "ask", "allow"), rule("webEmbeds", ["allow", "never"], "allow", "allow")])]
        var pushState: ((Value) -> Void)?
        var pushPrivacy: ((Value) -> Void)?
        var calls: [String] = []
        libraries.implementSource("lockdown.state") { _, _, update in
            pushState = update
            update(.record(state))
            return {}
        }
        libraries.implementSource("lockdown.privacy") { _, _, update in
            pushPrivacy = update
            update(.null)
            return {}
        }
        libraries.implementAction("lockdown.setEnabled") { args, _ in calls.append("enabled \(args[0].isTruthy)") }
        libraries.implementAction("lockdown.setRule") { args, _ in calls.append("rule \(args[0].text) \(args[1].text)") }
        libraries.implementAction("lockdown.setContactsOnly") { args, _ in calls.append("contacts \(args[0].isTruthy)") }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "lockdown actions need app trust")

        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        func element(_ id: String) -> Element? {
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            return found
        }
        func tap(_ id: String) throws {
            let row = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            _ = runtime.flush()
        }
        XCTAssertNil(element("bots"), "rules show only while Lockdown Mode is on")
        XCTAssertNil(element("contactsOnly"))
        try tap("enabled")
        XCTAssertEqual(calls, ["enabled true"])

        state["enabled"] = .bool(true)
        pushState?(.record(state))
        _ = runtime.flush()
        XCTAssertNotNil(element("bots"))
        XCTAssertNotNil(element("webEmbeds"))
        XCTAssertNotNil(element("contactsOnly"))
        XCTAssertTrue(runtime.handle("select", [.string("bots"), .int(2)]))
        XCTAssertTrue(runtime.handle("select", [.string("webEmbeds"), .int(1)]))
        XCTAssertEqual(calls.suffix(2), ["rule bots never", "rule webEmbeds never"])

        calls = []
        try tap("contactsOnly")
        XCTAssertEqual(calls, [], "the contacts row waits for the privacy settings")
        pushPrivacy?(restrictedPrivacy)
        _ = runtime.flush()
        try tap("contactsOnly")
        try tap("enabled")
        XCTAssertEqual(calls, ["contacts false", "enabled false"])
    }

    func testLegacyEntriesOrderAndStates() throws {
        let categories: [(String, [String], Int)] = [
            ("nonContactChats", ["allow", "ask", "never"], 1),
            ("bots", ["allow", "ask", "never"], 0),
            ("media", ["allow", "ask", "never"], 2),
            ("automaticMedia", ["allow", "never"], 1),
            ("riskyFiles", ["allow", "ask", "never"], 1),
            ("links", ["allow", "ask", "never"], 0),
            ("miniApps", ["allow", "ask", "never"], 1),
            ("webEmbeds", ["allow", "never"], 0),
            ("webPayments", ["allow", "never"], 1),
            ("advancedWebFeatures", ["allow", "never"], 1),
            ("rareImageFormats", ["allow", "never"], 0),
            ("destructiveActions", ["allow", "ask", "never"], 2),
            ("assistant", ["allow", "ask", "never"], 1),
        ]
        let libraries = LoomTelegramLibraries.registry()
        var pushState: ((Value) -> Void)?
        var pushPrivacy: ((Value) -> Void)?
        let rules = categories.map { id, supported, selected in
            switch id {
            case "nonContactChats":
                return rule(id, supported, "unknown", "ask")
            case "bots":
                return rule(id, supported, "unknown", "unknown")
            default:
                return rule(id, supported, supported[selected], supported[0])
            }
        }
        libraries.implementSource("lockdown.state") { _, _, update in
            pushState = update
            update(.record(["enabled": .bool(false), "rules": .list(rules)]))
            return {}
        }
        libraries.implementSource("lockdown.privacy") { _, _, update in
            pushPrivacy = update
            update(.null)
            return {}
        }
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Lockdown.SettingsController.IntroTitle")
        XCTAssertEqual(doc.meta["backKeyPassThrough"], .bool(true))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        func rowIDs() -> [String] {
            var ids: [String] = []
            runtime.root.forEachDescendant { if !$0.style.id.isEmpty { ids.append($0.style.id) } }
            return ids
        }
        func nonSegmentTexts(_ root: Element) -> [String] {
            var out: [String] = []
            func visit(_ e: Element) {
                if e.kind == .fits { return }
                if e.kind == .text { out.append(e.style.text) }
                e.children.forEach(visit)
            }
            visit(root)
            return out
        }
        func find(_ id: String) -> Element? {
            var found: Element?
            runtime.root.forEachDescendant { if found == nil && $0.style.id == id { found = $0 } }
            return found
        }

        XCTAssertEqual(rowIDs(), ["enabled"])
        XCTAssertEqual(nonSegmentTexts(runtime.root), [
            "Lockdown.SettingsController.IntroTitle",
            "Lockdown.Settings.Footer",
        ])

        pushState?(.record(["enabled": .bool(true), "rules": .list(rules)]))
        _ = runtime.flush()

        XCTAssertEqual(rowIDs(), ["enabled"] + categories.map(\.0) + ["contactsOnly"])
        XCTAssertEqual(nonSegmentTexts(runtime.root), [
            "Lockdown.SettingsController.IntroTitle",
            "Lockdown.Settings.Footer",
            "Lockdown.Settings.Rules",
            "Lockdown.Settings.RulesFooter",
            "Lockdown.SettingsController.ContactsTitle",
            "Lockdown.SettingsController.ContactsText",
        ])

        for (id, supported, selected) in categories {
            let row = try XCTUnwrap(find(id), id)
            let branch = try XCTUnwrap(row.children.first, id)
            var branchTexts: [String] = []
            var segments: Element?
            branch.forEachDescendant {
                if $0.kind == .text { branchTexts.append($0.style.text) }
                if $0.kind == .segments { segments = $0 }
            }
            XCTAssertEqual(branchTexts, [
                "Lockdown.Settings.Category.\(id)",
                "Lockdown.Settings.Category.\(id).Subtitle",
            ])
            let control = try XCTUnwrap(segments, id)
            XCTAssertEqual(control.style.steps, .list(supported.map { .string("Lockdown.Settings.Rule.\($0)") }))
            XCTAssertEqual(control.style.value, Double(selected))
        }

        let loadingContacts = try XCTUnwrap(find("contactsOnly"))
        XCTAssertTrue(loadingContacts.style.disabled)
        var loadingKinds: [NodeKind] = []
        loadingContacts.forEachDescendant { if $0.kind == .spinner || $0.kind == .toggle { loadingKinds.append($0.kind) } }
        XCTAssertEqual(loadingKinds, [.spinner])

        pushPrivacy?(restrictedPrivacy)
        _ = runtime.flush()
        let loadedContacts = try XCTUnwrap(find("contactsOnly"))
        XCTAssertFalse(loadedContacts.style.disabled)
        var loadedToggle: Element?
        loadedContacts.forEachDescendant { if $0.kind == .toggle { loadedToggle = $0 } }
        XCTAssertEqual(try XCTUnwrap(loadedToggle).style.value, 1)
    }
}
