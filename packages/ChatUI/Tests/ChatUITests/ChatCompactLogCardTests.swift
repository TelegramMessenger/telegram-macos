import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func logEntry(_ message: Message, query: String = "", render: ChatItemRenderType = .bubble) -> ChatHistoryEntry {
        .MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil,
                      ChatHistoryEntryData(nil, MessageEntryAdditionalData(highlightFoundText: .init(query: query, isMessage: true)), nil))
    }

    private func logMedia() -> [(String, Media, ChatItemRenderType)] {
        let options = ["Red", "Green"].enumerated().map { TelegramMediaPollOption(text: $0.element, entities: [], opaqueIdentifier: Data([UInt8($0.offset)]), date: nil, addedBy: nil) }
        let poll = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 9_390_001), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Pick", textEntities: [],
                                     options: options, correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 4, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                     isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        let todo = TelegramMediaTodo(flags: [], text: "Plan", textEntities: [], items: [TelegramMediaTodo.Item(text: "Book", entities: [], id: 1)], completions: [])
        let invoice = TelegramMediaInvoice(title: "Sneakers", description: "Limited", photo: nil, receiptMessageId: nil, currency: "XTR", totalAmount: 1999,
                                           startParam: "lab", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: TelegramMediaInvoice.lastVersion)
        let giveaway = TelegramMediaGiveaway(flags: [], channelPeerIds: [], countries: [], quantity: 3, prize: .premium(months: 3), untilDate: 1_900_000_000, prizeDescription: nil)
        return [("contact", TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: nil, vCardData: nil), .bubble),
                ("poll", poll, .bubble), ("todo", todo, .bubble), ("giveaway", giveaway, .bubble), ("invoice", invoice, .bubble)]
    }

    func testCardKindsAreRowsInTheAdminLogAlsoWhileSearching() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, _ in
            let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history, isLogInteraction: true)
            for (name, media, render) in logMedia() {
                let message = cardMessage(chat: peer, media: [media])
                let entry = logEntry(message, render: render)
                XCTAssertTrue(ChatCompactCardItem.eligible(entry, interaction: interaction), name)
                XCTAssertNotNil(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme, channelCommentButton: nil), name)
                XCTAssertTrue(ChatCompactCardItem.eligible(logEntry(message, query: "x", render: render), interaction: interaction), "\(name) with a search query")
            }
        }
    }

    func testCardsOutsideTheLogStillRefuseLogHighlightsAndLogEntries() throws {
        try cardContext { context, peer, interaction in
            let message = cardMessage(chat: peer, media: [TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: nil, vCardData: nil)])
            XCTAssertTrue(ChatCompactCardItem.eligible(logEntry(message), interaction: interaction))
            let options = ["Red", "Green"].enumerated().map { TelegramMediaPollOption(text: $0.element, entities: [], opaqueIdentifier: Data([UInt8($0.offset)]), date: nil, addedBy: nil) }
            let poll = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 9_390_002), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Pick", textEntities: [],
                                         options: options, correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 4, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                         isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
            let pollMessage = cardMessage(chat: peer, media: [poll])
            XCTAssertFalse(ChatCompactCardItem.eligible(logEntry(pollMessage), interaction: interaction), "outside the log a highlighted poll is not a card")
        }
    }

    func testTickingAChecklistItemInTheAdminLogDoesNothing() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, _ in
            let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history, isLogInteraction: true)
            let todo = TelegramMediaTodo(flags: [.othersCanComplete], text: "Plan", textEntities: [], items: [TelegramMediaTodo.Item(text: "Book", entities: [], id: 1)], completions: [])
            let message = cardMessage(chat: peer, media: [todo])
            let item = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: logEntry(message), interaction: interaction, presentation: theme, channelCommentButton: nil))
            _ = item.makeSize(460, oldWidth: 0)
            XCTAssertTrue(item.activate("todo:item:0", morph: nil))
        }
    }
}
