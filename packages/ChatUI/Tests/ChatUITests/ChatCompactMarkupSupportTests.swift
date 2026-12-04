import XCTest
import ChatHistoryModel
import ChatModeTypes
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
@testable import ChatUI

final class ChatCompactMarkupSupportTests: XCTestCase {
    private let botId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_857_803_525))

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func entry(_ buttons: [ReplyMarkupButton]) -> (Message, ChatHistoryEntry) {
        let markup = ReplyMarkupMessageAttribute(rows: [ReplyMarkupRow(buttons: buttons)], flags: [.inline], placeholder: nil)
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: botId, namespace: Namespaces.Message.Cloud, id: 3_877_785),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000,
                              flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                              author: nil, text: "A licensed casino is now on Telegram\n\nTry it", attributes: [markup], media: [], peers: SimpleDictionary(),
                              associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return (message, .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init()))
    }

    func testStyledButtonWithACustomEmojiIconStaysDrawable() throws {
        let styled = ReplyMarkupButton(title: "Tonplay", titleWhenForwarded: nil, action: .url("https://telegram.me/tonplay/dapp"),
                                       style: ReplyMarkupButton.Style(color: .primary, iconFileId: 5_368_324_170_671_202_286))
        let (message, entry) = entry([styled])
        XCTAssertTrue(ChatCompactChrome.markupSupported(message))
        let first = ChatCompactChrome.markupSource(message, entry: entry, presentation: theme, isIncoming: false)
        XCTAssertTrue(first.supported)
        XCTAssertEqual(first.source?.rows.first?.count, 1)
        let rebuilt = ChatCompactChrome.markupSource(message, entry: entry, presentation: theme, isIncoming: false)
        XCTAssertTrue(rebuilt.supported)
        XCTAssertEqual(rebuilt.source?.rows.first?.first?.title.string, clown_space + "Tonplay")
        let layout = try XCTUnwrap(rebuilt.source.flatMap { ChatCompactChrome.markup($0, width: 280, scale: 2) })
        XCTAssertEqual(layout.rows.first?.count, 1)
    }

    func testSuggestedPostCommandsStayOutsideTheDrawnKeyboard() {
        let command = ReplyMarkupButton(title: "Approve", titleWhenForwarded: nil, action: .url(SuggestedPostMessageAttribute.commandApprove), style: nil)
        let (message, _) = entry([command])
        XCTAssertFalse(ChatCompactChrome.markupSupported(message))
    }
}

