import AppKit
import LoomUI
import RichTextEditorCore

public enum RichTextEditorButtonBadges {
    public static var provider: ((ButtonRef) -> NSImage?)?
}

@available(macOS 12, *)
final class ButtonRowBox {
    let id: BlockID
    let mapper: AttributedStringMapper
    private(set) var buttons: [ButtonRef]
    private(set) var alignment: ButtonRowAlignment

    var frame: CGRect = .zero
    var globalStart: Int = 0

    private(set) var pillFrames: [CGRect] = []
    private(set) var menuButtonFrame: CGRect = .zero
    private(set) var attachments: [ButtonTextAttachment] = []
    private var packedHeight: CGFloat = 0.0
    private var layoutWidth: CGFloat = 0.0

    private let emptyLayout = BlockLayout(width: 1)

    static let menuButtonSide: CGFloat = 28.0
    static let menuButtonGap: CGFloat = 6.0
    static var menuButtonReserve: CGFloat { menuButtonSide + menuButtonGap }

    var showsMenuAffordance: Bool = false {
        didSet {
            if showsMenuAffordance != oldValue { repack(width: layoutWidth) }
        }
    }

    init(row: ButtonRowBlock, mapper: AttributedStringMapper, width: CGFloat) {
        self.id = row.id
        self.mapper = mapper
        self.buttons = row.buttons
        self.alignment = row.alignment
        repack(width: width)
    }

    private func repack(width: CGFloat) {
        layoutWidth = width
        let metrics = RichTextButtonMetrics.default
        let packed = richTextPackButtonRow(
            buttons: buttons,
            alignment: alignment,
            availableWidth: max(0.0, width - (showsMenuAffordance ? ButtonRowBox.menuButtonReserve : 0.0)),
            metrics: metrics,
            isRTL: false,
            measure: { [mapper] button, maxWidth, padding in
                mapper.buttonAttachment(button: button, isBlockPill: true, maxWidth: maxWidth,
                                        horizontalPadding: padding)
            }
        )
        attachments = packed.attachments
        pillFrames = packed.frames
        packedHeight = max(packed.totalHeight, metrics.blockRowHeight)
        layoutMenuButton(availableWidth: max(0.0, width), rowHeight: metrics.blockRowHeight)
    }

    private func layoutMenuButton(availableWidth: CGFloat, rowHeight: CGFloat) {
        guard showsMenuAffordance else {
            menuButtonFrame = .zero
            return
        }
        let side = ButtonRowBox.menuButtonSide
        let lastLineY = pillFrames.last?.minY ?? 0.0
        menuButtonFrame = CGRect(
            x: max(0.0, availableWidth - side),
            y: lastLineY + (rowHeight - side) / 2.0,
            width: side, height: side
        )
    }

    func hitsMenuButton(atCanvasPoint point: CGPoint) -> Bool {
        menuButtonFrame != .zero && menuButtonCanvasRect().contains(point)
    }

    func menuButtonCanvasRect() -> CGRect {
        menuButtonFrame.offsetBy(dx: frame.minX, dy: frame.minY)
    }

    func appendButton(_ button: ButtonRef) {
        buttons.append(button)
        repack(width: layoutWidth)
    }

    func pillIndex(atCanvasPoint point: CGPoint) -> Int? {
        let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        return pillFrames.firstIndex { $0.contains(local) }
    }

    func nearestPillIndex(toCanvasPoint point: CGPoint) -> Int? {
        guard !pillFrames.isEmpty else {
            return nil
        }
        if let hit = pillIndex(atCanvasPoint: point) {
            return hit
        }
        let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        var best = 0
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for (index, rect) in pillFrames.enumerated() {
            let dx = max(rect.minX - local.x, 0.0, local.x - rect.maxX)
            let dy = max(rect.minY - local.y, 0.0, local.y - rect.maxY)
            let distance = dx * dx + dy * dy
            if distance < bestDistance {
                bestDistance = distance
                best = index
            }
        }
        return best
    }

