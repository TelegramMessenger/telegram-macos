import Foundation

class MTAtomTokenizer {

    // MARK: - Properties

    let font: MTFont
    let style: MTLineStyle
    let cramped: Bool
    let widthCalculator: MTElementWidthCalculator
    let displayRenderer: MTDisplayPreRenderer

    // MARK: - Initialization

    init(font: MTFont, style: MTLineStyle, cramped: Bool = false) {
        self.font = font
        self.style = style
        self.cramped = cramped
        self.widthCalculator = MTElementWidthCalculator(font: font, style: style)
        self.displayRenderer = MTDisplayPreRenderer(font: font, style: style, cramped: cramped)
    }

    // MARK: - Main Tokenization

    func tokenize(_ atoms: [MTMathAtom]) -> [MTFormulaElement] {
        var elements: [MTFormulaElement] = []
        var index = 0
        var currentStyle = self.style

        while index < atoms.count {
            let atom = atoms[index]

            // Check for style change atoms
            if atom.type == .style, let styleAtom = atom as? MTMathStyle {
                // Update style for subsequent atoms
                currentStyle = styleAtom.style
                index += 1
                continue
            }

            // Create a tokenizer with the current style for this atom
            let atomTokenizer: MTAtomTokenizer
            if currentStyle != self.style {
                atomTokenizer = MTAtomTokenizer(font: font, style: currentStyle, cramped: cramped)
            } else {
                atomTokenizer = self
            }

            // Handle scripts (subscript/superscript) - these must be grouped with their base
            if atom.superScript != nil || atom.subScript != nil {
                let baseElements = atomTokenizer.tokenizeAtomWithScripts(atom)
                elements.append(contentsOf: baseElements)
            } else {
                // Check if this is a multi-character text atom that needs character-level tokenization
                let isTextAtom = atom.fontStyle == .roman
                let isMultiChar = atom.nucleus.count > 1

                if isTextAtom && isMultiChar {
                    elements.append(contentsOf: atomTokenizer.tokenizeMultiCharText(atom))
                } else {
                    // Regular atom without scripts
                    if let element = atomTokenizer.tokenizeAtom(atom) {
                        elements.append(element)
                    }
                }
            }

            index += 1
        }

        return elements
    }

    // MARK: - Atom Tokenization

    /// Tokenize a single atom (without scripts)
    private func tokenizeAtom(_ atom: MTMathAtom) -> MTFormulaElement? {
        switch atom.type {
        // Simple text and variables
        case .ordinary, .variable, .number:
            return tokenizeTextAtom(atom)

        case .binaryOperator, .relation, .unaryOperator:
            return tokenizeOperator(atom)

        case .open, .close, .punctuation:
            return tokenizeMark(atom)

        case .fraction:
            return tokenizeFraction(atom as! MTFraction)

        case .radical:
            return tokenizeRadical(atom as! MTRadical)

        case .largeOperator:
            return tokenizeLargeOperator(atom as! MTLargeOperator)

        case .accent:
            return tokenizeAccent(atom as! MTAccent)

        case .underline:
            return tokenizeUnderline(atom as! MTUnderLine)

        case .overline:
            return tokenizeOverline(atom as! MTOverLine)

        case .table:
            return tokenizeTable(atom as! MTMathTable)

        case .inner:
            return tokenizeInner(atom as! MTInner)

        case .space:
            return tokenizeSpace(atom)

        // Style changes - these don't create elements
        case .style:
            return nil

        // Color - extract inner content with color attribute
        case .color, .colorBox, .textcolor:
            // For now, treat as ordinary (color will be handled in display generation)
            return tokenizeTextAtom(atom)

        default:
            // Treat unknown types as ordinary
            return tokenizeTextAtom(atom)
        }
    }

    // MARK: - Text Atom Tokenization

