import Foundation
import LoomCore

public struct InstantPageV2RevealCostMap {
    public let total: Int
    fileprivate let topLevelEntries: [Entry]
    public let draftSegments: [DraftSegment]
    private let itemSegments: [Int]

    public enum DraftSegmentKey: Hashable {
        case group(id: String, occurrence: Int)
        case anonymousGroup(Int)
        case ungrouped(Int)
    }

    public struct DraftSegment {
        public let key: DraftSegmentKey
        public let cost: Int
        public let noAnimate: Bool
        public let endIndex: Int
        fileprivate let start: Int
    }

    fileprivate init(total: Int, topLevelEntries: [Entry], draftSegments: [DraftSegment] = [], itemSegments: [Int] = []) {
        self.total = total
        self.topLevelEntries = topLevelEntries
        self.draftSegments = draftSegments
        self.itemSegments = itemSegments
    }

    private func firstUnfinishedDraftSegment(_ draftCursors: [DraftSegmentKey: Int]) -> Int {
        return self.draftSegments.firstIndex {
            !$0.noAnimate && draftCursors[$0.key, default: 0] < $0.cost
        } ?? self.draftSegments.count
    }

    private func itemCursor(at index: Int, revealedCount: Int, draftCursors: [DraftSegmentKey: Int], firstUnfinishedSegment: Int) -> Int? {
        guard index < self.itemSegments.count else {
            return revealedCount
        }
        let segmentIndex = self.itemSegments[index]
        let segment = self.draftSegments[segmentIndex]
        if segment.noAnimate {
            return segmentIndex < firstUnfinishedSegment ? Int.max : nil
        }
        return segment.start + min(segment.cost, draftCursors[segment.key, default: 0])
    }
}

extension InstantPageV2RevealCostMap {
    fileprivate struct Entry {
        enum Kind {
            case text, nonText, codeBlock
            case details(body: InstantPageV2RevealCostMap?)
            case table(rows: [TableRow])
        }

        let start: Int
        let end: Int
        let kind: Kind
    }

    fileprivate struct TableRow {
        let startCount: Int
        let maxY: CGFloat
    }
}


private func textInkWidth(_ textItem: InstantPageTextItem) -> Int {
    var total: CGFloat = 0.0
    for line in textItem.lines {
        if let chars = line.characterRects {
            for r in chars where !r.isEmpty {
                total += r.width
            }
        } else {
            total += line.frame.width
        }
    }
    return max(0, Int(total.rounded()))
}

private func itemWidthCost(_ item: InstantPageV2LaidOutItem) -> Int {
    return max(0, Int(item.frame.width.rounded()))
}

private func charCountForWidthBudget(textItem: InstantPageTextItem, widthBudget: Int) -> Int {
    var remaining = CGFloat(widthBudget)
    var count = 0
    for line in textItem.lines {
        if remaining <= 0 { break }
        if let chars = line.characterRects {
            for rect in chars {
                let width = max(0, rect.width)
                guard remaining >= width else { return count }
                remaining -= width
                count += 1
            }
        } else {
            if remaining < line.frame.width {
                let fraction = remaining / max(line.frame.width, 0.001)
                return count + Int((CGFloat(line.range.length) * fraction).rounded(.down))
            }
            count += line.range.length
            remaining -= line.frame.width
        }
    }
    return count
}

extension InstantPageV2Layout {
    public func computeRevealCostMap() -> InstantPageV2RevealCostMap {
        var cursor = 0
        let entries = computeEntries(items: self.items, cursor: &cursor)
        guard !self.draftGroupItems.isEmpty else {
            return InstantPageV2RevealCostMap(total: cursor, topLevelEntries: entries)
        }

        var segments: [InstantPageV2RevealCostMap.DraftSegment] = []
        var itemSegments: [Int] = []
        var idOccurrences: [String: Int] = [:]
        var anonymousCount = 0
        var ungroupedCount = 0

        func append(_ range: Range<Int>, key: InstantPageV2RevealCostMap.DraftSegmentKey, noAnimate: Bool = false) {
            let start = entries[range.lowerBound].start
            let end = range.upperBound < entries.count ? entries[range.upperBound].start : cursor
            itemSegments.append(contentsOf: repeatElement(segments.count, count: range.count))
            segments.append(.init(key: key, cost: end - start, noAnimate: noAnimate, endIndex: range.upperBound, start: start))
        }

        for (group, range) in self.draftGroupItems {
            if range.lowerBound > itemSegments.count {
                append(itemSegments.count ..< range.lowerBound, key: .ungrouped(ungroupedCount))
                ungroupedCount += 1
            }
            let key: InstantPageV2RevealCostMap.DraftSegmentKey
            if let id = group.id {
                let occurrence = idOccurrences[id, default: 0]
                key = .group(id: id, occurrence: occurrence)
                idOccurrences[id] = occurrence + 1
            } else {
                key = .anonymousGroup(anonymousCount)
                anonymousCount += 1
            }
            append(range, key: key, noAnimate: group.noAnimate)
        }
        if itemSegments.count < entries.count {
            append(itemSegments.count ..< entries.count, key: .ungrouped(ungroupedCount))
        }
        return InstantPageV2RevealCostMap(total: cursor, topLevelEntries: entries, draftSegments: segments, itemSegments: itemSegments)
    }
}

