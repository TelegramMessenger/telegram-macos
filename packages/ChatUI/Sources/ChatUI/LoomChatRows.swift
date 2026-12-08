import Cocoa
import HostedRows
import TGUIKit
import LoomCore
import LoomUI
import ChatHistoryModel
import ChatModeTypes
import TelegramTheme

public final class LoomChatRows {
    public enum Row {
        case message(ChatHistoryEntry, identity: AnyHashable? = nil, revision: Int = 0)
        case item(id: AnyHashable, version: AnyHashable, make: (NSSize) -> HostedRowItem)

        var stableId: AnyHashable {
            switch self {
            case let .message(entry, identity, _):
                return identity ?? AnyHashable(entry.stableId)
            case let .item(id, _, _):
                return id
            }
        }

        func matches(_ other: Row) -> Bool {
            switch (self, other) {
            case let (.message(lhs, _, version), .message(rhs, _, otherVersion)):
                return version == otherVersion && lhs == rhs
            case let (.item(_, lhs, _), .item(_, rhs, _)):
                return lhs == rhs
            default:
                return false
            }
        }
    }

    public let interaction: ChatInteraction
    public weak var view: LoomView? {
        didSet {
            guard oldValue !== view else { return }
            if let id = scrollObserver { oldValue?.removeScrollObserver(id) }
            scrollObserver = nil
            attachScrollObserver()
            syncViewportHeight()
            attachDrawnList()
        }
    }
    public var emptyItem: ((NSSize) -> HostedRowItem?)? {
        didSet {
            lock.lock()
            empty = nil
            lock.unlock()
            view?.invalidateMedia { $0 == LoomChatRows.emptySource }
        }
    }
    public static let emptySource = "chat:empty"
    public static var loomBundle: Bundle { .module }
    private var empty: (size: NSSize, item: HostedRowItem)?
    private var viewportHeight: CGFloat = 0
    private var order: [Int] = []
    private var positions: [Int: Int] = [:]
    private var frames: [Int: NSRect] = [:]
    private var scrollListeners: [(token: ScrollListenerToken, listener: () -> Void)] = []
    private var scrollObserver: Int?
    private let presentation: (ChatHistoryEntry) -> TelegramPresentationTheme
    private var keys: [AnyHashable: Int] = [:]
    private var nextKey = 0
    private var entries: [Int: Row] = [:]
    private var items: [Int: (width: CGFloat, item: HostedRowItem)] = [:]
    fileprivate let lock = NSLock()
    fileprivate let views = NSMapTable<NSString, HostedRowView>.strongToWeakObjects()
    private let drawnOwner: ChatLoomDrawnRows?
    fileprivate private(set) var drawnList: ChatLoomHistoryList?
    fileprivate private(set) var drawnItems: [HostedRowItem] = []
    private var drawnCache: [AnyHashable: (row: Row, width: CGFloat, item: HostedRowItem)] = [:]
    private var drawnRowsList: [Row] = []
    private var drawnEpoch = 0
    private var drawnWidth: CGFloat = 0
    private var frameObserver: NSObjectProtocol?
    public var referencePresentation: TelegramPresentationTheme?
    public private(set) lazy var drawnLibraries: LoomLibraries? = drawnOwner?.libraries()
    public var hostTextRegistry: LoomHostText? { drawnOwner?.registry }
    public var isDrawn: Bool { drawnOwner != nil }
    public var drawnRegisteredCount: Int { drawnOwner?.registered.count ?? 0 }
    public var compactItemCount: Int { drawnItems.filter { $0 is ChatHistoryMessageRow }.count }
    public var drawnItemCount: Int { drawnItems.count }
    public var drawnRealizedCount: Int { drawnOwner?.realizedCount ?? 0 }

