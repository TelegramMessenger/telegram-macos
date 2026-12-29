import Foundation
import TelegramCore
import XCTest
@testable import MessageTypes

final class MessageTypesTests: XCTestCase {
    private let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])

    private func message(_ id: Int32, stableId: UInt32 = 7, media: [EngineRawMedia] = [], attributes: [EngineMessage.Attribute] = []) -> EngineRawMessage {
        EngineRawMessage(stableId: stableId, stableVersion: 0, id: EngineMessage.Id(peerId: EnginePeer.Id(1), namespace: 0, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Text", attributes: attributes, media: media, peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func file(_ mimeType: String, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 2), partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: attributes, alternativeRepresentations: [])
    }

    func testEverySharedMediaTabTakesItsOwnMedia() {
        let video = { (flags: TelegramMediaVideoFlags) in TelegramMediaFileAttribute.Video(duration: 1, size: PixelDimensions(width: 2, height: 2), flags: flags, preloadSize: nil, coverTime: nil, videoCodec: nil) }
        let page = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 3), content: .Pending(0, nil))
        let samples: [(String, EngineRawMedia)] = [
            ("photo", photo), ("video", file("video/mp4", [video([])])), ("round", file("video/mp4", [video([.instantRoundVideo])])), ("gif", file("video/mp4", [video([]), .Animated])),
            ("song", file("audio/mpeg", [.Audio(isVoice: false, duration: 1, title: "A", performer: "B", waveform: nil)])), ("voice", file("audio/ogg", [.Audio(isVoice: true, duration: 1, title: nil, performer: nil, waveform: nil)])),
            ("file", file("text/plain", [.FileName(fileName: "a.txt")])), ("link", page),
        ]
        let expected: [(EngineMessage.Tags, [String])] = [
            (.photoOrVideo, ["photo", "video"]), (.gif, ["gif"]), (.music, ["song"]), (.voiceOrInstantVideo, ["round", "voice"]), (.file, ["file"]), (.webPage, ["link"]),
        ]
        for (tag, names) in expected {
            let belongs = sharedMediaPredicate(for: tag)
            XCTAssertEqual(samples.filter { belongs($0.1) }.map(\.0), names)
        }
    }

    func testAnOrdinaryMessageStaysOneSharedMediaItem() {
        let items = expandSharedMediaMessages([message(1, media: [photo]), message(2)], where: { _ in true })
        XCTAssertEqual(items.map(\.id.id), [1, 2])
        XCTAssertFalse(items.contains { isRichSharedMediaItem($0) })
    }

    func testAQuoteKeepsItsFormattingAcrossParagraphs() {
        let rich: [RichText] = [.concat([.plain("A "), .bold(.italic(.plain("b🙂")))]), .url(text: .plain("site"), url: "https://telegram.org", webpageId: nil)]
        let quote = EngineMessageReplyQuote(text: "plain", offset: nil, entities: [], media: nil, richText: rich)
        let shown = messageReplyQuoteText(quote)
        XCTAssertEqual(shown.text, "A b🙂\nsite")
        XCTAssertEqual(shown.entities, [MessageTextEntity(range: 2 ..< 5, type: .Italic), MessageTextEntity(range: 2 ..< 5, type: .Bold), MessageTextEntity(range: 6 ..< 10, type: .TextUrl(url: "https://telegram.org"))])
        XCTAssertEqual(messageReplyQuoteText(EngineMessageReplyQuote(text: "plain", offset: nil, entities: [], media: nil, richText: nil)).text, "plain")
    }

    func testRelativeDatesChangeTheirUnitAtTheRightSecond() {
        let expected: [(Int64, RelativeDateTimeEntityUnit, Int)] = [(0, .seconds, 0), (59, .seconds, 59), (60, .minutes, 1), (3600, .minutes, 60), (3601, .hours, 1), (86400, .hours, 24), (86401, .days, 1), (86400 * 10, .days, 10)]
        for (seconds, unit, value) in expected {
            let past = RelativeDateTimeEntityValue(date: 1_000_000, timestamp: 1_000_000 + seconds), future = RelativeDateTimeEntityValue(date: 1_000_000, timestamp: 1_000_000 - seconds)
            XCTAssertEqual([past.unit, future.unit], [unit, unit])
            XCTAssertEqual([past.value, future.value], [value, value])
            XCTAssertEqual([past.isPast, future.isPast], [seconds > 0, false])
        }
    }

    func testARowKeepsItsIdWhenTheMessageIsSent() {
        XCTAssertTrue(Set([message(-1).chatStableId]).contains(message(100).chatStableId))
        XCTAssertNotEqual(message(1).chatStableId, message(1, stableId: 8).chatStableId)
        XCTAssertNotEqual(ChatHistoryEntryId.unread, .bottom)
        XCTAssertTrue(Set([ChatHistoryEntryId.mediaId(1, message(1))]).contains(.mediaId(1, message(2))))
    }

    func testATopicIsNamedByItsFirstMessage() {
        XCTAssertNil(makeThreadReplySubject(peerId: EnginePeer.Id(1), threadId: 5, isMonoforum: true))
        XCTAssertNil(makeThreadReplySubject(peerId: EnginePeer.Id(1), threadId: nil, isMonoforum: false))
        XCTAssertNil(makeThreadReplySubject(peerId: EnginePeer.Id(1), threadId: EngineRawMessage.newTopicThreadId, isMonoforum: false))
        XCTAssertEqual(makeThreadReplySubject(peerId: EnginePeer.Id(1), threadId: 5, isMonoforum: false)?.messageId, EngineMessage.Id(peerId: EnginePeer.Id(1), namespace: Namespaces.Message.Cloud, id: 5))
    }
}