extension InstantPageV2RevealCostMap {
    public func appendRevealItems(_ layout: InstantPageV2Layout, to words: inout [UInt64], minimum: (DraftSegmentKey?) -> Int) -> Bool {
        guard layout.items.count == topLevelEntries.count else { return false }
        words.append(UInt64(topLevelEntries.count))
        let main = draftSegments.isEmpty ? minimum(nil) : 0
        let cursors = draftSegments.map { $0.noAnimate ? Int.max : $0.start + min($0.cost, max(0, minimum($0.key))) }
        for (i, item) in layout.items.enumerated() {
            let lower = itemSegments.indices.contains(i) ? cursors[itemSegments[i]] : main
            let entry = topLevelEntries[i]
            let frame = item.frame
            words += [UInt64(entry.start), UInt64(entry.end), Double(frame.minX).bitPattern, Double(frame.minY).bitPattern,
                      Double(frame.width).bitPattern, Double(frame.height).bitPattern]
            switch (entry.kind, item) {
            case (.nonText, _): words.append(0)
            case (.codeBlock, _): words.append(2)
            case let (.text, .text(block)):
                if block.isThinking { words.append(1); continue }
                if entry.end <= lower { words += [3, 0]; continue }
                words += [3, UInt64(block.textItem.lines.count)]
                for line in block.textItem.lines {
                    words += [Double(line.frame.minX).bitPattern, Double(line.frame.maxY).bitPattern,
                              Double(block.textItem.visualLineFrame(line).maxX).bitPattern]
                    if let chars = line.characterRects {
                        words += [1, UInt64(chars.count)]
                        for (i, rect) in chars.enumerated() {
                            let x = line.line.offset(at: line.range.location + i)
                            words.append(Double(rect.width).bitPattern)
                            words.append(Double(x).bitPattern)
                        }
                    } else {
                        guard line.range.length >= 0 else { return false }
                        words += [0, UInt64(line.range.length), Double(line.frame.width).bitPattern]
                    }
                }
            case let (.table(rows), .table(table)):
                words += [4, Double(table.titleFrame?.height ?? 0).bitPattern, UInt64(rows.count)]
                for row in rows { words += [UInt64(row.startCount), Double(row.maxY).bitPattern] }
            case let (.details(body), .details(block)):
                words += [5, Double(block.titleFrame.maxY).bitPattern]
                if let body, let inner = block.innerLayout, block.isExpanded {
                    guard body.appendRevealItems(inner, to: &words, minimum: { _ in lower }) else { return false }
                } else {
                    words.append(0)
                }
            default: return false
            }
        }
        return true
    }

    public func revealedContentSize(revealedCount: Int, layout: InstantPageV2Layout, draftCursors: [DraftSegmentKey: Int] = [:]) -> CGSize {
        let bounds = self.revealedBounds(revealedCount: revealedCount, layout: layout, draftCursors: draftCursors)
        if bounds.maxY <= 0.0 {
            return CGSize(width: 0.0, height: 0.0)
        }
        let lastItemMaxY = layout.items.map { $0.frame.maxY }.max() ?? 0.0
        let closingPad = max(0.0, layout.contentSize.height - lastItemMaxY)
        let width = min(layout.contentSize.width, max(0.0, bounds.maxX))
        return CGSize(width: width, height: bounds.maxY + closingPad)
    }

    public func revealedItemsMaxY(revealedCount: Int, layout: InstantPageV2Layout, draftCursors: [DraftSegmentKey: Int] = [:]) -> CGFloat {
        let bounds = self.revealedBounds(revealedCount: revealedCount, layout: layout, draftCursors: draftCursors)
        return max(0.0, bounds.maxY)
    }

    private func revealedBounds(revealedCount: Int, layout: InstantPageV2Layout, draftCursors: [DraftSegmentKey: Int]) -> CGRect {
        let firstUnfinished = self.firstUnfinishedDraftSegment(draftCursors)
        return computeRevealedBounds(items: layout.items, entries: self.topLevelEntries) { index in
            self.itemCursor(at: index, revealedCount: revealedCount, draftCursors: draftCursors, firstUnfinishedSegment: firstUnfinished)
        }
    }
}