    public init(interaction: ChatInteraction, presentation: @escaping (ChatHistoryEntry) -> TelegramPresentationTheme = { $0.additionalData.chatTheme ?? theme }, drawn: Bool = false) {
        self.interaction = interaction
        self.presentation = presentation
        self.drawnOwner = drawn ? ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(showsHostedBackdrops: true)) : nil
    }

    deinit {
        if let id = scrollObserver { view?.removeScrollObserver(id) }
        if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
    }

    private func attachDrawnList() {
        guard let drawnOwner else { return }
        if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
        frameObserver = nil
        drawnList = nil
        drawnCache.removeAll()
        drawnItems = []
        guard let view else { return }
        drawnList = ChatLoomHistoryList(attaching: view, presentation: referencePresentation ?? theme, owner: drawnOwner, context: interaction.interactionContext)
        view.postsFrameChangedNotifications = true
        frameObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main) { [weak self] _ in
            guard let self, let view = self.view, view.bounds.width != self.drawnWidth, !self.drawnRowsList.isEmpty else { return }
            _ = self.publishDrawn(self.drawnRowsList, invalidate: false)
        }
    }

    private func drawnItem(_ row: Row, size: NSSize) -> HostedRowItem {
        switch row {
        case let .message(message, _, _):
            return ChatLoomHistoryItems.message(size, entry: message, interaction: interaction, presentation: presentation(message))
        case let .item(_, _, make):
            return make(size)
        }
    }

    private func publishDrawn(_ list: [Row], invalidate: Bool) -> [Value] {
        drawnRowsList = list
        guard let view, let drawnList else { return [] }
        let width = view.bounds.width
        guard width > 0 else { return [] }
        if width != drawnWidth {
            drawnWidth = width
            drawnEpoch += 1
        }
        if let referencePresentation { drawnList.updateAttachedReference(referencePresentation) }
        let bound = drawnList.isBound || drawnList.bindAttached()
        let size = NSMakeSize(width, 0)
        var cache: [AnyHashable: (row: Row, width: CGFloat, item: HostedRowItem)] = [:]
        var items: [HostedRowItem] = []
        items.reserveCapacity(list.count)
        for row in list {
            let id = row.stableId
            let item: HostedRowItem
            if !invalidate, let cached = drawnCache[id], cached.row.matches(row) {
                item = cached.item
                if cached.width != width { _ = item.makeSize(width, oldWidth: cached.width) }
            } else {
                item = drawnItem(row, size: size)
                _ = item.makeSize(width, oldWidth: 0)
            }
            cache[id] = (row, width, item)
            items.append(item)
        }
        drawnCache = cache
        drawnItems = items
        if bound {
            drawnList.set(newestFirst: items.reversed(), animated: false, drawnWidth: .init(points: width, epoch: drawnEpoch, isSettled: true))
        } else {
            scheduleDrawnBinding()
        }
        return items.map { .int(drawnList.key(for: $0)) }
    }

    private var bindingScheduled = false

    private func scheduleDrawnBinding() {
        guard !bindingScheduled else { return }
        bindingScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.bindingScheduled = false
            guard let view = self.view, let drawnList = self.drawnList, !drawnList.isBound else { return }
            view.updateNow()
            guard drawnList.bindAttached() else { return }
            _ = self.publishDrawn(self.drawnRowsList, invalidate: false)
        }
    }

    public static func source(_ key: Int) -> String {
        "chat:\(key)"
    }

    private static func key(_ source: String) -> Int? {
        guard source.hasPrefix("chat:") else { return nil }
        return Int(source.dropFirst(5))
    }

    private func key(for entry: Row) -> Int {
        if let key = keys[entry.stableId] { return key }
        nextKey += 1
        let key = nextKey
        keys[entry.stableId] = key
        return key
    }

    @discardableResult
    public func update(_ list: [ChatHistoryEntry]) -> [Value] {
        updateRows(list.map { .message($0) })
    }

    @discardableResult
    public func updateRows(_ list: [Row], invalidate: Bool = false) -> [Value] {
        if drawnOwner != nil {
            lock.lock()
            entries = Dictionary(uniqueKeysWithValues: list.enumerated().map { ($0.offset, $0.element) })
            lock.unlock()
            return publishDrawn(list, invalidate: invalidate)
        }
        var ids: [Value] = []
        var changed = Set<String>()
        var live = Set<Int>()
        var order: [Int] = []
        var positions: [Int: Int] = [:]
        lock.lock()
        for entry in list {
            let key = key(for: entry)
            live.insert(key)
            positions[key] = order.count
            order.append(key)
            ids.append(.int(key))
            if let previous = entries[key], invalidate || !previous.matches(entry) {
                items[key] = nil
                changed.insert(LoomChatRows.source(key))
            }
            entries[key] = entry
        }
        for (key, entry) in entries where !live.contains(key) {
            entries[key] = nil
            items[key] = nil
            keys[entry.stableId] = nil
        }
        lock.unlock()
        syncViewportHeight()
        self.order = order
        self.positions = positions
        frames = frames.filter { live.contains($0.key) }
        if !changed.isEmpty { view?.invalidateMedia { changed.contains($0) } }
        return ids
    }

    public func item(_ source: String, width: CGFloat) -> HostedRowItem? {
        if source == LoomChatRows.emptySource { return emptyItem(width: width) }
        guard let key = LoomChatRows.key(source) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let cached = items[key], cached.width == width { return cached.item }
        guard let entry = entries[key], width > 0 else { return nil }
        let size = NSMakeSize(width, 0)
        let item: HostedRowItem
        switch entry {
        case let .message(message, _, _):
            item = ChatLoomHistoryItems.message(size, entry: message, interaction: interaction, presentation: presentation(message))
        case let .item(_, _, make):
            item = make(size)
        }
        _ = item.makeSize(width, oldWidth: 0)
        items[key] = (width, item)
        return item
    }

    private func emptyItem(width: CGFloat) -> HostedRowItem? {
        guard width > 0, let make = emptyItem else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let size = NSMakeSize(width, viewportHeight)
        if let empty, empty.size == size { return empty.item }
        guard let item = make(size) else { return nil }
        _ = item.makeSize(width, oldWidth: 0)
        empty = (size, item)
        return item
    }

    public func rowView(_ entry: ChatHistoryEntry) -> HostedRowView? {
        if let drawnList {
            return drawnItems.first { $0.stableId == AnyHashable(entry.stableId) }.flatMap { drawnList.rowView(for: $0) }
        }
        lock.lock()
        let key = keys[entry.stableId]
        lock.unlock()
        return key.flatMap { views.object(forKey: LoomChatRows.source($0) as NSString) }
    }

    public var media: LoomNativeControlFactory {
        return { [weak self] element, _ in
            if let control = self?.drawnList?.mediaControl(element) { return control }
            guard let self, LoomChatRows.key(element.style.image) != nil || element.style.image == LoomChatRows.emptySource else { return nil }
            return LoomChatRowControl(rows: self)
        }
    }

    public var measure: LoomNativeControlMeasure {
        return { [weak self] element, width in
            guard let self, let item = self.item(element.style.image, width: width) else { return nil }
            return CGSize(width: width, height: item.height)
        }
    }
}

