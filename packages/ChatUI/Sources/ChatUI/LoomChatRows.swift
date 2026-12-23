import Foundation
import InputDataUI
import HostedRows
import PlatformServices
import LoomCore
import LoomUI
import Postbox
import ChatHistoryModel
import TelegramTheme

public final class LoomChatRows {
    var eventLog: ChatEventLogHistoryHandle {
        ChatEventLogHistoryHandle(configuration: configuration, bind: { [self] open, reveal, focus, audio in
            setActive(true)
            _ = drawnList?.bindAttached()
            interaction.openInfo = { id, _, _, _ in open(id) }
            interaction.revealMedia = { [weak self] message in
                guard let event = self?.drawnCache.values.first(where: { $0.entry.message === message })?.entry.additionalData.eventLog else { return }
                reveal(event.id, message)
            }
            interaction.focusMessageId = { _, target, _ in focus(target) }
            interaction.inlineAudioPlayer = { audio($0) }
            interaction.getGradientOffsetRect = { [weak self] in
                guard let view = self?.view else { return .zero }
                return CGRect(origin: CGPoint(x: 0, y: view.firstScroll()?.scrollOffset.y ?? 0), size: view.bounds.size)
            }
            let selection = ChatSelectText(source: self), window = interaction.interactionContext.window
            selection.initializeHandlers(for: window, chatInteraction: interaction)
            return { selection.removeHandlers(for: window) }
        }, update: { [self] entries in
            if referencePresentation !== theme { referencePresentation = theme; drawnCache.removeAll() }
            update(entries)
        })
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
    }

    private func attachDrawnList() {
        drawnList = nil
        drawnCache.removeAll()
        drawnItems = []
        guard let view else { return }
        drawnList = ChatLoomHistoryList(attaching: view, presentation: referencePresentation ?? theme, owner: drawnOwner, context: interaction.interactionContext)
        view.onFrameSizeChange = { [weak self] _, _ in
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
                cache[id] = (cached.entry, width, item)
                if cached.width != width { _ = item.makeSize(width, oldWidth: cached.width) }
            } else {
                item = ChatLoomHistoryItems.message(size, entry: entry, interaction: interaction, presentation: entry.additionalData.chatTheme ?? theme)
                _ = item.makeSize(width, oldWidth: 0)
                cache[id] = (entry, width, item)
            }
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

    public static var bundle: Bundle { .module }

    public var configuration: LoomScreenConfiguration {
        LoomScreenConfiguration(title: " ", libraries: LoomLibraries.rowData(drawnOwner), media: { [weak self] element, _ in
            self?.drawnList?.mediaControl(element)
        }, hostTextRegistry: drawnOwner.registry, configure: { [weak self] in self?.screen = $0 as? LoomScreenController })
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
    public var selectionCoordinates: ChatSelectionCoordinates? {
        view.map { ChatSelectionCoordinates(container: $0) }
    }

    public var selectionRowCount: Int { drawnItems.count }

    public func selectionPrepare(for event: PlatformInputEvent) {
        drawnList?.prepareInteraction(for: event)
    }

    public func selectionRow(at documentPoint: NSPoint) -> Int {
        guard let document = view, let drawnList else { return -1 }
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

    public func selectionOwns(_ hitView: PlatformHost?) -> Bool {
        guard let view else { return false }
        return hitView?.isWithin(view) == true
    }

    public func selectionMouseInside() -> Bool {
        guard let window = view?.window else { return false }
        return selectionContains(windowPoint: window.pointerLocation)
    }

    public func selectionAutoscroll(with event: PlatformInputEvent) {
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

    func selectionHandle(_ event: PlatformInputEvent) -> Bool {
        drawnList?.handleNative(event) ?? false
    }
}
