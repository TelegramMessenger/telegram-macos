import AppKit
import BuildConfig
import ChatCore
import ChatHeaderPanels
import ChatHistoryModel
@testable import ChatInputPanel
import ChatModeTypes
import ColorPalette
import ChatMessageContent
import TelegramMedia
import HostedRows
import InAppSettings
@testable import InlineStickerLayer
@testable import InlineStickers
import InputDataUI
import InstantPageRendering
import Localization
import LoomCore; import LoomUI
import OpenSSLEncryption
import Postbox; import SwiftSignalKit
import TelegramContext; import TelegramCore; import TelegramTheme; import TelegramUtils
import LoomAppKit; import FoundationUtils; import Colors
import InputView
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testASentMessageLandsWithoutAFade() throws {
        let context = try sharedCardAccount(), peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Peer"), me = user(context.peerId, name: "Me")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history), frame = CGRect(x: 0, y: 0, width: 460, height: 160)
        func sendRow(_ ns: Int32, _ id: Int32, _ flags: MessageFlags, _ read: Bool, edited: Bool = false) throws -> ChatCompactTextItem {
            let ts: Int32 = edited ? 1_800_000_060 : 1_800_000_000
            let m = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peer.id, namespace: ns, id: id), timestamp: ts, flags: flags, author: me, text: "test", attributes: edited ? [EditedMessageAttribute(date: ts, isHidden: false)] : [], peers: SimpleDictionary([peer.id: peer, me.id: me]))
            return try XCTUnwrap(prepareRows([.MessageEntry(m, m.index, read, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())], interaction: interaction).first as? ChatCompactTextItem)
        }
        let pending = try sendRow(Namespaces.Message.Local, 1, [.Unsent], false), confirmed = try sendRow(Namespaces.Message.Cloud, 2, [], true), updated = try sendRow(Namespaces.Message.Cloud, 2, [], true, edited: true)
        let flightList = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, frame: frame, bubbleShape: .direct))
        flightList.set(newestFirst: [pending], animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
        let fKey = flightList.key(for: pending)
        flightList.set(newestFirst: [confirmed], animated: false)
        func flightLayers() throws -> [CALayer] {
            let row = try XCTUnwrap(flightList.realizedRowElement(key: fKey))
            guard case let .record(rec)? = flightList.drawnRows.registration(for: fKey)?.value else { return [] }
            let sent = try XCTUnwrap(rec["state"]?.asString), read = try XCTUnwrap(rec["read"]?.asString)
            var found: [String: CALayer] = [:]
            row.forEachDescendant { part in
                guard let layer = part.renderObject as? CALayer else { return }
                if case let .record(span)? = part.style.spans.asList?.first, span["text"]?.asString == "test" { found["body"] = layer }
                else if part.style.image == sent || part.style.image == read { found[part.style.image] = layer }
            }
            return try ["body", sent, read].map { try XCTUnwrap(found[$0], $0) }
        }
        let landed = try flightLayers()
        flightList.set(newestFirst: [updated], animated: false, morphing: [updated.stableId])
        let refreshed = try flightLayers()
        XCTAssertTrue(zip(landed, refreshed).allSatisfy { $0 === $1 })
        for layer in landed + refreshed {
            XCTAssertTrue(layer.opacity == 1 && layer.animation(forKey: kCATransition) == nil && !(layer.animationKeys() ?? []).contains { (layer.animation(forKey: $0) as? CAPropertyAnimation)?.keyPath == "opacity" })
        }
    }

    func testAnInlineStickerStartsAtItsPlace() throws {
        let context = try sharedCardAccount()
        let eWin = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        eWin.isReleasedWhenClosed = false; defer { eWin.close() }
        let eView = NSView(frame: NSRect(origin: .zero, size: eWin.frame.size)); eView.wantsLayer = true; eWin.contentView = eView
        let sFrame = CGRect(x: 42, y: 18, width: 16, height: 16)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: nil, emoji: .init(fileId: 1, file: nil, emoji: ""), size: sFrame.size, playPolicy: .playCount(2), checkStatus: true)
        sticker.frame = sFrame; try XCTUnwrap(eView.layer).addSublayer(sticker)
        CATransaction.commit(); CATransaction.flush()
        XCTAssertEqual(try XCTUnwrap(sticker.presentation()).frame, sFrame); XCTAssertNil(sticker.animation(forKey: "position"))
    }
}