private final class ScrollListenerToken {}

extension LoomChatRows {
    fileprivate func syncViewportHeight(deferred: Bool = false) {
        let height = view?.bounds.height ?? 0
        lock.lock()
        let changed = height != viewportHeight
        viewportHeight = height
        lock.unlock()
        guard changed, emptyItem != nil else { return }
        if deferred {
            DispatchQueue.main.async { [weak self] in
                self?.view?.invalidateMedia { $0 == LoomChatRows.emptySource }
            }
        } else {
            view?.invalidateMedia { $0 == LoomChatRows.emptySource }
        }
    }

    fileprivate func attachScrollObserver() {
        guard scrollObserver == nil, !scrollListeners.isEmpty, let view else { return }
        scrollObserver = view.addScrollObserver { [weak self] _ in
            guard let self else { return }
            for (_, listener) in self.scrollListeners { listener() }
        }
    }

    private func liveRow(_ source: NSString) -> (key: Int, view: HostedRowView)? {
        guard let key = LoomChatRows.key(source as String), let row = views.object(forKey: source), let window = row.window, window === view?.window else { return nil }
        return (key, row)
    }
}

extension LoomChatRows: ChatSelectTextSource {
    public var selectionDocumentView: NSView? {
        view
    }

    public var selectionRowCount: Int { drawnList != nil ? drawnItems.count : order.count }

