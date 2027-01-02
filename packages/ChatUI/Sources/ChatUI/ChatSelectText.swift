import ChatCore; import Foundation
import ChatPermissions
import PlatformServices
import HostedRows
import LoomUI
import TelegramCore

import SwiftSignalKit
import LoomApp
import InputTextView
import InputView
import TelegramTheme
import TelegramUtils
import InputDataUI
import InAppSettings

struct SelectContainer {
    let value: ChatTextValue
    let range: NSRange
    let index: Int
    let header: String?
    fileprivate let copyHeader: ChatSelectionCopyHeader?
}

final class SelectManager {
    fileprivate weak var chatInteraction: ChatInteraction?
    private(set) lazy var focus = Hosts.current.focusAnchor(copied: { [weak self] in self?.copy() }, selected: { [weak self] in self?.offeredText }, resigned: { [weak self] in self?.leaveHistory() })

    private func leaveHistory() {
        removeAll()
        guard let input = chatInteraction?.presentation.effectiveInput, !input.selectionRange.isEmpty else { return }
        chatInteraction?.update { $0.withUpdatedEffectiveInputState(input.withUpdatedRange(input.selectionRange.upperBound ..< input.selectionRange.upperBound)) }
    }
    
    fileprivate final class RangeEntry {
        let stableId: AnyHashable
        weak var selection: ChatTextSelectionHolder? {
            didSet { if let oldValue, oldValue !== selection { earlier.append(Earlier(holder: oldValue)) } }
        }
        private struct Earlier { weak var holder: ChatTextSelectionHolder? }
        private var earlier: [Earlier] = []
        var container: SelectContainer
        init(stableId: AnyHashable, selection: ChatTextSelectionHolder?, container: SelectContainer) {
            self.stableId = stableId
            self.selection = selection
            self.container = container
        }

        func clearHighlight() {
            for holder in [selection] + earlier.map(\.holder) { holder?.selectedRange.range = NSMakeRange(NSNotFound, 0) }
        }

        func replace(_ old: ChatTextSelectionHolder, with new: ChatTextSelectionHolder) {
            if selection === old {
                follow(new)
            } else if earlier.contains(where: { $0.holder === old }) {
                earlier.append(Earlier(holder: new))
            }
        }

        func follow(_ holder: ChatTextSelectionHolder) {
            earlier.removeAll { $0.holder == nil || $0.holder === holder }
            selection = holder
        }
    }

    private var ranges:Atomic<[RangeEntry]> = Atomic(value: [])

    private let selectionOrder = Atomic<[AnyHashable: Int]>(value: [:])

    func add(range: NSRange, layout: ChatDrawnSelectableText, header: String? = nil, copyHeader: ChatSelectionCopyHeader? = nil, stableId: AnyHashable, index: Int) {
        add(range: range, selection: layout.selectionHolder, value: layout.value, header: header, copyHeader: copyHeader, stableId: stableId, index: index)
    }

    fileprivate func add(range: NSRange, selection: ChatTextSelectionHolder?, value: ChatTextValue, header: String?, copyHeader: ChatSelectionCopyHeader? = nil, stableId: AnyHashable, index: Int) {
        _ = selectionOrder.modify { $0.merging([stableId: $0.count]) { known, _ in known } }
        _ = ranges.modify { ranges in
            var ranges = ranges
            let value = RangeEntry(stableId: stableId, selection: selection, container: SelectContainer(value: value, range: range, index: index, header: header, copyHeader: copyHeader))
            ranges.insert(value, at: ranges.firstIndex { $0.stableId == stableId } ?? ranges.endIndex)
            return ranges
        }
    }

    fileprivate func currentRanges() -> [AnyHashable: [RangeEntry]] {
        ranges.with { Dictionary(grouping: $0, by: \.stableId).mapValues { $0.sorted { $0.container.index < $1.container.index } } }
    }

    func removeAll() {
        _ = selectionOrder.swap([:])
        _ = ranges.modify { $0.forEach { $0.clearHighlight() }; return [] }
        NotificationCenter.default.post(name: ChatLoomDrawnRowNative.selectionDidChange, object: self)
    }

