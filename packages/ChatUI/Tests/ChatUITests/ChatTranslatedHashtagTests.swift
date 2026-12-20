import AppKit
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testTranslatedHashtagsChooseOnlyAmongUnresolvedOriginals() throws {
        let match = ChatTranslatedHashtags.match
        XCTAssertEqual(match(["#bug", "#bug"], ["#ошибка", "#ошибка"]), ["#ошибка": ["#bug"]])
        XCTAssertEqual(match(["#one", "#two"], ["#two", "#one"]), [:])
        XCTAssertEqual(match([], ["#extra"]), [:])
        XCTAssertEqual(match(["#bug"], ["#ошибка", "#extra"]), [:])
        let candidates = match(["#bug", "#macOS", "#issue"], ["#ошибка", "#ошибка", "#macOS"])
        XCTAssertEqual(candidates, ["#ошибка": ["#bug", "#issue"]])
        XCTAssertEqual(match(["#bug", "#issue"], ["#bug", "#bug"]), ["#bug": ["#bug", "#issue"]])
        var selected: String?
        let menu = ChatTranslatedHashtags.menu(try XCTUnwrap(candidates["#ошибка"])) { selected = $0 }
        XCTAssertEqual(menu.items.map(\.title), ["#bug", "#issue"])
        XCTAssertNil(selected)
        menu.performActionForItem(at: 1)
        XCTAssertEqual(selected, "#issue")
    }

    func testTranslatedHashtagsCopyOnlyWholeLinks() throws {
        try cardContext { _, peer, _ in
            let original = "#bug@channel $USD"
            let translated = "#ошибка $RUB"
            let translation = TranslationMessageAttribute(text: translated, entities: [
                MessageTextEntity(range: 0..<7, type: .Hashtag), MessageTextEntity(range: 8..<12, type: .Hashtag)
            ], toLang: "ru")
            let message = cardMessage(chat: peer, media: []).withUpdatedText(original).withUpdatedAttributes([
                TextEntitiesMessageAttribute(entities: [
                    MessageTextEntity(range: 0..<12, type: .Hashtag), MessageTextEntity(range: 13..<17, type: .Hashtag)
                ]), translation, SummarizationMessageAttribute(fromLang: "en", summary: .init(text: "#ошибка", entities: [translation.entities[0]]))
            ])
            let links = LinkHooks.shared
            defer { LinkHooks.install(links) }
            LinkHooks.install(.init(callbackLink: links.callbackLink, globalLinkExecutor: { TextViewInteractions(makeLinkType: { _ in .hashtag }) },
                                    openExternalLink: links.openExternalLink, markdownLink: links.markdownLink, externalLink: links.externalLink,
                                    linkPayload: links.linkPayload, detectLinks: links.detectLinks))
            let text = NSMutableAttributedString(string: translated)
            let first = cardEntry(cardMessage(id: 99, chat: peer, media: []))
            for entity in translation.entities {
                text.addAttribute(.link, value: "link", range: NSRange(entity.range))
            }
            text.addAttribute(.underlineStyle, value: 1, range: NSRange(1..<3))
            XCTAssertEqual(ChatHostSelectableText.wordRange(text, at: 2), NSRange(0..<7))
            func copy(_ range: Range<Int>, summary: Bool = false) -> [String]? {
                let data = MessageEntryAdditionalData(translate: .complete(toLang: "ru"), summarize: summary ? .complete(toLang: nil) : nil)
                let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, data))
                let album = ChatHistoryEntry.groupedPhotos([first, entry], groupInfo: MessageGroupInfo(stableId: 41))
                return ChatTranslatedHashtags.copyTargets(in: text, range: NSRange(range), message: message, entry: album)
            }
            XCTAssertEqual(copy(0..<7), ["#bug@channel"])
            XCTAssertNil(copy(0..<7, summary: true))
            XCTAssertNil(copy(1..<4))
            XCTAssertNil(copy(0..<12))
            XCTAssertNil(copy(8..<12))
            XCTAssertEqual(text.string, translated)
        }
    }

    func testTranslatedHashtagsKeepOriginalTargetsInTextAndPhotoCaptions() throws {
        try cardContext { _, peer, interaction in
            let original = "🐞 Found #bug in #macOS"
            let translated = "🐞 В #macOS найдена #ошибка"
            let summary = "#macOS #issue"
            let message = cardMessage(chat: peer, media: []).withUpdatedAuthor(peer).withUpdatedFlags([.Incoming])
                .withUpdatedText(original).withUpdatedAttributes([
                    TextEntitiesMessageAttribute(entities: generateTextEntities(original, enabledTypes: [.hashtag])),
                    TranslationMessageAttribute(text: translated, entities: generateTextEntities(translated, enabledTypes: [.hashtag]), toLang: "ru"),
                    SummarizationMessageAttribute(fromLang: "en", summary: .init(text: summary, entities: generateTextEntities(summary, enabledTypes: [.hashtag])))
                ])
            let size = CGSize(width: 460, height: 0)
            func entry(_ data: MessageEntryAdditionalData) -> ChatHistoryEntry {
                .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, data))
            }
            func body(_ entry: ChatHistoryEntry) throws -> NSAttributedString {
                let row = try XCTUnwrap(ChatCompactTextItem(size, entry: entry, interaction: interaction, presentation: theme, channelCommentButton: nil))
                return row.text
            }
            func check(_ rendered: NSAttributedString, _ text: String, _ targets: [String: String], line: UInt = #line) {
                XCTAssertEqual(rendered.string, text, line: line)
                var links: [String: String] = [:]
                rendered.enumerateAttribute(.link, in: NSRange(location: 0, length: rendered.length)) { value, range, _ in
                    if let tag = value as? String {
                        links[(rendered.string as NSString).substring(with: range)] = tag
                    }
                }
                XCTAssertEqual(links, targets, line: line)
            }

            let translation = entry(.init(translate: .complete(toLang: "ru")))
            let targets = ["#macOS": "#macOS", "#ошибка": "#bug"]
            check(try body(translation), translated, targets)
            let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 1), representations: [
                TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 800, height: 600), resource: LocalFileMediaResource(fileId: 1),
                                                 progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            ], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let media = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: translation.withUpdatedMessageMedia(photo), interaction: interaction, presentation: theme))
            check(try XCTUnwrap(media.caption).attributedString, translated, targets)
            check(try body(cardEntry(message)), original, ["#bug": "#bug", "#macOS": "#macOS"])
            let summarized = entry(.init(translate: .complete(toLang: "ru"), summarize: .complete(toLang: nil)))
            check(try body(summarized), summary, ["#macOS": "#macOS", "#issue": "#issue"])
        }
    }
}
