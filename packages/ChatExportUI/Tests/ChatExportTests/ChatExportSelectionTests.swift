import XCTest
import TelegramCore
@testable import ChatExport

private func timestamp(_ id: Int32) -> Int32 {
    1_700_000_000 + id * 60
}

private struct FakeHistory {
    private let messages: [ChatExportCandidate]

    init(count: Int32, protected: Set<Int32> = []) {
        messages = (1...count).map { id in
            let index = EngineMessage.Index(id: EngineMessage.Id(peerId: EnginePeer.Id(1), namespace: 0, id: id), timestamp: timestamp(id))
            return ChatExportCandidate(index: index, exportable: !protected.contains(id))
        }
    }

    func page(earlierThan edge: EngineMessage.Index?, until: Int32?) -> ChatExportEarlierPage {
        let position = edge.map { boundary in messages.firstIndex { $0.index >= boundary } ?? messages.count }
            ?? until.flatMap { end in messages.firstIndex { $0.index.timestamp >= end } }
        let range = position.map { max(0, $0 - 50)..<min(messages.count, $0 + 50) }
            ?? max(0, messages.count - 100)..<messages.count
        return ChatExportEarlierPage(candidates: Array(messages[range]), hasMoreEarlier: range.lowerBound > 0)
    }

    func export(_ selection: ChatExportSelection) -> [Int32] {
        var exported: [Int32] = []
        for message in messages {
            switch selection.step(message.index, exportable: message.exportable, exported: exported.count) {
            case .stop: return exported
            case .skip: continue
            case .export: exported.append(message.index.id.id)
            }
            if selection.isFilled(exported: exported.count) { break }
        }
        return exported
    }
}

final class ChatExportSelectionTests: XCTestCase {
    func testNewestExportableMessagesInChronologicalOrder() throws {
        typealias Case = (name: String, count: Int32, protected: Set<Int32>, limit: Int, from: Int32?, until: Int32?, ids: [Int32], maxLoads: Int?)
        let cases: [Case] = [
            ("newest page", 138, [], 100, nil, nil, Array(39...138), 1),
            ("multiple pages", 5000, [], 1000, nil, nil, Array(4001...5000), 29),
            ("short chat", 138, [], 500, nil, nil, Array(1...138), nil),
            ("skip protected", 138, [120, 130, 131], 100, nil, nil, Array(36...138).filter { ![120, 130, 131].contains($0) }, nil),
            ("date range", 138, [], 30, 20, 90, Array(60...89), nil),
            ("stop at start date", 5000, [], 1000, 4900, nil, Array(4900...5000), 2),
            ("empty range", 138, [], 100, nil, 1, [], nil)
        ]
        for item in cases {
            let history = FakeHistory(count: item.count, protected: item.protected)
            let until = item.until.map(timestamp)
            var loads = 0
            let selection = try XCTUnwrap(ChatExportSelection.newest(item.limit, from: item.from.map(timestamp), until: until) { edge in
                loads += 1
                return history.page(earlierThan: edge, until: until)
            }, item.name)
            XCTAssertEqual(selection.limit, item.ids.count, item.name)
            XCTAssertEqual(selection.lowerBound?.id.id, item.ids.first, item.name)
            XCTAssertEqual(history.export(selection), item.ids, item.name)
            XCTAssertTrue(selection.isFilled(exported: item.ids.count), item.name)
            XCTAssertGreaterThan(loads, 0, item.name)
            if let maximum = item.maxLoads { XCTAssertLessThanOrEqual(loads, maximum, item.name) }
        }
    }

    func testAHistoryThatDoesNotLoadFailsTheWalk() {
        XCTAssertNil(ChatExportSelection.newest(100, from: nil, until: nil, loadEarlier: { _ in nil }))
    }

    func testWithoutALimitTheDateRangeWorksAsBefore() {
        let history = FakeHistory(count: 138, protected: [50])
        XCTAssertEqual(history.export(ChatExportSelection(from: nil, until: nil)), Array(1 ... 138).filter { $0 != 50 })
        XCTAssertEqual(history.export(ChatExportSelection(from: timestamp(40), until: timestamp(60))), Array(40 ... 59).filter { $0 != 50 })
        XCTAssertTrue(ChatExportSelection(from: nil, until: nil).coversWholeChat)
        XCTAssertFalse(ChatExportSelection(from: timestamp(40), until: nil).coversWholeChat)
    }
}
