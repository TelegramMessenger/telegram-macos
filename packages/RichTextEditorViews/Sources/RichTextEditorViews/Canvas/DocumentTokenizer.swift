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
        guard let (region, local) = canvas.leafRegion(containingGlobal: canvas.clampGlobal(pos)) else { return nil }
        let text = region.layout.attributedString.string as NSString
        let words = text.wordRanges(in: NSRange(location: 0, length: text.length))
        guard let word = words.first(where: { local >= $0.location && local <= NSMaxRange($0) }) else { return nil }
        return (region.globalStart + word.location, region.globalStart + NSMaxRange(word))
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
        if fwd, let word = ranges.first(where: { NSMaxRange($0) > local }) {
            return r.globalStart + NSMaxRange(word)
        }
        if !fwd, let word = ranges.last(where: { $0.location < local }) {
            return r.globalStart + word.location
        }
        let edge = fwd ? r.globalStart + r.length : r.globalStart
        let next = fwd ? canvas.nextTextPosition(after: edge) : canvas.prevTextPosition(before: edge)
        if next == edge || canvas.isGapPosition(next) { return next }
        return wordBoundary(from: next, forward: fwd)
    }

    private func boundaryOutsideText(from pos: Int, forward fwd: Bool) -> Int {
        guard canvas.isGapPosition(pos) else { return canvas.snapToRenderable(pos, forward: fwd) }
        return fwd ? canvas.nextTextPosition(after: pos) : canvas.prevTextPosition(before: pos)
    }
}
