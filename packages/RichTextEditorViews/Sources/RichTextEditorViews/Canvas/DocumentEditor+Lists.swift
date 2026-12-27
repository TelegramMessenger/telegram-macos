import Colors; import Foundation; import LoomCore; import LoomUI; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
    func listOrdinals(before end: Int) -> [Int] {
        var levels: [(depth: Int, count: Int)] = []
        return boxes[..<end].map { box in
            guard let list = (box as? BlockBox)?.listMembership else {
                levels.removeAll(keepingCapacity: true)
                return 0
            }
            let depth = max(0, list.level)
            while let current = levels.last, current.depth > depth { levels.removeLast() }
            let previous = levels.last?.depth == depth ? levels.removeLast().count : 0
            let count = list.marker == .ordered ? previous + 1 : 0
            levels.append((depth, count))
            return count
        }
    }

    func indentTextBehindLongNumbers() {
        let paragraphs = zip(boxes, listOrdinals(before: boxes.count)).compactMap { box, ordinal in (box as? BlockBox).map { ($0, ordinal) } }
        let markers = paragraphs.compactMap { box, ordinal in ordinal > 1 ? [ordinal, box.listMembership?.level ?? 0] : nil }
        if markers != countedMarkers.markers {
            countedMarkers = (markers, RichEditorLoom.evaluate("rich.editor.block-decorations", "countExtraCharacters", [markers],
                                                               output: "extraCharacters") ?? [])
        }
        var counts = countedMarkers.extraCharacters.makeIterator(), digits: [ParagraphStyleName: CGFloat] = [:]
        for (box, ordinal) in paragraphs {
            guard ordinal > 1, let count = counts.next(), count > 0 else {
                box.setExtraIndent(0)
                continue
            }
            let digit = digits[box.style] ?? LoomCoreTextBackend.Label("0", font: mapper.styleSheet.font(for: box.style, attributes: .plain)).size.width
            digits[box.style] = digit
            box.setExtraIndent(CGFloat(count) * digit)
        }
    }

    func toggleChecklist(_ box: BlockBox) {
        guard var membership = box.listMembership, membership.marker == .checklist else { return }
        editing {
            membership.checked = !(membership.checked ?? false)
            box.listMembership = membership
        }
        needsDisplay = true
    }

    public func setList(_ marker: ListMarker?) {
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
