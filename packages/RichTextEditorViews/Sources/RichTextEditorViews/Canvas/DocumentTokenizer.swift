import Foundation
import LoomCore
import PlatformServices

@available(macOS 12, *)
final class DocumentTokenizer {
    private unowned let canvas: DocumentEditor
    var system = LoomSystem.current
    init(canvas: DocumentEditor) { self.canvas = canvas }

    func wordBoundary(fromGlobal pos0: Int, forward fwd: Bool) -> Int {
        wordBoundary(from: canvas.clampGlobal(pos0), forward: fwd)
    }

    func lineBoundary(fromGlobal pos0: Int, forward fwd: Bool) -> Int {
        let pos = canvas.clampGlobal(pos0)
        guard let (region, local) = canvas.leafRegion(containingGlobal: pos) else {
            return boundaryOutsideText(from: pos, forward: fwd)
        }
        let offset = region.layout.visualLineBoundary(atOffset: local, forward: fwd)
        let boundary = region.globalStart + offset
        return offset < region.length ? region.characterRange(at: boundary).location : boundary
    }

    func wordRange(atGlobal pos: Int) -> (Int, Int)? {
        enclosingWord(at: canvas.clampGlobal(pos))
    }

    func paragraphRange(atGlobal pos: Int) -> (Int, Int)? {
        canvas.leafRegion(containingGlobal: canvas.clampGlobal(pos)).map { ($0.region.globalStart, $0.region.globalStart + $0.region.length) }
    }

    private func wordBoundary(from pos: Int, forward fwd: Bool) -> Int {
        guard let (r, local) = canvas.leafRegion(containingGlobal: pos) else {
            return boundaryOutsideText(from: pos, forward: fwd)
        }
        let s = r.layout.attributedString.string as NSString
        if fwd, system == .windows {
            guard local < r.length else { return canvas.nextTextPosition(after: pos) }
            return r.globalStart + LoomTextEdit(r.layout.attributedString.string, multiline: true).dictionaryWord(from: local, forward: true, on: system)
        }
        let ranges = s.wordRanges(in: NSRange(location: 0, length: s.length))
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
        return s.wordRanges(in: NSRange(location: 0, length: s.length)).first { local >= $0.location && local <= $0.location + $0.length }
            .map { (r.globalStart + $0.location, r.globalStart + $0.location + $0.length) }
    }

    private func boundaryOutsideText(from pos: Int, forward fwd: Bool) -> Int {
        guard canvas.isGapPosition(pos) else { return canvas.snapToRenderable(pos, forward: fwd) }
        return fwd ? canvas.nextTextPosition(after: pos) : canvas.prevTextPosition(before: pos)
    }
}
