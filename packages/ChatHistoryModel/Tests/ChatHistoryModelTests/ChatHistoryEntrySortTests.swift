import Foundation; import LoomUI
import PlatformServices
import UITestSupport
import XCTest
import TelegramCore
@testable import ChatHistoryModel

final class ChatHistoryEntrySortTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(41))
    private func entry(_ value: Int32, timestamp: Int32, kind: Int) -> ChatHistoryEntry {
        let index = EngineMessage.Index(id: EngineMessage.Id(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: value), timestamp: timestamp)
        switch kind {
        case 0: return .topThreadInset(CGFloat(value), index, .list)
        case 1: return .commentsHeader(true, index, .list)
        default: return .repliesHeader(false, index, .bubble)
        }
    }

    private func signature(_ entries: [ChatHistoryEntry]) -> [String] {
        entries.map { "\($0.index)|\($0.stableId)" }
    }

    func testStableOrderAtProjectionWindowBoundaries() {
        for count in [2_047, 2_048, 2_049, 4_096] {
            let entries = (0 ..< count).map { position in
                let value = Int32((position * 7) % 19)
                return self.entry(value, timestamp: 1_000 + value % 3, kind: position % 3)
            }
            XCTAssertEqual(self.signature(sortedHistoryEntries(entries)), self.signature(entries.sorted()))
        }
    }

    func testSortedHistoryEntriesMatchesTheStandardSortIncludingTies() {
        var generator = SystemRandomNumberGenerator()
        for round in 0 ..< 200 {
            let count = round % 40
            var entries: [ChatHistoryEntry] = []
            for _ in 0 ..< count {
                let value = Int32.random(in: 1 ... 12, using: &generator)
                entries.append(self.entry(value, timestamp: 1000 + value % 4, kind: Int.random(in: 0 ... 2, using: &generator)))
            }
            XCTAssertEqual(self.signature(sortedHistoryEntries(entries)), self.signature(entries.sorted()))
            let ordered = entries.sorted()
            XCTAssertEqual(self.signature(sortedHistoryEntries(ordered)), self.signature(ordered))
        }
    }

    func testAnimatedEmojiCandidateKeySkipsAsciiAndMatchesEmoji() {
        func makeMsg(_ id: Int32, _ text: String) -> EngineRawMessage {
            EngineRawMessage(stableId: UInt32(id), stableVersion: 0, id: EngineMessage.Id(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: text, attributes: [], media: [], peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        XCTAssertNil(animatedEmojiStickerCandidateKey(makeMsg(1, "")))
        XCTAssertNil(animatedEmojiStickerCandidateKey(makeMsg(2, "ok")))
        XCTAssertNil(animatedEmojiStickerCandidateKey(makeMsg(3, "1234567")))
        XCTAssertEqual(animatedEmojiStickerCandidateKey(makeMsg(4, "😀")), "😀")
        XCTAssertEqual(animatedEmojiStickerCandidateKey(makeMsg(5, "👍🏻")), "👍")
        XCTAssertNil(animatedEmojiStickerCandidateKey(makeMsg(6, "😀😀😀😀")))
    }

    #if !os(macOS)
    func testTheWinOfADiceHasTheDecimalMarkOfTheRegion() {
        TestTheme.once
        defer { SystemLanguage.refresh() }
        let encoder = EnginePostboxEncoder()
        encoder.encodeData(Data([1]), forKey: "gos")
        encoder.encodeInt64(1_250_000_000, forKey: "goa")
        let dice = TelegramMediaDice(decoder: EnginePostboxDecoder(buffer: encoder.makeReadBufferAndReset()))
        let id = EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1)
        let message = EngineRawMessage(stableId: 1, stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_704_067_200, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [dice], peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let history = [EngineRawMessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: EngineRawMutableMessageHistoryEntryAttributes(authorIsContact: false))]
        for (region, win) in [("en-US", "1.25"), ("de-DE", "1,25")] {
            SystemLanguage.refresh(SystemLanguage(preferred: ["en-US"], formats: region))
            let texts = messageEntries(history).flatMap { $0.firstMessage?.media ?? [] }.compactMap { media -> String? in
                guard let action = media as? TelegramMediaAction, case let .customText(text, _, _) = action.action else { return nil }
                return text
            }
            XCTAssertEqual(texts, [ChatHistoryModel.L.chatHistory.diceWonYou(win)], region)
        }
    }
    #endif

    func testMessageEntriesPreservesUnreadOrderAndPerMessageAdditionalData() {
        TestTheme.once
        var history: [EngineRawMessageHistoryEntry] = []
        for i in 1 ... 30 {
            let id = EngineMessage.Id(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: Int32(i))
            let ts: Int32 = 1_704_067_200 + Int32(i) * 60
            let msg = EngineRawMessage(stableId: UInt32(i), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: ts, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: i % 2 == 0 ? "ok" : "message \(i)", attributes: [], media: [], peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            history.append(EngineRawMessageHistoryEntry(message: msg, isRead: i <= 15, location: nil, monthLocation: nil, attributes: EngineRawMutableMessageHistoryEntryAttributes(authorIsContact: false)))
        }
        let m1 = history[0].message.id
        let m2 = history[1].message.id
        let m3 = history[2].message.id
        let m4 = history[3].message.id
        let unreadIndex = EngineMessage.Index(history[14].message)
        let entries = messageEntries(
            history,
            maxReadIndex: unreadIndex,
            dayGrouping: true,
            renderType: .bubble,
            includeBottom: true,
            pollAnswersLoading: [m4: ChatPollStateData(identifiers: [Data([1])], isLoading: true)],
            quoteRevealed: [QuoteMessageIndex(messageId: m2, index: 0)],
            detailsExpanded: [DetailsMessageIndex(messageId: m3, index: 1)]
        )
        XCTAssertEqual(self.signature(entries), self.signature(entries.sorted()))
        if case .bottom = entries.last {
        } else {
            XCTFail("Expected .bottom last")
        }
        let unreadPos = entries.firstIndex {
            if case .UnreadEntry = $0 { return true }
            return false
        }
        XCTAssertNotNil(unreadPos)
        let byId = Dictionary(uniqueKeysWithValues: entries.compactMap { entry -> (EngineMessage.Id, MessageEntryAdditionalData)? in
            guard let msg = entry.message else { return nil }
            return (msg.id, entry.additionalData)
        })
        XCTAssertTrue(byId[m4]?.pollStateData.isLoading == true)
        XCTAssertEqual(byId[m2]?.quoteRevealed, [0])
        XCTAssertEqual(byId[m3]?.detailsExpanded, [1])
        XCTAssertTrue(byId[m1]?.pollStateData.isLoading == false)
        XCTAssertTrue(byId[m1]?.quoteRevealed.isEmpty == true)
        XCTAssertTrue(byId[m1]?.detailsExpanded.isEmpty == true)
    }
}