    private func tokenizeTextAtom(_ atom: MTMathAtom) -> MTFormulaElement? {
        let text = atom.nucleus
        guard !text.isEmpty else { return nil }
        return MTFormulaElement(content: .text(text), width: widthCalculator.measureText(text), originalAtom: atom)
    }

    /// Tokenize a multi-character text atom into individual character elements
    private func tokenizeMultiCharText(_ atom: MTMathAtom) -> [MTFormulaElement] {
        atom.nucleus.map { character in
            let text = String(character)
            return MTFormulaElement(content: .text(text), width: widthCalculator.measureText(text), originalAtom: atom)
        }
    }

    // MARK: - Operator Tokenization

    private func tokenizeOperator(_ atom: MTMathAtom) -> MTFormulaElement? {
        let op = atom.nucleus
        let isInvisibleSeparator = op.isEmpty && atom.type == .relation
        guard !op.isEmpty || isInvisibleSeparator else { return nil }

        // Calculate width with operator spacing
        let width = widthCalculator.measureOperator(op, type: atom.type)
        return MTFormulaElement(content: isInvisibleSeparator ? .space(width) : .operator(op, type: atom.type), width: width, originalAtom: atom)
    }

    private func tokenizeMark(_ atom: MTMathAtom) -> MTFormulaElement {
        MTFormulaElement(content: .text(atom.nucleus), width: widthCalculator.measureText(atom.nucleus), originalAtom: atom)
    }

    // MARK: - Script Tokenization

    private func tokenizeAtomWithScripts(_ atom: MTMathAtom) -> [MTFormulaElement] {
        var elements: [MTFormulaElement] = []
        let groupId = UUID()  // All elements in this group must stay together

        // First, create the base element
        if var baseElement = tokenizeAtom(atom) {
            baseElement.groupId = groupId
            elements.append(baseElement)
        }

        for (script, isSuper) in [(atom.superScript, true), (atom.subScript, false)] {
            if let script, let display = displayRenderer.renderScript(script, isSuper: isSuper) {
                elements.append(MTFormulaElement(content: .script(display, isSuper: isSuper), width: display.width, originalAtom: atom, groupId: groupId))
            }
        }

        return elements
    }

    // MARK: - Complex Structure Tokenization

    private func tokenizeFraction(_ fraction: MTFraction) -> MTFormulaElement? {
        // Create a temporary typesetter to render the fraction
        let typesetter = MTTypesetter(withFont: font, style: style, cramped: cramped)
        guard let display = typesetter.makeFraction(fraction) else { return nil }

        return MTFormulaElement(content: .display(display), width: display.width, originalAtom: fraction)
    }

    private func tokenizeRadical(_ radical: MTRadical) -> MTFormulaElement? {
        let typesetter = MTTypesetter(withFont: font, style: style, cramped: cramped)
        guard let display = typesetter.makeRadical(radical.radicand, range: radical.indexRange) else { return nil }

        // Add degree if present
        if radical.degree != nil {
            // Use .script style (71% size) instead of .scriptOfScript (50% size)
            // This matches TeX standard for radical degrees
            let degree = MTTypesetter.createLineForMathList(radical.degree, font: font, style: .script)
            display.setDegree(degree, fontMetrics: font.mathTable)
        }

        return MTFormulaElement(content: .display(display), width: display.width, originalAtom: radical)
    }

