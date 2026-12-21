import XCTest
@testable import ChatHistoryPosition

final class RowGeometryTests: XCTestCase {
    private func allHits(_ geometry: RowGeometry) -> [RowHit] {
        var hits: [RowHit] = [], current = geometry.first()
        while let hit = current { hits.append(hit); current = geometry.next(after: hit) }
        return hits
    }

    private func moveRow(_ geometry: inout RowGeometry, _ key: RowKey, toIndex: Int) {
        guard let hit = geometry.remove(key) else { return }
        geometry.insert([RowSpec(key: hit.key, heightPx: hit.heightPx, flags: hit.flags, order: hit.order)], at: toIndex)
    }

    private func uniformGeometry(count: Int, height: Px) -> RowGeometry {
        var geometry = RowGeometry()
        geometry.insert(makeRows(keysFrom: 0, count: count, height: height), at: 0)
        return geometry
    }

    @discardableResult
    private func assertRows(_ rows: [RowSpec], in geometry: RowGeometry, checksPixelLookup: Bool = false,
                            file: StaticString = #filePath, line: UInt = #line) throws -> Px {
        XCTAssertEqual(geometry.count, rows.count, file: file, line: line)
        var top: Px = 0
        for (index, row) in rows.enumerated() {
            let expected = RowHit(key: row.key, index: index, topPx: top, heightPx: row.heightPx, flags: row.flags, order: row.order)
            XCTAssertEqual(try XCTUnwrap(geometry.hit(row.key), file: file, line: line), expected, file: file, line: line)
            if checksPixelLookup, row.heightPx > 0 { XCTAssertEqual(geometry.row(at: top), expected, file: file, line: line) }
            top += row.heightPx
        }
        XCTAssertEqual(geometry.totalPx, top, file: file, line: line)
        return top
    }

    private func neighbours(_ geometry: RowGeometry, _ hit: RowHit) -> [[Int64]] {
        [geometry.next(after: hit), geometry.previous(before: hit)].map { $0.map { [$0.key.raw, Int64($0.index), $0.topPx] } ?? [] }
    }

    func testLastRowFollowsMutationsAndIndependentSnapshots() {
        var rows = RowGeometry()
        func check(_ geometry: RowGeometry, file: StaticString = #filePath, line: UInt = #line) {
            let expected = allHits(geometry).last
            for _ in 0..<2 { XCTAssertEqual(geometry.last(), expected, file: file, line: line) }
        }
        let specs = (0..<32).map { RowSpec(key: RowKey(Int64($0)), heightPx: Px($0), order: HistoryOrder(major: Int64($0))) }
        check(rows)
        rows.replaceAll(specs); check(rows)
        let snapshot = rows
        moveRow(&rows, specs[0].key, toIndex: rows.count - 1); check(rows)
        _ = rows.replaceHeight(specs[2].key, 0); rows.setFlags(specs[0].key, .sponsored); check(rows)
        XCTAssertTrue(rows.rename(specs[0].key, to: RowKey(100))); check(rows)
        rows.removeSingle(RowKey(100)); check(rows)
        rows.insert([specs[0]], at: rows.count); check(rows)
        rows.removeRange(12..<rows.count); check(rows)
        rows.replaceAll([]); check(rows)
        rows.replaceAll(specs.reversed()); check(rows); check(snapshot)
    }

    func testMatchesReferenceGeometryUnderRandomOps() {
        let seeds = environmentInt("ROW_GEOMETRY_SEEDS") ?? 20
        let steps = environmentInt("ROW_GEOMETRY_OPS") ?? 2000
        let firstSeed = UInt64(environmentInt("ROW_GEOMETRY_SEED") ?? 1)
        for seed in firstSeed..<(firstSeed + UInt64(seeds)) {
            var diff = GeometryDifferential(seed: seed)
            for step in 0..<steps {
                let op = diff.nextOp()
                if let failure = diff.apply(op) ?? diff.compareCheaply()
                    ?? ((step % 50 == 49 || step == steps - 1) ? diff.compareFully() : nil) {
                    return XCTFail("seed \(seed) step \(step) \(op): \(failure)")
                }
            }
        }
    }

