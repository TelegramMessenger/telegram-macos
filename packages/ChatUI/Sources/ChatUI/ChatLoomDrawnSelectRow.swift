import InputDataUI
import Foundation
import TelegramMedia
import ChatCore
import ColorPalette
import ChatHistoryModel
import PlatformServices
import HostedRows
import InputTextView
import LoomUI
import Colors
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

extension ChatLoomDrawnRowChrome {
    static func addFactCheck(_ layout: FactCheckMessageLayout, frame: CGRect, into chrome: inout Self) -> Bool {
        let main = layout.presentation.activity.main
        let size = ChatHistoryStatus.size
        guard ChatLoomDrawnChrome.valid(frame), let panel = ChatHistoryStatus.plan("factCheck", [
            "frame": ChatLoomDrawnRecord.rect(frame), "title": size(layout.title.layoutSize), "body": size(layout.text.layoutSize),
            "what": size(layout.whatThisLayout.layoutSize), "lines": .int(layout.text.lineCount), "revealed": .bool(layout.revealed),
            "clarification": .bool(layout.clarification != nil), "bar": ChatLoomReplyBar(colors: layout.presentation.activity).value,
            "ink": ChatLoomDrawnRecord.color(main), "tint": ChatLoomDrawnRecord.color(main.withAlphaComponent(0.2)),
            "fill": ChatLoomDrawnRecord.color(main.withAlphaComponent(0.1)), "border": ChatLoomDrawnRecord.number(.borderSize)
        ]) else { return false }
        func part(_ suffix: String, _ slot: String, _ layout: ChatDrawnSelectableText) -> Bool {
            guard case let .record(point) = panel[slot], let x = point["x"]?.asFiniteDouble, let y = point["y"]?.asFiniteDouble,
                  let used = ChatLoomTextBubble.textFamilies(layout) else { return false }
            let rect = CGRect(origin: CGPoint(x: x, y: y), size: layout.layoutSize)
            guard ChatLoomDrawnChrome.valid(rect) else { return false }
            chrome.families.formUnion(used)
            chrome.parts.append(.init(suffix: suffix, text: .init(layout, drawingSize: layout.layoutSize, origin: rect.origin)))
            return true
        }
        guard part("fct", "t", layout.title), part("fcw", "q", layout.whatThisLayout), part("fcx", "tx", layout.text) else { return false }
        if let clarification = layout.clarification, !part("fcc", "cl", clarification) { return false }
        chrome.factCheck = panel
        chrome.regions.append((.factCheck, frame))
        return true
    }
}

extension ChatLoomDrawnRowTarget {
    func isSelectInGroup(_ point: CGPoint) -> Bool {
        let presentation = item.chatInteraction.presentation
        if let files = item as? ChatCompactGroupedAudioItem, files.messages.count > 1 {
            if let message = files.message(at: point) { return presentation.isSelectedMessageId(message.id) }
            return files.isSelectedMessage
        }
        if let fallback = item as? ChatHistoryContentFallbackItem {
            return fallback.isSelectedMessage
        }
        let message = (item as? ChatCompactMediaItem)?.message(at: point) ?? item.message
        return message.map { presentation.isSelectedMessageId($0.id) } ?? false
    }

    func toggleSelected(_ select: Bool, at point: NSPoint, in root: any LoomPageView) {
        if let message = item.message, !chatHistoryDragTakes(message, selecting: select) { return }
        if let album = item as? ChatCompactMediaItem, album.messages.count > 1 {
            album.select(at: local(root.convert(point, from: nil)), selected: select)
        } else if let files = item as? ChatCompactGroupedAudioItem, files.messages.count > 1 {
            files.select(at: local(root.convert(point, from: nil)), selected: select)
        } else if let fallback = item as? ChatHistoryContentFallbackItem {
            fallback.select(selected: select)
        } else {
            actions.selectMessage(in: item, selected: select)
        }
    }
}
