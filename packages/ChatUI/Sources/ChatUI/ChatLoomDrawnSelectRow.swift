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
import Postbox
import LoomCore; import Colors
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

extension ChatLoomDrawnRowChrome {
    static func addFactCheck(_ layout: FactCheckMessageLayout, frame: CGRect, into chrome: inout Self) -> Bool {
        let main = layout.presentation.activity.main
        let size = ChatHistoryStatus.size
        guard valid(frame), let panel = ChatHistoryStatus.plan("factCheck", [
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
            guard valid(rect) else { return false }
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

final class ChatLoomDrawnSelectRow {
    let target: ChatLoomDrawnRowTarget
    private weak var root: LoomView?
    private weak var host: ChatLoomHistoryList?

    init(target: ChatLoomDrawnRowTarget, root: LoomView, host: ChatLoomHistoryList?) {
        self.target = target
        self.root = root
        self.host = host
    }

    private func local(windowPoint: NSPoint) -> CGPoint? {
        guard let root else { return nil }
        return target.local(root.convert(windowPoint, from: nil))
    }

    func selectTextBubbleContains(windowPoint: NSPoint) -> Bool? {
        guard let point = local(windowPoint: windowPoint) else { return nil }
        return target.bubble.contains(point)
    }

    func isSelectInGroup(_ location: NSPoint) -> Bool {
        let point = local(windowPoint: location)
        let presentation = target.item.chatInteraction.presentation
        if let files = target.item as? ChatCompactGroupedAudioItem, files.messages.count > 1 {
            if let message = point.flatMap(files.message(at:)) { return presentation.isSelectedMessageId(message.id) }
            return files.isSelectedMessage
        }
        if let fallback = target.item as? ChatHistoryContentFallbackItem {
            return fallback.isSelectedMessage
        }
        let album = target.item as? ChatCompactMediaItem
        let message = point.flatMap { album?.message(at: $0) } ?? target.item.message
        return message.map { presentation.isSelectedMessageId($0.id) } ?? false
    }

    func toggleSelected(_ select: Bool, in point: NSPoint) {
        if let album = target.item as? ChatCompactMediaItem, album.messages.count > 1 {
            album.select(at: local(windowPoint: point), selected: select)
        } else if let files = target.item as? ChatCompactGroupedAudioItem, files.messages.count > 1 {
            files.select(at: local(windowPoint: point), selected: select)
        } else if let fallback = target.item as? ChatHistoryContentFallbackItem {
            fallback.select(selected: select)
        } else {
            target.actions.selectMessage(in: target.item, selected: select)
        }
    }

    func canStartTextSelecting() -> Bool {
        target.body != nil
    }

    func selectTextAllowsDoubleAction(windowPoint: NSPoint) -> Bool {
        guard let point = local(windowPoint: windowPoint) else { return false }
        return target.allowsDoubleAction(at: point, host: host)
    }

    func selectTextRestoreFocus(in window: HandlerWindow) {
        if !selectManager.isEmpty { window.makeFirstResponder(selectManager.focus) }
    }
}

extension ChatLoomDrawnTextSelection {
    func select(range: NSRange, start: NSPoint, end: NSPoint, manager: SelectManager, header: ChatSelectionCopyHeader?, stableId: AnyHashable, index: Int) {
        layout.selectedRange.range = range
        layout.selectedRange.anchor = start.x > end.x ? range.max : range.min
        manager.add(range: range, layout: layout, copyHeader: header, stableId: stableId, index: index)
        changed()
    }
}

extension ChatLoomHistoryListHost {
    func selectionMessageIds(at row: Int) -> [MessageId] {
        (model.optionalItem(at: row) as? ChatHistoryMessageRow)?.messages.map(\.id) ?? []
    }

    func selectionChatRow(at row: Int) -> ChatLoomDrawnSelectRow? {
        guard let item = model.optionalItem(at: row), list.interaction.native != nil, let root = list.loomView,
              let target = list.drawnTarget(for: item) else { return nil }
        return ChatLoomDrawnSelectRow(target: target, root: root, host: list)
    }

    func selectionDrawnText(at row: Int) -> (sources: ChatTextSelectionSources, header: ChatSelectionCopyHeader?)? {
        guard let item = model.optionalItem(at: row) else { return nil }
        return list.selectionDrawnText(for: item)
    }

    func selectionHandle(_ event: PlatformInputEvent) -> Bool {
        list.handleNative(event)
    }
}

extension ChatLoomHistoryList {
    func selectionDrawnText(for item: HostedRowItem) -> (sources: ChatTextSelectionSources, header: ChatSelectionCopyHeader?)? {
        guard let native = interaction.native, let target = drawnTarget(for: item) else { return nil }
        let texts = native.textSelections(for: target)
        guard !texts.isEmpty else { return nil }
        let header = target.item.message.map {
            ChatSelectionCopyHeader($0, timeDifference: target.item.context.timeDifference, threadId: target.item.chatInteraction.chatLocation.threadId, cachedData: target.item.chatInteraction.presentation.cachedData)
        }
        return (.mixed(texts.map { .drawn($0) }), header)
    }
}

extension ChatCompactCardGeometry {
    static func poll(_ card: ChatCompactPollCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right, reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil) -> Self? {
        Self(rowWidth: rowWidth, isIncoming: isIncoming, chrome: chrome, content: card.contentSize, right: right, captionHeight: 0, reply: reply, reactions: reactions) { content, right in
            card.forceRightLine(content, right: right)
        }
    }
}

extension ChatCompactThinkingLine {
    static func observe(_ item: ChatCompactTextItem, key: Int, owner: ChatLoomDrawnRows, list: ChatLoomHistoryList) {
        observe(stableId: item.stableId, key: key, owner: owner, list: list) { [weak list] in
            (list?.item(for: key) as? ChatCompactTextItem)?.thinkingTick()
        }
    }
}
