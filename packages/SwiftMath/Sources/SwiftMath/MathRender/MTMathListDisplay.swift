//
//  Created by Mike Griebling on 2022-12-31.
//  Translated from an Objective-C implementation by Kostub Deshmukh.
//
//  This software may be modified and distributed under the terms of the
//  MIT license. See the LICENSE file for details.
//

import Foundation
import PlatformServices

public class MTDisplay {
    func marks(at origin: CGPoint) -> [PlatformFormulaMark] { [] }

    func point(from origin: CGPoint, x: CGFloat = 0, y: CGFloat = 0) -> CGPoint {
        CGPoint(x: origin.x + self.position.x + x, y: origin.y + self.position.y + y)
    }

    /// The distance from the axis to the top of the display
    public var ascent:CGFloat = 0
    /// The distance from the axis to the bottom of the display
    public var descent:CGFloat = 0
    /// The width of the display
    public var width:CGFloat = 0
    /// Position of the display with respect to the parent view or display.
    var position = CGPoint()
    /// The range of characters supported by this item
    public var range:NSRange=NSMakeRange(0, 0)
    
}

class MTDisplayDS : MTDisplay {
    
    var shiftDown: CGFloat = 0
    
}

class MTCTLineDisplay : MTDisplay {
    
    let text: String
    private let fontSize: CGFloat

    fileprivate(set) var atoms = [MTMathAtom]()
    
    init(text: String, position:CGPoint, range:NSRange, font:MTFont, atoms:[MTMathAtom]) {
        self.text = text
        self.fontSize = font.fontSize
        super.init()
        self.position = position
        self.range = range
        self.atoms = atoms
        // We can't use typographic bounds here as the ascent and descent returned are for the font and not for the line.
        // CRITICAL FIX for accented character clipping:
        // Use the MAXIMUM of typographic width and visual width to account for glyph overhang.
        // - Typographic width = advance width (how far the cursor moves)
        // - Visual width = actual glyph extent (right edge of glyph path bounds)
        // Some glyphs (especially italic/oblique accented characters) extend beyond their advance width.
        // Using max() ensures we account for overhang while maintaining proper spacing for normal glyphs.
        let metrics = font.metrics(of: text)
        getBboxDetails(metrics.bounds, ascent: &ascent, descent: &descent)
        self.width = max(metrics.advance, NSMaxX(metrics.bounds))
    }
    
    override func marks(at origin: CGPoint) -> [PlatformFormulaMark] {
        [.text(self.text, size: self.fontSize, at: self.position, origin: origin)]
    }
    
}

// MARK: - MTMathListDisplay

/// An MTLine is a rendered form of MTMathList in one line.
public class MTMathListDisplay : MTDisplay {

    public fileprivate(set) var subDisplays = [MTDisplay]()
    
    init(withDisplays displays:[MTDisplay], range:NSRange) {
        super.init()
        self.subDisplays = displays
        self.range = range
        self.recomputeDimensions()
    }
  
