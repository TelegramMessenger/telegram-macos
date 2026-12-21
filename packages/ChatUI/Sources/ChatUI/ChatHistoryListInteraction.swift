import PlatformMac
import LoomAppKit; import FoundationUtils
import Foundation
import class AppKit.NSEvent
import CoreGraphics
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme

extension ChatLoomHistoryList {
    private var mouseUpEvent: NSEvent? {
        Platform.current.input.nativeEvent.flatMap { $0.type == .leftMouseUp ? $0 : nil }
    }

    func handleNative(_ event: NSEvent) -> Bool {
        guard let native = interaction?.native, root.window != nil else { return false }
        if let row = lastList.lazy.compactMap({ $0 as? ChatHistoryMessageRow }).first { native.observe(row.chatInteraction) }
        return native.handle(event)
    }

    private func pointerTarget(_ point: CGPoint) -> (key: Int, local: CGPoint, space: ChatLoomDrawnRowSpace, row: HostedRowItem, registered: ChatLoomTextBubble.Registered)? {
        guard let hit = realizedRow(at: point), let row = item(for: hit.key), let registered = drawnRows?.registration(for: hit.key) else { return nil }
        let space = drawnSpace(key: hit.key, rect: hit.rect)
        return (hit.key, space.local(point), space, row, registered)
    }

    func prepareInteraction(for event: NSEvent) {
        guard event.type == .mouseMoved, let interaction, let window = root.window, event.window === window else { return }
        let location = event.locationInWindow
        let exposed = window.contentView?.hitTest(location)?.isDescendant(of: root) == true
        drawnDateHover(event, exposed: exposed)
        drawnRows?.pointerMoved()
        guard let hit = pointerTarget(root.convert(location, from: nil)),
              let row = hit.row as? any ChatHistoryMessageRow, let content = drawnContent(row, registration: hit.registered, key: hit.key) else {
            interaction.hover(key: nil, tips: [], in: root)
            interaction.cancelLongHover()
            return
        }
        interaction.hover(key: hit.key, tips: content.tips.map(hit.space.root), in: root)
        interaction.hoverLink(key: hit.key, link: exposed ? ChatLoomDrawnRowInteraction.link(at: hit.local, over: content.texts) : nil, in: root)
    }

    private func drawnCursor(at point: CGPoint) -> PlatformCursorShape? {
        guard root.window?.contentView?.hitTest(root.convert(point, to: nil))?.isDescendant(of: root) == true,
              let hit = pointerTarget(point) else { return nil }
        if let log = hit.row as? ChatCompactEventLogServiceItem {
            return log.hasLink(at: CGPoint(x: point.x - hit.space.row.minX - hit.space.dx, y: point.y - hit.space.row.minY)) ? .pointingHand : nil
        }
        if let text = hit.row as? ChatCompactTextItem, let index = ChatLoomDrawnRichText.buttonAnchor(at: hit.local, in: hit.registered.anchors),
           text.isRichButtonActionable(index) { return .pointingHand }
        guard let row = hit.row as? any ChatHistoryMessageRow, let content = drawnContent(row, registration: hit.registered, key: hit.key) else { return nil }
        return ChatLoomDrawnRowInteraction.cursor(at: hit.local, over: content.texts)
    }

    func bindInteraction() {
        guard let interaction else { return }
        interaction.tooltipText = { [weak self] key in
            let row = self?.item(for: key)
            if let compact = row as? ChatCompactTextItem { return compact.countdownText ?? compact.fullDate }
            if let card = row as? ChatCompactCardItem { return card.countdownText ?? card.fullDate }
            if let attachment = row as? ChatCompactAttachmentItem { return attachment.fullDate }
            if let media = row as? ChatCompactMediaHostedRow { return media.fullDate }
            return (row as? ChatCompactStickerLocationRow)?.fullDate
        }
        interaction.linkIsCurrent = { [weak self] key, layout in
            guard let self, let registration = self.drawnRows?.registration(for: key) else { return false }
            return registration.texts.contains(where: { $0.layout.isSameText(as: layout) })
        }
        root.pointerCursor = { [weak self] point in self?.drawnCursor(at: point)?.nativeCursor }
        bindNative(interaction)
    }

    private static func tagged(_ row: Element, key: Int) -> Element? {
        let id = "m\(key)"
        var element = row
        for _ in 0 ..< 5 {
            if element.style.id == id { return element }
            guard let child = element.children.first else { return nil }
            element = child
        }
        return element.style.id == id ? element : nil
    }

    func realizedRow(atWindowPoint point: NSPoint) -> (key: Int, rect: CGRect)? {
        realizedRow(at: root.convert(point, from: nil))
    }

