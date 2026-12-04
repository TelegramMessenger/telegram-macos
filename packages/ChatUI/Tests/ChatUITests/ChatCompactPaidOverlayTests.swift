import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testPaidMessageStarsShowOnOverlayMediaStickersLocationsAndListRows() throws {
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
        let context = try sharedCardAccount()
        let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(5))
        let group = TelegramGroup(id: groupId, title: "Group", photo: [], participantCount: 3, role: .member, membership: .Member, flags: [], defaultBannedRights: nil,
                                  migrationReference: nil, creationDate: 0, version: 0)
        let author = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        let stars = PaidStarsMessageAttribute(stars: StarsAmount(value: 3, nanos: 0), postponeSending: false)
        func message(_ id: Int32, media: Media?, paid: Bool, text: String = "", group info: MessageGroupInfo? = nil) -> Message {
            var peers = SimpleDictionary<PeerId, Peer>()
            peers[groupId] = group
            peers[author.id] = author
            return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil,
                           groupingKey: info.map { Int64($0.stableId) }, groupInfo: info, threadId: nil, timestamp: 1_800_000_000, flags: [.Incoming], tags: [], globalTags: [],
                           localTags: [], customTags: [], forwardInfo: nil, author: author, text: text, attributes: paid ? [stars] : [], media: media.map { [$0] } ?? [],
                           peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        func entry(_ message: Message, _ render: ChatItemRenderType) -> ChatHistoryEntry {
            .MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        }
        func file(_ id: Int64, mime: String, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                              previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: 4096,
                              attributes: attributes, alternativeRepresentations: [])
        }
        func photo(_ id: Int64) -> TelegramMediaImage {
            let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: id),
                                                                   progressiveSizes: [], immediateThumbnailData: nil)
            return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation], immediateThumbnailData: nil,
                                      reference: nil, partialReference: nil, flags: [])
        }
        let round = file(1, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        let sticker = file(2, mime: "image/webp", attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))])
        let document = file(3, mime: "application/pdf", attributes: [.FileName(fileName: "report.pdf")])
        let voice = file(4, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
        let music = file(5, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")])
        let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
        let venue = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: MapVenue(title: "Cafe", address: "1 St", provider: nil, id: nil, type: nil))

        for render: ChatItemRenderType in [.bubble, .list] {
            func paidText(_ chrome: ChatCompactChrome.Paid??) -> String? { chrome??.count.attributedString.string }
            let photoPaid = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: entry(message(10, media: photo(10), paid: true), render), interaction: interaction, presentation: theme), "photo \(render)")
            let photoPlain = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: entry(message(11, media: photo(11), paid: false), render), interaction: interaction, presentation: theme))
            XCTAssertEqual(paidText(render == .bubble ? .some(photoPaid.mediaChrome?.paid) : .some(photoPaid.listChrome?.paid)), "3", "photo \(render)")
            XCTAssertNil((render == .bubble ? photoPlain.mediaChrome?.paid : photoPlain.listChrome?.paid)?.count)

            let roundPaid = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: entry(message(12, media: round, paid: true), render), interaction: interaction, presentation: theme), "round \(render)")
            XCTAssertEqual(paidText(.some(render == .bubble ? roundPaid.mediaChrome?.paid : roundPaid.listChrome?.paid)), "3", "round \(render)")
            let musicPaid = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: entry(message(13, media: music, paid: true), render), interaction: interaction, presentation: theme), "music \(render)")
            XCTAssertEqual(paidText(.some(render == .bubble ? musicPaid.mediaChrome?.paid : musicPaid.listChrome?.paid)), "3", "music \(render)")

            for (media, name) in [(document, "file"), (voice, "voice")] {
                let row = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry(message(14, media: media, paid: true), render), interaction: interaction, presentation: theme), "\(name) \(render)")
                XCTAssertEqual(paidText(.some(render == .bubble ? row.mediaChrome?.paid : row.listChrome?.paid)), "3", "\(name) \(render)")
            }

            let stickerPaid = try XCTUnwrap(ChatCompactStickerItem.make(size, entry: entry(message(15, media: sticker, paid: true), render), interaction: interaction, presentation: theme), "sticker \(render)")
            let stickerPlain = try XCTUnwrap(ChatCompactStickerItem.make(size, entry: entry(message(16, media: sticker, paid: false), render), interaction: interaction, presentation: theme))
            XCTAssertEqual(stickerPaid.paid?.count.attributedString.string, "3", "sticker \(render)")
            XCTAssertNotNil(stickerPaid.stampParts.paid)
            XCTAssertNil(stickerPlain.paid)
            XCTAssertGreaterThan(stickerPaid.stampParts.size.width, stickerPlain.stampParts.size.width)

            for (media, name) in [(map, "map"), (venue, "venue")] {
                let row = try XCTUnwrap(ChatCompactLocationItem.make(size, entry: entry(message(17, media: media, paid: true), render), interaction: interaction, presentation: theme), "\(name) \(render)")
                XCTAssertEqual(row.paid?.count.attributedString.string, "3", "\(name) \(render)")
                XCTAssertNotNil(row.stampParts.paid)
            }

            let text = try XCTUnwrap(ChatCompactTextItem(size, entry: entry(message(18, media: nil, paid: true, text: "Hello"), render), interaction: interaction, presentation: theme, channelCommentButton: nil), "text \(render)")
            XCTAssertEqual(text.paid?.count.attributedString.string, "3", "text \(render)")
        }
    }
}
