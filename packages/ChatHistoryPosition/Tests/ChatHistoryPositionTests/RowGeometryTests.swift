import XCTest
@testable import ChatHistoryPosition
import ChatHistoryPositionLab

final class RowGeometryTests: XCTestCase {
    func testMatchesReferenceGeometryUnderRandomOps() {
        let seeds = environmentInt("ROW_GEOMETRY_SEEDS") ?? 20
        let steps = environmentInt("ROW_GEOMETRY_OPS") ?? 2000
        let firstSeed = UInt64(environmentInt("ROW_GEOMETRY_SEED") ?? 1)
        var checks = 0
        var opsRun = 0
        for seed in firstSeed..<(firstSeed + UInt64(seeds)) {
            var differential = GeometryDifferential(seed: seed)
            for step in 0..<steps {
                let op = differential.nextOp()
                if let failure = differential.apply(op) {
                    XCTFail("seed \(seed) step \(step) \(op): \(failure)")
                    return
                }
                opsRun += 1
                if let failure = differential.compareCheaply() {
                    XCTFail("seed \(seed) step \(step) after \(op): \(failure)")
                    return
                }
                checks += 1
                if step % 50 == 49 || step == steps - 1 {
                    if let failure = differential.compareFully() {
                        XCTFail("seed \(seed) step \(step) full comparison after \(op): \(failure)")
                        return
                    }
                    checks += 1
                }
            }
            XCTAssertEqual(differential.geometry.copies, 0)
        }
        print("ROW-GEOMETRY: \(seeds) seeds, \(opsRun) ops, \(checks) checks, 0 failing")
    }

    func testRunInsertAndRemoveVisitLinearlyInTheRun() {
        for base in [1_000, 20_000] {
            for runLength in [64, 512, 4_096] {
                var geometry = RowGeometry()
                geometry.insert(makeRows(keysFrom: 0, count: base, height: 50), at: 0)
                _ = geometry.takeVisits()
                geometry.insert(makeRows(keysFrom: 1_000_000, count: runLength, height: 40), at: base / 3)
                let insertVisits = geometry.takeVisits()
                let bound = 3 * runLength + 12 * (log2Ceil(base + runLength + 2) + 2)
                XCTAssertGreaterThanOrEqual(insertVisits, runLength, "base \(base) run \(runLength)")
                XCTAssertLessThanOrEqual(insertVisits, bound, "insert base \(base) run \(runLength)")
                XCTAssertEqual(geometry.count, base + runLength)

                let start = base / 6
                geometry.removeRange(start..<(start + runLength))
                let removeVisits = geometry.takeVisits()
                XCTAssertGreaterThanOrEqual(removeVisits, runLength)
                XCTAssertLessThanOrEqual(removeVisits, bound, "remove base \(base) run \(runLength)")
                XCTAssertEqual(geometry.count, base)
                XCTAssertNil(geometry.validate())
            }
        }
    }

    func testZeroHeightRowsAreNeverHit() {
        var geometry = RowGeometry()
        var rows: [RowSpec] = []
        for i in 0..<40 {
            rows.append(RowSpec(key: RowKey(Int64(i)), heightPx: i % 3 == 1 ? 0 : 30 + Px(i), order: HistoryOrder(major: Int64(i))))
        }
        rows.append(RowSpec(key: RowKey(100), heightPx: 0, order: HistoryOrder(major: 100)))
        rows.insert(RowSpec(key: RowKey(101), heightPx: 0, order: HistoryOrder(major: -1)), at: 0)
        geometry.insert(rows, at: 0)
        let zeroKeys = Set(rows.filter { $0.heightPx == 0 }.map { $0.key })
        var y: Px = -3
        while y <= geometry.totalPx + 3 {
            if let hit = geometry.row(at: y) {
                XCTAssertFalse(zeroKeys.contains(hit.key), "y \(y) hit a zero-height row")
                XCTAssertGreaterThan(hit.heightPx, 0)
                XCTAssertTrue(hit.topPx <= y && y < hit.topPx + hit.heightPx)
            } else {
                XCTAssertTrue(y < 0 || y >= geometry.totalPx, "y \(y) inside the document found nothing")
            }
            if let anchor = geometry.firstReadingAnchor(atOrBelow: y, scanLimit: 64) {
                XCTAssertFalse(zeroKeys.contains(anchor.key))
            }
            y += 1
        }
        XCTAssertEqual(geometry.firstReadingAnchor(atOrBelow: -10, scanLimit: 64)?.key, RowKey(0))
        XCTAssertNil(geometry.firstReadingAnchor(atOrBelow: geometry.totalPx, scanLimit: 64))
    }

