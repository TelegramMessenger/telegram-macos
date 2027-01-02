import Foundation

public struct EditorTextLine: Equatable {
    public let start: Int
    public let end: Int
    public let minY: CGFloat
    public let maxY: CGFloat

    public init(location: Int, length: Int, textLength: Int, minY: CGFloat, maxY: CGFloat) {
        start = max(0, min(textLength, location))
        end = max(start, min(textLength, start + length))
        self.minY = minY
        self.maxY = maxY
    }
}

public struct EditorLineBoundary {
    private let offset: Int
    private let textLength: Int
    private let forward: Bool
    private let caret: CGRect
    private var match: Int?

    public init(offset: Int, textLength: Int, forward: Bool, caret: CGRect) {
        self.offset = offset
        self.textLength = textLength
        self.forward = forward
        self.caret = caret
    }

    public mutating func visit(_ line: EditorTextLine) -> Bool {
        guard offset >= line.start, offset <= line.end else { return true }
        let boundary = forward ? line.end : line.start
        if overlapsCaret(minY: line.minY, maxY: line.maxY) {
            match = boundary
            return false
        }
        if match == nil { match = boundary }
        return true
    }

    public func resolve(caretAt: (Int) -> CGRect) -> Int {
        func onSameLine(_ offset: Int) -> Bool {
            let rect = caretAt(offset)
            return overlapsCaret(minY: NSMinY(rect), maxY: NSMaxY(rect))
        }
        let direction = forward ? 1 : -1
        var boundary = match ?? offset
        if match != nil, !onSameLine(boundary) {
            while boundary != offset {
                boundary -= direction
                if boundary == offset || onSameLine(boundary) { break }
            }
        } else {
            while forward ? boundary < textLength : boundary > 0, onSameLine(boundary + direction) {
                boundary += direction
            }
        }
        return boundary
    }

    private func overlapsCaret(minY: CGFloat, maxY: CGFloat) -> Bool {
        minY < NSMaxY(caret) - 0.5 && maxY > NSMinY(caret) + 0.5
    }
}

public struct EditorClosestOffset<Fragment> {
    private static var minimumLineHeight: CGFloat { 20 }
    private static var lineTolerance: CGFloat { 1 }
    private static var caretTolerance: CGFloat { 0.5 }
    private static var neighbours: Int { 4 }

    private struct Candidate {
        let line: EditorTextLine
        let fragment: Fragment
        let distance: CGFloat
    }

    private let point: CGPoint
    private var candidates: [Candidate] = []
    private var nearest = CGFloat.greatestFiniteMagnitude

    public init(to point: CGPoint) {
        self.point = point
    }

    public mutating func visit(_ line: EditorTextLine, _ fragment: Fragment) {
        let distance = Self.distance(from: point.y, minY: line.minY, maxY: max(line.maxY, line.minY + Self.minimumLineHeight))
        guard distance <= nearest + Self.lineTolerance else { return }
        if distance + Self.lineTolerance < nearest { candidates.removeAll(keepingCapacity: true) }
        nearest = min(nearest, distance)
        candidates.append(Candidate(line: line, fragment: fragment, distance: distance))
    }

    public func resolve(index: (Fragment) -> Int?, caretAt: (Int) -> CGRect) -> Int {
        var best = 0
        var bestDy = CGFloat.greatestFiniteMagnitude
        var bestDx = CGFloat.greatestFiniteMagnitude
        var evaluated: [Int] = []
        evaluated.reserveCapacity(16)
        func consider(_ offset: Int) {
            if evaluated.contains(offset) { return }
            evaluated.append(offset)
            let caret = caretAt(offset)
            let dy = Self.distance(from: point.y, minY: NSMinY(caret), maxY: NSMaxY(caret))
            let dx = abs(NSMidX(caret) - point.x)
            let sameLine = dy <= bestDy + Self.caretTolerance
            if dy < bestDy - Self.caretTolerance || sameLine && (dx < bestDx || dx == bestDx && offset < best) {
                bestDy = dy
                bestDx = dx
                best = offset
            }
        }
        for candidate in candidates where candidate.distance <= nearest + Self.lineTolerance {
            let line = candidate.line
            let center = index(candidate.fragment).map { max(line.start, min(line.end, $0)) } ?? line.end
            consider(line.start)
            if line.end > line.start { consider(line.end - 1) }
            consider(line.end)
            for offset in max(line.start, center - Self.neighbours)...min(line.end, center + Self.neighbours) { consider(offset) }
        }
        return best
    }

    private static func distance(from y: CGFloat, minY: CGFloat, maxY: CGFloat) -> CGFloat {
        y < minY ? minY - y : y > maxY ? y - maxY : 0
    }
}
