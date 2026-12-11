import AppAnalytics
import AVFoundation
import AudioPlayerCore
import ChatHistoryModel
import ChatModeTypes
import Cocoa
import InAppSettings
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import TelegramTheme
import TelegramUtils

public final class PeerMediaListSearch: PeerMediaSearchable {
    fileprivate let state = Promise<SearchState>(.init(state: .None, request: nil))
    fileprivate let presentation = ValuePromise<MediaSearchState>(ignoreRepeated: true)
    private var current = SearchState(state: .None, request: nil)

    public init() {}

    public var mediaSearchValue: Signal<MediaSearchState, NoError> { presentation.get() }

    public func setSearchValue(_ value: Signal<SearchState, NoError>) {
        state.set(value |> deliverOnMainQueue |> beforeNext { [weak self] in self?.current = $0 })
    }

    public func toggleSearch() {
        setSearchValue(.single(.init(state: current.state == .Focus ? .None : .Focus, request: nil)))
    }
}

enum PeerMediaListLoomLibrary {
    static func make(context: any AccountContextProtocol, peerId: PeerId, threadInfo: ThreadInfo?, tags: MessageTags, chatInteraction: any PeerMediaChatInteraction, search: PeerMediaListSearch, profileTheme: Signal<PeerMediaProfileColors?, NoError>, analyticsContext: AnalyticsContext) -> (libraries: LoomLibraries, images: LoomMediaImages, layers: LoomHostedLayerFactory) {
        let list = PeerMediaListSource(context: context, peerId: peerId, threadInfo: threadInfo, tags: tags, interaction: chatInteraction, search: search)
        let libraries = LoomLibraries([LoomTelegramLibraries.peerMediaList])
        libraries.implementSource("peerMediaList.state") { _, call, update in
            list.subscribe(call: call, profileTheme: profileTheme, analyticsContext: analyticsContext, update: update)
        }
        libraries.implementAction("peerMediaList.page") { args, _ in list.page(args[0].text) }
        libraries.implementAction("peerMediaList.resetScroll") { _, call in
            (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }?.pageScrollToTop(animated: false) { _ in }
        }
        libraries.implementAction("peerMediaList.fetch") { args, _ in list.fetch(args[0].text, automatic: false) }
        libraries.implementAction("peerMediaList.cancel") { args, _ in list.cancel(args[0].text, deleteUnsent: args[1].isTruthy) }
        libraries.implementAction("peerMediaList.preview") { args, call in list.preview(args[0].text, call: call) }
        libraries.implementAction("peerMediaList.startAudio") { args, _ in list.startAudio(args[0].text) }
        libraries.implementAction("peerMediaList.openLink") { args, _ in list.openLink(args[0].text, url: args[1].text, copy: false) }
        libraries.implementAction("peerMediaList.copyLink") { args, _ in list.openLink(args[0].text, url: args[1].text, copy: true) }
        libraries.implementAction("peerMediaList.instant") { args, _ in list.instant(args[0].text) }
        libraries.implementAction("peerMediaList.messageAction") { args, _ in list.messageAction(args[0].text, action: args[1].text) }
        return (libraries, list.presentation.images, { list.videoLayer($0) })
    }
}

private final class PeerMediaListSource {
    let context: any AccountContextProtocol
    let peerId: PeerId
    let threadInfo: ThreadInfo?
    let tags: MessageTags
    let interaction: any PeerMediaChatInteraction
    let search: PeerMediaListSearch
    let presentation: PeerMediaListPresentation

    private let count = ValuePromise<Int>(ignoreRepeated: true)
    private let searchMore = ValuePipe<Void>()
    private var update: ((Value) -> Void)?
    private weak var view: LoomView?
    private var galleryContent: InteractionContentViewProtocol?
    private var data = PeerMediaUpdate()
    private var searchState = SearchState(state: .None, request: nil)
    private var didReadSearch = false
    private var scrollReset = 0
    private var requestedCount = 0
    private var provider = "history"
    private var waitingForHistory = false
    private var rows: [String: Message] = [:]
    private var entries: [PeerMediaSharedEntry] = []
    private var resources: [String: RowResource] = [:]
    private var themeOverride: PeerMediaProfileColors?
    private var presentedTheme = theme
    private var loaded = false
    private var onStage = false
    private var autoScanScheduled = false
    private var publishScheduled = false

    private final class RowResource {
        let resourceId: MediaResourceId
        let observation = MetaDisposable()
        let fetch = MetaDisposable()
        var status: MediaResourceStatus?
        var complete = false
        var needsSave = false
        var videoPath: String?
        var autoRequested = false

