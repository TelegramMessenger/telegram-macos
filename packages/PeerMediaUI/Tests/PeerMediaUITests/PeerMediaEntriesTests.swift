import XCTest
import Postbox
import TelegramCore
import InAppSettings
import ChatHistoryModel
import MessageUtils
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

    private enum EntrySummary: Equatable {
        case message(Int32, PeerMediaRowPosition)
        case date(Int32, Int32)
        case emptySearch(Bool)
    }

    private func summarize(_ entries: [PeerMediaSharedEntry]) -> [EntrySummary] {
        entries.map { entry in
            switch entry {
            case let .messageEntry(message, _, position):
                return .message(message.id.id, position)
            case let .date(index):
                return .date(index.id.id, index.timestamp)
            case let .emptySearchEntry(loading):
                return .emptySearch(loading)
            case let .sectionId(index):
                return .date(-index.id.id, index.timestamp)
            }
        }
    }

    func testRowPositionBest() {
        XCTAssertEqual(PeerMediaRowPosition.best([10], for: 10), .single)
        XCTAssertEqual(PeerMediaRowPosition.best([10, 20], for: 10), .first)
        XCTAssertEqual(PeerMediaRowPosition.best([10, 20], for: 20), .last)
        XCTAssertEqual(PeerMediaRowPosition.best([10, 20, 30], for: 10), .first)
        XCTAssertEqual(PeerMediaRowPosition.best([10, 20, 30], for: 20), .inner)
        XCTAssertEqual(PeerMediaRowPosition.best([10, 20, 30], for: 30), .last)

        XCTAssertEqual(PeerMediaRowPosition.position(at: 0, count: 1, isTopGroup: false), .single)
        XCTAssertEqual(PeerMediaRowPosition.position(at: 0, count: 1, isTopGroup: true), .last)
        XCTAssertEqual(PeerMediaRowPosition.position(at: 0, count: 3, isTopGroup: true), .inner)
        XCTAssertEqual(PeerMediaRowPosition.position(at: 0, count: 3, isTopGroup: false), .first)
        XCTAssertEqual(PeerMediaRowPosition.position(at: 1, count: 3, isTopGroup: false), .inner)
        XCTAssertEqual(PeerMediaRowPosition.position(at: 2, count: 3, isTopGroup: false), .last)
    }

    func testEmptyUpdateStates() {
        let historyUpdate = PeerMediaUpdate(messages: [], updateType: .history)
        XCTAssertTrue(convertEntries(from: historyUpdate, tags: .file, timeDifference: 0).isEmpty)

        let searchUpdate = PeerMediaUpdate(messages: [], updateType: .search)
        XCTAssertEqual(summarize(convertEntries(from: searchUpdate, tags: .file, timeDifference: 0)), [.emptySearch(false)])

        let loadingUpdate = PeerMediaUpdate(messages: [], updateType: .loading)
        XCTAssertEqual(summarize(convertEntries(from: loadingUpdate, tags: .file, timeDifference: 0)), [.emptySearch(true)])
    }

    func testSingleMonthEntryPositions() {
        let t1 = makeTimestamp(year: 2025, month: 3, day: 5)
        let t2 = makeTimestamp(year: 2025, month: 3, day: 10)
        let t3 = makeTimestamp(year: 2025, month: 3, day: 15)

        let single = convertEntries(from: PeerMediaUpdate(messages: [makeFileMessage(id: 1, timestamp: t1)], updateType: .history), tags: .file, timeDifference: 0)
        XCTAssertEqual(summarize(single), [.message(1, .last)])

        let pair = convertEntries(from: PeerMediaUpdate(messages: [
            makeFileMessage(id: 1, timestamp: t1),
            makeFileMessage(id: 2, timestamp: t2),
        ], updateType: .history), tags: .file, timeDifference: 0)
        XCTAssertEqual(summarize(pair), [
            .message(1, .last),
            .message(2, .inner),
        ])

        let triple = convertEntries(from: PeerMediaUpdate(messages: [
            makeFileMessage(id: 1, timestamp: t1),
            makeFileMessage(id: 2, timestamp: t2),
            makeFileMessage(id: 3, timestamp: t3),
        ], updateType: .history), tags: .file, timeDifference: 0)
        XCTAssertEqual(summarize(triple), [
            .message(1, .last),
            .message(2, .inner),
            .message(3, .inner),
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
        let entries = convertEntries(from: PeerMediaUpdate(messages: messages, updateType: .history), tags: .file, timeDifference: 0)

        let janDate = Int32(mediaDateId(for: jan1))
        let febDate = Int32(mediaDateId(for: feb3))
        XCTAssertEqual(summarize(entries), [
            .message(1, .single),
            .date(1, janDate),
            .message(2, .last),
            .message(3, .inner),
            .message(4, .first),
            .date(4, febDate),
            .message(5, .last),
            .message(6, .inner),
        ])

        for i in 1..<entries.count {
            XCTAssertTrue(entries[i - 1] < entries[i])
        }
    }

    func testPositiveAndOverflowTimeDifferenceHandling() {
        let janLate = makeTimestamp(year: 2025, month: 1, day: 28)
        let febEarly = makeTimestamp(year: 2025, month: 2, day: 2)
        let messages = [
            makeFileMessage(id: 1, timestamp: janLate),
            makeFileMessage(id: 2, timestamp: febEarly),
        ]

        let shiftedEntries = convertEntries(
            from: PeerMediaUpdate(messages: messages, updateType: .history),
            tags: .file,
            timeDifference: 10 * 24 * 60 * 60
        )
        XCTAssertEqual(summarize(shiftedEntries), [
            .message(1, .last),
            .message(2, .inner),
        ])

        let trailingEntries = convertEntries(
            from: PeerMediaUpdate(messages: [makeFileMessage(id: 1, timestamp: febEarly)], updateType: .history),
            tags: .file,
            timeDifference: 10 * 24 * 60 * 60
        )
        XCTAssertEqual(summarize(trailingEntries), [
            .message(1, .last),
        ])

        let negativeShiftEntries = convertEntries(
            from: PeerMediaUpdate(messages: [
                makeFileMessage(id: 1, timestamp: janLate),
                makeFileMessage(id: 2, timestamp: febEarly),
            ], updateType: .history),
            tags: .file,
            timeDifference: -10 * 24 * 60 * 60
        )
        XCTAssertEqual(summarize(negativeShiftEntries), [
            .message(1, .last),
            .message(2, .inner),
        ])

        let reversedInput = convertEntries(
            from: PeerMediaUpdate(messages: [
                makeFileMessage(id: 2, timestamp: febEarly),
                makeFileMessage(id: 1, timestamp: janLate),
            ], updateType: .history),
            tags: .file,
            timeDifference: 0
        )
        XCTAssertEqual(summarize(reversedInput), [
            .message(1, .single),
            .date(1, Int32(mediaDateId(for: janLate))),
            .message(2, .last),
        ])
    }

    func testSharedEntryProperties() {
        let ts = makeTimestamp(year: 2025, month: 4, day: 10)
        let msg = makeFileMessage(id: 9, timestamp: ts)
        let msgEntry = PeerMediaSharedEntry.messageEntry(msg, .defaultSettings, .single)
        XCTAssertEqual(msgEntry.stableId, AnyHashable(PeerMediaSharedEntryStableId.messageId(msg.id)))
        XCTAssertEqual(msgEntry.index, MessageIndex(msg).peerLocalPredecessor())
        XCTAssertEqual(msgEntry.message?.id, msg.id)

        let idx = MessageIndex(id: msg.id, timestamp: ts)
        let dateEntry = PeerMediaSharedEntry.date(idx)
        XCTAssertEqual(dateEntry.stableId, AnyHashable(PeerMediaSharedEntryStableId.date(idx)))
        XCTAssertEqual(dateEntry.index, idx)
        XCTAssertNil(dateEntry.message)

        let sectionEntry = PeerMediaSharedEntry.sectionId(idx)
        XCTAssertEqual(sectionEntry.stableId, AnyHashable(PeerMediaSharedEntryStableId.sectionId(idx)))
        XCTAssertEqual(sectionEntry.index, idx)
        XCTAssertNil(sectionEntry.message)

        let emptyEntry = PeerMediaSharedEntry.emptySearchEntry(false)
        XCTAssertEqual(emptyEntry.stableId, AnyHashable(PeerMediaSharedEntryStableId.emptySearch))
        XCTAssertEqual(emptyEntry.index, MessageIndex.absoluteLowerBound())
        XCTAssertNil(emptyEntry.message)
    }
}
