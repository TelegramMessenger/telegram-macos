//
//  Created by Mike Griebling on 2022-12-31.
//  Translated from an Objective-C implementation by Kostub Deshmukh.
//
//  This software may be modified and distributed under the terms of the
//  MIT license. See the LICENSE file for details.
//

import Foundation
import PlatformServices

private extension CGPoint {
    func offset(by position: CGPoint, x: CGFloat = 0, y: CGFloat = 0) -> CGPoint {
        CGPoint(x: self.x + position.x + x, y: self.y + position.y + y)
    }
}

class MTDisplay {
    func appendMarks(to marks: inout [PlatformFormulaMark], origin: CGPoint, at position: CGPoint) {}

    /// The distance from the axis to the top of the display
    var ascent:CGFloat = 0
    /// The distance from the axis to the bottom of the display
    var descent:CGFloat = 0
    /// The width of the display
    var width:CGFloat = 0
    /// Position of the display with respect to the parent view or display.
    var position = CGPoint()
    /// The range of characters supported by this item
    var range:NSRange=NSMakeRange(0, 0)
    
}

class MTDisplayDS : MTDisplay {
    
    var shiftDown: CGFloat = 0

    override var ascent:CGFloat {
        set { super.ascent = newValue }
        get { super.ascent - self.shiftDown }
    }

    override var descent:CGFloat {
        set { super.descent = newValue }
        get { super.descent + self.shiftDown }
    }
    
}

class MTCTLineDisplay : MTDisplay {
    
    let text: String
    let advance: CGFloat
    private let fontSize: CGFloat

    init(text: String, position: CGPoint, range: NSRange, font: MTFont) {
        let metrics = font.metrics(of: text)
        self.advance = text.isEmpty ? 0 : metrics.advance
        self.text = text
        self.fontSize = font.fontSize
        super.init()
        self.position = position
        self.range = range
        // We can't use typographic bounds here as the ascent and descent returned are for the font and not for the line.
        // CRITICAL FIX for accented character clipping:
        // Use the MAXIMUM of typographic width and visual width to account for glyph overhang.
        // - Typographic width = advance width (how far the cursor moves)
        // - Visual width = actual glyph extent (right edge of glyph path bounds)
        // Some glyphs (especially italic/oblique accented characters) extend beyond their advance width.
        // Using max() ensures we account for overhang while maintaining proper spacing for normal glyphs.
        getBboxDetails(metrics.bounds, ascent: &ascent, descent: &descent)
        self.width = max(metrics.advance, NSMaxX(metrics.bounds))
    }
    
    override func appendMarks(to marks: inout [PlatformFormulaMark], origin: CGPoint, at position: CGPoint) {
        marks.append(.text(text, size: fontSize, at: position, origin: origin))
    }
    
}

// MARK: - MTMathListDisplay

/// An MTLine is a rendered form of MTMathList in one line.
class MTMathListDisplay : MTDisplay {

    fileprivate(set) var subDisplays = [MTDisplay]()
    
    init(withDisplays displays:[MTDisplay], range:NSRange) {
        super.init()
        self.subDisplays = displays
        self.range = range
        self.recomputeDimensions()
    }
  
    override func appendMarks(to marks: inout [PlatformFormulaMark], origin: CGPoint, at position: CGPoint) {
        let inner = origin.offset(by: position)
        for display in subDisplays {
            display.appendMarks(to: &marks, origin: inner, at: display.position)
        }
    }

    func recomputeDimensions() {
        var max_ascent:CGFloat = 0
        var max_descent:CGFloat = 0
        var max_width:CGFloat = 0
        for atom in self.subDisplays {
            let ascent = max(0, atom.position.y + atom.ascent);
            if (ascent > max_ascent) {
                max_ascent = ascent;
            }

            let descent = max(0, 0 - (atom.position.y - atom.descent));
            if (descent > max_descent) {
                max_descent = descent;
            }
            let width = atom.width + atom.position.x;
            if (width > max_width) {
                max_width = width;
            }
        }
        self.ascent = max_ascent;
        self.descent = max_descent;
        self.width = max_width;
    }
    
}

