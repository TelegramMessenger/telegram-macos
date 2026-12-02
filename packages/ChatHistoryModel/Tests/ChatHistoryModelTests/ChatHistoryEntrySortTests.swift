import XCTest
import Postbox
import TelegramCore
@testable import ChatHistoryModel

final class ChatHistoryEntrySortTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(41))

    private func entry(_ value: Int32, timestamp: Int32, kind: Int) -> ChatHistoryEntry {
        let index = MessageIndex(id: MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: value), timestamp: timestamp)
        switch kind {
        case 0: return .topThreadInset(CGFloat(value), index, .list)
        case 1: return .commentsHeader(true, index, .list)
        default: return .repliesHeader(false, index, .bubble)
        }
    }

    private func signature(_ entries: [ChatHistoryEntry]) -> [String] {
        entries.map { "\($0.index)|\($0.stableId)" }
    }

    func testSortedHistoryEntriesMatchesTheStandardSortIncludingTies() {
        var generator = SystemRandomNumberGenerator()
        for round in 0 ..< 200 {
            let count = round % 40
            var entries: [ChatHistoryEntry] = []
            for _ in 0 ..< count {
                let value = Int32.random(in: 1 ... 12, using: &generator)
                entries.append(self.entry(value, timestamp: 1000 + value % 4, kind: Int.random(in: 0 ... 2, using: &generator)))
            }
            XCTAssertEqual(self.signature(sortedHistoryEntries(entries)), self.signature(entries.sorted()))
            let ordered = entries.sorted()
            XCTAssertEqual(self.signature(sortedHistoryEntries(ordered)), self.signature(ordered))
        }
    }
}
