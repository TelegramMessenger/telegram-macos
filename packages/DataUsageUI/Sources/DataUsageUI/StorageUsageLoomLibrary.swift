import Cocoa
import FoundationUtils
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import InputDataUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import ShortPeerRow
import Localization
import AppAnalytics
import HiddenChats
import LoomCore
import LoomUI
import LoomTelegram

protocol StorageUsageBlockControlling: ViewController {
    var mediaView: View { get }
    var mainTable: PageScrollable? { get }
    var currentMainPage: ((PageScrollable?, Bool, Bool) -> Void)? { get set }
    var unableToHide: Bool { get }
}

extension StorageUsageCategory {
    static let loomIds: [StorageUsageCategory: String] = [.photos: "photos", .videos: "videos", .files: "files", .music: "music", .other: "other", .stickers: "stickers", .avatars: "avatars", .misc: "misc", .stories: "stories"]

    var loomId: String { StorageUsageCategory.loomIds[self] ?? "" }

    init?(loomId: String) {
        guard let category = StorageUsageCategory.loomIds.first(where: { $0.value == loomId })?.key else { return nil }
        self = category
    }
}

extension CacheStorageSettings.PeerStorageCategory {
    static let loomCategories: [(CacheStorageSettings.PeerStorageCategory, String)] = [(.privateChats, "privateChats"), (.groups, "groups"), (.channels, "channels"), (.stories, "stories")]

    init?(loomId: String) {
        guard let category = CacheStorageSettings.PeerStorageCategory.loomCategories.first(where: { $0.1 == loomId })?.0 else { return nil }
        self = category
    }
}

typealias StorageUsageUpdateState = ((StorageUsageUIState) -> StorageUsageUIState) -> StorageUsageUIState

private final class StorageUsageScreenRef {
    weak var screen: LoomScreenController?
}

final class StorageUsageLoom<Context: AccountContextProtocol> {
    let libraries: LoomLibraries
    let avatars: LoomPeerAvatars
    let meta: [String: Value]
    let media: LoomNativeControlFactory
    let hostTextRegistry: LoomHostText?

    init(context: Context, peerId: PeerId?, updateMainState: StorageUsageUpdateState?) {
        let session = StorageUsageSession(context: context, peerId: peerId, updateMainState: updateMainState)
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(.title) })
        self.avatars = avatars
        self.meta = peerId != nil ? ["analytics": .string(AnalyticsScreen.settingsStorageUsageChat.rawValue)] : [:]
        let headerText = peerId == nil ? StorageUsageHeaderText() : nil
        self.hostTextRegistry = headerText?.registry
        self.media = { element, changed in
            if element.style.image == "storageUsage:progress" {
                return LoomLayerBackedProgressView(
                    tint: .alpha(.token("accent"), 0.8), backdrop: .alpha(.token("accent"), 0.2),
                    curve: .timed(.named("linear"), duration: 0.2, delay: 0)
                )
            }
            return session.media(element, changed: changed)
        }
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        self.libraries = libraries
        StorageUsageLoomData.implementFormatting(libraries)
        libraries.implement("storageUsageScreen.headerText") { args in
            guard let headerText, args.count == 4, let width = args[2].asDouble else { return .null }
            return headerText.layout(title: args[0].text, subtitle: args[1].text, width: CGFloat(width))
        }

        libraries.implementSource("storageUsageScreen.state") { _, call, update in
            headerText?.view = call.origin as? LoomView
            session.bind((call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) })
            let disposable = (session.state |> map { state in (StorageUsageLoomData.record(state), state.peer) } |> distinctUntilChanged(isEqual: { $0.0 == $1.0 }) |> deliverOnMainQueue).start(next: { record, peer in
                if let peer { avatars.update([peer]) }
                update(record)
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("storageUsageScreen.setEditing") { args, _ in
            session.setEditing(args.first?.isTruthy == true)
        }
        libraries.implementAction("storageUsageScreen.clearAll") { args, _ in
            guard args.count > 1, let ids = args[0].asList else { return }
            session.clearAll(ids: Set(ids.map(\.text)), all: args[1].isTruthy)
        }
        libraries.implementAction("storageUsageScreen.clearSelected") { _, _ in
            session.clearSelected()
        }
        libraries.implementAction("storageUsageScreen.scrollTop") { _, _ in
            session.scrollTop()
        }
        libraries.implementAction("storageUsageScreen.limit") { args, _ in
            guard let limit = args.first?.asInt, [5, 16, 32, Int(Int32.max)].contains(limit) else { return }
            _ = updateCacheStorageSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
                var current = current
                current.defaultCacheStorageLimitGigabytes = Int32(limit)
                return current
            }).start()
        }
        libraries.implementAction("storageUsageScreen.keepMedia") { args, _ in
            guard args.count > 1, let category = CacheStorageSettings.PeerStorageCategory(loomId: args[0].text), let seconds = args[1].asInt, [86400, 604800, 2678400, Int(Int32.max)].contains(seconds) else { return }
            _ = updateCacheStorageSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
                var current = current
                current.categoryStorageTimeout[category] = Int32(seconds)
                return current
            }).start()
        }
        libraries.implementAction("storageUsageScreen.exceptions") { args, _ in
            guard let category = args.first.flatMap({ CacheStorageSettings.PeerStorageCategory(loomId: $0.text) }), category != .stories else { return }
            if let controller = LoomScreens.controller(
                "storage.exceptions",
                context: context,
                state: ["category": .string(StorageExceptionsLoomLibrary.categoryName(category))],
                native: ["category": category]
            ) as? LoomScreenController {
                controller.titleText = StorageExceptionsLoomLibrary.title(category)
                context.bindings.rootNavigation().push(controller)
            }
        }
    }
}