    func testBatchInsertDeduplicatesAndMatchesSingleInserts() throws {
        var tree = RowGeometry(reserving: 256)
        var rows = makeRows(keysFrom: 0, count: 96, height: 27)
        tree.replaceAll(rows); tree.removeRange(6..<49); rows.removeSubrange(6..<49)
        let retained = tree
        for i in 0..<80 {
            let index = (i * 37) % (rows.count + 7) - 3
            let row = RowSpec(key: RowKey(Int64(1000 + i)), heightPx: Px(i % 31), order: HistoryOrder(major: Int64(i)))
            var added: [RowKey] = []
            XCTAssertEqual(tree.insert([rows[0], row, row, rows[1]], at: index) { added.append($0.key) }, 1)
            XCTAssertEqual(added, [row.key])
            rows.insert(row, at: min(rows.count, max(0, index)))
        }
        try assertRows(rows, in: tree)
        XCTAssertEqual(retained.count, 53)
        XCTAssertEqual(tree.insert([rows[0], rows[1]], at: 0) { _ in XCTFail() }, 0)

        var bulk = RowGeometry()
        let initial = makeRows(keysFrom: 0, count: 47, height: 60)
        bulk.replaceAll(initial); bulk.removeRange(8..<39)
        let snapshot = bulk
        var reference = bulk
        for (start, length) in [(7, 17), (0, 29), (62, 128), (45, 300)] {
            let batch = (0..<length).map { RowSpec(key: RowKey(Int64(500 + start * 1000 + $0)), heightPx: Px($0 % 73), order: HistoryOrder(major: Int64($0))) }
            var accepted: [RowKey] = []
            XCTAssertEqual(bulk.insert([initial[0]] + batch + batch.reversed(), at: start) { accepted.append($0.key) }, length)
            XCTAssertEqual(accepted, batch.map(\.key))
            for (index, row) in batch.enumerated() { reference.insert([row], at: start + index) }
            XCTAssertEqual(allHits(bulk), allHits(reference))
        }
        XCTAssertEqual(snapshot.count, 16)
    }

    func testRemoveRangeSplicesAndSlotRecyclingPreserveRanksOffsetsAndSnapshots() throws {
        let small = (0..<32).map { RowSpec(key: RowKey(Int64($0)), heightPx: $0.isMultiple(of: 5) ? RowSpec.maxHeightPx : Px($0 % 3), order: HistoryOrder(major: Int64($0))) }
        var original = RowGeometry()
        original.replaceAll(small)
        for lower in 0..<(small.count - 1) {
            for upper in (lower + 2)...small.count {
                var tree = original
                tree.removeRange(lower..<upper)
                try assertRows(Array(small[..<lower]) + small[upper...], in: tree)
                for row in small[lower..<upper] { XCTAssertFalse(tree.contains(row.key)) }
            }
        }
        XCTAssertEqual(original.totalPx, small.reduce(0) { $0 + $1.heightPx })

        let uneven = (0..<128).map { RowSpec(key: RowKey(Int64($0)), heightPx: $0.isMultiple(of: 7) ? RowSpec.maxHeightPx : Px($0 % 5), order: HistoryOrder(major: Int64($0))) }
        for gap in [0..<1, 0..<93, 1..<127, 19..<20, 31..<96, 123..<128, 0..<128] {
            var tree = RowGeometry(reserving: uneven.count)
            tree.replaceAll(uneven); tree.removeRange(gap)
            let remaining = tree
            XCTAssertEqual(tree.insert(uneven[gap], at: gap.lowerBound), gap.count)
            let top = try assertRows(uneven, in: tree, checksPixelLookup: true)
            XCTAssertEqual(remaining.totalPx, top - uneven[gap].reduce(0) { $0 + $1.heightPx })
        }

        var recycled = RowGeometry(reserving: 127)
        for pass in 0..<3 {
            let batch = (0..<127).map { RowSpec(key: RowKey(Int64($0)), heightPx: Px(($0 * 19 + pass) % 47), order: HistoryOrder(major: Int64($0))) }
            recycled.removeRange(0..<recycled.count)
            XCTAssertEqual(recycled.insert(batch, at: 0), batch.count)
            let snapshot = recycled
            for row in batch.reversed() { _ = recycled.replaceHeight(row.key, row.heightPx + 1) }
            try assertRows(batch.map { RowSpec(key: $0.key, heightPx: $0.heightPx + 1, order: $0.order) }, in: recycled, checksPixelLookup: true)
            XCTAssertEqual(snapshot.totalPx, batch.reduce(0) { $0 + $1.heightPx })
        }

        var frag = RowGeometry(reserving: 200)
        frag.insert(makeRows(keysFrom: 0, count: 200, height: 20), at: 0)
        frag.removeRange(20..<55)
        let snap = frag, hit = try XCTUnwrap(snap.hit(RowKey(100)))
        let replacement = makeRows(keysFrom: 70, count: 50, height: 30)
        frag.replaceAll(replacement + replacement)
        XCTAssertEqual(frag.count, 50)
        XCTAssertEqual(frag.next(after: hit)?.topPx, 930)
        XCTAssertEqual(snap.next(after: hit)?.index, 66)
        frag.replaceAll([])
        XCTAssertNil(frag.hit(hit.key))
        XCTAssertEqual(frag.totalPx, 0)
    }

