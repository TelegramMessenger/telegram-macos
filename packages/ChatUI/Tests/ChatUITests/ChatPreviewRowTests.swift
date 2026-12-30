import ChatCore
import Foundation
import LoomUI
import ChatHistoryModel
import HostedRows
import InlineText
import InputDataUI
import LoomCore
import Strings
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import FoundationUtils; import Colors
import LoomSignalBridge
import PlatformServices
import InputView
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func tagEntry(_ tag: String?, renderType: ChatItemRenderType, text: String = "Reinhardt, we need to find you some new tunes.",
                  attributes: [EngineMessage.Attribute] = [], replyTo: EngineRawMessage? = nil, storyStats: EnginePeerStoryStats? = nil, flags: EngineMessage.Flags = .Incoming, hasAuthor: Bool = true) -> ChatHistoryEntry {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0))
        let group = makeChatTestGroup(id: peerId, title: "Group", participantCount: 3)
        let author = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3)), name: "Sender")
        var associated = EngineSimpleDictionary<EngineMessage.Id, EngineRawMessage>(), attributes = attributes
        if let replyTo { associated[replyTo.id] = replyTo; attributes.append(ReplyMessageAttribute(messageId: replyTo.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)) }
        let msg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000,
                                      flags: flags, author: hasAuthor ? author : nil, text: text, attributes: attributes,
                                      peers: EngineSimpleDictionary([peerId: group, author.id: author]), associatedMessages: associated)
        return .MessageEntry(msg, msg.index, true, renderType, .Full(rank: tag, rankType: tag == nil ? .none : .admin, header: .normal), nil, .init(nil, .init(authorStoryStats: storyStats)))
    }

    func previewInteraction(selects: Bool = false) throws -> ChatInteraction {
        let i = ChatInteraction(chatLocation: .peer(EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0))), context: try sharedCardAccount(), isLogInteraction: true, disableSelectAbility: !selects)
        i.isMemberTagPreview = true; return i
    }
    func previewItem(_ entry: ChatHistoryEntry, interaction: ChatInteraction) throws -> ChatCompactTextItem {
        let item = try XCTUnwrap(ChatMessagePreview.makeRow(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme) as? ChatCompactTextItem)
        _ = item.makeSize(460, oldWidth: 0); return item
    }
    func previewView(_ item: ChatCompactTextItem) throws -> LoomPlatformView {
        let frame = CGRect(x: 0, y: 0, width: item.width, height: item.height)
        let mount = try XCTUnwrap(ChatDirectPreviewMount(item: item, frame: frame)); PreviewRowMounts.live.append(mount)
        let host = LoomHostView(frame: frame); host.addSubview(mount.view); host.layoutSubtreeIfNeeded(); return host
    }
    func rebind(_ host: LoomPlatformView, _ item: ChatCompactTextItem) {
        guard let mount = PreviewRowMounts.live.last(where: { $0.view.superview === host }) else { return XCTFail() }
        _ = mount.bind(item, in: mount.view.frame, animated: false)
    }
    func descendants<T: LoomPlatformView>(_ type: T.Type, in view: LoomPlatformView) -> [T] { view.subviews.flatMap { ([$0 as? T].compactMap { $0 }) + descendants(type, in: $0) } }
    func previewReplySurface(in row: LoomPlatformView) -> LoomView? { descendants(LoomView.self, in: row).first { $0.element(id: "preview-reply") != nil } }
    func previewParagraph(in row: LoomPlatformView) -> LoomView? { descendants(LoomView.self, in: row).first { $0.element(id: "body-ink") != nil && $0.nativeParagraphText != nil } }

    func testMemberTagFallbackNewsUnmeasuredAndMotion() throws {
        let interaction = try previewInteraction()
        for renderType: ChatItemRenderType in [.bubble, .list] {
            let item = try previewItem(tagEntry("Captain", renderType: renderType), interaction: interaction)
            let view = try previewView(item)
            let row = try XCTUnwrap(view.subviews.compactMap { $0 as? LoomView }.first { $0.runtime.value(of: "previewRowRoot")?.isTruthy == true })
            let backdrop = row.subviews.compactMap { $0 as? LoomView }.first { $0.element(id: "preview-backdrop") != nil }
            XCTAssertEqual(backdrop == nil || backdrop?.isHidden == true, !item.isBubbled)
            if let backdrop, item.isBubbled { XCTAssertTrue(row.subviews.first === backdrop && backdrop.hitTest(CGPoint(x: backdrop.frame.midX, y: backdrop.frame.midY)) == nil) }
            let header = try XCTUnwrap(item.isList ? item.listHeader : item.chrome.header)
            let name = try XCTUnwrap(row.element(id: "preview-author-1")), badge = try XCTUnwrap(row.element(id: "preview-admin-badge-ink-1"))
            let author = try XCTUnwrap(item.isList ? item.listAuthor : header.author)
            XCTAssertTrue(row.rect(of: name).size == author.layoutSize && row.hostedLayers == nil)
            XCTAssertTrue(try row.rect(of: badge).size == XCTUnwrap(header.badge).layoutSize && badge.style.accessibilityRole == "staticText" && badge.style.accessibilityValue.asString == "Captain" && badge.style.hitThrough)
            if !item.isList { XCTAssertGreaterThan(row.rect(of: badge).minX, row.rect(of: name).maxX) }
            XCTAssertEqual(previewParagraph(in: view)?.nativeParagraphText?.string, item.text.string)
        }

        let newsProt = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: tagEntry(nil, renderType: .list, flags: [.Incoming, .CopyProtected]), interaction: interaction, presentation: theme, channelCommentButton: nil, preview: .news))
        XCTAssertTrue(newsProt.isNewsPreview && !newsProt.mountsOrdinaryPreviewDirectly && newsProt.mountPreview(in: .zero) == nil)
        let newsFrame = CGRect(x: -12, y: -8, width: newsProt.width, height: max(newsProt.height, 1))
        let newsMount = try XCTUnwrap(ChatDirectPreviewMount(item: newsProt, frame: newsFrame, news: true))
        XCTAssertTrue(newsMount.view.frame == newsFrame && newsMount.bind(newsProt, in: newsFrame, animated: false))
        XCTAssertFalse(try XCTUnwrap(ChatDirectPreviewMount(item: newsProt, frame: newsFrame, news: false)).bind(newsProt, in: newsFrame, animated: false))
        let cropped = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: tagEntry(nil, renderType: .list), interaction: interaction, presentation: theme, channelCommentButton: nil, preview: .news))
        _ = cropped.makeSize(460, oldWidth: 0)
        let croppedMount = try XCTUnwrap(ChatDirectPreviewMount(item: cropped, frame: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height), news: true))
        XCTAssertTrue(previewReplySurface(in: croppedMount.view) == nil && previewParagraph(in: croppedMount.view) != nil)

        let peer = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(4)), name: "Alice")
        let entry = tagEntry("Captain", renderType: .bubble, replyTo: cardMessage(id: 8, chat: peer, media: []).withUpdatedText("Previous message"))
        let size = CGSize(width: 460, height: 72), frame = CGRect(origin: .zero, size: size)
        let unmeas = try XCTUnwrap(ChatMessagePreview.makeRow(size, entry: entry, interaction: interaction, presentation: theme) as? ChatCompactTextItem)
        let mount = try XCTUnwrap(unmeas.mountPreview(in: frame)), mv = mount.view
        XCTAssertTrue(unmeas.previewText == nil && mv.frame == frame && previewParagraph(in: mv) == nil)
        _ = unmeas.makeSize(size.width, oldWidth: 0)
        let measured = CGRect(x: 0, y: 0, width: unmeas.width, height: unmeas.height)
        XCTAssertTrue(mount.bind(unmeas, in: measured, animated: false))
        let para = try XCTUnwrap(previewParagraph(in: mv)), bodyFrame = para.frame, rep = try XCTUnwrap(previewReplySurface(in: mv))
        XCTAssertLessThan(try XCTUnwrap(mv.subviews.firstIndex { $0 === para }), try XCTUnwrap(mv.subviews.firstIndex { $0 === rep }))
        let unmeas2 = try XCTUnwrap(ChatMessagePreview.makeRow(size, entry: entry, interaction: interaction, presentation: theme) as? ChatCompactTextItem)
        XCTAssertTrue(unmeas2.previewText == nil && mount.bind(unmeas2, in: frame, animated: false) && para.superview == nil && previewParagraph(in: mv) == nil)
        XCTAssertTrue(mount.bind(unmeas, in: measured, animated: false))
        let restored = try XCTUnwrap(previewParagraph(in: mv))
        XCTAssertTrue(try restored.frame == bodyFrame && XCTUnwrap(mv.subviews.firstIndex { $0 === restored }) < XCTUnwrap(mv.subviews.firstIndex { $0 === rep }))
    }

    func testASenderPreviewOfAReplyWithALinkKeepsItsNameQuoteAndCard() throws {
        let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0))
        let group = makeChatTestGroup(id: id, title: "Group", participantCount: 3)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: "photo", websiteName: "Telegram", title: "Link Preview", text: "In the color of the name.", embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil)
        let page = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Loaded(content))
        guard case let .MessageEntry(message, _, _, renderType, type, month, data) = tagEntry(nil, renderType: .bubble, replyTo: cardMessage(id: 9, chat: group, media: []).withUpdatedText("Reply to your message")) else { return XCTFail() }
        let linked = message.withUpdatedMedia([page])
        let interaction = ChatInteraction(chatLocation: .peer(id), context: try sharedCardAccount(), isLogInteraction: true, disableSelectAbility: true)
        let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: .MessageEntry(linked, linked.index, true, renderType, type, month, data), interaction: interaction, presentation: theme, channelCommentButton: nil, preview: .sender))
        _ = item.makeSize(460, oldWidth: 0)
        XCTAssertNotNil(item.chrome.header)
        XCTAssertNotNil(item.previewReply)
        XCTAssertNotNil(item.webpageLayout)
        XCTAssertNotNil(item.textRowLayout(width: item.width, textOffset: 0), "the preview draws its rows from this layout")
    }

    func testReplySurfaceProtectedRepliesAndThumbnails() throws {
        let text = "A reply that is much longer than the bubble and has to be cut at the end of its only line, whatever the width is"
        let group = makeChatTestGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0)), title: "Group", participantCount: 3)
        let source = cardMessage(id: 9, chat: group, media: []).withUpdatedText(text), interaction = try previewInteraction()
        let item = try previewItem(tagEntry(nil, renderType: .bubble, replyTo: source), interaction: interaction)
        let reply = try XCTUnwrap(item.previewReply), message = try XCTUnwrap(reply.measuredHistoryMessage)
        XCTAssertTrue(message.lineLimit == 1 && message.layout.lines.count == 1 && message.layout.isTruncated && reply.messageSpans?.string == message.layout.string.string)
        let row = try previewView(item), surface = try XCTUnwrap(previewReplySurface(in: row)), acc = try XCTUnwrap(surface.element(id: "preview-reply"))
        XCTAssertTrue(surface.nativeView(for: acc) == nil && acc.style.accessibilityRole == "button" && acc.style.accessibilityLabel.hasSuffix(text) && surface.frame.size == reply.size && surface.subviews.isEmpty)

        var opened = [EngineMessage.Id](), focused = 0
        interaction.focusInputField = { focused += 1 }; interaction.focusMessageId = { _, target, _ in opened.append(target.messageId) }
        let window = TestWindow.hosting(row); defer { window.close() }
        window.click(surface, at: CGPoint(x: surface.bounds.midX, y: surface.bounds.midY))
        XCTAssertTrue(focused == 1 && opened == [source.id])
        let preview = ChatLoomAppearancePreview(context: interaction.context, layout: .settings); preview.interaction.isMemberTagPreview = true; preview.update(entries: [item.entry], presentation: theme)
        XCTAssertTrue(preview.height(width: 460) > 24 && preview.makeControl() != nil)

        let elsewhere = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(4)), name: "Alice")
        let foreign = try previewItem(tagEntry(nil, renderType: .list, replyTo: cardMessage(id: 9, chat: elsewhere, media: []).withUpdatedText(text)), interaction: interaction)
        let friend = cardMessage(id: 9, chat: elsewhere, media: []), locked = CachedUserData().withUpdatedFlags(.copyProtectionEnabled)
        for parent in [friend, source] {
            let quoted = ReplyModel(message: parent, replyMessageId: friend.id, context: interaction.interactionContext, replyMessage: friend)
            XCTAssertEqual(quoted.replyIsCopyProtected(cachedData: locked), parent === friend)
            XCTAssertFalse(quoted.replyIsCopyProtected(cachedData: CachedUserData()))
        }
        XCTAssertEqual(try XCTUnwrap(foreign.previewReply).measuredHistoryHeader?.layout.embeddedItems.count, 1)
        rebind(row, foreign); XCTAssertTrue(previewReplySurface(in: row) === surface && surface.subviews.isEmpty)

        let protItem = try previewItem(tagEntry(nil, renderType: .bubble, replyTo: source.withUpdatedFlags(.CopyProtected)), interaction: interaction)
        XCTAssertTrue(try XCTUnwrap(protItem.previewReply).replyIsCopyProtected(cachedData: nil))
        rebind(row, protItem)
        let protSurf = try XCTUnwrap(previewReplySurface(in: row))
        XCTAssertTrue(protSurf === surface && protSurf.subviews.isEmpty)
        protSurf.runtime.root.forEachDescendant { XCTAssertTrue(!$0.style.selectable && protSurf.nativeView(for: $0) == nil) }
        let center = CGPoint(x: protSurf.bounds.midX, y: protSurf.bounds.midY)
        XCTAssertTrue(row.hitTest(protSurf.convert(center, to: row.superview)) === protSurf)
        window.click(protSurf, at: center)
        XCTAssertTrue(focused == 2 && opened == [source.id, source.id])
        rebind(row, item); XCTAssertTrue(previewReplySurface(in: row) != nil && surface.subviews.isEmpty)

        let doc = try LoomScreenSource.bundled(id: "chat.preview.row", bundle: ChatUIResources.bundle).bundledDocument()
        func photoReply(id: Int64, msgId: Int32, prot: Bool) -> ReplyModel {
            let rep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 40, height: 40), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)
            let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: id), representations: [rep], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            var src = cardMessage(id: msgId, chat: group, media: [photo]).withUpdatedText("A photo caption")
            if prot { src = src.withUpdatedFlags(.CopyProtected) }
            let m = ReplyModel(message: nil, replyMessageId: src.id, context: interaction.interactionContext, replyMessage: src); m.measureSize(200); return m
        }
        let normal = photoReply(id: 97012, msgId: 13, prot: false), thumb = try XCTUnwrap(normal.thumbnail(scale: System.backingScale))
        thumb.cache(TransformImageResult(try XCTUnwrap(LoomRaster.image(in: thumb.arguments.boundingSize.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [s = thumb.arguments.boundingSize] c in c.setFillColor(PlatformColor(0xaf52de).cgColor); c.fill(CGRect(origin: .zero, size: s)) })), true), scale: System.backingScale)
        let nSurf = ChatLoomReplySurface(context: normal.context, document: doc, bounds: CGRect(origin: .zero, size: normal.size), theme: .light)
        XCTAssertTrue(nSurf.update(model: normal, frame: CGRect(origin: .zero, size: normal.size)))
        var thumbEl: Element?; nSurf.view.runtime.root.forEachDescendant { if $0.style.image == thumb.name { thumbEl = $0 } }
        let el = try XCTUnwrap(thumbEl)
        XCTAssertTrue(nSurf.view.rect(of: el) == CGRect(x: normal.leftInset, y: 4, width: 30, height: 30) && nSurf.view.nativeView(for: el) == nil && nSurf.view.theme.images?(thumb.name) != nil && nSurf.view.subviews.isEmpty)

        let prot = photoReply(id: 97013, msgId: 14, prot: true), pThumb = try XCTUnwrap(prot.thumbnail(scale: System.backingScale))
        let pSurf = ChatLoomReplySurface(context: prot.context, document: doc, bounds: CGRect(origin: .zero, size: prot.size), theme: .light)
        XCTAssertTrue(prot.replyIsCopyProtected(cachedData: nil) && pSurf.updateTextPreview(model: prot, frame: CGRect(origin: .zero, size: prot.size)) && pSurf.view.element(id: "preview-reply") != nil && pSurf.view.theme.images?(pThumb.name) == nil)
        pSurf.view.runtime.root.forEachDescendant { XCTAssertNotEqual($0.style.image, pThumb.name) }
    }

    func testAvatarSurfacesMissingPeerAndFloatingStoryTransition() throws {
        let interaction = try previewInteraction(), stories = EnginePeerStoryStats(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: false)
        let item = try previewItem(tagEntry(nil, renderType: .list), interaction: interaction), row = try previewView(item)
        let avatarSurf = { self.descendants(LoomView.self, in: row).first { $0.element(id: "preview-avatar") != nil } }
        let surface = try XCTUnwrap(avatarSurf()), art = try XCTUnwrap(surface.element(id: "preview-avatar"))
        XCTAssertTrue(try surface.nativeView(for: art) == nil && surface.element(id: "preview-avatar-image") != nil && surface.frame == CGRect(x: item.leftInset, y: 6, width: 36, height: 36) && !art.style.accessibilityLabel.isEmpty)
        rebind(row, try previewItem(tagEntry(nil, renderType: .list, storyStats: stories), interaction: interaction))
        XCTAssertTrue(avatarSurf() === surface && surface.element(id: "preview-avatar-ring") != nil)

        let missing = try previewItem(tagEntry(nil, renderType: .list, storyStats: stories, hasAuthor: false), interaction: interaction)
        XCTAssertNil(missing.peer)

        let storyItem = try previewItem(tagEntry(nil, renderType: .bubble, storyStats: stories), interaction: interaction)
        let floating = ChatLoomAvatar(try XCTUnwrap(ChatLoomAvatar.document)), fv = floating.view
        fv.setFrameSize(CGSize(width: 36, height: 36)); floating.update(storyItem, peer: EnginePeer(try XCTUnwrap(storyItem.peer)))
        let container = LoomHostView(frame: CGRect(x: 0, y: 0, width: 200, height: 120)), window = TestWindow.hosting(container); defer { window.close() }
        fv.frame.origin = CGPoint(x: 14, y: 20); container.addSubview(fv); fv.updateNow()
        XCTAssertNotNil(fv.element(id: "preview-avatar-ring"))
        XCTAssertTrue(try fv.nativeSubviews.isEmpty && XCTUnwrap(fv.element(id: "preview-avatar")).style.accessibilityRole == "button" && fv.hitTest(fv.convert(CGPoint(x: 18, y: 18), to: container)) === fv)
        var opened: [(EngineMessage.Id, EnginePeer.Id)] = []; interaction.openChatPeerStories = { id, p, _ in opened.append((id, p)) }
        fv.handle("activateAvatar", [.bool(true)])
        XCTAssertTrue(try opened.count == 1 && opened.first?.0 == XCTUnwrap(storyItem.message).id && opened.first?.1 == XCTUnwrap(storyItem.peer).id)
        let anchor = try XCTUnwrap(floating.storyControl as? LoomInteractionView)
        XCTAssertTrue(anchor.frame == CGRect(x: 3, y: 3, width: 30, height: 30) && anchor.hitTest(CGPoint(x: 8, y: 8)) == nil)
        let orig = anchor.convert(anchor.bounds, to: container); fv.frame.origin.y += 20
        XCTAssertEqual(anchor.convert(anchor.bounds, to: container), orig.offsetBy(dx: 0, dy: 20))
    }

    func testZeroWidthAndDecoratedBodiesStayShells() throws {
        try skipUnlessInvisibleTextHasNoWidth()
        let interaction = try previewInteraction(selects: true), text = "Plain words, then a linked and code"
        let attrs = [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 20 ..< 26, type: .TextUrl(url: "https://telegram.org"))])]
        let linked = try previewItem(tagEntry(nil, renderType: .bubble, text: text, attributes: attrs), interaction: interaction)
        let row = try previewView(linked), view = try XCTUnwrap(previewParagraph(in: row)), el = try XCTUnwrap(view.element(id: "body-ink"))
        XCTAssertTrue(view.nativeView(for: el) == nil && view.nativeParagraphText?.string == text && el.style.selectable)
        rebind(row, try previewItem(tagEntry(nil, renderType: .bubble, text: text, attributes: attrs), interaction: previewInteraction()))
        XCTAssertTrue(previewParagraph(in: row) === view && view.element(id: "body-ink")?.style.selectable == false)

        let ordinary = try previewItem(tagEntry(nil, renderType: .bubble, text: "Visible mock"), interaction: interaction)
        let oFrame = CGRect(x: 0, y: 0, width: ordinary.width, height: ordinary.height), mount = try XCTUnwrap(ordinary.mountPreview(in: oFrame))
        let root = mount.view, paragraph = try XCTUnwrap(previewParagraph(in: root))
        for flags: EngineMessage.Flags in [.Incoming, [.Incoming, .CopyProtected]] {
            let inv = try previewItem(tagEntry(nil, renderType: .bubble, text: "\u{200B}", flags: flags), interaction: interaction)
            let lbl = try XCTUnwrap(inv.previewText), meas = try XCTUnwrap(inv.body).host
            XCTAssertTrue(lbl.layoutSize.width == 0 && meas.size == lbl.layoutSize && ChatPreviewParagraph.prepare(lbl).isShell && !ChatPreviewParagraph.prepare(lbl, zeroWidthHost: meas).isShell && ChatPreviewParagraph.prepare(lbl, zeroWidthHost: meas.withHighlight([CGRect(x: 0, y: 0, width: 5, height: 3)], color: PlatformColor(0xff0000).cgColor)).isShell)
            XCTAssertTrue(mount.bind(inv, in: CGRect(x: 0, y: 0, width: inv.width, height: inv.height), animated: false) && previewParagraph(in: root) === paragraph)
            let bInk = try XCTUnwrap(paragraph.element(id: "body-ink"))
            XCTAssertTrue(try paragraph.rect(of: bInk).insetBy(dx: 2, dy: 3).size == lbl.layoutSize && !(paragraph.allowsHitTest?(CGPoint(x: paragraph.rect(of: bInk).midX, y: paragraph.rect(of: bInk).midY)) ?? true) && paragraph.rect(of: XCTUnwrap(paragraph.element(id: "stamp"))).width > 0 && paragraph.element(id: "stamp-date") != nil)
            XCTAssertFalse(bInk.style.selectable)

            let dec = try previewItem(tagEntry(nil, renderType: .bubble, text: "  ", attributes: [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 2, type: .Underline)])], flags: flags), interaction: interaction)
            let dt = try XCTUnwrap(dec.previewText), dh = try XCTUnwrap(dec.body).host
            XCTAssertTrue(dt.layoutSize.width == 0 && !dh.fills.isEmpty && ChatPreviewParagraph.prepare(dt, zeroWidthHost: dh).isShell && ChatPreviewParagraph.prepare(dt).isShell)
            let dm = try XCTUnwrap(dec.mountPreview(in: CGRect(x: 10, y: 20, width: dec.width, height: dec.height))), dp = try XCTUnwrap(previewParagraph(in: dm.view)), db = try XCTUnwrap(dp.element(id: "body-ink"))
            XCTAssertTrue(dp.runtime.value(of: "content") == .list([]) && dp.element(id: "stamp-date") != nil && dp.rect(of: db).insetBy(dx: 2, dy: 3).size == dt.layoutSize && !(dp.allowsHitTest?(CGPoint(x: dp.rect(of: db).midX, y: dp.rect(of: db).midY)) ?? true))
            XCTAssertFalse(db.style.selectable)
        }
        XCTAssertTrue(try mount.bind(ordinary, in: oFrame, animated: false) && previewParagraph(in: root) === paragraph && XCTUnwrap(paragraph.element(id: "body-ink")).style.selectable && paragraph.selectedTextRange == nil)
    }
}

private enum PreviewRowMounts { static var live: [ChatDirectPreviewMount] = [] }