    func testRowAtDocumentEdges() {
        var empty = RowGeometry()
        XCTAssertNil(empty.row(at: 0))
        XCTAssertNil(empty.first())
        XCTAssertNil(empty.last())
        XCTAssertEqual(empty.totalPx, 0)
        empty.removeRange(0..<3)
        XCTAssertEqual(empty.count, 0)

        var geometry = RowGeometry()
        geometry.insert([
            RowSpec(key: RowKey(1), heightPx: 0, order: HistoryOrder(major: 1)),
            RowSpec(key: RowKey(2), heightPx: 100, order: HistoryOrder(major: 2)),
            RowSpec(key: RowKey(3), heightPx: 60, order: HistoryOrder(major: 3)),
            RowSpec(key: RowKey(4), heightPx: 40, order: HistoryOrder(major: 4)),
            RowSpec(key: RowKey(5), heightPx: 0, order: HistoryOrder(major: 5)),
        ], at: 0)
        XCTAssertEqual(geometry.totalPx, 200)
        XCTAssertNil(geometry.row(at: -1))
        XCTAssertEqual(geometry.row(at: 0)?.key, RowKey(2))
        XCTAssertEqual(geometry.row(at: 0)?.index, 1)
        XCTAssertEqual(geometry.row(at: 99)?.key, RowKey(2))
        XCTAssertEqual(geometry.row(at: 100)?.key, RowKey(3))
        XCTAssertEqual(geometry.row(at: 100)?.topPx, 100)
        XCTAssertEqual(geometry.row(at: 199)?.key, RowKey(4))
        XCTAssertEqual(geometry.row(at: 199)?.topPx, 160)
        XCTAssertNil(geometry.row(at: 200))
        XCTAssertEqual(geometry.first()?.key, RowKey(1))
        XCTAssertEqual(geometry.last()?.key, RowKey(5))
        XCTAssertEqual(geometry.last()?.topPx, 200)
        XCTAssertEqual(geometry.topPx(of: RowKey(5)), 200)
        XCTAssertEqual(geometry.index(of: RowKey(5)), 4)
        XCTAssertNil(geometry.next(after: geometry.last()!))
        XCTAssertNil(geometry.previous(before: geometry.first()!))
        XCTAssertEqual(geometry.lastPinTarget(scanLimit: 64)?.key, RowKey(5))
    }

