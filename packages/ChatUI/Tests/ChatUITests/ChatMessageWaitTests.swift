import ChatCore
import LocalAnimations
import LoomUI
import Foundation; import LoomSignalBridge; import PlatformServices; import FoundationUtils; import Colors
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import ChatCompactRows
@testable import ChatUI

private final class MessageWrite<E> {
    var starts = 0, disposals = 0
    var subscriber: Subscriber<Int, E>?
    var signal: Signal<Int, E> {
        Signal { [weak self] sub in self?.starts += 1; self?.subscriber = sub; return ActionDisposable { self?.disposals += 1 } }
    }
}

extension ChatHistoryMediaModeTests {
    private func spinMainQueue(_ seconds: Double) {
        let done = expectation(description: "main")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 2)
    }

    private func withMessageWaitFixture(_ body: (ChatInteraction, MessageId, () -> [Bool]) throws -> Void) throws {
        let context = try sharedCardAccount()
        let prev = context.playbackWindow
        context.playbackWindow = UITestBootstrap.window(size: CGSize(width: 400, height: 300))
        defer { context.playbackWindow = prev }
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        let interaction = ChatInteraction(chatLocation: .peer(peerId), context: context, mode: .history)
        var states: [Bool] = []
        let progress = LoomSpinnerBinding { states.append($0) }
        interaction.messageProgress = { _ in progress }
        try body(interaction, MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 7), { states })
    }

    func testMessageWaitLifecycleFailureDisposalClosingAndDelay() throws {
        try withMessageWaitFixture { interaction, messageId, states in
            let write = MessageWrite<NoError>()
            var received: [Int] = [], completed = false
            let work = try XCTUnwrap(interaction.messageWait(write.signal, on: messageId)).start(next: { received.append($0) }, completed: { completed = true })
            XCTAssertNil(interaction.messageWait(write.signal, on: messageId))
            XCTAssertNotNil(interaction.messageWait(write.signal, on: MessageId(peerId: messageId.peerId, namespace: messageId.namespace, id: 8)))
            XCTAssertTrue(write.starts == 1 && states().isEmpty)
            spinMainQueue(LoomSpinnerBinding.control + 0.1)
            XCTAssertEqual(states(), [true])
            write.subscriber?.putNext(5); write.subscriber?.putCompletion(); spinMainQueue(0.05)
            XCTAssertTrue(received == [5] && completed && states() == [true, false])
            XCTAssertNotNil(interaction.messageWait(write.signal, on: messageId)); work.dispose()
        }

        try withMessageWaitFixture { interaction, messageId, states in
            let fail = MessageWrite<String>()
            var failure: String?
            let wFail = try XCTUnwrap(interaction.messageWait(fail.signal, on: messageId)).start(error: { failure = $0 })
            fail.subscriber?.putError("failed"); spinMainQueue(LoomSpinnerBinding.control + 0.1)
            XCTAssertTrue(failure == "failed" && states().isEmpty && interaction.messageWait(fail.signal, on: messageId) != nil); wFail.dispose()

            let first = MessageWrite<NoError>()
            try XCTUnwrap(interaction.messageWait(first.signal, on: messageId)).start().dispose()
            XCTAssertEqual(first.disposals, 1)
            let second = MessageWrite<NoError>()
            let next = try XCTUnwrap(interaction.messageWait(second.signal, on: messageId)).start()
            spinMainQueue(0.05)
            XCTAssertTrue(interaction.messageWait(second.signal, on: messageId) == nil && second.disposals == 0 && states().isEmpty)
            next.dispose()

            var linkStates: [Bool] = []
            let link = LoomSpinnerBinding { linkStates.append($0) }
            let linkWork = try XCTUnwrap(interaction.messageWait(MessageWrite<NoError>().signal, on: messageId, progress: link)).start()
            spinMainQueue(LoomSpinnerBinding.link + 0.05); XCTAssertEqual(linkStates, [])
            spinMainQueue(LoomSpinnerBinding.control); XCTAssertEqual(linkStates, [true]); XCTAssertEqual(states(), [])
            linkWork.dispose(); XCTAssertEqual(linkStates, [true, false])
        }

        try withMessageWaitFixture { interaction, messageId, states in
            let closing = MessageWrite<NoError>()
            let wClose = try XCTUnwrap(interaction.messageWait(closing.signal, on: messageId, progress: nil)).start()
            spinMainQueue(LoomSpinnerBinding.control + 0.1); XCTAssertEqual(states(), [true])
            interaction.sendPlainText = { _ in XCTFail() }; interaction.openInfo = { _, _, _, _ in XCTFail() }
            interaction.endEmbeddedSession(); interaction.sendPlainText("late"); interaction.openInfo(messageId.peerId, true, nil, nil)
            XCTAssertTrue(closing.disposals == 1 && states() == [true, false] && interaction.messageWait(closing.signal, on: messageId) != nil); wClose.dispose()
        }

        try withMessageWaitFixture { interaction, messageId, _ in
            var ephemeralStates: [Bool] = [], opened = 0
            interaction.messageProgress = { _ in LoomSpinnerBinding { ephemeralStates.append($0) } }
            let fast = MessageWrite<NoError>()
            let wFast = try XCTUnwrap(interaction.messageWait(fast.signal, on: messageId)).start(next: { _ in opened += 1 })
            spinMainQueue(0.05); fast.subscriber?.putNext(1); fast.subscriber?.putCompletion()
            spinMainQueue(LoomSpinnerBinding.control + 0.1)
            XCTAssertTrue(opened == 1 && ephemeralStates.isEmpty); wFast.dispose()
            let slow = MessageWrite<NoError>()
            let wSlow = try XCTUnwrap(interaction.messageWait(slow.signal, on: messageId)).start(next: { _ in opened += 1 })
            spinMainQueue(LoomSpinnerBinding.control + 0.1); XCTAssertEqual(ephemeralStates, [true])
            slow.subscriber?.putNext(2); slow.subscriber?.putCompletion(); spinMainQueue(0.05)
            XCTAssertTrue(opened == 2 && ephemeralStates == [true, false] && interaction.messageWait(slow.signal, on: messageId) != nil); wSlow.dispose()
        }
    }

    func testAClickAnywhereOnAGiftPreviewSweepsTheCardNotTheBubble() throws {
        try cardContext { _, peer, interaction in
            let url = "https://t.me/nft/pepe-1"
            let uniqueGift = StarGift.UniqueGift(id: 7_770_299, giftId: 1, title: "Desk Calendar", number: 42, slug: "DeskCalendar-42", owner: .name("Service Lab"), attributes: [.model(name: "Calendar", file: LocalAnimatedSticker.gift.file, rarity: .permille(5), crafted: false)], availability: .init(issued: 100, total: 1000), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
            let content = TelegramMediaWebpageLoadedContent(url: url, displayUrl: "t.me/nft/pepe-1", hash: 1, type: "telegram_nft", websiteName: "Telegram", title: "Plush Pepe", text: "A collectible gift.", embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [.starGift(.init(gift: .unique(uniqueGift)))], instantPage: nil)
            let message = cardMessage(chat: peer, media: [TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 1), content: .Loaded(content))]).withUpdatedText(url)
            let width: CGFloat = 460
            let item = try XCTUnwrap(prepareRows([bubbleTestEntry(message, isRead: false)], interaction: interaction, width: width).first as? ChatCompactTextItem)
            let layout = try XCTUnwrap(item.textRowLayout(width: width, textOffset: 0))
            let card = try XCTUnwrap(layout.extras.anchors.first { $0.id == "webpage" })
            let target = ChatLoomDrawnRowTarget(key: 1, item: item, actions: .compactMessage(item, message: message), row: CGRect(x: 0, y: 0, width: width, height: item.height), dx: 0, bubble: layout.backdrop.frame, time: nil, texts: [], body: nil, selectables: [], regions: layout.extras.regions, anchors: layout.extras.anchors)
            for id in ["webpage:media", "webpage:action"] {
                let anchor = try XCTUnwrap(layout.extras.anchors.last { $0.id == id }, id)
                let center = CGPoint(x: anchor.frame.midX, y: anchor.frame.midY)
                guard case let .block(frame, _)? = ChatLoomDrawnLinkProgress.anchorPart(target, local: center, pressed: center) else { return XCTFail(id) }
                XCTAssertTrue(frame == card.frame && frame.height < layout.backdrop.frame.height, id)
            }
        }
    }
}
