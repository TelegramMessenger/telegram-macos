import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

// Legacy behaviour (S-175):
// - Enable switch closes the picker and flips enabled; the editor, add row, max slider and stars switch show only while enabled (testEnabledScreenKeepsDraftWhileDisabled)
// - Add row opens the channel-reactions emoji picker anchored at the row title with the current selection checked (testPickerTogglesBuiltinCustomAndPaidReactions)
// - Picking an emoji toggles it in the live editor (channelReactions.toggle): removes its first occurrence when present, inserts it at the caret otherwise, as a typed edit that runs input; the picker's checked items follow every change (testPickerTogglesBuiltinCustomAndPaidReactions, testIgnoredEventsAndInputSync)
// - Typing in the editor updates the draft and the picker selection (testIgnoredEventsAndInputSync)
// - Paid reactions switch inserts the star at the start (0..<0) or removes it; only when paid reactions are supported (testPickerTogglesBuiltinCustomAndPaidReactions, testIgnoredEventsAndInputSync)
// - Max reactions slider sets maximum to index + 1 within 1...reactions_uniq_max (testEnabledScreenKeepsDraftWhileDisabled, testSaveHandlesCancellationErrorsAndSuccess)
// - Level-required warning when distinct custom reactions exceed the boost level from getChannelBoostStatus (testBoostWarningTracksDistinctCustomReactionsAndLateLevel)
// - "Create your own" link closes the picker, opens the stickers bot and closes the modal; the stars Learn More link opens externally (testLinksAndClosing)
// - Save (OK button / Return) calls updatePeerReactionSettings with .limited(selection) or .empty when disabled, maxReactionCount, starsAllowed (false when disabled) (testEnabledScreenKeepsDraftWhileDisabled, testBoostWarningTracksDistinctCustomReactionsAndLateLevel)
// - Save errors: boostRequired shows boost info, generic shows UnknownError; success shows the success toast and closes (testSaveHandlesCancellationErrorsAndSuccess)
// - No edits while a save is in flight; a cancelled save re-enables OK without a toast (testIgnoredEventsAndInputSync)
// - Close button and disappearing close the picker (testLinksAndClosing)
// - Analytics screen peer_info.reactions (Screen.init)
// - The editor is ReactionsRowItem (ReactionInputRow): 18 pt, only non-alphanumeric typing, in-app paste with unique(isPremium: true), custom emoji past the boost level at 0.5 opacity; it gets the boost level and the non-custom file IDs (builtin + paid) (testEditorIsTheReactionInput)

