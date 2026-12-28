#if DEBUG || SAMPLE_ACCOUNT
import Foundation
import Postbox
import TelegramCore
@testable import TelegramHelpers
import XCTest

final class OfflineAccountStressTests: XCTestCase {
    typealias Chat = OfflineAccountSeed.StressChat

    private func history(_ rows: String, rate: Int = 10) throws -> Chat {
        let root = (0 ..< 5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let content = try String(contentsOf: root.appendingPathComponent("tools/stress-chat/content.json"), encoding: .utf8)
        let data = Data("{\"rows\":[\(rows)],\"sizes\":{},\"content\":\(content)}".utf8)
        let plan = try JSONDecoder().decode(Chat.Plan.self, from: data)
        return Chat(plan, count: plan.rows.count, rate: rate)
    }

    func testAlbumCombinesRealModelsAndKeepsItsIdentity() throws {
        let chat = try history("""
        {"kind":"albums","author":4,"album":15,"reactions":20,"video":true,"hard":true,"text":"Orbit 🪐"},
        {"kind":"albums","author":4,"album":15,"reactions":20,"video":false,"hard":true,"spoiler":true}
        """)
        for peer in chat.peers {
            let video = chat.message(peer, number: 1, tick: 0)
            let photo = chat.message(peer, number: 2, tick: 0)
            XCTAssertEqual(video.groupingKey, photo.groupingKey)
            XCTAssertEqual(video.authorId, photo.authorId)
            XCTAssertTrue(video.media.first is TelegramMediaFile)
            XCTAssertTrue(photo.media.first is TelegramMediaImage)
            XCTAssertTrue(video.attributes.contains { $0 is RichTextMessageAttribute })
            XCTAssertTrue(video.attributes.contains { $0 is ReplyMarkupMessageAttribute })
            XCTAssertTrue(photo.attributes.contains { $0 is MediaSpoilerMessageAttribute })
            XCTAssertTrue(photo.attributes.contains { $0 is ReplyMessageAttribute })
            let reactions = try XCTUnwrap(video.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first)
            XCTAssertEqual(reactions.reactions.count, 20)
            XCTAssertEqual(reactions.reactions.first?.value, .stars)
            XCTAssertFalse(reactions.topPeers.isEmpty)
            let changed = chat.message(peer, number: 1, tick: 20)
            XCTAssertEqual(video.timestamp, changed.timestamp)
            XCTAssertEqual(video.groupingKey, changed.groupingKey)
            XCTAssertNotEqual(reactions, changed.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first)
        }
    }

    func testTopicsLeaveMediaRowsEligibleForFullBubbles() throws {
        let chat = try history("""
        {"kind":"photos","author":0,"reactions":3},
        {"kind":"albums","author":1,"album":1,"video":true,"hard":true,"reactions":20},
        {"kind":"text","author":2,"reactions":3}
        """)
        for n in 1 ... 2 {
            XCTAssertNil(chat.message(chat.peers[0], number: n, tick: 0).threadId)
        }
        XCTAssertEqual(chat.message(chat.peers[0], number: 3, tick: 0).threadId, 3)
        XCTAssertNil(chat.message(chat.peers[1], number: 3, tick: 0).threadId)
    }

    func testCaptureFixturesKeepLockedPaidMediaAndChatExpirySeparate() throws {
        let chat = try history("""
        {"kind":"paid","author":4,"reactions":1},
        {"kind":"videos","style":"autoDelete","author":1,"reactions":2}
        """)
        let paid = try XCTUnwrap(chat.message(chat.peers[0], number: 1, tick: 0).media.first as? TelegramMediaPaidContent)
        for item in paid.extendedMedia {
            guard case .preview = item else { return XCTFail("Expected a locked preview") }
        }
        let video = chat.message(chat.peers[0], number: 2, tick: 0)
        XCTAssertTrue(video.attributes.contains { $0 is AutoremoveTimeoutMessageAttribute })
        XCTAssertFalse(video.attributes.contains { $0 is AutoclearTimeoutMessageAttribute })
    }

    func testSameTickSameVotesAndDifferentTransferPhases() throws {
        let chat = try history("""
        {"kind":"polls","style":"voted","author":2,"reactions":1,"text":"Pick a sample"},
        {"kind":"stream","author":0,"reactions":3,"text":"Recording the signal from Station 1"}
        """)
        func votes(_ tick: Int) -> Int32? {
            (chat.message(chat.peers[0], number: 1, tick: tick).media.first as? TelegramMediaPoll)?.results.totalVoters
        }
        XCTAssertEqual(votes(21), votes(21))
        XCTAssertNotEqual(votes(0), votes(21))
        XCTAssertTrue(chat.message(chat.peers[0], number: 2, tick: 10).text.hasPrefix(chat.message(chat.peers[0], number: 2, tick: 0).text))
        XCTAssertNotEqual(chat.phase(1, tick: 43), chat.phase(2, tick: 43))
        XCTAssertEqual(Set((0 ..< 100).map { chat.phase(1, tick: $0) }), Set(0 ..< 100))
    }

    func testLivePhotoResultsAndScheduledStream() throws {
        let chat = try history("""
        {"kind":"photos","style":"live","author":0,"reactions":2},
        {"kind":"results","author":0,"reactions":2},
        {"kind":"live","style":"scheduled","author":0,"reactions":2},
        {"kind":"unsupported","author":0,"reactions":2}
        """)
        let rows = (1 ... 4).map { chat.message(chat.peers[1], number: $0, tick: 0).media.first }
        XCTAssertNotNil((rows[0] as? TelegramMediaImage)?.video)
        XCTAssertTrue(rows[1] is TelegramMediaGiveawayResults)
        XCTAssertTrue(rows[3] is TelegramMediaUnsupported)
        guard let action = rows[2] as? TelegramMediaAction,
              case let .groupPhoneCall(_, _, date, _) = action.action else { return XCTFail("Missing scheduled stream") }
        XCTAssertEqual(date, chat.epoch + 600)
    }

    func testDeadlinesInUpdatedBotMessages() throws {
        let chat = try history("""
        {"kind":"polls","author":2,"reactions":3},
        {"kind":"giveaways","author":0,"reactions":5},
        {"kind":"locations","style":"live","author":3,"reactions":1},
        {"kind":"live","author":1,"reactions":7}
        """)
        for number in 1 ... 4 {
            func title(_ tick: Int) -> String? {
                let row = chat.message(chat.peers[0], number: number, tick: tick)
                let keyboard = row.attributes.compactMap { $0 as? ReplyMarkupMessageAttribute }.first
                return keyboard?.rows.first?.buttons.first?.title
            }
            XCTAssertTrue(title(0)?.hasSuffix(number == 2 ? "15:00" : "10:00") == true)
            XCTAssertEqual(title(0), title(9))
            XCTAssertTrue(title(10)?.hasSuffix(number == 2 ? "14:59" : "09:59") == true)
        }
    }
}
#endif
