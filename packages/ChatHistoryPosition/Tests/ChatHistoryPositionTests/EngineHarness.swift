import XCTest
import ChatHistoryPosition

extension Snapshot {
    static func testSnapshot(time: Double = 1_000, offset: Px = 0) -> Snapshot {
        Snapshot(time: PositionTime(seconds: time), modelOffsetPx: offset, presentedOffsetPx: offset, top: nil, isVisible: true)
    }
}

extension PositionEngine {
    @discardableResult
    func openFixture(_ rows: [RowSpec], at placement: OpeningPlacement = .newest, window: WindowEdges = .whole,
                     initialLines: Lines? = nil, animated: Bool = true, snapshot: Snapshot = .testSnapshot()) -> Decision {
        let intent = Intent(id: mintIntentId(), kind: .open(Opening(placement: placement)))
        return apply(PositionTransaction(rows: .window(rows), window: window, lines: initialLines,
                                         intents: [intent], animated: animated, cause: .opening), snapshot: snapshot)
    }

    var rows: [RowHit] {
        var rows: [RowHit] = []
        _ = firstRow(inScreenRange: -offsetPx..<Px.max) { rows.append($0); return false }
        return rows
    }
}
