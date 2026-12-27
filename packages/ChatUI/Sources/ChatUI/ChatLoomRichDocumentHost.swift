import PlatformServices
import Foundation
import InstantPageRendering
import TelegramRust
import LoomCore
import LoomUI
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
import TelegramContext
import TelegramMedia
import TelegramTheme
import HostedRows
import Colors

extension ChatLoomDrawnRichText {
    private static let edgeTiles = MemoryCache<String, (image: LoomPixelImage, width: CGFloat)>(maximumCount: 4)

    private static func edgeTile(_ name: String, scale: CGFloat) -> Value {
        let tile = edgeTiles.value("\(name)@\(scale)") { () -> (image: LoomPixelImage, width: CGFloat)? in
            guard let asset = TelegramVectorIcons.named(name), asset.size.width > 0 else { return nil }
            guard let image = asset.cgImage(scale: scale) else { return nil }
            return (image, asset.size.width)
        }
        guard let tile else { return .null }
        return .record(LoomRecord(["image": .string(ChatLoomDrawnGeneratedImages.name(tile.image)), "width": .double(tile.width)]))
    }

    static func tornBackdrop(bands: [CGRect], incoming: Bool, bubble: CGRect, richTop: CGFloat) -> ChatLoomDrawnElement? {
        let zones = bands.map { CGRect(x: 0, y: richTop - bubble.minY + $0.minY, width: bubble.width, height: $0.height) }
        let cuts = ChatUnsupportedPapercutEdges.resolveBands(zones, backgroundSize: bubble.size)
        guard !cuts.isEmpty else { return nil }
        let scale = max(1, System.backingScale)
        let pixel = 1 / scale
        let tail = ChatUnsupportedPapercutTailInsets(incoming: incoming)
        let left = ceil((1 - pixel + tail.left) * scale) / scale
        let right = floor((bubble.width - (1 - pixel) - tail.right) * scale) / scale
        var solids: [Value] = []
        var edges: [Value] = []
        var cursor: CGFloat = 0
        func solid(to end: CGFloat) {
            if end > cursor {
                solids.append(.record(LoomRecord(["y": .double(cursor), "h": .double(end - cursor)])))
            }
        }
        func edge(_ top: Bool, at y: CGFloat) {
            guard right > left else { return }
            let tile = edgeTile(top ? "Icon_Unsupported_Edge_Top" : "Icon_Unsupported_Edge_Bottom", scale: scale)
            guard tile != .null else { return }
            edges.append(.record(LoomRecord([
                "tile": tile, "y": .double(floor(y * scale) / scale), "h": .double(top ? 10 - pixel : 10)
            ])))
        }
        for cut in cuts {
            solid(to: cut.frame.minY)
            if cut.hasTopEdge { edge(true, at: cut.frame.minY - 1) }
            if cut.hasBottomEdge { edge(false, at: cut.frame.maxY - 9) }
            cursor = cut.frame.maxY
        }
        solid(to: bubble.height)
        var element = ChatLoomDrawnElement.rect("tornBackdrop", bubble, color: .clear)
        element.custom = "tornBackdrop"
        element.extra = ["solids": .list(solids), "edges": .list(edges), "left": .double(left), "width": .double(max(0, right - left))]
        return element
    }

    static func panels(_ items: [InstantPageV2UnsupportedItem], context: any AccountContextProtocol, origin: CGPoint, chrome: inout ChatLoomDrawnChrome) -> Bool {
        let blurred = !context.isLite(.blur)
        var index = 0
        for unsupported in items {
            guard let layout = unsupported.layout as? ChatUnsupportedPapercutLayout else { return false }
            for panel in layout.frostedPanels(in: unsupported.frame, offsetBy: origin) {
                index += 1
                var element = ChatLoomDrawnElement.rect("rtPanel\(index)", panel.rect, color: blurred ? .clear : panel.flatColor, radius: panel.cornerRadius)
                element.continuous = false
                if blurred { element.material = panel.blurTint }
                if let mask = panel.mask {
                    element.custom = "rtMaskPanel"
                    element.extra = ["mn": .string(ChatLoomDrawnGeneratedImages.name(mask))]
                }
                guard chrome.element(element) else { return false }
            }
        }
        return true
    }
}

