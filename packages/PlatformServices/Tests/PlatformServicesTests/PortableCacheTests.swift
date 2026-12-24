import Foundation
@testable import PlatformServices
import XCTest

final class PortableCacheTests: XCTestCase {
    private final class Object {
        let released: (() -> Void)?

        init(_ released: (() -> Void)? = nil) { self.released = released }
        deinit { released?() }
    }

    private final class Reference: Hashable {
        let name: String

        init(_ name: String) { self.name = name }
        static func == (lhs: Reference, rhs: Reference) -> Bool { lhs.name == rhs.name }
        func hash(into hasher: inout Hasher) { hasher.combine(name) }
    }

    private struct Crowded: Hashable {
        let name: String
        func hash(into hasher: inout Hasher) { hasher.combine(1) }
    }

    private struct Key: Hashable {
        let name: String
        let size: Int
    }

    private func number(_ value: Int) -> NSNumber { NSNumber(value: value) }

    private func kept(count: Int = 0, cost: Int = 0, _ keys: ClosedRange<Int>, _ body: (PortableCache<NSNumber, NSNumber>) -> Void) -> [Int] {
        let cache = PortableCache<NSNumber, NSNumber>()
        cache.countLimit = count
        cache.totalCostLimit = cost
        body(cache)
        return keys.filter { cache.object(forKey: number($0)) != nil }
    }

    private func add(_ cache: PortableCache<NSNumber, NSNumber>, _ key: Int, cost: Int = 0) {
        cache.setObject(number(key), forKey: number(key), cost: cost)
    }

    func testTheEntryThatWasUsedLastStays() {
        XCTAssertEqual(kept(count: 20, 0 ... 59) { cache in for key in 0 ..< 60 { add(cache, key) } }, Array(40 ... 59))
        XCTAssertEqual(kept(count: 3, 1 ... 4) { cache in
            for key in 1 ... 3 { add(cache, key) }
            XCTAssertEqual(cache.object(forKey: number(1)), number(1))
            add(cache, 4)
        }, [1, 3, 4])
        XCTAssertEqual(kept(count: 3, 1 ... 4) { cache in for key in [1, 2, 3, 1, 4] { add(cache, key) } }, [1, 3, 4])
        XCTAssertEqual(kept(count: 3, 1 ... 4) { cache in
            for key in 1 ... 3 { add(cache, key) }
            _ = cache.object(forKey: number(2))
            add(cache, 4)
        }, [2, 3, 4])
        XCTAssertEqual(kept(count: 1, 1 ... 2) { cache in for key in 1 ... 2 { add(cache, key) } }, [2])
    }

    func testTheCostLimitKeepsTheNewestEntries() {
        XCTAssertEqual(kept(cost: 100, 0 ... 19) { cache in for key in 0 ..< 20 { add(cache, key, cost: key % 2 == 0 ? 30 : 5) } }, Array(15 ... 19))
        XCTAssertEqual(kept(cost: 100, 0 ... 19) { cache in for key in 0 ..< 20 { add(cache, key, cost: 5 + key) } }, Array(16 ... 19))
        XCTAssertEqual(kept(cost: 100, 1 ... 2) { cache in add(cache, 1, cost: 40); add(cache, 2, cost: 100) }, [2])
        XCTAssertEqual(kept(0 ... 99) { cache in for key in 0 ..< 100 { add(cache, key, cost: 1 << 40) } }.count, 100)
    }

    func testAnEntryLargerThanTheLimitEmptiesTheCacheAsOnTheMac() {
        XCTAssertEqual(kept(cost: 100, 1 ... 3) { cache in add(cache, 1, cost: 10); add(cache, 2, cost: 10); add(cache, 3, cost: 150) }, [])
        XCTAssertEqual(kept(cost: 100, 1 ... 3) { cache in add(cache, 3, cost: 150); add(cache, 1, cost: 10) }, [1])
        XCTAssertEqual(kept(cost: 100, 1 ... 2) { cache in add(cache, 1, cost: -50); add(cache, 2, cost: 120) }, [])
        XCTAssertEqual(kept(cost: 100, 1 ... 2) { cache in add(cache, 1, cost: -50); add(cache, 2, cost: 100) }, [1, 2])
    }