    private func tokenizeLargeOperator(_ op: MTLargeOperator) -> MTFormulaElement? {
        // CRITICAL DISTINCTION:
        // - If op.limits=true (e.g., \sum, \prod, \lim in text mode): Scripts go ABOVE/BELOW
        //   → makeLargeOp() creates MTLargeOpLimitsDisplay, which is self-contained
        //   → We should NOT clear scripts, let makeLargeOp() handle everything
        //
        // - If op.limits=false (e.g., \int in text mode): Scripts go TO THE SIDE
        //   → makeLargeOp() would create scripts via makeScripts(), causing duplication
        //   → We MUST clear scripts and let tokenizeAtomWithScripts() handle them separately

        let limits = op.limits && (style == .display || style == .text)

        let originalSuperScript = op.superScript
        let originalSubScript = op.subScript

        // Only clear scripts for side-script operators (limits=false)
        if !limits && (originalSuperScript != nil || originalSubScript != nil) {
            op.superScript = nil
            op.subScript = nil
        }

        let typesetter = MTTypesetter(withFont: font, style: style, cramped: cramped)
        guard let operatorDisplay = typesetter.makeLargeOp(op) else {
            // Restore scripts before returning
            op.superScript = originalSuperScript
            op.subScript = originalSubScript
            return nil
        }

        // CRITICAL: Handle scripts based on positioning mode
        if !limits {
            // Side-script operators (limits=false): Restore scripts for tokenizeAtomWithScripts to handle
            op.superScript = originalSuperScript
            op.subScript = originalSubScript
        } else {
            // Limit operators (limits=true): Scripts are already rendered in MTLargeOpLimitsDisplay
            // MUST clear them from atom to prevent tokenizeAtomWithScripts from rendering them again
            op.superScript = nil
            op.subScript = nil
        }

        // CRITICAL: Handle italic correction (delta) for side-script operators
        // When scripts are present and limits is false, the operator width is reduced by delta
        // (see MTTypesetter.makeLargeOp line 1046-1050)
        // Since we cleared scripts for side-script operators, makeLargeOp() didn't apply this reduction
        var finalWidth = operatorDisplay.width

        if !limits && (originalSubScript != nil) {
            // Get the italic correction for the operator glyph
            if let glyphDisplay = operatorDisplay as? MTGlyphDisplay,
               let mathTable = font.mathTable {
                let delta = mathTable.getItalicCorrection(glyphDisplay.glyph)
                finalWidth -= delta
            }
        }

        return MTFormulaElement(content: .display(operatorDisplay), width: finalWidth, originalAtom: op)
    }

    private func tokenizeAccent(_ accent: MTAccent) -> MTFormulaElement? {
        let typesetter = MTTypesetter(withFont: font, style: style, cramped: cramped)
        guard let display = typesetter.makeAccent(accent) else { return nil }

        return MTFormulaElement(content: .display(display), width: display.width, originalAtom: accent)
    }

    private func tokenizeUnderline(_ underline: MTUnderLine) -> MTFormulaElement? {
        let typesetter = MTTypesetter(withFont: font, style: style, cramped: cramped)
        guard let display = typesetter.makeUnderline(underline) else { return nil }

        return MTFormulaElement(content: .display(display), width: display.width, originalAtom: underline)
    }

    private func tokenizeOverline(_ overline: MTOverLine) -> MTFormulaElement? {
        let typesetter = MTTypesetter(withFont: font, style: style, cramped: cramped)
        guard let display = typesetter.makeOverline(overline) else { return nil }

        return MTFormulaElement(content: .display(display), width: display.width, originalAtom: overline)
    }

    private func tokenizeTable(_ table: MTMathTable) -> MTFormulaElement? {
        let typesetter = MTTypesetter(withFont: font, style: style, cramped: cramped)
        guard let display = typesetter.makeTable(table) else { return nil }

        return MTFormulaElement(content: .display(display), width: display.width, originalAtom: table)
    }

    private func tokenizeInner(_ inner: MTInner) -> MTFormulaElement? {
        let typesetter = MTTypesetter(withFont: font, style: style, cramped: cramped)
        guard let display = typesetter.makeLeftRight(inner) else { return nil }

        return MTFormulaElement(content: .display(display), width: display.width, originalAtom: inner)
    }

    private func tokenizeSpace(_ atom: MTMathAtom) -> MTFormulaElement? {
        let width = widthCalculator.measureSpace(atom.type)

        return MTFormulaElement(content: .space(width), width: width, originalAtom: atom)
    }
}