    var isEmpty:Bool {
        return ranges.with { $0.isEmpty }
    }

    func marksText(in history: ChatLoomHistoryModel) -> Bool {
        ranges.with { $0.contains { $0.container.range.length > 0 && history.item(stableId: $0.stableId) != nil } }
    }

    var coversSeveralTexts: Bool {
        ranges.with { $0.filter { $0.container.range.length > 0 }.count > 1 }
    }
    
    
    var offeredText: String? {
        guard let chatInteraction, let peer = chatInteraction.peer else { return nil }
        let cachedData = chatInteraction.presentation.cachedData
        guard !chatExportIsRestricted(peer: peer, cachedData: cachedData), protectedMessage(cachedData) == nil, ranges.with({ $0.allSatisfy { entry in
            let hidden = (entry.selection as? ChatHostSelectableText)?.host.spoilers.map(\.range) ?? entry.container.value.spoilerRanges
            return hidden.allSatisfy { NSIntersectionRange($0, entry.container.range).length == 0 }
        } }) else { return nil }
        return renderSelectedText(copying: true)?.copy?.text
    }

    var selectedText: String {
        renderSelectedText()?.text ?? ""
    }

    func renderSelectedText(copying: Bool = false) -> (text: String, copy: ChatTextCopy?)? {
        let ranges = ranges.with { $0.map { ($0.stableId, $0.container) } }
        guard !ranges.isEmpty else { return ("", nil) }

        let positions = selectionOrder.with { $0 }
        var rowNumbers: [AnyHashable: Int] = [:]
        var fragments: [String?] = []
        var copies: [ChatTextCopy?] = []
        let records: [Value] = ranges.enumerated().map { offset, entry in
            let (stableId, container) = entry
            let row = rowNumbers[stableId] ?? rowNumbers.count
            rowNumbers[stableId] = row
            let range = container.range
            let source = container.value.string as NSString
            let textLength = source.length
            let valid = range.location >= 0 && range.location <= textLength && range.length >= 0 && range.length <= textLength - range.location
            let fragment = valid ? ChatTextCopy.trimmed(source.substring(with: range)) : nil
            fragments.append(fragment)
            copies.append(copying && valid ? container.value.copy(range, trims: true, linkURL: { ($0 as? inAppLink)?.copied }) : nil)
            let text = (fragment ?? "") as NSString
            return .record(LoomRecord([
                "input": .int(offset), "id": .int(row), "position": .int(positions[stableId] ?? Int.max), "index": .int(container.index),
                "header": container.header.map(Value.string) ?? .null, "message": container.copyHeader?.value ?? .null,
                "valid": .bool(valid), "location": .int(range.location), "length": .int(range.length), "textLength": .int(textLength),
                "lastUnit": text.length > 0 ? .int(Int(text.character(at: text.length - 1))) : .null,
                "previousUnit": text.length > 1 ? .int(Int(text.character(at: text.length - 2))) : .null
            ]))
        }
        let plan = ChatSelectionCopyLoom.request("selectedRanges", [.list(records), .int(positions.count)])
        guard plan.count == fragments.count else { return nil }
        var result = "", copied = "", length = 0
        var copiedAttributes: [ChatTextInputAttribute] = []
        func add(_ string: String) { copied += string; length += string.utf16.count }
        for step in plan {
            guard case let .record(item) = step, let index = item["input"]?.asInt, fragments.indices.contains(index) else { return nil }
            let before = item["before"]?.asString ?? ""
            let after = (item["after"]?.asString ?? "") + (item["newline"]?.isTruthy == true ? "\n" : "")
            result += before + (fragments[index] ?? "") + after
            guard copying else { continue }
            add(before)
            if fragments[index] != nil, let copy = copies[index] {
                copiedAttributes += copy.attributes.map { $0.updateRange($0.range.lowerBound + length ..< $0.range.upperBound + length) }
                add(copy.text)
            }
            add(after)
        }
        return (result, copying ? ChatTextCopy(text: copied, attributes: copiedAttributes) : nil)
    }

