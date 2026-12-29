import Foundation
import TelegramCore
import XCTest
@testable import NewsUI

final class NewsPostBodyTests: XCTestCase {
    private let text = """
    🆕 Редакции Share удалось пообщаться с разработчиками «Войны Миров: Сибирь».

    › Вы разрабатываете линейную игру с одной концовкой?

    Вы можете проходить игру по стелсу, можете игнорировать некоторых противников.

    › Треножники — один из главных образов «Войны миров».

    В визуальной фантастике есть важный принцип: инопланетный механизм должен быть комплементарен окружению.

    Подать заявку на участие уже можно на странице в Steam, доступ к демоверсии откроется 14 декабря.
    """

    func testSpokenTextLeavesOutOnlyTheCustomEmoji() {
        for next in ["🏽", "\u{FE0F}", "\u{301}", "\u{200D}👧"] {
            let text = NewsCompactText(text: "News 👩" + next + "!", entities: [.init(range: 5 ..< 7, type: .CustomEmoji(stickerPack: nil, fileId: 1))], matches: [])
            XCTAssertEqual(Array(text.spoken.utf16), Array(("News " + next + "!").utf16))
        }
    }

    private func range(_ part: String) -> Range<Int> {
        let found = (text as NSString).range(of: part)
        return found.location ..< found.location + found.length
    }

    private func sharePost(extra: [EngineMessage.Attribute] = []) -> EngineRawMessage {
        let channel = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(77))
        let entities = [
            MessageTextEntity(range: range("🆕"), type: .CustomEmoji(stickerPack: nil, fileId: 5_368_324_170_671_202_286)),
            MessageTextEntity(range: range("› Вы разрабатываете линейную игру с одной концовкой?"), type: .Bold),
            MessageTextEntity(range: range("Вы можете проходить игру по стелсу, можете игнорировать некоторых противников."), type: .BlockQuote(isCollapsed: true)),
            MessageTextEntity(range: range("В визуальной фантастике есть важный принцип: инопланетный механизм должен быть комплементарен окружению."), type: .BlockQuote(isCollapsed: true)),
            MessageTextEntity(range: range("странице в Steam"), type: .TextUrl(url: "https://store.steampowered.com/app/1")),
            MessageTextEntity(range: range("Share"), type: .Custom(type: 1)),
        ]
        let reactions = ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [.init(value: .builtin("🔥"), count: 31, chosenOrder: nil)], recentPeers: [], topPeers: [])
        let attributes: [EngineMessage.Attribute] = [
            TextEntitiesMessageAttribute(entities: entities),
            EditedMessageAttribute(date: 1_800_000_100, isHidden: false),
            ViewCountMessageAttribute(count: 9_200),
            AuthorSignatureMessageAttribute(signature: "Share"),
            reactions,
        ] + extra
        let document = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 7), partialReference: nil, resource: LocalFileMediaResource(fileId: 7), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/pdf", size: nil, attributes: [.FileName(fileName: "interview.pdf")], alternativeRepresentations: [])
        return EngineRawMessage(stableId: 1, stableVersion: 3, id: EngineMessage.Id(peerId: channel, namespace: Namespaces.Message.Cloud, id: 4_120), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: text, attributes: attributes, media: [document], peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func newsTextViewDraws(_ message: EngineRawMessage) -> Bool {
        guard !message.text.isEmpty, message.media.isEmpty else { return false }
        return message.attributes.allSatisfy { attribute in
            if let entities = attribute as? TextEntitiesMessageAttribute {
                return entities.entities.allSatisfy { entity in
                    switch entity.type {
                    case .Spoiler, .BankCard, .TonAddress, .FormattedDate, .Bold, .Italic, .Underline, .Strikethrough, .Url, .TextUrl, .Mention, .TextMention, .Hashtag, .BotCommand, .Email, .PhoneNumber, .BlockQuote, .Pre, .Code:
                        return true
                    case .CustomEmoji, .Custom, .Unknown:
                        return false
                    }
                }
            }
            return attribute is EditedMessageAttribute || attribute is RestrictedContentMessageAttribute || attribute is WebpagePreviewMessageAttribute
        }
    }

    func testReaderBodyOfAPostWithCustomEmojiQuotesBulletsAndALinkIsDrawableText() {
        let post = sharePost()
        XCTAssertFalse(newsTextViewDraws(post))

        let body = NewsPostContentCache.bodyMessage(post)

        XCTAssertTrue(newsTextViewDraws(body))
        XCTAssertEqual(body.text, post.text)
        XCTAssertTrue(body.text.hasPrefix("🆕 "))
        XCTAssertTrue(body.media.isEmpty)
        let types = body.textEntitiesAttribute?.entities.map(\.type) ?? []
        XCTAssertEqual(types.filter { $0 == .BlockQuote(isCollapsed: true) }.count, 2)
        XCTAssertTrue(types.contains(.TextUrl(url: "https://store.steampowered.com/app/1")))
        XCTAssertTrue(types.contains(.Bold))
        XCTAssertFalse(types.contains { if case .CustomEmoji = $0 { return true } else { return false } })
        let quotes = body.textEntitiesAttribute?.entities.filter { $0.type == .BlockQuote(isCollapsed: true) }.map(\.range) ?? []
        XCTAssertEqual(quotes, [range("Вы можете проходить игру по стелсу, можете игнорировать некоторых противников."), range("В визуальной фантастике есть важный принцип: инопланетный механизм должен быть комплементарен окружению.")])
        XCTAssertTrue(body.attributes.contains { $0 is EditedMessageAttribute })
        XCTAssertFalse(body.attributes.contains { $0 is ReactionsMessageAttribute || $0 is ViewCountMessageAttribute || $0 is AuthorSignatureMessageAttribute })
    }

    func testReaderBodyKeepsTheRestrictionOfARestrictedPost() {
        let restriction = RestrictedContentMessageAttribute(rules: [.init(platform: "all", reason: "copyright", text: "Unavailable")])
        let body = NewsPostContentCache.bodyMessage(sharePost(extra: [restriction]))
        XCTAssertTrue(body.attributes.contains { $0 is RestrictedContentMessageAttribute })
    }
}
