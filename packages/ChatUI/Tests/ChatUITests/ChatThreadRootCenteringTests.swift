import AppKit
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private struct ThreadRootFixture {
        let channel: TelegramChannel
        let discussion: TelegramChannel
        let member: TelegramUser
        let thread: ChatReplyThreadMessage
        let post: MessageId
    }

    private func threadRootChannel(_ id: Int64, title: String, info: TelegramChannelInfo) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: nil, title: title, username: nil,
                        photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info, flags: [], restrictionInfo: nil,
                        adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
                        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func threadRootFixture() -> ThreadRootFixture {
        let channel = threadRootChannel(7_700_001, title: "Lab Channel", info: .broadcast(TelegramChannelBroadcastInfo(flags: [.hasDiscussionGroup])))
        let discussion = threadRootChannel(7_700_002, title: "Lab Channel Chat", info: .group(TelegramChannelGroupInfo(flags: [])))
        let member = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_700_003)), name: "Commenter")
        let post = MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 77)
        let thread = ChatReplyThreadMessage(peerId: discussion.id, threadId: 500, channelMessageId: post, isChannelPost: true, isForumPost: false, isMonoforumPost: false,
                                            maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0,
                                            initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
        return ThreadRootFixture(channel: channel, discussion: discussion, member: member, thread: thread, post: post)
    }

    private func threadRootImage(_ id: Int64, width: Int32, height: Int32) -> TelegramMediaImage {
        TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: width, height: height), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [],
                                             immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        ], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func threadRootFile(_ id: Int64, mimeType: String, attributes: [TelegramMediaFileAttribute], size: Int64 = 4_800_000) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                          previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: size,
                          attributes: attributes, alternativeRepresentations: [])
    }

    private func threadRootWebpage() -> TelegramMediaWebpage {
        TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 9_001), content: .Loaded(TelegramMediaWebpageLoadedContent(
            url: "https://example.com/article", displayUrl: "example.com/article", hash: 0, type: "article", websiteName: "Example",
            title: "An article about centered posts", text: "The channel post at the top of a discussion sits in the middle of the history.",
            embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil,
            story: nil, attributes: [], instantPage: nil)))
    }

    private func threadRootPosts(_ kind: String, fixture: ThreadRootFixture) -> [Message] {
        let long = (1 ... 4).map { "Paragraph \($0) of a long channel post. It has several sentences so that it wraps across many lines in the bubble and fills the block width." }.joined(separator: "\n\n")
        let video = threadRootFile(9_101, mimeType: "video/mp4", attributes: [
            .Video(duration: 22, size: PixelDimensions(width: 720, height: 960), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: "h264"),
            .FileName(fileName: "post.mp4")
        ])
        let document = threadRootFile(9_102, mimeType: "application/pdf", attributes: [.FileName(fileName: "Quarterly report.pdf")], size: 1_250_000)
        let sticker = threadRootFile(9_103, mimeType: "image/webp", attributes: [
            .Sticker(displayText: "😀", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))
        ], size: 2_048)
        func post(_ id: Int32, text: String, media: [Media] = [], entities: [MessageTextEntity] = [], group: Int64? = nil, extra: [MessageAttribute] = []) -> Message {
            var attributes: [MessageAttribute] = [ViewCountMessageAttribute(count: 1_204),
                                                  ReplyThreadMessageAttribute(count: 3, latestUsers: [fixture.member.id], commentsPeerId: fixture.discussion.id,
                                                                              maxMessageId: 503, maxReadMessageId: 503)] + extra
            if !entities.isEmpty { attributes.append(TextEntitiesMessageAttribute(entities: entities)) }
            var peers = SimpleDictionary<PeerId, Peer>()
            peers[fixture.channel.id] = fixture.channel
            return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: fixture.channel.id, namespace: Namespaces.Message.Cloud, id: id),
                           globallyUniqueId: nil, groupingKey: group, groupInfo: group.map { MessageGroupInfo(stableId: UInt32($0)) }, threadId: nil,
                           timestamp: 1_800_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                           author: fixture.channel, text: text, attributes: attributes, media: media, peers: peers, associatedMessages: SimpleDictionary(),
                           associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        let id = fixture.post.id
        switch kind {
        case "text":
            return [post(id, text: "A short channel post.")]
        case "longtext":
            return [post(id, text: long)]
        case "richtext":
            let text = "Release notes\nBold and italic words, inline code and a quote.\nA quoted line from the changelog.\nlet answer = 42"
            let ns = text as NSString
            func range(_ part: String) -> Range<Int> { let r = ns.range(of: part); return r.location ..< r.location + r.length }
            return [post(id, text: text, entities: [.init(range: range("Release notes"), type: .Bold), .init(range: range("italic"), type: .Italic),
                                                    .init(range: range("inline code"), type: .Code),
                                                    .init(range: range("A quoted line from the changelog."), type: .BlockQuote(isCollapsed: false)),
                                                    .init(range: range("let answer = 42"), type: .Pre(language: "swift"))])]
        case "richdoc":
            let page = InstantPage(blocks: [.header(.bold(.plain("Release notes"))),
                                            .paragraph(.plain("A rich post with a header and two paragraphs, drawn by the rich text layout.")),
                                            .paragraph(.italic(.plain("The second paragraph is in italics.")))],
                                   media: [:], isComplete: true, rtl: false, url: "", views: nil)
            return [post(id, text: "", extra: [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)])]
        case "photo":
            return [post(id, text: "A photo with a caption.", media: [threadRootImage(9_201, width: 1280, height: 960)])]
        case "video":
            return [post(id, text: "A video with a caption.", media: [video])]
        case "album":
            return [post(id, text: "An album caption.", media: [threadRootImage(9_202, width: 1280, height: 960)], group: 4_242),
                    post(id + 1, text: "", media: [threadRootImage(9_203, width: 960, height: 1280)], group: 4_242)]
        case "linkpreview":
            let text = "Read this: https://example.com/article"
            let range = (text as NSString).range(of: "https://example.com/article")
            return [post(id, text: text, media: [threadRootWebpage()], entities: [.init(range: range.location ..< range.location + range.length, type: .Url)])]
        case "file":
            return [post(id, text: "The report is attached.", media: [document])]
        case "sticker":
            return [post(id, text: "", media: [sticker])]
        default:
            return []
        }
    }

    private func threadRootComment(_ fixture: ThreadRootFixture) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[fixture.discussion.id] = fixture.discussion
        peers[fixture.member.id] = fixture.member
        return Message(stableId: 901, stableVersion: 0, id: MessageId(peerId: fixture.discussion.id, namespace: Namespaces.Message.Cloud, id: 501),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: fixture.thread.threadId, timestamp: 1_800_000_600, flags: [.Incoming],
                       tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fixture.member, text: "The first comment under the post.",
                       attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                       associatedThreadInfo: nil, associatedStories: [:])
    }

    static let threadRootKinds = ["text", "longtext", "richtext", "richdoc", "photo", "video", "album", "linkpreview", "file", "sticker"]

    func testChannelPostAtTheTopOfCommentsIsCenteredForEveryKind() throws {
        applyMacEnglishStrings()
        ChatHistoryModelHooks.install(.placeholder)
        ChatMediaUIHooks.install(.placeholder)
        MediaRenderHooks.install(MediaRenderHooks(themePreview: { _, _, _ in
            generateImage(NSMakeSize(1, 1), contextGenerator: { size, ctx in ctx.clear(NSRect(origin: .zero, size: size)) })!
        }, drawBackground: { _, _, _, _, _ in }, topicIcon: { size, _, _, _ in DrawingContext(size: size, scale: 1, clear: true) }))
        let context = try sharedCardAccount()
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { _ in [] },
                                         peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
        let fixture = threadRootFixture()
        let interaction = ChatInteraction(chatLocation: .thread(fixture.thread), context: context, mode: .thread(mode: .comments(origin: fixture.post)))
        let shots = ProcessInfo.processInfo.environment["THREADROOT_SHOTS"]
        let width: CGFloat = 640
        let tailInset = ChatHistoryMetrics.current.centeredThreadTailInset
        for kind in Self.threadRootKinds {
            let posts = threadRootPosts(kind, fixture: fixture)
            let comment = threadRootComment(fixture)
            let history = [MessageHistoryEntry(message: comment, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))]
            let entries = messageEntries(history, location: .thread(fixture.thread), dayGrouping: true, renderType: .bubble, groupingPhotos: true,
                                         topFixedMessages: posts, chatTheme: theme, peer: fixture.discussion, accountPeerId: context.peerId)
            let rows = prepareThreadRows(entries, interaction: interaction, linkedPeerId: fixture.channel.id, width: width)
            let described = rows.map { "\(type(of: $0))" }.joined(separator: ", ")
            let root = rows.compactMap { $0 as? ChatHistoryMessageRow }.first { $0.messages.contains { $0.id.peerId == fixture.channel.id } }
            guard let root else {
                XCTFail("\(kind): the root post is not a message row: [\(described)]")
                continue
            }
            let rootMessage = try XCTUnwrap(root.messages.first)
            let isRoot = ChatCompactChrome.isThreadRoot(rootMessage, interaction: interaction)
            let frame = CGRect(x: 0, y: 0, width: width, height: 900)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let content = try XCTUnwrap(window.contentView)
            content.wantsLayer = true
            let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
            var options = ChatLoomDrawnRows.Options()
            options.families = .all
            let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: environment, frame: frame, bubbleShape: .direct, drawnOptions: options))
            content.addSubview(list.view)
            list.set(newestFirst: rows, animated: false, drawnWidth: .init(points: width, epoch: 1, isSettled: true))
            content.layoutSubtreeIfNeeded()
            CATransaction.flush()
            let key = list.key(for: root)
            let rect = try XCTUnwrap(list.drawnRowRect(key: key), "\(kind): no drawn row rect")
            let bubble = root.drawnBubbleFrame(rowWidth: rect.width)
            let leftGap = bubble.minX
            let rightGap = rect.width - bubble.maxX
            print("THREADROOT kind=\(kind) item=\(type(of: root)) isThreadRoot=\(isRoot) incoming=\(root.isIncoming) floatingPhoto=\(root.canHasFloatingPhoto) row=\(rect) bubble=\(bubble) left=\(leftGap) right=\(rightGap) rows=[\(described)]")
            if let shots {
                renderThreadRoot(content, size: frame.size, bubble: bubble.offsetBy(dx: rect.minX, dy: rect.minY), to: "\(shots)/\(kind).png")
            }
            XCTAssertTrue(isRoot, "\(kind): the root post is not recognised as the thread root")
            XCTAssertFalse(bubble.isEmpty, "\(kind): no bubble frame")
            XCTAssertLessThanOrEqual(abs(leftGap - rightGap), 1 + tailInset, "\(kind): the root bubble is not centered: left \(leftGap), right \(rightGap)")
            XCTAssertFalse(root.canHasFloatingPhoto, "\(kind): the root post shows an avatar")
        }
    }

    private func prepareThreadRows(_ entries: [ChatHistoryEntry], interaction: ChatInteraction, linkedPeerId: PeerId, width: CGFloat) -> [HostedRowItem] {
        let wrapped = entries.map { ChatWrappedEntry(appearance: .init(entry: $0, appearance: appAppearance), tag: nil, commentDiscussionGroupId: .known(linkedPeerId)) }
        let history = ChatHistoryView(originalView: nil, filteredEntries: wrapped, theme: theme,
                                      locationInput: .init(content: .Initial(count: entries.count, scrollPosition: nil), chatLocation: interaction.chatLocation, tag: nil, id: 0))
        let completed = expectation(description: "Prepare comment rows")
        var rows: [HostedRowItem] = []
        let disposable = prepareEntries(from: nil, to: history, timeDifference: 0, initialSize: CGSize(width: width, height: 500),
                                        interaction: interaction, animated: false, scrollPosition: nil, reason: .Initial(fadeIn: false),
                                        animationInterface: nil, side: nil, messagesViewQueue: .mainQueue(), visibleRows: nil).start(next: { result in
            rows += result.0.inserted.map { $0.1 }
        }, completed: { completed.fulfill() })
        wait(for: [completed], timeout: 5)
        disposable.dispose()
        return rows
    }

    private func renderThreadRoot(_ view: NSView, size: CGSize, bubble: CGRect, to path: String) {
        guard let layer = view.layer,
              let context = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.scaleBy(x: 2, y: 2)
        context.setFillColor(theme.chatBackground.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        layer.render(in: context)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.setLineWidth(1)
        context.setStrokeColor(NSColor.systemRed.cgColor)
        context.stroke(bubble.insetBy(dx: 0.5, dy: 0.5))
        context.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.6).cgColor)
        context.setLineDash(phase: 0, lengths: [4, 4])
        context.strokeLineSegments(between: [CGPoint(x: size.width / 2, y: 0), CGPoint(x: size.width / 2, y: size.height)])
        guard let image = context.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }
}
