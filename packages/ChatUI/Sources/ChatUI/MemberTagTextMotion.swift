import Cocoa
import CoreText
import TGUIKit

final class MemberTagTextMotion {
    private struct Glyph {
        let frame: CGRect
        let center: CGPoint
        let start: CFTimeInterval
    }

    private static let duration: CFTimeInterval = 0.26
    private static let stagger: CFTimeInterval = 0.025

    private let overlay = SimpleLayer()
    private weak var source: CALayer?
    private var starts: [CFTimeInterval?] = []
    private var glyphs: [Glyph] = []
    private var animator: ConstantDisplayLinkAnimator?
    private var time: CFTimeInterval = 0

    init() {
        overlay.onDraw = { [weak self] _, context in
            self?.draw(in: context)
        }
    }

    deinit {
        stop()
    }

    func update(_ layout: TextViewLayout, previousText: String?, source: CALayer, animated: Bool) {
        let now = CACurrentMediaTime()
        let previous = Array(previousText ?? "")
        let current = Array(layout.attributedString.string)
        if previous != current {
            guard animated else {
                stop()
                return
            }
            let prefix = zip(previous, current).prefix { $0.0 == $0.1 }.count
            let suffix = zip(previous.dropFirst(prefix).reversed(), current.dropFirst(prefix).reversed()).prefix { $0.0 == $0.1 }.count
            let previousStarts = starts.count == previous.count ? starts : Array(repeating: nil, count: previous.count)
            let prefixStarts = previousStarts.prefix(prefix)
            var start = max(now, (prefixStarts.compactMap { $0 }.last ?? now - Self.stagger) + Self.stagger)
            starts = Array(prefixStarts)
            for character in current[prefix ..< current.count - suffix] {
                starts.append(character.isWhitespace ? nil : start)
                if !character.isWhitespace {
                    start += Self.stagger
                }
            }
            starts.append(contentsOf: previousStarts.suffix(suffix))
        }

        guard starts.count == current.count, let parent = source.superlayer, let line = layout.lines.first else { return }
        let bounds = source.bounds
        let penOffset = CGFloat(CTLineGetPenOffsetForFlush(line.line, line.penFlush, Double(layout.layoutSize.width)))
        let scale = max(1, source.contentsScale)
        let runs = CTLineGetGlyphRuns(line.line) as! [CTRun]
        var location = 0
        glyphs = zip(current, starts).compactMap { character, start in
            let length = String(character).utf16.count
            let range = NSRange(location: location, length: length)
            location += length

            guard let start, now < start + Self.duration,
                  let rect = layout.rects(range).first?.0, rect.width > 0 else { return nil }
            let lower = rect.minX + penOffset
            let upper = rect.maxX + penOffset
            let left = lower <= 0 ? bounds.minX : (lower * scale).rounded() / scale
            let right = upper >= layout.layoutSize.width - 1 ? bounds.maxX : (upper * scale).rounded() / scale
            let frame = CGRect(x: left, y: bounds.minY, width: right - left, height: bounds.height).intersection(bounds)
            guard !frame.isEmpty else { return nil }
            let ink = Self.inkBounds(in: runs, range: range)
            let center = ink.isEmpty
                ? CGPoint(x: rect.midX + penOffset, y: rect.midY)
                : CGPoint(x: line.frame.minX + penOffset + ink.midX, y: line.frame.minY - ink.midY)
            return Glyph(frame: frame, center: center, start: start)
        }

        guard !glyphs.isEmpty else {
            stop()
            return
        }
        if self.source !== source {
            self.source?.isHidden = false
            self.source = source
        }
        overlay.contentsScale = source.contentsScale
        overlay.bounds = bounds
        overlay.anchorPoint = source.anchorPoint
        overlay.position = source.position
        if overlay.superlayer !== parent {
            parent.insertSublayer(overlay, above: source)
        }
        source.isHidden = true

        if animator == nil {
            animator = ConstantDisplayLinkAnimator(update: { [weak self] in
                self?.advance(to: CACurrentMediaTime())
            })
            animator?.isPaused = false
        }
        advance(to: now)
    }

    private static func inkBounds(in runs: [CTRun], range: NSRange) -> CGRect {
        var bounds = CGRect.null
        for run in runs {
            for index in 0 ..< CTRunGetGlyphCount(run) {
                var stringIndex: CFIndex = 0
                let glyphRange = CFRange(location: index, length: 1)
                CTRunGetStringIndices(run, glyphRange, &stringIndex)
                if NSLocationInRange(stringIndex, range) {
                    bounds = bounds.union(CTRunGetImageBounds(run, nil, glyphRange))
                }
            }
        }
        return bounds
    }

    private func advance(to time: CFTimeInterval) {
        self.time = time
        glyphs.removeAll { time >= $0.start + Self.duration }
        if glyphs.isEmpty {
            stop()
        } else {
            overlay.setNeedsDisplay()
        }
    }

    private func stop() {
        animator?.invalidate()
        animator = nil
        overlay.removeFromSuperlayer()
        source?.isHidden = false
        source = nil
        starts.removeAll()
        glyphs.removeAll()
    }

    private func draw(in context: CGContext) {
        guard let source else { return }
        context.saveGState()
        source.draw(in: context)
        context.restoreGState()

        for glyph in glyphs {
            context.clear(glyph.frame)
        }
        for glyph in glyphs where time > glyph.start {
            let progress = min(1, (time - glyph.start) / Self.duration)
            let remaining = CGFloat(pow(1 - progress, 3))
            let scale = 1 - 0.32 * remaining
            context.saveGState()
            context.setAlpha(min(1, CGFloat(progress) * 1.6))
            context.translateBy(x: glyph.center.x, y: glyph.center.y)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -glyph.center.x, y: -glyph.center.y)
            context.clip(to: glyph.frame)
            source.draw(in: context)
            context.restoreGState()
        }
    }
}