    override func marks(at origin: CGPoint) -> [PlatformFormulaMark] {
        let inner = point(from: origin)
        return self.subDisplays.flatMap { $0.marks(at: inner) }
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
    
    fileprivate(set) var numerator:MTMathListDisplay?
    fileprivate(set) var denominator:MTMathListDisplay?
    
    var numeratorUp:CGFloat=0 { didSet { self.updateNumeratorPosition() } }
    var denominatorDown:CGFloat=0 { didSet { self.updateDenominatorPosition() } }
    var linePosition:CGFloat=0
    var lineThickness:CGFloat=0
    
    init(withNumerator numerator:MTMathListDisplay?, denominator:MTMathListDisplay?, position:CGPoint, range:NSRange) {
        super.init()
        self.numerator = numerator;
        self.denominator = denominator;
        self.position = position;

        // CRITICAL FIX: Handle invalid ranges gracefully
        // When table cells are typeset independently with maxWidth, atoms may have
        // ranges that are invalid in the cell's context (e.g., (0,0) or other issues)
        // Instead of crashing with assertion, normalize the range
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
        get { (numerator?.ascent ?? 0) + self.numeratorUp }
    }

    override var descent:CGFloat {
        set { super.descent = newValue }
        get { (denominator?.descent ?? 0) + self.denominatorDown }
    }

    override var width:CGFloat {
        set { super.width = newValue }
        get { max(numerator?.width ?? 0, denominator?.width ?? 0) }
    }

    func updateDenominatorPosition() {
        guard denominator != nil else { return }
        denominator!.position = CGPoint(x: self.position.x + (self.width - denominator!.width)/2, y: self.position.y - self.denominatorDown)
    }

    func updateNumeratorPosition() {
        guard numerator != nil else { return }
        numerator!.position = CGPoint(x: self.position.x + (self.width - numerator!.width)/2, y: self.position.y + self.numeratorUp)
    }

    override var position: CGPoint {
        set {
            super.position = newValue
            self.updateDenominatorPosition()
            self.updateNumeratorPosition()
        }
        get { super.position }
    }
    
    override func marks(at origin: CGPoint) -> [PlatformFormulaMark] {
        var marks = numerator?.marks(at: origin) ?? []
        marks += denominator?.marks(at: origin) ?? []
        if self.lineThickness > 0 {
            marks.append(.line(from: point(from: origin, y: self.linePosition), to: point(from: origin, x: self.width, y: self.linePosition), thickness: self.lineThickness, round: false))
        }
        return marks
    }
    
}

// MARK: - MTRadicalDisplay

/// Rendering of an MTRadical as an MTDisplay
class MTRadicalDisplay : MTDisplay {
    
    fileprivate(set) var radicand:MTMathListDisplay?
    fileprivate(set) var degree:MTMathListDisplay?
    
    override var position: CGPoint {
        set {
            super.position = newValue
            self.updateRadicandPosition()
        }
        get { super.position }
    }
    
    private var _radicalGlyph:MTDisplay?
    private var _radicalShift:CGFloat=0
    
    var topKern:CGFloat=0
    var lineThickness:CGFloat=0
    
    init(withRadicand radicand:MTMathListDisplay?, glyph:MTDisplay, position:CGPoint, range:NSRange) {
        super.init()
        self.radicand = radicand
        _radicalGlyph = glyph
        _radicalShift = 0

        self.position = position
        self.range = range
    }

    func setDegree(_ degree:MTMathListDisplay, fontMetrics:MTFontMathTable?) {
        // sets up the degree of the radical
        var kernBefore = fontMetrics!.radicalKernBeforeDegree;
        let kernAfter = fontMetrics!.radicalKernAfterDegree;
        let raise = fontMetrics!.radicalDegreeBottomRaisePercent * (self.ascent - self.descent);

        // The layout is:
        // kernBefore, raise, degree, kernAfter, radical
        self.degree = degree;

        // the radical is now shifted by kernBefore + degree.width + kernAfter
        _radicalShift = kernBefore + degree.width + kernAfter;
        if _radicalShift < 0 {
            // we can't have the radical shift backwards, so instead we increase the kernBefore such
            // that _radicalShift will be 0.
            kernBefore -= _radicalShift;
            _radicalShift = 0;
        }
        
        // Note: position of degree is relative to parent.
        degree.position = CGPoint(x: self.position.x + kernBefore, y: self.position.y + raise);
        // Update the width by the _radicalShift
        self.width = _radicalShift + _radicalGlyph!.width + self.radicand!.width;
        // update the position of the radicand
        self.updateRadicandPosition()
    }

    func updateRadicandPosition() {
        // The position of the radicand includes the position of the MTRadicalDisplay
        // This is to make the positioning of the radical consistent with fractions and
        // have the cursor position finding algorithm work correctly.
        // move the radicand by the width of the radical sign
        self.radicand!.position = CGPoint(x: self.position.x + _radicalShift + _radicalGlyph!.width, y: self.position.y);
    }

