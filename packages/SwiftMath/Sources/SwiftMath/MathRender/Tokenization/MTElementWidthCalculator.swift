import Foundation
import CoreText
import CoreGraphics

/// Calculates widths for breakable elements with appropriate spacing
class MTElementWidthCalculator {

    // MARK: - Properties

    let font: MTFont
    let style: MTLineStyle

    // MARK: - Initialization

    init(font: MTFont, style: MTLineStyle) {
        self.font = font
        self.style = style
    }

    // MARK: - Text Width Measurement

    /// Measure width of simple text
    func measureText(_ text: String) -> CGFloat {
        guard !text.isEmpty else { return 0 }

        let line = MTTextLine.make(text, font: font.ctFont)
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    // MARK: - Operator Width Measurement

    /// Measure width of operator with appropriate spacing
    func measureOperator(_ op: String, type: MTMathAtomType) -> CGFloat {
        let baseWidth = measureText(op)
        let spacing = getOperatorSpacing(type)
        return baseWidth + spacing
    }

    /// Get spacing for an operator (both sides)
    private func getOperatorSpacing(_ type: MTMathAtomType) -> CGFloat {
        guard let mathTable = font.mathTable else { return 0 }
        let muUnit = mathTable.muUnit

        switch type {
        case .binaryOperator:
            // Binary operators: 4mu on each side = 8mu total
            return 2 * muUnit * 4

        case .relation:
            // Relations: 5mu on each side = 10mu total
            return 2 * muUnit * 5

        case .largeOperator:
            // Large operators in inline mode: 1mu on each side
            if style == .display || style == .text {
                return 0  // In display mode, handled by MTLargeOpLimitsDisplay
            }
            return 2 * muUnit * 1

        default:
            return 0
        }
    }

    // MARK: - Space Width Measurement

    /// Get width of explicit spacing command
    func measureSpace(_ spaceType: MTMathAtomType) -> CGFloat {
        guard let mathTable = font.mathTable else { return 0 }
        let muUnit = mathTable.muUnit

        // Note: These are the explicit spacing commands in LaTeX
        // \, = thin space (3mu)
        // \: = medium space (4mu)
        // \; = thick space (5mu)
        // \quad = 1em
        // \qquad = 2em

        switch spaceType {
        case .space:
            // Default space - context dependent
            // For now, use thin space
            return muUnit * 3
        default:
            return 0
        }
    }
}
