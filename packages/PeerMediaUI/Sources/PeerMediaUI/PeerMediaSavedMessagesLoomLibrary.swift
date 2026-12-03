import AppAnalytics
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public enum PeerMediaSavedMessagesLoomLibrary {

    static func make<Context: AccountContextProtocol>(
        context: Context,
        peerId: PeerId,
        isEmbeddedInProfile: Bool,
        profileTheme: Signal<PeerMediaProfileColors?, NoError>,
        analyticsContext: AnalyticsContext?
    ) -> (libraries: LoomLibraries, media: LoomNativeControlFactory, measure: LoomNativeControlMeasure, hostTextRegistry: LoomHostText?) {
        let history = SavedMessagesHistory(context: context, peerId: peerId, isEmbeddedInProfile: isEmbeddedInProfile, profileTheme: profileTheme, analyticsContext: analyticsContext)
        let libraries = LoomLibraries([LoomTelegramLibraries.peerMediaSavedMessages])
        libraries.implementSource("peerMediaSavedMessages.state") { _, call, update in
            history.subscribe(call, update: update)
        }
        libraries.implementAction("peerMediaSavedMessages.search") { args, _ in
            history.search(args[0].text)
        }
        libraries.implementAction("peerMediaSavedMessages.page") { args, _ in
            guard let direction = PeerMediaHistoryDirection(rawValue: args[0].text) else { return }
            history.schedulePage(direction)
        }
        libraries.implementAction("peerMediaSavedMessages.vote") { args, call in
            guard let row = args[0].asInt, let options = PeerMediaHistorySupport.decodePollOptions(args[1]) else { return }
            history.vote(row: row, options: options, submit: args[2].isTruthy, call: call)
        }
        libraries.implementAction("peerMediaSavedMessages.closePoll") { args, _ in
            if let row = args[0].asInt { history.closePoll(row: row) }
        }
        libraries.implementAction("peerMediaSavedMessages.revealMedia") { args, _ in
            if let row = args[0].asInt { history.revealMedia(row: row, message: args[1].text) }
        }
        let merged = history.rows.drawnLibraries.map { libraries.merged(with: $0) } ?? libraries
        return (merged, history.rows.media, history.rows.measure, history.rows.hostTextRegistry)
    }

    static func record(loading: Bool, wallpaper: Bool, rows: [Value]) -> Value {
        PeerMediaHistorySupport.record(loading: loading, wallpaper: wallpaper, rows: rows)
    }
}

private final class SavedMessagesHistory {
    private static let rowIdPrefix = "m"

    private struct Page {
        let history: MessageHistoryView
        let initialData: ChatHistoryCombinedInitialData
    }

    private enum VoteResult {
        case applied(TelegramMediaPoll?)
        case failed(String?)
    }

    private let context: any AccountContextProtocol
    private let peerId: PeerId
    private let isEmbeddedInProfile: Bool
    private let profileTheme: Signal<PeerMediaProfileColors?, NoError>
    private let analyticsContext: AnalyticsContext
    private let chatLocation: ChatLocation
    private let location = Promise<ChatHistoryLocation>()
    private let locationContext = Atomic<ChatLocationContextHolder?>(value: nil)
    private let searchRequest = MetaDisposable()
    private var pollRequests: [MessageId: MetaDisposable] = [:]

    private var appearance: Appearance
    private var peerWallpaper: TelegramWallpaper?
    private var appliedWallpaper: TableBackgroundMode?
    private var currentLocation = PeerMediaHistorySupport.latestLocation
    private var page: Page?
    private var paging: PeerMediaHistoryDirection?
    private var restoringScroll = false
    private var lastScrollY: CGFloat = 0
    private var selectText: ChatSelectText?
    private var reactionEffects: EmojiScreenEffect?
    private var reactionScroll: AnyObject?
    private var query = ""
    private var searchResult: SearchMessagesResultState?
    private var searchedPolls: [MessageId: TelegramMediaPoll] = [:]
    private var answers: [MessageId: ChatPollStateData] = [:]
    private var voteFeedback: [MessageId: Set<Data>] = [:]
    private var revealed: Set<MessageId> = []
    private var entries: [(id: Int, entry: ChatHistoryEntry)] = []
    private var update: ((Value) -> Void)?
    let rows: LoomChatRows