    func item(atWindowPoint point: NSPoint) -> HostedRowItem? {
        guard let hit = realizedRow(atWindowPoint: point) else { return nil }
        return item(for: hit.key)
    }

    func scrollsHorizontally(atWindowPoint point: NSPoint) -> Bool {
        guard root.window != nil else { return false }
        let local = root.convert(point, from: nil)
        guard root.bounds.contains(local) else { return false }
        return root.deepestElement(at: local) { $0.kind == .hscroll && !$0.style.pager && $0.contentSize.width > $0.frame.width + 1 } != nil
    }

    func realizedRow(at local: CGPoint) -> (key: Int, rect: CGRect)? {
        guard root.window != nil, let list = root.runtime.lazyForEaches.first, let rows = list.lazyRows,
              let span = list.realizedSpan else { return nil }
        guard root.bounds.contains(local) else { return nil }
        for index in span where index >= 0 && index < rows.count && index < order.count {
            guard let row = rows[index], let element = Self.tagged(row, key: order[index]) else { continue }
            let rect = root.rect(of: element)
            if rect.contains(local) { return (order[index], rect) }
        }
        return nil
    }

    struct DrawnContent {
        var texts: [ChatLoomDrawnRowInteraction.HoverText] = []
        var selectables: [ChatLoomDrawnRowInteraction.HoverText] = []
        var time: CGRect?
        var tips: [CGRect] = []
    }

    func drawnContent(_ item: ChatHistoryMessageRow, registration: ChatLoomTextBubble.Registered, key: Int) -> DrawnContent? {
        guard drawnRows != nil else { return nil }
        let selecting = item.chatInteraction.presentation.state == .selecting
        if !registration.texts.isEmpty {
            var content = DrawnContent()
            var stripOffsets: [String: CGFloat] = [:]
            for text in registration.texts {
                if selecting, text.richText != nil { continue }
                if text.role == .time {
                    content.time = text.frame
                    content.tips.append(text.frame)
                }
                let hover = text.hover(selecting: selecting, rightToLeft: root.layoutEngine.rightToLeft) { id in
                    if let offset = stripOffsets[id] { return offset }
                    let offset = drawnPressable(key: key, id: id).map { root.visualScrollOffset(of: $0).x } ?? 0
                    stripOffsets[id] = offset
                    return offset
                }
                content.texts.append(hover)
                if text.selectable { content.selectables.append(hover) }
            }
            return content
        }
        return nil
    }
}

extension ChatLoomHistoryList: ChatLoomDrawnRowHost {
    fileprivate func bindNative(_ interaction: ChatLoomDrawnRowInteraction) {
        let native = ChatLoomDrawnRowNative()
        native.host = self
        interaction.native = native
        let previousUpdate = root.onUpdate
        root.onUpdate = { [weak native, weak self] metrics in
            previousUpdate?(metrics)
            if let self, self.isAttached { self.chainAttachedImages() }
            native?.historyRendered()
        }
        let previous = root.onEmit
        root.onEmit = { [weak self] name, arguments in
            if name == "widgetNetworkNotice" {
                guard let key = arguments.first?.asInt, let row = self?.drawnRowItem(for: key) as? ChatCompactWidgetMediaItem,
                      row.chatInteraction.presentation.selectionState == nil else { return }
                row.showNetworkNotice()
                return
            }
            if name == "richSlide" {
                guard arguments.count == 3, let key = arguments[0].asInt, let first = arguments[1].asInt,
                      let page = arguments[2].asInt,
                      let row = self?.drawnRowItem(for: key) as? any ChatDrawnRichDocumentRow,
                      row.chatInteraction.presentation.selectionState == nil else { return }
                ChatLoomDrawnRichTextSlides.navigate(row, first: first, page: page)
                return
            }
            if name == "drawnReaction" {
                guard arguments.count == 3, let key = arguments[0].asInt, case let .string(id) = arguments[1],
                      case let .string(action) = arguments[2], let row = self?.drawnRowItem(for: key),
                      row.chatInteraction.presentation.selectionState == nil,
                      let reaction = ChatLoomDrawnReactions.reaction(in: row, id: id) else { return }
                if action == "hold", reaction.value.value == .stars {
                    reaction.starReact()
                } else if action == "tap" {
                    if reaction.mode == .tag, let event = self?.mouseUpEvent, let root = self?.root,
                       ChatLoomDrawnReactions.showMenu(reaction, event: event, root: root) {
                        return
                    }
                    reaction.action(reaction.value.value, false)
                }
                return
            }
            if name == "drawnDate" {
                guard let self, let key = arguments.first?.asInt, let date = self.item(for: key) as? ChatLoomHistoryDateItem,
                      self.showsDrawnStick(date) else { return }
                self.drawnRows?.actionsState.dates.cancel()
                _ = date.accessibilityPerformPress()
                return
            }
            if name == "drawnTopic" {
                guard let self, let key = arguments.first?.asInt, let topic = self.item(for: key) as? ChatLoomHistoryTopicItem,
                      self.showsDrawnStick(topic) else { return }
                _ = topic.accessibilityPerformPress()
                return
            }
            guard name == "drawnRow" else {
                previous?(name, arguments)
                return
            }
            guard let native = self?.interaction?.native, arguments.count == 3, let key = arguments[0].asInt,
                  case let .string(kind) = arguments[1] else { return }
            if kind == "menu" {
                if let event = self?.root.menuEvent {
                    _ = native.showMenu(key: key, event: event)
                }
            } else if kind == "action", let index = arguments[2].asInt {
                native.performAccessibilityAction(key: key, index: index)
            } else if let self, let row = self.drawnRowItem(for: key), let reply = row.compactReply,
                      row.chatInteraction.presentation.selectionState == nil {
                if kind == "reply" {
                    ChatCompactReply.activate(row, model: reply.model)
                } else if kind == "replyInfo", let summary = reply.model as? SummarizeReplyModel {
                    summary.showInfo()
                }
            }
        }
    }

