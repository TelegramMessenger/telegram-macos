@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientDraftsTests: XCTestCase {
    private let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(42))

    func testNormalizedAndEncodePreservesTextEntitiesAndReplyAndClearsWhenEmpty() {
        XCTAssertNil(ClientDraftSync.normalized(text: "", reply: nil))
        let reply = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 99)
        let entities = [MessageTextEntity(range: 0..<4, type: .Bold), MessageTextEntity(range: 10..<14, type: .TextUrl(url: "https://telegram.org"))]
        let draft = ClientDraftSync.normalized(text: "Bold link maps", entities: entities, reply: reply)
        XCTAssertEqual(draft, ClientStoredDraft(text: "Bold link maps", entities: entities, reply: reply))

        let encoded = ClientDraftSync.encode(draft, timestamp: 1_700_000_000)
        XCTAssertEqual(encoded?.text, "Bold link maps")
        XCTAssertEqual(encoded?.entities, entities)
        XCTAssertEqual(encoded?.replySubject?.messageId, reply)
        XCTAssertEqual(encoded?.timestamp, 1_700_000_000)
        XCTAssertEqual(ClientDraftSync.decode(encoded), draft)
        XCTAssertNil(ClientDraftSync.encode(nil, timestamp: 1_700_000_000))
    }

    func testReopeningAChatKeepsTheDraftUpdatedElsewhere() throws {
        let run = try SampleApp(self, opensSettings: false), main = try XCTUnwrap(run.app.main)
        let chat = PeerAndThreadId(peerId: SamplePeers.id(2), threadId: nil)
        let other = PeerAndThreadId(peerId: SamplePeers.id(3), threadId: nil)
        let reply = MessageId(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, id: 1)
        let updated = ClientStoredDraft(text: "New plan", entities: [MessageTextEntity(range: 0 ..< 3, type: .Bold)], reply: reply)
        func stored() -> ClientStoredDraft? {
            ClientDraftSync.decode((first(main.engine.peers.getOpaqueChatInterfaceState(peerId: chat.peerId, threadId: nil)) ?? nil)?.synchronizeableInputState)
        }
        func sync(_ draft: ClientStoredDraft?, at timestamp: Int32) throws {
            let state = OpaqueChatInterfaceState(opaqueData: nil, historyScrollMessageIndex: nil, mediaDraftState: nil, synchronizeableInputState: ClientDraftSync.encode(draft, timestamp: timestamp))
            let _ = main.engine.peers.setOpaqueChatInterfaceState(peerId: chat.peerId, threadId: nil, state: state).start()
            try run.settle("synced draft") { stored() == draft }
        }

        try sync(ClientStoredDraft(text: "Old plan", entities: [], reply: nil), at: 1_700_000_000)
        main.open(chat)
        try run.settle("initial draft") { main.composer.input.string == "Old plan" }
        main.open(other)
        try sync(updated, at: 1_700_000_001)
        main.open(chat)
        XCTAssertEqual(stored(), updated)
        run.draw()
        XCTAssertEqual(main.composer.input.string, "New plan")
        XCTAssertEqual(main.composer.input.attributes, [.bold(0 ..< 3)])
        main.open(other)
        try run.settle("other chat") { run.history?.place == other && main.composer.input.string.isEmpty }
        XCTAssertEqual(stored(), updated)

        try sync(nil, at: 1_700_000_002)
        main.open(chat)
        XCTAssertNil(stored())
        run.draw()
        XCTAssertEqual(main.composer.input.string, "")
        XCTAssertEqual(run.app.window?.value("quote"), .null)
        main.open(other)
        run.draw()
        XCTAssertNil(stored())
    }

    func testExternalDraftAdoptionRespectsLocalTypingAndEditMode() throws {
        let run = try SampleApp(self, opensSettings: false), main = try XCTUnwrap(run.app.main)
        let chat = PeerAndThreadId(peerId: SamplePeers.id(2), threadId: nil)
        let other = PeerAndThreadId(peerId: SamplePeers.id(3), threadId: nil)
        main.open(chat)
        try run.tap("draft")
        run.type("Local")
        XCTAssertEqual(main.composer.input.string, "Local")
        main.open(other)
        main.open(chat)
        XCTAssertEqual(main.composer.input.string, "Local")
        try run.settle("saved local draft") {
            (first(main.engine.peers.getOpaqueChatInterfaceState(peerId: chat.peerId, threadId: nil)) ?? nil)?.synchronizeableInputState?.text == "Local"
        }
        let message = MessageId(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, id: 1)
        main.draft { $0.edit = (message, "Editing", Updated_ChatTextInputState()) }
        main.open(other)
        main.open(chat)
        try run.settle("editing") { run.app.window?.value("quote").fields?["edit"] == .bool(true) }
        XCTAssertEqual(main.composer.input.string, "")
        XCTAssertTrue(main.handle("quoteClosed", []))
        XCTAssertEqual(main.composer.input.string, "Local")

        try run.tap("draft")
        run.app.window?.key("a", modifiers: 16)
        run.press("backspace")
        XCTAssertEqual(main.composer.input.string, "")
        main.open(other)
        main.open(chat)
        try run.settle("cleared draft") {
            (first(main.engine.peers.getOpaqueChatInterfaceState(peerId: chat.peerId, threadId: nil)) ?? nil)?.synchronizeableInputState == nil
        }
        XCTAssertEqual(main.composer.input.string, "")
    }

    func testDraftKeepsUnsentTextAndLocalAttributesThroughAnEditAndALink() throws {
        let run = try SampleApp(self, opensSettings: false), main = try XCTUnwrap(run.app.main)
        let chat = PeerAndThreadId(peerId: SamplePeers.id(2), threadId: nil)
        let other = PeerAndThreadId(peerId: SamplePeers.id(3), threadId: nil)
        func stored() -> String? {
            (first(main.engine.peers.getOpaqueChatInterfaceState(peerId: chat.peerId, threadId: nil)) ?? nil)?.synchronizeableInputState?.text
        }
        main.open(chat)
        try run.tap("draft")
        XCTAssertNil(stored())
        let local = "  **Local** "
        run.type(local)
        run.app.window?.key("z", modifiers: 16)
        XCTAssertEqual(main.composer.input.string, "")
        main.open(other)
        main.open(chat)
        XCTAssertNil(stored())
        XCTAssertEqual(main.composer.input.string, "")

        let input = Updated_ChatTextInputState(string: local, attributes: [.analyticsExcluded(0 ..< local.utf16.count)])
        main.draft { $0.input = input }
        main.persistDraft()
        main.open(other)
        try run.settle("literal draft") { stored() == local }
        main.open(chat)
        main.open(other)
        main.open(chat)
        try run.settle("restored draft") { main.composer.input.string == local }
        XCTAssertEqual(main.composer.input, input)

        let message = MessageId(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, id: 1)
        main.draft { $0.edit = (message, "Sent", Updated_ChatTextInputState(string: "Editing")) }
        main.open(chat, action: .write("Shared"))
        XCTAssertEqual(main.composer.input.string, "Editing")
        XCTAssertTrue(main.handle("quoteClosed", []))
        let combined = local + "\nShared"
        XCTAssertEqual(main.composer.input.string, combined)
        main.open(other)
        try run.settle("draft under the edit") { stored() == combined }
        main.open(chat)
        try run.settle("draft with the shared text") { main.composer.input.string == combined }
        XCTAssertEqual(main.composer.input.attributes, input.attributes)
    }

    func testChatListDraftSpansFormatPrefixWithThemeRoleFollowedByDraftBody() {
        let spans = ClientDraftSync.chatListSpans(label: "Draft:", draftText: "I will bring the maps and")
        XCTAssertEqual(spans, [
            ["text": "Draft: ", "color": "draftLabel"],
            ["text": "I will bring the maps and"],
        ])
    }

    private let mira = SamplePeers.id(2)

    private func stored(_ run: SampleApp) -> String? {
        (first(TelegramEngine(account: run.account).peers.getOpaqueChatInterfaceState(peerId: mira, threadId: nil)) ?? nil)?.synchronizeableInputState?.text
    }

    private func hold(_ run: SampleApp, for time: Double) {
        let gate = DispatchSemaphore(value: 0)
        let _ = run.account.postbox.transaction { _ in gate.wait() }.start()
        DispatchQueue.global().asyncAfter(deadline: .now() + time) { gate.signal() }
    }

    private func type(_ text: String, in store: ClientDraftStore) {
        store.schedule(place: PeerAndThreadId(peerId: mira, threadId: nil), draft: ClientDraftSync.normalized(text: text, reply: nil))
    }

    private func opened() throws -> SampleApp {
        let run = try SampleApp(self, ["tg://resolve?domain=mira"], opensSettings: false)
        try run.settle("chat") { run.app.window?.value("chat").fields?["title"]?.asString == "Mira Lindqvist" && run.shows("composer") }
        run.type("Unsent")
        try run.settle("text") { run.app.window?.value("draft").asString == "Unsent" }
        return run
    }

    func testFinishingWaitsUntilTheLastTextIsStored() throws {
        let run = try SampleApp(self, opensSettings: false), store = ClientDraftStore(engine: TelegramEngine(account: run.account))
        hold(run, for: 0.3)
        type("Unsent", in: store)
        store.finish(within: 20)
        XCTAssertEqual(stored(run), "Unsent")
    }

    func testFinishingWaitsForAnEarlierWriteWhenTheLastDraftIsAlreadyEmpty() throws {
        let run = try SampleApp(self, opensSettings: false), store = ClientDraftStore(engine: TelegramEngine(account: run.account))
        let reads = DispatchSemaphore(value: 0), writes = DispatchSemaphore(value: 0), released = DispatchSemaphore(value: 0)
        let _ = run.account.postbox.transaction { _ in reads.wait() }.start()
        store.save(PeerAndThreadId(peerId: mira, threadId: nil), ClientDraftSync.normalized(text: "First", reply: nil))
        store.save(PeerAndThreadId(peerId: SamplePeers.id(3), threadId: nil), nil)
        let _ = run.account.postbox.transaction { _ in
            _ = writes.wait(timeout: .now() + 0.5)
            released.signal()
        }.start()
        reads.signal()
        store.finish(within: 5)
        XCTAssertEqual(released.wait(timeout: .now()), .success)
        writes.signal()
        XCTAssertEqual(stored(run), "First")
    }

    func testFinishingGivesUpOnADatabaseThatDoesNotAnswer() throws {
        let run = try SampleApp(self, opensSettings: false), store = ClientDraftStore(engine: TelegramEngine(account: run.account))
        hold(run, for: 5)
        type("Unsent", in: store)
        let start = Date()
        store.finish(within: 0.2)
        let waited = Date().timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(waited, 0.2)
        XCTAssertLessThan(waited, 4)
        try run.settle("late draft") { stored(run) == "Unsent" }
    }

    func testFinishingWithNothingToStoreDoesNotWait() throws {
        let run = try SampleApp(self, opensSettings: false), store = ClientDraftStore(engine: TelegramEngine(account: run.account)), start = Date()
        store.finish(within: 60)
        type("Unsent", in: store)
        store.finish(within: 60)
        store.finish(within: 60)
        XCTAssertLessThan(Date().timeIntervalSince(start), 30)
        XCTAssertEqual(stored(run), "Unsent")
    }

    func testClosingTheClientStoresTheTextJustTyped() throws {
        let run = try opened()
        hold(run, for: 0.3)
        run.app.main?.draftStore.finish()
        XCTAssertEqual(stored(run), "Unsent")
    }

    func testAnEditWaitingForTheServerKeepsItsTextAndLeavesTheFieldUsable() throws {
        let run = try opened(), window = try XCTUnwrap(run.app.window), history = try XCTUnwrap(run.app.screens["history"])
        for key in history.value("rows").asList?.reversed().compactMap({ $0.fields?["k"] }) ?? [] where !run.shows("Edit") {
            window.show(["menu": .null])
            _ = history.emitted?("drawnRow", [key, "menu"])
            run.draw()
        }
        try run.tap("Edit")
        try run.settle("edit") { window.value("quote") != .null }
        let original = window.value("draft").text
        run.type(" changed")
        let changed = window.value("draft").text
        XCTAssertNotEqual(changed, original)
        for _ in 0 ..< 2 {
            run.press("enter")
            run.draw()
            XCTAssertEqual(window.value("draft").text, changed)
            XCTAssertNotEqual(window.value("quote"), .null)
        }
        run.type("!")
        XCTAssertEqual(window.value("draft").text.count, changed.count + 1)
        XCTAssertTrue(window.send("escape"))
        try run.settle("the unsent text") { window.value("quote") == .null && window.value("draft") == "Unsent" }
        run.press("enter")
        try run.settle("a sent message") { window.value("draft") == "" && stored(run) == nil }
    }

    func testASentTextDoesNotComeBackAsADraft() throws {
        let run = try opened()
        try run.settle("draft") { stored(run) == "Unsent" }
        hold(run, for: 0.3)
        run.press("enter")
        run.app.main?.draftStore.finish()
        XCTAssertNil(stored(run))
        let texts = first(run.account.postbox.transaction { [mira] transaction in
            var texts: [String] = []
            transaction.withAllMessages(peerId: mira, namespace: Namespaces.Message.Local) { message in
                texts.append(message.text)
                return true
            }
            return texts
        })
        XCTAssertEqual(texts, ["Unsent"])
    }
}