private func computeRevealedBounds(items: [InstantPageV2LaidOutItem], entries: [InstantPageV2RevealCostMap.Entry], cursor: (Int) -> Int?) -> CGRect {
    var bounds: CGRect?
    for (i, (item, entry)) in zip(items, entries).enumerated() {
        guard let count = cursor(i), let extent = revealedExtent(entry: entry, item: item, revealedCount: count) else {
            continue
        }
        bounds = bounds?.union(extent) ?? extent
    }
    return bounds ?? .zero
}

private func revealedExtent(entry: InstantPageV2RevealCostMap.Entry, item: InstantPageV2LaidOutItem, revealedCount: Int) -> CGRect? {
    if revealedCount == Int.max { return item.frame }
    if case let .text(textItem) = item, textItem.isThinking {
        if case .text = entry.kind {
            return revealedCount >= entry.start ? item.frame : nil
        }
        return item.frame
    }
    let (start, end) = (entry.start, entry.end)
    switch entry.kind {
    case .text:
        if revealedCount <= start { return nil }
        if revealedCount >= end { return item.frame }
        if case let .text(textItem) = item {
            return revealedTextExtent(textItem: textItem.textItem, itemFrame: item.frame, localRevealedCount: revealedCount - start)
        }
        return item.frame
    case .nonText:
        if revealedCount < end { return nil }
        return item.frame
    case .codeBlock:
        if revealedCount < start { return nil }
        return item.frame
    case let .details(body):
        if revealedCount <= start { return nil }
        if case let .details(detailsItem) = item {
            var bounds = CGRect(
                x: detailsItem.frame.minX,
                y: detailsItem.frame.minY,
                width: detailsItem.frame.width,
                height: detailsItem.titleFrame.maxY
            )
            if let body, let innerLayout = detailsItem.innerLayout, detailsItem.isExpanded {
                let bodyBounds = computeRevealedBounds(
                    items: innerLayout.items,
                    entries: body.topLevelEntries
                ) { _ in revealedCount }
                if !bodyBounds.isEmpty {
                    bounds = bounds.union(bodyBounds.offsetBy(
                        dx: detailsItem.frame.minX,
                        dy: detailsItem.frame.minY + detailsItem.titleFrame.maxY
                    ))
                }
            }
            return bounds
        }
        return item.frame
    case let .table(rows):
        if revealedCount <= start { return nil }
        if revealedCount >= end { return item.frame }
        if case let .table(table) = item {
            let gridOffsetY = table.titleFrame?.height ?? 0.0
            var height = gridOffsetY
            for row in rows {
                guard revealedCount >= row.startCount else { break }
                height = max(height, gridOffsetY + row.maxY)
            }
            return CGRect(x: table.frame.minX, y: table.frame.minY, width: table.frame.width, height: height)
        }
        return item.frame
    }
}

private func revealedTextExtent(textItem: InstantPageTextItem, itemFrame: CGRect, localRevealedCount: Int) -> CGRect {
    var remaining = CGFloat(localRevealedCount)
    var height: CGFloat = 0, right: CGFloat = 0
    lines: for line in textItem.lines {
        if remaining <= 0 { break }
        height = max(height, line.frame.maxY)
        if let chars = line.characterRects {
            var sum: CGFloat = 0
            for (i, rect) in chars.enumerated() {
                let width = max(0, rect.width)
                guard sum + width <= remaining else {
                    right = max(right, line.frame.minX + line.line.offset(at: line.range.location + i))
                    break lines
                }
                sum += width
            }
            remaining -= sum
        } else {
            if remaining < line.frame.width {
                let fraction = remaining / max(line.frame.width, 0.001)
                right = max(right, line.frame.minX + line.frame.width * fraction)
                break
            }
            remaining -= line.frame.width
        }
        right = max(right, textItem.visualLineFrame(line).maxX)
    }
    return CGRect(x: itemFrame.minX, y: itemFrame.minY, width: right, height: height)
}