    public func selectionPrepare(for event: NSEvent) {
        drawnList?.prepareInteraction(for: event)
    }

    public func selectionRow(at documentPoint: NSPoint) -> Int {
        guard let document = selectionDocumentView else { return -1 }
        if let drawnList {
            for (index, item) in drawnItems.enumerated() {
                guard let row = drawnList.rowView(for: item), row.window != nil else { continue }
                if row.convert(row.bounds, to: document).contains(documentPoint) { return index }
            }
            guard let root = drawnList.loomView, let hit = drawnList.realizedRow(at: root.convert(documentPoint, from: document)),
                  let item = drawnList.item(for: hit.key) else { return -1 }
            return drawnItems.firstIndex(where: { $0 === item }) ?? -1
        }
        var found = -1
        let sources = views.keyEnumerator()
        while let source = sources.nextObject() as? NSString {
            guard let (key, row) = liveRow(source), let index = positions[key] else { continue }
            let frame = row.convert(row.bounds, to: document)
            frames[key] = frame
            if found < 0, frame.contains(documentPoint) { found = index }
        }
        if found >= 0 { return found }
        for (key, frame) in frames where frame.contains(documentPoint) {
            if let index = positions[key] { return index }
        }
        return -1
    }

    public func selectionStableId(at row: Int) -> AnyHashable {
        if drawnList != nil {
            return drawnItems.indices.contains(row) ? drawnItems[row].stableId : AnyHashable(row)
        }
        guard row >= 0, row < order.count else { return AnyHashable(row) }
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[order[row]] else { return AnyHashable(row) }
        return AnyHashable(entry.stableId)
    }

    public func selectionRowView(at row: Int) -> HostedRowView? {
        if let drawnList {
            guard drawnItems.indices.contains(row) else { return nil }
            return drawnList.interactiveRowView(for: drawnItems[row])
        }
        guard row >= 0, row < order.count else { return nil }
        return liveRow(LoomChatRows.source(order[row]) as NSString)?.view
    }

    public func selectionCanMultiselect(at row: Int, location: NSPoint) -> Bool {
        if let drawnList, drawnItems.indices.contains(row), let drawn = drawnList.drawnCanMultiselect(drawnItems[row], location: location) { return drawn }
        guard let view = selectionRowView(at: row) else { return false }
        return hostedRowCanMultiselectText(view, location: location)
    }

    public func selectionContains(windowPoint: NSPoint) -> Bool {
        guard let view else { return false }
        return NSPointInRect(view.convert(windowPoint, from: nil), view.bounds)
    }

    public func selectionOwns(_ hitView: NSView?) -> Bool {
        guard let view else { return false }
        var current = hitView
        while let candidate = current {
            if candidate === view { return true }
            current = candidate.superview
        }
        return false
    }

    public func selectionMouseInside() -> Bool {
        guard let window = view?.window else { return false }
        return selectionContains(windowPoint: window.mouseLocationOutsideOfEventStream)
    }

    public func selectionEnumerateVisibleViews(_ callback: (HostedRowView) -> Void) {
        if let drawnList {
            drawnList.visibleRowViews.forEach(callback)
            return
        }
        let sources = views.keyEnumerator()
        while let source = sources.nextObject() as? NSString {
            if let (_, row) = liveRow(source) { callback(row) }
        }
    }

