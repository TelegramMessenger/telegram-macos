import ChatMessageRules
import LoomCore
import MessageTypes
import TelegramCore
import XCTest

final class ChatMessageFactsTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))

    private func message(_ text: String = "", media: [EngineRawMedia] = [], attributes: [EngineMessage.Attribute] = [], timestamp: Int32 = 100) -> EngineRawMessage {
        EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1),
                globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp,
                flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil,
                text: text, attributes: attributes, media: media, peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(),
                associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func file(_ attributes: [TelegramMediaFileAttribute], mimeType: String = "application/octet-stream") -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil,
                          resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [],
                          immediateThumbnailData: nil, mimeType: mimeType, size: 2048, attributes: attributes, alternativeRepresentations: [])
    }

    private func facts(_ message: EngineRawMessage, status: ChatMessageAccessibility.Status = .none) -> Value {
        let kind = ChatMessageAccessibility.kind(for: message)
        return ChatMessageAccessibility(kind: kind, isIncoming: true, authorName: "Bob", announceAuthor: false,
                                        caption: ChatMessageAccessibility.caption(for: message, kind: kind), timestamp: nil, status: status).facts
    }

    private func field(_ facts: Value, _ key: String) -> Value {
        guard case let .record(record) = facts else { return .null }
        return record[key] ?? .null
    }

    func testADateIsReadInTheTimeOfTheReader() {
        let format = MessageTextEntityType.DateTimeFormat.full(timeFormat: .short, dateFormat: nil, dayOfWeek: false)
        let marks = TextEntitiesMessageAttribute(entities: [.init(range: 8 ..< 12, type: .FormattedDate(format: format, date: 1_700_000_000))])
        let text = Value.string("Call at \(formatDateTimeEntity(format: format, date: 1_700_000_000))")
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        XCTAssertEqual(field(facts(message("Call at noon", attributes: [marks])), "kind"), ["type": "text", "text": text])
        XCTAssertEqual(field(facts(message("Call at noon", media: [photo], attributes: [marks])), "caption"), text)
    }

    func testTextUnderASpoilerIsNotRead() {
        let marks = TextEntitiesMessageAttribute(entities: [.init(range: 8 ..< 13, type: .Spoiler), .init(range: 10 ..< 11, type: .Spoiler)])
        let spoilered = message("Winner: Alice!", media: [file([.FileName(fileName: "a")])], attributes: [marks])
        XCTAssertEqual(field(facts(spoilered), "caption"), "Winner: \u{FFFC}!")
        XCTAssertEqual(field(field(facts(message("Winner: Alice!", attributes: [marks])), "kind"), "text"), "Winner: \u{FFFC}!")
        guard case let .text(text) = ChatMessageAccessibility.kind(for: message("Winner: Alice!", attributes: [marks]), revealed: true) else { return XCTFail() }
        XCTAssertEqual(text, "Winner: Alice!")
    }

    func testAMessageIsNamedAfterItsMedia() {
        let size = PixelDimensions(width: 640, height: 480)
        let cases: [([EngineRawMedia], String, String, Value)] = [
            ([], "text", "text", "Caption"),
            ([file([.Audio(isVoice: true, duration: 65, title: nil, performer: nil, waveform: nil)])], "voice", "duration", 65),
            ([file([.Audio(isVoice: false, duration: 9, title: "Song", performer: "Band", waveform: nil)])], "music", "performer", "Band"),
            ([file([.Video(duration: 12.6, size: size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], mimeType: "video/mp4")], "video", "duration", 12),
            ([file([.Video(duration: 5, size: size, flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], mimeType: "video/mp4")], "roundVideo", "duration", 5),
            ([file([.FileName(fileName: "report.pdf")])], "file", "name", "report.pdf"),
            ([TelegramMediaContact(firstName: "Ann", lastName: "", phoneNumber: "123", peerId: nil, vCardData: nil)], "contact", "name", "Ann"),
            ([TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: MapVenue(title: "Pier 7", address: nil, provider: nil, id: nil, type: nil))], "location", "title", "Pier 7"),
        ]
        for (media, type, key, value) in cases {
            let kind = field(facts(message("Caption", media: media)), "kind")
            XCTAssertEqual(field(kind, "type"), .string(type))
            XCTAssertEqual(field(kind, key), value, type)
        }
    }

    func testOnlyMediaWithoutItsOwnTextHasACaption() {
        XCTAssertEqual(field(facts(message("Look", media: [file([.FileName(fileName: "a")])])), "caption"), "Look")
        XCTAssertEqual(field(facts(message("Look")), "caption"), .null)
        XCTAssertEqual(field(facts(message("", media: [file([.FileName(fileName: "a")])])), "caption"), .null)
    }

    func testReadAndPlayedAreToldOnlyForSentMessages() {
        let sent = facts(message("Hi"), status: .sent(read: true, played: false))
        XCTAssertEqual(field(sent, "status"), "sent")
        XCTAssertEqual(field(sent, "read"), true)
        XCTAssertEqual(field(sent, "played"), false)
        for (status, name) in [(ChatMessageAccessibility.Status.sending, Value.string("sending")), (.failed, "failed"), (.none, .null)] {
            let record = facts(message("Hi"), status: status)
            XCTAssertEqual(field(record, "status"), name)
            XCTAssertEqual(field(record, "read"), .null)
        }
    }

    func testADateOfAScheduledMessageDependsOnWhereItIsShown() {
        let whenOnline = message("Hi", timestamp: scheduleWhenOnlineTimestamp)
        func dates(_ message: EngineRawMessage, _ place: ChatMessageFullDate.UntilOnline) -> [Value] {
            let facts = ChatMessageFullDate(EngineMessage(message), timeDifference: 0, untilOnline: place, signature: nil, editDate: nil).facts
            return [field(facts, "untilOnline"), field(facts, "untilOnlineTime")]
        }
        XCTAssertEqual(dates(whenOnline, .replacesText), [true, false])
        XCTAssertEqual(dates(whenOnline, .replacesTime), [false, true])
        XCTAssertEqual(dates(whenOnline, .none), [false, false])
        XCTAssertEqual(dates(message("Hi"), .replacesText), [false, false])
    }

    func testAHiddenEditIsNotShownAsEdited() {
        for (isHidden, isEdited) in [(false, true), (true, false)] {
            let edited = message("Hi", attributes: [EditedMessageAttribute(date: 200, isHidden: isHidden)])
            XCTAssertEqual(field(ChatMessageFullDate(EngineMessage(edited), timeDifference: 0, signature: nil, editDate: nil).facts, "edited"), .bool(isEdited))
        }
        XCTAssertEqual(field(ChatMessageFullDate(EngineMessage(message("Hi")), timeDifference: 0, signature: nil, editDate: nil).facts, "edited"), false)
    }
}
