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

    func testAFullCacheDropsWhatWasUsedLongestAgo() {
        let cache = PortableCache<NSString, Object>(), objects = (0 ..< 5).map { _ in Object() }
        func kept() -> [Int] { objects.indices.filter { index in cache.kept.contains { $0 === objects[index] } } }
        cache.totalCostLimit = 200
        for index in 0 ..< 2 { cache.setObject(objects[index], forKey: text("\(index)"), cost: 84) }
        XCTAssertTrue(cache.object(forKey: text("0")) === objects[0])
        cache.setObject(objects[2], forKey: text("2"), cost: 84)
        XCTAssertEqual(kept(), [0, 2])
        cache.setObject(objects[3], forKey: text("0"), cost: 116)
        XCTAssertEqual(kept(), [2, 3])
        cache.countLimit = 1
        cache.setObject(objects[4], forKey: text("4"), cost: 1)
        XCTAssertEqual(kept(), [4])
        cache.setObject(objects[0], forKey: text("0"), cost: 201)
        XCTAssertEqual(kept(), [])
        cache.setObject(objects[1], forKey: text("1"), cost: 200)
        cache.removeAllObjects()
        cache.setObject(objects[2], forKey: text("2"), cost: 200)
        XCTAssertEqual(kept(), [2])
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
}
