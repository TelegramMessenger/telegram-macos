import Cocoa
import InputDataUI
import HostedRows
import LoomCore
import LoomUI
import Postbox
import ChatHistoryModel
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

    private let interaction: ChatInteraction
    private weak var screen: LoomScreenController?
    private weak var view: LoomView? {
        didSet {
            guard oldValue !== view else { return }
            if let id = scrollObserver { oldValue?.removeScrollObserver(id) }
            scrollObserver = nil
            attachScrollObserver()
            attachDrawnList()
        }
    }
    private var scrollListeners: [(token: ScrollListenerToken, listener: () -> Void)] = []
    private var scrollObserver: Int?
    private let drawnOwner = ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(showsHostedBackdrops: true))
    private var drawnList: ChatLoomHistoryList?
    private var drawnItems: [HostedRowItem] = []
    private var drawnCache: [AnyHashable: (entry: ChatHistoryEntry, width: CGFloat, item: HostedRowItem)] = [:]
    private var drawnRowsList: [ChatHistoryEntry] = []
    private var drawnEpoch = 0
    private var drawnWidth: CGFloat = 0
    private var frameObserver: NSObjectProtocol?
    public var referencePresentation: TelegramPresentationTheme?

    public init(interaction: ChatInteraction) {
        self.interaction = interaction
    }

    deinit {
        if let id = scrollObserver { view?.removeScrollObserver(id) }
        if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
    }

    private func attachDrawnList() {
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
            _ = self.update(self.drawnRowsList)
        }
    }

    @discardableResult
    public func update(_ list: [ChatHistoryEntry]) -> [Value] {
        drawnRowsList = list
        guard let view, let drawnList else { return [] }
        let width = view.bounds.width
        guard width > 0 else { return [] }
        if width != drawnWidth {
            drawnWidth = width
            drawnEpoch += 1
        }
        if let referencePresentation { drawnList.updateAttachedReference(referencePresentation) }
        let bound = drawnList.bindAttached()
        let size = NSMakeSize(width, 0)
        var cache: [AnyHashable: (entry: ChatHistoryEntry, width: CGFloat, item: HostedRowItem)] = [:]
        let items = list.map { entry -> HostedRowItem in
            let id = AnyHashable(entry.stableId)
            let item: HostedRowItem
            if let cached = drawnCache[id], cached.entry == entry {
                item = cached.item
                if cached.width != width { _ = item.makeSize(width, oldWidth: cached.width) }
            } else {
                item = ChatLoomHistoryItems.message(size, entry: entry, interaction: interaction, presentation: entry.additionalData.chatTheme ?? theme)
                _ = item.makeSize(width, oldWidth: 0)
            }
            cache[id] = (entry, width, item)
            return item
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
            _ = self.update(self.drawnRowsList)
        }
    }

    public func rowView(_ entry: ChatHistoryEntry) -> HostedRowView? {
        drawnCache[entry.stableId].flatMap { drawnList?.rowView(for: $0.item) }
    }

    var configuration: LoomScreenConfiguration {
        LoomScreenConfiguration(title: " ", libraries: LoomLibraries.rowData(drawnOwner), media: { [weak self] element, _ in
            self?.drawnList?.mediaControl(element)
        }, hostTextRegistry: drawnOwner.registry)
    }

    public func makeScreen(_ id: String) -> LoomScreenController? {
        let page = LoomScreens.controller(id, context: interaction.interactionContext, native: ["rows": self]) as? LoomScreenController
        screen = page
        return page
    }

    public func setActive(_ active: Bool) {
        view = active ? screen?.loomView : nil
    }

    private final class ScrollListenerToken {}

    private func attachScrollObserver() {
        guard scrollObserver == nil, !scrollListeners.isEmpty, let view else { return }
        scrollObserver = view.addScrollObserver { [weak self] _ in
            guard let self else { return }
            for (_, listener) in self.scrollListeners { listener() }
        }
    }
}

extension LoomChatRows: ChatSelectTextSource {
    public var selectionDocumentView: NSView? {
        view
    }

    public var selectionCoordinates: ChatSelectionCoordinates? {
        selectionDocumentView.map { ChatSelectionCoordinates(container: $0) }
    }

    public var selectionRowCount: Int { drawnItems.count }

    public func selectionPrepare(for event: NSEvent) {
        drawnList?.prepareInteraction(for: event)
    }

    public func selectionRow(at documentPoint: NSPoint) -> Int {
        guard let document = selectionDocumentView, let drawnList else { return -1 }
        if drawnList.hasRowViews {
            for (index, item) in drawnItems.enumerated() {
                guard let row = drawnList.rowView(for: item)?.view, row.window != nil else { continue }
                if row.convert(row.bounds, to: document).contains(documentPoint) { return index }
            }
        }
        guard let root = drawnList.loomView, let hit = drawnList.realizedRow(at: root.convert(documentPoint, from: document)),
              let item = drawnList.item(for: hit.key) else { return -1 }
        if let index = item._index, drawnItems.indices.contains(index), drawnItems[index] === item {
            return index
        }
        return drawnItems.firstIndex(where: { $0 === item }) ?? -1
    }

    public func selectionStableId(at row: Int) -> AnyHashable {
        drawnItems.indices.contains(row) ? drawnItems[row].stableId : AnyHashable(row)
    }

    public func selectionRowView(at row: Int) -> HostedRowView? {
        guard drawnItems.indices.contains(row) else { return nil }
        return drawnList?.rowView(for: drawnItems[row])
    }

    public func selectionCanMultiselect(at row: Int, location: NSPoint) -> Bool {
        if let drawnList, drawnItems.indices.contains(row), let drawn = drawnList.drawnCanMultiselect(drawnItems[row], location: location) { return drawn }
        return selectionRowView(at: row) != nil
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

extension LoomChatRows: ChatSelectTextDrawnSource {
    func selectionMessageIds(at row: Int) -> [MessageId] {
        guard drawnItems.indices.contains(row) else { return [] }
        return (drawnItems[row] as? ChatHistoryMessageRow)?.messages.map(\.id) ?? []
    }

    func selectionChatRow(at row: Int) -> ChatSelectTextRow? {
        guard let drawnList, drawnItems.indices.contains(row) else { return nil }
        let item = drawnItems[row]
        guard drawnList.interaction?.native != nil, let root = drawnList.loomView, let target = drawnList.drawnTarget(for: item) else { return nil }
        return ChatLoomDrawnSelectRow(target: target, root: root, host: drawnList)
    }

    func selectionDrawnText(at row: Int) -> (sources: ChatTextSelectionSources, header: ChatSelectionCopyHeader?)? {
        guard let drawnList, drawnItems.indices.contains(row) else { return nil }
        return drawnList.selectionDrawnText(for: drawnItems[row])
    }

    func selectionHandle(_ event: NSEvent) -> Bool {
        drawnList?.handleNative(event) ?? false
    }
}