// MARK: - MTFractionDisplay

/// Rendering of an MTFraction as an MTDisplay
class MTFractionDisplay : MTDisplay {
    
    private let numerator: MTMathListDisplay
    private let denominator: MTMathListDisplay

    var numeratorUp: CGFloat = 0
    var denominatorDown: CGFloat = 0
    var linePosition:CGFloat=0
    var lineThickness:CGFloat=0
    
    init(withNumerator numerator: MTMathListDisplay, denominator: MTMathListDisplay, position: CGPoint, range: NSRange) {
        self.numerator = numerator
        self.denominator = denominator
        super.init()
        self.position = position;

        if range.length == 0 {
            // Create a dummy range with length 1 at the given location
            self.range = NSMakeRange(range.location, 1)
        } else {
            self.range = range;
            // Still assert for debugging if range length is something unexpected
            assert(self.range.length == 1, "Fraction range length not 1 - range (\(range.location), \(range.length)")
        }
    }

    override var ascent:CGFloat {
        set { super.ascent = newValue }
        get { numerator.ascent + self.numeratorUp }
    }

    override var descent:CGFloat {
        set { super.descent = newValue }
        get { denominator.descent + self.denominatorDown }
    }

    override var width:CGFloat {
        set { super.width = newValue }
        get { max(numerator.width, denominator.width) }
    }

    override func appendMarks(to marks: inout [PlatformFormulaMark], origin: CGPoint, at position: CGPoint) {
        let top = CGPoint(x: position.x + (width - numerator.width) / 2, y: position.y + numeratorUp)
        let bottom = CGPoint(x: position.x + (width - denominator.width) / 2, y: position.y - denominatorDown)
        numerator.appendMarks(to: &marks, origin: origin, at: top)
        denominator.appendMarks(to: &marks, origin: origin, at: bottom)
        if lineThickness > 0 {
            let start = origin.offset(by: position, y: linePosition)
            let end = origin.offset(by: position, x: width, y: linePosition)
            marks.append(.line(from: start, to: end, thickness: lineThickness, round: false))
        }
    }
}

// MARK: - MTRadicalDisplay

/// Rendering of an MTRadical as an MTDisplay
class MTRadicalDisplay : MTDisplay {
    
    private let radicand: MTMathListDisplay
    private let radicalGlyph: MTDisplay
    private(set) var degree: MTMathListDisplay?
    private var radicalShift: CGFloat = 0

    var topKern:CGFloat=0
    var lineThickness:CGFloat=0
    
    init(withRadicand radicand: MTMathListDisplay, glyph: MTDisplay, position: CGPoint, range: NSRange) {
        self.radicand = radicand
        radicalGlyph = glyph
        super.init()
        self.position = position
        self.range = range
    }

    func setDegree(_ degree:MTMathListDisplay, font: MTFont) {
        let kernBefore = font.radicalKernBeforeDegree
        let shift = kernBefore + degree.width + font.radicalKernAfterDegree
        let raise = font.radicalDegreeBottomRaisePercent * (ascent - descent)
        self.degree = degree
        radicalShift = max(0, shift)
        degree.position = CGPoint(x: position.x + (kernBefore - min(0, shift)), y: position.y + raise)
        width = radicalShift + radicalGlyph.width + radicand.width
    }

    override func appendMarks(to marks: inout [PlatformFormulaMark], origin: CGPoint, at position: CGPoint) {
        let content = CGPoint(x: position.x + radicalShift + radicalGlyph.width, y: position.y)
        radicand.appendMarks(to: &marks, origin: origin, at: content)
        if let degree {
            degree.appendMarks(to: &marks, origin: origin, at: degree.position)
        }
        radicalGlyph.appendMarks(to: &marks, origin: origin.offset(by: position, x: radicalShift), at: radicalGlyph.position)
        let lineStart = origin.offset(by: position, x: radicalShift + radicalGlyph.width, y: ascent - topKern - lineThickness / 2)
        let lineEnd = CGPoint(x: lineStart.x + radicand.width, y: lineStart.y)
        marks.append(.line(from: lineStart, to: lineEnd, thickness: lineThickness, round: true))
    }
}

