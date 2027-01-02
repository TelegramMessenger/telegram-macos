import Colors; import Foundation; import LoomApp; import PlatformServices
import EditorButtonLayout
import RichTextEditorCore

public enum RichTextEditorButtonBadges {
    public static var provider: ((ButtonRef) -> LoomPixelImage?)?
}

@available(macOS 12, *)
final class ButtonRowBox {
    let id: BlockID
    let mapper: AttributedStringMapper
    private(set) var buttons: [ButtonRef]
    private(set) var alignment: ButtonRowAlignment

    var frame: CGRect = .zero
    var nodeStart: Int = 0

    private(set) var pillFrames: [CGRect] = []
    private(set) var menuButtonFrame: CGRect = .zero
    private(set) var attachments: [ButtonTextAttachment] = []
    private var packedHeight: CGFloat = 0.0
    private var layoutWidth: CGFloat = 0.0

    static let layout = ButtonRowLayout(
        height: BlockMetrics.shared["buttonHeight"],
        spacing: BlockMetrics.shared["buttonSpacing"],
        limit: Int(BlockMetrics.shared["buttonLimit"]),
        padding: BlockMetrics.shared["buttonPadding"],
        minimumPadding: BlockMetrics.shared["buttonMinimumPadding"]
    )
    static let badgeReserve = BlockMetrics.shared["buttonBadge"]
    static let profileBadgeReserve = BlockMetrics.shared["buttonProfileBadge"]
    private static let menuButtonSide = BlockMetrics.shared["buttonMenuSide"]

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
        let reserve = showsMenuAffordance ? Self.menuButtonSide + Self.layout.spacing : 0
        let packed = richTextPackButtonRow(
            buttons: buttons,
            alignment: alignment,
            availableWidth: max(0.0, width - reserve),
            isRTL: false,
            mapper: mapper
        )
        attachments = packed.attachments
        pillFrames = packed.frames
        packedHeight = max(packed.totalHeight, Self.layout.height)
        layoutMenuButton(availableWidth: max(0.0, width), rowHeight: Self.layout.height)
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
        let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        return ButtonRowLayout.nearestIndex(to: local, in: pillFrames)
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
    var nodeSize: Int { max(1, buttons.count) + 2 }

    var height: CGFloat { packedHeight }

    func setWidth(_ width: CGFloat) { repack(width: width) }

    func currentBlock() -> Block {
        .buttonRow(ButtonRowBlock(id: id, buttons: buttons, alignment: alignment))
    }

    func closestPosition(toCanvasPoint point: CGPoint) -> Int {
        guard let index = nearestPillIndex(toCanvasPoint: point) else {
            return nodeStart + 1
        }
        return nodeStart + 1 + index
    }

    func leafRegions() -> [LeafTextRegion] { [] }
}
