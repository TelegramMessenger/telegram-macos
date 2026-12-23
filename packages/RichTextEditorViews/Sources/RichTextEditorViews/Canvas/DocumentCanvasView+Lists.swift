import Foundation
import LoomCore
import PlatformServices
import LoomUI
import RichTextEditorCore

struct DocumentListLabel: Equatable {
    let marker: ListMarker
    let level: Int
    let ordinal: Int
    let checked: Bool

    static func values(for ids: Set<BlockID>, in rows: [(id: BlockID, membership: ListMembership?)]) -> [BlockID: Self] {
        var values: [BlockID: Self] = [:]
        var levels: [(depth: Int, count: Int)] = []
        for row in rows {
            guard let membership = row.membership else {
                levels.removeAll(keepingCapacity: true)
                continue
            }
            let depth = max(0, membership.level)
            while let current = levels.last, current.depth > depth {
                levels.removeLast()
            }
            let previous = levels.last?.depth == depth ? levels.removeLast().count : 0
            let count = membership.marker == .ordered ? previous + 1 : 0
            levels.append((depth, count))
            if ids.contains(row.id) {
                values[row.id] = Self(marker: membership.marker, level: depth, ordinal: count, checked: membership.checked == true)
            }
        }
        return values
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func listMarkerLabels() -> [BlockID: String] {
        ListNumbering.labels(for: boxes.map { box in
            ParagraphBlock(id: box.id, list: (box as? BlockBox)?.listMembership)
        })
    }

    struct ListMarkerDraw: Equatable {
        let label: String
        let origin: CGPoint
        let font: LoomFont
        let id: BlockID
        let checkboxRect: CGRect?
        let checked: Bool
        let marker: ListMarker
        let level: Int
    }

    private func forEachListMarker(in range: Range<Int>, labels: [BlockID: String], _ visit: (ListMarkerDraw) -> Void) {
        for index in range {
            guard let paragraph = boxes[index] as? BlockBox, let list = paragraph.listMembership else { continue }
            let font = mapper.styleSheet.font(for: paragraph.style, attributes: .plain)
            let x = paragraph.textOrigin.x + StyleSheet.listIndentStep * CGFloat(list.level)
            let baseline = paragraph.textOrigin.y + paragraph.listMarkerBaselineFromTop(ascender: font.ascender, descender: font.descender)
            let origin = CGPoint(x: x, y: baseline - font.ascender)
            let size = StyleSheet.checkboxSize
            let checkbox = list.marker == .checklist
                ? CGRect(x: x, y: baseline - font.capHeight / 2 - size / 2, width: size, height: size)
                : nil
            visit(ListMarkerDraw(label: labels[paragraph.id] ?? "", origin: origin, font: font as LoomFont, id: paragraph.id,
                                 checkboxRect: checkbox, checked: list.checked ?? false, marker: list.marker, level: list.level))
        }
    }

    func listMarkerDraws() -> [ListMarkerDraw] {
        var result: [ListMarkerDraw] = []
        forEachListMarker(in: boxes.indices, labels: listMarkerLabels()) { result.append($0) }
        return result
    }

    func listMarkerPaint(in viewport: CGRect) -> [LoomContextPaint] {
        let range = root.visibleRange(in: viewport)
        var markers: [ListMarkerDraw] = []
        forEachListMarker(in: range, labels: [:]) { markers.append($0) }
        let orderedIDs = Set(markers.lazy.filter { $0.marker == .ordered }.map(\.id))
        let labels = orderedIDs.isEmpty ? [:] : DocumentListLabel.values(for: orderedIDs, in: boxes.map {
            ($0.id, ($0 as? BlockBox)?.listMembership)
        })
        return listMarkerInk.paint(markers, orderedLabels: labels, size: bounds.size, accent: editorAppearance.linkColor.cgColor,
                                  label: PlatformSystemColor.label.ink, outline: PlatformSystemColor.secondaryLabel.ink)
    }

    func checklistBox(atCanvasPoint point: CGPoint) -> BlockBox? {
        var hit: BlockBox?
        forEachListMarker(in: boxes.indices, labels: [:]) { marker in
            guard hit == nil, let rect = marker.checkboxRect,
                  rect.insetBy(dx: -4, dy: -4).contains(point) else { return }
            hit = boxes.first(where: { $0.id == marker.id }) as? BlockBox
        }
        return hit
    }

    func toggleChecklist(_ box: BlockBox) {
        guard var membership = box.listMembership, membership.marker == .checklist else { return }
        editing {
            membership.checked = !(membership.checked ?? false)
            box.listMembership = membership
        }
        needsDisplay = true
    }

    func setList(_ marker: ListMarker?) {
        guard !boxes.isEmpty else { return }
        editing {
            var newBoxes: [CanvasBlock] = []
            var lastCreated: BlockBox? = nil
            for box in boxes {
                guard let p = box as? BlockBox else { newBoxes.append(box); continue }
                let boxLo = p.textStart, boxHi = p.textStart + p.textLength
                guard selectionTouchesRange(lo: boxLo, hi: boxHi) else { newBoxes.append(box); continue }
                if let marker = marker {
                    let checked: Bool? = marker == .checklist ? (p.listMembership?.checked ?? false) : nil
                    let membership = ListMembership(marker: marker, level: p.listMembership?.level ?? 0, checked: checked)
                    let paragraph = p.currentParagraph()
                    var lineStart = boxLo
                    var lines: [(runs: [TextRun], listed: Bool)] = []
                    for runs in splitRunsOnNewlines(paragraph.runs) {
                        let length = runs.reduce(0) { $0 + ($1.text as NSString).length }
                        if length > 0 {
                            lines.append((runs, selectionTouchesRange(lo: lineStart, hi: lineStart + length)))
                        }
                        lineStart += length + 1
                    }
                    if !lines.contains(where: { $0.listed }) {
                        lines = lines.map { (runs: $0.runs, listed: true) }
                    }
                    if lines.count > 1 {
                        for line in lines {
                            let item = ParagraphBlock(id: BlockID.generate(), style: paragraph.style,
                                                      paragraph: paragraph.paragraph,
                                                      list: line.listed ? membership : p.listMembership, runs: line.runs)
                            let itemBox = BlockBox(paragraph: item, mapper: p.mapper, width: effectiveWidth)
                            newBoxes.append(itemBox)
                            if line.listed { lastCreated = itemBox }
                        }
                        continue
                    }
                    p.listMembership = membership
                } else {
                    p.listMembership = nil
                }
                restyle(p)
                newBoxes.append(p)
            }
            boxes = newBoxes
            recomputeSpans()
            if let last = lastCreated {
                anchor = last.textStart + last.textLength
                head = anchor
            }
        }
    }

    func restyle(_ box: BlockBox) {
        let ps = box.mapper.styleSheet.paragraphStyle(for: box.style, attributes: box.paragraphAttributes,
                                                      list: box.listMembership)
        guard box.layout.length > 0 else { return }
        box.layout.setParagraphStyle(ps, always: true)
    }
}
