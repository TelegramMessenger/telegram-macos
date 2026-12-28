import Foundation
import LoomCore
import TelegramRust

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

private final class TextRevealHandle {
    private let lock = NSLock()
    private let textItem: InstantPageTextItem
    private var id: UInt64?

    init(_ textItem: InstantPageTextItem) { self.textItem = textItem }
    deinit { if let id { _ = loom_bridge_free(id) } }

    func handle() -> UInt64? {
        lock.lock(); defer { lock.unlock() }
        if let id { return id }
        var words: [UInt64] = [UInt64(textItem.lines.count)]
        for line in textItem.lines {
            words += [Double(line.frame.minX).bitPattern, Double(line.frame.maxY).bitPattern, Double(textItem.visualLineFrame(line).maxX).bitPattern]
            if let chars = line.characterRects {
                words.append(UInt64(chars.count))
                for (index, rect) in chars.enumerated() {
                    words += [Double(rect.width).bitPattern, Double(line.line.offset(at: line.range.location + index)).bitPattern]
                }
            } else {
                words += [UInt64(bitPattern: Int64(-1) - Int64(max(0, line.range.length))), Double(line.frame.width).bitPattern]
            }
        }
        id = telegram_text_reveal_open(0, words, words.count * 8).object
        return id
    }

    func reveal(_ budgets: [Int]) -> [(count: Int, width: CGFloat, height: CGFloat)] {
        guard !budgets.isEmpty, let id = handle() else { return [] }
        let input = budgets.map { Int64($0) }
        var out = [UInt64](repeating: 0, count: budgets.count * 3)
        guard telegram_text_reveal_run(id, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else { return [] }
        return (0 ..< budgets.count).map { (Int(out[$0 * 3]), CGFloat(Double(bitPattern: out[$0 * 3 + 1])), CGFloat(Double(bitPattern: out[$0 * 3 + 2]))) }
    }

    func reveal(_ budget: Int) -> (count: Int, width: CGFloat, height: CGFloat) { reveal([budget]).first ?? (0, 0, 0) }
}

extension InstantPageV2RevealCostMap {
    fileprivate struct Entry {
        enum Kind {
            case text(TextRevealHandle), nonText, codeBlock(TextRevealHandle)
            case details(title: TextRevealHandle, body: InstantPageV2RevealCostMap?)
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
    public func revealedContentSize(revealedCount: Int, layout: InstantPageV2Layout, draftCursors: [DraftSegmentKey: Int] = [:]) -> CGSize {
        let bounds = self.revealedBounds(revealedCount: revealedCount, layout: layout, draftCursors: draftCursors)
        guard bounds.maxY > 0.0 else { return .zero }
        let closingPad = max(0.0, layout.contentSize.height - (layout.items.map(\.frame.maxY).max() ?? 0.0))
        return CGSize(width: min(layout.contentSize.width, max(0.0, bounds.maxX)), height: bounds.maxY + closingPad)
    }

    public func revealedItemsMaxY(revealedCount: Int, layout: InstantPageV2Layout, draftCursors: [DraftSegmentKey: Int] = [:]) -> CGFloat {
        max(0.0, self.revealedBounds(revealedCount: revealedCount, layout: layout, draftCursors: draftCursors).maxY)
    }

    private func revealedBounds(revealedCount: Int, layout: InstantPageV2Layout, draftCursors: [DraftSegmentKey: Int]) -> CGRect {
        let firstUnfinished = self.firstUnfinishedDraftSegment(draftCursors)
        return computeRevealedBounds(items: layout.items, entries: self.topLevelEntries) {
            self.itemCursor(at: $0, revealedCount: revealedCount, draftCursors: draftCursors, firstUnfinishedSegment: firstUnfinished)
        }
    }
}

private func computeRevealedBounds(items: [InstantPageV2LaidOutItem], entries: [InstantPageV2RevealCostMap.Entry], cursor: (Int) -> Int?) -> CGRect {
    var bounds: CGRect?
    for i in 0 ..< min(items.count, entries.count) {
        guard let count = cursor(i), let extent = revealedExtent(entry: entries[i], item: items[i], revealedCount: count) else { continue }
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
    case let .text(handle):
        if revealedCount <= start { return nil }
        if revealedCount >= end { return item.frame }
        if case .text = item {
            let measured = handle.reveal(revealedCount - start)
            return CGRect(x: item.frame.minX, y: item.frame.minY, width: measured.width, height: measured.height)
        }
        return item.frame
    case .nonText:
        if revealedCount < end { return nil }
        return item.frame
    case .codeBlock:
        if revealedCount < start { return nil }
        return item.frame
    case let .details(_, body):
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
            kind = .text(TextRevealHandle(text.textItem))
        case let .codeBlock(block):
            cursor += textInkWidth(block.textItem)
            kind = .codeBlock(TextRevealHandle(block.textItem))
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
            kind = .details(title: TextRevealHandle(details.titleTextItem), body: body)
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

public struct InstantPageV2RevealPlan {
    public let delay: Double?
    public let kept: [Int]?
    public let animations: [Int: [(time: Double, count: Int)]]
}

extension InstantPageV2RevealCostMap {
    private func appendRevealItems(_ layout: InstantPageV2Layout, to words: inout [UInt64], minimum: (DraftSegmentKey?) -> Int) -> Bool {
        guard layout.items.count == topLevelEntries.count else { return false }
        words.append(UInt64(topLevelEntries.count))
        let main = draftSegments.isEmpty ? minimum(nil) : 0
        let cursors = draftSegments.map { $0.noAnimate ? Int.max : $0.start + min($0.cost, max(0, minimum($0.key))) }
        for (i, item) in layout.items.enumerated() {
            let lower = itemSegments.indices.contains(i) ? cursors[itemSegments[i]] : main
            let entry = topLevelEntries[i], frame = item.frame
            words += [UInt64(entry.start), UInt64(entry.end), Double(frame.minX).bitPattern, Double(frame.minY).bitPattern,
                      Double(frame.width).bitPattern, Double(frame.height).bitPattern]
            switch (entry.kind, item) {
            case (.nonText, _): words.append(0)
            case (.codeBlock, _): words.append(2)
            case let (.text(handle), .text(block)):
                if block.isThinking { words.append(1); continue }
                if entry.end <= lower { words += [3, 0]; continue }
                guard let id = handle.handle() else { return false }
                words += [6, id]
            case let (.table(rows), .table(table)):
                words += [4, Double(table.titleFrame?.height ?? 0).bitPattern, UInt64(rows.count)]
                for row in rows { words += [UInt64(row.startCount), Double(row.maxY).bitPattern] }
            case let (.details(_, body), .details(block)):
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

    public func revealPlan(layout: InstantPageV2Layout, main: [(time: Double, count: Int)],
                           segments: [DraftSegmentKey: [(time: Double, count: Int)]],
                           pieces: [(top: Int?, kind: UInt8)]) -> InstantPageV2RevealPlan? {
        var words = [Double(layout.contentSize.width).bitPattern, Double(layout.contentSize.height).bitPattern]
        words.reserveCapacity(12 * layout.items.count + pieces.count + 64)
        guard appendRevealItems(layout, to: &words, minimum: { key in
            (key.flatMap { segments[$0] } ?? main).lazy.map(\.count).min() ?? 0
        }) else { return nil }
        words.append(UInt64(draftSegments.count))
        func append(_ samples: [(time: Double, count: Int)]) {
            words.append(UInt64(samples.count))
            for s in samples { words += [s.time.bitPattern, UInt64(bitPattern: Int64(s.count))] }
        }
        if draftSegments.isEmpty { append(main) }
        for group in draftSegments {
            words += [UInt64(group.endIndex), group.noAnimate ? 1 : 0]
            append(segments[group.key] ?? [])
        }
        words.append(UInt64(pieces.count))
        for piece in pieces {
            if let top = piece.top, piece.kind != 0, layout.items.indices.contains(top) {
                words.append(UInt64(top) << 2 | UInt64(piece.kind))
            } else {
                words.append(0)
            }
        }
        guard let bytes = telegram_reveal_plan(0, words, words.count * 8).bytes else { return nil }
        var offset = 0
        func next() -> UInt64? {
            guard bytes.count - offset >= 8 else { return nil }
            defer { offset += 8 }
            return (0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[offset + $1]) << (8 * $1) }
        }
        guard let first = next() else { return nil }
        let delay = first == 0 ? nil : Double(bitPattern: first)
        if bytes.count == 8 && !pieces.isEmpty { return InstantPageV2RevealPlan(delay: delay, kept: nil, animations: [:]) }
        var kept: [Int] = [], animations: [Int: [(time: Double, count: Int)]] = [:]
        kept.reserveCapacity(pieces.count)
        for index in pieces.indices {
            guard let count = next() else { return nil }
            if count == UInt64.max { continue }
            kept.append(index)
            if count == 0 { continue }
            guard pieces[index].kind == 1, count <= (bytes.count - offset) / 16 else { return nil }
            var track: [(time: Double, count: Int)] = []
            track.reserveCapacity(Int(count))
            for _ in 0 ..< count {
                guard let time = next(), let value = next(), let n = Int(exactly: value) else { return nil }
                track.append((Double(bitPattern: time), n))
            }
            animations[index] = track
        }
        return offset == bytes.count ? InstantPageV2RevealPlan(delay: delay, kept: kept, animations: animations) : nil
    }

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
    case let (.text(handle), .text(block)):
        if block.isThinking { return revealedCount >= start ? .full : .hidden }
        if revealedCount >= end { return .full }
        if revealedCount <= start { return .hidden }
        return .clipText(charCount: handle.reveal(revealedCount - start).count)
    case let (.codeBlock(handle), .codeBlock):
        if revealedCount < start { return .hidden }
        if revealedCount >= end { return .full }
        return .clipText(charCount: handle.reveal(revealedCount - start).count)
    case (.nonText, _):
        return revealedCount >= end ? .full : .hidden
    case let (.details(title, body), .details(block)):
        let width = textInkWidth(block.titleTextItem), local = max(0, min(revealedCount - start, width))
        let count = local >= width ? block.titleTextItem.text.length : title.reveal(local).count
        return .details(titleCharacterCount: count, body: body, cursor: revealedCount, isVisible: revealedCount > start)
    case (.table, .table):
        if revealedCount <= start { return .hidden }
        return revealedCount >= end ? .full : .table
    default: return .full
    }
}
