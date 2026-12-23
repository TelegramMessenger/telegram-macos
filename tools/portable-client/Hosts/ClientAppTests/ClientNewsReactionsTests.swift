@testable import ClientApp
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientNewsReactionsTests: XCTestCase {
    private typealias State = ClientNewsReactions.State
    private typealias Reaction = MessageReaction.Reaction

    private func post(_ items: [MessageReaction], pending: [Reaction]? = nil) -> Message {
        let channel = SamplePeers.channel(7)
        var attributes: [MessageAttribute] = [ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: items, recentPeers: [], topPeers: [])]
        if let pending {
            attributes.append(PendingReactionsMessageAttribute(accountPeerId: SamplePeers.id(1), reactions: pending.map { .init(value: $0, sendAsPeerId: nil) },
                                                               isLarge: false, storeAsRecentlyUsed: false, isTags: false))
        }
        return SamplePeers.service(.historyCleared, in: channel, by: channel).withUpdatedMedia([]).withUpdatedAttributes(attributes)
    }

    func testReadOnlyRowsReflectPendingChangesAndRollback() throws {
        let server = [MessageReaction(value: .builtin("🔥"), count: 2, chosenOrder: 0), MessageReaction(value: .builtin("👍"), count: 2, chosenOrder: nil)]
        let state = State(post(server, pending: [.builtin("👍")]))
        let record = state.record(y: 8)
        XCTAssertEqual(record.fields?["y"], .double(8))
        XCTAssertEqual(record.fields?["canReact"], false)
        let chips = try XCTUnwrap(record.fields?["chips"]?.asList)
        XCTAssertEqual(chips.compactMap { $0.fields?["id"] }, ["b:👍", "b:🔥"])
        XCTAssertEqual(chips.compactMap { $0.fields?["count"] }, ["3", "1"])
        XCTAssertEqual(chips.compactMap { $0.fields?["chosen"] }, [true, false])
        XCTAssertFalse(state.toggle("b:👍"))
        let restored = State(post(server))
        XCTAssertEqual(restored.chips.first?.fields?["id"], "b:🔥")
        XCTAssertEqual(restored.chips.first?.fields?["count"], "2")
        XCTAssertEqual(restored.chips.first?.fields?["chosen"], true)
    }

    func testPickerAddsFirstReactionAndChipRemovesLast() {
        var changes: [[Reaction]] = []
        func state(_ message: Message) -> State {
            State(message, options: [.builtin("👍")]) { changes.append($0.map(\.reaction)) }
        }
        let initial = state(post([]))
        XCTAssertEqual(initial.record(), .null)
        XCTAssertEqual(initial.allowed.first?.fields?["id"], "b:👍")
        XCTAssertFalse(initial.toggle("b:🔥"))
        XCTAssertFalse(initial.toggle("c:11"))
        XCTAssertFalse(initial.toggle("s"))
        XCTAssertTrue(initial.toggle("b:👍"))
        let chosen = state(post([], pending: [.builtin("👍")]))
        XCTAssertEqual(chosen.allowed.first?.fields?["chosen"], true)
        XCTAssertTrue(chosen.toggle("b:👍"))
        XCTAssertEqual(changes, [[.builtin("👍")], []])
        XCTAssertEqual(state(post([.init(value: .builtin("👍"), count: 1, chosenOrder: 0)], pending: [])).record(), .null)
    }

    func testChannelOptionsRespectCatalogAndKeepForbiddenCountsReadOnly() throws {
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1),
                                     previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "", size: nil, attributes: [], alternativeRepresentations: [])
        func item(_ emoji: String, enabled: Bool = true, premium: Bool = false) -> AvailableReactions.Reaction {
            .init(isEnabled: enabled, isPremium: premium, value: .builtin(emoji), title: emoji, staticIcon: file, appearAnimation: file, selectAnimation: file,
                  activateAnimation: file, effectAnimation: file, aroundAnimation: nil, centerAnimation: nil)
        }
        let catalog = [item("👍"), item("🔥", premium: true), item("👏", enabled: false)]
        XCTAssertNil(ClientNewsReactions.options(.empty, catalog: catalog))
        XCTAssertEqual(ClientNewsReactions.options(.all, catalog: catalog), [.builtin("👍")])
        let access = PeerAllowedReactions.limited([.custom(88), .builtin("🔥"), .builtin("👏"), .stars])
        let options = try XCTUnwrap(ClientNewsReactions.options(access, catalog: catalog))
        XCTAssertEqual(options, [.custom(88), .builtin("🔥")])
        let state = State(post([.init(value: .builtin("👍"), count: 5, chosenOrder: nil)]), options: options) { _ in XCTFail() }
        XCTAssertTrue(state.canReact)
        XCTAssertEqual(state.record().fields?["canReact"], false)
        XCTAssertEqual(state.chips.first?.fields?["count"], "5")
        XCTAssertFalse(state.toggle("b:👍"))
    }

    func testLimitEvictsOldestSelectionWithoutSendingStars() {
        let message = post([.init(value: .custom(88), count: 3, chosenOrder: 2), .init(value: .builtin("👍"), count: 1, chosenOrder: 1),
                            .init(value: .stars, count: 8, chosenOrder: 0)])
        var changes: [[Reaction]] = []
        for limit in [1, 2] {
            let state = State(message, options: [.builtin("🔥")], limit: limit) { changes.append($0.map(\.reaction)) }
            XCTAssertFalse(state.toggle("s"))
            XCTAssertTrue(state.toggle("b:🔥"))
        }
        XCTAssertEqual(changes, [[.builtin("🔥")], [.custom(88), .builtin("🔥")]])
    }
}