    func testZeroHeightEdgesAndScanLimits() throws {
        var empty = RowGeometry()
        XCTAssertNil(empty.row(at: 0)); XCTAssertNil(empty.first()); XCTAssertNil(empty.last()); XCTAssertEqual(empty.totalPx, 0)
        empty.removeRange(0..<3); XCTAssertEqual(empty.count, 0)

        var geometry = RowGeometry()
        var specs: [RowSpec] = []
        for i in 0..<24 {
            var flags: RowFlags = []
            if i < 4 || i == 10 { flags.insert(.readingExcluded) }
            if i >= 20 { flags.insert(.sponsored) }
            specs.append(RowSpec(key: RowKey(Int64(i)), heightPx: (i == 0 || i == 4 || i == 11 || i == 23) ? 0 : 20 + Px(i), flags: flags, order: HistoryOrder(major: Int64(i))))
        }
        geometry.replaceAll(specs)
        let zeroKeys = Set(specs.filter { $0.heightPx == 0 }.map(\.key))
        for y in (-2)...(geometry.totalPx + 2) {
            if let hit = geometry.row(at: y) {
                XCTAssertFalse(zeroKeys.contains(hit.key))
                XCTAssertTrue(hit.topPx <= y && y < hit.bottomPx)
            } else {
                XCTAssertTrue(y < 0 || y >= geometry.totalPx)
            }
        }
        XCTAssertNil(geometry.firstReadingAnchor(atOrBelow: -10, scanLimit: 0))
        XCTAssertNil(geometry.firstReadingAnchor(atOrBelow: -10, scanLimit: 5))
        XCTAssertEqual(geometry.firstReadingAnchor(atOrBelow: -10, scanLimit: 6)?.key, RowKey(5))
        XCTAssertEqual(geometry.firstReadingAnchor(atOrBelow: try XCTUnwrap(geometry.topPx(of: RowKey(10))), scanLimit: 3)?.key, RowKey(12))
        XCTAssertNil(geometry.firstReadingAnchor(atOrBelow: geometry.totalPx, scanLimit: 64))
        XCTAssertNil(geometry.lastPinTarget(scanLimit: 0))
        XCTAssertNil(geometry.lastPinTarget(scanLimit: 4))
        XCTAssertEqual(geometry.lastPinTarget(scanLimit: 5)?.key, RowKey(19))
        XCTAssertNil(geometry.next(after: geometry.last()!))
        XCTAssertNil(geometry.previous(before: geometry.first()!))

        let snap = geometry
        geometry.setFlags(RowKey(5), .sponsored)
        XCTAssertEqual(snap.hit(RowKey(5))?.flags, [])
        XCTAssertEqual(geometry.hit(RowKey(5))?.flags, .sponsored)
        let beforeRemove = try XCTUnwrap(geometry.hit(RowKey(12)))
        XCTAssertEqual(geometry.remove(RowKey(12)), beforeRemove)
        XCTAssertNil(geometry.hit(RowKey(12)))
        XCTAssertEqual(snap.hit(RowKey(12)), beforeRemove)
    }