        init(_ resourceId: MediaResourceId) { self.resourceId = resourceId }

        deinit {
            observation.dispose()
            fetch.dispose()
        }
    }

    init(context: any AccountContextProtocol, peerId: PeerId, threadInfo: ThreadInfo?, tags: MessageTags, interaction: any PeerMediaChatInteraction, search: PeerMediaListSearch) {
        self.context = context
        self.peerId = peerId
        self.threadInfo = threadInfo
        self.tags = tags
        self.interaction = interaction
        self.search = search
        presentation = PeerMediaListPresentation(context: context, tags: tags)
    }

    private var location: ChatLocationInput {
        if let threadInfo {
            return context.chatLocationInput(for: .thread(threadInfo.message), contextHolder: threadInfo.contextHolder)
        }
        return .peer(peerId: peerId, threadId: nil)
    }

    private var mode: ChatMode {
        threadInfo.map { .thread(mode: .topic(origin: $0.message.effectiveTopId)) } ?? .history
    }

    func subscribe(call: LoomCall, profileTheme: Signal<PeerMediaProfileColors?, NoError>, analyticsContext: AnalyticsContext, update: @escaping (Value) -> Void) -> () -> Void {
        self.update = update
        view = call.origin as? LoomView
        let disposables = DisposableSet()
        if let view, let screen = LoomScreenController.owner(of: view) {
            screen.analyticsContext = analyticsContext
            screen.analyticsScreen = presentation.analytics
            if tags == .voiceOrInstantVideo {
                screen.onScroll = { [weak self] _, _ in self?.scheduleVisibleDownloads() }
                screen.onStateUpdate = { [weak self] in self?.scheduleVisibleDownloads() }
                disposables.add(screen.viewOnStage.start(next: { [weak self] onStage in
                    guard let self else { return }
                    self.onStage = onStage
                    publish()
                    if onStage { scheduleVisibleDownloads() }
                }))
            }
        }
        let selectionMapped: Signal<(Bool, Set<MessageId>?), NoError> = interaction.selectionUpdates
            |> map { (state: PeerMediaChatSelectionState?) -> (Bool, Set<MessageId>?) in
                (state != nil, state?.selectedIds)
            }
        let selectionDistinct: Signal<(Bool, Set<MessageId>?), NoError> = selectionMapped
            |> distinctUntilChanged(isEqual: { (lhs: (Bool, Set<MessageId>?), rhs: (Bool, Set<MessageId>?)) -> Bool in
                lhs.0 == rhs.0 && lhs.1 == rhs.1
            })
        let selection: Signal<(Bool, Set<MessageId>?), NoError> = selectionDistinct |> deliverOnMainQueue
        disposables.add(selection.start(next: { [weak self] _ in self?.schedulePublish() }))
        let themeSignal: Signal<(Appearance, PeerMediaProfileColors?), NoError> = combineLatest(appearanceSignal, profileTheme) |> deliverOnMainQueue
        disposables.add(themeSignal.start(next: { [weak self] appearance, profile in
            guard let self else { return }
            presentedTheme = appearance.presentation
            themeOverride = profile
            publish()
        }))
        let chatLocationInput = location
        let searchStateOnMain: Signal<SearchState, NoError> = search.state.get() |> deliverOnMainQueue
        let updatesMapped: Signal<(PeerMediaUpdate, [PeerMediaSharedEntry]?), NoError> = searchStateOnMain
            |> mapToSignal { [weak self] (state: SearchState) -> Signal<(PeerMediaUpdate, [PeerMediaSharedEntry]?), NoError> in
                guard let self else { return .complete() }
                if didReadSearch, searchState != state {
                    scrollReset += 1
                    waitingForHistory = false
                }
                didReadSearch = true
                searchState = state
                if !state.request.isEmpty {
                    provider = "search"
                    let context = self.context
                    let target: SearchMessagesLocation = .peer(peerId: peerId, fromId: nil, tags: tags, reactions: nil, threadId: threadInfo?.message.threadId, minDate: nil, maxDate: nil)
                    let previous = data.messages
                    let searched: Signal<[Message]?, NoError> = peerMediaSearchMessages(loadMore: searchMore.signal(), request: { cursor in
                        context.engine.messages.searchMessages(location: target, query: state.request, state: cursor)
                    })
                    return searched |> map { (messages: [Message]?) -> (PeerMediaUpdate, [PeerMediaSharedEntry]?) in
                        let updateType: PeerMediaUpdateState = messages == nil ? .loading : .search
                        return (PeerMediaUpdate(messages: messages ?? previous, updateType: updateType, searchState: state, contentSettings: context.contentSettings), nil)
                    }
                }
                provider = "history"
                return history(state, location: chatLocationInput)
            }
        let updates: Signal<(PeerMediaUpdate, [PeerMediaSharedEntry]?), NoError> = updatesMapped |> deliverOnMainQueue
        disposables.add(updates.start(next: { [weak self] value in
            self?.receive(value.0, entries: value.1)
        }))
        requestedCount = max(5, Int((view?.bounds.height ?? 0) / 50) + 5)
        count.set(requestedCount)
        return { [weak self, weak view] in
            if let view, let screen = LoomScreenController.owner(of: view), self?.tags == .voiceOrInstantVideo {
                screen.onScroll = nil
                screen.onStateUpdate = nil
            }
            disposables.dispose()
            guard let self else { return }
            updateCleanup()
        }
    }

