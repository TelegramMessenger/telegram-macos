import Foundation
import HostedRows
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func resizeEntry(_ message: Message, _ render: ChatItemRenderType) -> ChatHistoryEntry {
        .MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
    }

    func testCompactRowsAreReleasedWithTheirHistoryList() throws {
        let fixture = try resizeConversation(id: 62, title: "Row lifetime", forwardName: "Author")
        let music = localTestFile(60, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 215, title: "Track", performer: "Artist", waveform: nil), .FileName(fileName: "track.mp3")])
        let file = localTestFile(61, mime: "application/pdf", attributes: [.FileName(fileName: "report.pdf")])
        let contact = TelegramMediaContact(firstName: "Amy", lastName: "Lee", phoneNumber: "+12025550142", peerId: fixture.friend.id, vCardData: nil)
        let group = MessageGroupInfo(stableId: 100)
        let tracks = [Int32(6), 7].map { resizeEntry(fixture.message($0, incoming: true, text: "Track", media: [music], groupInfo: group), .bubble) }
        var probes: [() -> HostedRowItem?] = []
        try autoreleasepool {
            let (list, view, width, _) = try ChatLoomHistoryListSparseTests.makeAttachedList()
            let media: [[Media]] = [[], [localTestPhoto(1)], [contact], [music], [file]]
            let entries = media.enumerated().map { index, media in
                resizeEntry(fixture.message(Int32(index + 1), incoming: true, text: media.first is TelegramMediaContact ? "" : "Caption", media: media), .bubble)
            }
            let rows = prepareRows(entries + [.groupedPhotos(tracks, groupInfo: group)], interaction: fixture.interaction, width: 400)
            XCTAssertEqual(Set(rows.map { ObjectIdentifier(type(of: $0)) }), Set([ChatCompactTextItem.self, ChatCompactMediaItem.self, ChatCompactCardItem.self,
                ChatCompactMediaAudioItem.self, ChatCompactAttachmentItem.self, ChatCompactGroupedAudioItem.self].map(ObjectIdentifier.init)))
            probes = rows.map { row in { [weak row] in row } }
            withExtendedLifetime(view) { list.set(newestFirst: rows, animated: false, drawnWidth: width) }
        }
        for probe in probes { XCTAssertNil(probe()) }
    }

    func testCompactTextItemResizeMatchesFreshMeasurementAndPreservesSelectionReuse() throws {
        let fixture = try resizeConversation(id: 41, title: "Resize Group", forwardName: "Forwarded Author")
        let interaction = fixture.interaction
        let messages = [
            fixture.message(1, incoming: true, text: "Short message"),
            fixture.message(2, incoming: false, text: "Outgoing short"),
            fixture.message(3, incoming: true, text: "A much longer paragraph that wraps cleanly across several lines when the chat window becomes narrow.", attributes: [resizeReactions()]),
            fixture.message(4, incoming: false, text: "Outgoing message with inline markup buttons and a second sentence.", attributes: [resizeMarkup(actionTitle: "Details", inline: true)]),
            fixture.message(5, incoming: true, text: "Forwarded body text with a header", forward: fixture.forward),
            fixture.message(6, incoming: true, text: "خبر فوری از تهران با کمی متن بیشتر")
        ]
        func assertMatchesFresh(_ item: ChatCompactTextItem, entry: ChatHistoryEntry, width: CGFloat, label: String) throws {
            let fresh = try XCTUnwrap(ChatCompactTextItem(CGSize(width: width, height: 0), entry: entry, interaction: interaction, presentation: theme, channelCommentButton: nil), label)
            _ = fresh.makeSize(width, oldWidth: 0)
            XCTAssertEqual(item.height, fresh.height, accuracy: 0.001, label)
            XCTAssertEqual(item.geometry?.blockWidth ?? -1, fresh.geometry?.blockWidth ?? -2, accuracy: 0.001, label)
            XCTAssertTrue(item.geometry?.bubbleFrame == fresh.geometry?.bubbleFrame && item.geometry?.contentFrame == fresh.geometry?.contentFrame && item.geometry?.stampFrame == fresh.geometry?.stampFrame, label)
            XCTAssertTrue(item.body?.host.size == fresh.body?.host.size && item.body?.host.origins == fresh.body?.host.origins && item.date?.host.size == fresh.date?.host.size, label)
            XCTAssertEqual(item.markup?.width ?? -1, fresh.markup?.width ?? -1, accuracy: 0.001, label)
        }
        for render: ChatItemRenderType in [.bubble, .list] {
            for msg in messages {
                let entry = resizeEntry(msg, render)
                let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 620, height: 0), entry: entry, interaction: interaction, presentation: theme, channelCommentButton: nil))
                _ = item.makeSize(620, oldWidth: 0)
                let initialDate = item.date
                for width in [620, 920, 480, 180, 1040] as [CGFloat] {
                    _ = item.makeSize(width, oldWidth: 0)
                    try assertMatchesFresh(item, entry: entry, width: width, label: "\(render) id=\(msg.id.id) w=\(width)")
                }
                if let initialDate { XCTAssertTrue(item.date === initialDate) }
            }
        }
        let listEntry = resizeEntry(messages[2], .list)
        let listItem = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 700, height: 0), entry: listEntry, interaction: interaction, presentation: theme, channelCommentButton: nil))
        _ = listItem.makeSize(700, oldWidth: 0)
        let (bodyBefore, dateBefore) = (listItem.body, listItem.date)
        interaction.update(animated: false) { $0.withSelectedMessages([messages[2].id]) }
        _ = listItem.makeSize(700, oldWidth: 0)
        try assertMatchesFresh(listItem, entry: listEntry, width: 700, label: "selecting on")
        XCTAssertTrue(listItem.body === bodyBefore && listItem.date === dateBefore)
        interaction.update(animated: false) { $0.withoutSelectionState() }
        _ = listItem.makeSize(700, oldWidth: 0)
        try assertMatchesFresh(listItem, entry: listEntry, width: 700, label: "selecting off")
    }

    func testCompactMediaGroupedAudioAndCardResizeMatchFreshMeasurement() throws {
        let fixture = try resizeConversation(id: 61, title: "Media Resize Group", forwardName: "Forwarded Author")
        let interaction = fixture.interaction
        let (reactions, markup) = (resizeReactions(), resizeMarkup(actionTitle: "Details", inline: true))
        func photo(_ id: Int64, _ w: Int32, _ h: Int32) -> TelegramMediaImage {
            TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [.init(dimensions: PixelDimensions(width: w, height: h), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }
        let landscape = fixture.message(1, incoming: true, text: "Landscape photo with wrapping caption.", media: [photo(101, 1200, 800)], attributes: [reactions])
        let longCaption = String(repeating: "The portrait caption wraps around the photo's narrow edges.\n", count: 18) + "Last line of the caption"
        let portrait = fixture.message(2, incoming: false, text: longCaption, media: [photo(102, 420, 960)], forward: fixture.forward)
        let withMarkup = fixture.message(3, incoming: true, text: "Photo with markup.", media: [photo(103, 900, 700)], attributes: [markup])
        let albumInfo = MessageGroupInfo(stableId: 500)
        let albumMsgs = [
            fixture.message(10, incoming: true, text: "Album caption across four photos.", media: [photo(201, 1000, 800)], attributes: [reactions], groupInfo: albumInfo),
            fixture.message(11, incoming: true, media: [photo(202, 800, 1000)], groupInfo: albumInfo),
            fixture.message(12, incoming: true, media: [photo(203, 1200, 900)], groupInfo: albumInfo),
            fixture.message(13, incoming: true, media: [photo(204, 900, 900)], groupInfo: albumInfo)
        ]

        func musicAlbum(baseId: Int32, incoming: Bool, render: ChatItemRenderType, multiCaption: Bool) -> ChatHistoryEntry {
            let info = MessageGroupInfo(stableId: UInt32(5000 + baseId))
            let msgs = (0 ..< 3).map { j -> Message in
                let id = baseId + Int32(j)
                let file = makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: Int64(8000 + id)), resource: LocalFileMediaResource(fileId: Int64(8000 + id)),
                                                 mimeType: "audio/mpeg", size: 4_200_000, attributes: [.Audio(isVoice: false, duration: 215, title: "Track \(j + 1)", performer: "Artist", waveform: nil), .FileName(fileName: "t\(j).mp3")])
                return fixture.message(id, incoming: incoming, text: j == 0 ? "Grouped audio caption." : (multiCaption && j == 2 ? "Second track caption." : ""), media: [file], attributes: j == 0 ? [reactions] : [], groupInfo: info)
            }
            return .groupedPhotos(msgs.map { resizeEntry($0, render) }, groupInfo: info)
        }

        let replyTarget = fixture.message(1, incoming: true, text: "Original message", timestamp: 1_799_999_000)
        let replyAttr = ReplyMessageAttribute(messageId: replyTarget.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        let assoc = SimpleDictionary([replyTarget.id: replyTarget])
        func cardMsg(_ id: Int32, incoming: Bool, media: Media, attrs: [MessageAttribute] = [], forward: MessageForwardInfo? = nil, reply: Bool = false) -> Message {
            fixture.message(id, incoming: incoming, media: [media], attributes: reply ? attrs + [replyAttr] : attrs, forward: forward, associatedMessages: reply ? assoc : .init(), associatedIds: reply ? [replyTarget.id] : [])
        }
        let poll = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 901), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Which renders fastest?", textEntities: [],
                                     options: [.init(text: "First", entities: [], opaqueIdentifier: Data([1]), date: nil, addedBy: nil), .init(text: "Second", entities: [], opaqueIdentifier: Data([2]), date: nil, addedBy: nil)],
                                     correctAnswers: nil, results: .init(voters: nil, totalVoters: 10, recentVoters: [], solution: nil, hasUnseenVotes: false, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        let cardMessages = [
            cardMsg(10, incoming: true, media: poll, attrs: [reactions, markup], reply: true),
            cardMsg(11, incoming: false, media: poll, attrs: [reactions], forward: fixture.forward, reply: true),
            cardMsg(12, incoming: true, media: TelegramMediaContact(firstName: "Elena", lastName: "Rostova", phoneNumber: "+12025550142", peerId: fixture.friend.id, vCardData: nil), attrs: [reactions], forward: fixture.forward),
            cardMsg(14, incoming: true, media: TelegramMediaTodo(flags: [.othersCanComplete], text: "Checklist", textEntities: [], items: [.init(text: "Verify", entities: [], id: 1)], completions: []), attrs: [reactions]),
            cardMsg(16, incoming: true, media: TelegramMediaAction(action: .phoneCall(callId: 1600, discardReason: .hangup, duration: 185, isVideo: false))),
            cardMsg(18, incoming: true, media: TelegramMediaGiveaway(flags: [.onlyNewSubscribers], channelPeerIds: [fixture.groupId], countries: [], quantity: 5, prize: .premium(months: 3), untilDate: 1_900_000_000, prizeDescription: "Premium"), attrs: [reactions]),
            cardMsg(19, incoming: false, media: TelegramMediaInvoice(title: "Pro", description: "Speed", photo: nil, receiptMessageId: nil, currency: "XTR", totalAmount: 499, startParam: "pro", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: TelegramMediaInvoice.lastVersion), reply: true),
            cardMsg(20, incoming: true, media: TelegramMediaAction(action: .giftCode(slug: "abc123", fromGiveaway: false, isUnclaimed: false, boostPeerId: nil, months: 6, currency: nil, amount: nil, cryptoCurrency: nil, cryptoAmount: nil, text: nil, entities: nil)))
        ]

        for render: ChatItemRenderType in [.bubble, .list] {
            for (idx, entry) in [resizeEntry(landscape, render), resizeEntry(portrait, render), resizeEntry(withMarkup, render), .groupedPhotos(albumMsgs.map { resizeEntry($0, render) }, groupInfo: albumInfo)].enumerated() {
                let item = try XCTUnwrap(ChatCompactMediaItem.make(CGSize(width: 620, height: 0), entry: entry, interaction: interaction, presentation: theme))
                _ = item.makeSize(620, oldWidth: 0)
                _ = item.makeSize(920, oldWidth: 620)
                for width in [220, 380, 620, 920] as [CGFloat] {
                    _ = item.makeSize(width, oldWidth: 0)
                    let fresh = try XCTUnwrap(ChatCompactMediaItem.make(CGSize(width: width, height: 0), entry: entry, interaction: interaction, presentation: theme))
                    _ = fresh.makeSize(width, oldWidth: 0)
                    XCTAssertEqual(item.height, fresh.height, accuracy: 0.001, "\(render) m\(idx) w=\(width)")
                    XCTAssertTrue(item.geometry.bubble == fresh.geometry.bubble && item.geometry.media == fresh.geometry.media && item.geometry.caption == fresh.geometry.caption && item.geometry.stamp == fresh.geometry.stamp && item.geometry.reactions == fresh.geometry.reactions)
                    XCTAssertTrue(item.caption?.host.size == fresh.caption?.host.size && item.grid?.size == fresh.grid?.size)
                    if render == .bubble, entry.message?.id == portrait.id {
                        let caption = try XCTUnwrap(item.caption)
                        let frame = try XCTUnwrap(item.geometry.caption)
                        caption.selectedRange.range = (longCaption as NSString).range(of: "Last line of the caption")
                        let lastLine = try XCTUnwrap(caption.drawnSelectionRects(size: frame.size).last)
                        XCTAssertTrue(caption.host.lines.count > 18 && frame.minY >= item.geometry.media.maxY && !item.geometry.stamp.intersects(lastLine.offsetBy(dx: frame.minX, dy: frame.minY)))
                    }
                }
            }

            for entry in [musicAlbum(baseId: 20, incoming: true, render: render, multiCaption: false), musicAlbum(baseId: 30, incoming: false, render: render, multiCaption: true)] {
                let item = try XCTUnwrap(ChatCompactGroupedAudioItem.make(CGSize(width: 620, height: 0), entry: entry, interaction: interaction, presentation: theme))
                _ = item.makeSize(620, oldWidth: 0)
                _ = item.makeSize(920, oldWidth: 620)
                for width in [260, 480, 920] as [CGFloat] {
                    _ = item.makeSize(width, oldWidth: 0)
                    let fresh = try XCTUnwrap(ChatCompactGroupedAudioItem.make(CGSize(width: width, height: 0), entry: entry, interaction: interaction, presentation: theme))
                    _ = fresh.makeSize(width, oldWidth: 0)
                    XCTAssertEqual(item.height, fresh.height, accuracy: 0.001)
                    XCTAssertTrue(item.geometry.bubble == fresh.geometry.bubble && item.geometry.media == fresh.geometry.media && item.trackFrames == fresh.trackFrames && item.captionFrames == fresh.captionFrames)
                }
            }

            for msg in cardMessages {
                let entry = resizeEntry(msg, render)
                guard let item = ChatCompactCardItem.make(CGSize(width: 620, height: 0), entry: entry, interaction: interaction, presentation: theme) else { continue }
                _ = item.makeSize(620, oldWidth: 0)
                for width in [260, 480, 920] as [CGFloat] {
                    _ = item.makeSize(width, oldWidth: 0)
                    let fresh = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: width, height: 0), entry: entry, interaction: interaction, presentation: theme))
                    _ = fresh.makeSize(width, oldWidth: 0)
                    XCTAssertEqual(item.height, fresh.height, accuracy: 0.001)
                    XCTAssertTrue(item.geometry == fresh.geometry && item.compactReply?.frame == fresh.compactReply?.frame && item.markup?.width == fresh.markup?.width)
                }
            }
        }
    }
}