private final class StorageUsageSession<Context: AccountContextProtocol> {
    let state: Signal<StorageUsageUIState, NoError>
    private let context: Context
    private let stateValue: Atomic<StorageUsageUIState>
    private let updateState: StorageUsageUpdateState
    private let refresh: () -> Void
    private let screenRef = StorageUsageScreenRef()
    private let disposables = DisposableSet()
    private var segments: StorageUsageBlockController<Context>?

    init(context: Context, peerId: PeerId?, updateMainState: StorageUsageUpdateState?) {
        self.context = context
        let stateValue = Atomic(value: StorageUsageUIState(cacheSettings: .defaultSettings, accountSpecificCacheSettings: [], appearance: appAppearance, peerId: peerId))
        let statePromise = ValuePromise<StorageUsageUIState>(ignoreRepeated: true)
        let updateState: StorageUsageUpdateState = { f in
            let updated = stateValue.modify(f)
            statePromise.set(updated)
            return updated
        }
        self.stateValue = stateValue
        self.updateState = updateState
        self.state = statePromise.get()

        let statsPromise = Promise<AllStorageUsageStats?>()
        statsPromise.set(context.engine.resources.collectStorageUsageStats() |> map(Optional.init))

        let screenRef = self.screenRef
        self.refresh = {
            DispatchQueue.main.async {
                let (peerId, cleared) = stateValue.with { ($0.peerId, $0.cleared) }
                if let updateMainState, let peerId, cleared {
                    _ = updateMainState { current in
                        var current = current
                        current.ignorePeerIds.insert(peerId)
                        return current
                    }
                }
                statsPromise.set(context.engine.resources.collectStorageUsageStats() |> map(Optional.init))
                screenRef.screen?.handle("refreshed", [.bool(cleared)])
            }
        }

        let cacheSettings = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.cacheStorageSettings]) |> map { view -> CacheStorageSettings in
            view.entries[SharedDataKeys.cacheStorageSettings]?.get(CacheStorageSettings.self) ?? CacheStorageSettings.defaultSettings
        }
        let viewKey: PostboxViewKey = .preferences(keys: Set([PreferencesKeys.accountSpecificCacheStorageSettings]))
        let accountSpecificCacheSettings = context.account.postbox.combinedView(keys: [viewKey]) |> map { views -> AccountSpecificCacheStorageSettings in
            if let view = views.views[viewKey] as? PreferencesView, let value = view.values[PreferencesKeys.accountSpecificCacheStorageSettings]?.get(AccountSpecificCacheStorageSettings.self) {
                return value
            }
            return AccountSpecificCacheStorageSettings.defaultSettings
        }
        let postbox = context.account.postbox
        let exceptions: Signal<[StorageCacheException], NoError> = accountSpecificCacheSettings |> mapToSignal { settings in
            postbox.transaction { transaction in
                var data: [StorageCacheException] = []
                for value in settings.peerStorageTimeoutExceptions {
                    if let peer = transaction.getPeer(value.key) {
                        data.append(.init(value: value.value, peer: PeerEquatable(peer)))
                    }
                }
                return data
            }
        }

        let signal = combineLatest(queue: prepareQueue, cacheSettings, exceptions, statsPromise.get(), appearanceSignal, HiddenChatsContext.context(for: context.account).visibility)
        disposables.add(signal.start(next: { cacheSettings, exceptions, allStats, appearance, visibility in
            _ = updateState { current in
                var current = current
                current.visibility = visibility
                current.cacheSettings = cacheSettings
                current.accountSpecificCacheSettings = exceptions.filter { visibility.isVisible($0.peer.peer.id) }
                current.allStats = allStats
                if let allStats {
                    if let peerId = current.peerId {
                        current.stats = current.peers[peerId]?.stats
                    } else {
                        current.stats = allStats.totalStats
                    }
                    current.msgSizes = current.stats?.msgSizes ?? [:]
                }
                current.appearance = appearance
                current.totalDeviceStorageBytes = StorageUsageCapacity.totalDeviceBytes
                return current
            }
        }))

        let messages: Signal<[EngineMessage.Id: EngineMessage], NoError> = statePromise.get() |> mapToSignal { state in
            if let stats = state.stats {
                return context.engine.resources.renderStorageUsageStatsMessages(stats: stats, categories: stats.categories.map { $0.key }, existingMessages: state.messages)
            } else {
                return .single([:])
            }
        }
        disposables.add(messages.start(next: { messages in
            _ = updateState { current in
                var current = current
                current.messages = messages
                return current
            }
        }))
    }

    deinit {
        disposables.dispose()
    }

    func bind(_ screen: LoomScreenController?) {
        guard let screen, screenRef.screen !== screen else { return }
        screenRef.screen = screen
        screen.pageElasticity = .none
    }

    func setEditing(_ editing: Bool) {
        _ = updateState { current in
            var current = current
            if current.editing == editing {
                return current
            }
            current.editing = editing
            if !editing {
                current.selectedMessages = Set()
                current.selectedPeers = SelectPeerPresentation()
            }
            return current
        }
    }

    func clearAll(ids: Set<String>, all: Bool) {
        let state = stateValue.with { $0 }
        let categories = (state.stats?.categories ?? [:]).keys.filter { ids.contains($0.mapped.loomId) }
        _ = context.engine.resources.clearStorage(peerId: state.peerId, categories: Array(categories), includeMessages: [], excludeMessages: []).start(completed: refresh)
        if all {
            AppActions.perform(.dataUsageClearWidgetStorage, context, state.peerId)
        }
        _ = updateState { current in
            var current = current
            current.cleared = all
            current.editing = false
            current.selectedPeers = .init()
            current.selectedMessages = Set()
            return current
        }
    }

    func clearSelected() {
        let state = stateValue.with { $0 }
        let messages = state.selectedMessages.compactMap { state.messages[$0] }
        let peerIds = state.selectedPeers.selected
        var excludeMessages: [EngineMessage] = []
        for id in peerIds {
            if let stats = state.allStats?.peers[id]?.stats {
                for msgId in stats.msgIds.subtracting(state.selectedMessages) {
                    if let message = state.messages[msgId] {
                        excludeMessages.append(message)
                    }
                }
            }
        }
        _ = context.engine.resources.clearStorage(peerIds: peerIds, includeMessages: messages, excludeMessages: excludeMessages).start(completed: refresh)
        _ = updateState { current in
            var current = current
            current.editing = false
            current.ignoreMsgIds = current.ignoreMsgIds.union(Set(messages.map { $0.id }))
            current.ignorePeerIds = current.ignorePeerIds.union(peerIds)
            current.selectedPeers = .init()
            current.selectedMessages = Set()
            return current
        }
    }

    func scrollTop() {
        screenRef.screen?.pageScrollToTop(animated: true, completion: { _ in })
    }

    func media(_ element: Element, changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        guard element.style.image == "storageUsage:segments", let screen = screenRef.screen else { return nil }
        let block: StorageUsageBlockController<Context>
        if let segments {
            block = segments
        } else {
            let refresh = self.refresh
            block = StorageUsageBlockController(context: context, state: state, updateState: updateState, refreshStorageStats: refresh)
            block._frameRect = screen.view.bounds
            segments = block
        }
        return StorageUsageSegmentsControl(block: block, page: screen)
    }
}