    private func updateCleanup() {
        update = nil
        resources.removeAll()
        rows.removeAll()
        entries.removeAll()
        view = nil
        galleryContent = nil
        data = PeerMediaUpdate()
        didReadSearch = false
        waitingForHistory = false
        loaded = false
        onStage = false
    }

    private func history(_ state: SearchState, location: ChatLocationInput) -> Signal<(PeerMediaUpdate, [PeerMediaSharedEntry]?), NoError> {
        let context = self.context
        let peerId = self.peerId
        let tags = self.tags
        let history = count.get() |> mapToSignal { count in
            chatHistoryViewForLocation(.Initial(count: count, scrollPosition: nil), context: context, chatLocation: .peer(peerId), fixedCombinedReadStates: nil, tag: .tag(tags), chatLocationInput: location)
        }
        let timeDifference = context.timeDifference
        return combineLatest(history, automaticDownloadSettings(postbox: context.account.postbox)) |> map { view, settings -> (PeerMediaUpdate, [PeerMediaSharedEntry]?) in
            switch view {
            case .Loading:
                return (PeerMediaUpdate(searchState: state, contentSettings: context.contentSettings), nil)
            case let .HistoryView(view, _, _, _):
                let update = PeerMediaUpdate(messages: view.entries.map(\.message), updateType: .history, laterId: view.laterId, earlierId: view.earlierId, automaticDownload: settings, searchState: state, contentSettings: context.contentSettings)
                return (update, Array(convertEntries(from: update, tags: tags, timeDifference: timeDifference).reversed()))
            }
        }
    }

    private func receive(_ next: PeerMediaUpdate, entries prepared: [PeerMediaSharedEntry]?) {
        let changedSearch = !loaded || self.data.searchState != next.searchState
        loaded = true
        if provider == "history", next.updateType != .loading { waitingForHistory = false }
        if provider == "history", waitingForHistory, next.updateType == .loading { return }
        self.data = next
        entries = prepared ?? Array(convertEntries(from: next, tags: tags, timeDifference: context.timeDifference).reversed())
        rows.removeAll(keepingCapacity: true)
        for entry in entries {
            if let message = entry.message {
                rows[LoomMediaImages.key(message.id)] = message
            }
        }
        observeResources()
        search.presentation.set(MediaSearchState(state: next.searchState, animated: changedSearch, isLoading: next.updateType == .loading))
        publish()
    }

    func page(_ provider: String) {
        guard self.provider == provider, loaded, data.updateType != .loading else { return }
        switch provider {
        case "search":
            searchMore.putNext(())
        case "history":
            guard !waitingForHistory, data.earlierId != nil else { return }
            waitingForHistory = true
            requestedCount += max(1, Int((view?.bounds.height ?? 0) / 50)) * 3
            count.set(requestedCount)
        default:
            break
        }
    }

    private func observeResources() {
        resources = resources.filter { key, resource in rows[key]?.file?.resource.id == resource.resourceId }
        for (key, message) in rows {
            guard let file = message.file, tags != .webPage, resources[key] == nil else { continue }
            let resource = RowResource(file.resource.id)
            resources[key] = resource
            var status = chatMessageFileStatus(context: context, message: message, file: file, approximateSynchronousValue: false)
            if tags == .voiceOrInstantVideo, isUnsent(message) {
                status = combineLatest(status, context.account.pendingMessageManager.pendingMessageStatus(message.id))
                    |> map { status, pending in
                        pending.0.map { .Fetching(isActive: true, progress: $0.progress.progress) } ?? status
                    }
            }
            let data = context.account.postbox.mediaBox.resourceData(file.resource)
            let needsSave = fileNeedsManualSave(file, postbox: context.account.postbox)
            resource.observation.set((combineLatest(status, data, needsSave) |> deliverOnMainQueue).start(next: { [weak self, weak resource] status, data, needsSave in
                guard let self, let resource else { return }
                resource.status = status
                resource.complete = data.complete
                resource.needsSave = needsSave
                resource.videoPath = file.isInstantVideo && data.complete ? data.storagePath : nil
                schedulePublish()
            }))
        }
    }

