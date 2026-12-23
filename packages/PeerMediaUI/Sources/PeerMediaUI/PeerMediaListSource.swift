import AppAnalytics; import PlatformServices
import AVFoundation
import TelegramMedia
import ChatHistoryModel
import ChatModeTypes
import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import FoundationUtils; import Colors
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

public final class PeerMediaListSearch: PeerMediaSearchBase {}

func listTab(_ context: any AccountContextProtocol, _ peerId: PeerId, _ threadInfo: ThreadInfo?, _ tags: MessageTags, _ chatInteraction: any PeerMediaChatInteraction, _ profileTheme: Signal<PeerMediaProfileColors?, NoError>, _ analyticsContext: AnalyticsContext) -> LoomScreenConfiguration? {
    let search = PeerMediaListSearch()
    let list = PeerMediaListSource(context: context, peerId: peerId, threadInfo: threadInfo, tags: tags, interaction: chatInteraction, search: search)
    let state = Signal<Value, NoError> { [weak list] subscriber in
        guard let list else { return EmptyDisposable }
        return ActionDisposable(action: list.subscribe(profileTheme: profileTheme, analyticsContext: analyticsContext, update: subscriber.putNext))
    }
    let input = PeerMediaInput(state: state, page: { [weak list] in list?.page($0) },
        fetch: { [weak list] in list?.fetch($0, automatic: false) }, cancel: { [weak list] in list?.cancel($0, deleteUnsent: $1) }, save: nil)
    guard let source = PeerMediaUIHooks.shared.sharedMedia?(context, input) else { return nil }
    list.source = source
    return LoomScreenConfiguration(state: ["session": .string(source.key)], layers: list.videoLayer, images: list.presentation.images, onClose: source.close, configure: {
        guard let screen = $0 as? LoomScreenController else { return }
        screen.isEmbeddedPage = true
        screen.scrollElasticity = .none
        _ = screen.hostObject("peermedia.search") { search }
        list.screen = screen
        screen.onPublish = list.publishAction
    })
}

struct PeerMediaRowResourceState: Equatable {
    var status: MediaResourceStatus?
    var complete = false
    var videoPath: String?

    mutating func apply(status: MediaResourceStatus, complete: Bool, videoPath: String?) -> Bool {
        let next = PeerMediaRowResourceState(status: status, complete: complete, videoPath: videoPath)
        guard self != next else { return false }
        self = next
        return true
    }
}

final class PeerMediaListSource {
    weak var screen: LoomScreenController?
    var source: PeerMediaData?

    static func shouldPublishHistory(_ view: MessageHistoryView) -> Bool {
        !view.isLoading || !view.entries.isEmpty
    }

    func publishAction(_ value: Value) {
        guard case let .record(fields) = value, let action = fields["action"]?.asString else { return }
        let key = fields["id"]?.text ?? ""
        switch action {
        case "preview": preview(key)
        case "startAudio": startAudio(key)
        case "openLink": if let url = fields["url"]?.asString { openLink(key, url: url) }
        case "instant": instant(key)
        case "messageAction": if let choice = fields["choice"]?.asString { messageAction(key, action: choice) }
        default: break
        }
    }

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
    private var requestedCount = 0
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
        var state = PeerMediaRowResourceState()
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

    private var location: ChatLocationInput { PeerMediaHistorySupport.chatLocationInput(context: context, peerId: peerId, threadInfo: threadInfo) }
    private var mode: ChatMode { PeerMediaHistorySupport.chatMode(threadInfo: threadInfo) }
    private var provider: String { searchState.request.isEmpty ? "history" : "search" }