    private func protectedMessage(_ cachedData: EngineCachedPeerData?) -> EngineMessage? {
        ranges.with { $0.compactMap { $0.container.copyHeader?.message }.first { ChatCompactRowHelpers.mediaProtected($0, cachedData: cachedData) } }.map(EngineMessage.init)
    }

    func copy(for chatInteraction: ChatInteraction? = nil) {
        let chatInteraction = chatInteraction ?? self.chatInteraction
        if let window = chatInteraction?.interactionContext.window, let peer = chatInteraction?.peer, peer.isCopyProtected(cachedData: chatInteraction?.presentation.cachedData) {
            showProtectedCopyAlert(peer, for: window)
            return
        }
        if let message = protectedMessage(chatInteraction?.presentation.cachedData) {
            if let window = chatInteraction?.interactionContext.window { showProtectedCopyAlert(message._asMessage(), for: window) }
            return
        }
        
        guard let (selectedText, copy) = renderSelectedText(copying: true) else { return }
        if !selectedText.isEmpty {
            if !DeviceSettings.enableRTF || copy?.write() != true {
                Platform.current.pasteboard.copy(selectedText)
            }
        } else if let chatInteraction, let selectionState = chatInteraction.presentation.selectionState {
            let cachedData = chatInteraction.presentation.cachedData
            let window = chatInteraction.interactionContext.window
            let requests = selectionState.selectedIds.map(TelegramEngine.EngineData.Item.Messages.Message.init(id:))
            _ = (chatInteraction.interactionContext.engine.data.get(EngineDataList(requests)) |> deliverOnMainQueue).start(next: { found in
                let allowed = Self.messagesAllowedForCopy(found.compactMap { $0 }, cachedData: cachedData) { blocked in
                    showProtectedCopyAlert(blocked._asMessage(), for: window)
                }
                if let text = ChatSelectionCopyLoom.transcript(allowed.map { $0._asMessage() }, for: chatInteraction) {
                    Platform.current.pasteboard.copy(text)
                }
            })
        }
        
    }
    
    static func messagesAllowedForCopy(_ messages: [EngineMessage], cachedData: EngineCachedPeerData?, onBlocked: (EngineMessage) -> Void) -> [EngineMessage] {
        if let blocked = messages.first(where: { $0._asMessage().isCopyProtected(cachedData: cachedData) }) {
            onBlocked(blocked)
        }
        return messages.filter { !$0._asMessage().isCopyProtected(cachedData: cachedData) }.sorted { $0.index < $1.index }
    }

    func extendCharacterSelection(forward: Bool) -> Bool {
        var moved = false
        _ = ranges.modify { ranges in
            guard let entry = forward ? ranges.last : ranges.first, let selection = entry.selection else { return ranges }
            let container = entry.container
            guard let range = ChatPlainLabel.characterRange(container.range, textLength: container.value.length, cursor: selection.selectedRange.anchor, forward: forward, stopsAtEnd: true) else { return ranges }
            selection.selectedRange.range = range
            entry.container = SelectContainer(value: container.value, range: range, index: container.index, header: container.header, copyHeader: container.copyHeader)
            moved = true
            return ranges
        }
        return moved
    }

    func moveSelection(from old: ChatDrawnSelectableText, to new: ChatDrawnSelectableText) {
        ranges.with { entries in
            for entry in entries { entry.replace(old.selectionHolder, with: new.selectionHolder) }
        }
    }

    func adoptSelection(for stableId: AnyHashable, index: Int, in layout: ChatDrawnSelectableText) {
        restoreSelection(for: stableId) { $0 == index ? layout : nil }
    }

    func restoreSelection(for stableId: AnyHashable, in layouts: [ChatDrawnSelectableText]) {
        restoreSelection(for: stableId) { layouts.indices.contains($0) ? layouts[$0] : nil }
    }

    private func restoreSelection(for stableId: AnyHashable, layoutAt: (Int) -> ChatDrawnSelectableText?) {
        ranges.with { entries in
            for entry in entries where entry.stableId == stableId {
                let selection = entry.container
                guard let layout = layoutAt(selection.index), (layout.value.string as NSString).isEqual(to: selection.value.string) else { continue }
                entry.follow(layout.selectionHolder)
                layout.selectedRange.range = selection.range
            }
        }
    }

