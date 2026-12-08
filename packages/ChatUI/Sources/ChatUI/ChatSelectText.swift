import Cocoa
import HostedRows
import TGUIKit
import TelegramCore

import Postbox
import SwiftSignalKit
import AlertsUI
import InputTextView
import MessageTextUtils
import TelegramTheme
import TelegramUtils
import Localization
import HTMLBubbles
import MessageUtils
func showCopyRestriction(_ message: Message, chatInteraction: ChatInteraction) -> Bool {
    guard message.isCopyProtected(cachedData: chatInteraction.presentation.cachedData) else {
        return false
    }
    showProtectedCopyAlert(message, for: chatInteraction.interactionContext.window)
    return true
}

func restrictCopying(_ interactions: TextViewInteractions, message: Message, layout: TextViewLayout, chatInteraction: ChatInteraction) {
    restrictCopying(interactions, message: message, chatInteraction: chatInteraction, isBlocked: { [weak layout] in
        return layout?.mayItems == false
    })
}

func restrictCopying(_ interactions: TextViewInteractions, message: Message, layout: FoldingTextLayout, chatInteraction: ChatInteraction) {
    restrictCopying(interactions, message: message, chatInteraction: chatInteraction, isBlocked: { [weak layout] in
        return layout?.blocks.contains(where: { !$0.text.mayItems }) == true
    })
}