enum StorageUsageLoomData {
    static func implementFormatting(_ libraries: LoomLibraries) {
        libraries.implement("storageUsageScreen.size") { args in
            .string(String.prettySized(with: Int64(args.first?.asDouble ?? 0), round: true))
        }
        libraries.implement("storageUsageScreen.textWidth") { args in
            let attr = NSMutableAttributedString()
            _ = attr.append(string: args.first?.text ?? "", color: theme.colors.listGrayText, font: .normal(.text))
            attr.detectBoldColorInString(with: .medium(.text))
            let maxWidth = args.dropFirst().first?.asDouble.map { max(0, CGFloat($0)) } ?? .greatestFiniteMagnitude
            let width = TextSystem.shapeAttributedText(attr, maxWidth: maxWidth, alignment: .center)?.size.width ?? 0
            return .int(Int(ceil(width)))
        }
    }

    static func record(_ state: StorageUsageUIState) -> Value {
        let stats = state.stats
        let categories: [Value] = (stats?.categories ?? [:]).map { ($0.key.mapped, $0.value.size) }.sorted(by: { $0.0.rawValue < $1.0.rawValue }).map { category, size in
            .record(["id": .string(category.loomId), "bytes": .int(Int(size))])
        }
        let peer = state.peer
        var keep: [String: Value] = [:]
        var exceptions: [String: Value] = [:]
        for (category, id) in CacheStorageSettings.PeerStorageCategory.loomCategories {
            keep[id] = .int(Int(state.cacheSettings.categoryStorageTimeout[category] ?? .max))
            exceptions[id] = .int(filterStorageCacheExceptions(state.accountSpecificCacheSettings, for: category).count)
        }
        let headerAppearance: Value = state.peerId == nil ? .int(ObjectIdentifier(state.appearance.presentation).hashValue) : .null
        let peerString: String = state.peerId.map { peerId -> String in String(peerId.toInt64()) } ?? ""
        let avatar: String = peer.map { value -> String in LoomPeerAvatars.name(value.id) } ?? ""
        let total: Int = Int(stats?.totalCount ?? 0)
        let allTotal: Int = Int(state.allStats?.totalStats.totalCount ?? 0)
        let device: Int = Int(clamping: state.totalDeviceStorageBytes ?? 0)
        let selecting: Bool = state.editing && (!state.selectedPeers.selected.isEmpty || !state.selectedMessages.isEmpty)
        let selectedBytes: Int = state.selectedSize.map { size -> Int in Int(size) } ?? -1
        return .record([
            "ready": .bool(state.allStats != nil),
            "headerAppearance": headerAppearance,
            "peer": .string(peerString),
            "avatar": .string(avatar),
            "title": .string(peer?.displayTitle ?? ""),
            "cleared": .bool(state.cleared),
            "hasStats": .bool(stats != nil),
            "total": .int(total),
            "allTotal": .int(allTotal),
            "device": .int(device),
            "categories": .list(categories),
            "limit": .int(Int(state.cacheSettings.defaultCacheStorageLimitGigabytes)),
            "keep": .record(keep),
            "exceptions": .record(exceptions),
            "segments": .bool(!state.segments.isEmpty),
            "editing": .bool(state.editing),
            "selecting": .bool(selecting),
            "selectedBytes": .int(selectedBytes),
            "hasMessages": .bool(!state.messages.isEmpty),
            "hasPeers": .bool(!state.peers.isEmpty),
        ])
    }
}