    func contains(_ range: NSRange, stableId: AnyHashable) -> Bool {
        ranges.with { $0.contains { $0.stableId == stableId && $0.container.range == range } }
    }
    
}

let selectManager:SelectManager = SelectManager()

typealias ChatSelectionCoordinates = ChatHistoryDocumentCoordinates

protocol ChatSelectTextSource: AnyObject {
    var selectionCoordinates: ChatSelectionCoordinates? { get }
    var selectionRowCount: Int { get }
    func selectionRow(at documentPoint: NSPoint) -> Int
    func selectionRowFrame(stableId: AnyHashable) -> NSRect?
    var selectionList: ChatLoomHistoryList? { get }
    func selectionItem(at row: Int) -> HostedRowItem?
    func selectionCanMultiselect(at row: Int, location: NSPoint) -> Bool
    func selectionContains(windowPoint: NSPoint) -> Bool
    func selectionOwns(_ hitView: PlatformHost?, at windowPoint: CGPoint) -> Bool
    func selectionMouseInside() -> Bool
    func selectionAddScrollListener(_ listener: @escaping () -> Void) -> AnyObject
    func selectionRemoveScrollListener(_ token: AnyObject)
}

extension ChatSelectTextSource {
    func selectionChatRow(at row: Int) -> (ChatLoomDrawnRowTarget, any LoomPageView)? {
        guard let list = selectionList, list.interaction.native != nil, let item = selectionItem(at: row),
              let target = list.drawnTarget(for: item) else { return nil }
        return (target, list.root)
    }
}

struct ChatMessageDragSelection {
    let selecting: Bool
    private(set) var changedIds: Set<EngineMessage.Id> = []

    init(selecting: Bool) {
        self.selecting = selecting
    }

    mutating func record(from before: Set<EngineMessage.Id>, to after: Set<EngineMessage.Id>) {
        if let changed = ChatHistoryTextSelectionLoom.changedMessages(changedIds, before: before, after: after, selecting: selecting) {
            changedIds = changed
        }
    }

    mutating func restoreOutside(_ range: Set<EngineMessage.Id>, selected: Set<EngineMessage.Id>) -> Set<EngineMessage.Id> {
        ChatHistoryTextSelectionLoom.restoreMessages(&changedIds, inRange: range, selected: selected, selecting: selecting)
    }
}

final class ChatSelectText {

    private var pressed: (stableId: AnyHashable, offset: NSPoint)?
    private var beginInnerLocation: NSPoint? {
        pressed.flatMap { place in table.selectionRowFrame(stableId: place.stableId).map { NSPoint(x: $0.minX + place.offset.x, y: $0.minY + min(place.offset.y, $0.height - 1)) } }
    }
    private var endInnerLocation:NSPoint = NSMakePoint(-1, -1)
    private let table: ChatSelectTextSource
    private let historyScrollerGesture = ChatHistoryScrollerGesture()
    private var scrollListener: AnyObject?
    private var messageDragSelection: ChatMessageDragSelection?
    private var started:Bool = false
    private var pressedOnHistory = false
    private var lastPressureEventStage = 0
    private var inPressedState = false
    private var locationInWindow: NSPoint? = nil
    private var reversible: Bool = false
    private var isDragConfirmed: Bool = false
    private var granularity: ChatTextSelectionGranularity = .character

    init(source: ChatSelectTextSource) {
        self.table = source
    }

    private func resetDrag() {
        started = false
        pressed = nil
        locationInWindow = nil
        messageDragSelection = nil
        isDragConfirmed = false
        inPressedState = false
    }