    init<Context: AccountContextProtocol>(
        context: Context,
        peerId: PeerId,
        isEmbeddedInProfile: Bool,
        profileTheme: Signal<PeerMediaProfileColors?, NoError>,
        analyticsContext: AnalyticsContext?
    ) {
        self.context = context
        self.peerId = peerId
        self.isEmbeddedInProfile = isEmbeddedInProfile
        self.profileTheme = profileTheme
        self.appearance = sharedMediaAppearance(appAppearance, isEmbeddedInProfile: isEmbeddedInProfile, profileTheme: nil)
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        self.analyticsContext = origin
        let chatLocation = ChatLocation.makeSaved(context.peerId, peerId: peerId)
        self.chatLocation = chatLocation
        let mode: ChatMode = .thread(mode: .saved(origin: .init(peerId: peerId, namespace: 0, id: 0)))
        let interaction = ChatInteraction(chatLocation: chatLocation, context: context, mode: mode, isPeerSavedMessages: true)
        interaction.inheritedAnalyticsContext = origin
        rows = LoomChatRows(interaction: interaction, drawn: true)
        location.set(.single(currentLocation))
        PeerMediaHistorySupport.installNavigation(on: interaction, context: context, origin: origin)
    }

    deinit {
        searchRequest.dispose()
        for request in pollRequests.values { request.dispose() }
        rows.interaction.clean()
    }

