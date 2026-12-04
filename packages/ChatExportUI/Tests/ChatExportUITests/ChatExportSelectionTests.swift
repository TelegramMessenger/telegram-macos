import XCTest
import Postbox
@testable import ChatExportUI

private struct FakeMessage {
    let index: MessageIndex
    let exportable: Bool
}

private final class FakeHistory {
    let messages: [FakeMessage]
    let until: Int32?
    let pageSize: Int
    private(set) var loads: [MessageIndex?] = []

    init(_ messages: [FakeMessage], until: Int32? = nil, pageSize: Int = 100) {
        self.messages = messages.sorted { $0.index < $1.index }
        self.until = until
        self.pageSize = pageSize
    }

    func loadEarlier(_ edge: MessageIndex?) -> ChatExportEarlierPage? {
        loads.append(edge)
        let range: Range<Int>
        if let edge {
            let position = messages.firstIndex { $0.index >= edge } ?? messages.count
            range = max(0, position - pageSize / 2) ..< min(messages.count, position + pageSize / 2)
        } else if let until, let position = messages.firstIndex(where: { $0.index.timestamp >= until }) {
            range = max(0, position - pageSize / 2) ..< min(messages.count, position + pageSize / 2)
        } else {
            range = max(0, messages.count - pageSize) ..< messages.count
        }
        let page = messages[range].map { ChatExportCandidate(index: $0.index, exportable: $0.exportable) }
        return ChatExportEarlierPage(candidates: page, hasMoreEarlier: range.lowerBound > 0)
    }

    func export(_ selection: ChatExportSelection) -> [Int32] {
        var exported: [Int32] = []
        for message in messages {
            let step = selection.step(message.index, exportable: message.exportable, exported: exported.count)
            if step == .stop {
                break
            }
            if step == .skip {
                continue
            }
            exported.append(message.index.id.id)
            if selection.isFilled(exported: exported.count) {
                break
            }
        }
        return exported
    }
}

private let peerId = PeerId(1)
private let start: Int32 = 1_700_000_000

private func timestamp(_ id: Int32) -> Int32 {
    return start + id * 60
}

private func chat(_ ids: ClosedRange<Int32>, protected: Set<Int32> = []) -> [FakeMessage] {
    return ids.map { id in
        FakeMessage(index: MessageIndex(id: MessageId(peerId: peerId, namespace: 0, id: id), timestamp: timestamp(id)), exportable: !protected.contains(id))
    }
}

final class ChatExportSelectionTests: XCTestCase {
    func testLastMessagesExportsOnlyTheNewestInTheUsualOrder() throws {
        let history = FakeHistory(chat(1 ... 138))
        let selection = try XCTUnwrap(ChatExportSelection.newest(100, from: nil, until: nil, loadEarlier: history.loadEarlier))
        XCTAssertEqual(selection.limit, 100, "the progress total is the number asked for, not the whole chat")
        XCTAssertEqual(selection.lowerBound?.id.id, 39)
        XCTAssertEqual(history.export(selection), Array(39 ... 138), "the newest 100 of 138, oldest first")
        XCTAssertEqual(history.loads.count, 1, "the lower bound comes from the newest page; the rest of the chat is never read")
    }

    func testTheLowerBoundIsFoundAcrossPages() throws {
        let history = FakeHistory(chat(1 ... 5000))
        let selection = try XCTUnwrap(ChatExportSelection.newest(1000, from: nil, until: nil, loadEarlier: history.loadEarlier))
        XCTAssertEqual(selection.limit, 1000)
        XCTAssertEqual(history.export(selection), Array(4001 ... 5000))
        XCTAssertLessThan(history.loads.count, 30, "walking back stops at the 1000th newest message")
    }

    func testAChatShorterThanTheLimitIsExportedWhole() throws {
        let history = FakeHistory(chat(1 ... 138))
        let selection = try XCTUnwrap(ChatExportSelection.newest(500, from: nil, until: nil, loadEarlier: history.loadEarlier))
        XCTAssertEqual(selection.limit, 138)
        XCTAssertEqual(history.export(selection), Array(1 ... 138))
    }

    func testMessagesTheExportSkipsDoNotCount() throws {
        let history = FakeHistory(chat(1 ... 138, protected: [120, 130, 131]))
        let selection = try XCTUnwrap(ChatExportSelection.newest(100, from: nil, until: nil, loadEarlier: history.loadEarlier))
        let exported = history.export(selection)
        XCTAssertEqual(exported.count, 100)
        XCTAssertEqual(exported.first, 36)
        XCTAssertEqual(exported.last, 138)
        XCTAssertFalse(exported.contains(130))
        XCTAssertEqual(exported, exported.sorted())
    }

    func testWithDatesItIsTheNewestInsideTheRange() throws {
        let from = timestamp(20)
        let until = timestamp(90)
        let history = FakeHistory(chat(1 ... 138), until: until)
        let selection = try XCTUnwrap(ChatExportSelection.newest(30, from: from, until: until, loadEarlier: history.loadEarlier))
        XCTAssertEqual(selection.limit, 30)
        XCTAssertEqual(history.export(selection), Array(60 ... 89))
    }

    func testARangeWithFewerMessagesStopsAtItsFirstDay() throws {
        let history = FakeHistory(chat(1 ... 5000))
        let selection = try XCTUnwrap(ChatExportSelection.newest(1000, from: timestamp(4900), until: nil, loadEarlier: history.loadEarlier))
        XCTAssertEqual(selection.limit, 101)
        XCTAssertEqual(history.export(selection), Array(4900 ... 5000))
        XCTAssertLessThanOrEqual(history.loads.count, 2, "the walk ends where the range begins")
    }

    func testAnEmptyRangeExportsNothing() throws {
        let history = FakeHistory(chat(1 ... 138), until: timestamp(1))
        let selection = try XCTUnwrap(ChatExportSelection.newest(100, from: nil, until: timestamp(1), loadEarlier: history.loadEarlier))
        XCTAssertEqual(selection.limit, 0)
        XCTAssertTrue(selection.isFilled(exported: 0))
        XCTAssertEqual(history.export(selection), [])
    }

    func testAHistoryThatDoesNotLoadFailsTheWalk() {
        XCTAssertNil(ChatExportSelection.newest(100, from: nil, until: nil, loadEarlier: { _ in nil }))
    }

    func testWithoutALimitTheDateRangeWorksAsBefore() {
        let history = FakeHistory(chat(1 ... 138, protected: [50]))
        XCTAssertEqual(history.export(ChatExportSelection(from: nil, until: nil)), Array(1 ... 138).filter { $0 != 50 })
        XCTAssertEqual(history.export(ChatExportSelection(from: timestamp(40), until: timestamp(60))), Array(40 ... 59).filter { $0 != 50 })
        XCTAssertTrue(ChatExportSelection(from: nil, until: nil).coversWholeChat)
        XCTAssertFalse(ChatExportSelection(from: timestamp(40), until: nil).coversWholeChat)
    }
}
