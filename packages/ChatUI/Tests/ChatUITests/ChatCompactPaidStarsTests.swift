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
    func testPaidMessageStarsShowOnFileVoiceMusicAndAlbumRows() throws {
        let context = try sharedCardAccount()
        let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(5))
        let group = TelegramGroup(id: groupId, title: "Group", photo: [], participantCount: 3, role: .member, membership: .Member, flags: [], defaultBannedRights: nil,
                                  migrationReference: nil, creationDate: 0, version: 0)
        let author = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        let stars = PaidStarsMessageAttribute(stars: StarsAmount(value: 3, nanos: 0), postponeSending: false)
        func file(_ id: Int64, mime: String, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                              previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: 4096,
                              attributes: attributes, alternativeRepresentations: [])
        }
        func message(_ id: Int32, media: Media, paid: Bool, group info: MessageGroupInfo? = nil) -> Message {
            var peers = SimpleDictionary<PeerId, Peer>()
            peers[groupId] = group
            peers[author.id] = author
            return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil,
                           groupingKey: info.map { Int64($0.stableId) }, groupInfo: info, threadId: nil, timestamp: 1_800_000_000, flags: [.Incoming], tags: [], globalTags: [],
                           localTags: [], customTags: [], forwardInfo: nil, author: author, text: "", attributes: paid ? [stars] : [], media: [media],
                           peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        func entry(_ message: Message) -> ChatHistoryEntry {
            .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        }
        let voice = file(1, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
        let document = file(2, mime: "application/pdf", attributes: [.FileName(fileName: "report.pdf")])
        let music = file(3, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")])
        for (media, name) in [(voice, "voice"), (document, "file")] {
            let plain = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry(message(1, media: media, paid: false)), interaction: interaction, presentation: theme), name)
            let paid = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry(message(1, media: media, paid: true)), interaction: interaction, presentation: theme), name)
            XCTAssertNil(plain.mediaChrome?.paid, name)
            XCTAssertEqual(paid.mediaChrome?.paid?.count.attributedString.string, "3", name)
        }
        let musicPaid = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: entry(message(2, media: music, paid: true)), interaction: interaction, presentation: theme))
        XCTAssertEqual(musicPaid.mediaChrome?.paid?.count.attributedString.string, "3")
        XCTAssertNil(try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: entry(message(3, media: music, paid: false)), interaction: interaction, presentation: theme)).mediaChrome?.paid)

        let info = MessageGroupInfo(stableId: 4)
        let album = ChatHistoryEntry.groupedPhotos([message(10, media: music, paid: true, group: info), message(11, media: music, paid: true, group: info)].map(entry), groupInfo: info)
        let albumRow = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: album, interaction: interaction, presentation: theme))
        XCTAssertEqual(albumRow.mediaChrome?.paid?.count.attributedString.string, "6")
    }
}
