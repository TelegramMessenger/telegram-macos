import Foundation
import ChatHistoryPosition

public enum Expectations {
    public static let tolerancePt = 0.5 + 1e-6

    public static func still(_ result: RunResult, rows: [RowKey], frames: ClosedRange<Int>, tolerance: Double = tolerancePt) -> [String] {
        var failures: [String] = []
        for key in rows {
            guard let first = result.row(key, at: frames.lowerBound) else {
                failures.append("row \(key.raw) is not sampled at frame \(frames.lowerBound)")
                continue
            }
            for frame in frames {
                guard let row = result.row(key, at: frame) else { continue }
                if abs(row.presentedTopPt - first.presentedTopPt) > tolerance {
                    failures.append("row \(key.raw) moved \(row.presentedTopPt - first.presentedTopPt) pt by frame \(frame)")
                    break
                }
            }
        }
        return failures
    }

    public static func rigid(_ result: RunResult, rows: [RowKey], byPt: Double, from start: Int, settledBy: Int, tolerance: Double = tolerancePt) -> [String] {
        var failures: [String] = []
        for frame in start...settledBy {
            let moved = rows.compactMap { key in result.row(key, at: start).flatMap { a in result.row(key, at: frame).map { $0.presentedTopPt - a.presentedTopPt } } }
            guard let first = moved.first else { continue }
            if let off = moved.first(where: { abs($0 - first) > tolerance }) {
                failures.append("rows are not rigid at frame \(frame): \(first) against \(off) pt")
                break
            }
        }
        for key in rows {
            guard let d = result.displacement(key, frames: start...settledBy) else {
                failures.append("row \(key.raw) is not sampled at frames \(start) and \(settledBy)")
                continue
            }
            if abs(d - byPt) > tolerance {
                failures.append("row \(key.raw) moved \(d) pt, expected \(byPt) pt")
            }
        }
        return failures
    }

    public static func placed(_ result: RunResult, row key: RowKey, pointPt: Double = 0, linePt: Double, at frame: Int, tolerance: Double = tolerancePt) -> [String] {
        guard let row = result.row(key, at: frame) else { return ["row \(key.raw) is not sampled at frame \(frame)"] }
        let y = row.presentedTopPt + pointPt
        return abs(y - linePt) > tolerance ? ["row \(key.raw) point \(pointPt) is at \(y) pt, expected \(linePt) pt at frame \(frame)"] : []
    }

    public static func mode(_ result: RunResult, _ kind: ModeKind, at frame: Int) -> [String] {
        guard let mode = result.mode(at: frame) else { return ["no sample at frame \(frame)"] }
        return mode.kind == kind ? [] : ["mode at frame \(frame) is \(mode.kind), expected \(kind)"]
    }

    public static func ended(_ result: RunResult, _ id: IntentId, landed: Bool) -> [String] {
        let ends = result.navigationEnds.filter { $0.end.id == id }
        guard ends.count == 1 else { return ["navigation \(id.raw) ended \(ends.count) times"] }
        return ends[0].end.landed == landed ? [] : ["navigation \(id.raw) ended with landed \(ends[0].end.landed)"]
    }

    public static func highlightStarts(_ result: RunResult, atFrames frames: [Int]) -> [String] {
        let actual = result.highlightStarts.map { $0.frame }
        return actual == frames ? [] : ["highlight starts at frames \(actual), expected \(frames)"]
    }

    public static func goDownVisible(_ result: RunResult, _ visible: Bool, at frame: Int) -> [String] {
        guard let decision = result.decisions.last(where: { $0.frame <= frame }) else { return ["no decision by frame \(frame)"] }
        return decision.goDown.visible == visible ? [] : ["go-down visible \(decision.goDown.visible) at frame \(frame), expected \(visible)"]
    }

    public static func stack(_ result: RunResult, depth: Int, at frame: Int) -> [String] {
        guard let decision = result.decisions.last(where: { $0.frame <= frame }) else { return ["no decision by frame \(frame)"] }
        return decision.goDown.returnStackDepth == depth ? [] : ["return stack depth \(decision.goDown.returnStackDepth) at frame \(frame), expected \(depth)"]
    }

    public static func pageRequests(_ result: RunResult, _ expected: [String]) -> [String] {
        let actual = result.decisions.flatMap { $0.requests }.filter { $0.hasPrefix("loadPage") }
        return actual == expected ? [] : ["page requests \(actual), expected \(expected)"]
    }
}