    override func marks(at origin: CGPoint) -> [PlatformFormulaMark] {
        var marks = self.radicand?.marks(at: origin) ?? []
        marks += self.degree?.marks(at: origin) ?? []
        marks += _radicalGlyph!.marks(at: point(from: origin, x: _radicalShift))
        let lineStart = point(from: origin, x: _radicalShift + _radicalGlyph!.width, y: self.ascent - topKern - self.lineThickness / 2)
        let lineEnd = CGPoint(x: lineStart.x + self.radicand!.width, y: lineStart.y)
        marks.append(.line(from: lineStart, to: lineEnd, thickness: self.lineThickness, round: true))
        return marks
    }
}

// MARK: - MTGlyphDisplay

/// Rendering a glyph as a display
class MTGlyphDisplay : MTDisplayDS {

    let glyph:UInt16
    let font:MTFont
    /// Horizontal scale factor for stretching glyphs (1.0 = no scaling)
    var scaleX: CGFloat = 1.0

    init(withGlpyh glyph:UInt16, range:NSRange, font:MTFont) {
        self.font = font
        self.glyph = glyph
        super.init()
        self.range = range
    }

    override func marks(at origin: CGPoint) -> [PlatformFormulaMark] {
        [.glyphs([self.glyph], offsets: [CGPoint()], size: self.font.fontSize, stretch: self.scaleX, at: point(from: origin, y: -self.shiftDown))]
    }

    override var ascent:CGFloat {
        set { super.ascent = newValue }
        get { super.ascent - self.shiftDown }
    }

    override var descent:CGFloat {
        set { super.descent = newValue }
        get { super.descent + self.shiftDown }
    }
}

// MARK: - MTGlyphConstructionDisplay

class MTGlyphConstructionDisplay:MTDisplayDS {
    let glyphs:[UInt16]
    let offsets:[CGFloat]
    let font:MTFont
    
    init(withGlyphs glyphs:[UInt16], offsets:[CGFloat], font:MTFont) {
        assert(glyphs.count == offsets.count, "Glyphs and offsets need to match")
        self.glyphs = glyphs
        self.offsets = offsets
        self.font = font
    }
    
    override func marks(at origin: CGPoint) -> [PlatformFormulaMark] {
        [.glyphs(self.glyphs, offsets: self.offsets.map { CGPoint(x: 0, y: $0) }, size: self.font.fontSize, stretch: 1, at: point(from: origin, y: -self.shiftDown))]
    }
    
    override var ascent:CGFloat {
        set { super.ascent = newValue }
        get { super.ascent - self.shiftDown }
    }

    override var descent:CGFloat {
        set { super.descent = newValue }
        get { super.descent + self.shiftDown }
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
    var upperLimitGap:CGFloat=0 { didSet { self.updateUpperLimitPosition() } }
    var lowerLimitGap:CGFloat=0 { didSet { self.updateLowerLimitPosition() } }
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
    
    override var position: CGPoint {
        set {
            super.position = newValue
            self.updateLowerLimitPosition()
            self.updateUpperLimitPosition()
            self.updateNucleusPosition()
        }
        get { super.position }
    }

    func updateLowerLimitPosition() {
        if self.lowerLimit != nil {
            // The position of the lower limit includes the position of the MTLargeOpLimitsDisplay
            // This is to make the positioning of the radical consistent with fractions and radicals
            // Move the starting point to below the nucleus leaving a gap of _lowerLimitGap and subtract
            // the ascent to to get the baseline. Also center and shift it to the left by _limitShift.
            self.lowerLimit!.position = CGPoint(x: self.position.x - limitShift + (self.width - lowerLimit!.width)/2,
                                               y: self.position.y - nucleus!.descent - lowerLimitGap - self.lowerLimit!.ascent);
        }
    }

    func updateUpperLimitPosition() {
        if self.upperLimit != nil {
            // The position of the upper limit includes the position of the MTLargeOpLimitsDisplay
            // This is to make the positioning of the radical consistent with fractions and radicals
            // Move the starting point to above the nucleus leaving a gap of _upperLimitGap and add
            // the descent to to get the baseline. Also center and shift it to the right by _limitShift.
            self.upperLimit!.position = CGPoint(x: self.position.x + limitShift + (self.width - self.upperLimit!.width)/2,
                                               y: self.position.y + nucleus!.ascent + upperLimitGap + self.upperLimit!.descent);
        }
    }

    func updateNucleusPosition() {
        // Center the nucleus
        nucleus?.position = CGPoint(x: self.position.x + (self.width - nucleus!.width)/2, y: self.position.y);
    }
    
    override func marks(at origin: CGPoint) -> [PlatformFormulaMark] {
        var marks = self.upperLimit?.marks(at: origin) ?? []
        marks += self.lowerLimit?.marks(at: origin) ?? []
        marks += nucleus?.marks(at: origin) ?? []
        return marks
    }
    
}

// MARK: - MTLineDisplay

/// Rendering of an list with an overline or underline
class MTLineDisplay : MTDisplay {
    
