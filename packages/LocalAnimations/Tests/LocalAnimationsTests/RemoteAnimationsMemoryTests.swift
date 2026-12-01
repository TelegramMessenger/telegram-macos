import XCTest
@testable import LocalAnimations

final class RemoteAnimationsMemoryTests: XCTestCase {
    private func data(_ count: Int) -> Data {
        return Data(repeating: 7, count: count)
    }

    func testKeepsEntriesWithinTheByteLimit() {
        var memory = RemoteAnimationsMemory(byteLimit: 100)
        memory.insert(self.data(40), for: "a")
        memory.insert(self.data(40), for: "b")
        memory.insert(self.data(40), for: "c")
        XCTAssertEqual(memory.byteCount, 80)
        XCTAssertFalse(memory.contains("a"))
        XCTAssertTrue(memory.contains("b"))
        XCTAssertTrue(memory.contains("c"))
    }

    func testTakingAnEntryKeepsItOverOlderOnes() {
        var memory = RemoteAnimationsMemory(byteLimit: 100)
        memory.insert(self.data(40), for: "a")
        memory.insert(self.data(40), for: "b")
        XCTAssertEqual(memory.take("a")?.count, 40)
        memory.insert(self.data(40), for: "c")
        XCTAssertTrue(memory.contains("a"))
        XCTAssertFalse(memory.contains("b"))
        XCTAssertNil(memory.take("b"))
    }

    func testAnEntryLargerThanTheLimitStaysAlone() {
        var memory = RemoteAnimationsMemory(byteLimit: 100)
        memory.insert(self.data(40), for: "a")
        memory.insert(self.data(300), for: "big")
        XCTAssertEqual(memory.count, 1)
        XCTAssertEqual(memory.byteCount, 300)
        XCTAssertTrue(memory.contains("big"))
    }

    func testReplacingAnEntryCountsItsBytesOnce() {
        var memory = RemoteAnimationsMemory(byteLimit: 100)
        memory.insert(self.data(40), for: "a")
        memory.insert(self.data(60), for: "a")
        XCTAssertEqual(memory.count, 1)
        XCTAssertEqual(memory.byteCount, 60)
    }
}