    func subscribe(_ call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        self.update = update
        let view = call.origin as? LoomView
        rows.view = view
        let screen = view.flatMap { LoomScreenController.owner(of: $0) }
        if let screen, screen.analyticsContext == nil {
            screen.analyticsContext = analyticsContext
        }
        screen?.onScroll = { [weak self] y, height in
            guard let self else { return }
            let previousY = self.lastScrollY
            self.lastScrollY = y
            if !self.restoringScroll, y < previousY, y <= height {
                call.send("savedScrollTop", [])
            }
        }

        let interaction = rows.interaction
        let window = (view?.window as? Window) ?? context.window
        let selectText = ChatSelectText(source: rows)
        selectText.initializeHandlers(for: window, chatInteraction: interaction)
        self.selectText = selectText
        let effects = EmojiScreenEffect(context: context, takeTableItem: { [weak self] id in
            guard let self, let row = self.row(containing: id), let entry = self.entry(in: row) else { return nil }
            return self.rows.rowView(entry)?.item
        })
        reactionEffects = effects
        reactionScroll = rows.selectionAddScrollListener { [weak effects] in
            effects?.scrollUpdater.handler(ScrollPosition())
        }
        interaction.runReactionEffect = { [weak effects, weak window] value, messageId, isLarge in
            guard let window, let contentView = window.contentView else { return }
            effects?.addReactionAnimation(value, index: nil, messageId: messageId, animationSize: NSMakeSize(80, 80), isLarge: isLarge, viewFrame: window.bounds, for: contentView)
        }
        interaction.vote = { [weak self] id, options, submit in
            guard let row = self?.row(containing: id) else { return }
            call.send("savedVote", [.int(row), .list(options.map { .string($0.base64EncodedString()) }), .bool(submit)])
        }
        interaction.closePoll = { [weak self] id in
            guard let row = self?.row(containing: id) else { return }
            call.send("savedClosePoll", [.int(row)])
        }
        interaction.revealMedia = { [weak self] message in
            guard let row = self?.row(containing: message.id) else { return }
            call.send("savedRevealMedia", [.int(row), .string(Self.messageKey(message.id))])
        }

        let disposables = DisposableSet()
        disposables.add(context.engine.stickers.refreshSavedMessageTags(subPeerId: peerId).startStrict())
        let wallpaper = getCachedDataView(peerId: peerId, postbox: context.account.postbox) |> map { data -> TelegramWallpaper? in
            if let channel = data as? CachedChannelData { return channel.wallpaper }
            return (data as? CachedUserData)?.wallpaper
        } |> distinctUntilChanged
        let presentation = combineLatest(appearanceSignal, wallpaper, accountChatThemes(for: context), profileTheme) |> deliverOnMainQueue
        disposables.add(presentation.start(next: { [weak self] appearance, wallpaper, chatThemes, profile in
            guard let self else { return }
            var theme = appearance.presentation.withUpdatedEmoticonThemes(chatThemes)
            if let wallpaper { theme = theme.withUpdatedWallpaper(.init(wallpaper: .init(wallpaper), associated: nil)) }
            self.peerWallpaper = wallpaper
            self.appearance = sharedMediaAppearance(.init(language: appearance.language, presentation: theme), isEmbeddedInProfile: self.isEmbeddedInProfile, profileTheme: profile)
            self.updateWallpaper()
            self.publish()
        }))
        disposables.add((getPeerView(peerId: peerId, postbox: context.account.postbox) |> deliverOnMainQueue).startStrict(next: { [weak interaction] peer in
            interaction?.update { $0.updatedMainPeer(peer) }
        }))
        let history = location.get() |> mapToSignal { [context, chatLocation, locationContext] location in
            chatHistoryViewForLocation(location, context: context, chatLocation: chatLocation, fixedCombinedReadStates: { nil }, tag: nil, additionalData: [], chatLocationContextHolder: locationContext)
        } |> deliverOnMainQueue
        disposables.add(history.start(next: { [weak self] result in
            guard let self, case let .HistoryView(view, _, _, initialData) = result,
                  !view.isLoading || !view.entries.isEmpty else { return }
            let anchor = self.paging.flatMap { direction in self.visibleAnchor(direction) }
            self.paging = nil
            self.page = Page(history: view, initialData: initialData)
            self.restoringScroll = anchor != nil
            self.publish()
            if let anchor { self.restore(anchor) }
            self.restoringScroll = false
        }))
        publish()
        return { [weak self, weak screen, weak window] in
            disposables.dispose()
            if let window { self?.selectText?.removeHandlers(for: window) }
            self?.selectText = nil
            if let token = self?.reactionScroll { self?.rows.selectionRemoveScrollListener(token) }
            self?.reactionScroll = nil
            self?.reactionEffects = nil
            self?.rows.interaction.runReactionEffect = { _, _, _ in }
            self?.update = nil
            self?.rows.view = nil
            screen?.onScroll = nil
        }
    }

    private func updateWallpaper() {
        guard !isEmbeddedInProfile, let view = rows.view else { return }
        guard peerWallpaper != nil else {
            if appliedWallpaper != nil, let screen = LoomScreenController.owner(of: view) {
                var theme = view.theme
                theme.wallpaper = screen.environment.context.theme.wallpaper
                theme.wallpaperProvider = screen.environment.context.theme.wallpaperProvider
                view.theme = theme
            }
            appliedWallpaper = nil
            return
        }

        let background = appearance.presentation.backgroundMode
        guard appliedWallpaper != background || view.theme.wallpaperProvider != nil else { return }
        var theme = view.theme
        switch background {
        case let .color(color):
            theme.wallpaper = .color(color.cgColor)
        case let .gradient(colors, rotation):
            theme.wallpaper = .gradient(colors.map(\.cgColor), rotation: CGFloat(rotation ?? 0))
        case let .background(image, intensity, colors, rotation, _):
            theme.wallpaper = image.cgImage(forProposedRect: nil, context: nil, hints: nil).map {
                .pattern($0, size: image.size, colors: (colors ?? []).map(\.cgColor), intensity: CGFloat(intensity ?? 50), rotation: CGFloat(rotation ?? 0))
            }
        case .plain, .tiled:
            theme.wallpaper = nil
        }
        theme.wallpaperPhase = LoomScreenController.owner(of: view)?.environment.context.theme.wallpaperProvider?().phase ?? theme.wallpaperPhase
        theme.wallpaperProvider = nil
        appliedWallpaper = background
        view.theme = theme
    }

