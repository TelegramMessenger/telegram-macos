import Foundation
import TelegramRust

public struct InstantPageV2RevealCostMap {
    public let total: Int
    fileprivate let topLevelEntries: [Entry]
    public let draftSegments: [DraftSegment]
    private let itemSegments: [Int]
    private let handles = TextRevealHandles()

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
}

private final class TextRevealHandles {
    private let lock = NSLock()
    private var ids: [Int: UInt64] = [:]

    deinit { for id in ids.values { _ = loom_bridge_free(id) } }

    func handle(_ index: Int, _ textItem: InstantPageTextItem) -> UInt64? {
        lock.lock(); defer { lock.unlock() }
        if let id = ids[index] { return id }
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
        let id = telegram_text_reveal_open(0, words, words.count * 8).object
        ids[index] = id
        return id
    }
}

extension InstantPageV2RevealCostMap {
    fileprivate struct Entry {
        enum Kind {
            case text(InstantPageTextItem), nonText, codeBlock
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
            kind = .text(text.textItem)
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

public struct InstantPageV2RevealPlan {
    public let size: CGSize
    public let itemsMaxY: CGFloat
    public let delay: Double?
    public let kept: [Int]?
    public let animations: [Int: [(time: Double, count: Int)]]
}

extension InstantPageV2RevealCostMap {
    private func appendRevealItems(_ layout: InstantPageV2Layout, to words: inout [UInt64], range: (DraftSegmentKey?) -> ClosedRange<Int>) -> Bool {
        guard layout.items.count == topLevelEntries.count else { return false }
        words.append(UInt64(topLevelEntries.count))
        let main = draftSegments.isEmpty ? range(nil) : 0...0
        let cursors = draftSegments.map { group -> ClosedRange<Int> in
            if group.noAnimate { return Int.max...Int.max }
            let counts = range(group.key)
            func cursor(_ count: Int) -> Int { group.start + min(group.cost, max(0, count)) }
            return cursor(counts.lowerBound)...cursor(counts.upperBound)
        }
        for i in layout.items.indices {
            let item = layout.items[i], entry = topLevelEntries[i], frame = item.frame
            let limits = itemSegments.indices.contains(i) ? cursors[itemSegments[i]] : main
            words.append(UInt64(entry.start))
            words.append(UInt64(entry.end))
            words.append(Double(frame.minX).bitPattern)
            words.append(Double(frame.minY).bitPattern)
            words.append(Double(frame.width).bitPattern)
            words.append(Double(frame.height).bitPattern)
            switch (entry.kind, item) {
            case (.nonText, _): words.append(0)
            case (.codeBlock, _): words.append(2)
            case let (.text(textItem), .text(block)):
                if block.isThinking { words.append(1); continue }
                if entry.end <= limits.lowerBound || entry.start >= limits.upperBound { words.append(3); words.append(0); continue }
                guard let id = handles.handle(i, textItem) else { return false }
                words.append(6); words.append(id)
            case let (.table(rows), .table(table)):
                words += [4, Double(table.titleFrame?.height ?? 0).bitPattern, UInt64(rows.count)]
                for row in rows { words += [UInt64(row.startCount), Double(row.maxY).bitPattern] }
            case let (.details(body), .details(block)):
                words += [5, Double(block.titleFrame.maxY).bitPattern]
                if let body, let inner = block.innerLayout, block.isExpanded {
                    guard body.appendRevealItems(inner, to: &words, range: { _ in limits }) else { return false }
                } else {
                    words.append(0)
                }
            default: return false
            }
        }
        return true
    }

    public func revealBounds(revealedCount: Int, layout: InstantPageV2Layout, draftCursors: [DraftSegmentKey: Int] = [:]) -> (size: CGSize, itemsMaxY: CGFloat) {
        var segments: [DraftSegmentKey: [(time: Double, count: Int)]] = [:]
        for group in draftSegments { segments[group.key] = [(0, draftCursors[group.key, default: 0])] }
        guard let plan = revealPlan(layout: layout, main: [(0, revealedCount)], segments: segments, pieces: []) else {
            return (layout.contentSize, layout.items.map(\.frame.maxY).max() ?? 0)
        }
        return (plan.size, plan.itemsMaxY)
    }

    public func revealPlan(layout: InstantPageV2Layout, main: [(time: Double, count: Int)],
                           segments: [DraftSegmentKey: [(time: Double, count: Int)]],
                           pieces: [(top: Int?, kind: UInt8)]) -> InstantPageV2RevealPlan? {
        var words = [Double(layout.contentSize.width).bitPattern, Double(layout.contentSize.height).bitPattern]
        words.reserveCapacity(12 * layout.items.count + pieces.count + 64)
        guard appendRevealItems(layout, to: &words, range: { key in
            let samples = key.map { segments[$0] ?? [] } ?? main
            guard let first = samples.first else { return 0...0 }
            var low = first.count, high = first.count
            for sample in samples.dropFirst() {
                low = min(low, sample.count)
                high = max(high, sample.count)
            }
            return low...high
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
        guard let first = next(), let width = next(), let height = next(), let bottom = next() else { return nil }
        let size = CGSize(width: Double(bitPattern: width), height: Double(bitPattern: height))
        let itemsMaxY = CGFloat(Double(bitPattern: bottom))
        let delay = first == 0 ? nil : Double(bitPattern: first)
        if bytes.count == offset && !pieces.isEmpty { return InstantPageV2RevealPlan(size: size, itemsMaxY: itemsMaxY, delay: delay, kept: nil, animations: [:]) }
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
        return offset == bytes.count ? InstantPageV2RevealPlan(size: size, itemsMaxY: itemsMaxY, delay: delay, kept: kept, animations: animations) : nil
    }
}