private final class StorageUsageSegmentsView: View {
    var onWindow: ((Bool) -> Void)?

    override func layout() {
        super.layout()
        subviews.first?.frame = bounds
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindow?(window != nil)
    }
}

private final class StorageUsageSegmentsControl: LoomNativeControl {
    private static let topInset: CGFloat = 64
    private let container = StorageUsageSegmentsView(frame: .zero)
    private weak var block: (any StorageUsageBlockControlling)?
    private weak var page: LoomScreenController?
    private weak var element: Element?
    private var appeared = false

    var view: NSView { container }

    init(block: any StorageUsageBlockControlling, page: LoomScreenController) {
        self.block = block
        self.page = page
        block.bar = .init(height: 0)
        container.addSubview(block.view)
        (block.mediaView as? StorageUsageMediaContainerView)?.accessibilityHost = container
        container.onWindow = { [weak self] visible in
            self?.setAppeared(visible)
        }
        block.currentMainPage = { [weak self] table, animated, updated in
            self?.attach(table, animated: animated, updated: updated)
        }
    }

    deinit {
        guard let block, block.view.superview === container else { return }
        setAppeared(false)
        block.currentMainPage = nil
        block.mainTable?.pageExternalScroll = nil
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        self.element = element
    }

    private var paneTop: CGFloat? {
        guard container.superview != nil, let element, let view = page?.loomView else { return nil }
        return view.absoluteFrame(element).minY
    }

