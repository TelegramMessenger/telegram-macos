import AppKit
import ChatDrawnRows
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatHistoryModel
@testable import ChatInputPanel
@testable import ChatUI

private func makePhoto(id: Int64) -> TelegramMediaImage {
    TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 480), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

extension ChatHistoryMediaModeTests {
    func testComposerAccessoriesReuseMeasuredLinesAndRetireReplacedHosts() throws {
        try cardContext { context, peer, _ in
            let message = cardMessage(id: 350, chat: peer, media: []).withUpdatedAuthor(peer).withUpdatedText("مرحبا 😀 " + String(repeating: "message ", count: 8))
            let url = "https://example.com/very-long-page-name"
            let link = ChatInputAccessoryPreview(.link(TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 1), content: .Pending(0, url)), url), context: context)
            let models: [ChatAccessoryModel] = [
                ReplyModel(message: nil, replyMessageId: message.id, context: context, replyMessage: message, forceClassic: true, usesHistoryText: true),
                ChatInputAccessoryPreview(.edit(message), context: context),
                ChatInputAccessoryPreview(.forward([message], false), context: context),
                link,
                ChatInputAccessoryPreview(.suggest(.init(amount: nil, date: nil, mode: .new)), context: context)
            ]
            let host = ChatInputAccessoryHostText()
            var previous: [String] = []
            for model in models {
                for (width, palette) in [(CGFloat(128), LoomTheme.light.identity), (CGFloat(620), LoomTheme.dark.identity)] {
                    model.measureSize(width)
                    let header = try XCTUnwrap(model.measuredHistoryHeader), body = try XCTUnwrap(model.measuredHistoryMessage)
                    host.begin()
                    let content = ChatInputAccessoryLoomContent.make(model, scale: 2, hostText: host, palette: palette)
                    host.publish()
                    guard case let .record(record) = content.value else { return XCTFail() }
                    XCTAssertTrue(previous.allSatisfy { LoomHostText.shared.entry($0) == nil })
                    previous = []
                    for (key, field) in [("header", header), ("message", body)] {
                        guard case let .record(span)? = record[key]?.asList?.first else { return XCTFail() }
                        if let id = span["host"]?.asString {
                            let registered = try XCTUnwrap(LoomHostText.shared.entry(id))
                            XCTAssertEqual(registered.layout.paletteIdentity, palette)
                            XCTAssertTrue(registered.layout.lines.first === field.layout.lines.first?.line)
                            XCTAssertEqual(registered.layout.size.width, CGFloat(try XCTUnwrap(record[key + "W"]?.asDouble)))
                            previous.append(id)
                        } else {
                            XCTAssertEqual(key, "message")
                        }
                    }
                    XCTAssertFalse(previous.isEmpty)
                    if model === link { XCTAssertEqual(previous.count, 2); XCTAssertEqual(body.layout.isTruncated, width <= 128) }
                }
            }
            host.begin(); host.publish()
            XCTAssertTrue(previous.allSatisfy { LoomHostText.shared.entry($0) == nil })
        }
    }

    func testLoomReplyThumbnailsAndCachedMeasureMatchFreshAcrossWidthsAndScripts() throws {
        installChatDrawnRowsHooksIfNeeded()
        let context = try sharedCardAccount()
        let alice = makeChatTestUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(910)), accessHash: .personal(12345), firstName: "Alice", lastName: "Smith", username: "alice")
        let peers = SimpleDictionary<PeerId, Peer>([alice.id: alice])
        func makeMsg(_ id: Int32, _ text: String, media: [Media] = []) -> Message {
            makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: alice.id, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1_800_000_000 + id, flags: [.Incoming], author: alice, text: text, media: media, peers: peers)
        }
        let presentation = ChatAccessoryPresentation(background: .clear, colors: .init(main: theme.colors.accent), enabledText: theme.colors.text, disabledText: theme.colors.grayText, quoteIcon: theme.icons[.message_quote_accent], pattern: nil, giftEmojiFileId: nil, app: theme)

        let photoMsg = makeMsg(1, "Check this photo", media: [makePhoto(id: 501)]), parent = makeMsg(2, "Nice!"), repMsg = makeMsg(3, "Another photo", media: [makePhoto(id: 502)])
        let replyModel = ReplyModel(message: parent, replyMessageId: photoMsg.id, context: context, replyMessage: photoMsg, presentation: presentation)
        replyModel.measureSize(260, sizeToFit: false)
        let replacement = ReplyModel(message: parent, replyMessageId: repMsg.id, context: context, replyMessage: repMsg, presentation: presentation)
        replacement.measureSize(260)
        let storyItem = Stories.StoredItem.item(.init(id: 42, timestamp: 100, expirationTimestamp: 2_000_000_000, media: makePhoto(id: 777), alternativeMediaList: [], mediaAreas: [], text: "Story", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil, forwardInfo: nil, music: nil, authorId: alice.id, folderIds: nil))
        let storyModel = StoryReplyModel(message: makeMsg(4, "Nice story"), storyId: StoryId(peerId: alice.id, id: 42), story: storyItem, context: context, presentation: presentation)
        storyModel.measureSize(260, sizeToFit: false)

        let scale = System.backingScale
        let bundle = try XCTUnwrap(Bundle(url: try XCTUnwrap(Bundle(for: Self.self).resourceURL).appendingPathComponent("ChatUI_ChatUI.bundle")))
        let document = try LoomScreenSource.bundled(id: "chat.preview.row", bundle: bundle).bundledDocument()
        let bounds = CGRect(origin: .zero, size: replyModel.size)
        let surface = ChatLoomReplySurface(context: context, document: document, bounds: bounds, theme: .light)
        let view = surface.view
        func paintedImage(_ thumb: ChatReplyThumbnail) throws -> CGImage {
            var artwork: Element?
            view.runtime.root.forEachDescendant { if $0.style.image == thumb.name { artwork = $0 } }
            let el = try XCTUnwrap(artwork)
            XCTAssertEqual(view.rect(of: el).size, thumb.arguments.boundingSize); XCTAssertNil(view.nativeView(for: el))
            return try XCTUnwrap(view.theme.images?(thumb.name))
        }
        for (model, thumb, color) in [(replyModel as ChatAccessoryModel, try XCTUnwrap(replyModel.thumbnail(scale: scale)), PlatformColor(.systemBlue)), (replacement as ChatAccessoryModel, try XCTUnwrap(replacement.thumbnail(scale: scale)), PlatformColor(.systemPurple)), (storyModel as ChatAccessoryModel, try XCTUnwrap(storyModel.thumbnail(scale: scale)), PlatformColor(.systemGreen))] {
            let cached = try XCTUnwrap(LoomRaster.image(in: thumb.arguments.boundingSize.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [s = thumb.arguments.boundingSize] c in c.setFillColor(color.cgColor); c.fill(CGRect(origin: .zero, size: s)) }))
            thumb.cache(TransformImageResult(cached, true), scale: scale)
            XCTAssertTrue(surface.update(model: model, frame: bounds))
            let original = try paintedImage(thumb)
            XCTAssertTrue(original === cached)
            for frame in [bounds, bounds.offsetBy(dx: 24, dy: 8), bounds.insetBy(dx: -20, dy: 0)] {
                XCTAssertTrue(surface.update(model: model, frame: frame))
                XCTAssertTrue(try paintedImage(thumb) === original)
            }
        }
        XCTAssertFalse(surface.update(model: nil, frame: .zero))
        XCTAssertNil(view.element(id: "preview-reply")); XCTAssertTrue(view.subviews.isEmpty)

        let samples: [(String, [Media], EngineMessageReplyQuote?, Bool)] = [
            ("Hi", [], nil, false), ("", [], nil, false),
            ("A much longer reply message that will definitely truncate at narrow bubble widths and stay single line when wide enough", [], nil, false),
            ("Photo caption", [makePhoto(id: 1)], nil, false), ("Side accessory photo", [makePhoto(id: 2)], nil, true),
            ("مرحبا بالعالم هذه رسالة عربية", [], nil, false), ("שלום עולם", [makePhoto(id: 3)], nil, false),
            ("Long quote", [], EngineMessageReplyQuote(text: "A multi-line quoted text that wraps across several lines when constrained to narrow widths and unwraps when wide", offset: nil, entities: [], media: nil), false),
            ("Multilingual quote", [makePhoto(id: 4)], EngineMessageReplyQuote(text: "✨ שלום world", offset: nil, entities: [.init(range: 0 ..< 1, type: .CustomEmoji(stickerPack: nil, fileId: 701)), .init(range: 2 ..< 6, type: .Bold)], media: nil), false)
        ]
        for (i, sample) in samples.enumerated() {
            let rm = makeMsg(Int32(300 + i), sample.0, media: sample.1), pm = makeMsg(Int32(400 + i), "Reply")
            let cached = ReplyModel(message: pm, replyMessageId: rm.id, context: context, replyMessage: rm, quote: sample.2, presentation: presentation)
            let history = ReplyModel(message: pm, replyMessageId: rm.id, context: context, replyMessage: rm, quote: sample.2, presentation: presentation, usesHistoryText: true)
            cached.isSideAccessory = sample.3; history.isSideAccessory = sample.3
            for (width, fit) in [(CGFloat(360), true), (260, false), (120, false), (300, true), (420, false)] {
                cached.measureSize(width, sizeToFit: fit); history.measureSize(width, sizeToFit: fit)
                let fresh = ReplyModel(message: pm, replyMessageId: rm.id, context: context, replyMessage: rm, quote: sample.2, presentation: presentation)
                fresh.isSideAccessory = sample.3; fresh.measureSize(width, sizeToFit: fit)
                XCTAssertEqual(cached.size, fresh.size); XCTAssertEqual(history.size, fresh.size)
                for (text, cutout) in [(history.measuredHistoryHeader, nil), (history.measuredHistoryMessage, history.cutout)] {
                    let t = try XCTUnwrap(text)
                    let expected = TelegramTextLayout(t.layout.string, width: t.constrainedWidth, lineLimit: Int(t.lineLimit), cutouts: cutout ?? .init())
                    XCTAssertEqual(t.layout.size, expected.size); XCTAssertEqual(t.layout.lines.map(\.frame), expected.lines.map(\.frame)); XCTAssertEqual(t.layout.embeddedItems.map(\.rect), expected.embeddedItems.map(\.rect))
                }
                for model in [cached, history] {
                    for (m, e) in zip([model.measuredHistoryHeader, model.measuredHistoryMessage], [fresh.measuredHistoryHeader, fresh.measuredHistoryMessage]) {
                        let ml = try XCTUnwrap(m).layout, el = try XCTUnwrap(e).layout
                        XCTAssertEqual(ml.string.string, el.string.string); XCTAssertEqual(ml.size, el.size); XCTAssertEqual(ml.isTruncated, el.isTruncated)
                        XCTAssertEqual(ml.lines.map(\.frame), el.lines.map(\.frame)); XCTAssertEqual(ml.lines.map(\.range), el.lines.map(\.range)); XCTAssertEqual(ml.embeddedItems.map(\.rect), el.embeddedItems.map(\.rect))
                    }
                }
            }
        }
    }
}
