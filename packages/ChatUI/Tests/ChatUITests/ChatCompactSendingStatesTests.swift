import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func sendingEntry(_ message: Message, group: [Message]? = nil, groupInfo: MessageGroupInfo? = nil) -> ChatHistoryEntry {
        func entry(_ message: Message) -> ChatHistoryEntry {
            .MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        }
        guard let group, let groupInfo else { return entry(message) }
        return .groupedPhotos(group.map(entry), groupInfo: groupInfo)
    }

    private func sendingMessage(id: Int32, namespace: Int32 = Namespaces.Message.Local, flags: MessageFlags, peer: TelegramUser, media: [Media],
                                group: MessageGroupInfo? = nil) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: namespace, id: id),
                       globallyUniqueId: nil, groupingKey: group.map { Int64($0.stableId) }, groupInfo: group, threadId: nil, timestamp: 1_800_000_000,
                       flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [],
                       media: media, peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                       associatedThreadInfo: nil, associatedStories: [:])
    }

    private func audioFile(_ id: Int64, round: Bool) -> TelegramMediaFile {
        let attributes: [TelegramMediaFileAttribute] = round
            ? [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]
            : [.Audio(isVoice: false, duration: 150, title: "Track \(id)", performer: "Band", waveform: nil), .FileName(fileName: "track\(id).mp3")]
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                                 previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: round ? "video/mp4" : "audio/mpeg",
                                 size: 600_000, attributes: attributes, alternativeRepresentations: [])
    }

    func testOutgoingRoundVideoAndMusicShowSendingAndFailedStates() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        for round in [true, false] {
            for (flags, sending, failed) in [(MessageFlags.Unsent, true, false), (MessageFlags.Failed, false, true), (MessageFlags(), false, false)] {
                let message = sendingMessage(id: 1, namespace: flags.isEmpty ? Namespaces.Message.Cloud : Namespaces.Message.Local, flags: flags, peer: peer,
                                             media: [audioFile(11, round: round)])
                let item = try XCTUnwrap(ChatCompactMediaAudioItem.make(CGSize(width: 460, height: 0), entry: sendingEntry(message), interaction: interaction, presentation: theme),
                                         "round \(round) flags \(flags)")
                _ = item.makeSize(460, oldWidth: 0)
                XCTAssertEqual(item.sending, sending)
                XCTAssertEqual(item.isFailed, failed)
                XCTAssertEqual(item.delivery?.clock != nil, sending, "round \(round)")
                XCTAssertEqual(item.delivery?.failed != nil, failed, "round \(round)")
                XCTAssertEqual(item.historyRowActions.sending, sending)
                XCTAssertEqual(item.historyRowActions.isFailed, failed)
                if sending || failed {
                    XCTAssertTrue(item.statusMarks.isEmpty)
                }
            }
        }
    }

    func testOutgoingMusicAlbumShowsSendingAndFailedStates() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let info = MessageGroupInfo(stableId: 7)
        for (flags, sending, failed) in [(MessageFlags.Unsent, true, false), (MessageFlags.Failed, false, true)] {
            let messages = [21, 22].map { sendingMessage(id: Int32($0), flags: flags, peer: peer, media: [audioFile(Int64($0), round: false)], group: info) }
            let item = try XCTUnwrap(ChatCompactGroupedAudioItem.make(CGSize(width: 460, height: 0), entry: sendingEntry(messages[0], group: messages, groupInfo: info),
                                                                      interaction: interaction, presentation: theme), "flags \(flags)")
            _ = item.makeSize(460, oldWidth: 0)
            XCTAssertEqual(item.sending, sending)
            XCTAssertEqual(item.isFailed, failed)
            XCTAssertEqual(item.delivery?.clock != nil, sending)
            XCTAssertEqual(item.delivery?.failed != nil, failed)
            XCTAssertEqual(item.historyRowActions.sending, sending)
            XCTAssertEqual(item.historyRowActions.isFailed, failed)
        }
    }

    func testOutgoingDiceAndLocationShowSendingAndFailedStates() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let media: [Media] = [TelegramMediaDice(emoji: "🎲"), TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)]
        for item in media {
            for (flags, sending, failed) in [(MessageFlags.Unsent, true, false), (MessageFlags.Failed, false, true), (MessageFlags(), false, false)] {
                let message = sendingMessage(id: 31, namespace: flags.isEmpty ? Namespaces.Message.Cloud : Namespaces.Message.Local, flags: flags, peer: peer, media: [item])
                let entry = sendingEntry(message)
                let row: ChatCompactStickerLocationRow = try XCTUnwrap(item is TelegramMediaDice
                    ? ChatCompactStickerItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme)
                    : ChatCompactLocationItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme), "\(item) \(flags)")
                _ = row.makeSize(460, oldWidth: 0)
                XCTAssertEqual(row.sending, sending)
                XCTAssertEqual(row.isFailed, failed)
                XCTAssertEqual(row.delivery?.clock != nil, sending, "\(item)")
                XCTAssertEqual(row.delivery?.failed != nil, failed, "\(item)")
                XCTAssertEqual(row.historyRowActions.sending, sending)
                XCTAssertEqual(row.historyRowActions.isFailed, failed)
            }
        }
    }
}
