import LoomAppKit
import Foundation
import PlatformServices
import HostedRows
import LoomUI
import TelegramCore

import Postbox
import SwiftSignalKit
import LoomCore
import InputTextView
import ChatDrawnRows
import InputView
import TelegramTheme
import TelegramUtils
import HTMLBubbles
import InputDataUI
func showCopyRestriction(_ message: Message, chatInteraction: ChatInteraction) -> Bool {
    guard message.isCopyProtected(cachedData: chatInteraction.presentation.cachedData) else {
        return false
    }
    showProtectedCopyAlert(message, for: chatInteraction.interactionContext.window)
    return true
}

func restrictCopying(_ interactions: TextViewInteractions, message: Message, chatInteraction: ChatInteraction, isBlocked: @escaping () -> Bool) {
    let copy = interactions.copy
    interactions.copy = { [weak chatInteraction] in
        guard isBlocked() else {
            return copy?() ?? false
        }
        if let chatInteraction {
            _ = showCopyRestriction(message, chatInteraction: chatInteraction)
        }
        return true
    }
    let processURL = interactions.processURL
    let makeLinkType = interactions.makeLinkType
    interactions.processURL = { [weak chatInteraction] link in
        if case .code = makeLinkType((link, "")), isBlocked() {
            if let chatInteraction {
                _ = showCopyRestriction(message, chatInteraction: chatInteraction)
            }
            return
        }
        processURL(link)
    }
}

struct SelectContainer {
    let value: ChatTextValue
    let range: NSRange
    let index: Int
    let header: String?
    fileprivate let copyHeader: ChatSelectionCopyHeader?
}

