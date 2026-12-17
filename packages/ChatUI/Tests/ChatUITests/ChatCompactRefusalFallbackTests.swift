import AppKit
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import InAppSettings
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testRefusedAndEmptyRowsEndInAVisibleFallbackRow() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        func entry(_ message: Message) -> ChatHistoryEntry {
            .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        }
        let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
        let located = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [map])
        let location = try XCTUnwrap(ChatCompactLocationItem.make(size, entry: entry(located), interaction: interaction, presentation: theme))
        let replacement = try XCTUnwrap(ChatLoomHistoryList.refusalFallback(for: location, size: size) as? ChatHistoryContentFallbackItem)
        XCTAssertFalse(replacement.textLayout.attributedString.string.isEmpty)

        let empty = bubbleMessage(id: 2, flags: [.Incoming], peer: peer, author: peer, media: [])
        let item = ChatLoomHistoryItems.fallback(size, entry: entry(empty), interaction: interaction, presentation: theme, channelCommentButton: nil)
        XCTAssertFalse(type(of: item) == HostedRowItem.self, "never a blank row")
        XCTAssertNil(ChatHistoryContentFallbackItem.make(size, entry: entry(empty), interaction: interaction, presentation: theme, channelCommentButton: nil))
        let lastResort = try XCTUnwrap(ChatHistoryContentFallbackItem.make(size, entry: entry(empty), interaction: interaction, presentation: theme,
                                                                           channelCommentButton: nil, lastResort: true))
        XCTAssertFalse(lastResort.textLayout.attributedString.string.isEmpty)
    }

    func testFallbackRowsClearTheVerticalMonoforumSidebar() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let sidebar = ChatCompactRowGeometry.monoforumLeadingInset(vertical: true, isIncoming: true, isList: false)
        func row(_ message: Message, state: MonoforumUIState?, width: CGFloat, renderType: ChatItemRenderType = .bubble) throws -> ChatHistoryContentFallbackItem {
            let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil,
                                                      .init(nil, .init(monoforumState: state)))
            let item = try XCTUnwrap(ChatHistoryContentFallbackItem.make(NSSize(width: width, height: 0), entry: entry, interaction: interaction,
                                                                         presentation: theme, channelCommentButton: nil, lastResort: true))
            _ = item.makeSize(width, oldWidth: 0)
            return item
        }
        let incoming = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [])
        let plainIncoming = try row(incoming, state: nil, width: 460)
        let verticalIncoming = try row(incoming, state: .vertical, width: 460)
        XCTAssertTrue(verticalIncoming.isIncoming)
        XCTAssertEqual(verticalIncoming.contentFrame.minX, plainIncoming.contentFrame.minX + sidebar)
        XCTAssertEqual(try row(incoming, state: .horizontal, width: 460).contentFrame.minX, plainIncoming.contentFrame.minX)

        let outgoing = bubbleMessage(id: 2, flags: [], peer: peer, author: peer, media: [])
        let plainOutgoing = try row(outgoing, state: nil, width: 460)
        let verticalOutgoing = try row(outgoing, state: .vertical, width: 460)
        XCTAssertFalse(verticalOutgoing.isIncoming)
        XCTAssertEqual(verticalOutgoing.contentFrame, plainOutgoing.contentFrame)
        let narrowOutgoing = try row(outgoing, state: .vertical, width: 120)
        XCTAssertGreaterThanOrEqual(narrowOutgoing.contentFrame.minX, ChatCompactRowGeometry.leftInset + sidebar)

        for message in [incoming, outgoing] {
            let plainList = try row(message, state: nil, width: 460, renderType: .list)
            let verticalList = try row(message, state: .vertical, width: 460, renderType: .list)
            XCTAssertEqual(verticalList.contentFrame.minX, plainList.contentFrame.minX + sidebar)
        }
    }

    func testARefusalAppliesOnlyAtTheWidthAndThemeItWasMadeAt() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
        let message = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [map])
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let row = try XCTUnwrap(ChatCompactLocationItem.make(size, entry: entry, interaction: interaction, presentation: theme))
        let refusals = ChatLoomRefusedRows()
        XCTAssertTrue(refusals.record(row, width: 300, palette: 1))
        XCTAssertFalse(refusals.record(row, width: 300, palette: 1))
        func resolved(_ width: CGFloat, _ palette: Int) -> HostedRowItem {
            refusals.resolve([row], width: width, palette: palette, isCompact: { _ in true },
                             fallback: { HostedRowItem(size, stableId: $0.stableId) })[0]
        }
        let replacement = resolved(300, 1)
        XCTAssertFalse(replacement === row)
        XCTAssertTrue(resolved(300, 1) === replacement)
        XCTAssertTrue(resolved(520, 1) === row, "a wider list shows the real row again")
        XCTAssertTrue(resolved(300, 2) === row, "another theme shows the real row again")
        XCTAssertTrue(refusals.resolve([replacement], width: 520, palette: 1, isCompact: { _ in true }, fallback: { _ in nil })[0] === row,
                      "a list that already holds the replacement is unwrapped before the width check")
        XCTAssertEqual(ChatLoomRefusedRows.version(row), ChatLoomRefusedRows.version(row))
    }

    func testDroppingTheListReleasesTheRefusedRowAndItsReplacement() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
        let message = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [map])
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let refusals = ChatLoomRefusedRows()
        weak var originalRef: HostedRowItem?
        weak var replacementRef: HostedRowItem?
        autoreleasepool {
            let row = ChatCompactLocationItem.make(size, entry: entry, interaction: interaction, presentation: theme)!
            originalRef = row
            refusals.record(row, width: 300, palette: 1)
            let list = refusals.resolve([row], width: 300, palette: 1, isCompact: { _ in true }, fallback: { HostedRowItem(size, stableId: $0.stableId) })
            replacementRef = list[0]
            XCTAssertFalse(list[0] === row)
            let rebuilt = refusals.resolve(list, width: 300, palette: 1, isCompact: { _ in true }, fallback: { _ in nil })
            XCTAssertTrue(rebuilt[0] === list[0])
            XCTAssertEqual(refusals.resolve([], width: 300, palette: 1, isCompact: { _ in true }, fallback: { _ in nil }).count, 0)
            XCTAssertTrue(refusals.isEmpty, "a list without the row prunes its refusal")
        }
        XCTAssertNil(replacementRef, "the replacement is freed with the list")
        XCTAssertNil(originalRef, "and so is the original it was keeping alive")
    }
}