    func pillCanvasRect(_ index: Int) -> CGRect? {
        guard pillFrames.indices.contains(index) else {
            return nil
        }
        return pillFrames[index].offsetBy(dx: frame.minX, dy: frame.minY)
    }

    func replaceButton(at index: Int, with button: ButtonRef?) {
        guard buttons.indices.contains(index) else { return }
        if let button {
            buttons[index] = button
        } else {
            buttons.remove(at: index)
        }
        repack(width: layoutWidth)
    }

    func setAlignment(_ alignment: ButtonRowAlignment) {
        self.alignment = alignment
        repack(width: layoutWidth)
    }
}

@available(macOS 12, *)
extension ButtonRowBox: CanvasBlock {
    var nodeStart: Int { get { globalStart } set { globalStart = newValue } }

    var nodeSize: Int { max(1, buttons.count) + 2 }

    var textLayout: BlockLayout { emptyLayout }
    var textStart: Int { globalStart }
    var textLength: Int { 0 }
    var textOrigin: CGPoint { frame.origin }

    var height: CGFloat { packedHeight }

    func setWidth(_ width: CGFloat) { repack(width: width) }

    func currentBlock() -> Block {
        .buttonRow(ButtonRowBlock(id: id, buttons: buttons, alignment: alignment))
    }

    func closestPosition(toCanvasPoint point: CGPoint) -> Int {
        guard let index = nearestPillIndex(toCanvasPoint: point) else {
            return globalStart + 1
        }
        return globalStart + 1 + index
    }

    func leafRegions() -> [LeafTextRegion] { [] }

    func contextualPaint() -> [LoomContextPaint] {
        var result: [LoomContextPaint] = []
        for (index, attachment) in attachments.enumerated() {
            guard let pill = pillCanvasRect(index), pill.width > 0, pill.height > 0 else { continue }
            let radius = pill.height / 2.0
            let capsule = CGPath(roundedRect: pill, cornerWidth: radius, cornerHeight: radius, transform: nil)
            var pillPaint: [LoomContextPaint] = [.fill(.path(capsule), .coreGraphics(attachment.colors.fill.cgColor))]
            if !attachment.label.string.isEmpty {
                let inkWidth = attachment.size.width - attachment.horizontalPadding * 2.0
                let x = pill.minX + max(attachment.horizontalPadding, (pill.width - inkWidth) / 2.0)
                let y = pill.minY + max(0, (pill.height - attachment.label.size.height) / 2.0)
                let label = LoomContextText(attachment.label, at: CGPoint(x: x, y: y))
                pillPaint.append(.clipped(.path(capsule), [.text(label)]))
            }
            result.append(.isolated(pillPaint))
            if let badge = RichTextEditorButtonBadges.provider?(buttons[index]),
               let badgePaint = badgePaint(badge, forPill: pill, labelColor: attachment.colors.label) {
                result.append(badgePaint)
            }
        }
        if let menu = menuAffordancePaint() { result.append(menu) }
        return result
    }

    private func badgePaint(_ image: NSImage, forPill pill: CGRect, labelColor: NSColor) -> LoomContextPaint? {
        guard let mask = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let iconSize = image.size
        guard iconSize.width > 0, iconSize.height > 0 else { return nil }
        let hInset = max(5.0, (pill.height * 0.3).rounded())
        let vInset = max(4.0, (pill.height * 0.2).rounded())
        let rect = CGRect(x: pill.maxX - iconSize.width - hInset, y: pill.minY + vInset,
                          width: iconSize.width, height: iconSize.height)
        return .imageMask(mask, rect, .coreGraphics(labelColor.cgColor))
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
        let dots = [-gap, 0, gap].map { offset in
            let dot = CGRect(x: circle.midX + offset - dotRadius, y: circle.midY - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
            return LoomContextPaint.fill(.ellipse(dot), .coreGraphics(tint.cgColor))
        }
        return .isolated([stroke] + dots)
    }
}