    func testLowerBoundFindsTheFirstRowAtOrAfterAnOrder() {
        var geometry = RowGeometry()
        let majors: [Int64] = [10, 20, 20, 20, 30, 40, 40, 50]
        let minors: [Int32] = [0, 0, 1, 1, 0, 0, 2, 0]
        var rows: [RowSpec] = []
        for (i, major) in majors.enumerated() {
            rows.append(RowSpec(key: RowKey(Int64(i)), heightPx: 10, order: HistoryOrder(major: major, minor: minors[i])))
        }
        geometry.insert(rows, at: 0)
        XCTAssertEqual(geometry.lowerBound(order: HistoryOrder(major: 0))?.index, 0)
        XCTAssertEqual(geometry.lowerBound(order: HistoryOrder(major: 10))?.index, 0)
        XCTAssertEqual(geometry.lowerBound(order: HistoryOrder(major: 10, minor: 1))?.index, 1)
        XCTAssertEqual(geometry.lowerBound(order: HistoryOrder(major: 15))?.index, 1)
        XCTAssertEqual(geometry.lowerBound(order: HistoryOrder(major: 20, minor: 1))?.index, 2)
        XCTAssertEqual(geometry.lowerBound(order: HistoryOrder(major: 40, minor: 1))?.index, 6)
        XCTAssertEqual(geometry.lowerBound(order: HistoryOrder(major: 31))?.index, 5)
        XCTAssertEqual(geometry.lowerBound(order: HistoryOrder(major: 31))?.topPx, 50)
        XCTAssertEqual(geometry.lowerBound(order: HistoryOrder(major: 50))?.key, RowKey(7))
        XCTAssertNil(geometry.lowerBound(order: HistoryOrder(major: 51)))
        XCTAssertNil(RowGeometry().lowerBound(order: HistoryOrder(major: 0)))

        var big = RowGeometry()
        big.insert((0..<5_000).map { RowSpec(key: RowKey(Int64($0)), heightPx: 7, order: HistoryOrder(major: Int64($0 / 3))) }, at: 0)
        for probe in stride(from: -2, through: 1_670, by: 37) {
            let expected = probe <= 0 ? 0 : (probe > 1_666 ? nil : probe * 3)
            XCTAssertEqual(big.lowerBound(order: HistoryOrder(major: Int64(probe)))?.index, expected, "probe \(probe)")
        }
    }

    func testRescaleRoundsToTheNearestPixel() {
        var geometry = RowGeometry()
        let heights: [Px] = [0, 1, 2, 3, 5, 7, 100, 101, 333]
        geometry.insert(heights.enumerated().map { RowSpec(key: RowKey(Int64($0.offset)), heightPx: $0.element, order: HistoryOrder(major: Int64($0.offset))) }, at: 0)

        geometry.rescale(from: .two, to: .one)
        let halved: [Px] = [0, 1, 1, 2, 3, 4, 50, 51, 167]
        XCTAssertEqual((0..<heights.count).map { geometry.heightPx(of: RowKey(Int64($0))) }, halved)
        XCTAssertEqual(geometry.totalPx, halved.reduce(0, +))
        XCTAssertEqual(geometry.topPx(of: RowKey(8)), halved.dropLast().reduce(0, +))

        geometry.rescale(from: .one, to: PixelScale(factor: 3))
        let tripled = halved.map { $0 * 3 }
        XCTAssertEqual((0..<heights.count).map { geometry.heightPx(of: RowKey(Int64($0))) }, tripled)

        geometry.rescale(from: PixelScale(factor: 3), to: .two)
        let twoThirds: [Px] = tripled.map { Px((Double($0) * 2 / 3).rounded(.toNearestOrAwayFromZero)) }
        XCTAssertEqual(twoThirds, halved.map { $0 * 2 })
        XCTAssertEqual((0..<heights.count).map { geometry.heightPx(of: RowKey(Int64($0))) }, twoThirds)
        XCTAssertNil(geometry.validate())

        XCTAssertEqual(PixelScale.two.rescale(3, to: .one), 2)
        XCTAssertEqual(PixelScale.two.rescale(-3, to: .one), -2)
        XCTAssertEqual(PixelScale.two.rescale(5, to: PixelScale(factor: 3)), 8)
        XCTAssertEqual(PixelScale(factor: 3).rescale(4, to: .one), 1)
        XCTAssertEqual(PixelScale(factor: 3).rescale(5, to: .one), 2)
    }

    func testNoStorageCopyWhileUniquelyReferenced() {
        var geometry = RowGeometry(reserving: 8)
        geometry.insert(makeRows(keysFrom: 0, count: 300, height: 20), at: 0)
        for i in 0..<300 {
            geometry.setHeight(RowKey(Int64(i)), 21)
            geometry.setFlags(RowKey(Int64(i)), i % 2 == 0 ? [] : .sponsored)
        }
        geometry.move(RowKey(5), toIndex: 200)
        geometry.rename(RowKey(6), to: RowKey(10_000))
        geometry.removeRange(10..<20)
        _ = geometry.remove(RowKey(100))
        geometry.replaceAll(makeRows(keysFrom: 50, count: 100, height: 30))
        geometry.rescale(from: .two, to: .one)
        XCTAssertEqual(geometry.copies, 0)

        let kept = geometry
        geometry.setHeight(RowKey(60), 999)
        XCTAssertEqual(geometry.copies, 1)
        XCTAssertEqual(kept.heightPx(of: RowKey(60)), 15)
        XCTAssertEqual(geometry.heightPx(of: RowKey(60)), 999)
        XCTAssertEqual(kept.totalPx, 1_500)
        XCTAssertEqual(geometry.totalPx, 1_500 - 15 + 999)
        geometry.setHeight(RowKey(61), 1)
        XCTAssertEqual(geometry.copies, 1)
        XCTAssertNil(kept.validate())
        XCTAssertNil(geometry.validate())
    }

