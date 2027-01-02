import Foundation
import TelegramRust

public struct InstantPageV2RevealCostMap {
    public let total: Int
    public let draftSegments: [DraftSegment]
    fileprivate let prefix: [UInt64]
    fileprivate let handles: TextRevealHandles
    public var isAvailable: Bool { !prefix.isEmpty }
    public static var unavailable: Self { .init(total: -1, draftSegments: [], prefix: [], handles: TextRevealHandles()) }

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
    }
}

final class MeasuredRevealLines {
    let id: UInt64
    init?(_ text: InstantPageTextItem) {
        var lines: [UInt64] = []
        TextRevealHandles.appendLines(text, to: &lines, cached: true)
        guard let id = telegram_text_reveal_open(0, lines, lines.count * 8).object else { return nil }
        self.id = id
    }
    deinit { _ = loom_bridge_free(id) }
}

private final class TextRevealHandles {
    var retained: [MeasuredRevealLines] = [], ends: [Int] = [0]

    static func appendLines(_ text: InstantPageTextItem, to words: inout [UInt64], cached: Bool) {
        words.append(UInt64(text.lines.count))
        for line in text.lines {
            words += [Double(line.frame.minX).bitPattern, Double(line.frame.maxY).bitPattern, Double(text.visualLineFrame(line).maxX).bitPattern]
            if let chars = line.characterRects {
                if !cached { words.append(1) }
                words.append(UInt64(chars.count))
                for (index, rect) in chars.enumerated() {
                    words += [Double(rect.isEmpty ? 0 : rect.width).bitPattern, Double(line.line.offset(at: line.range.location + index)).bitPattern]
                }
            } else {
                let length = UInt64(line.range.length)
                if !cached { words.append(0) }
                words += [cached ? ~length : length, Double(line.frame.width).bitPattern]
            }
        }
    }

    func appendFrame(_ frame: CGRect, to words: inout [UInt64]) {
        words += [Double(frame.minX).bitPattern, Double(frame.minY).bitPattern, Double(frame.width).bitPattern, Double(frame.height).bitPattern]
    }

    func append(_ items: ArraySlice<InstantPageV2LaidOutItem>, to words: inout [UInt64], cached: Bool = true) -> Bool {
        words.append(UInt64(items.count))
        for item in items {
            appendFrame(item.frame, to: &words)
            switch item {
            case let .text(block):
                if block.isThinking { words.append(1) }
                else if cached {
                    guard let lines = MeasuredRevealLines(block.textItem) else { return false }
                    retained.append(lines)
                    words += [6, lines.id]
                } else {
                    words.append(3)
                    Self.appendLines(block.textItem, to: &words, cached: false)
                }
            case let .codeBlock(code):
                words.append(2)
                Self.appendLines(code.textItem, to: &words, cached: false)
            case let .details(details):
                words += [5, Double(details.titleFrame.maxY).bitPattern]
                Self.appendLines(details.titleTextItem, to: &words, cached: false)
                let children = details.isExpanded ? details.innerLayout?.items ?? [] : []
                guard append(children[...], to: &words, cached: cached) else { return false }
            case let .table(table):
                words += [4, Double(table.titleFrame?.height ?? 0).bitPattern]
                guard append((table.titleSubLayout?.items ?? [])[...], to: &words, cached: false) else { return false }
                words.append(UInt64(table.cells.count))
                for cell in table.cells {
                    appendFrame(cell.frame, to: &words)
                    guard append((cell.subLayout?.items ?? [])[...], to: &words, cached: false) else { return false }
                }
            default: words.append(0)
            }
        }
        return true
    }
}

extension InstantPageV2Layout {
    public func computeRevealCostMap() -> InstantPageV2RevealCostMap {
        streamCosts ?? measuredCosts() ?? .unavailable
    }

