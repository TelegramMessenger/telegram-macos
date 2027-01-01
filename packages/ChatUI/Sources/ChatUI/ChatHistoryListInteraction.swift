import FeatureNavigation
import PlatformServices
import FoundationUtils
import Foundation
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import InputDataUI
import LoomApp; import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramCore
import TelegramTheme

extension ChatLoomHistoryList: LoomListHost {
    @_implements(LoomListHost, root) var page: any LoomPageView { root }

    private var mouseUpEvent: PlatformInputEvent? {
        Platform.current.input.currentEvent.flatMap { $0.kind == .mouseUp ? $0 : nil }
    }

    func handleNative(_ event: PlatformInputEvent) -> Bool {
        guard let native = interaction.native, root.window != nil else { return false }
        if let row = lastList.lazy.compactMap({ $0 as? ChatHistoryMessageRow }).first { native.observe(row.chatInteraction) }
        return native.handle(event)
    }

    private func pointerTarget(_ point: CGPoint) -> (key: Int, local: CGPoint, space: ChatLoomDrawnRowSpace, row: HostedRowItem, registered: ChatLoomTextBubble.Registered)? {
        guard let hit = realizedRow(at: point), let row = item(for: hit.key), let registered = drawnRows.registration(for: hit.key) else { return nil }
        let space = drawnSpace(key: hit.key, rect: hit.rect)
        return (hit.key, space.local(point), space, row, registered)
    }

    func prepareInteraction(for event: PlatformInputEvent) {
        guard event.kind == .mouseMoved, let window = root.window, (event.hostWindow ?? window) === window else { return }
        let location = event.locationInWindow
        let exposed = window.contentView?.hitTest(location)?.isDescendant(of: root) == true
        drawnDateHover(event, exposed: exposed)
        drawnRows.pointerMoved()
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
        let pointsAtButtons = LoomSkinHost.token("buttonPointer", screen: "chat.screen") == 1
        if pointsAtButtons, let service = drawnServiceHit(atRoot: point), ![.text, .photo].contains(service.region) { return .pointingHand }
        if let text = hit.row as? ChatCompactTextItem, let index = ChatLoomDrawnRichText.buttonAnchor(at: hit.local, in: hit.registered.anchors),
           text.isRichButtonActionable(index) { return .pointingHand }
        guard let row = hit.row as? any ChatHistoryMessageRow, let content = drawnContent(row, registration: hit.registered, key: hit.key) else { return nil }
        let cursor = ChatLoomDrawnRowInteraction.cursor(at: hit.local, over: content.texts)
        return pointsAtButtons && cursor == .arrow && drawnTarget(atRoot: point)?.isPressable(at: hit.local, host: self) == true ? .pointingHand : cursor
    }

    func bindInteraction() {
        interaction.tooltipText = { [weak self] key in
            let row = self?.item(for: key)
            if let compact = row as? ChatCompactTextItem { return compact.countdownText ?? compact.fullDate }
            if let card = row as? ChatCompactCardItem { return card.countdownText ?? card.fullDate }
            if let attachment = row as? ChatCompactAttachmentItem { return attachment.fullDate }
            if let media = row as? ChatCompactMediaHostedRow { return media.fullDate }
            return (row as? ChatCompactStickerLocationRow)?.fullDate
        }
        interaction.linkIsCurrent = { [weak self] key, layout in
            guard let self, let registration = self.drawnRows.registration(for: key) else { return false }
            return registration.texts.contains(where: { $0.layout.isSameText(as: layout) })
        }
        root.setPointerCursor { [weak self] point in (self?.drawnCursor(at: point)).map { "\($0)" } }
        bindNative(interaction)
    }

    var rowScope: String? { "history.rows" }
    func rowLocation(key: Int) -> (index: Int, count: Int, id: String)? {
        positions[key].map { (order.count - 1 - $0, order.count, "m\(key)") }
    }

    func realizedRow(atWindowPoint point: NSPoint) -> (key: Int, rect: CGRect)? { realizedRow(at: root.convert(point, from: nil)) }

    func item(atWindowPoint point: NSPoint) -> HostedRowItem? {
        guard let hit = realizedRow(atWindowPoint: point) else { return nil }
        return item(for: hit.key)
    }

    func scrollsHorizontally(atWindowPoint point: NSPoint) -> Bool {
        let local = root.convert(point, from: nil)
        guard root.window != nil, root.bounds.contains(local) else { return false }
        return root.hitsHorizontalScroll(at: local)
    }

    func realizedRow(at local: CGPoint) -> (key: Int, rect: CGRect)? {
        guard root.window != nil, root.bounds.contains(local), let row = root.renderedRow(at: local, within: rowScope),
              let key = row.key.asInt, positions[key] != nil else { return nil }
        return (key, row.rect)
    }

    struct DrawnContent {
        var texts: [ChatLoomDrawnRowInteraction.HoverText] = []
        var selectables: [ChatLoomDrawnRowInteraction.HoverText] = []
        var time: CGRect?
        var tips: [CGRect] = []
    }