    func testFreedSlotsAreReused() {
        var geometry = RowGeometry(reserving: 16)
        geometry.insert(makeRows(keysFrom: 0, count: 100, height: 10), at: 0)
        XCTAssertEqual(geometry.slotCapacity, 100)
        XCTAssertGreaterThan(geometry.growths, 0)

        for cycle in 0..<3 {
            let growthsBefore = geometry.growths
            let base = Int64(1_000 * (cycle + 1))
            for i in 0..<30 {
                _ = geometry.remove(geometry.row(atIndex: i * 2)!.key)
            }
            geometry.removeRange(0..<30)
            geometry.insert(makeRows(keysFrom: base, count: 60, height: 12), at: 20)
            XCTAssertEqual(geometry.count, 100)
            XCTAssertEqual(geometry.slotCapacity, 100, "cycle \(cycle)")
            if cycle > 0 {
                XCTAssertEqual(geometry.growths, growthsBefore, "cycle \(cycle) grew storage")
            }
        }
        geometry.replaceAll(makeRows(keysFrom: 9_000, count: 100, height: 5))
        XCTAssertEqual(geometry.slotCapacity, 100)
        XCTAssertNil(geometry.validate())
    }

    func testDepthStaysLogarithmic() {
        var geometry = RowGeometry()
        var rng = PositionFuzzRNG(seed: 7)
        for i in 0..<10_000 {
            geometry.insert(CollectionOfOne(RowSpec(key: RowKey(Int64(i)), heightPx: 10, order: HistoryOrder(major: Int64(i)))), at: rng.int(0...geometry.count))
            if i == 999 {
                XCTAssertLessThanOrEqual(Double(geometry.depth), 4 * log2(1_000))
            }
        }
        XCTAssertLessThanOrEqual(Double(geometry.depth), 4 * log2(10_000))

        var appended = RowGeometry()
        for i in 0..<10_000 {
            appended.insert(CollectionOfOne(RowSpec(key: RowKey(Int64(i)), heightPx: 10, order: HistoryOrder(major: Int64(i)))), at: appended.count)
        }
        XCTAssertLessThanOrEqual(Double(appended.depth), 4 * log2(10_000))

        var runs = RowGeometry()
        for i in 0..<100 {
            runs.insert(makeRows(keysFrom: Int64(i * 100), count: 100, height: 10), at: i % 2 == 0 ? 0 : runs.count)
        }
        XCTAssertLessThanOrEqual(Double(runs.depth), 4 * log2(10_000))
        XCTAssertNil(runs.validate())
    }