extension ChatLoomDrawnRichTextReveal {
    static var streams: [AnyHashable: Entry] = [:]

    static func prune(now: Double, keeping: AnyHashable) {
        let freed = streams.filter { $0.key != keeping && $0.value.item == nil && now - $0.value.drawn > freedLifetime }.map { $0.key }
        for key in freed {
            streams.removeValue(forKey: key)
            scheduled.removeValue(forKey: key)
        }
    }

    struct Entry {
        weak var item: ChatCompactTextItem?
        var streams: [Key: Stream]
        var drawn: Double
    }

    static func isActive(_ item: ChatCompactTextItem) -> Bool {
        streams[item.stableId] != nil
    }

    static func end(_ item: ChatCompactTextItem) {
        guard streams.removeValue(forKey: item.stableId) != nil else { return }
        scheduled[item.stableId] = nil
        item.loomFinishReveal()
    }

    static func observe(_ streams: [Key: Stream], item: ChatCompactTextItem, costMap: InstantPageV2RevealCostMap, now: Double) -> [Key: Stream] {
        func fresh(_ length: Int, noAnimate: Bool) -> Stream {
            Stream(start: now, initialCount: noAnimate ? length : 0, initialLength: length, observations: noAnimate ? [] : [(now, length)],
                   finalized: nil, latest: length, noAnimate: noAnimate)
        }
        if costMap.draftSegments.isEmpty {
            var stream = streams[.main] ?? fresh(costMap.total, noAnimate: false)
            if item.isStreaming, stream.latest != costMap.total {
                stream.observations.append((now, costMap.total))
                stream.latest = costMap.total
            }
            if !item.isStreaming, stream.finalized == nil {
                stream.finalized = (now, costMap.total)
                stream.latest = costMap.total
            }
            return [.main: stream]
        }
        var next: [Key: Stream] = [:]
        for segment in costMap.draftSegments {
            let key = Key.segment(segment.key)
            if segment.noAnimate {
                next[key] = fresh(segment.cost, noAnimate: true)
                continue
            }
            var stream = streams[key] ?? fresh(segment.cost, noAnimate: false)
            if stream.latest != segment.cost {
                stream.observations.append((now, segment.cost))
                stream.latest = segment.cost
            }
            next[key] = stream
        }
        return next
    }

    static func plan(_ item: ChatCompactTextItem, pieces: [ChatLoomDrawnRichTextContent.Piece]) -> Plan? {
        let costMap = item.richCostMap ?? item.richDocumentLayout.computeRevealCostMap()
        let now = ProcessInfo.processInfo.systemUptime
        let previous = streams[item.stableId]
        prune(now: now, keeping: item.stableId)
        let updated = observe(previous?.streams ?? [:], item: item, costMap: costMap, now: now)
        if !item.isStreaming, let previous, !observed(previous.streams, updated), now - previous.drawn > horizon {
            end(item)
            return Plan(pieces: pieces, keyframes: [:])
        }
        streams[item.stableId] = Entry(item: item, streams: updated, drawn: now)
        let runs = updated.mapValues { simulate($0, now: now) }
        if !item.isStreaming, !costMap.draftSegments.isEmpty || runs.values.allSatisfy(\.complete) {
            end(item)
            return Plan(pieces: pieces, keyframes: [:])
        }
        guard let first = runs.values.compactMap({ $0.samples.first?.time }).min() else { return nil }
        let answer = sampledPlan(item.richDocumentLayout, costMap, runs, pieces)
        func count(_ key: Key, whole: Int) -> Int {
            guard answer != nil else { return whole }
            let samples = runs[key]?.samples ?? []
            return samples.last(where: { $0.time <= first })?.count ?? samples.first?.count ?? 0
        }
        var draft: [InstantPageV2RevealCostMap.DraftSegmentKey: Int] = [:]
        for group in costMap.draftSegments { draft[group.key] = count(.segment(group.key), whole: group.cost) }
        let previousSize = item.loomRevealedRichContentSize
        item.loomApplyRevealProgress(cursor: count(.main, whole: costMap.total), draftCursors: draft)
        if previousSize != item.loomRevealedRichContentSize {
            DispatchQueue.main.async { [weak item] in item?.noteHeightOfRow(animated: false) }
        }
        schedule(item, after: answer?.delay)
        return answer?.plan
    }

