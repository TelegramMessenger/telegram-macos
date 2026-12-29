import XCTest
import TelegramCore
import MessageTypes

final class ConcatMessageAttributesTests: XCTestCase {
    func testMergesOutOfOrderAndBridgedSameTypeEntities() {
        let input = [
            MessageTextEntity(range: 10..<20, type: .Bold),
            MessageTextEntity(range: 0..<5, type: .Bold),
            MessageTextEntity(range: 5..<10, type: .Bold),
        ]
        XCTAssertEqual(concatMessageAttributes(input), [MessageTextEntity(range: 0..<20, type: .Bold)])
    }

    func testMergesInterleavedSameWeightPayloadEntities() {
        let peerA = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let peerB = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        let input = [
            MessageTextEntity(range: 0..<5, type: .TextUrl(url: "https://a.example")),
            MessageTextEntity(range: 5..<10, type: .TextUrl(url: "https://b.example")),
            MessageTextEntity(range: 5..<10, type: .TextUrl(url: "https://a.example")),
            MessageTextEntity(range: 0..<4, type: .Pre(language: "swift")),
            MessageTextEntity(range: 4..<8, type: .Pre(language: "python")),
            MessageTextEntity(range: 4..<8, type: .Pre(language: "swift")),
            MessageTextEntity(range: 0..<3, type: .TextMention(peerId: peerA)),
            MessageTextEntity(range: 3..<6, type: .TextMention(peerId: peerB)),
            MessageTextEntity(range: 3..<6, type: .TextMention(peerId: peerA)),
            MessageTextEntity(range: 0..<2, type: .FormattedDate(format: .relative, date: 100)),
            MessageTextEntity(range: 2..<4, type: .FormattedDate(format: .relative, date: 200)),
            MessageTextEntity(range: 2..<4, type: .FormattedDate(format: .relative, date: 100)),
        ]
        let merged = concatMessageAttributes(input)
        XCTAssertTrue(merged.contains(MessageTextEntity(range: 0..<10, type: .TextUrl(url: "https://a.example"))))
        XCTAssertTrue(merged.contains(MessageTextEntity(range: 5..<10, type: .TextUrl(url: "https://b.example"))))
        XCTAssertTrue(merged.contains(MessageTextEntity(range: 0..<8, type: .Pre(language: "swift"))))
        XCTAssertTrue(merged.contains(MessageTextEntity(range: 4..<8, type: .Pre(language: "python"))))
        XCTAssertTrue(merged.contains(MessageTextEntity(range: 0..<6, type: .TextMention(peerId: peerA))))
        XCTAssertTrue(merged.contains(MessageTextEntity(range: 3..<6, type: .TextMention(peerId: peerB))))
        XCTAssertTrue(merged.contains(MessageTextEntity(range: 0..<4, type: .FormattedDate(format: .relative, date: 100))))
        XCTAssertTrue(merged.contains(MessageTextEntity(range: 2..<4, type: .FormattedDate(format: .relative, date: 200))))
        XCTAssertEqual(merged.count, 8)
        XCTAssertEqual(concatMessageAttributes(input + input + input), merged)
    }

    func testPreservesNonMergeableTypesAndDisjointRanges() {
        let input = [
            MessageTextEntity(range: 0..<5, type: .BlockQuote(isCollapsed: false)),
            MessageTextEntity(range: 5..<10, type: .BlockQuote(isCollapsed: false)),
            MessageTextEntity(range: 0..<2, type: .CustomEmoji(stickerPack: nil, fileId: 7)),
            MessageTextEntity(range: 2..<4, type: .CustomEmoji(stickerPack: nil, fileId: 7)),
            MessageTextEntity(range: 0..<3, type: .Italic),
            MessageTextEntity(range: 5..<8, type: .Italic),
        ]
        let merged = concatMessageAttributes(input)
        XCTAssertEqual(merged.count, 6)
        XCTAssertEqual(concatMessageAttributes([]), [])
        XCTAssertEqual(concatMessageAttributes([input[4]]), [input[4]])
    }
}
