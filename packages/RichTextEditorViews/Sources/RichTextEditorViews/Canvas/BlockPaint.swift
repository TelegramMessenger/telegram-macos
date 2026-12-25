import Colors; import Foundation; import LoomCore; import LoomUI; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
protocol PaintedBlock: AnyObject {
    func contextualPaint() -> [LoomContextPaint]
}

@available(macOS 12, *)
extension BlockLayout {
    func textPaint(at origin: CGPoint) -> LoomContextPaint {
        flow.paint(at: origin) as? LoomContextPaint ?? .group([])
    }
}

@available(macOS 12, *)
extension DocumentInk {
    var paint: LoomContextPaint { .prepared(ink) }

    @discardableResult
    func prepare(_ facts: Facts, size: CGSize, theme: LoomTheme) -> LoomContextPaint {
        update(facts, size: size, theme: theme)
        return paint
    }
}

@available(macOS 12, *)
extension BlockStack {
    func contextualPaint() -> [LoomContextPaint] { boxes.flatMap { $0.contextualPaint() } }

    func contextualPaint(in viewport: CGRect) -> [LoomContextPaint] {
        visibleRange(in: viewport).map { index in
            let box = boxes[index]
            let frame = CGRect(x: viewport.minX, y: box.frame.minY, width: viewport.width, height: box.frame.height)
            return .culled(frame, box.contextualPaint())
        }
    }
}

@available(macOS 12, *)
extension BlockBox {
    func contextualPaint() -> [LoomContextPaint] { [layout.textPaint(at: textOrigin)] }
}

@available(macOS 12, *)
extension BlockQuoteBox {
    func contextualPaint() -> [LoomContextPaint] {
        if let layout = previewLayout {
            let origin = contentOrigin
            let clip = CGRect(origin: origin, size: CGSize(width: Self.previewTextWidth(frame.width), height: previewHeight))
            return [.clipped(.rect(clip), [layout.textPaint(at: origin)])]
        }
        return children.contextualPaint()
    }
}

@available(macOS 12, *)
extension CodeBlockBox {
    func contextualPaint() -> [LoomContextPaint] {
        [languageLayout.textPaint(at: languageOrigin), layout.textPaint(at: textOrigin)]
    }
}

@available(macOS 12, *)
extension PullQuoteBox {
    func contextualPaint() -> [LoomContextPaint] {
        let quote = layout.textPaint(at: textOrigin)
        return shouldShowAuthor ? [quote, authorLayout.textPaint(at: authorOrigin)] : [quote]
    }
}

@available(macOS 12, *)
extension CaptionedMediaBlock {
    func contextualPaint() -> [LoomContextPaint] { [caption.textPaint(at: textOrigin)] }
}

@available(macOS 12, *)
extension TableBlockBox {
    func contextualPaint() -> [LoomContextPaint] {
        let fills = cellBackgrounds.enumerated().flatMap { row, colors in
            colors.enumerated().compactMap { column, color in color.map { DocumentTableFrame.Cell(row: row, column: column, color: $0.hex) } }
        }
        var frame = DocumentTableFrame(border: borderWidth, columns: columnWidths, rows: rowHeights, cells: fills)
        let height = borderWidth + rowHeights.reduce(0) { $0 + $1 + borderWidth }
        let size = CGSize(width: ceil(totalGridWidth) + 1, height: ceil(height) + 1)
        let theme = mapper.appearance.isDark ? LoomTheme.dark : LoomTheme.light
        let place = CGAffineTransform(translationX: contentMinX, y: self.frame.minY)
        var content: [LoomContextPaint] = [.transformed(place, [frameUnder.prepare(frame, size: size, theme: theme)])]
        content.append(contentsOf: cells.joined().flatMap { $0.contextualPaint() })
        if bordered {
            frame.over = true
            content.append(.transformed(place, [frameOver.prepare(frame, size: size, theme: theme)]))
        }
        return visibleRect.map { [.clipped(.rect($0), content)] } ?? content
    }
}

@available(macOS 12, *)
extension ButtonRowBox {
    func contextualPaint() -> [LoomContextPaint] {
        var result: [LoomContextPaint] = []
        for (index, attachment) in attachments.enumerated() {
            guard let pill = pillCanvasRect(index), pill.width > 0, pill.height > 0 else { continue }
            let radius = pill.height / 2.0
            let capsule = LoomContextCanvas.Shape.path(.init(roundedRect: pill, cornerWidth: radius, cornerHeight: radius, transform: nil))
            var pillPaint: [LoomContextPaint] = [.fill(capsule, .coreGraphics(attachment.colors.fill.cgColor))]
            if !attachment.label.string.isEmpty {
                let inkWidth = attachment.size.width - attachment.horizontalPadding * 2.0
                let x = pill.minX + max(attachment.horizontalPadding, (pill.width - inkWidth) / 2.0)
                let y = pill.minY + max(0, (pill.height - attachment.label.size.height) / 2.0)
                let label = LoomContextText(attachment.label, at: CGPoint(x: x, y: y))
                pillPaint.append(.clipped(capsule, [.text(label)]))
            }
            result.append(.isolated(pillPaint))
            if let badge = RichTextEditorButtonBadges.provider?(buttons[index]),
               let badgePaint = badgePaint(badge, forPill: pill, labelColor: attachment.colors.label.cgColor) {
                result.append(badgePaint)
            }
        }
        if let menu = menuAffordancePaint() { result.append(menu) }
        return result
    }

    private func badgePaint(_ image: LoomImage, forPill pill: CGRect, labelColor: LoomColor) -> LoomContextPaint? {
        guard let mask = image.cgImage else { return nil }
        let iconSize = image.size
        guard iconSize.width > 0, iconSize.height > 0 else { return nil }
        let hInset = max(5.0, (pill.height * 0.3).rounded())
        let vInset = max(4.0, (pill.height * 0.2).rounded())
        let rect = CGRect(x: pill.maxX - iconSize.width - hInset, y: pill.minY + vInset,
                          width: iconSize.width, height: iconSize.height)
        return .imageMask(mask, rect, .coreGraphics(labelColor))
    }

    private func menuAffordancePaint() -> LoomContextPaint? {
        guard showsMenuAffordance, menuButtonFrame != .zero else { return nil }
        let rect = menuButtonCanvasRect()
        guard rect.width > 2, rect.height > 2 else { return nil }
        let tint = mapper.appearance.linkColor
        let circle = rect.insetBy(dx: 1.0, dy: 1.0)
        let line = LoomContextPaint.Line(width: 1.0, dash: [4.0, 3.0])
        let stroke = LoomContextPaint.stroke(.ellipse(circle), .coreGraphics(tint.withAlphaComponent(0.5).cgColor), line)
        let dotRadius: CGFloat = 1.75
        let gap: CGFloat = 5.0
        let dots = [-gap, 0, gap].map { (offset: CGFloat) -> LoomContextPaint in
            let dot = CGRect(x: circle.midX + offset - dotRadius, y: circle.midY - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
            return LoomContextPaint.fill(.ellipse(dot), .coreGraphics(tint.cgColor))
        }
        return .isolated([stroke] + dots)
    }
}

private extension RGBAColor {
    var hex: String {
        "#" + [red, green, blue, alpha].map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
    }
}
