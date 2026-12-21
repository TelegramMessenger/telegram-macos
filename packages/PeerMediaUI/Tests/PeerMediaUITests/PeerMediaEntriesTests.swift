import AppKit
import XCTest
import Postbox
import TelegramCore
import InAppSettings
import ChatHistoryModel
import ChatModeTypes
@testable import PeerMediaUI

final class PeerMediaEntriesTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(77))

    private func makeTimestamp(year: Int, month: Int, day: Int, hour: Int = 12) -> Int32 {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        let date = calendar.date(from: components) ?? Date(timeIntervalSince1970: 1_700_000_000)
        return Int32(date.timeIntervalSince1970)
    }

    private func makeFileMessage(id: Int32, timestamp: Int32) -> Message {
        let file = TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: Int64(id)),
            partialReference: nil,
            resource: LocalFileMediaResource(fileId: Int64(id)),
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: "application/pdf",
            size: 1024,
            attributes: [.FileName(fileName: "doc-\(id).pdf")],
            alternativeRepresentations: []
        )
        return Message(
            stableId: UInt32(id),
            stableVersion: 0,
            id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: timestamp,
            flags: [],
            tags: [.file],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: nil,
            text: "",
            attributes: [],
            media: [file],
            peers: SimpleDictionary(),
            associatedMessages: SimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }

    func testSharedListsSkipUnresolvedEmptyHistoryBeforeReplacingRows() {
        let message = makeFileMessage(id: 17, timestamp: 123)
        let entry = MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
        for tag: MessageTags in [.file, .webPage, .voiceOrInstantVideo, .music] {
            func view(_ entries: [MessageHistoryEntry], loading: Bool) -> MessageHistoryView {
                return MessageHistoryView(tag: .tag(tag), namespaces: .all, entries: entries, holeEarlier: loading, holeLater: false, isLoading: loading)
            }
            let updates = [view([entry], loading: false), view([], loading: true), view([entry], loading: true), view([], loading: true), view([], loading: false)]
            let published = updates.filter(PeerMediaListSource.shouldPublishHistory)
            XCTAssertEqual(published.map { $0.entries.map(\.message.id) }, [[message.id], [message.id], []])
        }
    }

    private enum EntrySummary: Equatable {
        case message(Int32, PeerMediaRowPosition)
        case date(Int32, Int32)
    }

    private func summarize(_ entries: [PeerMediaSharedEntry]) -> [EntrySummary] {
        entries.map { entry in
            switch entry {
            case let .messageEntry(message, position):
                return .message(message.id.id, position)
            case let .date(index):
                return .date(index.id.id, index.timestamp)
            }
        }
    }

    func testRowPositionBest() {
        XCTAssertEqual(PeerMediaRowPosition.position(at: 0, count: 1, isTopGroup: false), .single)
        XCTAssertEqual(PeerMediaRowPosition.position(at: 0, count: 1, isTopGroup: true), .last)
        XCTAssertEqual(PeerMediaRowPosition.position(at: 0, count: 3, isTopGroup: true), .inner)
        XCTAssertEqual(PeerMediaRowPosition.position(at: 0, count: 3, isTopGroup: false), .first)
        XCTAssertEqual(PeerMediaRowPosition.position(at: 1, count: 3, isTopGroup: false), .inner)
        XCTAssertEqual(PeerMediaRowPosition.position(at: 2, count: 3, isTopGroup: false), .last)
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

    func testEmptyUpdateStates() {
        for state: PeerMediaUpdateState in [.history, .search, .loading] {
            XCTAssertTrue(peerMediaListEntries(from: PeerMediaUpdate(messages: [], updateType: state), tags: .file, timeDifference: 0).isEmpty)
        }
    }

    func testSingleMonthEntryPositions() {
        let t1 = makeTimestamp(year: 2025, month: 3, day: 5)
        let t2 = makeTimestamp(year: 2025, month: 3, day: 10)
        let t3 = makeTimestamp(year: 2025, month: 3, day: 15)

        let single = peerMediaListEntries(from: PeerMediaUpdate(messages: [makeFileMessage(id: 1, timestamp: t1)], updateType: .history), tags: .file, timeDifference: 0)
        XCTAssertEqual(summarize(single), [.message(1, .last)])

        let pair = peerMediaListEntries(from: PeerMediaUpdate(messages: [
            makeFileMessage(id: 1, timestamp: t1),
            makeFileMessage(id: 2, timestamp: t2),
        ], updateType: .history), tags: .file, timeDifference: 0)
        XCTAssertEqual(summarize(pair), [
            .message(2, .inner),
            .message(1, .last),
        ])

        let triple = peerMediaListEntries(from: PeerMediaUpdate(messages: [
            makeFileMessage(id: 1, timestamp: t1),
            makeFileMessage(id: 2, timestamp: t2),
            makeFileMessage(id: 3, timestamp: t3),
        ], updateType: .history), tags: .file, timeDifference: 0)
        XCTAssertEqual(summarize(triple), [
            .message(3, .inner),
            .message(2, .inner),
            .message(1, .last),
        ])
    }

    func testMultiMonthGroupingDateHeadersAndPositions() {
        let jan1 = makeTimestamp(year: 2025, month: 1, day: 10)
        let feb1 = makeTimestamp(year: 2025, month: 2, day: 5)
        let feb2 = makeTimestamp(year: 2025, month: 2, day: 12)
        let feb3 = makeTimestamp(year: 2025, month: 2, day: 20)
        let mar1 = makeTimestamp(year: 2025, month: 3, day: 8)
        let mar2 = makeTimestamp(year: 2025, month: 3, day: 18)

        let messages = [
            makeFileMessage(id: 1, timestamp: jan1),
            makeFileMessage(id: 2, timestamp: feb1),
            makeFileMessage(id: 3, timestamp: feb2),
            makeFileMessage(id: 4, timestamp: feb3),
            makeFileMessage(id: 5, timestamp: mar1),
            makeFileMessage(id: 6, timestamp: mar2),
        ]
        let entries = peerMediaListEntries(from: PeerMediaUpdate(messages: messages, updateType: .history), tags: .file, timeDifference: 0)

        let janDate = Int32(mediaDateId(for: jan1))
        let febDate = Int32(mediaDateId(for: feb3))
        XCTAssertEqual(summarize(entries), [
            .message(6, .inner),
            .message(5, .last),
            .date(4, febDate),
            .message(4, .first),
            .message(3, .inner),
            .message(2, .last),
            .date(1, janDate),
            .message(1, .single),
        ])

        for i in 1..<entries.count {
            XCTAssertTrue(entries[i] < entries[i - 1])
        }
    }

    func testPositiveAndOverflowTimeDifferenceHandling() {
        let janLate = makeTimestamp(year: 2025, month: 1, day: 28)
        let febEarly = makeTimestamp(year: 2025, month: 2, day: 2)
        let messages = [
            makeFileMessage(id: 1, timestamp: janLate),
            makeFileMessage(id: 2, timestamp: febEarly),
        ]

        let shiftedEntries = peerMediaListEntries(
            from: PeerMediaUpdate(messages: messages, updateType: .history),
            tags: .file,
            timeDifference: 10 * 24 * 60 * 60
        )
        XCTAssertEqual(summarize(shiftedEntries), [
            .message(2, .inner),
            .message(1, .last),
        ])

        let trailingEntries = peerMediaListEntries(
            from: PeerMediaUpdate(messages: [makeFileMessage(id: 1, timestamp: febEarly)], updateType: .history),
            tags: .file,
            timeDifference: 10 * 24 * 60 * 60
        )
        XCTAssertEqual(summarize(trailingEntries), [
            .message(1, .last),
        ])

        let negativeShiftEntries = peerMediaListEntries(
            from: PeerMediaUpdate(messages: [
                makeFileMessage(id: 1, timestamp: janLate),
                makeFileMessage(id: 2, timestamp: febEarly),
            ], updateType: .history),
            tags: .file,
            timeDifference: -10 * 24 * 60 * 60
        )
        XCTAssertEqual(summarize(negativeShiftEntries), [
            .message(2, .inner),
            .message(1, .last),
        ])

        let reversedInput = peerMediaListEntries(
            from: PeerMediaUpdate(messages: [
                makeFileMessage(id: 2, timestamp: febEarly),
                makeFileMessage(id: 1, timestamp: janLate),
            ], updateType: .history),
            tags: .file,
            timeDifference: 0
        )
        XCTAssertEqual(summarize(reversedInput), [
            .message(2, .last),
            .date(1, Int32(mediaDateId(for: janLate))),
            .message(1, .single),
        ])
    }

    func testListDisplayOrderPreservesEqualIndicesAndMonthHeaders() {
        let january = makeTimestamp(year: 2025, month: 1, day: 10)
        let february = makeTimestamp(year: 2025, month: 2, day: 10)
        let first = makeFileMessage(id: 2, timestamp: february)
        let second = makeFileMessage(id: 2, timestamp: february)
        let update = PeerMediaUpdate(messages: [
            makeFileMessage(id: 1, timestamp: january), first, second
        ], updateType: .history)
        let rows = peerMediaListEntries(from: update, tags: .file, timeDifference: 0)
        XCTAssertEqual(summarize(rows), [
            .message(2, .last), .message(2, .inner),
            .date(1, Int32(mediaDateId(for: january))), .message(1, .single)
        ])
        XCTAssertTrue(rows.first?.message === first)
        XCTAssertTrue(rows.dropFirst().first?.message === second)
        XCTAssertTrue(peerMediaListEntries(from: PeerMediaUpdate(updateType: .history), tags: .file, timeDifference: 0).isEmpty)
        XCTAssertTrue(peerMediaListEntries(from: PeerMediaUpdate(updateType: .loading), tags: .file, timeDifference: 0).isEmpty)
    }

    func testLargeShuffledMonthKeepsTiesAndLastDayInTheTopGroup() {
        let early = makeTimestamp(year: 2025, month: 1, day: 5)
        let late = makeTimestamp(year: 2025, month: 1, day: 31, hour: 23)
        let messages = (1 ... 6000).map { i in
            let id = Int32(i * 17 % 6000 + 1)
            return makeFileMessage(id: id, timestamp: id <= 3000 ? early : late)
        }
        let update = PeerMediaUpdate(messages: messages, updateType: .history)
        let displayed = peerMediaListEntries(from: update, tags: .file, timeDifference: 0)
        XCTAssertEqual(summarize(displayed), (1 ... 6000).reversed().map { .message(Int32($0), $0 == 1 ? .last : .inner) })
    }

    func testMonthHeadersStayInRangeAtHistoryLimits() {
        for (timestamp, offset) in [(Int32.min, 1.0), (Int32.max, 0.0), (Int32.max, -3600.0)] {
            let message = makeFileMessage(id: 1, timestamp: timestamp)
            let update = PeerMediaUpdate(messages: [message], updateType: .history)
            XCTAssertEqual(summarize(peerMediaListEntries(from: update, tags: .file, timeDifference: offset)), [.message(1, .last)])
        }
    }

    func testSharedEntryProperties() {
        let ts = makeTimestamp(year: 2025, month: 4, day: 10)
        let msg = makeFileMessage(id: 9, timestamp: ts)
        let msgEntry = PeerMediaSharedEntry.messageEntry(msg, .single)
        XCTAssertEqual(msgEntry.stableId, AnyHashable(PeerMediaSharedEntryStableId.messageId(msg.id)))
        XCTAssertEqual(msgEntry.index, MessageIndex(msg).peerLocalPredecessor())
        XCTAssertEqual(msgEntry.message?.id, msg.id)

        let idx = MessageIndex(id: msg.id, timestamp: ts)
        let dateEntry = PeerMediaSharedEntry.date(idx)
        XCTAssertEqual(dateEntry.stableId, AnyHashable(PeerMediaSharedEntryStableId.date(idx)))
        XCTAssertEqual(dateEntry.index, idx)
        XCTAssertNil(dateEntry.message)
    }
}
