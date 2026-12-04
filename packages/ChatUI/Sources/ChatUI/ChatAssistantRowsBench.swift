#if LOOM_BENCH
import Cocoa
import HostedRows
import TelegramContext

extension ChatController {
    public func benchmarkHistoryRows() -> [String] {
        guard let host = genericView.loomHistoryList else { return ["no-host"] }
        return (0 ..< host.model.count).map { index in
            let item = host.model.item(at: index)
            let message = (item as? ChatHistoryMessageRow)?.message ?? (item as? ChatCompactActivityItem)?.message
                ?? (item as? ChatCompactLoomWidgetItem)?.message
            let text = message.map { "id=\($0.id.id) text=\"\($0.text.prefix(40))\" media=\($0.media.map { "\(type(of: $0))" })" } ?? "-"
            let drawn = host.list.benchmarkDrawnState(item)
            let frame = host.list.benchmarkPresentedFrame(item).map { "\($0)" } ?? "-"
            var detail = ""
            if let text = item as? ChatCompactTextItem {
                detail = " geometry=\(text.geometry != nil) textLayout=\(text.textLayout != nil) body=\(text.body != nil) header=\(text.listHeader != nil) date=\(text.dateText != nil) itemType=\(text.itemType) rich=\(ChatCompactRichBody.applies(to: text.text)) hostBody=\(ChatCompactTextLayout.body(text.text, maxWidth: 400) != nil) oldWidth=\(text.oldWidth) thinking=\(text.isThinking) row=\(text.textRowLayout(width: text.oldWidth, textOffset: 0) != nil)"
            }
            if let activity = item as? ChatCompactActivityItem {
                let card = ChatLoomDrawnCard.make(activity, width: activity.oldWidth)
                detail = " oldWidth=\(activity.oldWidth) card=\(card != nil) groups=\(card?.groups.count ?? -1) texts=\(card?.texts.count ?? -1) presentationFont=\(activity.presentation.fontSize) reference=\(host.list.drawnReference(for: activity).map { "\($0.presentation.fontSize) colors=\($0.presentation.colors == activity.presentation.colors)" } ?? "nil")"
            }
            return "\(index) \(type(of: item)) height=\(item.height) \(text) \(drawn) frame=\(frame)\(detail)"
        }
    }

    public func benchmarkActivityMotion(_ id: Int32) -> (sample: String, overlap: CGFloat, height: CGFloat, top: CGFloat)? {
        guard let host = genericView.loomHistoryList, let view = host.list.loomView, let rootShown = view.layer?.presentation() else { return nil }
        func extent(_ item: HostedRowItem) -> CGRect? {
            var result: CGRect?
            for layer in host.list.benchmarkRowLayers(item) ?? [] {
                guard let shown = layer.presentation() else { continue }
                var rect = shown.convert(shown.bounds, to: rootShown)
                if let mask = layer.mask?.presentation() {
                    rect = rect.intersection(shown.convert(mask.frame, to: rootShown))
                }
                guard !rect.isNull, rect.height > 0 else { continue }
                result = result.map { $0.union(rect) } ?? rect
            }
            return result
        }
        guard let index = (0 ..< host.model.count).first(where: { (host.model.item(at: $0) as? ChatCompactActivityItem)?.message.id.id == id }),
              let shown = extent(host.model.item(at: index)) else { return nil }
        var overlap: CGFloat = 0
        var parts = ["act=\(Int(shown.minY))..\(Int(shown.maxY))"]
        for neighbour in [index - 1, index + 1] where neighbour >= 0 && neighbour < host.model.count {
            guard let other = extent(host.model.item(at: neighbour)) else { continue }
            overlap = max(overlap, min(shown.maxY, other.maxY) - max(shown.minY, other.minY))
            parts.append("row\(neighbour)=\(Int(other.minY))..\(Int(other.maxY))")
        }
        return (parts.joined(separator: " "), overlap, shown.height, shown.minY)
    }

    public func benchmarkActivityClick(_ id: Int32, region: String) -> String {
        guard let host = genericView.loomHistoryList, let loomView = host.list.loomView, let window = loomView.window else { return "no-view" }
        for index in 0 ..< host.model.count {
            guard let item = host.model.item(at: index) as? ChatCompactActivityItem, item.message.id.id == id else { continue }
            guard let card = ChatLoomDrawnCard.make(item, width: item.oldWidth), let target = card.regions.last(where: { $0.name == region })?.frame else { return "no-region" }
            guard let row = host.list.benchmarkPresentedFrame(item) else { return "no-frame" }
            let point = CGPoint(x: row.minX + target.midX, y: row.minY + target.midY)
            let location = loomView.convert(point, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return "no-event" }
                window.sendEvent(event)
            }
            return "clicked \(region) at \(point) height=\(item.height) expanded=\(item.isExpanded)"
        }
        return "missing"
    }
}
#endif