    func drawnOffset(_ key: Int) -> CGFloat {
        interaction?.native?.offset(for: key) ?? 0
    }

    func drawnSpace(key: Int, rect: CGRect) -> ChatLoomDrawnRowSpace {
        ChatLoomDrawnRowSpace(row: rect, dx: drawnOffset(key), rightToLeft: root.layoutEngine.rightToLeft)
    }

    var drawnRoot: LoomView? { root }

    var drawnKeys: [Int] {
        order.filter { item(for: $0) is ChatHistoryMessageRow }
    }

    var drawnRealizedKeys: Set<Int> {
        drawnRows?.realizedKeys ?? []
    }

    func drawnKey(for item: HostedRowItem) -> Int? {
        keys[item.stableId]
    }

    func drawnRowItem(for key: Int) -> (any ChatHistoryMessageRow)? {
        item(for: key) as? ChatHistoryMessageRow
    }

    func drawnRowSize(for key: Int) -> CGSize? {
        guard let width = drawnWidth?.points, let index = positions[key], let height = LoomTableRow.height(rows[rows.count - 1 - index]) else { return nil }
        return CGSize(width: width, height: height)
    }

    func drawnImageName(_ image: CGImage) -> String? {
        drawnRows?.images.admit([image])?.first
    }

    func drawnReleaseImage(_ name: String) {
        drawnRows?.images.release(name)
    }

    func drawnHasTextSelection(key: Int, item _: any ChatHistoryMessageRow) -> Bool {
        drawnRows?.registration(for: key)?.texts.contains { $0.selectable && $0.layout.selectedRange.range.location != NSNotFound } == true
    }

    func drawnText(key: Int, layout: ChatDrawnSelectableText) -> ChatLoomDrawnRowInteraction.HoverText? {
        guard let owner = drawnRows, let registration = owner.registration(for: key), let item = drawnRowItem(for: key),
              let content = drawnContent(item, registration: registration, key: key) else { return nil }
        return content.texts.first(where: { $0.layout.isSameText(as: layout) })
    }

    func drawnTarget(atRoot point: CGPoint) -> ChatLoomDrawnRowTarget? {
        guard let hit = realizedRow(at: point), let element = realizedRowElement(key: hit.key),
              root.unprojectedFrame(of: element) == nil else { return nil }
        return drawnTarget(key: hit.key, rect: hit.rect)
    }

    func realizedRowElement(key: Int) -> Element? {
        guard let rows = root.runtime.lazyForEaches.first?.lazyRows, let index = positions[key].map({ order.count - 1 - $0 }),
              index < rows.count, let row = rows[index], let element = Self.tagged(row, key: key), element.rendered else { return nil }
        return element
    }

    func drawnRowRect(key: Int) -> CGRect? {
        realizedRowElement(key: key).map { root.rect(of: $0) }
    }

    func drawnTarget(key: Int) -> ChatLoomDrawnRowTarget? {
        drawnRowRect(key: key).flatMap { drawnTarget(key: key, rect: $0) }
    }

