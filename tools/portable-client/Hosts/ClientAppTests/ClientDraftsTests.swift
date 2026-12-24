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

    func testExternalDraftAdoptionRespectsLocalTypingAndEditMode() {
        let external = ClientStoredDraft(text: "synced from phone", entities: [], reply: nil)
        XCTAssertTrue(ClientDraftSync.shouldAdoptExternal(external, localText: "", isEditing: false))
        XCTAssertFalse(ClientDraftSync.shouldAdoptExternal(external, localText: "already typing", isEditing: false))
        XCTAssertFalse(ClientDraftSync.shouldAdoptExternal(external, localText: "", isEditing: true))
        XCTAssertFalse(ClientDraftSync.shouldAdoptExternal(nil, localText: "", isEditing: false))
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
        store.schedule(place: PeerAndThreadId(peerId: mira, threadId: nil), text: text, entities: [], reply: nil, isEditing: false)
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