    private func scheduleVisibleDownloads() {
        guard !autoScanScheduled else { return }
        autoScanScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            autoScanScheduled = false
            guard onStage, let view, view.window != nil, let scroll = view.firstScroll() else { return }
            let viewport = view.rect(of: scroll)
            scroll.forEachDescendant { element in
                let key = element.style.id
                guard let message = self.rows[key], let resource = self.resources[key], !resource.autoRequested,
                      view.rect(of: element).intersects(viewport), self.data.automaticDownload.isDownloable(message) else { return }
                resource.autoRequested = true
                self.fetch(key, automatic: true)
            }
        }
    }

    func videoLayer(_ element: Element) -> LoomHostedLayer? {
        let name = element.style.image
        let prefix = "peerMediaVideo:"
        guard name.hasPrefix(prefix), let path = resources[String(name.dropFirst(prefix.count))]?.videoPath else { return nil }
        return PeerMediaInstantVideoLayer(path: path)
    }

    private func schedulePublish() {
        guard !publishScheduled else { return }
        publishScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            publishScheduled = false
            publish()
        }
    }

    private func publish() {
        guard loaded else { return }
        update?(presentation.record(
            entries: entries,
            status: { self.resources[$0]?.status },
            complete: { self.resources[$0]?.complete == true },
            needsSave: { self.resources[$0]?.needsSave == true },
            hasVideo: { self.resources[$0]?.videoPath != nil },
            onStage: onStage,
            interface: interaction,
            theme: presentedTheme,
            profile: themeOverride,
            ready: loaded,
            loading: data.updateType == .loading,
            provider: provider,
            scrollReset: scrollReset
        ))
    }

    private func isUnsent(_ message: Message) -> Bool {
        message.flags.contains(.Unsent) && !message.flags.contains(.Failed)
    }

    func fetch(_ key: String, automatic: Bool) {
        guard (tags == .file || tags == .voiceOrInstantVideo),
              let message = rows[key], let file = message.file, let resource = resources[key] else { return }
        if !automatic {
            guard case .Remote? = resource.status, !interaction.presentation.isSelecting else { return }
        }
        resource.fetch.set(messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: .init(message), file: file, userInitiated: tags == .file && !automatic).start())
    }

    func cancel(_ key: String, deleteUnsent: Bool) {
        guard !interaction.presentation.isSelecting, let message = rows[key], let file = message.file,
              let resource = resources[key], let status = resource.status else { return }
        switch status {
        case .Fetching, .Paused:
            if deleteUnsent, isUnsent(message) {
                let engine = context.engine.messages
                _ = context.account.postbox.transaction { transaction -> Void in
                    engine.deleteMessages(transaction: transaction, ids: [message.id])
                }.start()
            }
            resource.fetch.set(nil)
            messageMediaFileCancelInteractiveFetch(context: context, messageId: message.id, file: file)
        default:
            break
        }
    }

    func preview(_ key: String, call: LoomCall) {
        guard !interaction.presentation.isSelecting, resources[key]?.status == .Local,
              let message = rows[key], let file = message.file else { return }
        let controller = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
        let content = controller?.interactionContent { stableId in
            if let id = stableId.base as? ChatHistoryEntryId, case let .message(message) = id {
                return "thumb_" + LoomMediaImages.key(message.id)
            }
            if let id = stableId.base as? PeerMediaSharedEntryStableId, case let .messageId(messageId) = id {
                return "thumb_" + LoomMediaImages.key(messageId)
            }
            return nil
        }
        galleryContent = content
        if file.isGraphicFile, lockdownFileRule(file) == .allow {
            let parameters = PeerMediaUIHooks.shared.makeFileGalleryParameters(file, { [weak self] message in
                self?.focus(message.id, gallery: true, scroll: false)
            }, { [weak self] message in
                self?.focus(message.id, gallery: true)
            })
            PeerMediaUIHooks.shared.showChatGallery(context, message, content, parameters, .history, false, mode,
                            threadInfo.map { .thread($0.message) } ?? interaction.chatLocation, threadInfo?.contextHolder ?? .init(value: nil), interaction.presentation.cachedData)
        } else {
            PeerMediaUIHooks.shared.showQuickLook(context, file, message.chatStableId, content)
        }
    }

    func startAudio(_ key: String) {
        guard !interaction.presentation.isSelecting, let message = rows[key], let file = message.file else { return }
        let controller: APController
        if file.isMusic {
            controller = APChatMusicController(context: context, chatLocationInput: location, mode: mode, index: MessageIndex(message), baseRate: FastSettings.playingMusicRate, messages: [])
        } else {
            controller = APChatVoiceController(context: context, chatLocationInput: location, mode: mode, index: MessageIndex(message), baseRate: FastSettings.playingRate, volume: FastSettings.volumeRate)
        }
        interaction.inlineAudioPlayer(controller)
        controller.start()
    }

    func openLink(_ key: String, url: String, copy: Bool) {
        guard let message = rows[key] else { return }
        if copy {
            if presentation.links(message).contains(url) { copyToClipboard(url) }
        } else if !interaction.presentation.isSelecting {
            if presentation.links(message).contains(url) {
                PeerMediaUIHooks.shared.executeLink(presentation.chatLink(url, interface: interaction).raw)
            } else if let link = presentation.previewLink(url, message: message, interface: interaction) {
                PeerMediaUIHooks.shared.executeLink(link)
            }
        }
    }

    func instant(_ key: String) {
        guard !interaction.presentation.isSelecting, let message = rows[key], presentation.hasInstantPage(message),
              let webpage = message.anyMedia as? TelegramMediaWebpage, let url = webpage.content.url else { return }
        AppActions.perform(.featureOpenInstantView, context, (url, webpage))
    }

    func messageAction(_ key: String, action: String) {
        guard let message = rows[key] else { return }
        switch action {
        case "save", "finder", "saveToFolder":
            guard !presentation.copyProtected(message, interface: interaction), let file = message.anyMedia as? TelegramMediaFile else { return }
            if action == "save" { saveAs(file, context: context, message: message) }
            else if resources[key]?.complete != true { return }
            else if action == "saveToFolder" { saveToDownloadFolder(file, messageId: message.id, account: context.account, window: context.window) }
            else { showInFinder(file, account: context.account) }
        case "select":
            interaction.toggleSelectedMessage(message.id)
        case "forward":
            if canForwardMessage(message, chatInteraction: interaction) { interaction.forwardMessages([message]) }
        case "goto":
            focus(message.id, gallery: false)
        case "delete":
            if canDeleteMessage(message, account: context.account, chatLocation: interaction.chatLocation, mode: .history), !isRichSharedMediaItem(message) {
                interaction.deleteMessages([message.id])
            }
        default:
            break
        }
    }

    private func focus(_ id: MessageId, gallery: Bool, scroll: Bool = true) {
        let state: TableScrollState = scroll ? .center(id: 0, innerId: nil, animated: false, focus: .init(focus: gallery), inset: 0) : .none(nil)
        interaction.focusMessageId(id, state: state)
    }
}


