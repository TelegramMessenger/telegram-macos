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
    private func broadcastChannel(_ id: Int64, title: String) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: nil, title: title, username: nil, photo: [],
                        creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil,
                        adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                        backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                        subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    func testForwardedStickersAndMusicUseTheReleaseForwardHeader() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Sender")
        let author = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3)), name: "Alice")
        let channel = broadcastChannel(9, title: "News")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        func entry(_ message: Message) -> ChatHistoryEntry {
            .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        }
        let sticker = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 11), partialReference: nil, resource: LocalFileMediaResource(fileId: 11),
                                        previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 2048,
                                        attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))],
                                        alternativeRepresentations: [])
        let music = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 12), partialReference: nil, resource: LocalFileMediaResource(fileId: 12),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: 4096,
                                      attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")],
                                      alternativeRepresentations: [])
        let user = MessageForwardInfo(author: author, source: nil, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
        let post = MessageForwardInfo(author: author, source: channel, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])

        func stickerRow(_ info: MessageForwardInfo) throws -> ChatCompactStickerItem {
            let message = bubbleMessage(id: 3, flags: [.Incoming], peer: peer, author: peer, media: [sticker], forwardInfo: info)
            return try XCTUnwrap(ChatCompactStickerItem.make(size, entry: entry(message), interaction: interaction, presentation: theme))
        }
        let byUser = try stickerRow(user)
        _ = byUser.makeSize(460, oldWidth: 0)
        XCTAssertNotNil(byUser.bubbleForwardPhoto, "an author photo precedes the name")
        XCTAssertTrue(try XCTUnwrap(byUser.bubbleForward).attributedString.string.contains("Alice"))
        let accessory = try XCTUnwrap(byUser.bubbleForward).attributedString
        XCTAssertEqual(accessory.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, theme.colors.grayText, "a row without a bubble draws the header in the gray text colour")
        func musicRow(_ info: MessageForwardInfo) throws -> ChatCompactMediaAudioItem {
            let message = bubbleMessage(id: 4, flags: [.Incoming], peer: peer, author: peer, media: [music], forwardInfo: info)
            return try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: entry(message), interaction: interaction, presentation: theme))
        }
        XCTAssertNil(try musicRow(user).forwardHeader, "release shows no bubble forward header for music forwarded from a user")
        let own = MessageForwardInfo(author: channel, source: channel, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
        XCTAssertTrue(ChatCompactForward.showsMusicForward(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [music], forwardInfo: own)))
        XCTAssertFalse(ChatCompactForward.showsMusicForward(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [music], forwardInfo: post)))
    }
}
