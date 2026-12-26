import Foundation

class MTDisplayGenerator {

    // MARK: - Properties

    let font: MTFont
    let style: MTLineStyle
    let widthCalculator: MTElementWidthCalculator

    // MARK: - Initialization

    init(font: MTFont, style: MTLineStyle) {
        self.font = font
        self.style = style
        self.widthCalculator = MTElementWidthCalculator(font: font, style: style)
    }

    // MARK: - Display Generation

    func generateDisplays(from elements: [MTBreakableElement]) -> [MTDisplay] {
        var displays: [MTDisplay] = []
        var xOffset: CGFloat = 0
        var i = 0
        while i < elements.count {
            let element = elements[i]

            if let groupId = element.groupId {
                let group = elements[i...].prefix { $0.groupId == groupId }
                xOffset += renderGroup(group, at: xOffset, displays: &displays)
                i = group.endIndex
            } else {
                // Regular element (not part of a group)

                // CRITICAL: For operators, spacing should be split evenly before and after
                // The element.width includes both spacing, but we need to position the operator
                // with half spacing before it
                var spacingBefore: CGFloat = 0
                if case .operator(let op, _) = element.content {
                    // Get the actual text width vs element width to calculate spacing
                    let textWidth = widthCalculator.measureText(op)
                    let totalSpacing = element.width - textWidth
                    spacingBefore = totalSpacing / 2
                }

                let elementPosition = CGPoint(x: xOffset + spacingBefore, y: 0)

                if let display = display(for: element, at: elementPosition) {
                    displays.append(display)
                }

                xOffset += element.width
                i += 1
            }
        }

        return displays
    }

    private func renderGroup(_ group: ArraySlice<MTBreakableElement>, at x: CGFloat, displays: inout [MTDisplay]) -> CGFloat {
        let start = displays.count
        var baseWidth: CGFloat = 0
        var glyph: MTGlyphDisplay?
        var upper: MTDisplay?
        var lower: MTDisplay?

        for element in group {
            switch element.content {
            case .script(let script, true):
                upper = script
            case .script(let script, false):
                lower = script
            default:
                if let base = display(for: element, at: CGPoint(x: x + baseWidth, y: 0)) {
                    displays.append(base)
                    glyph = glyph ?? (base as? MTGlyphDisplay)
                }
                baseWidth += element.width
            }
        }

        let spacing = font.mathTable?.spaceAfterScript ?? 0
        guard upper != nil || lower != nil else { return baseWidth + spacing }

        var shiftUp: CGFloat = 0
        var shiftDown: CGFloat = 0
        var correction: CGFloat = 0
        if let table = font.mathTable {
            shiftUp = table.superscriptShiftUp
            shiftDown = table.subscriptShiftDown
            if let glyph {
                let scriptFont = MTTypesetter.scriptStyleAndFont(for: style, font: font).font
                if let metrics = scriptFont.mathTable {
                    shiftUp = max(shiftUp, glyph.ascent - metrics.superscriptBaselineDropMax)
                    shiftDown = max(shiftDown, glyph.descent + metrics.subscriptBaselineDropMin)
                }
                if upper != nil {
                    correction = table.getItalicCorrection(glyph.glyph)
                }
            }
            if let upper {
                shiftUp = max(shiftUp, upper.descent + table.superscriptBottomMin)
            }
            if let lower {
                shiftDown = max(shiftDown, lower.ascent - table.subscriptTopMax)
            }
            if let upper, let lower {
                let gap = (shiftUp - upper.descent) + (shiftDown - lower.ascent)
                if gap < table.subSuperscriptGapMin {
                    shiftDown += table.subSuperscriptGapMin - gap
                    let lift = max(0, table.superscriptBottomMaxWithSubscript - (shiftUp - upper.descent))
                    shiftUp += lift
                    shiftDown -= lift
                }
            }
        }

        func appendScript(_ script: MTDisplay, at position: CGPoint) {
            script.position = CGPoint()
            let wrapper = MTMathListDisplay(withDisplays: [script], range: script.range)
            wrapper.position = position
            displays.append(wrapper)
        }

        if let upper {
            appendScript(upper, at: CGPoint(x: x + baseWidth + correction, y: shiftUp))
        }
        if let lower {
            appendScript(lower, at: CGPoint(x: x + baseWidth, y: -shiftDown))
        }

        let width = baseWidth + max((upper?.width ?? 0) + correction, lower?.width ?? 0)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        for display in displays[start...] {
            ascent = max(ascent, display.position.y + display.ascent)
            descent = max(descent, display.descent - display.position.y)
        }
        let base = displays[start]
        base.ascent = ascent
        base.descent = descent
        base.width = width
        return width + spacing
    }

    private func display(for element: MTBreakableElement, at position: CGPoint) -> MTDisplay? {
        switch element.content {
        case .text(let text), .operator(let text, _):
            return MTCTLineDisplay(text: text, position: position, range: element.indexRange, font: font)
        case .display(let display):
            display.position = position
            return display
        case .script, .space:
            return nil
        }
    }
}