    func testMoveKeepsTheKeyAndItsSlot() {
        var geometry = RowGeometry()
        var reference = ReferenceGeometry()
        let rows = (0..<12).map { RowSpec(key: RowKey(Int64($0)), heightPx: 10 + Px($0), flags: $0 == 4 ? .sponsored : [], order: HistoryOrder(major: Int64($0))) }
        geometry.insert(rows, at: 0)
        reference.insert(rows, at: 0)

        let moved = RowKey(4)
        let slot = geometry.slotIndex(of: moved)
        XCTAssertNotNil(slot)
        geometry.move(moved, toIndex: 11)
        reference.move(moved, toIndex: 11)
        XCTAssertEqual(geometry.slotIndex(of: moved), slot)
        XCTAssertEqual(geometry.index(of: moved), 11)
        XCTAssertEqual(geometry.topPx(of: moved), rows.filter { $0.key != moved }.map { $0.heightPx }.reduce(0, +))
        XCTAssertEqual(geometry.heightPx(of: moved), 14)
        XCTAssertEqual(geometry.hit(moved)?.flags, .sponsored)
        XCTAssertEqual(geometry.count, 12)
        XCTAssertEqual(geometry.totalPx, rows.map { $0.heightPx }.reduce(0, +))
        XCTAssertEqual(geometry.lastPinTarget(scanLimit: 64)?.key, RowKey(11))
        assertSameRows(geometry, reference)

        geometry.move(moved, toIndex: 0)
        reference.move(moved, toIndex: 0)
        XCTAssertEqual(geometry.slotIndex(of: moved), slot)
        XCTAssertEqual(geometry.first()?.key, moved)
        XCTAssertEqual(geometry.topPx(of: RowKey(0)), 14)
        assertSameRows(geometry, reference)

        geometry.move(moved, toIndex: 6)
        reference.move(moved, toIndex: 6)
        geometry.setOrder(moved, HistoryOrder(major: 100))
        XCTAssertEqual(geometry.hit(moved)?.order, HistoryOrder(major: 100))
        XCTAssertEqual(geometry.index(of: moved), 6)
        XCTAssertEqual(geometry.slotIndex(of: moved), slot)
        XCTAssertEqual(geometry.slotCapacity, 12)
        XCTAssertNil(geometry.validate())
    }

    func testNextAndPreviousOfAStaleHitFollowTheCurrentGeometry() {
        var geometry = RowGeometry()
        geometry.insert(makeRows(keysFrom: 0, count: 10, height: 100), at: 0)
        let hit = geometry.row(atIndex: 5)!
        XCTAssertEqual(hit.topPx, 500)

        geometry.setHeight(RowKey(2), 300)
        let next = geometry.next(after: hit)
        XCTAssertEqual(next?.key, RowKey(6))
        XCTAssertEqual(next?.topPx, 800)
        XCTAssertEqual(next?.index, 6)
        let previous = geometry.previous(before: hit)
        XCTAssertEqual(previous?.key, RowKey(4))
        XCTAssertEqual(previous?.topPx, 600)
        XCTAssertEqual(previous?.index, 4)

        _ = geometry.remove(RowKey(0))
        XCTAssertEqual(geometry.next(after: hit).map { [$0.key.raw, Int64($0.index), $0.topPx] }, [6, 5, 700])
        XCTAssertEqual(geometry.previous(before: hit).map { [$0.key.raw, Int64($0.index), $0.topPx] }, [4, 3, 500])

        geometry.move(RowKey(9), toIndex: 0)
        XCTAssertEqual(geometry.next(after: hit).map { [$0.key.raw, Int64($0.index), $0.topPx] }, [6, 6, 800])

        let handMade = RowHit(key: RowKey(5), index: 0, topPx: -7, heightPx: 0, flags: [], order: HistoryOrder(major: 0))
        XCTAssertEqual(geometry.next(after: handMade).map { [$0.key.raw, Int64($0.index), $0.topPx] }, [6, 6, 800])
        XCTAssertEqual(geometry.previous(before: handMade).map { [$0.key.raw, Int64($0.index), $0.topPx] }, [4, 4, 600])

        let fresh = geometry.hit(RowKey(5))!
        XCTAssertEqual(fresh.topPx, 700)
        XCTAssertEqual(geometry.next(after: fresh), geometry.hit(RowKey(6)))
        XCTAssertEqual(geometry.previous(before: fresh), geometry.hit(RowKey(4)))

        let kept = geometry
        geometry.setHeight(RowKey(1), 1_000)
        XCTAssertEqual(kept.next(after: fresh)?.topPx, 800)
        XCTAssertEqual(geometry.next(after: fresh)?.topPx, 1_700)

        geometry.rename(RowKey(5), to: RowKey(55))
        XCTAssertNil(geometry.next(after: fresh))
        XCTAssertNil(geometry.previous(before: fresh))
        XCTAssertEqual(geometry.next(after: geometry.hit(RowKey(55))!)?.key, RowKey(6))
    }