    func testReplacingAKeyReplacesItsCost() {
        XCTAssertEqual(kept(cost: 100, 1 ... 2) { cache in add(cache, 1, cost: 40); add(cache, 2, cost: 40); add(cache, 1, cost: 90) }, [1])
        XCTAssertEqual(kept(cost: 100, 1 ... 2) { cache in add(cache, 1, cost: 90); add(cache, 1, cost: 10); add(cache, 2, cost: 80) }, [1, 2])
        let cache = PortableCache<NSNumber, NSNumber>()
        cache.setObject(number(1), forKey: number(7))
        cache.setObject(number(2), forKey: number(7))
        XCTAssertEqual(cache.object(forKey: number(7)), number(2))
        XCTAssertEqual(cache.storedCount, 1)
    }

    func testRemovedEntriesGiveTheirRoomBack() {
        XCTAssertEqual(kept(cost: 100, 1 ... 3) { cache in
            add(cache, 1, cost: 60)
            add(cache, 2, cost: 40)
            cache.removeObject(forKey: number(1))
            cache.removeObject(forKey: number(9))
            add(cache, 3, cost: 60)
        }, [2, 3])
        XCTAssertEqual(kept(cost: 100, 1 ... 3) { cache in
            add(cache, 1, cost: 60)
            add(cache, 2, cost: 40)
            cache.removeAllObjects()
            XCTAssertEqual(cache.storedCount, 0)
            add(cache, 3, cost: 100)
        }, [3])
    }

    func testALowerLimitAppliesAtOnce() {
        let cache = PortableCache<NSNumber, NSNumber>()
        for key in 0 ..< 10 { add(cache, key, cost: 1) }
        cache.countLimit = 6
        XCTAssertEqual(cache.storedCount, 6)
        cache.totalCostLimit = 3
        XCTAssertEqual((0 ..< 10).filter { cache.object(forKey: number($0)) != nil }, [7, 8, 9])
        XCTAssertEqual([cache.countLimit, cache.totalCostLimit], [6, 3])
        (cache.countLimit, cache.totalCostLimit) = (0, 0)
        for key in 0 ..< 1_000 { add(cache, key, cost: .max) }
        XCTAssertEqual(cache.storedCount, 1_000)
    }

    func testKeysAreComparedByValueAndOtherObjectsByIdentity() {
        let cache = PortableCache<AnyObject, Object>()
        let value = Object(), plain = Object(), other = Object()
        cache.setObject(value, forKey: Key(name: "wallpaper", size: 1_920) as AnyObject)
        XCTAssertTrue(cache.object(forKey: Key(name: "wallpaper", size: 1_920) as AnyObject) === value)
        XCTAssertNil(cache.object(forKey: Key(name: "wallpaper", size: 1_280) as AnyObject))
        cache.setObject(value, forKey: Reference("a"))
        XCTAssertTrue(cache.object(forKey: Reference("a")) === value)
        cache.setObject(other, forKey: plain)
        XCTAssertTrue(cache.object(forKey: plain) === other)
        XCTAssertNil(cache.object(forKey: other))
        cache.setObject(value, forKey: NSString(string: "text"))
        XCTAssertTrue(cache.object(forKey: NSString(string: "te" + "xt")) === value)
        cache.setObject(value, forKey: Crowded(name: "a") as AnyObject)
        XCTAssertNil(cache.object(forKey: Crowded(name: "b") as AnyObject))
        cache.setObject(other, forKey: Crowded(name: "b") as AnyObject)
        XCTAssertTrue(cache.object(forKey: Crowded(name: "a") as AnyObject) === value)
        XCTAssertTrue(cache.object(forKey: Crowded(name: "b") as AnyObject) === other)
    }

