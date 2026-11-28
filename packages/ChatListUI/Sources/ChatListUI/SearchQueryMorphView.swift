import Cocoa
import TGUIKit

final class SearchQueryMorphView: View {
    struct Style: Equatable {
        let font: NSFont
        let color: NSColor
    }

    private final class Glyph {
        let text: String
        let layer = SimpleLayer()
        var x: CGFloat = 0
        var width: CGFloat = 0

        init(text: String) {
            self.text = text
            self.layer.anchorPoint = NSMakePoint(0.5, 0.5)
        }
    }

    private struct Configuration: Equatable {
        let prefix: String
        let prefixStyle: Style
        let queryStyle: Style
        let scale: CGFloat
    }

    private static let padding: CGFloat = 2
    private static let inset: CGFloat = 6
    private static let duration: Double = 0.32

    private let prefixLayer = SimpleLayer()
    private let queryLayer = SimpleLayer()
    private let queryContent = SimpleLayer()
    private let fade = CAGradientLayer()
    private var glyphs: [Glyph] = []
    private var configuration: Configuration?
    private var descent: CGFloat = 0

    private(set) var query: String = ""
    private(set) var lineHeight: CGFloat = 0
    private(set) var prefixWidth: CGFloat = 0
    private(set) var queryWidth: CGFloat = 0

    var viewHeight: CGFloat {
        return lineHeight + SearchQueryMorphView.inset * 2
    }

    var contentWidth: CGFloat {
        return query.isEmpty ? prefixTextWidth : prefixWidth + queryWidth
    }

