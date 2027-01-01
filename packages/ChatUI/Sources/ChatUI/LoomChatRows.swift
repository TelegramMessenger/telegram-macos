import Foundation
import InputDataUI
import HostedRows
import PlatformServices
import LoomApp
import LoomUI
import ChatHistoryModel
import TelegramContext
import TelegramTheme

public final class LoomChatRows {
    var eventLog: ChatEventLogHistoryHandle<LoomScreenConfiguration> {
        ChatEventLogHistoryHandle(configuration: configuration, bind: { [self] open, reveal, focus, audio in
            setActive(true)
            _ = drawnList?.bindAttached()
            interaction.openInfo = { id, _, _, _ in open(id) }
            interaction.revealMedia = { [weak self] message in
                guard let self, let event = self.drawnCache.values.first(where: { $0.entry.message === message })?.entry.additionalData.eventLog else { return }
                reveal(event.id, self.interaction.interactionContext.isSensitive(message))
            }
            interaction.focusMessageId = { _, target, _ in focus(target) }
            interaction.inlineAudioPlayer = { audio($0) }
            interaction.getGradientOffsetRect = { [weak self] in
                guard let view = self?.view else { return .zero }
                return CGRect(origin: CGPoint(x: 0, y: view.pageScroll?.scrollOffset.y ?? 0), size: view.bounds.size)
            }
            return selectText(in: interaction.interactionContext.window)
        }, update: { [self] entries in
            if referencePresentation !== theme { referencePresentation = theme; drawnCache.removeAll() }
            update(entries)
        })
    }

    private let interaction: ChatInteraction
    private weak var screen: LoomScreenController?
    private weak var view: (any LoomPageView)? {
        didSet {
            guard oldValue !== view else { return }
            stopScrolls?()
            stopScrolls = nil
            attachScrollObserver()
            attachDrawnList()
        }
    }
    private var scrollListeners: [(token: ScrollListenerToken, listener: () -> Void)] = []
    private var stopScrolls: (() -> Void)?
    private let drawnOwner = ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(showsHostedBackdrops: true))
    private var drawnList: ChatLoomHistoryList?
    private var drawnItems: [HostedRowItem] = []
    private var drawnCache: [AnyHashable: (entry: ChatHistoryEntry, width: CGFloat, item: HostedRowItem)] = [:]
    private var drawnRowsList: [ChatHistoryEntry] = []
    private var drawnEpoch = 0
    private var pageEvents: ((String, [Value]) -> Void)??
    private var drawnWidth: CGFloat = 0
    public var referencePresentation: TelegramPresentationTheme?

    public init(interaction: ChatInteraction) {
        self.interaction = interaction
    }

    deinit {
        stopScrolls?()
    }

    private func attachDrawnList() {
        drawnList = nil
        drawnCache.removeAll()
        drawnItems = []
        guard let view else { return }
        let isDirect = !(view is LoomView)
        if isDirect, pageEvents == nil { pageEvents = .some(screen?.onEvent) }
        drawnList = ChatLoomHistoryList(attaching: view, presentation: referencePresentation ?? theme, owner: drawnOwner, context: interaction.interactionContext, emit: pageEvents ?? nil)
        if isDirect { screen?.onEvent = { [weak self] in self?.drawnList?.onEmit?($0, $1) } }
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

    public static var bundle: Bundle { .module }

    public var configuration: LoomScreenConfiguration {
        LoomScreenConfiguration(title: " ", libraries: LoomLibraries.rowData(drawnOwner), media: { [weak self] element, _ in
            self?.drawnList?.mediaControl(element)
        }, hostTextRegistry: drawnOwner.registry, configure: { [weak self] in self?.screen = $0 as? LoomScreenController })
    }

    public func setActive(_ active: Bool) {
        view = active ? screen?.platformView : nil
    }

    public func selectText(in window: HandlerWindow) -> () -> Void {
        let selection = ChatSelectText(source: self)
        selection.initializeHandlers(for: window, chatInteraction: interaction)
        return { selection.removeHandlers(for: window) }
    }

    private final class ScrollListenerToken {}

    private func attachScrollObserver() {
        guard stopScrolls == nil, !scrollListeners.isEmpty, let view else { return }
        stopScrolls = view.followScrolls { [weak self] in
            guard let self else { return }
            for (_, listener) in self.scrollListeners { listener() }
        }
    }
}

extension LoomChatRows: ChatSelectTextSource {
    var selectionCoordinates: ChatSelectionCoordinates? {
        view.map { ChatSelectionCoordinates(container: $0) }
    }

    var selectionRowCount: Int { drawnItems.count }

    var selectionList: ChatLoomHistoryList? { drawnList }
    func selectionItem(at row: Int) -> HostedRowItem? { drawnItems.indices.contains(row) ? drawnItems[row] : nil }

    func selectionRow(at documentPoint: NSPoint) -> Int {
        guard let document = view, let drawnList else { return -1 }
        guard let hit = drawnList.realizedRow(at: drawnList.root.convert(documentPoint, from: document)),
              let item = drawnList.item(for: hit.key) else { return -1 }
        if let index = item._index, drawnItems.indices.contains(index), drawnItems[index] === item {
            return index
        }
        return drawnItems.firstIndex(where: { $0 === item }) ?? -1
    }

    func selectionRowFrame(stableId: AnyHashable) -> NSRect? {
        guard let view, let drawnList, let item = drawnItems.first(where: { $0.stableId == stableId }),
              let rect = drawnList.drawnKey(for: item).flatMap(drawnList.realizedRowRect) else { return nil }
        return view.convert(rect, from: drawnList.root)
    }

    func selectionCanMultiselect(at row: Int, location: NSPoint) -> Bool {
        guard let drawnList, drawnItems.indices.contains(row) else { return false }
        return drawnList.drawnCanMultiselect(drawnItems[row], location: location) == true
    }

    func selectionContains(windowPoint: NSPoint) -> Bool {
        guard let view else { return false }
        return NSPointInRect(view.convert(windowPoint, from: nil), view.bounds)
    }

    func selectionOwns(_ hitView: PlatformHost?, at windowPoint: CGPoint) -> Bool {
        guard let view else { return false }
        return hitView?.isWithin(view) == true
    }

    func selectionMouseInside() -> Bool {
        guard let window = view?.hostWindow else { return false }
        return selectionContains(windowPoint: window.pointerLocation)
    }

    func selectionAddScrollListener(_ listener: @escaping () -> Void) -> AnyObject {
        let token = ScrollListenerToken()
        scrollListeners.append((token, listener))
        attachScrollObserver()
        return token
    }

    func selectionRemoveScrollListener(_ token: AnyObject) {
        scrollListeners.removeAll { $0.token === token }
        if scrollListeners.isEmpty {
            stopScrolls?()
            stopScrolls = nil
        }
    }
}