final class ChannelReactionsFlowTests: XCTestCase {
    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: Value...) {
            self.name = name
            self.args = args
        }

        init(name: String, args: [Value]) {
            self.name = name
            self.args = args
        }
    }

    private final class Screen {
        let runtime: LoomRuntime
        var calls: [Call] = []
        var toggleCalls: [Call] = []
        var boostUpdate: ((Value) -> Void)?
        var saved: LoomCall?
        var picked: LoomCall?

        init(enabled: Bool = true, supportsPaid: Bool = true, allowed: Value? = nil, catalogEmoji: String = "👍", paid: Bool = false) throws {
            var url = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { url.deleteLastPathComponent() }
            url.appendPathComponent("ChannelSettingsUI/Sources/ChannelSettingsUI/Loom/channel.reactions.loom")
            let source = try String(contentsOf: url, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let document = try Document(data: compiled.encoded())
            XCTAssertEqual(document.meta["returnKey"], .string("primary"))
            XCTAssertEqual(document.meta["buttonEnabled"], .string("canSave"))
            XCTAssertEqual(document.meta["analytics"], .string("peer_info.reactions"))
            runtime = LoomRuntime(document: document, initialState: [
                "allowed": allowed ?? (enabled ? .list([.record(["emoji": .string(catalogEmoji)])]) : "empty"),
                "paid": supportsPaid ? .bool(paid) : .null,
                "paidId": "90",
                "configuredLimit": 8,
            ], trust: .app)

            let actions = [
                "channelReactions.pick", "channelReactions.syncPicker", "channelReactions.closePicker",
                "channelReactions.openPackBot", "channelReactions.save", "channelReactions.showBoostInfo",
                "navigate.link", "ui.done", "ui.toast", "ui.info",
            ]
            for name in actions {
                libraries.implementAction(name) { [weak self] args, call in
                    self?.calls.append(Call(name: name, args: args))
                    if name == "channelReactions.save" { self?.saved = call }
                    if name == "channelReactions.pick" { self?.picked = call }
                }
            }
            libraries.implementSource("channelReactions.available") { _, call, update in
                if call.current.isNull {
                    update(.list([.record(["reaction": .record(["emoji": .string(catalogEmoji)]), "fileId": "10"]),
                                  .record(["reaction": "stars", "fileId": "80"])]))
                }
                return {}
            }
            libraries.implementSource("channelReactions.boostLevel") { [weak self] _, _, update in
                self?.boostUpdate = update
                update(.null)
                return { [weak self] in self?.boostUpdate = nil }
            }
            libraries.implementAction("channelReactions.toggle") { [weak self] args, call in
                self?.toggleCalls.append(Call(name: "channelReactions.toggle", args: args))
                let id = args[3]
                let emoji = args[4].text
                var runs = args[2].asList ?? []
                if let index = runs.firstIndex(where: { Self.fileId($0) == id }) {
                    runs.remove(at: index)
                } else {
                    let index = args[5].isTruthy ? 0 : runs.count
                    runs.insert(Self.entity(id.text, emoji: emoji), at: index)
                }
                let text = runs.map { run in
                    if case let .record(fields) = run { return fields["text"]?.text ?? "" }
                    return ""
                }.joined()
                call.send("input", [args[0], .string(text), .list(runs)])
            }

            runtime.adopt(libraries: libraries)
            runtime.activateSources()
            _ = runtime.flush()
        }

        static func entity(_ fileId: String, emoji: String) -> Value {
            .record(["type": .string("customEmoji"), "fileId": .string(fileId), "text": .string(emoji)])
        }

        private static func fileId(_ entity: Value) -> Value? {
            if case let .record(fields) = entity { return fields["fileId"] }
            return nil
        }

        func find(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(find(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        func containsText(_ text: String) -> Bool {
            func contains(_ element: Element) -> Bool {
                element.style.text == text || element.children.contains(where: contains)
            }
            return contains(runtime.root)
        }

        func send(_ name: String, _ args: Value...) {
            XCTAssertTrue(runtime.handle(name, args), name)
            _ = runtime.flush()
        }

        func setBoostLevel(_ level: Int) {
            boostUpdate?(.int(level))
            _ = runtime.flush()
        }

        func pick(_ id: String, emoji: String) throws {
            try reply(picked, event: "picked", [.string(id), .string(emoji)])
            drain()
        }

        func drain() {
            let delivered = XCTestExpectation(description: "drain")
            DispatchQueue.main.async { delivered.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 1), .completed)
            _ = runtime.flush()
        }

        func reply(_ status: String) throws {
            try reply(saved, event: "saved", [.string(status)])
        }

        private func reply(_ call: LoomCall?, event: String, _ args: [Value]) throws {
            try XCTUnwrap(call).send(event, args)
            let delivered = XCTestExpectation(description: event)
            DispatchQueue.main.async { delivered.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 1), .completed)
            _ = runtime.flush()
        }
    }

    func testInitialDraftUsesUTF16RangesAndPreservesEditsAcrossSourceReactivation() throws {
        let family = "👨‍👩‍👧‍👦"
        let allowed: Value = .list([.record(["emoji": "absent"]), .record(["emoji": .string(family)]),
                                    .record(["customId": "9007199254740993"]), .record(["customId": "9007199254740993"])])
        let screen = try Screen(allowed: allowed, catalogEmoji: family, paid: true)
        XCTAssertEqual(screen.runtime.value(of: "text"), .string("⭐" + family + "🤡🤡"))
        let expected: [Value] = [
            .record(["type": "customEmoji", "fileId": "90", "text": "⭐", "offset": 0, "length": 1]),
            .record(["type": "customEmoji", "fileId": "10", "text": .string(family), "offset": 1, "length": 11]),
            .record(["type": "customEmoji", "fileId": "9007199254740993", "text": "🤡", "offset": 12, "length": 2]),
            .record(["type": "customEmoji", "fileId": "9007199254740993", "text": "🤡", "offset": 14, "length": 2]),
        ]
        XCTAssertEqual(screen.runtime.value(of: "entities"), .list(expected))
        screen.send("input", "emojies", "⭐", .list([expected[0]]))
        screen.runtime.suspendSources()
        screen.runtime.activateSources()
        _ = screen.runtime.flush()
        XCTAssertEqual(screen.runtime.value(of: "text"), .string("⭐"))
        XCTAssertEqual(screen.runtime.value(of: "entities"), .list([expected[0]]))
    }

    func testEnabledScreenKeepsDraftWhileDisabled() throws {
        let screen = try Screen(enabled: false)
        XCTAssertNotNil(screen.find("enabled"))
        XCTAssertNil(screen.find("add"))
        XCTAssertNil(screen.find("max_limit"))
        XCTAssertNil(screen.find("stars_allowed"))
        try screen.tap("enabled")
        XCTAssertNotNil(screen.find("emojies"))
        XCTAssertNotNil(screen.find("max_limit"))
        XCTAssertNotNil(screen.find("stars_allowed"))
        screen.send("select", .string("max_limit"), .int(3))
        XCTAssertEqual(screen.runtime.value(of: "maximum"), .int(4))
        try screen.tap("enabled")
        XCTAssertNil(screen.find("emojies"))
        XCTAssertEqual(screen.runtime.value(of: "text"), .string("👍"))
        screen.send("primary")
        XCTAssertEqual(screen.calls, [
            Call("channelReactions.closePicker"), Call("channelReactions.closePicker"), Call("channelReactions.closePicker"),
            Call("channelReactions.save", .string("saved"), .bool(false), .list([]), .int(4), .bool(false)),
        ])
    }

    func testPickerTogglesBuiltinCustomAndPaidReactions() throws {
        let screen = try Screen()
        try screen.tap("add")
        XCTAssertEqual(screen.calls.last, Call("channelReactions.pick", .string("picked"), .string("add-title"), .list([.string("10")])))
        try screen.pick("10", emoji: "👍")
        try screen.pick("1234567890123456789", emoji: "🥳")
        try screen.pick("80", emoji: ".")
        XCTAssertEqual(screen.calls.last, Call("channelReactions.syncPicker", .list([.string("90"), .string("1234567890123456789")])))
        XCTAssertEqual(screen.runtime.value(of: "text"), .string("⭐🥳"))
        XCTAssertEqual(screen.toggleCalls.first?.args.first, .string("emojies"))
        XCTAssertEqual(screen.toggleCalls[1].args.suffix(3), [.string("1234567890123456789"), .string("🥳"), .bool(false)])
        XCTAssertEqual(screen.toggleCalls.last?.args.suffix(3), [.string("90"), .string("⭐"), .bool(true)])
        try screen.tap("stars_allowed")
        screen.drain()
        XCTAssertEqual(screen.toggleCalls.last?.args.suffix(3), [.string("90"), .string("⭐"), .bool(true)])
        XCTAssertEqual(screen.runtime.value(of: "text"), .string("🥳"))
        XCTAssertEqual(screen.calls.last, Call("channelReactions.syncPicker", .list([.string("1234567890123456789")])))
    }

    func testEditorIsTheReactionInput() throws {
        let screen = try Screen()
        let field = try XCTUnwrap(screen.find("emojies"))
        guard case let .record(options) = field.style.rich else { return XCTFail("emojies is not a rich field") }
        XCTAssertEqual(options["reactions"], .bool(true))
        XCTAssertEqual(options["transforms"], .bool(false))
        XCTAssertEqual(options["level"], .null)
        XCTAssertEqual(options["builtin"], .list([.string("10"), .string("80"), .string("90")]))
        screen.setBoostLevel(3)
        let updated = try XCTUnwrap(screen.find("emojies"))
        guard case let .record(levelled) = updated.style.rich else { return XCTFail("emojies is not a rich field") }
        XCTAssertEqual(levelled["level"], .int(3))
    }

    func testBoostWarningTracksDistinctCustomReactionsAndLateLevel() throws {
        let screen = try Screen()
        let runs = [
            Screen.entity("10", emoji: "👍"), Screen.entity("90", emoji: "⭐"),
            Screen.entity("21", emoji: "🤡"), Screen.entity("21", emoji: "🤡"), Screen.entity("22", emoji: "🥳"),
        ]
        screen.send("input", .string("emojies"), .string("👍⭐🤡🤡🥳"), .list(runs))
        XCTAssertFalse(screen.containsText("ChannelReactions.LevelRequired"))
        screen.setBoostLevel(1)
        XCTAssertTrue(screen.containsText("ChannelReactions.LevelRequired"))
        screen.setBoostLevel(2)
        XCTAssertFalse(screen.containsText("ChannelReactions.LevelRequired"))
        screen.send("primary")
        XCTAssertEqual(screen.calls.last, Call("channelReactions.save", .string("saved"), .bool(true), .list([.string("10"), .string("90"), .string("21"), .string("22")]), .null, .bool(true)))
    }

    func testSaveHandlesCancellationErrorsAndSuccess() throws {
        let screen = try Screen(supportsPaid: false)
        XCTAssertNil(screen.find("stars_allowed"))
        screen.send("select", .string("max_limit"), .int(8))
        XCTAssertEqual(screen.runtime.value(of: "maximum"), .null)
        screen.send("submit", .string("emojies"))
        XCTAssertEqual(screen.calls.last, Call("channelReactions.save", .string("saved"), .bool(true), .list([.string("10")]), .null, .null))
        XCTAssertEqual(screen.runtime.value(of: "canSave"), .bool(false))
        screen.send("primary")
        XCTAssertEqual(screen.calls.filter { $0.name == "channelReactions.save" }.count, 1)
        try screen.reply("cancelled")
        XCTAssertEqual(screen.runtime.value(of: "canSave"), .bool(true))
        screen.send("primary")
        try screen.reply("boostRequired")
        XCTAssertEqual(screen.calls.last, Call("channelReactions.showBoostInfo"))
        screen.send("primary")
        try screen.reply("failed")
        XCTAssertEqual(screen.calls.last, Call("ui.info", .string("UnknownError")))
        screen.send("primary")
        try screen.reply("saved")
        XCTAssertEqual(screen.calls.suffix(2), [Call("ui.toast", .string("ChannelReactions.Success")), Call("ui.done")])
        XCTAssertEqual(screen.runtime.value(of: "canSave"), .bool(true))
    }

    func testIgnoredEventsAndInputSync() throws {
        let screen = try Screen(supportsPaid: false)
        screen.send("input", .string("emojies"), .string("👍🥳"), .list([Screen.entity("10", emoji: "👍"), Screen.entity("21", emoji: "🥳")]))
        XCTAssertEqual(screen.runtime.value(of: "text"), .string("👍🥳"))
        XCTAssertEqual(screen.calls.last, Call("channelReactions.syncPicker", .list([.string("10"), .string("21")])))
        screen.send("toggle", .string("stars_allowed"))
        screen.send("picked", .string("90"), .string("⭐"))
        screen.send("picked", .string("80"), .string("⭐"))
        XCTAssertEqual(screen.runtime.value(of: "text"), .string("👍🥳"))
        XCTAssertTrue(screen.toggleCalls.isEmpty)

        screen.send("primary")
        let save = Call("channelReactions.save", .string("saved"), .bool(true), .list([.string("10"), .string("21")]), .null, .null)
        XCTAssertEqual(screen.calls.last, save)
        let count = screen.calls.count
        screen.send("toggle", .string("enabled"))
        screen.send("open", .string("add"))
        screen.send("picked", .string("22"), .string("🤡"))
        screen.send("select", .string("max_limit"), .int(2))
        screen.send("link", .string(""))
        screen.send("primary")
        XCTAssertEqual(screen.runtime.value(of: "enabled"), .bool(true))
        XCTAssertEqual(screen.runtime.value(of: "text"), .string("👍🥳"))
        XCTAssertEqual(screen.runtime.value(of: "maximum"), .null)
        XCTAssertEqual(screen.calls.count, count)
        try screen.reply("cancelled")
        XCTAssertEqual(screen.calls.last, save)
        XCTAssertEqual(screen.runtime.value(of: "canSave"), .bool(true))

        let disabled = try Screen(enabled: false)
        disabled.send("open", .string("add"))
        disabled.send("picked", .string("22"), .string("🤡"))
        disabled.send("toggle", .string("stars_allowed"))
        XCTAssertTrue(disabled.calls.isEmpty)
        XCTAssertTrue(disabled.toggleCalls.isEmpty)
    }

    func testLinksAndClosing() throws {
        let screen = try Screen()
        let terms = Value.string("https://telegram.org/tos/content-creator-rewards#2-3-subscriber-donations")
        screen.send("link", terms)
        XCTAssertEqual(screen.calls, [Call("navigate.link", terms)])
        screen.send("close")
        XCTAssertEqual(screen.calls.suffix(2), [Call("channelReactions.closePicker"), Call("ui.done")])
        screen.send("link", .string(""))
        XCTAssertEqual(screen.calls.suffix(3), [Call("channelReactions.closePicker"), Call("channelReactions.openPackBot"), Call("ui.done")])
    }
}
