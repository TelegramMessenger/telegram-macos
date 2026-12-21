import Foundation

@available(macOS 12, *)
final class DocumentTokenizer: NSObject {
    private unowned let canvas: DocumentCanvasSession
    init(canvas: DocumentCanvasSession) { self.canvas = canvas; super.init() }

    func wordBoundary(fromGlobal pos0: Int, forward fwd: Bool) -> Int {
        wordBoundary(from: canvas.clampGlobal(pos0), forward: fwd)
    }

    func lineBoundary(fromGlobal pos0: Int, forward fwd: Bool) -> Int {
        let pos = canvas.clampGlobal(pos0)
        guard let (region, local) = canvas.leafRegion(containingGlobal: pos) else {
            return regionBoundary(from: pos, forward: fwd)
        }
        return region.globalStart + region.layout.visualLineBoundary(atOffset: local, forward: fwd)
    }

    func wordRange(atGlobal pos: Int) -> (Int, Int)? {
        enclosingWord(at: canvas.clampGlobal(pos))
    }

    func paragraphRange(atGlobal pos: Int) -> (Int, Int)? {
        enclosingRegion(at: canvas.clampGlobal(pos))
    }

    private func wordRanges(_ s: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        s.enumerateSubstrings(in: NSRange(location: 0, length: s.length), options: [.byWords, .substringNotRequired]) { _, r, _, _ in
            ranges.append(r)
        }
        return ranges
    }

    private func wordBoundary(from pos: Int, forward fwd: Bool) -> Int {
        guard let (r, local) = canvas.leafRegion(containingGlobal: pos) else {
            if canvas.isGapPosition(pos) {
                return fwd ? canvas.nextTextPosition(after: pos) : canvas.prevTextPosition(before: pos)
            }
            return canvas.snapToRenderable(pos, forward: fwd)
        }
        let s = r.layout.attributedString.string as NSString
        let ranges = wordRanges(s)
        if fwd {
            if let end = ranges.map({ $0.location + $0.length }).filter({ $0 > local }).min() {
                return r.globalStart + end
            }
            let regionEnd = r.globalStart + r.length
            let next = canvas.nextTextPosition(after: regionEnd)
            if next == regionEnd || canvas.isGapPosition(next) { return next }
            return wordBoundary(from: next, forward: true)
        } else {
            if let start = ranges.map({ $0.location }).filter({ $0 < local }).max() {
                return r.globalStart + start
            }
            let prev = canvas.prevTextPosition(before: r.globalStart)
            if prev == r.globalStart || canvas.isGapPosition(prev) { return prev }
            return wordBoundary(from: prev, forward: false)
        }
    }

    private func enclosingWord(at pos: Int) -> (Int, Int)? {
        guard let (r, local) = canvas.leafRegion(containingGlobal: pos) else { return nil }
        let s = r.layout.attributedString.string as NSString
        var result: (Int, Int)?
        s.enumerateSubstrings(in: NSRange(location: 0, length: s.length), options: [.byWords, .substringNotRequired]) { _, range, _, stop in
            if local >= range.location && local <= range.location + range.length {
                result = (r.globalStart + range.location, r.globalStart + range.location + range.length)
                stop.pointee = true
            }
        }
        return result
    }

    private func enclosingRegion(at pos: Int) -> (Int, Int)? {
        guard let (r, _) = canvas.leafRegion(containingGlobal: pos) else { return nil }
        return (r.globalStart, r.globalStart + r.length)
    }

    private func regionBoundary(from pos: Int, forward fwd: Bool) -> Int {
        guard let (lo, hi) = enclosingRegion(at: pos) else {
            if canvas.isGapPosition(pos) {
                return fwd ? canvas.nextTextPosition(after: pos) : canvas.prevTextPosition(before: pos)
            }
            return canvas.snapToRenderable(pos, forward: fwd)
        }
        if fwd { return pos < hi ? hi : canvas.nextTextPosition(after: hi) }
        return pos > lo ? lo : canvas.prevTextPosition(before: lo)
    }
}