class SelectManager : PlatformResponder {
    static let didChangeNotification = Notification.Name("SelectManagerDidChange")
    fileprivate weak var chatInteraction: ChatInteraction?
    override init() {
        super.init()
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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

    private final class SelectionOrder {
        var positions: [AnyHashable: Int] = [:]
    }

    private let selectionOrder = Atomic(value: SelectionOrder())

    @discardableResult private func registerSelection(_ stableId: AnyHashable) -> Bool {
        var inserted = false
        _ = selectionOrder.modify { order in
            if order.positions[stableId] == nil {
                order.positions[stableId] = order.positions.count
                inserted = true
            }
            return order
        }
        return inserted
    }

    public func add(range: NSRange, layout: ChatDrawnSelectableText, header: String?, stableId: AnyHashable, index: Int) {
        add(range: range, selection: layout.selectionHolder, value: layout.value, header: header, stableId: stableId, index: index)
    }

    func add(range: NSRange, layout: ChatDrawnSelectableText, copyHeader: ChatSelectionCopyHeader?, stableId: AnyHashable, index: Int) {
        add(range: range, selection: layout.selectionHolder, value: layout.value, header: nil, copyHeader: copyHeader, stableId: stableId, index: index)
    }

    fileprivate func add(range: NSRange, selection: ChatTextSelectionHolder?, value: ChatTextValue, header: String?, copyHeader: ChatSelectionCopyHeader? = nil, stableId: AnyHashable, index: Int) {
        let isNewRow = registerSelection(stableId)
        _ = ranges.modify { ranges in
            var ranges = ranges
            let value = RangeEntry(stableId: stableId, selection: selection, container: SelectContainer(value: value, range: range, index: index, header: header, copyHeader: copyHeader))
            if !isNewRow, let index = ranges.firstIndex(where: { $0.stableId == stableId }) {
                ranges.insert(value, at: index)
            } else {
                ranges.append(value)
            }
            return ranges
        }
    }

    fileprivate func currentRanges() -> [AnyHashable: [RangeEntry]] {
        return ranges.with { ranges in
            var result: [AnyHashable: [RangeEntry]] = [:]
            for entry in ranges {
                result[entry.stableId, default: []].append(entry)
            }
            for (stableId, entries) in result {
                result[stableId] = entries.sorted(by: { $0.container.index < $1.container.index })
            }
            return result
        }
    }

    func removeAll() {
        _ = selectionOrder.modify { order in
            order.positions.removeAll()
            return order
        }
        _ = ranges.modify { ranges in
            for entry in ranges {
                entry.clearHighlight()
            }
            return []
        }
        NotificationCenter.default.post(name: SelectManager.didChangeNotification, object: self)
    }

    public var isEmpty:Bool {
        return ranges.with { $0.isEmpty }
    }
    
    
    public var selectedText: String {
        renderSelectedText()?.text ?? ""
    }

    func renderSelectedText(copying: Bool = false) -> (text: String, copy: ChatTextCopy?)? {
        let ranges = ranges.with { $0.map { ($0.stableId, $0.container) } }
        guard !ranges.isEmpty else { return ("", nil) }

        let positions = selectionOrder.with { $0.positions }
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
            copies.append(copying && valid ? container.value.copy(range, trims: true, linkURL: LinkHooks.shared.copiedLinkURL) : nil)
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
        var result = ""
        var copied = ""
        var copiedAttributes: [ChatTextInputAttribute] = []
        for step in plan {
            guard case let .record(item) = step, let index = item["input"]?.asInt, fragments.indices.contains(index) else { return nil }
            let before = item["before"]?.asString ?? ""
            let after = (item["after"]?.asString ?? "") + (item["newline"]?.isTruthy == true ? "\n" : "")
            result += before + (fragments[index] ?? "") + after
            guard copying else { continue }
            copied += before
            if fragments[index] != nil, let copy = copies[index] {
                let offset = copied.utf16.count
                copiedAttributes += copy.attributes.map { $0.updateRange($0.range.lowerBound + offset ..< $0.range.upperBound + offset) }
                copied += copy.text
            }
            copied += after
        }
        return (result, copying ? ChatTextCopy(text: copied, attributes: copiedAttributes) : nil)
    }

    @objc public func copy(_ _:Any) {
        
        if let window = self.chatInteraction?.interactionContext.window, let peer = self.chatInteraction?.peer, peer.isCopyProtected(cachedData: self.chatInteraction?.presentation.cachedData) {
            showProtectedCopyAlert(peer, for: window)
            return
        }
        
        guard let (selectedText, copy) = renderSelectedText(copying: true) else { return }
        if !selectedText.isEmpty {
            if copy?.write() != true {
                Platform.current.pasteboard.declareTypes([.string])
                Platform.current.pasteboard.setString(selectedText, forType: .string)
            }
        } else if let chatInteraction = self.chatInteraction {
            if let selectionState = chatInteraction.presentation.selectionState {
                let timeDifference = chatInteraction.interactionContext.timeDifference
                let threadId = chatInteraction.chatLocation.threadId
                let cachedData = chatInteraction.presentation.cachedData
                let window = chatInteraction.interactionContext.window
                let ids = selectionState.selectedIds.sorted(by: <)
                let requests = ids.map(TelegramEngine.EngineData.Item.Messages.Message.init(id:))
                _ = (chatInteraction.interactionContext.engine.data.get(EngineDataList(requests)) |> deliverOnMainQueue).start(next: { found in
                    let messages = found.compactMap { $0?._asMessage() }
                    let allowed = Self.messagesAllowedForCopy(messages, cachedData: cachedData) { blocked in
                        showProtectedCopyAlert(blocked, for: window)
                    }
                    if let text = ChatSelectionCopyLoom.transcript(allowed, timeDifference: timeDifference, threadId: threadId) {
                        Platform.current.pasteboard.copy(text)
                    }
                })
            }
        }
        
    }
    
    static func messagesAllowedForCopy(_ messages: [Message], cachedData: CachedPeerData?, onBlocked: (Message) -> Void) -> [Message] {
        if let blocked = messages.first(where: { $0.isCopyProtected(cachedData: cachedData) }) {
            onBlocked(blocked)
        }
        return messages.filter { !$0.isCopyProtected(cachedData: cachedData) }
    }

    func extendCharacterSelection(forward: Bool) -> Bool {
        var moved = false
        _ = ranges.modify { ranges in
            guard let entry = forward ? ranges.last : ranges.first else { return ranges }
            let container = entry.container
            guard let selection = entry.selection else { return ranges }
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
        ranges.with { entries in
            for entry in entries where entry.stableId == stableId && entry.container.index == index
                && (entry.container.value.string as NSString).isEqual(to: layout.value.string) {
                layout.selectedRange.range = entry.container.range
                entry.follow(layout.selectionHolder)
            }
        }
    }

    func restoreSelection(for stableId: AnyHashable, in layouts: [ChatDrawnSelectableText]) {
        ranges.with { entries in
            for entry in entries where entry.stableId == stableId {
                let selection = entry.container
                guard layouts.indices.contains(selection.index) else { continue }
                let layout = layouts[selection.index]
                if (layout.value.string as NSString).isEqual(to: selection.value.string) {
                    entry.follow(layout.selectionHolder)
                    layout.selectedRange.range = selection.range
                }
            }
        }
    }

    func findAll(_ stableId:AnyHashable) -> [(NSRange, Int)] {
        return ranges.with { ranges -> [(NSRange, Int)] in
            var list: [(NSRange, Int)] = []
            for range in ranges {
                if range.stableId == stableId {
                    list.append((range.container.range, range.container.index))
                }
            }
            return list
        }
    }
    
    override func becomeFirstResponder() -> Bool {
        return true
    }
    
    override func resignFirstResponder() -> Bool {
        removeAll()
        return true
    }
}

let selectManager:SelectManager = SelectManager()

public func initializeSelectManager() {
    _ = selectManager.isEmpty
}

func chatTextSelectionDidDrag(from start: NSPoint, to location: NSPoint) -> Bool {
    let dx = location.x - start.x
    let dy = location.y - start.y
    return dx * dx + dy * dy > 4 * 4
}

public typealias ChatSelectionCoordinates = ChatHistoryDocumentCoordinates

public protocol ChatSelectTextSource: AnyObject {
    var selectionCoordinates: ChatSelectionCoordinates? { get }
    var selectionRowCount: Int { get }
    func selectionRow(at documentPoint: NSPoint) -> Int
    func selectionStableId(at row: Int) -> AnyHashable
    func selectionRowView(at row: Int) -> HostedRowView?
    func selectionCanMultiselect(at row: Int, location: NSPoint) -> Bool
    func selectionContains(windowPoint: NSPoint) -> Bool
    func selectionOwns(_ hitView: PlatformHost?) -> Bool
    func selectionMouseInside() -> Bool
    func selectionAutoscroll(with event: PlatformInputEvent)
    func selectionAddScrollListener(_ listener: @escaping () -> Void) -> AnyObject
    func selectionRemoveScrollListener(_ token: AnyObject)
    func selectionPrepare(for event: PlatformInputEvent)
    func selectionPrepareRows(_ rows: ClosedRange<Int>)
}

public extension ChatSelectTextSource {
    func selectionPrepare(for event: PlatformInputEvent) {}
    func selectionPrepareRows(_ rows: ClosedRange<Int>) {}
}

protocol ChatSelectTextRow: AnyObject {
    var selectTextMessageId: MessageId? { get }
    func selectTextBubbleContains(windowPoint: NSPoint) -> Bool?
    func isSelectInGroup(_ location: NSPoint) -> Bool
    func toggleSelected(_ select: Bool, in point: NSPoint)
    func canStartTextSelecting() -> Bool
    func selectTextAllowsDoubleAction(windowPoint: NSPoint) -> Bool
    func selectTextRestoreFocus(in window: Window)
    func canDropSelection() -> Bool
}

protocol ChatSelectTextDrawnSource: AnyObject {
    func selectionChatRow(at row: Int) -> ChatSelectTextRow?
    func selectionMessageIds(at row: Int) -> [MessageId]
    func selectionDrawnText(at row: Int) -> (sources: ChatTextSelectionSources, header: ChatSelectionCopyHeader?)?
    func selectionHandle(_ event: PlatformInputEvent) -> Bool
}

struct ChatMessageDragSelection {
    let selecting: Bool
    private(set) var changedIds: Set<MessageId> = []

    init(selecting: Bool) {
        self.selecting = selecting
    }

    mutating func record(from before: Set<MessageId>, to after: Set<MessageId>) {
        if let changed = ChatHistoryTextSelectionLoom.changedMessages(changedIds, before: before, after: after, selecting: selecting) {
            changedIds = changed
        }
    }

    mutating func restoreOutside(_ range: Set<MessageId>, selected: Set<MessageId>) -> Set<MessageId> {
        ChatHistoryTextSelectionLoom.restoreMessages(&changedIds, inRange: range, selected: selected, selecting: selecting)
    }
}

public class ChatSelectText : NSObject {

    private var beginInnerLocation:NSPoint = NSMakePoint(-1, -1)
    private var endInnerLocation:NSPoint = NSMakePoint(-1, -1)
    private let table: ChatSelectTextSource
    private let historyScrollerGesture = ChatHistoryScrollerGesture()
    private var scrollListeners: [AnyObject] = []
    private var messageDragSelection: ChatMessageDragSelection?
    private var started:Bool = false
    private var lastPressureEventStage = 0
    private var inPressedState = false
    private var locationInWindow: NSPoint? = nil
    private var reversible: Bool = false
    private var isDragConfirmed: Bool = false
    private var granularity: ChatTextSelectionGranularity = .character

    public init(source: ChatSelectTextSource) {
        self.table = source
    }

    private func chatRow(at row: Int) -> ChatSelectTextRow? {
        if let drawn = table as? ChatSelectTextDrawnSource {
            return drawn.selectionChatRow(at: row)
        }
        return nil
    }
    
    public func initializeHandlers(for window:Window, chatInteraction:ChatInteraction) {
        
        self.reversible = chatInteraction.mode.isSavedMode
        
        selectManager.chatInteraction = chatInteraction
        
        removeScrollListeners()
        
        let selectionListener = table.selectionAddScrollListener({ [weak self, weak chatInteraction, weak window] in
            guard let self, let chatInteraction, let window, self.started, self.isDragConfirmed, !self.inPressedState else {
                return
            }
            guard window.firstResponder == selectManager else {
                return
            }
            guard self.beginInnerLocation != NSZeroPoint, Platform.current.input.pressedMouseButtons & 1 != 0 else {
                return
            }
            guard !chatInteraction.presentation.isSelecting, !LoomPopovers.has(in: window), !LoomModals.has(in: window) else {
                return
            }
            guard let coordinates = self.table.selectionCoordinates else {
                return
            }
            self.endInnerLocation = coordinates.point(fromWindow: window.pointerLocation)
            self.runSelector(window: window, chatInteraction: chatInteraction)
        })
        
        scrollListeners = [selectionListener]

        for kind in [PlatformEventKind.mouseDown, .rightMouseDown, .mouseMoved, .mouseDragged, .mouseUp, .pressure] {
            window.set(kind, with: self, priority: .supreme) { [weak self, weak window] event -> KeyHandlerResult in
                guard let self, let window else { return .rejected }
                let canSelect = !LoomModals.has(in: window)
                if self.historyScrollerGesture.handle(event, scroller: canSelect ? (self.table as? ChatLoomHistoryListHost)?.selectionScroller(for: event) : nil, willBegin: {
                    self.started = false
                    self.beginInnerLocation = .zero
                    self.locationInWindow = nil
                    self.messageDragSelection = nil
                    self.isDragConfirmed = false
                    self.inPressedState = false
                }) {
                    return .invoked
                }
                guard canSelect else { return .rejected }
                if let drawn = self.table as? ChatSelectTextDrawnSource, drawn.selectionHandle(event) {
                    return .invoked
                }
                self.table.selectionPrepare(for: event)
                return .rejected
            }
        }

        window.set(mouseHandler: { [weak self, weak chatInteraction] event -> KeyHandlerResult in

            guard let chatInteraction = chatInteraction else { return .rejected }

            self?.started = false
            self?.inPressedState = false
            self?.isDragConfirmed = false
            self?.locationInWindow = event.locationInWindow
            self?.granularity = ChatTextSelectionGranularity(clickCount: event.clickCount)
            self?.messageDragSelection = nil

            if let table = self?.table, let coordinates = table.selectionCoordinates {
                let documentPoint = coordinates.point(fromWindow: event.locationInWindow)
                let row = table.selectionRow(at: documentPoint)
                
                if row < 0 || (!table.selectionContains(windowPoint: event.locationInWindow) || LoomModals.has(in: window) || (!table.selectionCanMultiselect(at: row, location: event.locationInWindow) && !chatInteraction.presentation.isSelecting)) || !table.selectionOwns(window.contentView?.hitTest(event.locationInWindow)) {
                    self?.beginInnerLocation = NSZeroPoint
                } else {
                    self?.beginInnerLocation = documentPoint
                }
                
                
                if row != -1, let view = self?.chatRow(at: row), let inBubble = view.selectTextBubbleContains(windowPoint: event.locationInWindow) {
                    if ChatHistoryTextSelectionLoom.beginsMessageSelection(inBubble: inBubble, selecting: chatInteraction.presentation.isSelecting, bubbled: theme.bubbled) {
                        let selecting = !view.isSelectInGroup(event.locationInWindow)
                        self?.messageDragSelection = ChatMessageDragSelection(selecting: selecting)
                    }
                }
                
                self?.started = self?.beginInnerLocation != NSZeroPoint
                if self?.started == true, row != -1 {
                    if chatInteraction.presentation.isSelecting, let selecting = self?.messageDragSelection?.selecting {
                        if let view = self?.chatRow(at: row) {
                            let before = chatInteraction.presentation.selectionState?.selectedIds ?? []
                            view.toggleSelected(selecting, in: window.pointerLocation)
                            let after = chatInteraction.presentation.selectionState?.selectedIds ?? []
                            self?.messageDragSelection?.record(from: before, to: after)
                        }
                    }
                }
            }
            
            return .invokeNext
        }, with: self, for: .mouseDown, priority:.medium)
        
        window.set(mouseHandler: { [weak self, weak chatInteraction] event -> KeyHandlerResult in

            self?.beginInnerLocation = NSZeroPoint
            self?.locationInWindow = nil
            self?.isDragConfirmed = false
            self?.messageDragSelection = nil

            Queue.mainQueue().justDispatch { [weak chatInteraction] in
                guard let table = self?.table else {return}
                guard let coordinates = table.selectionCoordinates else {return}
                guard let chatInteraction = chatInteraction else { return }
                
                let documentPoint = coordinates.point(fromWindow: event.locationInWindow)
                let row = table.selectionRow(at: documentPoint)
                if !chatInteraction.presentation.isSelecting, let view = self?.chatRow(at: row), !view.canStartTextSelecting() {
                    self?.beginInnerLocation = .zero
                }

                if row > 0, let view = self?.chatRow(at: row) {
                    
                    if event.clickCount > 1, selectManager.isEmpty {
                        if !view.selectTextAllowsDoubleAction(windowPoint: event.locationInWindow),
                           !HTMLInteractiveBubble.hasSelection(in: window.firstResponder) {
                            view.selectTextRestoreFocus(in: window)
                        }
                    }

                    if chatInteraction.presentation.reportMode == nil {
                        if view.canDropSelection() {
                            if let result = chatInteraction.presentation.selectionState?.selectedIds.isEmpty, result {
                                chatInteraction.update({$0.withoutSelectionState()})
                            }
                        }
                    }
                } else {
                    if chatInteraction.presentation.reportMode == nil {
                        if let result = chatInteraction.presentation.selectionState?.selectedIds.isEmpty, result {
                            chatInteraction.update({$0.withoutSelectionState()})
                        }
                    }
                }
            }
            return .invokeNext
        }, with: self, for: .mouseUp, priority:.medium)
        
        window.set(mouseHandler: { [weak self, weak chatInteraction] event -> KeyHandlerResult in

            guard let `self` = self else {return .rejected}
            guard let chatInteraction = chatInteraction else { return .rejected }

            self.endInnerLocation = self.table.selectionCoordinates?.point(fromWindow: window.pointerLocation) ?? NSZeroPoint

            let selecting = chatInteraction.presentation.isSelecting
            let pressure = self.inPressedState
            let crossedThreshold = !self.isDragConfirmed && (self.locationInWindow.map { chatTextSelectionDidDrag(from: $0, to: event.locationInWindow) } ?? false)
            guard let step = ChatHistoryTextSelectionLoom.drag(started: self.started, anchor: self.beginInnerLocation != .zero,
                                                               popover: self.started && LoomPopovers.has(in: window), selecting: selecting, clickCount: event.clickCount,
                                                               confirmed: self.isDragConfirmed, crossedThreshold: crossedThreshold, pressure: pressure) else {
                return .invokeNext
            }
            self.started = step.running
            self.isDragConfirmed = step.confirmed
            var action = step.action
            var consume = step.consume
            if step.scroll {
                self.table.selectionAutoscroll(with: event)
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
                if window.firstResponder != selectManager {
                    _ = window.makeFirstResponder(selectManager)
                }
            case .messages:
                self.runSelector(false, window: window, chatInteraction: chatInteraction)
            case .idle:
                break
            }
            return consume ? .invoked : .invokeNext
        }, with: self, for: .mouseDragged, priority:.medium)
        
        window.set(mouseHandler: { [weak self] (event) -> KeyHandlerResult in
            guard let `self` = self else { return .rejected }
            if event.stage == 2 && self.lastPressureEventStage < 2 {
                self.inPressedState = true
            }
            self.lastPressureEventStage = event.stage
            return .rejected
        }, with: self, for: .pressure, priority: .medium)
        
        window.set(handler: { _ -> KeyHandlerResult in
            
            return .rejected
        }, with: self, for: .A, priority: .medium, modifierFlags: [.command])
    }
    
    private func runSelector(_ selectingText: Bool = true, window: Window, chatInteraction: ChatInteraction) {
        let anchor = table.selectionRow(at: beginInnerLocation)
        let target = table.selectionRow(at: endInnerLocation)
        guard let coordinates = table.selectionCoordinates else { return }
        let inBubble = selectingText && anchor >= 0 && target >= 0
            ? chatRow(at: anchor)?.selectTextBubbleContains(windowPoint: coordinates.point(inWindow: beginInnerLocation)) : nil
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

        table.selectionPrepareRows(span.rows)

        for i in span.rows {
            let drawn = (table as? ChatSelectTextDrawnSource)?.selectionDrawnText(at: i)
            if drawn == nil, table.selectionRowView(at: i) == nil {
                let stableId = table.selectionStableId(at: i)
                for entry in preserved[stableId] ?? [] {
                    entry.selection?.selectedRange.range = entry.container.range
                    selectManager.add(range: entry.container.range, selection: entry.selection, value: entry.container.value, header: entry.container.header, copyHeader: entry.container.copyHeader, stableId: stableId, index: entry.container.index)
                }
                continue
            }
            let header = drawn?.header
            if let views = drawn?.sources {
                let intersections = (0 ..< views.count).map { index in
                    let viewRect = views[index].selectionFrame(in: coordinates)
                    let rect = NSRect(x: viewRect.midX, y: min(beginInnerLocation.y, endInnerLocation.y),
                                      width: abs(endInnerLocation.x - beginInnerLocation.x), height: abs(endInnerLocation.y - beginInnerLocation.y))
                    return rect.intersects(viewRect)
                }
                let endpoints = ChatHistoryTextSelectionLoom.endpoints(row: i, span: span, reversible: reversible,
                                                                        intersections: intersections, direction: Double(beginInnerLocation.y - endInnerLocation.y))
                guard endpoints.count == views.count else { continue }
                for (j, pair) in endpoints.enumerated() {
                    let selectableView = views[j]
                    if let (start, end) = pair, let layout = selectableView.textLayout {
                        let beginViewLocation = selectableView.convert(beginInnerLocation, from: coordinates)
                        let endViewLocation = selectableView.convert(endInnerLocation, from: coordinates)
                        func point(_ endpoint: ChatHistoryTextSelectionLoom.Endpoint) -> NSPoint {
                            switch endpoint {
                            case .begin: return beginViewLocation
                            case .end: return endViewLocation
                            case .top: return .zero
                            case .bottom: return NSPoint(x: layout.layoutSize.width, y: .greatestFiniteMagnitude)
                            }
                        }

                        let anchor = selectableView.selectionFrame(in: coordinates).contains(beginInnerLocation) ? beginViewLocation : nil
                        selectableView.select(layout: layout, start: point(start), end: point(end), granularity: granularity, anchor: anchor, manager: selectManager, header: j == 0 ? header : nil, stableId: table.selectionStableId(at: i), index: j)
                    }
                }
            }
        }
    }

    private func updateMessageDragSelection(in rows: ClosedRange<Int>, windowPoint: NSPoint, chatInteraction: ChatInteraction) {
        guard let selecting = messageDragSelection?.selecting else { return }
        let before = chatInteraction.presentation.selectionState?.selectedIds ?? []
        for row in rows {
            chatRow(at: row)?.toggleSelected(selecting, in: windowPoint)
        }
        guard let selected = chatInteraction.presentation.selectionState?.selectedIds else { return }
        messageDragSelection?.record(from: before, to: selected)
        guard messageDragSelection?.changedIds.isEmpty == false else { return }

        var idsInRange: Set<MessageId> = []
        if let drawn = table as? ChatSelectTextDrawnSource {
            for row in rows {
                idsInRange.formUnion(drawn.selectionMessageIds(at: row))
            }
        } else {
            for row in rows {
                if let id = chatRow(at: row)?.selectTextMessageId {
                    idsInRange.insert(id)
                }
            }
        }
        if let restored = messageDragSelection?.restoreOutside(idsInRange, selected: selected), restored != selected {
            chatInteraction.update { $0.withUpdatedSelectedMessages(restored) }
        }
    }
    
    public func removeHandlers(for window:Window) {
        window.removeAllHandlers(for: self)
        removeScrollListeners()
    }
    
    private func removeScrollListeners() {
        for listener in scrollListeners {
            table.selectionRemoveScrollListener(listener)
        }
        scrollListeners.removeAll()
    }
    
}