    func testLowerBoundFindsTheFirstRowAtOrAfterAnOrder() {
        var geometry = RowGeometry()
        let orders: [(Int64, Int32)] = [(10, 0), (20, 0), (20, 1), (20, 1), (30, 0), (40, 0), (40, 2), (50, 0)]
        geometry.insert(orders.enumerated().map { RowSpec(key: RowKey(Int64($0)), heightPx: 10, order: HistoryOrder(major: $1.0, minor: $1.1)) }, at: 0)
        for (major, minor, expected): (Int64, Int32, Int?) in [(0, 0, 0), (10, 0, 0), (10, 1, 1), (15, 0, 1), (20, 1, 2), (31, 0, 5), (40, 1, 6), (50, 0, 7), (51, 0, nil)] {
            XCTAssertEqual(geometry.lowerBound(order: HistoryOrder(major: major, minor: minor))?.index, expected)
        }
        XCTAssertNil(RowGeometry().lowerBound(order: HistoryOrder(major: 0)))
        var big = RowGeometry()
        big.insert((0..<5_000).map { RowSpec(key: RowKey(Int64($0)), heightPx: 7, order: HistoryOrder(major: Int64($0 / 3))) }, at: 0)
        for probe in stride(from: -2, through: 1_670, by: 37) {
            XCTAssertEqual(big.lowerBound(order: HistoryOrder(major: Int64(probe)))?.index, probe <= 0 ? 0 : (probe > 1_666 ? nil : probe * 3))
        }
    }

    func testRescaleAndHeightClamping() throws {
        let one = PixelScale(factor: 1), three = PixelScale(factor: 3)
        var geometry = RowGeometry(), reference = ReferenceGeometry()
        let heights: [Px] = [0, 1, 2, 3, 5, 7, 100, 101, 333, RowSpec.maxHeightPx]
        let specs = heights.enumerated().map { RowSpec(key: RowKey(Int64($0)), heightPx: $1, order: HistoryOrder(major: Int64($0))) }
        geometry.insert(specs, at: 0); reference.insert(specs, at: 0)
        let snap = geometry
        geometry.rescale(from: .two, to: one); reference.rescale(from: .two, to: one)
        XCTAssertEqual(geometry.totalPx, reference.totalPx)
        XCTAssertEqual(snap.heightPx(of: RowKey(8)), 333)
        XCTAssertEqual((0..<9).map { geometry.heightPx(of: RowKey(Int64($0))) }, [0, 1, 1, 2, 3, 4, 50, 51, 167])
        geometry.rescale(from: one, to: three); reference.rescale(from: one, to: three)
        XCTAssertEqual(geometry.heightPx(of: RowKey(9)), RowSpec.maxHeightPx)
        XCTAssertEqual(geometry.totalPx, reference.totalPx)
        geometry.rescale(from: three, to: .two); reference.rescale(from: three, to: .two)
        XCTAssertEqual(geometry.totalPx, reference.totalPx)
        for (from, val, to, exp): (PixelScale, Px, PixelScale, Px) in [(.two, 3, one, 2), (.two, -3, one, -2), (.two, 5, three, 8), (three, 4, one, 1), (three, 5, one, 2)] {
            XCTAssertEqual(from.rescale(val, to: to), exp)
        }
        _ = geometry.replaceHeight(RowKey(0), .max); reference.setHeight(RowKey(0), .max)
        XCTAssertEqual(geometry.heightPx(of: RowKey(0)), RowSpec.maxHeightPx)
        XCTAssertEqual(geometry.totalPx, reference.totalPx)
    }