    func initializeHandlers(for window: HandlerWindow, chatInteraction: ChatInteraction) {
        reversible = chatInteraction.mode.isSavedMode && !chatInteraction.isProfileTab
        selectManager.chatInteraction = chatInteraction
        removeScrollListener()
        scrollListener = table.selectionAddScrollListener { [weak self, weak chatInteraction, weak window] in
            guard let self, let chatInteraction, let window, started, isDragConfirmed, !inPressedState,
                  window.focusTarget === selectManager.focus, pressed != nil, Platform.current.input.pressedMouseButtons & 1 != 0,
                  !chatInteraction.presentation.isSelecting, !LoomPopovers.has(in: window), !LoomModals.has(in: window),
                  let coordinates = table.selectionCoordinates else { return }
            endInnerLocation = coordinates.point(fromWindow: window.pointerLocation)
            runSelector(window: window, chatInteraction: chatInteraction)
        }

        for kind in [PlatformEventKind.mouseDown, .rightMouseDown, .mouseMoved, .mouseDragged, .mouseUp, .pressure] {
            window.set(kind, with: self, priority: .supreme) { [weak self, weak window] event -> KeyHandlerResult in
                guard let self, let window else { return .rejected }
                let canSelect = !LoomModals.has(in: window)
                guard let list = table.selectionList, list.root.hostWindow === window else { return .rejected }
                if historyScrollerGesture.handle(event, scroller: canSelect ? (table as? ChatLoomHistoryListHost)?.selectionScroller(for: event) : nil, willBegin: resetDrag) { return .invoked }
                guard canSelect else { return .rejected }
                if list.handleNative(event) { return .invoked }
                list.prepareInteraction(for: event)
                return .rejected
            }
        }

        window.set(.mouseDown, with: self, priority: .medium) { [weak self, weak chatInteraction, weak window] event -> KeyHandlerResult in
            guard let self, let chatInteraction, let window else { return .rejected }
            resetDrag()
            let point = event.locationInWindow
            locationInWindow = point
            granularity = ChatTextSelectionGranularity(clickCount: event.clickCount)
            pressedOnHistory = table.selectionOwns(window.host(at: point), at: point)
            guard let coordinates = table.selectionCoordinates else { return .invokeNext }
            let documentPoint = coordinates.point(fromWindow: point)
            let row = table.selectionRow(at: documentPoint)
            let selecting = chatInteraction.presentation.isSelecting
            if row >= 0, pressedOnHistory, table.selectionContains(windowPoint: point), !LoomModals.has(in: window),
               selecting || table.selectionCanMultiselect(at: row, location: point) {
                let stableId = table.selectionItem(at: row)?.stableId
                pressed = stableId.flatMap { id in self.table.selectionRowFrame(stableId: id).map { (id, NSPoint(x: documentPoint.x - $0.minX, y: documentPoint.y - $0.minY)) } }
                started = pressed != nil
            }
            if row >= 0, let (target, root) = table.selectionChatRow(at: row) {
                let local = target.local(root.convert(point, from: nil))
                guard ChatHistoryTextSelectionLoom.beginsMessageSelection(inBubble: target.bubble.contains(local), selecting: selecting, bubbled: theme.bubbled) else { return .invokeNext }
                let select = !target.isSelectInGroup(local)
                messageDragSelection = ChatMessageDragSelection(selecting: select)
                if started && selecting {
                    let before = chatInteraction.presentation.selectionState?.selectedIds ?? []
                    target.toggleSelected(select, at: window.pointerLocation, in: root)
                    messageDragSelection?.record(from: before, to: chatInteraction.presentation.selectionState?.selectedIds ?? [])
                }
            }
            return .invokeNext
        }

        window.set(.mouseUp, with: self, priority: .medium) { [weak self, weak chatInteraction] event -> KeyHandlerResult in
            self?.resetDrag()
            let pressedOnHistory = self?.pressedOnHistory == true
            self?.pressedOnHistory = false

            Queue.mainQueue().justDispatch { [weak chatInteraction] in
                guard pressedOnHistory, self?.table.selectionCoordinates != nil, let chatInteraction,
                      chatInteraction.presentation.selectionState?.selectedIds.isEmpty == true else { return }
                chatInteraction.update { $0.withoutSelectionState() }
            }
            return .invokeNext
        }
        
        window.set(.mouseDragged, with: self, priority: .medium) { [weak self, weak chatInteraction, weak window] event -> KeyHandlerResult in
            guard let self, let chatInteraction, let window else { return .rejected }
            self.endInnerLocation = self.table.selectionCoordinates?.point(fromWindow: window.pointerLocation) ?? NSZeroPoint

            let selecting = chatInteraction.presentation.isSelecting
            let pressure = self.inPressedState
            let crossedThreshold = !self.isDragConfirmed && (self.locationInWindow.map { chatTextSelectionDidDrag(from: $0, to: event.locationInWindow) } ?? false)
            guard let step = ChatHistoryTextSelectionLoom.drag(started: self.started, anchor: self.pressed != nil,
                                                               popover: self.started && LoomPopovers.has(in: window), selecting: selecting, clickCount: event.clickCount,
                                                               confirmed: self.isDragConfirmed, crossedThreshold: crossedThreshold, pressure: pressure) else {
                return .invokeNext
            }
            self.started = step.running
            self.isDragConfirmed = step.confirmed
            var action = step.action
            var consume = step.consume
            if step.scroll {
                table.selectionList.map { $0.root.autoscroll(in: $0.scope, with: event) }
                let selectingNow = chatInteraction.presentation.isSelecting
                let pressureNow = self.inPressedState
                if (selectingNow != selecting || pressureNow != pressure),
                   let updated = ChatHistoryTextSelectionLoom.scrolled(selecting: selectingNow, pressure: pressureNow) {
                    action = updated.action
                    consume = updated.consume
                }
            }
            switch action {
            case .text:
                self.runSelector(window: window, chatInteraction: chatInteraction)
                if window.focusTarget !== selectManager.focus { window.makeFirstResponder(selectManager.focus) }
            case .messages:
                self.runSelector(false, window: window, chatInteraction: chatInteraction)
            case .idle:
                break
            }
            return consume ? .invoked : .invokeNext
        }
        
        window.set(.pressure, with: self, priority: .medium) { [weak self] (event) -> KeyHandlerResult in
            guard let self else { return .rejected }
            if event.stage == 2 && lastPressureEventStage < 2 { inPressedState = true }
            self.lastPressureEventStage = event.stage
            return .rejected
        }
        
        window.set(.A, .command, with: self, priority: .medium) { _ in .rejected }
    }
    
