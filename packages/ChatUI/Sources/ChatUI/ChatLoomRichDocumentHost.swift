import PlatformServices
import Foundation
import InstantPageRendering
import LoomApp
import ChatModeTypes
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
        func panel(_ rect: CGRect, radius: CGFloat, color: PlatformColor, tint: PlatformColor? = nil, mask: LoomPixelImage? = nil) -> Bool {
            index += 1
            let frame = rect.offsetBy(dx: origin.x, dy: origin.y)
            var element = ChatLoomDrawnElement.rect("rtPanel\(index)", frame, color: blurred ? .clear : color, radius: radius)
            element.continuous = false
            if blurred { element.material = tint ?? color }
            if let mask {
                element.custom = "rtMaskPanel"
                element.extra = ["mn": .string(ChatLoomDrawnGeneratedImages.name(mask))]
            }
            return chrome.element(element)
        }
        for unsupported in items {
            guard let layout = unsupported.layout as? ChatUnsupportedPapercutLayout else { return false }
            let rect = unsupported.frame
            let style = layout.style
            guard panel(layout.panelRect(in: rect), radius: layout.panelCornerRadius, color: style.panelColor, tint: style.panelBlurTint),
                  panel(layout.iconRect(in: rect), radius: 0, color: style.pillColor, mask: papercutIconMask()) else { return false }
            let pill = layout.pillRect(in: rect)
            if pill.width > 0, pill.height > 0, !panel(pill, radius: pill.height / 2, color: style.pillColor) { return false }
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
        guard costMap.isAvailable else { end(item); return Plan(pieces: pieces, keyframes: [:]) }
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
        let pieceSpecs: [(top: Int?, kind: UInt8)] = pieces.map { piece in
            guard let id = pieceId(piece), let top = topIndex(id) else { return (nil, 0) }
            let kind: UInt8 = switch piece { case .text: 1; case .element: 2; case .group: 3; case .anchor: 0 }
            return (top, kind)
        }
        let mainSamples = (runs[.main]?.samples ?? []).map { ($0.time, $0.count) }
        var segmentSamples: [InstantPageV2RevealCostMap.DraftSegmentKey: [(time: Double, count: Int)]] = [:]
        for group in costMap.draftSegments { segmentSamples[group.key] = (runs[.segment(group.key)]?.samples ?? []).map { ($0.time, $0.count) } }
        let answer = costMap.revealPlan(layout: item.richDocumentLayout, main: mainSamples, segments: segmentSamples, pieces: pieceSpecs)
        func count(_ key: Key, whole: Int) -> Int {
            guard answer != nil else { return whole }
            let samples = runs[key]?.samples ?? []
            return samples.last(where: { $0.time <= first })?.count ?? samples.first?.count ?? 0
        }
        var draft: [InstantPageV2RevealCostMap.DraftSegmentKey: Int] = [:]
        for group in costMap.draftSegments { draft[group.key] = count(.segment(group.key), whole: group.cost) }
        item.loomApplyRevealProgress(cursor: count(.main, whole: costMap.total), draftCursors: draft, plan: answer)
        schedule(item, after: answer?.delay)
        guard let keptIndices = answer?.kept else { return nil }
        var keyframes: [String: [Keyframe]] = [:]
        for (index, track) in answer?.animations ?? [:] {
            guard case let .text(_, _, id) = pieces[index] else { return nil }
            keyframes[id] = track.map { Keyframe(time: $0.time, count: $0.count) }
        }
        return Plan(pieces: keptIndices.map { pieces[$0] }, keyframes: keyframes)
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
