import AppKit
import ChatHistoryModel
import ChatModeTypes
import FoundationUtils
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func diceMessage(chat: Peer, emoji: String, value: Int32?) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chat.id] = chat
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: [.Incoming], tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: chat, text: "", attributes: [],
                       media: [TelegramMediaDice(emoji: emoji, value: value)], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                       associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testSlotMachineValuesDecodeLikeTheServerSendsThem() {
        let rolling = SlotMachineValue(rawValue: nil)
        XCTAssertEqual([rolling.left, rolling.center, rolling.right], [.rolling, .rolling, .rolling])
        XCTAssertEqual(rolling.packIndex, [8, 14, 20])
        XCTAssertFalse(rolling.jackpot)
        let bars = SlotMachineValue(rawValue: 1)
        XCTAssertEqual([bars.left, bars.center, bars.right], [.bar, .bar, .bar])
        XCTAssertTrue(bars.jackpot)
        XCTAssertFalse(bars.is777)
        XCTAssertEqual(bars.packIndex, [5, 11, 17])
        let berries = SlotMachineValue(rawValue: 22)
        XCTAssertEqual([berries.left, berries.center, berries.right], [.berries, .berries, .berries])
        XCTAssertEqual(berries.packIndex, [6, 12, 18])
        let lemons = SlotMachineValue(rawValue: 43)
        XCTAssertEqual([lemons.left, lemons.center, lemons.right], [.lemon, .lemon, .lemon])
        let sevens = SlotMachineValue(rawValue: 64)
        XCTAssertEqual([sevens.left, sevens.center, sevens.right], [.sevenWin, .sevenWin, .sevenWin])
        XCTAssertTrue(sevens.is777)
        XCTAssertEqual(sevens.packIndex, [3, 9, 15])
        let mixed = SlotMachineValue(rawValue: 2)
        XCTAssertEqual([mixed.left, mixed.center, mixed.right], [.berries, .bar, .bar])
        XCTAssertFalse(mixed.jackpot)
        XCTAssertEqual(Set((1 ... 64).map { SlotMachineValue(rawValue: Int32($0)) }).count, 64)
    }

    func testASlotMachineIsADiceStickerRowWithTheSlotsContentAndTheDiceSize() throws {
        try cardContext { _, peer, interaction in
            for value in [nil, 1, 64] as [Int32?] {
                let message = diceMessage(chat: peer, emoji: slotsEmoji, value: value)
                let item = try XCTUnwrap(ChatCompactStickerItem.make(CGSize(width: 460, height: 0), entry: cardEntry(message), interaction: interaction, presentation: theme), "value \(String(describing: value))")
                XCTAssertTrue(item.stickerContentType == SlotsMediaContentView.self)
                _ = item.makeSize(460, oldWidth: 0)
                XCTAssertEqual(item.geometry.content.size, CGSize(width: 128, height: 128))
            }
            let dice = diceMessage(chat: peer, emoji: "\u{1F3B2}", value: 3)
            let diceItem = try XCTUnwrap(ChatCompactStickerItem.make(CGSize(width: 460, height: 0), entry: cardEntry(dice), interaction: interaction, presentation: theme))
            XCTAssertTrue(diceItem.stickerContentType == ChatDiceContentView.self)
        }
    }
}
