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
    func previewSurface(_ id: String, in row: LoomPlatformView) -> (any LoomPageView)? { descendants(LoomPlatformView.self, in: row).lazy.compactMap { $0 as? any LoomPageView }.first { $0.pageRect(id: id) != nil } }
    func previewReplySurface(in row: LoomPlatformView) -> (any LoomPageView)? { previewSurface("preview-reply", in: row) }
    func previewBody(in row: LoomPlatformView) -> (page: any LoomPageView, text: String?, way: String?)? {
        let pages = [row] + descendants(LoomPlatformView.self, in: row)
        guard let page = pages.lazy.compactMap({ $0 as? any LoomPageView }).first(where: { $0.pageRect(id: "preview-body") != nil }),
              case let .record(body)? = page.runtime.value(of: "previewBody"), case let .record(span)? = body["spans"]?.asList?.first else { return nil }
        return (page, span["text"]?.asString, body["sel"]?.asString)
    }

    func testMemberTagFallbackNewsUnmeasuredAndMotion() throws {
        let interaction = try previewInteraction()
        for renderType: ChatItemRenderType in [.bubble, .list] {
            let item = try previewItem(tagEntry("Captain", renderType: renderType), interaction: interaction)
            let view = try previewView(item)
            let row = try XCTUnwrap(view.subviews.first as? any LoomPageView)
            XCTAssertEqual(row.pageRect(id: "preview-backdrop") == nil, !item.isBubbled)
            let header = try XCTUnwrap(item.isList ? item.listHeader : item.chrome.header)
            let name = try XCTUnwrap(row.pageRect(id: "preview-author-1")), badge = try XCTUnwrap(row.pageRect(id: "preview-admin-badge-ink-1"))
            let author = try XCTUnwrap(item.isList ? item.listAuthor : header.author)
            XCTAssertEqual(name.size, author.layoutSize)
            XCTAssertTrue(try badge.size == XCTUnwrap(header.badge).layoutSize && row.interactiveRegion(at: CGPoint(x: badge.midX, y: badge.midY)) == nil)
            if !item.isList { XCTAssertGreaterThan(badge.minX, name.maxX) }
            XCTAssertEqual(previewBody(in: view)?.text, item.text.string)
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
        XCTAssertTrue(previewReplySurface(in: croppedMount.view) == nil && previewBody(in: croppedMount.view) != nil)
        let multiline = try XCTUnwrap(cropped.message).withUpdatedText("One\n\nTwo\nThree\nFour\nFive\nSix\nSeven\nEight\nNine\nTen\nEleven")
        let marked = multiline.withUpdatedAttributes([TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 3, type: .Spoiler)])])
        for post in [multiline, marked] {
            let body = try XCTUnwrap(ChatMessagePreview.makeNewsBody(for: post, column: 300, interaction: interaction, presentation: theme))
            let short = try XCTUnwrap(body.shortCollapsedHeight)
            XCTAssertLessThan(short, try XCTUnwrap(body.collapsedHeight))
            XCTAssertLessThan(try XCTUnwrap(body.shortCollapsedLineEnd).y, short)
        }

        let peer = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(4)), name: "Alice")
        let entry = tagEntry("Captain", renderType: .bubble, replyTo: cardMessage(id: 8, chat: peer, media: []).withUpdatedText("Previous message"))
        let size = CGSize(width: 460, height: 72), frame = CGRect(origin: .zero, size: size)
        let unmeas = try XCTUnwrap(ChatMessagePreview.makeRow(size, entry: entry, interaction: interaction, presentation: theme) as? ChatCompactTextItem)
        let mount = try XCTUnwrap(unmeas.mountPreview(in: frame)), mv = mount.view
        XCTAssertTrue(unmeas.previewText == nil && mv.frame == frame && previewBody(in: mv) == nil)
        _ = unmeas.makeSize(size.width, oldWidth: 0)
        let measured = CGRect(x: 0, y: 0, width: unmeas.width, height: unmeas.height)
        XCTAssertTrue(mount.bind(unmeas, in: measured, animated: false))
        let bodyFrame = try XCTUnwrap(mv.pageRect(id: "preview-body"))
        XCTAssertNotNil(previewReplySurface(in: mv))
        let unmeas2 = try XCTUnwrap(ChatMessagePreview.makeRow(size, entry: entry, interaction: interaction, presentation: theme) as? ChatCompactTextItem)
        XCTAssertTrue(unmeas2.previewText == nil && mount.bind(unmeas2, in: frame, animated: false))
        mv.updateNow()
        XCTAssertNil(previewBody(in: mv))
        XCTAssertTrue(mount.bind(unmeas, in: measured, animated: false))
        mv.updateNow()
        XCTAssertEqual(mv.pageRect(id: "preview-body"), bodyFrame)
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
        XCTAssertNotNil(item.textRowLayout(width: item.width), "the preview draws its rows from this layout")
    }

    func testReplySurfaceProtectedRepliesAndThumbnails() throws {
        let text = "A reply that is much longer than the bubble and has to be cut at the end of its only line, whatever the width is"
        let group = makeChatTestGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0)), title: "Group", participantCount: 3)
        let source = cardMessage(id: 9, chat: group, media: []).withUpdatedText(text), interaction = try previewInteraction()
        let item = try previewItem(tagEntry(nil, renderType: .bubble, replyTo: source), interaction: interaction)
        let reply = try XCTUnwrap(item.previewReply), message = try XCTUnwrap(reply.measuredHistoryMessage)
        XCTAssertTrue(message.lineLimit == 1 && message.layout.lines.count == 1 && message.layout.isTruncated && reply.messageSpans?.string == message.layout.string.string)
        let row = try previewView(item), surface = try XCTUnwrap(previewReplySurface(in: row))
        XCTAssertTrue(surface.pageRect(id: "preview-reply") == surface.bounds && surface.runtime.value(of: "replySpeech")?.asList?.last?.asString?.hasSuffix(text) == true && surface.frame.size == reply.size && surface.subviews.isEmpty)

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
        let center = CGPoint(x: protSurf.bounds.midX, y: protSurf.bounds.midY)
        XCTAssertTrue(row.hitTest(protSurf.convert(center, to: row.superview)) === protSurf)
        window.click(protSurf, at: center)
        XCTAssertTrue(focused == 2 && opened == [source.id, source.id] && protSurf.selectedPageText == nil)
        rebind(row, item); XCTAssertTrue(previewReplySurface(in: row) != nil && surface.subviews.isEmpty)

        let doc = try LoomScreenSource.bundled(id: "chat.preview.row", bundle: LoomChatRows.bundle).bundledDocument()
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
        XCTAssertTrue(nSurf.view.pageRect(id: "reply-thumb-0") == CGRect(x: normal.leftInset, y: 4, width: 30, height: 30) && nSurf.view.theme.images?(thumb.name) != nil && nSurf.view.subviews.isEmpty)

        let prot = photoReply(id: 97013, msgId: 14, prot: true), pThumb = try XCTUnwrap(prot.thumbnail(scale: System.backingScale))
        let pSurf = ChatLoomReplySurface(context: prot.context, document: doc, bounds: CGRect(origin: .zero, size: prot.size), theme: .light)
        XCTAssertTrue(prot.replyIsCopyProtected(cachedData: nil) && pSurf.updateTextPreview(model: prot, frame: CGRect(origin: .zero, size: prot.size)) && pSurf.view.pageRect(id: "preview-reply") != nil && pSurf.view.pageRect(id: "reply-thumb-0") == nil && pSurf.view.theme.images?(pThumb.name) == nil)
    }

    func testAvatarSurfacesMissingPeerAndFloatingStoryTransition() throws {
        let interaction = try previewInteraction(), stories = EnginePeerStoryStats(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: false)
        let item = try previewItem(tagEntry(nil, renderType: .list), interaction: interaction), row = try previewView(item)
        let avatarSurf = { self.previewSurface("preview-avatar", in: row) }
        let surface = try XCTUnwrap(avatarSurf())
        XCTAssertTrue(try surface.subviews.isEmpty && surface.pageRect(id: "preview-avatar-image") != nil && surface.frame == CGRect(x: item.leftInset, y: 6, width: 36, height: 36) && !LoomRecordFields(surface.runtime.value(of: "avatar")).text("title").isEmpty)
        rebind(row, try previewItem(tagEntry(nil, renderType: .list, storyStats: stories), interaction: interaction))
        XCTAssertTrue(avatarSurf() === surface && surface.pageRect(id: "preview-avatar-ring") != nil)

        let missing = try previewItem(tagEntry(nil, renderType: .list, storyStats: stories, hasAuthor: false), interaction: interaction)
        XCTAssertNil(missing.peer)

        let storyItem = try previewItem(tagEntry(nil, renderType: .bubble, storyStats: stories), interaction: interaction)
        let floating = ChatLoomAvatar(try XCTUnwrap(ChatLoomAvatar.document)), fv = floating.view
        fv.setFrameSize(CGSize(width: 36, height: 36)); floating.update(storyItem, peer: EnginePeer(try XCTUnwrap(storyItem.peer)))
        let container = LoomHostView(frame: CGRect(x: 0, y: 0, width: 200, height: 120)), window = TestWindow.hosting(container); defer { window.close() }
        fv.frame.origin = CGPoint(x: 14, y: 20); container.addSubview(fv); fv.updateNow()
        XCTAssertNotNil(fv.pageRect(id: "preview-avatar-ring"))
        XCTAssertTrue(fv.subviews.isEmpty && fv.interactiveRegion(at: CGPoint(x: 18, y: 18))?.id == "preview-avatar" && fv.hitTest(fv.convert(CGPoint(x: 18, y: 18), to: container)) === fv)
        var opened: [(EngineMessage.Id, EnginePeer.Id)] = []; interaction.openChatPeerStories = { id, p, _ in opened.append((id, p)) }
        fv.dispatch("activateAvatar", [.bool(true)])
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
        let row = try previewView(linked), shown = try XCTUnwrap(previewBody(in: row))
        XCTAssertTrue(shown.text == text && shown.way == "page")
        rebind(row, try previewItem(tagEntry(nil, renderType: .bubble, text: text, attributes: attrs), interaction: previewInteraction()))
        XCTAssertEqual(previewBody(in: row)?.way, "never")

        let ordinary = try previewItem(tagEntry(nil, renderType: .bubble, text: "Visible mock"), interaction: interaction)
        let oFrame = CGRect(x: 0, y: 0, width: ordinary.width, height: ordinary.height), mount = try XCTUnwrap(ordinary.mountPreview(in: oFrame)), root = mount.view
        for flags: EngineMessage.Flags in [.Incoming, [.Incoming, .CopyProtected]] {
            let inv = try previewItem(tagEntry(nil, renderType: .bubble, text: "\u{200B}", flags: flags), interaction: interaction)
            let lbl = try XCTUnwrap(inv.previewText), meas = try XCTUnwrap(inv.body).host
            func layout(_ host: LoomHostTextLayout? = nil) -> LoomHostTextLayout? { ChatPreviewBody.prepare(lbl, copies: true, zeroWidthHost: host).layout }
            XCTAssertTrue(lbl.layoutSize.width == 0 && meas.size == lbl.layoutSize && layout() == nil && layout(meas) != nil)
            XCTAssertNil(layout(meas.withHighlight([CGRect(x: 0, y: 0, width: 5, height: 3)], color: PlatformColor(0xff0000).cgColor)))
            XCTAssertTrue(mount.bind(inv, in: CGRect(x: 0, y: 0, width: inv.width, height: inv.height), animated: false))
            root.updateNow()
            XCTAssertTrue(previewBody(in: root)?.way == "never" && root.pageRect(id: "preview-body")?.size == lbl.layoutSize)
            XCTAssertTrue(root.pageRect(id: "stamp").map { $0.width > 0 } == true && root.pageRect(id: "stamp-date") != nil)

            let dec = try previewItem(tagEntry(nil, renderType: .bubble, text: "  ", attributes: [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 2, type: .Underline)])], flags: flags), interaction: interaction)
            let dt = try XCTUnwrap(dec.previewText), dh = try XCTUnwrap(dec.body).host
            XCTAssertTrue(dt.layoutSize.width == 0 && !dh.fills.isEmpty && ChatPreviewBody.prepare(dt, copies: true, zeroWidthHost: dh).layout == nil)
            let dm = try XCTUnwrap(dec.mountPreview(in: CGRect(x: 10, y: 20, width: dec.width, height: dec.height)))
            dm.view.updateNow()
            XCTAssertTrue(previewBody(in: dm.view) == nil && dm.view.pageRect(id: "stamp-date") != nil)
            XCTAssertTrue(descendants(LoomPageHostView.self, in: dm.view).compactMap({ $0 as? any LoomPageView }).allSatisfy { $0.allowsHitTest?(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY)) == false })
        }
        XCTAssertTrue(mount.bind(ordinary, in: oFrame, animated: false))
        XCTAssertEqual(previewBody(in: root)?.way, "page")
    }
}

private enum PreviewRowMounts { static var live: [ChatDirectPreviewMount] = [] }