// MARK: - MTGlyphDisplay

/// Rendering a glyph as a display
class MTGlyphDisplay : MTDisplayDS {

    let glyph:UInt16
    private let fontSize: CGFloat
    /// Horizontal scale factor for stretching glyphs (1.0 = no scaling)
    var scaleX: CGFloat = 1.0

    init(withGlpyh glyph:UInt16, range:NSRange, font:MTFont) {
        self.fontSize = font.fontSize
        self.glyph = glyph
        super.init()
        self.range = range
    }

    override func appendMarks(to marks: inout [PlatformFormulaMark], origin: CGPoint, at position: CGPoint) {
        let point = origin.offset(by: position, y: -shiftDown)
        marks.append(.glyphs([glyph], offsets: [CGPoint()], size: fontSize, stretch: scaleX, at: point))
    }
}

// MARK: - MTGlyphConstructionDisplay

class MTGlyphConstructionDisplay:MTDisplayDS {
    let glyphs:[UInt16]
    let offsets:[CGFloat]
    private let fontSize: CGFloat
    
    init(withGlyphs glyphs:[UInt16], offsets:[CGFloat], font:MTFont) {
        assert(glyphs.count == offsets.count, "Glyphs and offsets need to match")
        self.glyphs = glyphs
        self.offsets = offsets
        self.fontSize = font.fontSize
    }
    
    override func appendMarks(to marks: inout [PlatformFormulaMark], origin: CGPoint, at position: CGPoint) {
        let point = origin.offset(by: position, y: -shiftDown)
        marks.append(.glyphs(glyphs, offsets: offsets.map { CGPoint(x: 0, y: $0) }, size: fontSize, stretch: 1, at: point))
    }
    
}

// MARK: - MTLargeOpLimitsDisplay

/// Rendering a large operator with limits as an MTDisplay
class MTLargeOpLimitsDisplay : MTDisplay {
    
    /** A display representing the upper limit of the large operator. Its position is relative
     to the parent is not treated as a sub-display.
     */
    var upperLimit:MTMathListDisplay?
    /** A display representing the lower limit of the large operator. Its position is relative
     to the parent is not treated as a sub-display.
     */
    var lowerLimit:MTMathListDisplay?
    
    var limitShift:CGFloat=0
    var upperLimitGap: CGFloat = 0
    var lowerLimitGap: CGFloat = 0
    var extraPadding:CGFloat=0

    var nucleus:MTDisplay?
    
    init(withNucleus nucleus:MTDisplay?, upperLimit:MTMathListDisplay?, lowerLimit:MTMathListDisplay?, limitShift:CGFloat, extraPadding:CGFloat) {
        super.init()
        self.upperLimit = upperLimit;
        self.lowerLimit = lowerLimit;
        self.nucleus = nucleus;
        
        var maxWidth = max(nucleus!.width, upperLimit?.width ?? 0)
        maxWidth = max(maxWidth, lowerLimit?.width ?? 0)
        
        self.limitShift = limitShift;
        self.upperLimitGap = 0;
        self.lowerLimitGap = 0;
        self.extraPadding = extraPadding;  // corresponds to \xi_13 in TeX
        self.width = maxWidth;
    }

    override var ascent:CGFloat {
        set { super.ascent = newValue }
        get {
            if self.upperLimit != nil {
                return nucleus!.ascent + extraPadding + self.upperLimit!.ascent + upperLimitGap + self.upperLimit!.descent
            } else {
                return nucleus!.ascent
            }
        }
    }