    func drawnPressable(key: Int, id: String) -> Element? {
        guard let rows = root.runtime.lazyForEaches.first?.lazyRows, let index = positions[key].map({ order.count - 1 - $0 }),
              index < rows.count, let row = rows[index], let element = Self.tagged(row, key: key) else { return nil }
        var found: Element?
        element.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    func drawnPressable(key: Int, atRoot point: CGPoint) -> Element? {
        guard let element = realizedRowElement(key: key) else { return nil }
        var found: Element?
        element.forEachDescendant { if $0.style.pressScale != 1, $0.rendered, root.rect(of: $0).contains(point) { found = $0 } }
        return found
    }

    func drawnTarget(for item: HostedRowItem) -> ChatLoomDrawnRowTarget? {
        drawnKey(for: item).flatMap { drawnTarget(key: $0) }
    }

    func isDrawn(_ item: HostedRowItem) -> Bool? {
        guard let key = drawnKey(for: item), let owner = drawnRows else { return false }
        guard owner.realizedKeys.contains(key) else { return nil }
        return owner.registration(for: key) != nil
    }

    func drawnTarget(key: Int, rect: CGRect) -> ChatLoomDrawnRowTarget? {
        guard let owner = drawnRows, let registration = owner.registration(for: key), let item = drawnRowItem(for: key),
              let width = drawnWidth?.points else { return nil }
        let bubble = item.drawnBubbleFrame(rowWidth: width)
        let content = drawnContent(item, registration: registration, key: key) ?? DrawnContent()
        let space = drawnSpace(key: key, rect: rect)
        var regions = registration.regions
        if item.compactReply != nil, let row = realizedRowElement(key: key) {
            let header = "reply-\(key)"
            let info = "reply-info-\(key)"
            row.forEachDescendant { element in
                guard element.style.id == header || element.style.id == info else { return }
                let frame = root.rect(of: element)
                let origin = space.local(CGPoint(x: space.rightToLeft ? frame.maxX : frame.minX, y: frame.minY))
                regions.append((element.style.id == info ? .replyInfo : .reply, CGRect(origin: origin, size: frame.size)))
            }
        }
        return ChatLoomDrawnRowTarget(key: key, item: item, actions: item.historyRowActions, row: rect, dx: space.dx, bubble: bubble, time: content.time,
                                      texts: content.texts, body: content.selectables.first, selectables: content.selectables,
                                      regions: regions, textRuns: registration.textRuns, anchors: registration.anchors,
                                      rightToLeft: space.rightToLeft)
    }

    func revealView(for item: HostedRowItem) -> ChatSwipeReveal? {
        interaction?.native?.reveal(for: item)
    }

    func drawnCanMultiselect(_ item: HostedRowItem, location: NSPoint) -> Bool? {
        guard interaction?.native != nil, rowView(for: item) == nil, let target = drawnTarget(for: item) else { return nil }
        if let widget = item as? ChatCompactWidgetMediaItem, widget.geometry.media.contains(target.local(root.convert(location, from: nil))) {
            return false
        }
        if let photo = item as? ChatCompactMediaItem, photo.isBubbled, photo.chatInteraction.mode == .history,
           photo.parent.id.namespace == Namespaces.Message.Cloud, photo.messages.count == 1,
           photo.captionMessage == nil, photo.media is TelegramMediaImage,
           let cell = drawnRows?.visual.regions[target.key]?.first(where: { $0.kind == .media }) {
            let point = target.local(root.convert(location, from: nil))
            return !cell.frame.contains(point)
        }
        return target.body != nil
    }

    var hasDrawnReveals: Bool { interaction?.native?.hasReveals == true }

    func drawnRevealOffset(for item: any ChatFloatingAvatarRow) -> CGFloat? {
        guard let native = interaction?.native, let key = drawnKey(for: item) else { return nil }
        return native.revealOffset(for: key)
    }

    func focusContentFallback(_ item: HostedRowItem) -> Bool {
        guard item is ChatHistoryContentFallbackItem, let key = drawnKey(for: item) else { return false }
        guard let mount = controls.object(forKey: NSNumber(value: key))?.owner as? ChatHistoryContentFallbackMount, mount.item === item else { return false }
        return mount.focus()
    }

    func focusAnimation(_ item: HostedRowItem, innerId: AnyHashable? = nil, text: String?, range: NSRange?) -> Bool {
        if focusContentFallback(item) { return true }
        switch innerId?.base as? ChatHistoryEntryId {
        case let .message(message)?, let .mediaId(_, message)?:
            return interaction?.native?.focus(item, text: text, range: range, messageId: message.id) ?? false
        default:
            return interaction?.native?.focus(item, text: text, range: range) ?? false
        }
    }
}
