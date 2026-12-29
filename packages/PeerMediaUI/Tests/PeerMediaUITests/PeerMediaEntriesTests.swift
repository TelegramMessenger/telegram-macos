import XCTest
import TelegramCore
import InAppSettings
import ChatHistoryModel
import ChatModeTypes
@testable import PeerMediaUI

final class PeerMediaEntriesTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(77))

    private func makeTimestamp(year: Int, month: Int, day: Int, hour: Int = 12) -> Int32 {
        let components = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: .current, year: year, month: month, day: day, hour: hour)
        return Int32((components.date ?? Date(timeIntervalSince1970: 1_700_000_000)).timeIntervalSince1970)
    }

    private func makeFileMessage(id: Int32, timestamp: Int32, mimeType: String = "application/pdf", attributes: [TelegramMediaFileAttribute]? = nil, tags: EngineMessage.Tags = [.file], timer: [EngineMessage.Attribute] = []) -> EngineRawMessage {
        let file = TelegramMediaFile(
            fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: Int64(id)),
            partialReference: nil,
            resource: LocalFileMediaResource(fileId: Int64(id)),
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: mimeType,
            size: 1024,
            attributes: attributes ?? [.FileName(fileName: "doc-\(id).pdf")],
            alternativeRepresentations: []
        )
        return EngineRawMessage(
            stableId: UInt32(id),
            stableVersion: 0,
            id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: timestamp,
            flags: [],
            tags: tags,
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: nil,
            text: "",
            attributes: timer,
            media: [file],
            peers: EngineSimpleDictionary(),
            associatedMessages: EngineSimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }

    func testInstantVideoTargetRequiresVideoKeyDownloadedMessageAndRoundFile() {
        let round = makeFileMessage(id: 23, timestamp: 123, mimeType: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], tags: [.voiceOrInstantVideo])
        let target = PeerMediaListSource.instantVideoTarget("peerMediaVideo:clip", rows: ["clip": round]) { $0 == "clip" }
        XCTAssertTrue(target?.key == "clip" && target?.message.id == round.id && target?.file.isInstantVideo == true)
        XCTAssertTrue(PeerMediaListSource.instantVideoTarget("peerMediaVideo:clip", rows: ["clip": round]) { _ in false } == nil && PeerMediaListSource.instantVideoTarget("peerMediaVideo:plain", rows: ["plain": makeFileMessage(id: 24, timestamp: 123)]) { _ in true } == nil)
    }

    func testAVoiceMessageThatPlaysOnceCannotBeSaved() {
        let timers: [[EngineMessage.Attribute]] = [[], [AutoclearTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: nil)]]
        let messages = timers.map { makeFileMessage(id: 25, timestamp: 123, attributes: [.Audio(isVoice: true, duration: 6, title: nil, performer: nil, waveform: nil)], tags: [.voiceOrInstantVideo], timer: $0) }
        XCTAssertEqual(messages.map { PeerMediaListPresentation.copyProtected($0, cachedData: nil) }, [false, true])
    }

    func testSharedListsSkipUnresolvedEmptyHistoryBeforeReplacingRows() {
        let message = makeFileMessage(id: 17, timestamp: 123)
        let entry = EngineRawMessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
        for tag: EngineMessage.Tags in [.file, .webPage, .voiceOrInstantVideo, .music] {
            func view(_ entries: [EngineRawMessageHistoryEntry], loading: Bool) -> EngineRawMessageHistoryView {
                return EngineRawMessageHistoryView(tag: .tag(tag), namespaces: .all, entries: entries, holeEarlier: loading, holeLater: false, isLoading: loading)
            }
            let updates = [view([entry], loading: false), view([], loading: true), view([entry], loading: true), view([], loading: true), view([], loading: false)]
            let published = updates.filter(PeerMediaListSource.shouldPublishHistory)
            XCTAssertEqual(published.map { $0.entries.map(\.message.id) }, [[message.id], [message.id], []])
        }
    }

    func testSharedMediaArtworkUpdatesOnlyChangedRowsAndPrunesObsoleteKeys() {
        var artwork = PeerMediaListPresentation.ArtworkChanges<Int>()
        artwork.begin()
        for index in 0..<6000 {
            artwork.store("photo\(index)", index)
        }
        artwork.store("icon", -1)
        XCTAssertTrue(artwork.finish().isEmpty)
        XCTAssertEqual(artwork.updates.count, 6001)

        artwork.begin()
        for index in 1..<5999 {
            artwork.retain("photo\(index)")
        }
        artwork.store("photo0", 7000)
        artwork.store("icon", -2)
        XCTAssertEqual(artwork.finish(), ["photo5999"])
        XCTAssertEqual(artwork.updates, ["photo0": 7000, "icon": -2])

        artwork.begin()
        artwork.retain("photo0")
        artwork.retain("photo1")
        artwork.retain("photo1")
        let dropped = Set(artwork.finish())
        XCTAssertEqual(dropped, Set((2..<5999).map { "photo\($0)" }).union(["icon"]))
        XCTAssertTrue(artwork.updates.isEmpty)

        artwork.begin()
        artwork.store("nextRevision_photo1", 1)
        XCTAssertEqual(Set(artwork.finish()), ["photo0", "photo1"])
        XCTAssertEqual(artwork.updates, ["nextRevision_photo1": 1])
        artwork.begin()
        XCTAssertEqual(artwork.finish(), ["nextRevision_photo1"])
        XCTAssertTrue(artwork.updates.isEmpty)
    }

    func testMediaIndexUsesServerTimeAndClampsHistoryLimits() {
        let february = makeTimestamp(year: 2025, month: 2, day: 1, hour: 0)
        XCTAssertEqual(peerMediaDateId(february, timeDifference: 1), Int32(mediaDateId(for: february - 1)))
        XCTAssertEqual(peerMediaDateId(.min, timeDifference: 1), Int32(clamping: mediaDateId(for: .min)))
        XCTAssertEqual(peerMediaDateId(.max, timeDifference: -1), Int32(clamping: mediaDateId(for: .max)))
    }

    func testSharedEntryProperties() {
        let ts = makeTimestamp(year: 2025, month: 4, day: 10)
        let msg = makeFileMessage(id: 9, timestamp: ts)
        let msgEntry = PeerMediaSharedEntry.messageEntry(msg, .single)
        XCTAssertEqual(msgEntry.stableId, AnyHashable(PeerMediaSharedEntryStableId.messageId(msg.id)))
        XCTAssertEqual(msgEntry.message?.id, msg.id)

        let idx = EngineMessage.Index(id: msg.id, timestamp: ts)
        let dateEntry = PeerMediaSharedEntry.date(idx)
        XCTAssertEqual(dateEntry.stableId, AnyHashable(PeerMediaSharedEntryStableId.date(idx)))
        XCTAssertNil(dateEntry.message)
    }
}