    override var descent:CGFloat {
        set { super.descent = newValue }
        get {
            if self.lowerLimit != nil {
                return nucleus!.descent + extraPadding + lowerLimitGap + self.lowerLimit!.descent + self.lowerLimit!.ascent;
            } else {
                return nucleus!.descent;
            }
        }
    }
    
    override func appendMarks(to marks: inout [PlatformFormulaMark], origin: CGPoint, at position: CGPoint) {
        guard let nucleus else { return }
        if let upperLimit {
            let top = CGPoint(x: position.x + limitShift + (width - upperLimit.width) / 2,
                              y: position.y + nucleus.ascent + upperLimitGap + upperLimit.descent)
            upperLimit.appendMarks(to: &marks, origin: origin, at: top)
        }
        if let lowerLimit {
            let bottom = CGPoint(x: position.x - limitShift + (width - lowerLimit.width) / 2,
                                 y: position.y - nucleus.descent - lowerLimitGap - lowerLimit.ascent)
            lowerLimit.appendMarks(to: &marks, origin: origin, at: bottom)
        }
        let center = CGPoint(x: position.x + (width - nucleus.width) / 2, y: position.y)
        nucleus.appendMarks(to: &marks, origin: origin, at: center)
    }
}

// MARK: - MTLineDisplay

/// Rendering of an list with an overline or underline
class MTLineDisplay : MTDisplay {
    
    let inner: MTMathListDisplay
    var lineShiftUp: CGFloat = 0
    var lineThickness: CGFloat = 0

    init(withInner inner: MTMathListDisplay, position: CGPoint, range: NSRange) {
        self.inner = inner
        super.init()
        self.position = position
        self.range = range
    }

    override func appendMarks(to marks: inout [PlatformFormulaMark], origin: CGPoint, at position: CGPoint) {
        inner.appendMarks(to: &marks, origin: origin, at: position)
        let start = origin.offset(by: position, y: lineShiftUp)
        let end = origin.offset(by: position, x: inner.width, y: lineShiftUp)
        marks.append(.line(from: start, to: end, thickness: lineThickness, round: false))
    }
}

final class MTBoxDisplay: MTLineDisplay {
    private let padding: CGFloat

    init(withInner inner: MTMathListDisplay, position: CGPoint, range: NSRange, padding: CGFloat, thickness: CGFloat) {
        self.padding = padding
        super.init(withInner: inner, position: position, range: range)
        lineThickness = thickness
        ascent = inner.ascent + padding + thickness
        descent = inner.descent + padding + thickness
        width = inner.width + 2 * (padding + thickness)
    }

    override func appendMarks(to marks: inout [PlatformFormulaMark], origin: CGPoint, at position: CGPoint) {
        let content = CGPoint(x: position.x + padding + lineThickness, y: position.y)
        inner.appendMarks(to: &marks, origin: origin, at: content)
        let half = lineThickness / 2
        let corners = [(half, half - descent), (width - half, half - descent), (width - half, ascent - half), (half, ascent - half)]
            .map { origin.offset(by: position, x: $0.0, y: $0.1) }
        for i in corners.indices {
            marks.append(.line(from: corners[i], to: corners[(i + 1) % corners.count], thickness: lineThickness, round: false))
        }
    }
}

// MARK: - MTAccentDisplay

/// Rendering an accent as a display
class MTAccentDisplay : MTDisplay {
    
    private let accentee: MTMathListDisplay
    private let accent: MTGlyphDisplay

    init(withAccent glyph: MTGlyphDisplay, accentee: MTMathListDisplay, range: NSRange) {
        self.accent = glyph
        self.accentee = accentee
        super.init()
        self.range = range
    }

    override func appendMarks(to marks: inout [PlatformFormulaMark], origin: CGPoint, at position: CGPoint) {
        accentee.appendMarks(to: &marks, origin: origin, at: position)
        accent.appendMarks(to: &marks, origin: origin.offset(by: position), at: accent.position)
    }
}
