import Foundation
@testable import PlatformServices
import XCTest

final class FoundationGapsTests: XCTestCase {
    private final class Object {}

    private func text(_ value: String) -> NSString { NSString(string: value) }

    func testAWeakKeyLeavesWithItsObject() {
        let table = PortableMapTable<Object, NSString>.weakToStrongObjects()
        let kept = Object()
        table.setObject(text("kept"), forKey: kept)
        autoreleasepool { table.setObject(text("gone"), forKey: Object()) }
        XCTAssertEqual(table.object(forKey: kept), text("kept"))
        XCTAssertEqual(table.count, 1)
        XCTAssertNil(table.object(forKey: Object()))
        XCTAssertNil(table.object(forKey: nil))
    }

    func testAWeakValueLeavesAndAStrongKeyIsComparedByValue() {
        let table = PortableMapTable<NSString, Object>.strongToWeakObjects()
        var value: Object? = Object()
        table.setObject(value, forKey: text("first"))
        XCTAssertTrue(table.object(forKey: text("fir" + "st")) === value)
        value = nil
        XCTAssertNil(table.object(forKey: text("first")))
        XCTAssertEqual(table.allValues.count, 0)
    }

    func testASecondValueReplacesTheFirstAndNilRemovesIt() {
        let table = PortableMapTable<Object, Object>.weakToWeakObjects()
        let key = Object(), first = Object(), second = Object()
        table.setObject(first, forKey: key)
        table.setObject(second, forKey: key)
        XCTAssertTrue(table.object(forKey: key) === second)
        XCTAssertEqual(table.count, 1)
        table.setObject(nil, forKey: key)
        XCTAssertNil(table.object(forKey: key))
        table.setObject(first, forKey: key)
        table.removeObject(forKey: key)
        XCTAssertEqual(table.count, 0)
    }

    func testPointerPersonalityTellsEqualObjectsApart() {
        let one = NSMutableString(string: "same"), two = NSMutableString(string: "same")
        let byValue = PortableHashTable<NSMutableString>.weakObjects(), byPointer = PortableHashTable<NSMutableString>(options: [.weakMemory, .objectPointerPersonality])
        for table in [byValue, byPointer] { table.add(one); table.add(two); table.add(one); table.add(nil) }
        XCTAssertEqual([byValue.count, byPointer.count], [1, 2])
        byPointer.remove(one)
        XCTAssertEqual([byPointer.contains(one), byPointer.contains(two)], [false, true])
        byPointer.removeAllObjects()
        XCTAssertTrue(byPointer.allObjects.isEmpty)
    }

    func testReleasedObjectsDoNotPileUp() {
        let table = PortableHashTable<Object>.weakObjects()
        let kept = Object()
        table.add(kept)
        for _ in 0 ..< 10_000 { autoreleasepool { table.add(Object()) } }
        XCTAssertEqual(table.allObjects.count, 1)
        XCTAssertTrue(table.contains(kept))
        XCTAssertLessThan(table.storedCount, 200)
    }

    func testPinnedListAppliesOnlyTheChangeToWhatTheServerHas() {
        for c in [([12, 14], [14], [14, 11], false, [12, 14, 11]), ([12, 14, 9], [14, 9], [9], false, [12, 9]), ([12], [14], [], false, [12]), ([], [3], [3, 4], false, [4]),
                  ([5], [1], [1, 7, 8], false, [5, 7, 8]), ([1, 7], [1], [1, 7, 8], false, [1, 7, 8]), ([2, 4], [], [1], true, [1, 2, 4]), ([2, 1, 4], [1], [], true, [2, 4])] as [([Int], [Int], [Int], Bool, [Int])] {
            XCTAssertEqual(pinnedList(current: c.0, shown: c.1, requested: c.2, newFirst: c.3), c.4)
        }
    }

    func testPinQueueKeepsTwoQuickPinsAndFailsTheRestWhenAWriteIsNotConfirmed() {
        for applied in [true, false] {
            var server: [Int] = [], results: [Bool] = []
            let queue = PinQueue<Int>(attempts: 3, delay: 0.01, fetch: { done in
                let snapshot = server
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { done(snapshot) }
            }, write: { list in if applied { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { server = list } } })
            let finished = expectation(description: "both pins answered")
            finished.expectedFulfillmentCount = 2
            for ref in [1, 2] { queue.toggle(ref, pin: true) { results.append($0); finished.fulfill() } }
            wait(for: [finished], timeout: 5)
            XCTAssertEqual(results, [applied, applied])
            XCTAssertEqual(server, applied ? [2, 1] : [])
        }
    }
}