    public func selectionAutoscroll(with event: NSEvent) {
        guard let view, let scroll = view.firstScroll() else { return }
        view.autoscroll(scroll, with: event)
    }

    public func selectionAddScrollListener(_ listener: @escaping () -> Void) -> AnyObject {
        let token = ScrollListenerToken()
        scrollListeners.append((token, listener))
        attachScrollObserver()
        return token
    }

    public func selectionRemoveScrollListener(_ token: AnyObject) {
        scrollListeners.removeAll { $0.token === token }
        if scrollListeners.isEmpty, let id = scrollObserver {
            view?.removeScrollObserver(id)
            scrollObserver = nil
        }
    }
}

private final class LoomChatRowControl: LoomNativeControl {
    let view: NSView = View()
    private weak var rows: LoomChatRows?
    private var row: HostedRowView?

    init(rows: LoomChatRows) {
        self.rows = rows
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if element.style.image == LoomChatRows.emptySource { rows?.syncViewportHeight(deferred: true) }
        guard let item = rows?.item(element.style.image, width: element.frame.width) else { return }
        let size = NSMakeSize(element.frame.width, item.height)
        if let row, row.item === item {
            row.frame = size.bounds
            return
        }
        let current: HostedRowView
        if let row, type(of: row) == item.viewClass() {
            current = row
        } else {
            row?.removeFromSuperview()
            guard let cls = item.viewClass() as? HostedRowView.Type else { return }
            current = cls.init(frame: size.bounds)
            view.addSubview(current)
            row = current
        }
        current.frame = size.bounds
        rows?.views.setObject(current, forKey: element.style.image as NSString)
        current.set(item: item, animated: animated && current.item != nil)
        current.needsLayout = true
    }
}

extension LoomChatRows: ChatSelectTextDrawnSource {
    func selectionChatRow(at row: Int) -> ChatSelectTextRow? {
        guard let drawnList else { return selectionRowView(at: row) as? ChatSelectTextRow }
        guard drawnItems.indices.contains(row) else { return nil }
        let item = drawnItems[row]
        if let view = drawnList.rowView(for: item) as? ChatSelectTextRow { return view }
        guard drawnList.interaction?.native != nil, let root = drawnList.loomView, let target = drawnList.drawnTarget(for: item) else { return nil }
        return ChatLoomDrawnSelectRow(target: target, root: root, host: drawnList)
    }

    func selectionDrawnText(at row: Int) -> (sources: ChatTextSelectionSources, header: String?)? {
        guard let drawnList, drawnItems.indices.contains(row) else { return nil }
        return drawnList.selectionDrawnText(for: drawnItems[row])
    }

    func selectionHandle(_ event: NSEvent) -> Bool {
        drawnList?.handleNative(event) ?? false
    }

    func selectionItem(at row: Int) -> HostedRowItem? {
        guard drawnList != nil, drawnItems.indices.contains(row) else { return nil }
        return drawnItems[row]
    }
}

extension LoomChatRows {
    struct DrawnProbeRow {
        let index: Int
        let window: CGRect
        let rowWidth: CGFloat
        let local: CGPoint
        let actions: ChatHistoryRowActions
    }

    func drawnProbeRows() -> [DrawnProbeRow] {
        guard let drawnList, let root = drawnList.loomView else { return [] }
        var result: [DrawnProbeRow] = []
        for (index, item) in drawnItems.enumerated() {
            guard drawnList.rowView(for: item) == nil, let target = drawnList.drawnTarget(for: item), let body = target.body,
                  let width = drawnList.drawnRowSize(for: target.key)?.width else { continue }
            let frame = body.frame.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY)
            guard root.bounds.insetBy(dx: 0, dy: 20).contains(frame) else { continue }
            result.append(DrawnProbeRow(index: index, window: root.convert(frame, to: nil), rowWidth: width,
                                        local: CGPoint(x: body.frame.midX + target.dx, y: body.frame.midY), actions: target.actions))
        }
        return result
    }
}