    func subscribe(profileTheme: Signal<PeerMediaProfileColors?, NoError>, analyticsContext: AnalyticsContext, update: @escaping (Value) -> Void) -> () -> Void {
        self.update = update
        view = screen?.loomView
        let previousSizeChange = view?.onFrameSizeChange
        view?.onFrameSizeChange = { [weak self] previous, current in
            if let self, previous.width != current.width { search.measure(view, messages: rows) }
            previousSizeChange?(previous, current)
        }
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
        disposables.add((interaction.selectionUpdates |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] _ in self?.schedulePublish() }))
        disposables.add((combineLatest(appearanceSignal, profileTheme) |> deliverOnMainQueue).start(next: { [weak self] appearance, profile in
            guard let self else { return }
            presentedTheme = appearance.presentation
            themeOverride = profile
            publish()
        }))
        let chatLocationInput = location
        let updates: Signal<(PeerMediaUpdate, PeerMediaListBatch?), NoError> = (search.search.get() |> deliverOnMainQueue)
            |> mapToSignal { [weak self] state in
                guard let self else { return .complete() }
                if searchState != state { waitingForHistory = false }
                searchState = state
                if !state.request.isEmpty {
                    let context = self.context
                    let target: SearchMessagesLocation = .peer(peerId: peerId, fromId: nil, tags: tags, reactions: nil, threadId: threadInfo?.message.threadId, minDate: nil, maxDate: nil)
                    return PeerMediaUIHooks.shared.searchMedia(context, target, state.request, searchMore.signal(), 0) |> deliverOnMainQueue |> map { messages in
                        (PeerMediaUpdate(messages: messages ?? [], updateType: messages == nil ? .loading : .search, searchState: state, contentSettings: context.contentSettings), nil)
                    }
                }
                return history(state, location: chatLocationInput) |> deliverOnMainQueue
            }
        disposables.add(updates.start(next: { [weak self] in self?.receive($0.0, batch: $0.1) }))
        return { [weak self, weak view] in
            if let view, let screen = LoomScreenController.owner(of: view), self?.tags == .voiceOrInstantVideo {
                screen.onScroll = nil
                screen.onStateUpdate = nil
            }
            view?.onFrameSizeChange = previousSizeChange
            disposables.dispose()
            self?.updateCleanup()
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
        waitingForHistory = false
        loaded = false
        onStage = false
    }

    private func history(_ state: SearchState, location: ChatLocationInput) -> Signal<(PeerMediaUpdate, PeerMediaListBatch?), NoError> {
        let context = self.context
        let peerId = self.peerId
        let tags = self.tags
        let history = count.get() |> mapToSignal { count in
            chatHistoryViewForLocation(.Initial(count: count, scrollPosition: nil), context: context, chatLocation: .peer(peerId), fixedCombinedReadStates: nil, tag: .tag(tags), chatLocationInput: location)
        }
        let timeDifference = context.timeDifference
        guard let source else { return .complete() }
        return combineLatest(history, source.settings)
        |> filter { update, _ in
            guard case let .HistoryView(view, _, _, _) = update else { return true }
            return PeerMediaListSource.shouldPublishHistory(view)
        }
        |> map { view, settings -> (PeerMediaUpdate, PeerMediaListBatch?) in
            switch view {
            case .Loading:
                return (PeerMediaUpdate(searchState: state, contentSettings: context.contentSettings), nil)
            case let .HistoryView(view, _, _, _):
                let update = PeerMediaUpdate(messages: view.entries.map(\.message), updateType: .history, earlierId: view.earlierId, automaticDownload: settings, searchState: state, contentSettings: context.contentSettings)
                return (update, PeerMediaListBatch(update, tags: tags, timeDifference: timeDifference))
            }
        }
    }

    private func receive(_ next: PeerMediaUpdate, batch prepared: PeerMediaListBatch?) {
        let changedSearch = !loaded || self.data.searchState != next.searchState
        loaded = true
        if provider == "history", next.updateType != .loading { waitingForHistory = false }
        if provider == "history", waitingForHistory, next.updateType == .loading { return }
        search.measure(view, messages: rows)
        self.data = next
        let batch = prepared ?? PeerMediaListBatch(next, tags: tags, timeDifference: context.timeDifference)
        entries = batch.entries
        rows = batch.messages
        view?.runtime.set("mediaIndex", batch.index)
        observeResources()
        search.publish(MediaSearchState(state: next.searchState, animated: changedSearch, isLoading: next.updateType == .loading))
        publish()
    }

    func page(_ provider: String) {
        let batch = max(1, view?.runtime.value(of: "batch")?.asInt ?? 1)
        if provider == "history", requestedCount == 0 {
            requestedCount = batch
            count.set(requestedCount)
            return
        }
        guard self.provider == provider, loaded, data.updateType != .loading else { return }
        switch provider {
        case "search":
            searchMore.putNext(())
        case "history":
            guard !waitingForHistory, data.earlierId != nil else { return }
            waitingForHistory = true
            requestedCount += batch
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
            guard let source else { return }
            let status = chatMessageFileStatus(context: context, message: message, file: file, approximateSynchronousValue: false)
            let data = source.observe(message.id, file.resource.id, tags == .voiceOrInstantVideo && isUnsent(message), status)
            resource.observation.set((data |> deliverOnMainQueue).start(next: { [weak self, weak resource] status, complete, path in
                guard let self, let resource else { return }
                let videoPath = file.isInstantVideo && complete ? path : nil
                if resource.state.apply(status: status, complete: complete, videoPath: videoPath) { schedulePublish() }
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
        let prefix = "peerMediaVideo:"
        guard element.style.image.hasPrefix(prefix), let path = resources[String(element.style.image.dropFirst(prefix.count))]?.state.videoPath else { return nil }
        return PeerMediaInstantVideoLayer(path: path, host: view)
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
            status: { self.resources[$0]?.state.status },
            complete: { self.resources[$0]?.state.complete == true },
            hasVideo: { self.resources[$0]?.state.videoPath != nil },
            onStage: onStage,
            interface: interaction,
            theme: presentedTheme,
            profile: themeOverride,
            ready: loaded,
            loading: data.updateType == .loading,
            provider: provider,
            search: searchState
        ))
    }

    private func isUnsent(_ message: Message) -> Bool {
        message.flags.contains(.Unsent) && !message.flags.contains(.Failed)
    }

    func fetch(_ key: String, automatic: Bool) {
        guard (tags == .file || tags == .voiceOrInstantVideo),
              let message = rows[key], let file = message.file, let resource = resources[key] else { return }
        if !automatic {
            guard case .Remote? = resource.state.status, !interaction.presentation.isSelecting else { return }
        }
        resource.fetch.set(messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: .init(message), file: file, userInitiated: tags == .file && !automatic).start())
    }

    func cancel(_ key: String, deleteUnsent: Bool) {
        guard !interaction.presentation.isSelecting, let message = rows[key], let file = message.file,
              let resource = resources[key], let status = resource.state.status else { return }
        switch status {
        case .Fetching, .Paused:
            if deleteUnsent, isUnsent(message) {
                source?.discard(message.id)
            }
            resource.fetch.set(nil)
            messageMediaFileCancelInteractiveFetch(context: context, messageId: message.id, file: file)
        default:
            break
        }
    }

    func preview(_ key: String) {
        guard !interaction.presentation.isSelecting, resources[key]?.state.status == .Local,
              let message = rows[key], let file = message.file else { return }
        let content = screen?.interactionContent { stableId in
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
        let controller: APController = file.isMusic
            ? APChatMusicController(context: context, chatLocationInput: location, isScheduled: mode == .scheduled, index: MessageIndex(message), baseRate: FastSettings.playingMusicRate, messages: [])
            : APChatVoiceController(context: context, chatLocationInput: location, isScheduled: mode == .scheduled, index: MessageIndex(message), baseRate: FastSettings.playingRate, volume: FastSettings.volumeRate)
        interaction.inlineAudioPlayer(controller)
        controller.start()
    }

    func openLink(_ key: String, url: String) {
        guard let message = rows[key] else { return }
        if !interaction.presentation.isSelecting {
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
        case "save", "finder":
            guard !presentation.copyProtected(message, interface: interaction), let file = message.anyMedia as? TelegramMediaFile else { return }
            if action == "save" { saveAs(file, context: context, message: message) }
            else if resources[key]?.state.complete == true { showInFinder(file, account: context.account) }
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
        let state: TableScrollState = scroll ? .center(id: 0, innerId: nil, animated: false, focus: .init(focus: gallery), inset: 0) : .none(liveUpdate: false)
        interaction.focusMessageId(id, state: state)
    }
}

final class PeerMediaInstantVideoLayer: LoomHostedLayer {
    let layer = LoomLayerHostSlot(plane: .content, name: "peerMediaInstantVideo").layer
    private let playerLayer = AVPlayerLayer()
    var playsMedia: Bool { true }
    private let player = AVQueuePlayer()
    private let looper: AVPlayerLooper
    private weak var host: LoomView?
    private weak var element: Element?
    private weak var observedWindow: PlatformWindow?
    private var windowObservers: [NSObjectProtocol] = []
    private var playable = true
    private(set) var isPlayingRequested = false

    init(path: String, host: LoomView? = nil) {
        self.host = host
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: URL(fileURLWithPath: path)))
        player.isMuted = true
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspectFill
        layer.cornerRadius = 20
        layer.masksToBounds = true
        layer.addSublayer(playerLayer)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        if playerLayer.frame.size != size { playerLayer.frame = CGRect(origin: .zero, size: size) }
        self.element = element
        updateWindowObservers()
        refresh()
    }

    func setPlayable(_ playable: Bool) {
        guard self.playable != playable else { return }
        self.playable = playable
        refresh()
    }

    private func updateWindowObservers() {
        let window = host?.window
        guard window !== observedWindow else { return }
        removeObservers()
        observedWindow = window
        guard let window else { return }
        for name in [Platform.current.application.notification(.windowDidBecomeKey), Platform.current.application.notification(.windowDidResignKey)] {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in
                self?.refresh()
            })
        }
    }

    private func refresh() {
        guard playable, let host, host.window?.isKeyWindow == true, let element, let scroll = host.firstScroll(),
              host.rect(of: element).intersects(host.rect(of: scroll)) else {
            isPlayingRequested = false
            player.pause()
            return
        }
        isPlayingRequested = true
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