    private var pinned: Bool {
        paneTop.map { $0 <= StorageUsageSegmentsControl.topInset + 0.5 } ?? false
    }

    private func setAppeared(_ visible: Bool) {
        guard let block, visible != appeared else { return }
        appeared = visible
        if visible {
            block.viewWillAppear(false)
            block.viewDidAppear(false)
        } else {
            block.viewWillDisappear(false)
            block.viewDidDisappear(false)
        }
    }

    private func pin() {
        guard let page, let top = paneTop else { return }
        page.pageScroll(toY: page.pageOffset.y + top - StorageUsageSegmentsControl.topInset)
    }

    private func attach(_ table: PageScrollable?, animated: Bool, updated: Bool) {
        table?.pageElasticity = .none
        if animated {
            if pinned {
                if !updated { table?.pageScrollToTop(animated: true, completion: { _ in }) }
            } else if updated {
                DispatchQueue.main.async { [weak self] in self?.pin() }
            }
        }
        table?.pageExternalScroll = { [weak self, weak table] event in
            guard let self, let page = self.page, let block = self.block else { return false }
            let inner = table?.pageTargetOffset.y ?? 0
            if self.pinned || inner > 0 {
                if event.scrollingDeltaY > 0, inner <= 0, !block.unableToHide {
                    self.pin()
                    page.pageScrollWheel(with: event)
                    return true
                }
                return false
            }
            page.pageScrollWheel(with: event)
            return true
        }
    }
}

public func showOutOfMemoryWarning<Context: AccountContextProtocol>(_ window: Window, freeSpace: UInt64, context: Context) {
    let alert: NSAlert = NSAlert()
    alert.addButton(withTitle: L.system.memoryWarningOK)
    alert.addButton(withTitle: L.system.memoryWarningDataAndStorage)
    alert.messageText = L.system.memoryWarningHeader
    alert.informativeText = L.system.memoryWarningText(freeSpace == 0 ? L.system.memoryWarningLessThen1GB : L.system.memoryWarningFreeSpace(Int(freeSpace)))
    alert.alertStyle = .critical
    Analytics.shared.screens.showStandalone(.appLowDiskSpace, owner: alert)
    alert.beginSheetModal(for: window, completionHandler: { response in
        Analytics.shared.screens.hideStandalone(owner: alert)
        guard response == .alertSecondButtonReturn, let controller = StorageUsageController(context) else { return }
        context.bindings.rootNavigation().push(controller)
    })
}

public enum StorageUsageLoomImages {
    public static func named(_ presentation: TelegramPresentationTheme, flipRows: @escaping (CGImage) -> CGImage?) -> [String: () -> CGImage?] {
        var images: [String: () -> CGImage?] = [:]
        for (category, id) in StorageUsageCategory.loomIds {
            images["icon.storageUsage.particle." + id] = { StorageUsageResources.particle(for: category) }
            images["icon.storageUsage.check." + id] = { generateChatGroupToggleSelected(foregroundColor: category.color, backgroundColor: .white) }
        }
        let monochrome = presentation.colors.parent.isMonochrome
        let tint: (CGImage) -> CGImage = { monochrome ? monochromeIcon($0) : $0 }
        images["icon.storageUsage.privateChats"] = { flipRows(tint(generateSettingsIcon(TelegramThemeHooks.shared.image(.iconColoredPrivate).precomposed(flipVertical: true)))) }
        images["icon.storageUsage.groups"] = { flipRows(tint(generateSettingsIcon(TelegramThemeHooks.shared.image(.iconColoredGroup).precomposed(flipVertical: true)))) }
        images["icon.storageUsage.channels"] = { flipRows(tint(generateSettingsIcon(TelegramThemeHooks.shared.image(.iconColoredChannel).precomposed(flipVertical: true)))) }
        images["icon.storageUsage.stories"] = { flipRows(tint(generateSettingsIcon(TelegramThemeHooks.shared.image(.iconSettingsNotifyStories).precomposed(flipVertical: true)))) }
        return images.mapValues { make in
            var image: CGImage?
            return {
                if image == nil { image = make() }
                return image
            }
        }
    }
}