private final class PeerMediaInstantVideoLayer: LoomHostedLayer {
    let layer: CALayer = AVPlayerLayer()
    private let player = AVQueuePlayer()
    private let looper: AVPlayerLooper
    private weak var host: LoomView?
    private weak var element: Element?
    private weak var observedWindow: NSWindow?
    private var windowObservers: [NSObjectProtocol] = []

    init(path: String) {
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: URL(fileURLWithPath: path)))
        player.isMuted = true
        if let playerLayer = layer as? AVPlayerLayer {
            playerLayer.player = player
            playerLayer.videoGravity = .resizeAspectFill
        }
        layer.cornerRadius = 20
        layer.masksToBounds = true
    }

    func hosted(in view: NSView?) {
        host = view as? LoomView
        updateWindowObservers()
        refresh()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        self.element = element
        updateWindowObservers()
        refresh()
    }

    private func updateWindowObservers() {
        let window = host?.window
        guard window !== observedWindow else { return }
        removeObservers()
        observedWindow = window
        guard let window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in
                self?.refresh()
            })
        }
    }

    private func refresh() {
        guard let host, host.window?.isKeyWindow == true, let element, let scroll = host.firstScroll(),
              host.rect(of: element).intersects(host.rect(of: scroll)) else {
            player.pause()
            return
        }
        if player.rate == 0 { player.play() }
    }

    private func removeObservers() {
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        windowObservers.removeAll()
    }

    deinit {
        removeObservers()
        player.pause()
    }
}
