import XCTest
@testable import ContentDigest

final class AES256Tests: XCTestCase {
    func testSharedEntryMatchesThePortableCipherAndRejectsWrongSizes() {
        let key = (0 ..< 32).map { UInt8($0 * 7) }, counter = [UInt8](repeating: 0xff, count: 15) + [0xfd]
        for count in Array(0 ... 130) + [4_099] {
            let input = (0 ..< count + 5).map { UInt8(truncatingIfNeeded: $0 &* 31) }
            var portable = [UInt8](repeating: 0, count: count), shared = portable
            AES256(key: key).applyCounterMode(counter: counter, input: Array(input[0 ..< count]), output: &portable)
            XCTAssertTrue(AES256.applyCounterMode(key: key, counter: counter, input: input, count: count, output: &shared))
            XCTAssertEqual(shared, portable, "count \(count)")
        }
        var output = [UInt8](repeating: 0, count: 4)
        XCTAssertFalse(AES256.applyCounterMode(key: Array(key.dropLast()), counter: counter, input: [1], count: 1, output: &output))
        XCTAssertFalse(AES256.applyCounterMode(key: key, counter: [1], input: [1], count: 1, output: &output))
        XCTAssertFalse(AES256.applyCounterMode(key: key, counter: counter, input: [1], count: 2, output: &output))
        XCTAssertFalse(AES256.applyCounterMode(key: key, counter: counter, input: [1, 2, 3, 4, 5], count: 5, output: &output))
        XCTAssertFalse(AES256.applyCounterMode(key: key, counter: counter, input: [1], count: -1, output: &output))
    }
}
