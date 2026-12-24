#if !canImport(CoreText)
import Foundation
import LoomCore

struct InstantPageLineRun {
    fileprivate(set) var glyphs: [LoomClusterLine.Glyphs]

    var isRightToLeft: Bool { glyphs[0].isRightToLeft }
    var stringRange: NSRange { glyphs.dropFirst().reduce(glyphs[0].range) { NSUnionRange($0, $1.range) } }
    var glyphBounds: [(index: Int, bounds: CGRect)] {
        glyphs.map { glyph in
            let font = glyph.style.font
            return (glyph.range.location, CGRect(x: glyph.x, y: font.descender, width: glyph.advance, height: font.ascender - font.descender))
        }
    }

    fileprivate func continues(with glyph: LoomClusterLine.Glyphs) -> Bool {
        guard let last = glyphs.last else { return false }
        return last.isRightToLeft == glyph.isRightToLeft && last.style.font === glyph.style.font && last.style.color == glyph.style.color
            && last.style.attachment == nil && glyph.style.attachment == nil
    }
}

extension LoomClusterLine {
    var width: CGFloat { metrics.width }
    var runs: [InstantPageLineRun] {
        glyphs.lazy.filter { !$0.isToken }.reduce(into: []) { runs, glyph in
            if runs.last?.continues(with: glyph) == true {
                runs[runs.count - 1].glyphs.append(glyph)
            } else {
                runs.append(InstantPageLineRun(glyphs: [glyph]))
            }
        }
    }

    func offset(at index: Int) -> CGFloat { caret(at: index).primary }
}

extension LoomClusterBreaker {
    func lineBreak(from start: Int, width: CGFloat) -> Int { suggestedCount(at: start, width: width) }
    func clusterBreak(from start: Int, width: CGFloat) -> Int { clusterEnd(at: start, width: width) - start + 1 }
    func line(_ range: NSRange) -> LoomClusterLine { line(at: range.location, count: range.length) }
}

extension LoomFont {
    func scriptMetrics(of text: String, range: NSRange) -> (ascent: CGFloat, descent: CGFloat) { (ascender, -descender) }
}
#else
import PlatformTextMac
#endif