    func testResizeClampAndCopyOnWrite() {
        var geometry = uniformGeometry(count: 400, height: 80)
        _ = geometry.replaceHeight(RowKey(2), 0)
        _ = geometry.replaceHeight(RowKey(3), RowSpec.maxHeightPx)
        let unchanged = geometry
        for (key, h): (Int64, Px) in [(1, 80), (2, -1), (3, .max), (400, 10)] { _ = geometry.replaceHeight(RowKey(key), h) }
        XCTAssertEqual(geometry.totalPx, unchanged.totalPx)
        moveRow(&geometry, RowKey(90), toIndex: 320)
        geometry.removeRange(40..<80)
        geometry.insert(makeRows(keysFrom: 500, count: 40, height: 80), at: 150)
        let snapshot = geometry
        var top: Px = 0
        for (index, row) in allHits(geometry).enumerated() {
            let height: Px = index.isMultiple(of: 3) ? 0 : Px(200 + index)
            _ = geometry.replaceHeight(row.key, height)
            XCTAssertEqual(geometry.topPx(of: row.key), top)
            top += height
        }
        XCTAssertEqual(geometry.totalPx, top)
        XCTAssertEqual(snapshot.totalPx, unchanged.totalPx)
    }

    func testStaleEditedAndForeignHitsFollowCurrentGeometry() {
        var geometry = uniformGeometry(count: 10, height: 100)
        let hit = geometry.hit(RowKey(5))!
        _ = geometry.replaceHeight(RowKey(2), 300)
        XCTAssertEqual(neighbours(geometry, hit), [[6, 6, 800], [4, 4, 600]])
        _ = geometry.remove(RowKey(0))
        XCTAssertEqual(neighbours(geometry, hit), [[6, 5, 700], [4, 3, 500]])
        moveRow(&geometry, RowKey(9), toIndex: 0)
        XCTAssertEqual(neighbours(geometry, hit), [[6, 6, 800], [4, 4, 600]])
        let handMade = RowHit(key: RowKey(5), index: 0, topPx: -7, heightPx: 0, flags: [], order: HistoryOrder(major: 0))
        XCTAssertEqual(neighbours(geometry, handMade), [[6, 6, 800], [4, 4, 600]])
        let fresh = geometry.hit(RowKey(5))!
        let kept = geometry
        _ = geometry.replaceHeight(RowKey(1), 1_000)
        XCTAssertEqual(kept.next(after: fresh)?.topPx, 800)
        XCTAssertEqual(geometry.next(after: fresh)?.topPx, 1_700)
        geometry.rename(RowKey(5), to: RowKey(55))
        XCTAssertNil(geometry.next(after: fresh))
        XCTAssertNil(geometry.previous(before: fresh))
        XCTAssertEqual(geometry.next(after: geometry.hit(RowKey(55))!)?.key, RowKey(6))

        let plain = uniformGeometry(count: 10, height: 100), baseHit = plain.hit(RowKey(5))!
        var edited: [(RowHit, [[Int64]])] = []
        var shifted = baseHit; shifted.topPx -= 30; edited.append((shifted, [[6, 6, 600], [4, 4, 400]]))
        var reindexed = baseHit; reindexed.index = 2; edited.append((reindexed, [[6, 6, 600], [4, 4, 400]]))
        var rekeyed = baseHit; rekeyed.key = RowKey(8); edited.append((rekeyed, [[9, 9, 900], [7, 7, 700]]))
        var regrown = baseHit; regrown.heightPx = 40; regrown.flags = [.sponsored]; edited.append((regrown, [[6, 6, 600], [4, 4, 400]]))
        for (h, expected) in edited { XCTAssertEqual(neighbours(plain, h), expected) }

        var left = plain, right = plain
        _ = left.replaceHeight(RowKey(1), 500); _ = right.replaceHeight(RowKey(2), 50)
        XCTAssertEqual(neighbours(right, left.hit(RowKey(5))!), [[6, 6, 550], [4, 4, 350]])
        XCTAssertEqual(neighbours(left, right.hit(RowKey(5))!), [[6, 6, 1_000], [4, 4, 800]])
        XCTAssertEqual(neighbours(uniformGeometry(count: 10, height: 300), baseHit), [[6, 6, 1_800], [4, 4, 1_200]])
    }
}

func makeRows(keysFrom first: Int64, count: Int, height: Px) -> [RowSpec] {
    (0..<count).map { RowSpec(key: RowKey(first + Int64($0)), heightPx: height, order: HistoryOrder(major: first + Int64($0))) }
}

func environmentInt(_ name: String) -> Int? {
    ProcessInfo.processInfo.environment[name].flatMap(Int.init)
}