    func measuredCosts(_ previous: InstantPageV2RevealCostMap? = nil, kept: Int = 0) -> InstantPageV2RevealCostMap? {
        let handles = TextRevealHandles()
        var words: [UInt64] = [0xfff8000000000002, Double(contentSize.width).bitPattern, Double(contentSize.height).bitPattern]
        if kept > 0 {
            guard let previous, previous.handles.ends.indices.contains(kept) else { return nil }
            words[0] += 1
            words += [UInt64(kept), UInt64(previous.prefix.count)] + previous.prefix
            for item in items.prefix(kept) { handles.appendFrame(item.frame, to: &words) }
            handles.ends = Array(previous.handles.ends[...kept])
            handles.retained = Array(previous.handles.retained.prefix(handles.ends[kept]))
        }
        words.append(UInt64(items.count - kept))
        for index in kept ..< items.count {
            guard handles.append(items[index...index], to: &words) else { return nil }
            handles.ends.append(handles.retained.count)
        }
        var ids: [String: UInt64] = [:], names: [String] = []
        words.append(UInt64(draftGroupItems.count))
        for (group, range) in draftGroupItems {
            var token: UInt64 = 0
            if let id = group.id {
                if ids[id] == nil { names.append(id); ids[id] = UInt64(names.count) }
                token = ids[id] ?? 0
            }
            words += [token, UInt64(range.lowerBound), UInt64(range.upperBound), group.noAnimate ? 1 : 0]
        }
        words += [0, 0]
        guard let bytes = telegram_reveal_plan(0, words, words.count * 8).bytes else { return nil }
        var reader = TelegramRustReader(bytes)
        func number() -> Int? { reader.u64().flatMap { Int(exactly: $0) } }
        guard let total = number(), let count = number(), count <= items.count else { return nil }
        var drafts: [InstantPageV2RevealCostMap.DraftSegment] = []
        var end = 0, cost = 0
        for _ in 0 ..< count {
            guard let kind = number(), let token = number(), let occurrence = number(), number() == end,
                  let next = number(), next > end, next <= items.count, number() == cost,
                  let upper = number(), upper >= cost, upper <= total, let fixed = number(), fixed <= 1 else { return nil }
            let key: InstantPageV2RevealCostMap.DraftSegmentKey
            switch kind {
            case 1 where token > 0 && token <= names.count: key = .group(id: names[token - 1], occurrence: occurrence)
            case 2 where token == 0: key = .anonymousGroup(occurrence)
            case 3 where token == 0: key = .ungrouped(occurrence)
            default: return nil
            }
            drafts.append(.init(key: key, cost: upper - cost, noAnimate: fixed == 1, endIndex: next))
            end = next
            cost = upper
        }
        guard count == 0 || (end == items.count && cost == total), bytes.count % 8 == 0 else { return nil }
        var prefix: [UInt64] = []
        while let word = reader.u64() { prefix.append(word) }
        guard prefix.count >= 3, prefix[0] == words[1], prefix[1] == words[2], prefix[2] == UInt64(items.count) else { return nil }
        return .init(total: total, draftSegments: drafts, prefix: prefix, handles: handles)
    }
}

public struct InstantPageV2RevealPlan {
    public let size: CGSize
    public let itemsMaxY: CGFloat
    public let delay: Double?
    public let kept: [Int]?
    public let animations: [Int: [(time: Double, count: Int)]]
}

public protocol RichRevealGeometry {
    var contentSize: CGSize { get }
    var revealCount: Int { get }
    var revealBottom: CGFloat { get }
}

extension InstantPageV2Layout: RichRevealGeometry {
    public var revealCount: Int { items.count }
    public var revealBottom: CGFloat { items.map(\.frame.maxY).max() ?? 0 }
}

extension InstantPageV2RevealCostMap {
    public func revealBounds(revealedCount: Int, layout: some RichRevealGeometry, draftCursors: [DraftSegmentKey: Int] = [:]) -> (size: CGSize, itemsMaxY: CGFloat) {
        var segments: [DraftSegmentKey: [(time: Double, count: Int)]] = [:]
        for group in draftSegments { segments[group.key] = [(0, draftCursors[group.key, default: 0])] }
        guard let plan = revealPlan(layout: layout, main: [(0, revealedCount)], segments: segments, pieces: []) else {
            return (layout.contentSize, layout.revealBottom)
        }
        return (plan.size, plan.itemsMaxY)
    }

    public func revealPlan(layout: some RichRevealGeometry, main: [(time: Double, count: Int)],
                           segments: [DraftSegmentKey: [(time: Double, count: Int)]],
                           pieces: [(top: Int?, kind: UInt8)]) -> InstantPageV2RevealPlan? {
        guard isAvailable, prefix[2] == UInt64(layout.revealCount), prefix[0] == Double(layout.contentSize.width).bitPattern,
              prefix[1] == Double(layout.contentSize.height).bitPattern else { return nil }
        var words = prefix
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
            if let top = piece.top, piece.kind != 0, (0 ..< layout.revealCount).contains(top) {
                words.append(UInt64(top) << 2 | UInt64(piece.kind))
            } else {
                words.append(0)
            }
        }
        guard let bytes = withExtendedLifetime(handles, { telegram_reveal_plan(0, words, words.count * 8).bytes }) else { return nil }
        var reader = TelegramRustReader(bytes)
        guard let first = reader.u64(), let width = reader.f64(), let height = reader.f64(), let bottom = reader.f64(),
              width.isFinite, height.isFinite, bottom.isFinite, Double(bitPattern: first).isFinite else { return nil }
        let size = CGSize(width: width, height: height)
        let itemsMaxY = CGFloat(bottom)
        let delay = first == 0 ? nil : Double(bitPattern: first)
        if bytes.count == reader.offset && !pieces.isEmpty { return InstantPageV2RevealPlan(size: size, itemsMaxY: itemsMaxY, delay: delay, kept: nil, animations: [:]) }
        var kept: [Int] = [], animations: [Int: [(time: Double, count: Int)]] = [:]
        kept.reserveCapacity(pieces.count)
        for index in pieces.indices {
            guard let count = reader.u64() else { return nil }
            if count == UInt64.max { continue }
            kept.append(index)
            if count == 0 { continue }
            guard pieces[index].kind == 1, count <= (bytes.count - reader.offset) / 16 else { return nil }
            var track: [(time: Double, count: Int)] = []
            track.reserveCapacity(Int(count))
            for _ in 0 ..< count {
                guard let time = reader.f64(), time.isFinite, let value = reader.u64(), let n = Int(exactly: value) else { return nil }
                track.append((time, n))
            }
            animations[index] = track
        }
        return reader.offset == bytes.count ? InstantPageV2RevealPlan(size: size, itemsMaxY: itemsMaxY, delay: delay, kept: kept, animations: animations) : nil
    }
}