    private var prefixTextWidth: CGFloat = 0

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        layer?.masksToBounds = true
        layer?.addSublayer(prefixLayer)
        layer?.addSublayer(queryLayer)
        queryContent.anchorPoint = .zero
        queryLayer.addSublayer(queryContent)
        fade.startPoint = NSMakePoint(0, 0.5)
        fade.endPoint = NSMakePoint(1, 0.5)
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(prefix: String, prefixStyle: Style, query: String, queryStyle: Style, animated: Bool) {
        let configuration = Configuration(prefix: prefix, prefixStyle: prefixStyle, queryStyle: queryStyle, scale: System.backingScale)
        let animated = animated && self.configuration == configuration && window != nil

        let combined = NSMutableAttributedString()
        combined.append(.initialize(string: prefix, color: prefixStyle.color, font: prefixStyle.font))
        combined.append(.initialize(string: " ", color: prefixStyle.color, font: prefixStyle.font))
        let queryStart = combined.length
        combined.append(.initialize(string: query, color: queryStyle.color, font: queryStyle.font))
        let line = CTLineCreateWithAttributedString(combined)
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))

        if self.configuration != configuration {
            let (ascent, descent) = SearchQueryMorphView.metrics(prefixStyle.font, queryStyle.font)
            self.descent = ceil(descent)
            self.lineHeight = ceil(ascent) + self.descent
            for glyph in glyphs {
                glyph.layer.removeFromSuperlayer()
            }
            glyphs = []
            self.query = ""
            let prefixLine = CTLineCreateWithAttributedString(NSAttributedString.initialize(string: prefix, color: prefixStyle.color, font: prefixStyle.font))
            prefixTextWidth = ceil(CGFloat(CTLineGetTypographicBounds(prefixLine, nil, nil, nil)))
            prefixLayer.contents = SearchQueryMorphView.render(prefixLine, width: prefixTextWidth, height: lineHeight, descent: self.descent)
            self.configuration = configuration
        }

        prefixWidth = CTLineGetOffsetForStringIndex(line, queryStart, nil)
        queryWidth = ceil(max(0, lineWidth - prefixWidth))

        let clusters = SearchQueryMorphView.clusters(query, wholeRun: SearchQueryMorphView.isRightToLeft(line))
        let previous = glyphs
        var prefixCount = 0
        while prefixCount < previous.count, prefixCount < clusters.count, previous[prefixCount].text == clusters[prefixCount].text {
            prefixCount += 1
        }
        var suffixCount = 0
        while suffixCount < previous.count - prefixCount, suffixCount < clusters.count - prefixCount, previous[previous.count - 1 - suffixCount].text == clusters[clusters.count - 1 - suffixCount].text {
            suffixCount += 1
        }

        var updated: [Glyph] = []
        var inserted: [Glyph] = []
        for (index, cluster) in clusters.enumerated() {
            let glyph: Glyph
            if index < prefixCount {
                glyph = previous[index]
            } else if index >= clusters.count - suffixCount {
                glyph = previous[previous.count - (clusters.count - index)]
            } else {
                glyph = Glyph(text: cluster.text)
                let glyphLine = CTLineCreateWithAttributedString(NSAttributedString.initialize(string: cluster.text, color: queryStyle.color, font: queryStyle.font))
                let width = ceil(CGFloat(CTLineGetTypographicBounds(glyphLine, nil, nil, nil)))
                glyph.layer.contents = SearchQueryMorphView.render(glyphLine, width: width, height: lineHeight, descent: descent)
                glyph.layer.bounds = NSMakeRect(0, 0, width + SearchQueryMorphView.padding * 2, lineHeight)
                inserted.append(glyph)
            }
            let start = CTLineGetOffsetForStringIndex(line, queryStart + cluster.location, nil)
            let end = index + 1 < clusters.count ? CTLineGetOffsetForStringIndex(line, queryStart + clusters[index + 1].location, nil) : lineWidth
            glyph.x = start - prefixWidth
            glyph.width = max(0, end - start)
            updated.append(glyph)
        }
        let kept = Set(updated.map { ObjectIdentifier($0) })
        let removed = previous.filter { !kept.contains(ObjectIdentifier($0)) }
        let insertedIds = Set(inserted.map { ObjectIdentifier($0) })

        glyphs = updated
        self.query = query

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for glyph in updated {
            let position = NSMakePoint(glyph.x + glyph.width / 2, lineHeight / 2)
            if insertedIds.contains(ObjectIdentifier(glyph)) {
                glyph.layer.position = position
                queryContent.addSublayer(glyph.layer)
                if animated {
                    glyph.layer.animateAlpha(from: 0, to: 1, duration: 0.18, timingFunction: .easeOut)
                    glyph.layer.animateScale(from: 0.3, to: 1, duration: SearchQueryMorphView.duration, timingFunction: .spring)
                    glyph.layer.animatePosition(from: NSMakePoint(position.x, position.y + lineHeight * 0.35), to: position, duration: SearchQueryMorphView.duration, timingFunction: .spring)
                }
            } else {
                let from = glyph.layer.presentation()?.position ?? glyph.layer.position
                glyph.layer.position = position
                if animated, from != position {
                    glyph.layer.animatePosition(from: from, to: position, duration: SearchQueryMorphView.duration, timingFunction: .spring)
                }
            }
        }
        for glyph in removed {
            if animated {
                let current = glyph.layer.presentation()?.position ?? glyph.layer.position
                glyph.layer.removeAllAnimations()
                glyph.layer.position = current
                glyph.layer.animateScale(from: 1, to: 0.3, duration: 0.2, timingFunction: .easeIn, removeOnCompletion: false)
                glyph.layer.animatePosition(from: current, to: NSMakePoint(current.x, current.y - lineHeight * 0.25), duration: 0.2, timingFunction: .easeIn, removeOnCompletion: false)
                performSublayerRemoval(glyph.layer, animated: true, duration: 0.2, timingFunction: .easeIn)
            } else {
                glyph.layer.removeFromSuperlayer()
            }
        }
        CATransaction.commit()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        layoutContent(animated: false)
    }

    func layoutContent(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        prefixLayer.frame = NSMakeRect(-SearchQueryMorphView.padding, SearchQueryMorphView.inset, prefixTextWidth + SearchQueryMorphView.padding * 2, lineHeight)
        let available = max(0, frame.width - prefixWidth)
        let overflow = max(0, queryWidth - available)
        queryLayer.frame = NSMakeRect(prefixWidth, SearchQueryMorphView.inset, available, lineHeight)
        let contentFrame = NSMakeRect(-overflow, 0, max(queryWidth, available), lineHeight)
        let from = queryContent.presentation()?.position ?? queryContent.position
        queryContent.frame = contentFrame
        if animated, from != queryContent.position {
            queryContent.animatePosition(from: from, to: queryContent.position, duration: SearchQueryMorphView.duration, timingFunction: .spring)
        }
        if overflow > 0 {
            fade.frame = queryLayer.bounds
            let edge = min(0.4, 20 / max(available, 1))
            fade.locations = [0, NSNumber(value: Double(edge))]
            if queryLayer.mask == nil {
                queryLayer.mask = fade
            }
        } else if queryLayer.mask != nil {
            queryLayer.mask = nil
        }
        CATransaction.commit()
    }

    private static func metrics(_ fonts: NSFont...) -> (ascent: CGFloat, descent: CGFloat) {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        for font in fonts {
            let line = CTLineCreateWithAttributedString(NSAttributedString.initialize(string: "Ag", color: .black, font: font))
            var a: CGFloat = 0
            var d: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &a, &d, nil)
            ascent = max(ascent, a)
            descent = max(descent, d)
        }
        return (ascent, descent)
    }

    private static func render(_ line: CTLine, width: CGFloat, height: CGFloat, descent: CGFloat) -> CGImage? {
        let size = NSMakeSize(width + padding * 2, height)
        guard size.width > 0, size.height > 0 else {
            return nil
        }
        return generateImage(size, contextGenerator: { size, context in
            context.clear(NSMakeRect(0, 0, size.width, size.height))
            context.textMatrix = .identity
            context.textPosition = NSMakePoint(padding, descent)
            CTLineDraw(line, context)
        })
    }

    private static func clusters(_ text: String, wholeRun: Bool) -> [(text: String, location: CFIndex)] {
        if text.isEmpty {
            return []
        }
        if wholeRun {
            return [(text, 0)]
        }
        var result: [(text: String, location: CFIndex)] = []
        var location = 0
        for character in text {
            let value = String(character)
            result.append((value, location))
            location += value.utf16.count
        }
        return result
    }

    private static func isRightToLeft(_ line: CTLine) -> Bool {
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else {
            return true
        }
        return runs.contains(where: { CTRunGetStatus($0).contains(.rightToLeft) })
    }
}
