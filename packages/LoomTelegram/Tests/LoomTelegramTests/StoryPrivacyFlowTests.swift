import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StoryPrivacyFlowTests: XCTestCase {
    private final class Calls {
        var items: [(String, [Value])] = []
        var loaded = true

        func arguments(_ name: String) -> [[Value]] {
            items.filter { $0.0 == name }.map { $0.1 }
        }
    }

    private func screen(_ calls: Calls, mode: String, selected: String = "everyone", batchCaptions: [Value] = []) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom/stories.privacy.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("storyPrivacy.saved") { _, _, update in
            if calls.loaded {
                update(.record(["preferences": .record([
                    "selected": .string(selected), "sendAs": .string("self"), "pin": .bool(true), "forwardingDisabled": .bool(false),
                    "audiences": .record(["everyone": .list([.string("hidden")]), "contacts": .list([]), "friends": .list([]), "selected": .list([])]),
                ])]))
            }
            return {}
        }
        libraries.implementSource("storyPrivacy.account") { _, _, update in
            update(.record([
                "self": .string("self"),
                "senders": .list([
                    .record(["id": .string("self"), "title": .string("My account"), "avatar": .string("peer:self")]),
                    .record(["id": .string("channel"), "title": .string("My channel"), "avatar": .string("peer:channel")]),
                ]),
                "friends": .list([.record(["id": "hidden", "name": .null]), .record(["id": "alice", "name": "Alice"])]),
                "hidden": .record(["hidden": .bool(true)]), "blocked": .list(["alice", "hidden"]), "captionLimit": .int(4),
            ]))
            return {}
        }
        libraries.implementSource("storyPrivacy.names") { _, _, update in
            update(.record(["alice": .string("Alice"), "hidden": .string("Hidden")]))
            return {}
        }
        libraries.implementSource("storyPrivacy.albums") { args, _, update in
            let id = args[0].text
            update(id.isEmpty ? .record([:]) : .record([
                "peer": .string(id), "items": .list([.record(["id": .string(id + ".album"), "title": .string("Favorites")])]),
            ]))
            return {}
        }
        for action in ["storyPrivacy.persist", "storyPrivacy.chooseSender", "storyPrivacy.checkSender", "storyPrivacy.openBoost",
                       "storyPrivacy.pick", "storyPrivacy.loadBlocked", "storyPrivacy.saveList", "storyPrivacy.emoji",
                       "storyPrivacy.submit", "storyPrivacy.cancel", "ui.info", "ui.toast", "ui.done", "navigate.premium"] {
            libraries.implementAction(action) { args, _ in calls.items.append((action, args)) }
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["width"], .int(380))
        XCTAssertEqual(doc.meta["ready"], .string("ready"))
        XCTAssertNil(doc.meta["modalTopInset"])
        let runtime = LoomRuntime(document: doc, initialState: ["mode": .string(mode), "batchCaptions": .list(batchCaptions)], libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.handle("appear")
        _ = runtime.flush()
        return runtime
    }

    private func row(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func find(_ node: Element) -> Element? {
            if node.style.id == id { return node }
            return node.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(row(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        _ = runtime.flush()
    }

    private func send(_ runtime: LoomRuntime, _ event: String, _ values: [Value] = []) {
        XCTAssertTrue(runtime.handle(event, values), event)
        _ = runtime.flush()
    }

    private func field(_ value: Value?, _ key: String) -> Value? {
        guard case let .record(fields)? = value else { return nil }
        return fields[key]
    }

    func testSettingsSelectsAndEditsAudienceWithoutChangingPostingDefaults() throws {
        let calls = Calls()
        let runtime = try screen(calls, mode: "settings", selected: "contacts")
        XCTAssertEqual(runtime.value(of: "header"), .string("StoryPrivacy.Title.Privacy"))
        XCTAssertNil(row(runtime, "sender"))
        XCTAssertNil(row(runtime, "pin"))
        try tap(runtime, "everyone")
        XCTAssertEqual(field(runtime.value(of: "privacy"), "selected"), .string("everyone"))
        XCTAssertTrue(calls.arguments("storyPrivacy.pick").isEmpty)
        try tap(runtime, "everyone")
        XCTAssertEqual(calls.arguments("storyPrivacy.pick"), [[.string("peoplePicked"), .string("StoryPrivacy.Select.Title.Contacts"), .list([])]])
        send(runtime, "peoplePicked", [.list([.string("alice")])])
        XCTAssertEqual(field(runtime.value(of: "audiences"), "everyone"), .list([.string("alice"), .string("hidden")]))
        send(runtime, "primary")
        let submission = try XCTUnwrap(calls.arguments("storyPrivacy.submit").first)
        XCTAssertEqual(field(submission[1], "selected"), .string("everyone"))
        XCTAssertEqual(field(field(submission[1], "audiences"), "everyone"), .list([.string("alice"), .string("hidden")]))
        send(runtime, "submitted", [.string("failed")])
        XCTAssertEqual(calls.arguments("ui.info"), [[.string("UnknownError")]])
        send(runtime, "primary")
        send(runtime, "submitted", [.string("ok")])
        XCTAssertEqual(calls.arguments("ui.toast"), [[.string("StoryPrivacy.Save.Privacy")]])
        XCTAssertEqual(calls.arguments("ui.done"), [[.bool(false)]])
        XCTAssertTrue(calls.arguments("storyPrivacy.persist").isEmpty)
    }

    func testCloseFriendsAndBlockListKeepHiddenPeopleAndUnlockAfterCancellation() throws {
        let calls = Calls()
        let runtime = try screen(calls, mode: "settings")
        try tap(runtime, "edit.friends")
        XCTAssertEqual(calls.arguments("storyPrivacy.pick").last?.last, .list([.string("alice")]))
        send(runtime, "primary")
        XCTAssertTrue(calls.arguments("storyPrivacy.submit").isEmpty)
        send(runtime, "peoplePicked", [.list([])])
        XCTAssertEqual(calls.arguments("storyPrivacy.saveList"), [[.string("listSaved"), .string("friends"), .list([.string("hidden")])]])
        send(runtime, "listSaved", [.string("ok")])
        send(runtime, "link", [.string("select_people")])
        XCTAssertEqual(calls.arguments("storyPrivacy.loadBlocked"), [[.string("blockedLoaded")]])
        send(runtime, "blockedLoaded", [.list([.string("alice"), .string("hidden")]), .bool(false)])
        XCTAssertEqual(calls.arguments("storyPrivacy.pick").last, [.string("peoplePicked"), .string("StoryPrivacy.Select.HideFrom"), .list([.string("alice")])])
        send(runtime, "peoplePicked", [.null])
        XCTAssertEqual(runtime.value(of: "pending"), .string(""))
        send(runtime, "link", [.string("select_people")])
        send(runtime, "blockedLoaded", [.list([.string("hidden")]), .bool(false)])
        send(runtime, "peoplePicked", [.list([.string("alice")])])
        XCTAssertEqual(calls.arguments("storyPrivacy.saveList").last, [.string("listSaved"), .string("blocked"), .list([.string("alice"), .string("hidden")])])
        send(runtime, "listSaved", [.string("failed")])
        XCTAssertEqual(calls.arguments("ui.info"), [[.string("UnknownError")]])
        send(runtime, "close")
        XCTAssertEqual(calls.arguments("storyPrivacy.cancel"), [[]])
        XCTAssertEqual(calls.arguments("ui.done"), [[.bool(false)]])
    }

    func testCreateSwitchesPostingIdentityAndUsesOnlyTheNewPeersAlbums() throws {
        let calls = Calls()
        let runtime = try screen(calls, mode: "create")
        XCTAssertEqual(runtime.value(of: "header"), .string("Story.PrivacyModalController.ShareStory"))
        try tap(runtime, "album.self.album")
        try tap(runtime, "sender")
        XCTAssertEqual(calls.arguments("storyPrivacy.chooseSender"), [[.string("senderPicked"), .string("self")]])
        send(runtime, "senderPicked", [.string("channel")])
        XCTAssertEqual(calls.arguments("storyPrivacy.checkSender"), [[.string("senderChecked"), .string("channel")]])
        send(runtime, "senderChecked", [.string("channel"), .string("boost")])
        XCTAssertEqual(calls.arguments("storyPrivacy.openBoost"), [[.string("channel")]])
        XCTAssertNotNil(row(runtime, "everyone"))
        send(runtime, "senderPicked", [.string("channel")])
        send(runtime, "senderChecked", [.string("channel"), .string("available")])
        XCTAssertNil(row(runtime, "everyone"))
        XCTAssertNil(row(runtime, "album.self.album"))
        XCTAssertEqual(runtime.value(of: "pickedAlbums"), .list([]))
        try tap(runtime, "album.channel.album")
        try tap(runtime, "screenshots")
        try tap(runtime, "pin")
        XCTAssertNil(row(runtime, "album.channel.album"))
        try tap(runtime, "pin")
        send(runtime, "primary")
        send(runtime, "primary")
        let submission = try XCTUnwrap(calls.arguments("storyPrivacy.submit").first)
        XCTAssertEqual(calls.arguments("storyPrivacy.submit").count, 1)
        XCTAssertEqual(field(submission[1], "sendAs"), .string("channel"))
        XCTAssertEqual(field(submission[1], "screenshots"), .bool(false))
        XCTAssertEqual(submission[5], .list([.string("channel.album")]))
        XCTAssertEqual(field(runtime.value(of: "button"), "title"), .string("Story.PrivacyModalController.PreparingStory"))
        XCTAssertEqual(field(runtime.value(of: "button"), "enabled"), .bool(false))
        send(runtime, "submitted", [.string("premium")])
        XCTAssertEqual(calls.arguments("navigate.premium"), [[]])
        XCTAssertEqual(field(runtime.value(of: "button"), "enabled"), .bool(true))
        send(runtime, "primary")
        send(runtime, "submitted", [.string("ok")])
        XCTAssertEqual(calls.arguments("ui.done"), [[.bool(true)]])
    }

    func testCreateChecksUTF16CaptionLimitAndRequiresASelectedAudience() throws {
        let longCalls = Calls()
        let invalid = try screen(longCalls, mode: "create", batchCaptions: [.null, .string("🙂🙂a")])
        send(invalid, "primary")
        XCTAssertEqual(longCalls.arguments("ui.info"), [[.string("Story.PrivacyModalController.CaptionLimit_other")]])
        XCTAssertTrue(longCalls.arguments("storyPrivacy.submit").isEmpty)

        let calls = Calls()
        let runtime = try screen(calls, mode: "create", selected: "selected")
        send(runtime, "primary")
        XCTAssertEqual(calls.arguments("storyPrivacy.pick").last?[1], .string("StoryPrivacy.Select.Title.Nobody"))
        XCTAssertTrue(calls.arguments("storyPrivacy.submit").isEmpty)
        send(runtime, "peoplePicked", [.list([.string("alice")])])
        send(runtime, "primary")
        send(runtime, "submitted", [.string("preparation")])
        XCTAssertEqual(calls.arguments("ui.info"), [[.string("Story.PrivacyModalController.MediaPreparationFailed")]])
        XCTAssertEqual(runtime.value(of: "pending"), .string(""))
    }

    func testRepostAndUploadRevealOptionsAndKeepTheirCaptionEditor() throws {
        for mode in ["share", "upload"] {
            let calls = Calls()
            let runtime = try screen(calls, mode: mode)
            let caption = try XCTUnwrap(row(runtime, "caption"))
            let entities: Value = .list([.record(["type": .string("bold"), "offset": .int(0), "length": .int(4)])])
            runtime.writeBinding(caption, .string("Repost"), newValue: .record(["text": .string("Repost"), "entities": entities]))
            XCTAssertEqual(runtime.value(of: "entities"), entities)
            XCTAssertNil(row(runtime, "contacts"))
            try tap(runtime, "emoji")
            XCTAssertEqual(calls.arguments("storyPrivacy.emoji"), [[.string("emoji")]])
            try tap(runtime, "reveal")
            XCTAssertNotNil(row(runtime, "contacts"))
            XCTAssertNotNil(row(runtime, "pin"))
            send(runtime, "primary")
            let submission = try XCTUnwrap(calls.arguments("storyPrivacy.submit").first)
            XCTAssertEqual(submission[2], .string("Repost"))
            XCTAssertEqual(submission[3], entities)
            send(runtime, "submitted", [.string("ok")])
            XCTAssertEqual(calls.arguments("ui.toast"), [[.string("StoryPrivacy.Save.Repost")]])
            XCTAssertEqual(calls.arguments("ui.done"), [[.bool(false)]])
        }
    }

    func testWaitingForSavedPreferencesBlocksSubmission() throws {
        let calls = Calls()
        calls.loaded = false
        let runtime = try screen(calls, mode: "create")
        XCTAssertNil(row(runtime, "everyone"))
        XCTAssertEqual(runtime.value(of: "ready"), .bool(false))
        send(runtime, "primary")
        XCTAssertTrue(calls.items.isEmpty)
    }
}
