import LoomApp; import Foundation
import InputDataUI
import TelegramCore
import XCTest
@testable import ChatHistoryModel
@testable import ChatInputPanel
@testable import ChatUI

private func makePhoto(id: Int64) -> TelegramMediaImage {
    TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: id), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 480), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

extension ChatHistoryMediaModeTests {
    func testLoomReplyThumbnailsAndCachedMeasureMatchFreshAcrossWidthsAndScripts() throws {
        let context = try sharedCardAccount()
        let alice = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(910)), accessHash: .personal(12345), firstName: "Alice", lastName: "Smith", username: "alice")
        let peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>([alice.id: alice])
        func makeMsg(_ id: Int32, _ text: String, media: [EngineRawMedia] = []) -> EngineRawMessage {
            makeChatTestMessage(stableId: UInt32(id), id: EngineMessage.Id(peerId: alice.id, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1_800_000_000 + id, flags: [.Incoming], author: alice, text: text, media: media, peers: peers)
        }
        let presentation = ChatAccessoryPresentation(background: .clear, colors: .init(main: theme.colors.accent), enabledText: theme.colors.text, disabledText: theme.colors.grayText, quoteIcon: theme.icons[.message_quote_accent], pattern: nil, giftEmojiFileId: nil, app: theme)

        let photoMsg = makeMsg(1, "Check this photo", media: [makePhoto(id: 501)]), parent = makeMsg(2, "Nice!"), repMsg = makeMsg(3, "Another photo", media: [makePhoto(id: 502)])
        let replyModel = ReplyModel(message: parent, replyMessageId: photoMsg.id, context: context, replyMessage: photoMsg, presentation: presentation)
        replyModel.measureSize(260, sizeToFit: false)
        let replacement = ReplyModel(message: parent, replyMessageId: repMsg.id, context: context, replyMessage: repMsg, presentation: presentation)
        replacement.measureSize(260)
        let storyItem = Stories.StoredItem.item(.init(id: 42, timestamp: 100, expirationTimestamp: 2_000_000_000, media: makePhoto(id: 777), alternativeMediaList: [], mediaAreas: [], text: "Story", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil, paid: nil, myPaidReactionCount: 0, myPaidReactionPrivacy: nil, forwardInfo: nil, music: nil, authorId: alice.id, folderIds: nil))
        let storyModel = StoryReplyModel(message: makeMsg(4, "Nice story"), storyId: EngineStoryId(peerId: alice.id, id: 42), story: storyItem, context: context, presentation: presentation)
        storyModel.measureSize(260, sizeToFit: false)

        let scale = System.backingScale
        let document = try LoomScreenSource.bundled(id: "chat.preview.row", bundle: ChatUIResources.bundle).bundledDocument()
        let bounds = CGRect(origin: .zero, size: replyModel.size)
        let surface = ChatLoomReplySurface(context: context, document: document, bounds: bounds, theme: .light)
        let view = surface.view
        func paintedImage(_ thumb: ChatReplyThumbnail) throws -> LoomPixelImage {
            let el = try XCTUnwrap(view.elements(where: { $0.style.image == thumb.name }).last)
            XCTAssertEqual(view.rect(of: el).size, thumb.arguments.boundingSize); XCTAssertNil(view.nativeView(for: el))
            return try XCTUnwrap(view.theme.images?(thumb.name))
        }
        for (model, thumb, color) in [(replyModel as ChatAccessoryModel, try XCTUnwrap(replyModel.thumbnail(scale: scale)), PlatformColor(0x007AFF)), (replacement as ChatAccessoryModel, try XCTUnwrap(replacement.thumbnail(scale: scale)), PlatformColor(0xAF52DE)), (storyModel as ChatAccessoryModel, try XCTUnwrap(storyModel.thumbnail(scale: scale)), PlatformColor(0x34C759))] {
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

        let samples: [(String, [EngineRawMedia], EngineMessageReplyQuote?, Bool)] = [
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
            cached.isSideAccessory = sample.3
            for (width, fit) in [(CGFloat(360), true), (260, false), (120, false), (300, true), (420, false)] {
                cached.measureSize(width, sizeToFit: fit)
                let fresh = ReplyModel(message: pm, replyMessageId: rm.id, context: context, replyMessage: rm, quote: sample.2, presentation: presentation)
                fresh.isSideAccessory = sample.3; fresh.measureSize(width, sizeToFit: fit)
                XCTAssertEqual(cached.size, fresh.size)
                for (text, cutout) in [(cached.measuredHistoryHeader, nil), (cached.measuredHistoryMessage, cached.cutout)] {
                    let t = try XCTUnwrap(text)
                    let expected = TelegramTextLayout(t.layout.string, width: t.constrainedWidth, lineLimit: Int(t.lineLimit), cutouts: cutout ?? .init())
                    XCTAssertEqual(t.layout.size, expected.size); XCTAssertEqual(t.layout.lines.map(\.frame), expected.lines.map(\.frame)); XCTAssertEqual(t.layout.embeddedItems.map(\.rect), expected.embeddedItems.map(\.rect))
                }
                for (m, e) in zip([cached.measuredHistoryHeader, cached.measuredHistoryMessage], [fresh.measuredHistoryHeader, fresh.measuredHistoryMessage]) {
                    let ml = try XCTUnwrap(m).layout, el = try XCTUnwrap(e).layout
                    XCTAssertEqual(ml.string.string, el.string.string); XCTAssertEqual(ml.size, el.size); XCTAssertEqual(ml.isTruncated, el.isTruncated)
                    XCTAssertEqual(ml.lines.map(\.frame), el.lines.map(\.frame)); XCTAssertEqual(ml.lines.map(\.range), el.lines.map(\.range)); XCTAssertEqual(ml.embeddedItems.map(\.rect), el.embeddedItems.map(\.rect))
                }
            }
        }

        let wasRTL = LoomView.interfaceRightToLeft
        defer { LoomView.setInterfaceRightToLeft(wasRTL) }
        LoomView.setInterfaceRightToLeft(false)
        let arabicMsg = makeMsg(901, "صورة من التجربة", media: [makePhoto(id: 509)])
        let rtlModel = ReplyModel(message: parent, replyMessageId: arabicMsg.id, context: context, replyMessage: arabicMsg, presentation: presentation)
        rtlModel.measureSize(260, sizeToFit: true)
        let ltr = try XCTUnwrap(rtlModel.measuredHistoryMessage?.layout)
        XCTAssertTrue(ltr.cutouts.topLeading == CGSize(width: 36, height: 18) && ltr.cutouts.topTrailing == nil)
        LoomView.setInterfaceRightToLeft(true)
        rtlModel.measureSize(260, sizeToFit: true)
        let rtl = try XCTUnwrap(rtlModel.measuredHistoryMessage?.layout), rtlX = try XCTUnwrap(rtl.glyphOrigins().first?.x)
        XCTAssertTrue(rtl.cutouts.topTrailing == CGSize(width: 36, height: 18) && rtl.cutouts.topLeading == nil)
        XCTAssertTrue(rtlX >= 0 && rtlX + rtl.lines[0].frame.width <= rtl.size.width - 36)
        XCTAssertTrue(rtl.glyphOrigins(drawingSize: rtl.size) == rtl.glyphOrigins() && ChatLoomPreparedText(rtl).hostLayout()?.size == rtl.size)
        replyModel.measureSize(260, sizeToFit: true)
        let latin = try XCTUnwrap(replyModel.measuredHistoryMessage?.layout)
        XCTAssertTrue(try XCTUnwrap(latin.glyphOrigins().first?.x) == 0 && latin.lines[0].frame.width <= latin.size.width - 36)
        let quote = NSMutableAttributedString(attributedString: .initialize(string: "صورة\nسطر ثان أطول تحت الصورة المصغرة في الرد", color: .black, font: .normal(.text)))
        quote.addAttribute(TextInputAttributes.embedded, value: NSObject(), range: NSRange(location: 3, length: 1))
        let ql = TelegramTextLayout(quote, width: 220, lineLimit: 8, cutouts: ChatAccessoryPlate().cutout)
        XCTAssertTrue(ql.glyphOrigins()[0].x + ql.lines[0].frame.width <= ql.size.width - 36 && ql.glyphOrigins()[1].x + ql.lines[1].frame.width > ql.size.width - 36)
        XCTAssertLessThanOrEqual(try XCTUnwrap(ql.embeddedItems.first?.rect.maxX), ql.size.width - 36)
    }
}