    static func sampledPlan(_ layout: InstantPageV2Layout, _ costMap: InstantPageV2RevealCostMap,
                            _ runs: [Key: (samples: [Keyframe], complete: Bool)],
                            _ pieces: [ChatLoomDrawnRichTextContent.Piece]) -> (plan: Plan?, delay: Double?)? {
        var words = [Double(layout.contentSize.width).bitPattern, Double(layout.contentSize.height).bitPattern]
        words.reserveCapacity(16 * layout.items.count + pieces.count + 128)
        guard costMap.appendRevealItems(layout, to: &words, minimum: { key in
            runs[key.map(Key.segment) ?? .main]?.samples.lazy.map(\.count).min() ?? 0
        }) else { return nil }
        words.append(UInt64(costMap.draftSegments.count))
        func append(_ key: Key) {
            let samples = runs[key]?.samples ?? []
            words.append(UInt64(samples.count))
            for s in samples {
                words.append(s.time.bitPattern)
                words.append(UInt64(bitPattern: Int64(s.count)))
            }
        }
        if costMap.draftSegments.isEmpty { append(.main) }
        for group in costMap.draftSegments {
            words += [UInt64(group.endIndex), group.noAnimate ? 1 : 0]
            append(.segment(group.key))
        }
        words.append(UInt64(pieces.count))
        for piece in pieces {
            guard let id = pieceId(piece), let top = topIndex(id), layout.items.indices.contains(top) else {
                words.append(0)
                continue
            }
            let kind: UInt64 = switch piece { case .text: 1; case .element: 2; case .group: 3; case .anchor: 0 }
            words.append(UInt64(top) << 2 | kind)
        }
        guard let bytes = telegram_reveal_plan_words(words, words.count).bytes else { return nil }
        var offset = 0
        func next() -> UInt64? {
            guard bytes.count - offset >= 8 else { return nil }
            var value: UInt64 = 0
            for i in 0..<8 { value |= UInt64(bytes[offset + i]) << (8 * i) }
            offset += 8
            return value
        }
        guard let first = next() else { return nil }
        let delay = first == 0 ? nil : Double(bitPattern: first)
        if bytes.count == 8 && !pieces.isEmpty { return (nil, delay) }
        var kept: [ChatLoomDrawnRichTextContent.Piece] = [], frames: [String: [Keyframe]] = [:]
        kept.reserveCapacity(pieces.count)
        for piece in pieces {
            guard let count = next() else { return nil }
            if count == UInt64.max { continue }
            kept.append(piece)
            if count == 0 { continue }
            guard case let .text(_, _, id) = piece, count <= (bytes.count - offset) / 16 else { return nil }
            var track: [Keyframe] = []
            track.reserveCapacity(Int(count))
            for _ in 0..<count {
                guard let time = next(), let value = next(), let n = Int(exactly: value) else { return nil }
                track.append(Keyframe(time: Double(bitPattern: time), count: n))
            }
            frames[id] = track
        }
        guard offset == bytes.count else { return nil }
        return (Plan(pieces: kept, keyframes: frames), delay)
    }

    static func schedule(_ item: ChatCompactTextItem, after delay: Double?) {
        guard let delay, delay > 0 else { return }
        let fire = ProcessInfo.processInfo.systemUptime + delay
        if let existing = scheduled[item.stableId], existing <= fire { return }
        scheduled[item.stableId] = fire
        let stableId = item.stableId
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak item] in
            guard scheduled[stableId] == fire else { return }
            scheduled[stableId] = nil
            if let item { ChatLoomDrawnRichTextRefresh.invalidate(item) }
        }
    }
}