    private func runSelector(_ selectingText: Bool = true, window: HandlerWindow, chatInteraction: ChatInteraction) {
        guard let beginInnerLocation, let coordinates = table.selectionCoordinates else { return }
        let anchor = table.selectionRow(at: beginInnerLocation)
        let target = table.selectionRow(at: endInnerLocation)
        let inBubble: Bool?
        if selectingText, anchor >= 0, target >= 0, let (row, root) = table.selectionChatRow(at: anchor) {
            inBubble = row.bubble.contains(row.local(root.convert(coordinates.point(inWindow: beginInnerLocation), from: nil)))
        } else {
            inBubble = nil
        }
        guard let span = ChatHistoryTextSelectionLoom.span(anchor: anchor, target: target, count: table.selectionRowCount,
                                                           text: selectingText, selecting: chatInteraction.presentation.isSelecting,
                                                           inBubble: inBubble, bubbled: theme.bubbled, inside: inBubble != nil && table.selectionMouseInside(),
                                                           character: granularity == .character, verticalDistance: abs(beginInnerLocation.y - endInnerLocation.y)) else { return }
        if span.action == .messages {
            updateMessageDragSelection(in: span.rows, windowPoint: window.pointerLocation, chatInteraction: chatInteraction)
            return
        }
        guard span.action == .text else { return }

        let preserved = selectManager.currentRanges()

        selectManager.removeAll()

        for i in span.rows {
            guard let item = table.selectionItem(at: i) else { continue }
            let stableId = item.stableId
            guard let list = table.selectionList, let native = list.interaction.native,
                  let target = list.drawnTarget(for: item), !target.selectables.isEmpty else {
                for entry in preserved[stableId] ?? [] {
                    entry.selection?.selectedRange.range = entry.container.range
                    selectManager.add(range: entry.container.range, selection: entry.selection, value: entry.container.value, header: entry.container.header, copyHeader: entry.container.copyHeader, stableId: stableId, index: entry.container.index)
                }
                continue
            }
            var header = target.copyHeader
            let root = list.root
            func selectionFrame(_ frame: CGRect) -> NSRect {
                coordinates.rect(fromView: coordinates.view.rect(root.convert(frame, to: nil), fromHost: nil))
            }
            let intersections = target.selectables.map { text in
                let viewRect = selectionFrame(target.rootRect(text.frame))
                let rect = NSRect(x: viewRect.midX, y: min(beginInnerLocation.y, endInnerLocation.y),
                                  width: abs(endInnerLocation.x - beginInnerLocation.x), height: abs(endInnerLocation.y - beginInnerLocation.y))
                return rect.intersects(viewRect)
            }
            let endpoints = ChatHistoryTextSelectionLoom.endpoints(row: i, span: span, reversible: reversible,
                                                                    intersections: intersections, direction: Double(beginInnerLocation.y - endInnerLocation.y))
            guard endpoints.count == target.selectables.count else { continue }
            for (j, pair) in endpoints.enumerated() {
                let text = target.selectables[j]
                let layout = text.layout
                if let (start, end) = pair, layout.mayItems, root.window != nil {
                    let frame = target.rootRect(text.frame)
                    let begin = root.convert(coordinates.point(inWindow: beginInnerLocation), from: nil)
                    let finish = root.convert(coordinates.point(inWindow: endInnerLocation), from: nil)
                    let beginViewLocation = NSPoint(x: begin.x - frame.minX, y: begin.y - frame.minY)
                    let endViewLocation = NSPoint(x: finish.x - frame.minX, y: finish.y - frame.minY)
                    func point(_ endpoint: ChatHistoryTextSelectionLoom.Endpoint) -> NSPoint {
                        switch endpoint {
                        case .begin: return beginViewLocation
                        case .end: return endViewLocation
                        case .top: return .zero
                        case .bottom: return NSPoint(x: layout.layoutSize.width, y: .greatestFiniteMagnitude)
                        }
                    }

                    let anchor = selectionFrame(frame).contains(beginInnerLocation) ? beginViewLocation : nil
                    let from = point(start)
                    let to = point(end)
                    let range = layout.drawnSelectedRange(startPoint: from, currentPoint: to, granularity: granularity, anchor: anchor)
                    layout.selectedRange.range = range
                    layout.selectedRange.anchor = from.x > to.x ? range.max : range.min
                    selectManager.add(range: range, layout: layout, copyHeader: header, stableId: stableId, index: j)
                    native.scheduleRefresh()
                    header = nil
                }
            }
        }
    }