    func testNextAndPreviousOfAnEditedHitFollowTheCurrentGeometry() {
        var geometry = RowGeometry()
        geometry.insert(makeRows(keysFrom: 0, count: 10, height: 100), at: 0)
        let fresh = geometry.row(atIndex: 5)!
        XCTAssertEqual(fresh.topPx, 500)

        var shifted = fresh
        shifted.topPx -= 30
        XCTAssertEqual(neighbours(geometry, shifted), [[6, 6, 600], [4, 4, 400]])

        var reindexed = fresh
        reindexed.index = 2
        XCTAssertEqual(neighbours(geometry, reindexed), [[6, 6, 600], [4, 4, 400]])

        var rekeyed = fresh
        rekeyed.key = RowKey(8)
        XCTAssertEqual(neighbours(geometry, rekeyed), [[9, 9, 900], [7, 7, 700]])

        var regrown = fresh
        regrown.heightPx = 40
        regrown.flags = [.sponsored]
        regrown.order = HistoryOrder(major: -3)
        XCTAssertEqual(neighbours(geometry, regrown), [[6, 6, 600], [4, 4, 400]])

        var restored = fresh
        restored.topPx += 1
        restored.topPx -= 1
        XCTAssertEqual(restored, fresh)
        XCTAssertEqual(neighbours(geometry, restored), [[6, 6, 600], [4, 4, 400]])
        XCTAssertEqual(neighbours(geometry, fresh), [[6, 6, 600], [4, 4, 400]])
    }

    func testHitsFromAnotherGeometryOrACopyAreRecomputed() {
        var tall = RowGeometry()
        tall.insert(makeRows(keysFrom: 0, count: 10, height: 300), at: 0)
        var short = RowGeometry()
        short.insert(makeRows(keysFrom: 0, count: 10, height: 100), at: 0)
        let shortHit = short.row(atIndex: 5)!
        let tallHit = tall.row(atIndex: 5)!
        XCTAssertEqual(neighbours(tall, shortHit), [[6, 6, 1_800], [4, 4, 1_200]])
        XCTAssertEqual(neighbours(short, tallHit), [[6, 6, 600], [4, 4, 400]])

        var base = RowGeometry()
        base.insert(makeRows(keysFrom: 0, count: 10, height: 100), at: 0)
        var left = base
        var right = base
        left.setHeight(RowKey(1), 500)
        right.setHeight(RowKey(2), 50)
        let leftHit = left.row(atIndex: 5)!
        let rightHit = right.row(atIndex: 5)!
        XCTAssertEqual(leftHit.topPx, 900)
        XCTAssertEqual(rightHit.topPx, 450)
        XCTAssertEqual(neighbours(right, leftHit), [[6, 6, 550], [4, 4, 350]])
        XCTAssertEqual(neighbours(left, rightHit), [[6, 6, 1_000], [4, 4, 800]])
        XCTAssertEqual(neighbours(base, leftHit), [[6, 6, 600], [4, 4, 400]])

        base.setHeight(RowKey(3), 20)
        XCTAssertEqual(base.copies, 0)
        XCTAssertEqual(neighbours(base, leftHit), [[6, 6, 520], [4, 4, 320]])
        XCTAssertEqual(neighbours(base, rightHit), [[6, 6, 520], [4, 4, 320]])
        XCTAssertEqual(neighbours(left, base.row(atIndex: 5)!), [[6, 6, 1_000], [4, 4, 800]])

        var replaced = RowGeometry()
        replaced.insert(makeRows(keysFrom: 0, count: 10, height: 100), at: 0)
        let oldHit = replaced.row(atIndex: 5)!
        replaced = RowGeometry()
        replaced.insert(makeRows(keysFrom: 0, count: 10, height: 70), at: 0)
        XCTAssertEqual(neighbours(replaced, oldHit), [[6, 6, 420], [4, 4, 280]])
    }

    private func neighbours(_ geometry: RowGeometry, _ hit: RowHit) -> [[Int64]] {
        [geometry.next(after: hit), geometry.previous(before: hit)].map { neighbour in
            neighbour.map { [$0.key.raw, Int64($0.index), $0.topPx] } ?? []
        }
    }