    /** A display representing the inner list that is underlined. Its position is relative
     to the parent is not treated as a sub-display.
     */
    var inner:MTMathListDisplay?
    var lineShiftUp:CGFloat=0
    var lineThickness:CGFloat=0
    
    init(withInner inner:MTMathListDisplay?, position:CGPoint, range:NSRange) {
        super.init()
        self.inner = inner;
        
        self.position = position;
        self.range = range;
    }
    
    override var position: CGPoint {
        set {
            super.position = newValue
            self.updateInnerPosition()
        }
        get { super.position }
    }

    override func marks(at origin: CGPoint) -> [PlatformFormulaMark] {
        var marks = self.inner?.marks(at: origin) ?? []
        marks.append(.line(from: point(from: origin, y: self.lineShiftUp), to: point(from: origin, x: self.inner!.width, y: self.lineShiftUp), thickness: self.lineThickness, round: false))
        return marks
    }

    func updateInnerPosition() {
        self.inner?.position = self.position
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
        updateInnerPosition()
    }

    override func updateInnerPosition() {
        inner?.position = CGPoint(x: position.x + padding + lineThickness, y: position.y)
    }

    override func marks(at origin: CGPoint) -> [PlatformFormulaMark] {
        let half = lineThickness / 2
        let corners = [(half, half - descent), (width - half, half - descent), (width - half, ascent - half), (half, ascent - half)]
            .map { point(from: origin, x: $0.0, y: $0.1) }
        return (inner?.marks(at: origin) ?? []) + corners.indices.map {
            .line(from: corners[$0], to: corners[($0 + 1) % corners.count], thickness: lineThickness, round: false)
        }
    }
}

// MARK: - MTAccentDisplay

/// Rendering an accent as a display
class MTAccentDisplay : MTDisplay {
    
    /** A display representing the inner list that is accented. Its position is relative
     to the parent is not treated as a sub-display.
     */
    var accentee:MTMathListDisplay?
    
    /** A display representing the accent. Its position is relative to the current display.
     */
    var accent:MTGlyphDisplay?
    
    init(withAccent glyph:MTGlyphDisplay?, accentee:MTMathListDisplay?, range:NSRange) {
        super.init()
        self.accent = glyph
        self.accentee = accentee
        self.accentee?.position = CGPoint()
        self.range = range
    }
    
    override var position: CGPoint {
        set {
            super.position = newValue
            self.updateAccenteePosition()
        }
        get { super.position }
    }

    func updateAccenteePosition() {
        self.accentee?.position = self.position
    }

    override func marks(at origin: CGPoint) -> [PlatformFormulaMark] {
        var marks = self.accentee?.marks(at: origin) ?? []
        marks += self.accent?.marks(at: point(from: origin)) ?? []
        return marks
    }
    
}
