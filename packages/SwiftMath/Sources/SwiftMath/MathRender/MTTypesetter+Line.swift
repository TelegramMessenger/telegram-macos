import Foundation

extension MTTypesetter {
    static func createLineForMathList(
        _ mathList: MTMathList?,
        font: MTFont?,
        style: MTLineStyle,
        cramped: Bool,
        cellStyle: MTLineStyle? = nil
    ) -> MTMathListDisplay? {
        guard let mathList, let font else { return nil }
        guard let first = mathList.atoms.first, let last = mathList.atoms.last else {
            return MTMathListDisplay(withDisplays: [], range: NSMakeRange(0, 0))
        }

        let typesetter = MTTypesetter(withFont: font, style: cellStyle ?? style, cramped: cramped)
        var displays: [MTDisplay] = []
        var x: CGFloat = 0
        var hasContent = false
        for atom in preprocessMathList(mathList, after: cellStyle == nil ? nil : .style) {
            if atom.type == .style, let change = atom as? MTMathStyle {
                typesetter.style = change.style
                continue
            }
            let scripted = atom.superScript != nil || atom.subScript != nil
            if !scripted, atom.fontStyle == .roman, atom.nucleus.count > 1 {
                for character in atom.nucleus {
                    let run = MTCTLineDisplay(text: String(character), position: CGPoint(x: x, y: 0), range: atom.indexRange, font: font)
                    displays.append(run)
                    x += run.advance
                }
                continue
            }

            let start = displays.count
            let advance = typesetter.appendBase(atom, at: x, scripted: scripted, to: &displays)
            if advance != nil { hasContent = true }
            if scripted {
                x += typesetter.placeScripts(for: atom, at: x, advance: advance, lineStyle: style, start: start, displays: &displays)
            } else {
                x += advance ?? 0
            }
        }

        guard hasContent || !displays.isEmpty else { return nil }
        let start = first.indexRange.location
        return MTMathListDisplay(withDisplays: displays, range: NSMakeRange(start, NSMaxRange(last.indexRange) - start))
    }

    private func appendBase(_ atom: MTMathAtom, at x: CGFloat, scripted: Bool, to displays: inout [MTDisplay]) -> CGFloat? {
        let base: MTDisplay?
        switch atom.type {
        case .space:
            return ((atom as? MTMathSpace)?.space ?? 0) * (font.mathTable?.muUnit ?? 0)
        case .style:
            return nil
        case .fraction:
            base = makeFraction(atom as? MTFraction)
        case .radical:
            guard let radical = atom as? MTRadical,
                  let display = makeRadical(radical.radicand, range: radical.indexRange) else { return nil }
            if let degree = radical.degreeDisplay(font: font) {
                display.setDegree(degree, fontMetrics: font.mathTable)
            }
            base = display
        case .largeOperator:
            guard let op = atom as? MTLargeOperator else { return nil }
            base = makeLargeOp(op)
        case .accent:
            base = makeAccent(atom as? MTAccent)
        case .underline:
            base = makeUnderline(atom as? MTUnderLine)
        case .overline:
            base = makeOverline(atom as? MTOverLine)
        case .table:
            base = makeTable(atom as? MTMathTable)
        case .inner:
            base = makeLeftRight(atom as? MTInner)
        default:
            let gap = atom.type.operatorSpacingMu * (font.mathTable?.muUnit ?? 0)
            if atom.nucleus.isEmpty, atom.type != .open, atom.type != .close, atom.type != .punctuation {
                return atom.type == .relation ? 2 * gap : nil
            }
            let run = MTCTLineDisplay(text: atom.nucleus, position: CGPoint(), range: atom.indexRange, font: font)
            let advance = run.advance + 2 * gap
            run.position.x = scripted ? x : x + (advance - run.advance) / 2
            displays.append(run)
            return advance
        }

        guard let base else { return nil }
        base.position = CGPoint(x: x, y: 0)
        displays.append(base)
        var advance = base.width
        if scripted, let op = atom as? MTLargeOperator {
            if op.base != nil {
                advance -= font.mathTable?.spaceAfterScript ?? 0
            }
            if let glyph = base as? MTGlyphDisplay, op.subScript != nil {
                advance -= font.mathTable?.getItalicCorrection(glyph.glyph) ?? 0
            }
        }
        return advance
    }

    private func placeScripts(
        for atom: MTMathAtom,
        at x: CGFloat,
        advance: CGFloat?,
        lineStyle: MTLineStyle,
        start: Int,
        displays: inout [MTDisplay]
    ) -> CGFloat {
        let baseWidth = advance ?? 0
        let spacing = font.mathTable?.spaceAfterScript ?? 0

        func content(_ line: MTMathListDisplay?) -> MTDisplay? {
            guard let line else { return nil }
            return line.subDisplays.count == 1 ? line.subDisplays[0] : line
        }

        let scripts = Self.scriptLines(for: atom, font: font, style: style, cramped: cramped)
        let upper = content(scripts.upper)
        let lower = content(scripts.lower)
        guard upper != nil || lower != nil else { return advance == nil ? 0 : baseWidth + spacing }

        var shiftUp: CGFloat = 0
        var shiftDown: CGFloat = 0
        var correction: CGFloat = 0
        if let table = font.mathTable {
            shiftUp = table.superscriptShiftUp
            shiftDown = table.subscriptShiftDown
            if let glyph = displays[start...].first as? MTGlyphDisplay {
                let scriptFont = MTTypesetter.scriptStyleAndFont(for: lineStyle, font: font).font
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
        let first = displays[start]
        first.ascent = ascent
        first.descent = descent
        first.width = width
        return width + spacing
    }
}