    func testFreshHitScansCostNoMoreThanBefore() {
        var geometry = RowGeometry()
        geometry.insert(makeRows(keysFrom: 0, count: 4_096, height: 10), at: 0)
        var hit = geometry.first()!
        geometry.takeVisits()
        var scanned = 1
        while let next = geometry.next(after: hit) {
            hit = next
            scanned += 1
        }
        XCTAssertEqual(scanned, 4_096)
        XCTAssertEqual(hit.topPx, 40_950)
        XCTAssertLessThanOrEqual(geometry.takeVisits(), 2 * 4_096)
    }

    func testHeightsAboveTheStorableMaximumClampInTheTreeAndTheReference() {
        var geometry = RowGeometry()
        var reference = ReferenceGeometry()
        var rows = makeRows(keysFrom: 0, count: 3, height: 10)
        rows[1].heightPx = Px(Int32.max) + 10
        XCTAssertEqual(rows[1].heightPx, RowSpec.maxHeightPx)
        geometry.insert(rows, at: 0)
        reference.insert(rows, at: 0)
        XCTAssertEqual(geometry.heightPx(of: RowKey(1)), RowSpec.maxHeightPx)
        XCTAssertEqual(reference.heightPx(of: RowKey(1)), RowSpec.maxHeightPx)
        XCTAssertEqual(geometry.totalPx, 20 + RowSpec.maxHeightPx)
        XCTAssertEqual(reference.totalPx, geometry.totalPx)

        geometry.setHeight(RowKey(0), .max)
        reference.setHeight(RowKey(0), .max)
        XCTAssertEqual(geometry.heightPx(of: RowKey(0)), RowSpec.maxHeightPx)
        XCTAssertEqual(reference.heightPx(of: RowKey(0)), RowSpec.maxHeightPx)
        XCTAssertEqual(geometry.topPx(of: RowKey(2)), 2 * RowSpec.maxHeightPx)
        XCTAssertEqual(reference.topPx(of: RowKey(2)), geometry.topPx(of: RowKey(2)))

        geometry.rescale(from: .one, to: PixelScale(factor: 3))
        reference.rescale(from: .one, to: PixelScale(factor: 3))
        XCTAssertEqual(geometry.heightPx(of: RowKey(1)), RowSpec.maxHeightPx)
        XCTAssertEqual(reference.heightPx(of: RowKey(1)), RowSpec.maxHeightPx)
        XCTAssertEqual(geometry.heightPx(of: RowKey(2)), 30)
        XCTAssertEqual(reference.totalPx, geometry.totalPx)
        XCTAssertNil(geometry.validate())
    }

    private func assertSameRows(_ geometry: RowGeometry, _ reference: ReferenceGeometry, file: StaticString = #filePath, line: UInt = #line) {
        var actual: [RowHit] = []
        geometry.forEach(indices: 0..<geometry.count) { actual.append($0) }
        let expected = reference.allRows()
        XCTAssertEqual(actual.map { $0.key }, expected.map { $0.key }, file: file, line: line)
        XCTAssertEqual(actual.map { $0.topPx }, expected.map { $0.topPx }, file: file, line: line)
        XCTAssertEqual(actual.map { $0.heightPx }, expected.map { $0.heightPx }, file: file, line: line)
        XCTAssertEqual(actual.map { $0.index }, expected.map { $0.index }, file: file, line: line)
    }
}

func makeRows(keysFrom first: Int64, count: Int, height: Px) -> [RowSpec] {
    (0..<count).map { RowSpec(key: RowKey(first + Int64($0)), heightPx: height, order: HistoryOrder(major: first + Int64($0))) }
}

func log2Ceil(_ n: Int) -> Int {
    var bits = 0
    var value = 1
    while value < n {
        value <<= 1
        bits += 1
    }
    return bits
}

func environmentInt(_ name: String) -> Int? {
    ProcessInfo.processInfo.environment[name].flatMap { Int($0) }
}
