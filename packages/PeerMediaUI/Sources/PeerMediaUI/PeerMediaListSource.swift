import FeatureNavigation
import AppAnalytics
import ChatCore
import TelegramMedia
import ChatHistoryModel
import ChatModeTypes
import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import SharedMediaRows
import SwiftSignalKit
import FoundationUtils; import Colors
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

func sharedMediaSensitivity(_ context: any AccountContextProtocol, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
    guard let settings = (context as? any LoomAppDataAccountProviding)?.mediaContentSettings.get() else { return {} }
    return (settings |> deliverOnMainQueue).start(next: {
        emit(LoomAppDataUpdate(["enabled": .bool($0.sensitiveContentEnabled), "canAdjust": .bool($0.canAdjustSensitiveContent)]))
    }).dispose
}
struct PeerMediaRowResourceState: Equatable {
    var status: EngineMediaResourceStatus?
    var complete = false
    var videoPath: String?

    mutating func apply(status: EngineMediaResourceStatus, complete: Bool, videoPath: String?) -> Bool {
        let next = PeerMediaRowResourceState(status: status, complete: complete, videoPath: videoPath)
        guard self != next else { return false }
        self = next
        return true
    }
}

final class PeerMediaListSource: PeerMediaScope, LoomPageBackend {
    private lazy var presentation = PeerMediaListPresentation(context: context, tags: tags, images: images)

    func configuration() -> LoomScreenConfiguration {
        configuration(layers: videoLayer, publish: publishAction)
    }

    static func shouldPublishHistory(_ view: EngineRawMessageHistoryView) -> Bool {
        !view.isLoading || !view.entries.isEmpty
    }

    private func publishAction(_ action: String, _ key: String, _ fields: LoomRecord) {
        switch action {
        case "preview": preview(key)
        case "startAudio": startAudio(key)
        case "openLink": if let url = fields["url"]?.asString { openLink(key, url: url) }
        case "instant": instant(key)
        case "messageAction": if let choice = fields["choice"]?.asString { messageAction(key, action: choice) }
        default: break
        }
    }

    private let count = ValuePromise<Int>(ignoreRepeated: true)
    private var data = PeerMediaUpdate()
    private var requestedCount = 0
    private var waitingForHistory = false
    private var items: [EngineRawMessage] = []
    private var resources: [String: RowResource] = [:]
    private var themeOverride: ProfileColors?
    private var presentedTheme = theme
    private var loaded = false
    private var onStage = false
    private var autoScanScheduled = false
    private var publishScheduled = false

    private final class RowResource {
        let resourceId: String
        let observation = MetaDisposable()
        let fetch = MetaDisposable()
        var state = PeerMediaRowResourceState()
        var autoRequested = false

        init(_ resourceId: String) { self.resourceId = resourceId }