    func testReleasedValuesMayUseTheCache() {
        let cache = PortableCache<NSNumber, Object>()
        cache.countLimit = 1
        var released = 0
        let release = { [weak cache] in
            released += 1
            _ = cache?.object(forKey: NSNumber(value: 1))
        }
        for key in 0 ..< 3 { cache.setObject(Object(release), forKey: number(key)) }
        XCTAssertEqual(released, 2)
        cache.setObject(Object(release), forKey: number(2))
        XCTAssertEqual(released, 3)
        cache.removeObject(forKey: number(2))
        XCTAssertEqual(released, 4)
        cache.setObject(Object(release), forKey: number(5))
        cache.removeAllObjects()
        XCTAssertEqual(released, 5)
    }

    func testItAgreesWithASlowModel() {
        var random = SystemRandomNumberGenerator()
        for _ in 0 ..< 60 {
            let cache = PortableCache<NSNumber, NSNumber>()
            let count = Int.random(in: 0 ... 8, using: &random), limit = Int.random(in: 0 ... 60, using: &random)
            (cache.countLimit, cache.totalCostLimit) = (count, limit)
            var model: [(key: Int, value: Int, cost: Int)] = [], steps: [String] = []
            for step in 0 ..< 300 {
                let key = Int.random(in: 0 ... 12, using: &random)
                let index = model.firstIndex { $0.key == key }
                switch Int.random(in: 0 ... 20, using: &random) {
                case 0 ... 9:
                    let cost = Int.random(in: 0 ... 20, using: &random)
                    steps.append("set \(key) \(cost)")
                    if let index { model.remove(at: index) }
                    model.append((key, step, cost))
                    while count > 0 && model.count > count || limit > 0 && model.reduce(0, { $0 + $1.cost }) > limit { model.removeFirst() }
                    cache.setObject(number(step), forKey: number(key), cost: cost)
                case 10 ... 17:
                    steps.append("get \(key)")
                    if let index { model.append(model.remove(at: index)) }
                    XCTAssertEqual(cache.object(forKey: number(key))?.intValue, index == nil ? nil : model.last?.value, "\(count) \(limit) \(steps)")
                case 18, 19:
                    steps.append("remove \(key)")
                    if let index { model.remove(at: index) }
                    cache.removeObject(forKey: number(key))
                default:
                    steps.append("clear")
                    model = []
                    cache.removeAllObjects()
                }
                XCTAssertEqual(cache.storedCount, model.count, "\(count) \(limit) \(steps)")
                guard cache.storedCount == model.count else { return }
            }
        }
    }

    func testManyThreadsShareIt() {
        let cache = PortableCache<NSNumber, NSNumber>()
        (cache.countLimit, cache.totalCostLimit) = (50, 400)
        DispatchQueue.concurrentPerform(iterations: 8) { thread in
            for step in 0 ..< 4_000 {
                let key = NSNumber(value: (step * 7 + thread) % 90)
                switch step % 5 {
                case 0, 1: cache.setObject(key, forKey: key, cost: step % 12)
                case 2 where step % 50 == 2: cache.removeObject(forKey: key)
                case 3 where step % 1_000 == 3: cache.removeAllObjects()
                default: if let value = cache.object(forKey: key) { XCTAssertEqual(value, key) }
                }
            }
        }
        XCTAssertLessThanOrEqual(cache.storedCount, 50)
    }

    func testThePlatformCacheKeepsTheNewestEntries() {
        let cache = PlatformCache<NSNumber, NSNumber>()
        cache.countLimit = 20
        for key in 0 ..< 60 { cache.setObject(number(key), forKey: number(key)) }
        XCTAssertEqual((0 ..< 60).filter { cache.object(forKey: number($0)) != nil }, Array(40 ..< 60))
    }
}