    func search(_ query: String) {
        guard query != self.query else { return }
        searchRequest.set(nil)
        self.query = query
        searchResult = nil
        searchedPolls.removeAll()
        paging = nil
        if currentLocation != PeerMediaHistorySupport.latestLocation {
            page = nil
            currentLocation = PeerMediaHistorySupport.latestLocation
            location.set(.single(currentLocation))
        }
        publish()
        if let view = rows.view, let scroll = view.firstScroll() {
            view.scroll(scroll, toOffset: 0, animated: false)
        }
        guard !query.isEmpty else { return }
        let searchLocation: SearchMessagesLocation = .peer(peerId: context.peerId, fromId: nil, tags: nil, reactions: nil, threadId: peerId.toInt64(), minDate: nil, maxDate: nil)
        let signal = context.engine.messages.searchMessages(location: searchLocation, query: query, state: nil)
            |> delay(0.2, queue: .concurrentBackgroundQueue())
            |> deliverOnMainQueue
        searchRequest.set(signal.start(next: { [weak self] result in
            guard let self, self.query == query else { return }
            self.searchResult = .init(query, result.0.messages)
            self.publish()
        }))
    }

    private func publish() {
        guard let update else { return }
        let presentation = appearance.presentation
        let messages: [MessageHistoryEntry]
        let search: SearchMessagesResultState?
        let loading: Bool
        if query.isEmpty {
            messages = page?.history.entries ?? []
            search = nil
            loading = page == nil
        } else {
            messages = searchResult?.messages.map { message in
                let updated = searchedPolls[message.id].map { message.withUpdatedMedia([$0]) } ?? message
                return MessageHistoryEntry(message: updated, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
            } ?? []
            search = searchResult
            loading = searchResult == nil
        }

        let chatEntries: [ChatHistoryEntry] = messageEntries(
            messages,
            renderType: presentation.bubbled ? .bubble : .list,
            pollAnswersLoading: answers,
            groupingPhotos: true,
            searchState: search,
            chatTheme: presentation,
            mediaRevealed: revealed,
            automaticDownload: page?.initialData.autodownloadSettings ?? .defaultSettings,
            accountPeerId: context.peerId,
            contentConfig: context.contentConfig
        ).reversed()
        rows.referencePresentation = presentation
        let ids = rows.update(chatEntries)
        entries = zip(ids, chatEntries).compactMap { id, entry in id.asInt.map { ($0, entry) } }
        update(PeerMediaSavedMessagesLoomLibrary.record(loading: loading, wallpaper: !isEmbeddedInProfile && presentation.bubbled, rows: ids))
        PeerMediaHistorySupport.deliverPendingVoteFeedback(entries: chatEntries, pending: &voteFeedback, interaction: rows.interaction)
    }

    private func visibleAnchor(_ direction: PeerMediaHistoryDirection) -> PeerMediaScrollAnchor? {
        PeerMediaHistorySupport.visibleAnchor(in: rows.view, entries: entries, rowIdPrefix: Self.rowIdPrefix, direction: direction) { $0.firstMessage != nil }
    }

    private func restore(_ anchor: PeerMediaScrollAnchor) {
        PeerMediaHistorySupport.restoreAnchor(anchor, in: rows.view, rowIdPrefix: Self.rowIdPrefix)
    }

    func schedulePage(_ direction: PeerMediaHistoryDirection) {
        guard !restoringScroll else { return }
        DispatchQueue.main.async { [weak self] in self?.loadPage(direction) }
    }

    private func loadPage(_ direction: PeerMediaHistoryDirection) {
        guard query.isEmpty, paging == nil, let history = page?.history else { return }
        guard let next = PeerMediaHistorySupport.nextLocation(
            direction: direction,
            laterId: history.laterId,
            earlierId: history.earlierId,
            holeLater: history.holeLater,
            anchorIndex: history.anchorIndex,
            currentLocation: currentLocation,
            anchorMessageIndex: {
                guard let anchor = self.visibleAnchor(direction),
                      let entry = self.entries.first(where: { $0.id == anchor.row })?.entry else { return nil }
                return entry.index
            }
        ) else { return }
        currentLocation = next
        paging = direction
        location.set(.single(next))
    }

    private static func messageKey(_ id: MessageId) -> String {
        "\(id.peerId.toInt64()):\(id.namespace):\(id.id)"
    }

    private func row(containing message: MessageId) -> Int? {
        entries.first { $0.entry.messages.contains { $0.id == message } }?.id
    }

    private func entry(in row: Int) -> ChatHistoryEntry? {
        entries.first { $0.id == row }?.entry
    }

    func revealMedia(row: Int, message: String) {
        guard let id = entry(in: row)?.messages.first(where: { Self.messageKey($0.id) == message })?.id,
              revealed.insert(id).inserted else { return }
        publish()
    }

    func vote(row: Int, options: [Data], submit: Bool, call: LoomCall) {
        guard let message = entry(in: row)?.message, let poll = message.anyMedia as? TelegramMediaPoll,
              options.allSatisfy({ option in poll.options.contains { $0.opaqueIdentifier == option } }),
              pollRequests[message.id] == nil else { return }
        let id = message.id
        answers[id] = .init(identifiers: options, isLoading: submit && !options.isEmpty)
        if submit { voteFeedback[id] = nil }
        publish()
        guard submit else { return }

        let pending = MetaDisposable()
        pollRequests[id] = pending
        let request = context.engine.messages.requestMessageSelectPollOption(messageId: id, opaqueIdentifiers: options) |> deliverOnMainQueue
        let signal = options.isEmpty ? showModalProgress(signal: request, for: context.window) : request
        let postbox = context.account.postbox
        let result = signal
            |> map { VoteResult.applied($0) }
            |> `catch` { error -> Signal<VoteResult, NoError> in
                switch error {
                case .generic:
                    return .single(.failed(nil))
                case .restrictedToSubscribers:
                    return postbox.transaction { transaction -> String? in
                        guard let message = transaction.getMessage(id), let poll = message.anyMedia as? TelegramMediaPoll else { return nil }
                        return pollVoteRestrictionText(poll: poll, chatPeer: message.peers[id.peerId])
                    } |> mapToSignal { text in
                        return .single(.failed(text))
                    }
                }
            }
            |> deliverOnMainQueue
        pending.set(result.start(next: { [weak self] result in
            guard let self else { return }
            switch result {
            case let .applied(poll):
                guard let poll else { return }
                if self.searchResult?.messages.contains(where: { $0.id == id }) == true {
                    self.searchedPolls[id] = poll
                }
                self.voteFeedback[id] = PeerMediaHistorySupport.selectedPollOptions(in: poll)
            case let .failed(text):
                call.send("savedVoteFailed", [text.map(Value.string) ?? .null])
            }
        }, completed: { [weak self] in
            self?.finishVote(id)
        }))
    }

    private func finishVote(_ id: MessageId) {
        pollRequests.removeValue(forKey: id)?.dispose()
        answers[id] = nil
        publish()
    }

    func closePoll(row: Int) {
        guard let message = entry(in: row)?.message, message.anyMedia is TelegramMediaPoll,
              pollRequests[message.id] == nil else { return }
        let id = message.id
        let pending = MetaDisposable()
        pollRequests[id] = pending
        let request = context.engine.messages.requestClosePoll(messageId: id) |> deliverOnMainQueue
        pending.set(request.start(completed: { [weak self] in
            self?.finishVote(id)
        }))
    }
}
