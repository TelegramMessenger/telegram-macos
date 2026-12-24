import Foundation
import XCTest
@testable import ChatCompactRules

final class ChatCompactStreamRevealTests: XCTestCase {
    func testUntrackedKeyReturnsNilAndTrackedKeyExtendsPrefixWithCappedDuration() throws {
        let missing = "stream-missing-\(UUID().uuidString)"
        XCTAssertNil(ChatCompactStreamReveal.update(missing, text: "hello", at: 10))

        let key = "stream-grow-\(UUID().uuidString)"
        ChatCompactStreamReveal.begin(key, at: 0)
        let first = try XCTUnwrap(ChatCompactStreamReveal.update(key, text: "HelloWorld", at: 100))
        XCTAssertEqual(first.from, 0)
        XCTAssertEqual(first.to, 10)
        XCTAssertEqual(first.duration, 10.0 / ChatCompactStreamReveal.speed, accuracy: 1e-9)

        XCTAssertEqual(ChatCompactStreamReveal.update(key, text: "HelloWorld", at: 100.03125), first)

        let grown = try XCTUnwrap(ChatCompactStreamReveal.update(key, text: "HelloWorld " + String(repeating: "a", count: 40), at: 100.0625))
        XCTAssertEqual(grown.from, 5)
        XCTAssertEqual(grown.to, 51)
        XCTAssertEqual(grown.duration, ChatCompactStreamReveal.maxLag, accuracy: 1e-9)
    }

    func testDivergentPrefixAndSurrogatePairsComputeUTF16Ranges() throws {
        let key = "stream-utf16-\(UUID().uuidString)"
        ChatCompactStreamReveal.begin(key, at: 0)
        let emoji = "Hi😀!"
        let first = try XCTUnwrap(ChatCompactStreamReveal.update(key, text: emoji, at: 50))
        XCTAssertEqual(first.to, 5)

        let replaced = try XCTUnwrap(ChatCompactStreamReveal.update(key, text: "Bye", at: 50.5))
        XCTAssertEqual(replaced.from, 0)
        XCTAssertEqual(replaced.to, 3)

        XCTAssertNil(ChatCompactStreamReveal.update(key, text: "", at: 51))
    }

    func testBlocksSliceWindowAcrossRangesAndExpireAtDurationEnd() throws {
        let key = "stream-blocks-\(UUID().uuidString)"
        ChatCompactStreamReveal.begin(key, at: 0)
        let window = try XCTUnwrap(ChatCompactStreamReveal.update(key, text: "0123456789abcdefghij", at: 200))
        let ranges = [NSRange(location: 0, length: 6), NSRange(location: 6, length: 8), NSRange(location: 14, length: 6)]

        let mid = ChatCompactStreamReveal.blocks(window, ranges: ranges, at: 200.125)
        XCTAssertNil(mid[0])
        XCTAssertEqual(mid[1]?.from, 4)
        XCTAssertEqual(mid[1]?.to, 8)
        XCTAssertEqual(mid[2]?.from, 0)
        XCTAssertEqual(mid[2]?.to, 6)
        XCTAssertEqual(mid[1]?.duration ?? 0, 0.125, accuracy: 1e-9)
        XCTAssertEqual(mid[1]?.restart, mid[2]?.restart)

        let done = ChatCompactStreamReveal.blocks(window, ranges: ranges, at: 200.25)
        XCTAssertEqual(done, [nil, nil, nil])
    }

    func testFinishedTracksAreEvictedBeyondCapacity() {
        let prefix = "stream-evict-\(UUID().uuidString)-"
        let first = prefix + "0"
        ChatCompactStreamReveal.begin(first, at: 0)
        _ = ChatCompactStreamReveal.update(first, text: "a", at: 0)
        for index in 1 ... 40 {
            let key = prefix + "\(index)"
            ChatCompactStreamReveal.begin(key, at: 1)
            _ = ChatCompactStreamReveal.update(key, text: "x", at: 0)
        }
        XCTAssertNil(ChatCompactStreamReveal.update(first, text: "ab", at: 1))
    }
}
