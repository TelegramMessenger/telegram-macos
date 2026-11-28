import AppKit
import CoreText
import TGUIKit

public final class CallCaptionView: View {
    public static let maximumHeight: CGFloat = 72

    private struct Line {
        let text: String
        let glyphs: CTLine
        let ink: CGRect
    }

    private struct Layout {
        let lines: [Line]
        let width: CGFloat
        let ink: CGRect
        let height: CGFloat
        let lineAdvance: CGFloat
    }

    private let font = NSFont.systemFont(ofSize: 15, weight: .medium)
    private let horizontalInset: CGFloat = 14
    private let verticalInset: CGFloat = 9
    private var text = ""
    private var measuredSize = CGSize.zero
    private var captionLayout: Layout?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isHidden = true
        backgroundColor = NSColor(white: 0.07, alpha: 0.92)
        layer?.isOpaque = false
        layer?.cornerRadius = 12
        layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        layer?.borderWidth = 1
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setText(_ text: String) -> Bool {
        guard self.text != text else { return false }
        self.text = text
        measuredSize = .zero
        return true
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    public override func isAccessibilityElement() -> Bool {
        return !isHidden
    }

    public override func accessibilityRole() -> NSAccessibility.Role? {
        return .staticText
    }

    public override func accessibilityValue() -> Any? {
        return captionLayout?.lines.map(\.text).joined(separator: " ")
    }

    public func updateLayout(in area: CGRect, transition: ContainedViewLayoutTransition) {
        let availableSize = CGSize(
            width: min(560, floor(area.width)) - 2 * horizontalInset,
            height: min(Self.maximumHeight, floor(area.height)) - 2 * verticalInset
        )
        guard !text.isEmpty, availableSize.width > 0, availableSize.height > 0 else {
            isHidden = true
            return
        }

        if measuredSize != availableSize {
            measuredSize = availableSize
            let wrapped = text.split(separator: "\n").prefix(2).map { wrap(String($0), width: availableSize.width) }
            captionLayout = makeLayout(wrapped, lineLimit: 2, availableHeight: availableSize.height)
                ?? makeLayout(wrapped, lineLimit: 1, availableHeight: availableSize.height)
        }

        guard let captionLayout else {
            isHidden = true
            return
        }

        let width = ceil(captionLayout.width) + 2 * horizontalInset
        let height = ceil(captionLayout.height) + 2 * verticalInset
        let frame = CGRect(x: floor(area.midX - width / 2), y: floor(area.maxY - height), width: width, height: height)
        let frameTransition: ContainedViewLayoutTransition = isHidden ? .immediate : transition
        frameTransition.updateFrame(view: self, frame: frame)
        isHidden = false
        setNeedsDisplay()
    }

    public override func draw(_ layer: CALayer, in context: CGContext) {
        guard let captionLayout else { return }
        let baseline = (bounds.height - captionLayout.ink.height) / 2 - captionLayout.ink.minY

        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity

        for (index, line) in captionLayout.lines.enumerated() {
            let x = (bounds.width - line.ink.width) / 2 - line.ink.minX
            context.textPosition = CGPoint(x: x, y: baseline - CGFloat(index) * captionLayout.lineAdvance)
            CTLineDraw(line.glyphs, context)
        }
        context.restoreGState()
    }

    private func wrap(_ text: String, width: CGFloat) -> [Line] {
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let characters = text as NSString
        var lines: [Line] = []
        var offset = 0

        while offset < characters.length {
            let length = CTTypesetterSuggestLineBreak(typesetter, offset, Double(width))
            guard length > 0 else { break }
            let glyphs = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: length))
            let ink = CTLineGetImageBounds(glyphs, nil)
            if !ink.isEmpty {
                let words = characters.substring(with: NSRange(location: offset, length: length))
                    .trimmingCharacters(in: .whitespaces)
                lines.append(Line(text: words, glyphs: glyphs, ink: ink))
            }
            offset += length
        }
        return lines
    }

    private func makeLayout(_ wrapped: [[Line]], lineLimit: Int, availableHeight: CGFloat) -> Layout? {
        var lines: [Line] = []
        for speaker in wrapped {
            lines.append(contentsOf: speaker.suffix(lineLimit - lines.count))
            if lines.count == lineLimit { break }
        }
        guard !lines.isEmpty else { return nil }

        let lineAdvance = lines.count == 2 ? max(20, lines[1].ink.maxY - lines[0].ink.minY + 2) : 20
        var ink = CGRect.null
        for (index, line) in lines.enumerated() {
            ink = ink.union(line.ink.offsetBy(dx: 0, dy: -CGFloat(index) * lineAdvance))
        }
        let height = max(ink.height, lines.count == 2 ? 36 : 16)
        guard height <= availableHeight else { return nil }
        return Layout(lines: lines, width: lines.map { $0.ink.width }.max() ?? 0, ink: ink, height: height, lineAdvance: lineAdvance)
    }
}
