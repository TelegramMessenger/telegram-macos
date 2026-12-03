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
    private func game(withImage: Bool) -> TelegramMediaGame {
        let image: TelegramMediaImage? = withImage
            ? TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 9_300_001),
                                 representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 360), resource: LocalFileMediaResource(fileId: 9_300_001),
                                                                                    progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)],
                                 immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            : nil
        return TelegramMediaGame(gameId: 9_300_010, accessHash: 1, name: "labgame", title: "Lab Game", description: "Tap the colored bars", image: image, file: nil)
    }

    private func gameMessage(chat: Peer, game: TelegramMediaGame, text: String) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chat.id] = chat
        let play = ReplyMarkupMessageAttribute(rows: [ReplyMarkupRow(buttons: [ReplyMarkupButton(title: "Play Lab Game", titleWhenForwarded: nil,
                                                                                                  action: .callback(requiresPassword: false, data: MemoryBuffer()), style: nil)])],
                                               flags: [.inline], placeholder: nil)
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: [.Incoming], tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: chat, text: text, attributes: [play], media: [game], peers: peers,
                       associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testGameMessageMapsToItsPreviewLikeRelease() throws {
        try cardContext { _, peer, _ in
            let message = gameMessage(chat: peer, game: game(withImage: true), text: "")
            guard case let .content(content)? = ChatCompactTextEntry.webpage(message, allowsPreview: true) else { return XCTFail("a game has a preview") }
            XCTAssertEqual(content.title, "labgame")
            XCTAssertEqual(content.text, "Tap the colored bars")
            XCTAssertNotNil(content.image)
            guard case .ignored? = ChatCompactTextEntry.webpage(message, allowsPreview: false) else { return XCTFail("a game preview is ignored when previews are off") }
        }
    }

    func testGameWithAndWithoutTextOrImageIsAcceptedByTheTextRowAndHasAPreviewKind() throws {
        try cardContext { context, peer, interaction in
            for (withImage, text) in [(true, ""), (false, ""), (true, "Lab Game"), (false, "Lab Game")] {
                let message = gameMessage(chat: peer, game: game(withImage: withImage), text: text)
                XCTAssertTrue(ChatCompactTextEntry.eligible(cardEntry(message), interaction: interaction, context: context), "image \(withImage) text '\(text)'")
                guard case let .content(content)? = ChatCompactTextEntry.webpage(message, allowsPreview: true) else { return XCTFail("a game has a preview") }
                XCTAssertNotNil(ChatWebpagePreview(content, message: message).kind)
            }
        }
    }

    private func animatedGame() -> TelegramMediaGame {
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_300_020), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_300_020),
                                     previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 2048,
                                     attributes: [.Animated, .Video(duration: 2, size: PixelDimensions(width: 400, height: 300), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                                     alternativeRepresentations: [])
        return TelegramMediaGame(gameId: 9_300_012, accessHash: 1, name: "animgame", title: "Anim Game", description: "A game with an animation", image: nil, file: file)
    }

    private func gameButtonMessage(chat: Peer, game: TelegramMediaGame, action: ReplyMarkupButtonAction) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chat.id] = chat
        let play = ReplyMarkupMessageAttribute(rows: [ReplyMarkupRow(buttons: [ReplyMarkupButton(title: "Play", titleWhenForwarded: nil, action: action, style: nil)])], flags: [.inline], placeholder: nil)
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: [.Incoming], tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: chat, text: "", attributes: [play], media: [game], peers: peers,
                       associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testGameRowsKeepTheirPreviewAndPlayButtonForPictureAnimationAndWebAppButtons() throws {
        try cardContext { _, peer, interaction in
            installPreviewHooks()
            for game in [game(withImage: true), game(withImage: false), animatedGame()] {
                for action in [ReplyMarkupButtonAction.callback(requiresPassword: false, data: MemoryBuffer()), .openWebApp] {
                    let message = gameButtonMessage(chat: peer, game: game, action: action)
                    let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: cardEntry(message), interaction: interaction, presentation: theme, channelCommentButton: nil),
                                             "\(game.name) \(action)")
                    _ = item.makeSize(460, oldWidth: 0)
                    XCTAssertNotNil(item.webpageLayout, "\(game.name) \(action)")
                    XCTAssertNotNil(item.markup, "\(game.name) \(action)")
                    XCTAssertGreaterThan(item.height, 0)
                    XCTAssertNil(item.body)
                    let preview = try XCTUnwrap(item.webpageLayout)
                    XCTAssertEqual(item.geometry?.contentSize.height, preview.size.height + ChatCompactRowGeometry.webpageInset, "\(game.name) \(action)")
                }
            }
        }
    }
}
