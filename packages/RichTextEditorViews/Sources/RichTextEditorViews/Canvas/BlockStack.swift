import Foundation
import LoomApp
import LoomTelegram
import RichTextEditorCore

@available(macOS 12, *)
struct BlockMetrics: LoomArgument {
    enum Kind: Int, CaseIterable { case edge, text, list, paragraph, framed, buttons, media }

    static let shared: BlockMetrics = {
        guard let metrics: BlockMetrics = RichEditorLoom.evaluate("rich.editor.block-metrics", "measure", [Kind.allCases.map(String.init(describing:))],
                                                                  output: "metrics") else { preconditionFailure("Invalid block metrics") }
        return metrics
    }()

    static let pageMargin = shared["pageMargin"]
    static let maxMediaHeight = shared["maxMediaHeight"]

    private let root: [[Double]]
    private let nested: [[Double]]
    private let sizes: LoomRecord

    init?(loomArgument value: Value) {
        guard case let .record(record) = value, let root = record["root"].flatMap([[Double]].init(loomArgument:)),
              let nested = record["nested"].flatMap([[Double]].init(loomArgument:)) else { return nil }
        self.root = root
        self.nested = nested
        sizes = record
    }

    subscript(_ name: String) -> CGFloat { CGFloat(sizes[name]?.asDouble ?? 0) }

    func spacing(_ block: Kind, _ neighbor: Kind, nested: Bool) -> CGFloat {
        CGFloat((nested ? self.nested : root)[block.rawValue][neighbor.rawValue])
    }
}

@available(macOS 12, *)
final class BlockStack {
    var boxes: [CanvasBlock]
    private(set) var baseOffset: Int = 0
    private(set) var contentHeight: CGFloat = 0

    private let nested: Bool

    init(boxes: [CanvasBlock] = [], nested: Bool = false) {
        self.boxes = boxes
        self.nested = nested
    }

    var nodeSize: Int { boxes.reduce(0) { $0 + $1.nodeSize } }

    @discardableResult
    func recompute(baseOffset: Int, startingAt edited: Int? = nil) -> Int {
        self.baseOffset = baseOffset
        var pos = edited.map { boxes[$0].nodeStart - 1 } ?? baseOffset
        for box in boxes[(edited ?? 0)...] {
            if edited == nil || box.nodeStart != pos + 1 {
                box.nodeStart = pos + 1
                if edited != nil { box.recompute() }
            }
            pos += box.nodeSize
        }
        return pos - baseOffset
    }

    private func kind(_ index: Int) -> BlockMetrics.Kind {
        guard boxes.indices.contains(index) else { return .edge }
        if let paragraph = boxes[index] as? BlockBox {
            return paragraph.listMembership != nil ? .list : paragraph.isTextParagraph ? .text : .paragraph
        }
        return boxes[index] is ButtonRowBox ? .buttons : boxes[index] is CaptionedMediaBlock ? .media : .framed
    }

    private func spacing(_ index: Int, toward neighbor: Int) -> CGFloat {
        BlockMetrics.shared.spacing(kind(index), kind(neighbor), nested: nested)
    }

    var currentHeight: CGFloat {
        var total: CGFloat = 0
        for i in boxes.indices {
            total += boxes[i].height + (boxes[i] is BlockBox ? 0 : spacing(i, toward: i - 1))
        }
        return total
    }

    @discardableResult
    func layout(origin: CGPoint, width: CGFloat) -> CGFloat {
        var y = origin.y
        for i in boxes.indices {
            let box = boxes[i]
            if let b = box as? BlockBox {
                b.topInset = spacing(i, toward: i - 1)
                b.bottomInset = spacing(i, toward: i + 1)
            } else {
                y += spacing(i, toward: i - 1)
            }
            box.setWidth(width)
            let h = box.height
            box.frame = CGRect(x: origin.x, y: y, width: width, height: h)
            y += h
        }
        contentHeight = y - origin.y
        return contentHeight
    }

    private func partitionIndex(upTo end: Int, while precedes: (CanvasBlock) -> Bool) -> Int {
        var lower = 0
        var upper = end
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if precedes(boxes[middle]) {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower
    }

    func lastNodeIndex(startingAtOrBefore position: Int) -> Int? {
        let end = partitionIndex(upTo: boxes.count) { $0.nodeStart <= position }
        return end > 0 ? end - 1 : nil
    }

    func firstResultInTree<Result>(includingTables: Bool = true, includingCollapsedQuotes: Bool = true,
                                   _ visit: (BlockStack, Int, CanvasBlock) -> Result?) -> Result? {
        for (index, box) in boxes.enumerated() {
            if let result = visit(self, index, box) { return result }
            if let quote = box as? BlockQuoteBox, includingCollapsedQuotes || !quote.collapsed,
               let result = quote.children.firstResultInTree(includingTables: includingTables,
                                                             includingCollapsedQuotes: includingCollapsedQuotes, visit) {
                return result
            }
            if includingTables, let table = box as? TableBlockBox {
                for row in table.cells {
                    for cell in row {
                        if let result = cell.firstResultInTree(includingCollapsedQuotes: includingCollapsedQuotes, visit) {
                            return result
                        }
                    }
                }
            }
        }
        return nil
    }

    func containsTextLayout(where matches: (BlockLayout) -> Bool) -> Bool {
        firstResultInTree(includingCollapsedQuotes: false) { _, _, box -> Bool? in
            if let paragraph = box as? BlockBox { return matches(paragraph.layout) ? true : nil }
            if box is TableBlockBox || box is BlockQuoteBox { return nil }
            return box.leafRegions().contains { matches($0.layout) } ? true : nil
        } ?? false
    }

    func forEachVisibleTextLayout(_ visit: (BlockLayout, Int, TextNodeRef, CGPoint) -> Void) {
        let _: Void? = firstResultInTree(includingCollapsedQuotes: false) { _, _, box in
            if let paragraph = box as? BlockBox {
                visit(paragraph.layout, paragraph.globalStart, .paragraph(paragraph.id), paragraph.textOrigin)
            } else if !(box is TableBlockBox || box is BlockQuoteBox) {
                for region in box.leafRegions() {
                    visit(region.layout, region.globalStart, region.ref, region.canvasOrigin)
                }
            }
            return nil
        }
    }

    func leafRegions() -> [LeafTextRegion] { boxes.flatMap { $0.leafRegions() } }
    func visibleRange(in dirtyRect: NSRect) -> Range<Int> {
        let start = partitionIndex(upTo: boxes.count) { $0.frame.maxY < dirtyRect.minY }
        var end = start
        while end < boxes.count && boxes[end].frame.minY <= dirtyRect.maxY {
            end += 1
        }
        return start..<end
    }

    func closestPosition(toCanvasPoint point: CGPoint) -> Int {
        guard !boxes.isEmpty else { return baseOffset }
        let index = partitionIndex(upTo: boxes.count - 1) { !(point.y < $0.frame.maxY) }
        return boxes[index].closestPosition(toCanvasPoint: point)
    }
}