private func computeEntries(items: [InstantPageV2LaidOutItem], cursor: inout Int) -> [InstantPageV2RevealCostMap.Entry] {
    var entries: [InstantPageV2RevealCostMap.Entry] = []
    entries.reserveCapacity(items.count)
    for item in items {
        let start = cursor
        let kind: InstantPageV2RevealCostMap.Entry.Kind
        switch item {
        case let .text(text):
            if !text.isThinking {
                cursor += textInkWidth(text.textItem)
            }
            kind = .text
        case let .codeBlock(block):
            cursor += textInkWidth(block.textItem)
            kind = .codeBlock
        case let .details(details):
            cursor += textInkWidth(details.titleTextItem)
            var body: InstantPageV2RevealCostMap? = nil
            if details.isExpanded, let inner = details.innerLayout {
                var innerCursor = cursor
                let innerEntries = computeEntries(items: inner.items, cursor: &innerCursor)
                let innerTotal = innerCursor - cursor
                cursor = innerCursor
                body = InstantPageV2RevealCostMap(total: innerTotal, topLevelEntries: innerEntries)
            }
            kind = .details(body: body)
        case let .table(table):

            if let titleLayout = table.titleSubLayout {
                _ = computeEntries(items: titleLayout.items, cursor: &cursor)
            }

            let groupedByY = Dictionary(grouping: table.cells, by: { $0.frame.minY })
            let sortedRowYs = groupedByY.keys.sorted()

            var rows: [InstantPageV2RevealCostMap.TableRow] = []
            for rowY in sortedRowYs {
                let cellsInRow = (groupedByY[rowY] ?? []).sorted(by: { $0.frame.minX < $1.frame.minX })
                let rowStart = cursor
                for cell in cellsInRow {
                    let cellWidthFloor = max(0, Int(cell.frame.width.rounded()))
                    if let subLayout = cell.subLayout {
                        var cellCursor = cursor
                        _ = computeEntries(items: subLayout.items, cursor: &cellCursor)
                        cursor += max(cellCursor - cursor, cellWidthFloor)
                    } else {
                        cursor += cellWidthFloor
                    }
                }
                rows.append(.init(startCount: rowStart, maxY: cellsInRow.map { $0.frame.maxY }.max() ?? 0.0))
            }
            kind = .table(rows: rows)
        case .formula, .mediaImage, .mediaVideo, .mediaMap, .mediaPlaceholder,
             .divider, .listMarker, .blockQuoteBar, .blockQuoteDecoration, .shape, .pullQuoteMark, .anchor,
             .buttonRow, .unsupported:
            cursor += itemWidthCost(item)
            kind = .nonText
        }
        entries.append(.init(start: start, end: cursor, kind: kind))
    }
    return entries
}


public enum InstantPageV2ItemReveal {
    case full
    case hidden
    case clipText(charCount: Int)
    case details(titleCharacterCount: Int, body: InstantPageV2RevealCostMap?, cursor: Int, isVisible: Bool)
    case table
}

extension InstantPageV2RevealCostMap {
    public func resolvedReveal(revealedCount: Int, layout: InstantPageV2Layout, draftCursors: [DraftSegmentKey: Int] = [:]) -> [InstantPageV2ItemReveal] {
        let firstUnfinished = self.firstUnfinishedDraftSegment(draftCursors)
        return layout.items.enumerated().map { index, item in
            guard index < topLevelEntries.count else { return .full }
            guard let cursor = self.itemCursor(at: index, revealedCount: revealedCount, draftCursors: draftCursors,
                                               firstUnfinishedSegment: firstUnfinished) else { return .hidden }
            return resolveEntry(topLevelEntries[index], item: item, revealedCount: cursor)
        }
    }
}

private func resolveEntry(_ entry: InstantPageV2RevealCostMap.Entry, item: InstantPageV2LaidOutItem, revealedCount: Int) -> InstantPageV2ItemReveal {
    if revealedCount == Int.max { return .full }
    let (start, end) = (entry.start, entry.end)
    switch (entry.kind, item) {
    case let (.text, .text(block)):
        if block.isThinking { return revealedCount >= start ? .full : .hidden }
        if revealedCount >= end { return .full }
        if revealedCount <= start { return .hidden }
        return .clipText(charCount: charCountForWidthBudget(textItem: block.textItem, widthBudget: revealedCount - start))
    case let (.codeBlock, .codeBlock(block)):
        if revealedCount < start { return .hidden }
        if revealedCount >= end { return .full }
        return .clipText(charCount: charCountForWidthBudget(textItem: block.textItem, widthBudget: revealedCount - start))
    case (.nonText, _):
        return revealedCount >= end ? .full : .hidden
    case let (.details(body), .details(block)):
        let title = block.titleTextItem
        let width = textInkWidth(title)
        let local = max(0, min(revealedCount - start, width))
        let count = local >= width ? title.text.length : charCountForWidthBudget(textItem: title, widthBudget: local)
        return .details(titleCharacterCount: count, body: body, cursor: revealedCount, isVisible: revealedCount > start)
    case (.table, .table):
        if revealedCount <= start { return .hidden }
        return revealedCount >= end ? .full : .table
    default: return .full
    }
}