    private func updateMessageDragSelection(in rows: ClosedRange<Int>, windowPoint: NSPoint, chatInteraction: ChatInteraction) {
        guard let selecting = messageDragSelection?.selecting else { return }
        let before = chatInteraction.presentation.selectionState?.selectedIds ?? []
        for row in rows {
            guard let (target, root) = table.selectionChatRow(at: row) else { continue }
            target.toggleSelected(selecting, at: windowPoint, in: root)
        }
        guard let selected = chatInteraction.presentation.selectionState?.selectedIds else { return }
        messageDragSelection?.record(from: before, to: selected)
        guard messageDragSelection?.changedIds.isEmpty == false else { return }

        var idsInRange: Set<EngineMessage.Id> = []
        for row in rows {
            if let item = table.selectionItem(at: row) as? ChatHistoryMessageRow { idsInRange.formUnion(item.messages.lazy.map(\.id)) }
        }
        if let restored = messageDragSelection?.restoreOutside(idsInRange, selected: selected), restored != selected {
            chatInteraction.update { $0.withUpdatedSelectedMessages(restored) }
        }
    }
    
    func removeHandlers(for window: HandlerWindow) {
        window.removeAllHandlers(for: self)
        removeScrollListener()
    }
    
    private func removeScrollListener() {
        if let scrollListener { table.selectionRemoveScrollListener(scrollListener) }
        scrollListener = nil
    }
    
}