        deinit {
            observation.dispose()
            fetch.dispose()
        }
    }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case .sharedMedia = read.fields else { return nil }
        return subscribe { emit(LoomAppDataUpdate($0)) }
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case .pageSharedMedia(_, let provider):
            page(provider)
            return true
        case .fetchSharedMedia(_, let item):
            fetch(item, automatic: false)
            return true
        case .cancelSharedMedia(_, let item, let delete):
            cancel(item, deleteUnsent: delete)
            return true
        default:
            return false
        }
    }

    private var mode: ChatMode { PeerMediaHistorySupport.chatMode(threadInfo: threadInfo) }
    private var provider: String { searchState.request.isEmpty ? "history" : "search" }

    private func subscribe(update: @escaping (Value) -> Void) -> () -> Void {
        let detach = attach(update)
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
        disposables.add((chatInteraction.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] _ in self?.schedulePublish() }))
        disposables.add((combineLatest(appearanceSignal, profileTheme) |> deliverOnMainQueue).start(next: { [weak self] appearance, profile in
            guard let self else { return }
            presentedTheme = appearance.presentation
            themeOverride = profile
            publish()
        }))
        let chatLocationInput = self.chatLocationInput
        let updates: Signal<(PeerMediaUpdate, PeerMediaListBatch?), NoError> = (page.search.get() |> deliverOnMainQueue)
            |> mapToSignal { [weak self] state in
                guard let self else { return .complete() }
                if searchState != state { waitingForHistory = false }
                searchState = state
                if !state.request.isEmpty {
                    let context = self.context
                    return searchMessages(state.request, photos: false) |> map { messages in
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
            detach()
            disposables.dispose()
            self?.updateCleanup()
        }
    }

    private func updateCleanup() {
        update = nil
        resources.removeAll()
        indexed.removeAll()
        items.removeAll()
        view = nil
        galleryContent = nil
        data = PeerMediaUpdate()
        waitingForHistory = false
        loaded = false
        onStage = false
    }

    private func history(_ state: SearchState, location: EngineChatLocationInput) -> Signal<(PeerMediaUpdate, PeerMediaListBatch?), NoError> {
        let context = self.context
        let peerId = self.peerId
        let tags = self.tags
        let history = count.get() |> mapToSignal { count in
            chatHistoryViewForLocation(.Initial(count: count, scrollPosition: nil), context: context, chatLocation: .peer(peerId), fixedCombinedReadStates: nil, tag: .tag(tags), chatLocationInput: location)
        }
        let timeDifference = context.timeDifference
        return combineLatest(history, context.engine.mediaDownloadSettings())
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
        page.measure(view, messages: indexed)
        self.data = next
        let batch = prepared ?? PeerMediaListBatch(next, tags: tags, timeDifference: context.timeDifference)
        items = batch.items
        indexed = batch.messages
        view?.set("mediaIndex", batch.index)
        observeResources()
        page.publish(MediaSearchState(state: next.searchState, animated: changedSearch, isLoading: next.updateType == .loading))
        publish()
    }

    func page(_ provider: String) {
        if provider == "history", requestedCount == 0 {
            requestedCount = batch
            count.set(requestedCount)
            return
        }
        guard self.provider == provider, loaded, data.updateType != .loading else { return }
        switch provider {
        case "search":
            searchLoadMore.putNext(())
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
        resources = resources.filter { key, resource in indexed[key]?.file?.resource.id.stringRepresentation == resource.resourceId }
        for (key, message) in indexed {
            guard let file = message.file, tags != .webPage, resources[key] == nil else { continue }
            let resource = RowResource(file.resource.id.stringRepresentation)
            resources[key] = resource
            let status = chatMessageFileStatus(context: context, messageId: message.id, file: file)
            let data = context.engine.observeSharedMedia(message.id, file.resource.id, tags == .voiceOrInstantVideo && isUnsent(message.flags), status)
            resource.observation.set((data |> deliverOnMainQueue).start(next: { [weak self, weak resource] status, complete, path in
                guard let self, let resource else { return }
                let videoPath = file.isInstantVideo && complete && !message.containsSecretMedia ? path : nil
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
                guard let message = self.indexed[key], let resource = self.resources[key], !resource.autoRequested,
                      view.rect(of: element).intersects(viewport), self.data.automaticDownload.isDownloable(message) else { return }
                resource.autoRequested = true
                self.fetch(key, automatic: true)
            }
        }
    }

    static func instantVideoTarget(_ image: String, rows: [String: EngineRawMessage], hasVideo: (String) -> Bool) -> (key: String, message: EngineRawMessage, file: TelegramMediaFile)? {
        let prefix = "peerMediaVideo:"
        guard image.hasPrefix(prefix) else { return nil }
        let key = String(image.dropFirst(prefix.count))
        guard hasVideo(key), let message = rows[key], let file = message.file, file.isInstantVideo else { return nil }
        return (key, message, file)
    }

    func videoLayer(_ element: any LoomMediaSlot) -> LoomHostedLayer? {
        guard let target = Self.instantVideoTarget(element.image, rows: indexed, hasVideo: { resources[$0]?.state.videoPath != nil }) else { return nil }
        return GifPreviewPlaybackLayer(account: context.account, reference: .message(message: MessageReference(target.message), media: target.file), playbackVisibleAncestorID: target.key)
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
        update?(presentation.record(messages: items, resource: { self.resources[$0]?.state }, onStage: onStage,
            interface: chatInteraction, theme: presentedTheme, profile: themeOverride, ready: loaded,
            loading: data.updateType == .loading, provider: provider, search: searchState))
    }

    private func isUnsent(_ flags: EngineMessage.Flags) -> Bool {
        flags.contains(.Unsent) && !flags.contains(.Failed)
    }

    func fetch(_ key: String, automatic: Bool) {
        guard (tags == .file || tags == .voiceOrInstantVideo),
              let message = indexed[key], let file = message.file, let resource = resources[key] else { return }
        if !automatic {
            guard case .Remote? = resource.state.status, !chatInteraction.presentation.isSelecting else { return }
        }
        resource.fetch.set(messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: .init(message), file: file, userInitiated: tags == .file && !automatic).start())
    }

    func cancel(_ key: String, deleteUnsent: Bool) {
        guard !chatInteraction.presentation.isSelecting, let message = indexed[key], let file = message.file,
              let resource = resources[key], let status = resource.state.status else { return }
        switch status {
        case .Fetching, .Paused:
            if deleteUnsent, isUnsent(message.flags) {
                context.engine.discardUnsentMedia(message.id)
            }
            resource.fetch.set(nil)
            messageMediaFileCancelInteractiveFetch(context: context, messageId: message.id, file: file)
        default:
            break
        }
    }

    func preview(_ key: String) {
        guard !chatInteraction.presentation.isSelecting, resources[key]?.state.status == .Local,
              let message = indexed[key], let file = message.file else { return }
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
            context.openGallery(.message(message, type: .history, mode: mode, location: threadInfo.map { .thread($0.message) } ?? chatInteraction.chatLocation,
                                         holder: threadInfo?.contextHolder, cachedData: chatInteraction.presentation.cachedData), from: content, interactions: GalleryMessageInteractions { [weak self] message in
                self?.focus(message.id, gallery: true)
            })
        } else {
            context.openGallery(.file(file, message), from: content)
        }
    }

    func startAudio(_ key: String) {
        guard !chatInteraction.presentation.isSelecting, let message = indexed[key], let file = message.file else { return }
        if message.containsSecretMedia, !message.id.peerId.isSecretChat { return focus(message.id, gallery: false) }
        let controller: APController = file.isMusic
            ? APChatMusicController(context: context, chatLocationInput: chatLocationInput, isScheduled: mode == .scheduled, index: EngineMessage.Index(message), baseRate: FastSettings.playingMusicRate, volume: FastSettings.volumeRate, messages: [])
            : APChatController(context: context, chatLocationInput: chatLocationInput, isScheduled: mode == .scheduled, index: EngineMessage.Index(message), baseRate: FastSettings.playingRate, volume: FastSettings.volumeRate, voice: true)
        chatInteraction.inlineAudioPlayer(controller)
        controller.start()
    }

    func openLink(_ key: String, url: String) {
        guard !chatInteraction.presentation.isSelecting, let message = indexed[key] else { return }
        if SharedMediaRow.links(message.shownText).contains(where: { $0.url == url }) {
            presentation.chatLink(url, interface: chatInteraction).open()
        } else {
            presentation.previewLink(url, webpage: message.anyMedia as? TelegramMediaWebpage, interface: chatInteraction)?.open()
        }
    }

    func instant(_ key: String) {
        guard !chatInteraction.presentation.isSelecting, let message = indexed[key],
              let webpage = message.anyMedia as? TelegramMediaWebpage, SharedMediaRow.hasInstantPage(webpage), let url = webpage.content.url else { return }
        AppActions.perform(.featureOpenInstantView, context, (url, webpage, nil))
    }

    func messageAction(_ key: String, action: String) {
        guard let message = indexed[key] else { return }
        switch action {
        case "save", "finder":
            guard !PeerMediaListPresentation.copyProtected(message, cachedData: chatInteraction.presentation.cachedData), let file = message.anyMedia as? TelegramMediaFile else { return }
            if action == "save" { saveAs(file, context: context, message: message) }
            else if resources[key]?.state.complete == true { showInFinder(file, account: context.account) }
        case "select":
            chatInteraction.update { $0.withToggledSelectedMessage(message.id) }
        case "forward":
            if canForwardMessage(message, chatInteraction: chatInteraction) { chatInteraction.forwardMessages([message]) }
        case "goto":
            focus(message.id, gallery: false)
        case "delete":
            if canDeleteMessage(message, account: context.account, chatLocation: chatInteraction.chatLocation, mode: .history), !isRichSharedMediaItem(message) {
                chatInteraction.deleteMessages([message.id], nil)
            }
        default:
            break
        }
    }

    private func focus(_ id: EngineMessage.Id, gallery: Bool) {
        chatInteraction.focusMessageId(nil, .init(messageId: id, string: nil), .center(id: 0, innerId: nil, animated: false, focus: .init(focus: gallery), inset: 0))
    }
}