extension ChatHistoryMediaModeTests {
    func testRichMessageCallbackWorksWithoutAReplyKeyboard() throws {
        try cardContext { _, peer, interaction in
            let payload = MemoryBuffer(data: Data("ping".utf8))
            let callback = InstantPageButton(text: .plain("Callback"), action: .callback(requiresPassword: false, data: payload), color: nil)
            let url = InstantPageButton(text: .plain("Open URL"), action: .url("https://telegram.org"), color: nil)
            let page = InstantPage(blocks: [.paragraph(.plain("Tap a button:")), .buttonRow(alignment: .left, buttons: [callback, url])],
                                   media: [:], isComplete: true, rtl: false, url: "", views: nil)
            let message = cardMessage(chat: peer, media: []).withUpdatedAuthor(peer).withUpdatedFlags([.Incoming])
                .withUpdatedAttributes([RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)])
            let width: CGFloat = 460
            let item = try XCTUnwrap(prepareRows([cardEntry(message)], interaction: interaction, width: width).first as? ChatCompactTextItem)
            let bubble = try XCTUnwrap(item.textRowLayout(width: width, textOffset: 0))
            let anchor = try XCTUnwrap(bubble.extras.anchors.first { $0.id == "richtext:button:0" })
            let center = CGPoint(x: anchor.frame.midX, y: anchor.frame.midY)
            let frame = CGRect(x: 0, y: 0, width: width, height: item.height)
            let target = ChatLoomDrawnRowTarget(key: 1, item: item, actions: .compactMessage(item, message: message), row: frame, dx: 0,
                                               bubble: bubble.backdrop.frame, time: nil, texts: [], body: nil, selectables: [],
                                               regions: bubble.extras.regions, anchors: bubble.extras.anchors)
            var callbacks: [MemoryBuffer] = []
            interaction.requestMessageActionCallback = { id, isWebApp, callback in
                XCTAssertEqual(id, message.id)
                XCTAssertFalse(isWebApp)
                XCTAssertEqual(callback?.requiresPassword, false)
                if let callback { callbacks.append(callback.data) }
            }

            XCTAssertTrue(ChatLoomDrawnRegionActions.activateAnchor(target: target, local: center, pressed: center, clickCount: 1))
            XCTAssertEqual(callbacks, [payload])
        }
    }

    func testReceiptAttachmentDrawsApproveAndRejectButtons() throws {
        try withContext { context in
            let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(9_310_002))
            let group = TelegramGroup(id: groupId, title: "Receipt verification", photo: [], participantCount: 3, role: .member,
                                      membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
            let sender = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9_310_003)), name: "Receipt bot")
            let interaction = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_310_001), partialReference: nil,
                                         resource: LocalFileMediaResource(fileId: 9_310_001), previewRepresentations: [], videoThumbnails: [],
                                         immediateThumbnailData: nil, mimeType: "application/pdf", size: 2048,
                                         attributes: [.FileName(fileName: "Receipt.pdf")], alternativeRepresentations: [])
            let buttons = ["Approve", "Reject"].enumerated().map { index, title in
                ReplyMarkupButton(title: title, titleWhenForwarded: nil,
                                  action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([UInt8(index)]))), style: nil)
            }
            let markup = ReplyMarkupMessageAttribute(rows: [.init(buttons: buttons)], flags: [.inline], placeholder: nil)
            let plain = cardMessage(chat: group, media: [file], peers: [sender]).withUpdatedAuthor(sender).withUpdatedFlags([.Incoming])
            let message = plain.withUpdatedAttributes([markup])
            let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ChatUI/Loom/chat.history.list.drawn.loomb")
            let document = try Document(data: LoomScreenBuild.binary(at: source, profile: .telegram))
            for renderType in [ChatItemRenderType.bubble, .list] {
                let width: CGFloat = 460
                let entry = ChatHistoryEntry.MessageEntry(message, message.index, false, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                let plainEntry = ChatHistoryEntry.MessageEntry(plain, plain.index, false, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                let item = try XCTUnwrap(prepareRows([entry], interaction: interaction, width: width).first as? ChatCompactAttachmentItem)
                let plainItem = try XCTUnwrap(prepareRows([plainEntry], interaction: interaction, width: width).first as? ChatCompactAttachmentItem)
                let drawn = try XCTUnwrap(item.audioRow(width: width, live: nil))
                XCTAssertGreaterThan(item.height, plainItem.height, "\(renderType)")
                let scope = ChatLoomDrawnRows(textOffset: 0)
                let admission = drawn.admit(key: 1, prefix: "receipt", palette: LoomTheme.light.identity, registry: scope.registry, images: ChatLoomBubbleImages(limit: 64),
                                            shape: .masked, remainingEntries: 64, remainingCost: 1 << 20)
                guard case let .registered(row) = admission else { return XCTFail("Receipt row admission failed in \(renderType) mode") }
                XCTAssertEqual(row.anchors.map(\.id), ["markup:0:0", "markup:0:1"], "\(renderType)")
                let frame = CGRect(x: 0, y: 0, width: width, height: item.height)
                var ui = LoomUIContext(theme: .light, localize: { $0 })
                ui.libraries = ui.libraries.merged(with: scope.libraries())
                let view = LoomView(document: document, context: ui, frame: frame, trust: .app, rendersInitially: false, hostTextRegistry: scope.registry)
                scope.setVerification(key: 1, revision: 1, value: row.value)
                view.runtime.set("rows", .list([.record(LoomRecord(shape: ChatLoomHistoryList.drawnRowShape,
                                                                    values: [.double(item.height), .int(0), .int(1), .int(1), .null]))]))
                view.updateNow()
                XCTAssertNotNil(view.element(id: "mk0_0"))
                XCTAssertNotNil(view.element(id: "mk0_1"))

                let target = ChatLoomDrawnRowTarget(key: 1, item: item, actions: .compactMessage(item, message: message), row: frame, dx: 0,
                                                   bubble: item.chromeBubble, time: nil, texts: [], body: nil, selectables: [], regions: row.regions, anchors: row.anchors)
                var clicked: [MemoryBuffer] = []
                interaction.requestMessageActionCallback = { id, isWebApp, callback in
                    XCTAssertEqual(id, message.id)
                    XCTAssertFalse(isWebApp)
                    if let callback { clicked.append(callback.data) }
                }
                for (_, buttonFrame) in row.anchors {
                    XCTAssertTrue(frame.contains(buttonFrame))
                    let center = CGPoint(x: buttonFrame.midX, y: buttonFrame.midY)
                    XCTAssertTrue(ChatLoomDrawnRegionActions.activateAnchor(target: target, local: center, pressed: center, clickCount: 1))
                }
                XCTAssertEqual(clicked, [MemoryBuffer(data: Data([0])), MemoryBuffer(data: Data([1]))])
                interaction.requestMessageActionCallback = { _, _, _ in }
            }
        }
    }
}
