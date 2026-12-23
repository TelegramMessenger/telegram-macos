@testable import ClientApp
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientLabelsTests: XCTestCase {
    private func labels(_ locale: String = "en_US") throws -> ClientLabels {
        let strings = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/Localizable.strings").standardized
        return ClientLabels(try Environment(strings), account: SamplePeers.id(1), locale: Locale(identifier: locale))
    }

    func testCountsOfMembersHaveSeparators() throws {
        let sample = try SampleApp(self), postbox = sample.account.postbox
        func status(_ members: Int, _ labels: ClientLabels) throws -> String {
            let group = SamplePeers.group(9, members: members)
            let view = postbox.transaction { transaction in transaction.updatePeersInternal([group]) { $1 } } |> mapToSignal { postbox.peerView(id: group.id) }
            return labels.status(try XCTUnwrap(first(view)))
        }
        let english = try labels()
        XCTAssertEqual(try [6, 12_345, 1_234_567].map { try status($0, english) }, ["6 members", "12,345 members", "1,234,567 members"])
        XCTAssertEqual(try status(12_345, labels("de_DE")), "12.345 members")
    }

    func testAChannelIsNotCreatedAsAGroup() throws {
        let labels = try labels(), channel = SamplePeers.channel(8), action = TelegramMediaActionType.groupCreated(title: "Layouts")
        XCTAssertEqual(labels.service(SamplePeers.service(action, in: channel, by: channel)), "Channel created")
        XCTAssertEqual(labels.service(SamplePeers.service(action, in: SamplePeers.group(9, members: 2), by: SamplePeers.user(2, "Ada"))), "Ada created the group \"Layouts\"")
    }

    func testMessagesOfOneDayHaveOneDateInTheChatList() throws {
        let labels = try labels(), calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        func dates(_ days: Int) throws -> [String] {
            let start = try XCTUnwrap(calendar.date(byAdding: .day, value: -days, to: today)), end = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))
            return [start.addingTimeInterval(1), end.addingTimeInterval(-1)].map { labels.brief(Int32($0.timeIntervalSince1970)) }
        }
        for days in 1 ... 8 {
            let dates = try dates(days)
            XCTAssertEqual(dates[0], dates[1], "\(days) days ago")
            XCTAssertEqual(dates[0].contains("."), days > 6, "\(days) days ago: \(dates[0])")
        }
    }

    func testMediaWithoutACardIsNamed() throws {
        let labels = try labels(), ada = SamplePeers.user(2, "Ada"), message = SamplePeers.service(.historyCleared, in: ada, by: ada).withUpdatedFlags([])
        let until = Int32(1_800_000_000), channel = SamplePeers.channel(8).id
        let story = StoryId(peerId: ada.id, id: 1)
        let expected: [(Media, String)] = [
            (TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Lunch at noon?", textEntities: [], options: [], correctAnswers: nil,
                               results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0), "📊 Lunch at noon?"),
            (TelegramMediaTodo(flags: [], text: "Packing", textEntities: [], items: []), "☑️ Packing"),
            (TelegramMediaGame(gameId: 1, accessHash: 1, name: "lumber", title: "Lumberjack", description: "", image: nil, file: nil), "🎮 Lumberjack"),
            (TelegramMediaDice(emoji: "🎯", value: 6), "🎯"),
            (TelegramMediaInvoice(title: "Coffee beans", description: "", photo: nil, receiptMessageId: nil, currency: "EUR", totalAmount: 900, startParam: "", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: 0), "Coffee beans"),
            (TelegramMediaGiveaway(flags: [], channelPeerIds: [channel], countries: [], quantity: 5, prize: .premium(months: 3), untilDate: until, prizeDescription: nil), "Channel started a giveaway"),
            (TelegramMediaGiveawayResults(flags: [], launchMessageId: message.id, additionalChannelsCount: 0, winnersPeerIds: [], winnersCount: 5, unclaimedCount: 0, prize: .premium(months: 3), untilDate: until, prizeDescription: nil), "Giveaway Result"),
            (TelegramMediaStory(storyId: story, isMention: false), "Story"),
            (TelegramMediaStory(storyId: story, isMention: true), "You mentioned Ada in a story"),
            (TelegramMediaUnsupported(), "Message is not supported"),
        ]
        for (media, label) in expected { XCTAssertEqual(labels.preview(message.withUpdatedMedia([media])), label) }
        XCTAssertEqual(labels.preview(message.withUpdatedFlags(.Incoming).withUpdatedMedia([TelegramMediaStory(storyId: story, isMention: true)])), "Ada mentioned you in a story")
        let forwarded = message.withUpdatedForwardInfo(MessageForwardInfo(author: ada, source: nil, sourceMessageId: nil, date: until, authorSignature: nil, psaType: nil, flags: []))
        XCTAssertEqual(labels.preview(forwarded.withUpdatedMedia([expected[5].0])), "Ada started a giveaway")
    }
}