private func restrictCopying(_ interactions: TextViewInteractions, message: Message, chatInteraction: ChatInteraction, isBlocked: @escaping () -> Bool) {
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

public struct SelectContainer {
    public let text:NSAttributedString
    public let range:NSRange
    public let index: Int
    public let header:String?
}

func copiedMessageHeader(_ message: Message, timeDifference: TimeInterval) -> String {
    var header: String
    if let forwardInfo = message.forwardInfo {
        header = forwardInfo.authorTitle
    } else {
        header = message.effectiveAuthor?.displayTitle ?? ""
    }
    if message.timestamp != scheduleWhenOnlineTimestamp {
        let date = Date(timeIntervalSince1970: TimeInterval(message.timestamp) - timeDifference)
        header += ", [" + DateSelectorUtil.chatFullDateFormatter.string(from: date) + "]"
    }
    return header
}

func copiedMessageReplyLine(_ message: Message, threadId: Int64?) -> String? {
    guard let attribute = message.replyAttribute, let replied = message.associatedMessages[attribute.messageId] else {
        return nil
    }
    if ChatMessageEligibility.hidesReply(to: attribute, in: message, threadId: threadId) {
        return nil
    }
    let quote = attribute.isQuote ? attribute.quote : nil
    var author = replied.effectiveAuthor?.displayTitle ?? ""
    if let forwardInfo = replied.forwardInfo, quote == nil {
        author = forwardInfo.authorTitle
    }
    let title = quote != nil ? L.chat.replyQuotePanelTitle(author) : L.chat.replyMessagePanelTitle(author)
    if replied.isCopyProtected(cachedData: nil) {
        return title
    }
    let source = quote.map { messageReplyQuoteText($0).text } ?? (pullText(from: replied).string as String)
    let firstLine = source.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    let snippet = firstLine.count > 100 ? String(firstLine.prefix(100)) + "…" : firstLine
    return snippet.isEmpty ? title : title + ": " + snippet
}

public class SelectManager : NSResponder {
    public static let didChangeNotification = Notification.Name("SelectManagerDidChange")
    fileprivate weak var chatInteraction: ChatInteraction?
    public override init() {
        super.init()
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    fileprivate final class RangeEntry {
        let stableId: AnyHashable
        weak var textView: TextView?
        weak var layout: ChatDrawnSelectableText?
        var container: SelectContainer
        init(stableId: AnyHashable, textView: TextView?, layout: ChatDrawnSelectableText?, container: SelectContainer) {
            self.stableId = stableId
            self.textView = textView
            self.layout = layout
            self.container = container
        }
        var effectiveLayout: ChatDrawnSelectableText? {
            return self.layout ?? self.textView?.textLayout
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

    public func add(range:NSRange, textView: TextView?, layout: ChatDrawnSelectableText?, text: NSAttributedString, header: String?, stableId: AnyHashable, index: Int) {

        let isNewRow = registerSelection(stableId)
        _ = ranges.modify { ranges in
            var ranges = ranges
            let value = RangeEntry(stableId: stableId, textView: textView, layout: layout, container: SelectContainer(text: text, range: range, index: index, header: header))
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

    public func removeAll() {
        _ = selectionOrder.modify { order in
            order.positions.removeAll()
            return order
        }
        _ = ranges.modify { ranges in
            for selection in ranges {
                let layout = selection.effectiveLayout
                if let value = selection.textView {
                    if layout?.selectedRange.range.location != NSNotFound {
                        value.selectionWasCleared = true
                    }
                    value.canBeResponder = true
                    value.setNeedsDisplay()
                }
                layout?.clearSelect()
            }
            return []
        }
        NotificationCenter.default.post(name: SelectManager.didChangeNotification, object: self)
    }

    public var isEmpty:Bool {
        return ranges.with { $0.isEmpty }
    }
    
    
    public var selectedText: NSAttributedString {
        let string:NSMutableAttributedString = NSMutableAttributedString()

        var combined: [(AnyHashable, SelectContainer)] = []
        ranges.with { for r in $0 { combined.append((r.stableId, r.container)) } }

        let positions = selectionOrder.with { $0.positions }
        combined.sort {
            let lhs = positions[$0.0] ?? Int.max
            let rhs = positions[$1.0] ?? Int.max
            if lhs != rhs { return lhs < rhs }
            return $0.1.index > $1.1.index
        }
        let addHeaders = positions.count > 1

        var stableId: AnyHashable? = combined.last?.0
        for i in stride(from: combined.count - 1, to: -1, by: -1) {
            let container = combined[i].1

            if stableId != combined[i].0 {
                _ = string.append(string: "\n\n", color: nil, font: .normal(.text))
            }

            if let header = container.header, combined.count > 1, addHeaders {
                _ = string.append(string: header + "\n", color: nil, font: .normal(.text))
            }

            if container.range.location >= 0, container.range.location <= container.text.length, container.range.length >= 0, container.range.length <= container.text.length - container.range.location {
                if container.range.location != 0, combined.count > 1, addHeaders {
                    _ = string.append(string: "...", color: nil, font: .normal(.text))
                }
                string.append(container.text.attributedSubstring(from: container.range).trimmed)
                if container.range.location + container.range.length != container.text.length, combined.count > 1, addHeaders {
                    _ = string.append(string: "...", color: nil, font: .normal(.text))
                }
            }
            let endsInNewline = string.length > 0 && string.mutableString.character(at: string.length - 1) == 10 && (string.length == 1 || string.mutableString.character(at: string.length - 2) != 13)
            if i != 0, !endsInNewline {
                string.append(string: "\n")
            }

            stableId = combined[i].0
        }
        return string
    }

    @objc public func copy(_ sender:Any) {
        
        if let window = self.chatInteraction?.interactionContext.window, let peer = self.chatInteraction?.peer, peer.isCopyProtected(cachedData: self.chatInteraction?.presentation.cachedData) {
            showProtectedCopyAlert(peer, for: window)
            return
        }
        
        let selectedText = self.selectedText
        if !selectedText.string.isEmpty {
            if !LinkHooks.shared.globalLinkExecutor().copyAttributedString(selectedText) {
                NSPasteboard.general.declareTypes([.string], owner: self)
                NSPasteboard.general.setString(selectedText.string, forType: .string)
            }
        } else if let chatInteraction = self.chatInteraction {
            if let selectionState = chatInteraction.presentation.selectionState {
                let timeDifference = chatInteraction.interactionContext.timeDifference
                let threadId = chatInteraction.chatLocation.threadId
                let cachedData = chatInteraction.presentation.cachedData
                let window = chatInteraction.interactionContext.window
                _ = (chatInteraction.interactionContext.account.postbox.messagesAtIds(Array(selectionState.selectedIds.sorted(by: <))) |> deliverOnMainQueue).start(next: { messages in
                    if let blocked = messages.first(where: { $0.isCopyProtected(cachedData: cachedData) }) {
                        showProtectedCopyAlert(blocked, for: window)
                    }
                    let messages = messages.filter { !$0.isCopyProtected(cachedData: cachedData) }
                    guard !messages.isEmpty else {
                        return
                    }
                    var text: String = ""
                    for message in messages {
                        if !text.isEmpty {
                            text += "\n\n"
                        }
                        text += "> " + copiedMessageHeader(message, timeDifference: timeDifference) + ":"
                        text += "\n"
                        if let replyLine = copiedMessageReplyLine(message, threadId: threadId) {
                            text += "> " + replyLine + "\n"
                        }
                        text += pullText(from: message).string as String
                    }
                    copyToClipboard(text)
                })
            }
        }
        
    }
    
    public func selectNextChar() -> Bool {
        var result: Bool = false
        _ = ranges.modify { ranges in
            let ranges = ranges
            if let last = ranges.last {
                if last.container.range.max < last.container.text.length, let layout = last.effectiveLayout {

                    var range = last.container.range

                    switch layout.selectedRange.cursorAlignment {
                    case let .min(cursorAlignment), let .max(cursorAlignment):
                        if range.min >= cursorAlignment {
                            range.length += 1
                        } else {
                            range.location += 1
                            if range.length > 1 {
                                range.length -= 1
                            }
                        }
                    }
                    let location = min(max(0, range.location), last.container.text.length)
                    let length = max(min(range.length, last.container.text.length - location), 0)
                    range = NSMakeRange(location, length)

                    layout.selectedRange.range = range
                    last.container = SelectContainer(text: last.container.text, range: range, index: last.container.index, header: last.container.header)
                    last.textView?.needsDisplay = true
                    result = true
                    return ranges
                }
            }
            result = false
            return ranges
        }
        return result
    }
    
    public func selectPrevChar() -> Bool {
        var result: Bool = false
        _ = ranges.modify { ranges in
            let ranges = ranges
            if let first = ranges.first, first.textView == nil || first.textView?.window?.isKeyWindow == true {
                if let layout = first.effectiveLayout {

                    var range = first.container.range

                    switch layout.selectedRange.cursorAlignment {
                    case let .min(cursorAlignment), let .max(cursorAlignment):
                        if range.location >= cursorAlignment {
                            if range.length > 1 {
                                range.length -= 1
                            } else {
                                range.location -= 1
                            }
                        } else {
                            if range.location > 0 {
                                range.location -= 1
                                range.length += 1
                            }
                        }
                    }
                    
                    let location = min(max(0, range.location), first.container.text.length)
                    let length = max(min(range.length, first.container.text.length - location), 0)
                    range = NSMakeRange(location, length)
                    layout.selectedRange.range = range
                    first.container = SelectContainer(text: first.container.text, range: range, index: first.container.index, header: first.container.header)
                    first.textView?.needsDisplay = true
                    result = true
                    return ranges
                }
            }
            result = false
            return ranges
        }
        return result
    }
    
    public func find(_ stableId:AnyHashable) -> NSRange? {
        return ranges.with { ranges -> NSRange? in
            for range in ranges {
                if range.stableId == stableId {
                    return range.container.range
                }
            }
            return nil
        }
    }

    public func findAll(_ stableId:AnyHashable) -> [(NSRange, Int)] {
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
    
    public override func becomeFirstResponder() -> Bool {
        return true
    }
    
    public override func resignFirstResponder() -> Bool {
        removeAll()
        return true
    }
}

public let selectManager:SelectManager = SelectManager()

public func initializeSelectManager() {
    _ = selectManager.isEmpty
}

func chatTextSelectionDidDrag(from start: NSPoint, to location: NSPoint) -> Bool {
    let dx = location.x - start.x
    let dy = location.y - start.y
    return dx * dx + dy * dy > 4 * 4
}

public protocol ChatSelectTextSource: AnyObject {
    var selectionDocumentView: NSView? { get }
    var selectionRowCount: Int { get }
    func selectionRow(at documentPoint: NSPoint) -> Int
    func selectionStableId(at row: Int) -> AnyHashable
    func selectionRowView(at row: Int) -> HostedRowView?
    func selectionCanMultiselect(at row: Int, location: NSPoint) -> Bool
    func selectionContains(windowPoint: NSPoint) -> Bool
    func selectionOwns(_ hitView: NSView?) -> Bool
    func selectionMouseInside() -> Bool
    func selectionEnumerateVisibleViews(_ callback: (HostedRowView) -> Void)
    func selectionAutoscroll(with event: NSEvent)
    func selectionAddScrollListener(_ listener: @escaping () -> Void) -> AnyObject
    func selectionRemoveScrollListener(_ token: AnyObject)
    func selectionPrepare(for event: NSEvent)
    func selectionPrepareRows(_ rows: ClosedRange<Int>)
}

public extension ChatSelectTextSource {
    func selectionPrepare(for event: NSEvent) {}
    func selectionPrepareRows(_ rows: ClosedRange<Int>) {}
}

protocol ChatSelectTextRow: AnyObject {
    var selectTextMessageId: MessageId? { get }
    func selectTextBubbleContains(windowPoint: NSPoint) -> Bool?
    func isSelectInGroup(_ location: NSPoint) -> Bool
    func toggleSelected(_ select: Bool, in point: NSPoint)
    func canStartTextSelecting(_ event: NSEvent) -> Bool
    func selectTextAllowsDoubleAction(windowPoint: NSPoint) -> Bool
    func selectTextRestoreFocus(in window: Window)
    func canDropSelection(in location: NSPoint) -> Bool
}

protocol ChatSelectTextDrawnSource: AnyObject {
    func selectionChatRow(at row: Int) -> ChatSelectTextRow?
    func selectionDrawnText(at row: Int) -> (sources: ChatTextSelectionSources, header: String?)?
    func selectionHandle(_ event: NSEvent) -> Bool
    func selectionItem(at row: Int) -> HostedRowItem?
}

public func hostedRowCanMultiselectText(_ view: HostedRowView, location: NSPoint) -> Bool {
    return view.canMultiselectTextIn(location)
}

func chatDragSelectionRestoringOutsideRange(_ selectedIds: Set<MessageId>, beforeDrag: Set<MessageId>, inDragRange: Set<MessageId>) -> Set<MessageId> {
    return selectedIds.intersection(inDragRange).union(beforeDrag.subtracting(inDragRange))
}

public class ChatSelectText : NSObject {

    private var beginInnerLocation:NSPoint = NSMakePoint(-1, -1)
    private var endInnerLocation:NSPoint = NSMakePoint(-1, -1)
    private let table: ChatSelectTextSource
    private let historyScrollerGesture = ChatHistoryScrollerGesture()
    private var scrollListeners: [AnyObject] = []
    private var deselect:Bool = false
    private var started:Bool = false
    private var startMessageId:MessageId? = nil
    private var selectionBeforeDrag: Set<MessageId> = []
    private var lastPressureEventStage = 0
    private var inPressedState = false
    private var locationInWindow: NSPoint? = nil
    private var reversible: Bool = false
    private var isDragConfirmed: Bool = false

    private func confirmDragIfNeeded(_ location: NSPoint) -> Bool {
        if isDragConfirmed {
            return true
        }
        guard let start = locationInWindow else {
            return false
        }
        if chatTextSelectionDidDrag(from: start, to: location) {
            isDragConfirmed = true
        }
        return isDragConfirmed
    }
    
    public init(source: ChatSelectTextSource) {
        self.table = source
    }

    private func chatRow(at row: Int) -> ChatSelectTextRow? {
        if let drawn = table as? ChatSelectTextDrawnSource {
            return drawn.selectionChatRow(at: row)
        }
        return table.selectionRowView(at: row) as? ChatSelectTextRow
    }
    
    deinit {
        var bp:Int = 0
        bp += 1
    }
    
    public func initializeHandlers(for window:Window, chatInteraction:ChatInteraction) {
        
        self.reversible = chatInteraction.mode.isSavedMode
        
        selectManager.chatInteraction = chatInteraction
        
        removeScrollListeners()
        
        let mouseListener = table.selectionAddScrollListener({ [weak table] in
            table?.selectionEnumerateVisibleViews({ view in
                view.updateMouse(animated: true)
            })
        })

        let selectionListener = table.selectionAddScrollListener({ [weak self, weak chatInteraction, weak window] in
            guard let self, let chatInteraction, let window, self.started, self.isDragConfirmed, !self.inPressedState else {
                return
            }
            guard window.firstResponder == selectManager else {
                return
            }
            guard self.beginInnerLocation != NSZeroPoint, NSEvent.pressedMouseButtons & 1 != 0 else {
                return
            }
            guard !chatInteraction.presentation.isSelecting, !hasPopover(window), !hasModals(window) else {
                return
            }
            guard let documentView = self.table.selectionDocumentView else {
                return
            }
            self.endInnerLocation = documentView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            self.runSelector(window: window, chatInteraction: chatInteraction)
        })
        
        scrollListeners = [mouseListener, selectionListener]

        for type in [NSEvent.EventType.leftMouseDown, .rightMouseDown, .mouseMoved, .leftMouseDragged, .leftMouseUp, .pressure] {
            window.set(mouseHandler: { [weak self, weak window] event -> KeyHandlerResult in
                guard let self, let window else { return .rejected }
                let canSelect = !hasModals(window)
                if self.historyScrollerGesture.handle(event, scroller: canSelect ? (self.table as? ChatLoomHistoryListHost)?.selectionScroller(for: event) : nil, willBegin: {
                    self.started = false
                    self.beginInnerLocation = .zero
                    self.locationInWindow = nil
                    self.startMessageId = nil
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
            }, with: self, for: type, priority: .supreme)
        }

        window.set(mouseHandler: { [weak table] event -> KeyHandlerResult in
            
            table?.selectionEnumerateVisibleViews({ view in
                view.updateMouse(animated: true)
            })
            
            return .rejected
        }, with: self, for: .mouseMoved, priority:.medium)
        
        window.set(mouseHandler: { [weak self, weak chatInteraction] event -> KeyHandlerResult in

            guard let chatInteraction = chatInteraction else { return .rejected }

            self?.started = false
            self?.inPressedState = false
            self?.isDragConfirmed = false
            self?.locationInWindow = event.locationInWindow
            self?.selectionBeforeDrag = chatInteraction.presentation.selectionState?.selectedIds ?? []

            if let table = self?.table, let documentView = table.selectionDocumentView {
                let documentPoint = documentView.convert(event.locationInWindow, from: nil)
                let row = table.selectionRow(at: documentPoint)
                
                if row < 0 || (!table.selectionContains(windowPoint: event.locationInWindow) || hasModals(window) || (!table.selectionCanMultiselect(at: row, location: event.locationInWindow) && !chatInteraction.presentation.isSelecting)) || !table.selectionOwns(window.contentView?.hitTest(event.locationInWindow)) {
                    self?.beginInnerLocation = NSZeroPoint
                } else {
                    self?.beginInnerLocation = documentPoint
                }
                
                
                if row != -1, let view = self?.chatRow(at: row), let inBubble = view.selectTextBubbleContains(windowPoint: event.locationInWindow) {
                    if chatInteraction.presentation.isSelecting || (theme.bubbled && !inBubble) {
                        if self?.startMessageId == nil {
                            self?.startMessageId = view.selectTextMessageId
                        }
                        self?.deselect = !view.isSelectInGroup(event.locationInWindow)
                    }
                }
                
                self?.started = self?.beginInnerLocation != NSZeroPoint
                if self?.started == true, row != -1 {
                    if chatInteraction.presentation.isSelecting, let deselect = self?.deselect {
                        if let view = self?.chatRow(at: row) {
                            view.toggleSelected(deselect, in: window.mouseLocationOutsideOfEventStream)
                        }
                    }
                }
            }
            
            return .invokeNext
        }, with: self, for: .leftMouseDown, priority:.medium)
        
        window.set(mouseHandler: { [weak self, weak chatInteraction] event -> KeyHandlerResult in

            self?.beginInnerLocation = NSZeroPoint
            self?.locationInWindow = nil
            self?.isDragConfirmed = false

            Queue.mainQueue().justDispatch { [weak chatInteraction] in
                guard let table = self?.table else {return}
                guard let documentView = table.selectionDocumentView else {return}
                guard let chatInteraction = chatInteraction else { return }
                
                var cleanStartId: Bool = false
                let documentPoint = documentView.convert(event.locationInWindow, from: nil)
                let row = table.selectionRow(at: documentPoint)
                 if !chatInteraction.presentation.isSelecting {
                    if let view = self?.chatRow(at: row), !view.canStartTextSelecting(event) {
                        self?.beginInnerLocation = NSZeroPoint
                    }
                    cleanStartId = true
                }
               
                
                let point = table.selectionDocumentView?.convert(event.locationInWindow, from: nil) ?? NSZeroPoint
                let index = table.selectionRow(at: point)
                if index > 0, let view = self?.chatRow(at: index) {
                    
                    if event.clickCount > 1, selectManager.isEmpty {
                        if !view.selectTextAllowsDoubleAction(windowPoint: event.locationInWindow),
                           (window.firstResponder as? HTMLBubbleView)?.selectedText == nil {
                            view.selectTextRestoreFocus(in: window)
                        }
                    }

                    if chatInteraction.presentation.reportMode == nil {
                        if view.canDropSelection(in: event.locationInWindow) {
                            if let result = chatInteraction.presentation.selectionState?.selectedIds.isEmpty, result {
                                self?.startMessageId = nil
                                chatInteraction.update({$0.withoutSelectionState()})
                            }
                        }
                    }
                } else {
                    if chatInteraction.presentation.reportMode == nil {
                        if let result = chatInteraction.presentation.selectionState?.selectedIds.isEmpty, result {
                            self?.startMessageId = nil
                            chatInteraction.update({$0.withoutSelectionState()})
                        }
                    }
                }
                if cleanStartId {
                    self?.startMessageId = nil
                }
            }
            return .invokeNext
        }, with: self, for: .leftMouseUp, priority:.medium)
        
        window.set(mouseHandler: { [weak self, weak chatInteraction] event -> KeyHandlerResult in

            guard let `self` = self else {return .rejected}
            guard let chatInteraction = chatInteraction else { return .rejected }

            self.endInnerLocation = self.table.selectionDocumentView?.convert(window.mouseLocationOutsideOfEventStream, from: nil) ?? NSZeroPoint

            if self.started {
                self.started = !hasPopover(window) && self.beginInnerLocation != NSZeroPoint
            }
            if event.clickCount > 1 {
                self.started = false
            }

            if self.started, !self.confirmDragIfNeeded(event.locationInWindow) {
                return !chatInteraction.presentation.isSelecting ? .invoked : .invokeNext
            }

            if self.started {
                self.table.selectionAutoscroll(with: event)
                if !chatInteraction.presentation.isSelecting {
                    if !self.inPressedState {
                        self.runSelector(window: window, chatInteraction: chatInteraction)
                        if window.firstResponder != selectManager {
                            _ = window.makeFirstResponder(selectManager)
                        }
                    }
                    return .invoked
                    
                } else if chatInteraction.presentation.isSelecting {
                    self.runSelector(false, window: window, chatInteraction: chatInteraction)
                    return .invokeNext
                }
            }
            return .invokeNext
        }, with: self, for: .leftMouseDragged, priority:.medium)
        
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
    
    private func runSelector(_ selectingText:Bool = true, window: Window, chatInteraction:ChatInteraction) {
        
        
        var startIndex = table.selectionRow(at: beginInnerLocation)
        var endIndex = table.selectionRow(at: endInnerLocation)
        
                
        let reversed = endIndex < startIndex;
        
        if(endIndex < startIndex) {
            startIndex = startIndex + endIndex;
            endIndex = startIndex - endIndex;
            startIndex = startIndex - endIndex;
        }
        
        if startIndex < 0 || endIndex < 0 {
            return
        }
        
        let beginRow = table.selectionRow(at: beginInnerLocation)
        if let view = chatRow(at: beginRow), let document = table.selectionDocumentView, let inBubble = view.selectTextBubbleContains(windowPoint: document.convert(beginInnerLocation, to: nil)), selectingText, table.selectionMouseInside() {
            if (!inBubble && theme.bubbled) {
                if startIndex != endIndex || abs(beginInnerLocation.y - endInnerLocation.y) > 10 {
                    for i in max(0,startIndex) ... min(endIndex,table.selectionRowCount - 1)  {
                        if let view = chatRow(at: i) {
                            view.toggleSelected(deselect, in: window.mouseLocationOutsideOfEventStream)
                        }
                    }
                    restoreSelectionOutsideDrag(startIndex: startIndex, endIndex: endIndex, chatInteraction: chatInteraction)
                }
                return
            }
        }

        if selectingText {

            let preserved = selectManager.currentRanges()

            selectManager.removeAll()

            table.selectionPrepareRows(startIndex ... endIndex)

            let isMultiple = abs(endIndex - startIndex) > 0;

            for i in startIndex ... endIndex  {
                let drawn = (table as? ChatSelectTextDrawnSource)?.selectionDrawnText(at: i)
                if drawn == nil, table.selectionRowView(at: i) == nil {
                    let stableId = table.selectionStableId(at: i)
                    for entry in preserved[stableId] ?? [] {
                        entry.layout?.selectedRange.range = entry.container.range
                        selectManager.add(range: entry.container.range, textView: nil, layout: entry.layout, text: entry.container.text, header: entry.container.header, stableId: stableId, index: entry.container.index)
                    }
                    continue
                }
                let header = drawn?.header
                if let views = drawn?.sources {

                    var start_j:Int? = nil
                    var end_j:Int? = nil
                    
                    inner: for j in 0 ..< views.count {
                        let selectableView = views[j]
                        let viewRect = selectableView.selectionFrame(in: table.selectionDocumentView)
                        let rect = NSRect(x: viewRect.midX, y: min(beginInnerLocation.y, endInnerLocation.y), width: abs(endInnerLocation.x - beginInnerLocation.x), height: abs(endInnerLocation.y - beginInnerLocation.y))
                        
                        if rect.intersects(viewRect) {
                            if start_j == nil {
                                start_j = j
                            } else {
                                start_j = min(start_j!, j)
                            }
                            if end_j == nil {
                                end_j = j
                            } else {
                                end_j = max(end_j!, j)
                            }
                        }
                    }
                    
                    for j in 0 ..< views.count {
                        let selectableView = views[j]
                        
                        if let layout = selectableView.textLayout {
                            let beginViewLocation = selectableView.convert(beginInnerLocation, from: table.selectionDocumentView)
                            let endViewLocation = selectableView.convert(endInnerLocation, from: table.selectionDocumentView)
                            
                            var startPoint:NSPoint = NSZeroPoint
                            var endPoint:NSPoint = NSZeroPoint
                            
                            if i == startIndex && i == endIndex {
                                
                            }
                            
                           
                            let fillEnd = NSMakePoint(layout.layoutSize.width, .greatestFiniteMagnitude)
                            
                            if (i > startIndex && i < endIndex) {
                                startPoint = NSMakePoint(0, 0);
                                endPoint = fillEnd;
                            } else if(i == startIndex) {
                                if(!isMultiple) {
                                    startPoint = beginViewLocation;
                                    endPoint = endViewLocation;
                                } else {
                                    if(!reversed) {
                                        if reversible {
                                            startPoint = beginViewLocation
                                            endPoint = fillEnd;
                                        } else {
                                            startPoint = beginViewLocation
                                            endPoint = NSMakePoint(0, 0);
                                        }
                                    } else {
                                        if reversible {
                                            startPoint = fillEnd;
                                            endPoint = endViewLocation;
                                        } else {
                                            startPoint = NSMakePoint(0, 0);
                                            endPoint = endViewLocation;
                                        }
                                    }
                                }
                                
                            } else if(i == endIndex) {
                                if(!reversed) {
                                    if reversible {
                                        startPoint = .zero;
                                        endPoint = endViewLocation;
                                    } else {
                                        startPoint = fillEnd;
                                        endPoint = endViewLocation;
                                    }
                                } else {
                                    startPoint = beginViewLocation;
                                    if reversible {
                                        endPoint = .zero
                                    } else {
                                        endPoint = fillEnd;
                                    }
                                }
                            }
                            
                            
                            if let start_j, let end_j, i == endIndex || i == startIndex {

                                if j < start_j || j > end_j {
                                    continue
                                } else {
                                    if end_j - start_j > 0 {
                                        if beginInnerLocation.y > endInnerLocation.y {
                                            if j <= start_j {
                                                endPoint = NSMakePoint(layout.layoutSize.width, .greatestFiniteMagnitude);
                                            } else {
                                                startPoint = .zero
                                                if j < end_j {
                                                    endPoint = NSMakePoint(layout.layoutSize.width, .greatestFiniteMagnitude);
                                                }
                                            }
                                        } else if beginInnerLocation.y < endInnerLocation.y {
                                            if j > start_j {
                                                endPoint = .zero
                                                if j < end_j {
                                                    startPoint = NSMakePoint(layout.layoutSize.width, .greatestFiniteMagnitude);
                                                }
                                            } else {
                                                startPoint = NSMakePoint(layout.layoutSize.width, .greatestFiniteMagnitude);
                                            }
                                        }
                                    }
                                    
                                }
                            }
                            
                            
                            selectableView.select(layout: layout, start: startPoint, end: endPoint, manager: selectManager, header: j == 0 ? header : nil, stableId: table.selectionStableId(at: i), index: j)

                        }
                    }
                }

            }
        } else {
            if chatInteraction.presentation.isSelecting {
                for i in max(0,startIndex) ... min(endIndex,table.selectionRowCount - 1)  {
                    if let view = chatRow(at: i) {
                        view.toggleSelected(deselect, in: window.mouseLocationOutsideOfEventStream)
                    }
                }
                restoreSelectionOutsideDrag(startIndex: startIndex, endIndex: endIndex, chatInteraction: chatInteraction)
            }
            
        }
        
    }

    private func messageIds(at row: Int) -> [MessageId] {
        if let item = (table as? ChatSelectTextDrawnSource)?.selectionItem(at: row) {
            return (item as? ChatHistoryMessageRow)?.messages.map(\.id) ?? []
        }
        return chatRow(at: row)?.selectTextMessageId.map { [$0] } ?? []
    }

    private func restoreSelectionOutsideDrag(startIndex: Int, endIndex: Int, chatInteraction: ChatInteraction) {
        let lastRow = min(endIndex, table.selectionRowCount - 1)
        let firstRow = max(0, startIndex)
        guard firstRow <= lastRow else { return }
        var idsInDragRange = Set<MessageId>()
        for row in firstRow ... lastRow {
            idsInDragRange.formUnion(messageIds(at: row))
        }
        let selectionBeforeDrag = self.selectionBeforeDrag
        chatInteraction.update({ current in
            guard let selectedIds = current.selectionState?.selectedIds else { return current }
            let restored = chatDragSelectionRestoringOutsideRange(selectedIds, beforeDrag: selectionBeforeDrag, inDragRange: idsInDragRange)
            return restored == selectedIds ? current : current.withUpdatedSelectedMessages(restored)
        })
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