    func drawnContent(_ item: ChatHistoryMessageRow, registration: ChatLoomTextBubble.Registered, key: Int) -> DrawnContent? {
        let selecting = item.chatInteraction.presentation.state == .selecting
        guard !registration.texts.isEmpty else { return nil }
        var content = DrawnContent()
        var stripOffsets: [String: CGFloat] = [:]
        for text in registration.texts {
            if selecting, text.richText != nil { continue }
            if text.role == .time {
                content.time = text.frame
                content.tips.append(text.frame)
            }
            let hover = text.hover(selecting: selecting, rightToLeft: root.pageRightToLeft) { id in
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
}

extension ChatLoomHistoryList {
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
            if let self, self.pins.photos.perform(name, arguments, in: self.root) { return }
            if name == "widgetNetworkNotice" {
                guard let key = arguments.first?.asInt, let row = self?.drawnRowItem(for: key) as? ChatCompactWidgetMediaItem,
                      row.chatInteraction.presentation.selectionState == nil else { return }
                row.showNetworkNotice()
                return
            }
            if name == "richSlide" {
                guard arguments.count == 3, let key = arguments[0].asInt, let first = arguments[1].asInt,
                      let page = arguments[2].asInt,
                      let row = self?.drawnRowItem(for: key) as? ChatCompactTextItem,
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
                      !self.floatingSeparators.contains(key) else { return }
                self.drawnRows.actionsState.dates.cancel()
                _ = date.accessibilityPerformPress()
                return
            }
            if name == "similarChannels" {
                guard arguments.count == 2, let key = arguments[0].asInt, case let .string(target) = arguments[1] else { return }
                (self?.item(for: key) as? ChatLoomHistoryServiceItem)?.openSimilar(target)
                return
            }
            if name == "drawnTopic" {
                guard let self, let key = arguments.first?.asInt, let topic = self.item(for: key) as? ChatLoomHistoryTopicItem,
                      !self.floatingSeparators.contains(key) else { return }
                _ = topic.accessibilityPerformPress()
                return
            }
            if name == "surfaceInstall" || name == "surfaceMenu" {
                guard let self, let key = arguments.first?.asInt, let row = self.item(for: key) as? ChatCompactLoomWidgetItem else { return }
                if name == "surfaceInstall" { return row.install() }
                guard let event = self.root.menuInput else { return }
                self.surfaceMenu.set((row.menuItems(in: .zero) |> deliverOnMainQueue |> take(1)).start(next: { [weak self] in
                    self?.root.showMenu($0, event: event)
                }))
                return
            }
            guard name == "drawnRow" else {
                previous?(name, arguments)
                return
            }
            guard let native = self?.interaction.native, arguments.count == 3, let key = arguments[0].asInt,
                  case let .string(kind) = arguments[1] else { return }
            if kind == "menu" {
                if let event = self?.root.menuInput {
                    _ = native.showMenu(key: key, event: event)
                }
            } else if kind == "action", let index = arguments[2].asInt {
                native.performAccessibilityAction(key: key, index: index)
            } else if let self, let row = self.drawnRowItem(for: key), let reply = row.compactReply,
                      row.chatInteraction.presentation.selectionState == nil {
                if kind == "reply" {
                    ChatCompactReply.activate(row, model: reply.model)
                } else if kind == "replyInfo", reply.model is SummarizeReplyModel {
                    row.context.openFeaturePage("cocoon")
                }
            }
        }
    }

    func drawnOffset(_ key: Int) -> CGFloat {
        interaction.native?.offset(for: key) ?? 0
    }

    func drawnSpace(key: Int, rect: CGRect) -> ChatLoomDrawnRowSpace {
        ChatLoomDrawnRowSpace(row: rect, dx: drawnOffset(key), rightToLeft: root.pageRightToLeft)
    }

    var drawnRoot: (any LoomPageView)? { root }

    var drawnKeys: [Int] { order.filter { item(for: $0) is ChatHistoryMessageRow } }

    var drawnRealizedKeys: Set<Int> { drawnRows.realizedKeys }

    func drawnKey(for item: HostedRowItem) -> Int? { keys[item.stableId] }

    func drawnRowItem(for key: Int) -> (any ChatHistoryMessageRow)? { item(for: key) as? ChatHistoryMessageRow }

    func drawnRowSize(for key: Int) -> CGSize? {
        guard let width = drawnWidth?.points, let index = positions[key], let height = LoomTableRow.height(rows[rows.count - 1 - index]) else { return nil }
        return CGSize(width: width, height: height)
    }

    func drawnImageName(_ image: LoomPixelImage) -> String? { drawnRows.images.admit([image])?.first }

    func drawnReleaseImage(_ name: String) { drawnRows.images.release(name) }

    func drawnHasTextSelection(key: Int) -> Bool { drawnRows.registration(for: key)?.texts.contains { $0.selectable && $0.layout.selectedRange.range.location != NSNotFound } == true }

    func drawnText(key: Int, layout: ChatDrawnSelectableText) -> ChatLoomDrawnRowInteraction.HoverText? {
        guard let registration = drawnRows.registration(for: key), let item = drawnRowItem(for: key),
              let content = drawnContent(item, registration: registration, key: key) else { return nil }
        return content.texts.first(where: { $0.layout.isSameText(as: layout) })
    }

    func drawnTarget(atRoot point: CGPoint) -> ChatLoomDrawnRowTarget? {
        guard let hit = realizedRow(at: point), let element = realizedRowElement(key: hit.key, forMotion: true),
              !root.isLifted(element) else { return nil }
        return drawnTarget(key: hit.key, rect: hit.rect)
    }

    func drawnRowRect(key: Int) -> CGRect? { realizedRowRect(key: key) }

    func drawnTarget(key: Int) -> ChatLoomDrawnRowTarget? { drawnRowRect(key: key).flatMap { drawnTarget(key: key, rect: $0) } }

    func drawnPressable(key: Int, id: String) -> Element? {
        realizedRowPart(key: key, id: id)
    }

    func drawnPressable(key: Int, atRoot point: CGPoint) -> Element? {
        realizedRowPress(key: key, at: point)
    }

    func drawnTarget(for item: HostedRowItem) -> ChatLoomDrawnRowTarget? { drawnKey(for: item).flatMap { drawnTarget(key: $0) } }

    func isDrawn(_ item: HostedRowItem) -> Bool? {
        guard let key = drawnKey(for: item) else { return false }
        guard drawnRows.realizedKeys.contains(key) else { return nil }
        return drawnRows.registration(for: key) != nil
    }

    private static let raised: Set<ChatLoomTextBubble.Region> = [.reply, .replyInfo, .verification, .status, .effect]

    private func drawnTarget(key: Int, rect: CGRect) -> ChatLoomDrawnRowTarget? {
        guard let registration = drawnRows.registration(for: key), let item = drawnRowItem(for: key),
              let width = drawnWidth?.points else { return nil }
        let bubble = item.drawnBubbleFrame(rowWidth: width)
        let content = drawnContent(item, registration: registration, key: key) ?? DrawnContent()
        let space = drawnSpace(key: key, rect: rect)
        var regions = registration.regions
        for (id, frame) in realizedRowFrames(key: key) {
            guard let region = ChatLoomDrawnRowChrome.region(id: id, key: key) else { continue }
            let origin = space.local(CGPoint(x: space.rightToLeft ? frame.maxX : frame.minX, y: frame.minY))
            regions.insert((region, CGRect(origin: origin, size: frame.size)), at: Self.raised.contains(region) ? regions.count : 0)
        }
        return ChatLoomDrawnRowTarget(key: key, item: item, actions: item.historyRowActions, row: rect, dx: space.dx, bubble: bubble, time: content.time,
                                      texts: content.texts, body: content.selectables.first, selectables: content.selectables,
                                      regions: regions, textRuns: registration.textRuns, anchors: registration.anchors,
                                      rightToLeft: space.rightToLeft)
    }

    func revealView(for item: HostedRowItem) -> ChatLoomDrawnReveal? { interaction.native?.reveal(for: item) }

    func drawnCanMultiselect(_ item: HostedRowItem, location: NSPoint) -> Bool? {
        guard interaction.native != nil, let target = drawnTarget(for: item) else { return nil }
        if let widget = item as? ChatCompactWidgetMediaItem, widget.geometry.media.contains(target.local(root.convert(location, from: nil))) {
            return false
        }
        if let photo = item as? ChatCompactMediaItem, photo.isBubbled, photo.chatInteraction.mode == .history,
           photo.parent.id.namespace == Namespaces.Message.Cloud, photo.messages.count == 1,
           photo.captionMessage == nil, photo.media is TelegramMediaImage,
           let cell = drawnRows.visual.regions[target.key]?.first(where: { $0.kind == .media }) {
            let point = target.local(root.convert(location, from: nil))
            return !cell.frame.contains(point)
        }
        return target.body != nil && !root.hitsDrag(at: root.convert(location, from: nil))
    }

    var hasDrawnReveals: Bool { interaction.native?.hasReveals == true }

    func drawnRevealOffset(for item: any ChatFloatingAvatarRow) -> CGFloat? {
        guard let native = interaction.native, let key = drawnKey(for: item) else { return nil }
        return native.revealOffset(for: key)
    }

    func focusAnimation(_ item: HostedRowItem, innerId: AnyHashable? = nil, text: String?, range: NSRange?) -> Bool {
        switch innerId?.base as? ChatHistoryEntryId {
        case let .message(message)?, let .mediaId(_, message)?:
            return interaction.native?.focus(item, text: text, range: range, messageId: message.id) ?? false
        default:
            return interaction.native?.focus(item, text: text, range: range) ?? false
        }
    }
}
