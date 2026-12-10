import Cocoa
import HostedRows
import TGUIKit
import SwiftSignalKit
import TelegramMediaUtils

protocol ChatHistoryViewport: AnyObject {
    var view: NSView { get }
    var scrollerInsets: NSEdgeInsets { get set }
    var frame: NSRect { get }
    var contentInsets: NSEdgeInsets { get set }
    var documentOffset: NSPoint { get }
    var documentSize: NSSize { get }
    var clipBounds: NSRect { get }
    var scrollDestination: NSPoint? { get }
    var isAnimateScrolling: Bool { get }
    var isAtBottom: Bool { get }
    var liveScrolling: Bool { get }
    var count: Int { get }
    var isEmpty: Bool { get }
    var mergingTransition: ChatHistoryTransition? { get }
    var topVisibleRow: Int? { get }
    var firstItem: HostedRowItem? { get }
    var lastItem: HostedRowItem? { get }
    var emptyItem: HostedRowItem? { get set }
    var emptyChecker: (([HostedRowItem]) -> Bool)? { get set }
    var scrollDidEndLiveScrolling: (() -> Void)? { get set }
    var delegate: ChatHistoryGroupResolver? { get set }
    var interactionContent: InteractionContentViewProtocol { get }
    var documentContainer: NSView? { get }
    var clipObservable: NSView { get }
    var presentedClipBounds: NSRect { get }
    func historyScrollWheel(with event: NSEvent)
    func historyRowIsRealized(_ row: Int) -> Bool
    var documentObservable: NSView? { get }

    func item(at index: Int) -> HostedRowItem
    func optionalItem(at index: Int) -> HostedRowItem?
    func item(stableId: AnyHashable) -> HostedRowItem?
    func index(of item: HostedRowItem) -> Int?
    func rectOf(index: Int) -> NSRect
    func rectOf(item: HostedRowItem) -> NSRect
    func visibleItems() -> [(HostedRowItem, CGFloat, CGFloat)]
    func row(at documentPoint: NSPoint) -> Int
    func documentPoint(fromWindow point: NSPoint) -> NSPoint
    func setClipOrigin(_ point: NSPoint, cancel: Bool)
    func scrollClip(to point: NSPoint, animated: Bool)
    func noteHeightOfRowWithVerticalAnimation(_ row: Int)
    func saveScrollState(_ visibleItems: [(HostedRowItem, CGFloat, CGFloat)])
    func reloadData()
    func reloadData(row: Int, animated: Bool)
    func notifyScrollHandlers()
    func addScroll(listener: TableScrollListener)
    func removeScroll(listener: TableScrollListener)
    func setScrollHandler(_ handler: @escaping (ScrollPosition) -> Void)
    func updateStickInset(_ inset: CGFloat, animated: Bool)

    func historyVisibleRows(inset: CGFloat) -> NSRange
    func historyEnumerateItems(reversed: Bool, _ callback: (HostedRowItem) -> Bool)
    func historyEnumerateVisibleItems(reversed: Bool, inset: CGFloat, _ callback: (HostedRowItem) -> Bool)
    func historyEnumerateVisibleViews(force: Bool, _ callback: (HostedRowView) -> Void)
    func historyView(at row: Int, makeIfNecessary: Bool) -> HostedRowView?
    func historyMerge(_ transition: ChatHistoryTransition, appearAnimated: Bool) -> Bool
    func historyScroll(to state: TableScrollState, inset: NSEdgeInsets, timingFunction: CAMediaTimingFunctionName, toVisible: Bool, completion: @escaping (Bool) -> Void)
    func historyScrollUp(offset: CGFloat)
    func historyScrollDown(offset: CGFloat)
    func historyScrollPosition(_ visibleRange: NSRange) -> (current: ScrollPosition, previous: ScrollPosition)
    func historyNoteHeight(row: Int, animated: Bool)
    func historyUpdateEmpties(animated: Bool)
    func visibleRect(of item: HostedRowItem) -> NSRect
    func visibleHeight(of item: HostedRowItem) -> CGFloat
}

extension ChatHistoryViewport {
    func visibleRect(of item: HostedRowItem) -> NSRect {
        item.view?.visibleRect ?? .zero
    }

    func visibleHeight(of item: HostedRowItem) -> CGFloat {
        item.view?.visibleRect.height ?? 0
    }

    func visibleRows(_ insetHeight: CGFloat = 0) -> NSRange {
        historyVisibleRows(inset: insetHeight)
    }

    func enumerateItems(reversed: Bool = false, with callback: (HostedRowItem) -> Bool) {
        historyEnumerateItems(reversed: reversed, callback)
    }

    func enumerateVisibleItems(reversed: Bool = false, inset: CGFloat = 0, with callback: (HostedRowItem) -> Bool) {
        historyEnumerateVisibleItems(reversed: reversed, inset: inset, callback)
    }

    func enumerateVisibleViews(with callback: (HostedRowView) -> Void, force: Bool = false) {
        historyEnumerateVisibleViews(force: force, callback)
    }

    func viewNecessary(at row: Int, makeIfNecessary: Bool = false) -> HostedRowView? {
        historyView(at: row, makeIfNecessary: makeIfNecessary)
    }

    @discardableResult func merge(with transition: ChatHistoryTransition, appearAnimated: Bool = false) -> Bool {
        historyMerge(transition, appearAnimated: appearAnimated)
    }

    func scroll(to state: TableScrollState, inset: NSEdgeInsets = NSEdgeInsets(), timingFunction: CAMediaTimingFunctionName = .spring, toVisible: Bool = false, completion: @escaping (Bool) -> Void = { _ in }) {
        historyScroll(to: state, inset: inset, timingFunction: timingFunction, toVisible: toVisible, completion: completion)
    }

    func scrollUp(offset: CGFloat = 30.0) {
        historyScrollUp(offset: offset)
    }

    func scrollDown(offset: CGFloat = 30.0) {
        historyScrollDown(offset: offset)
    }

    var pageScrollOffset: CGFloat {
        max(30, (frame.height - contentInsets.top - contentInsets.bottom) * 0.9)
    }

    func scrollPage(up: Bool) {
        if up {
            historyScrollUp(offset: pageScrollOffset)
        } else {
            historyScrollDown(offset: pageScrollOffset)
        }
    }

    func scrollPosition(_ visibleRange: NSRange = NSMakeRange(NSNotFound, 0)) -> (current: ScrollPosition, previous: ScrollPosition) {
        historyScrollPosition(visibleRange)
    }

    func noteHeightOfRow(_ row: Int, _ animated: Bool = true) {
        historyNoteHeight(row: row, animated: animated)
    }

    func updateEmpties(animated: Bool = false) {
        historyUpdateEmpties(animated: animated)
    }

    func row(atWindowPoint point: NSPoint) -> Int {
        row(at: documentPoint(fromWindow: point))
    }
}

extension HostedRowItem {
    var chatHistory: ChatHistoryViewport? {
        return owner as? ChatHistoryViewport
    }

    var interactionDelegate: InteractionContentViewProtocol? {
        return (owner as? ChatHistoryViewport)?.interactionContent
    }

    var historyHostsRowsInLoom: Bool {
        owner is ChatLoomHistoryModel
    }
}

extension NSView {
    var enclosingChatHistoryModel: ChatLoomHistoryModel? {
        var current: NSView? = self
        while let view = current {
            if let container = view as? ChatLoomHistoryContainerView {
                return container.model
            }
            current = view.superview
        }
        return nil
    }
}
