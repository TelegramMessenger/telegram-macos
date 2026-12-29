import ChatCore
import ChatHistoryModel
import ChatMessageContent
import ChatModeTypes
import Foundation
import HiddenChats
import InAppSettings
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

func chatHistoryAdditionalData(_ location: ChatLocation, mode: ChatMode) -> [AdditionalMessageHistoryViewData] {
    let peerId = location.peerId
    var data: [AdditionalMessageHistoryViewData] = [
        .cachedPeerData(peerId),
        .peerNotificationSettings(peerId),
        .preferencesEntry(PreferencesKeys.limitsConfiguration),
        .preferencesEntry(ApplicationSpecificPreferencesKeys.autoplayMedia),
        .preferencesEntry(ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings)
    ]
    switch peerId.namespace {
    case Namespaces.Peer.CloudChannel: data += [.cacheEntry(cachedChannelAdminRanksEntryId(peerId: peerId)), .peer(peerId)]
    case Namespaces.Peer.CloudUser, Namespaces.Peer.SecretChat: data.append(.peerIsContact(peerId))
    default: break
    }
    switch location {
    case let .thread(thread) where mode.isThreadMode: data.append(.message(thread.effectiveTopId))
    case .thread: break
    case .peer: data.append(.cachedPeerDataMessages(peerId))
    }
    return data
}

extension ChatHistoryWindow {
    init(_ view: MessageHistoryView, readIndex: MessageIndex?) {
        self.init(messages: view.entries.map(\.index), hasEarlier: view.earlierId != nil, hasLater: view.laterId != nil, holeEarlier: view.holeEarlier,
                  holeLater: view.holeLater, endsAtNewest: view.anchorIndex == .upperBound, isLoading: view.isLoading,
                  isAnchorOnly: view.isAnchorOnlyWhileLoading, readIndex: view.maxReadIndex ?? readIndex)
    }
}

protocol ChatHistoryHost: AnyObject {
    var historyPlace: ChatHistoryMachine.Place { get }
    var visibleHistoryRows: NSRange { get }
    func applyHistory(_ step: ChatHistoryStep)
    func performHistory(_ effect: ChatHistoryMachine.Effect)
    func afterHistoryFrame(_ work: @escaping () -> Void) -> () -> Void
}

final class ChatHistoryLoader {
    private(set) var machine: ChatHistoryMachine
    private let context: any AccountContextProtocol
    private let mode: ChatMode
    private let peerId: PeerId
    private let floor: Int32?
    private let holder: Atomic<ChatLocationContextHolder?>
    private let queue: Queue
    private let projector: ChatHistoryProjector
    private weak var host: ChatHistoryHost?
    private let locations = ValuePromise<ChatLocation>(ignoreRepeated: true)
    private let sources = DisposableSet()
    private let edge = MetaDisposable()
    private var request: Disposable?
    private var preload: Disposable?
    private var openingView: ChatHistoryViewSignal?
    private let customAnswers: ((ChatHistoryLocationInput) -> Signal<ChatHistoryAnswer, NoError>)?
    private var landing: Subscriber<Void, NoError>?
    private var isProjecting = false
    private var appliedAt: Double?
    private var applied: ChatHistoryProjector.Applied?
    private var awaitingRemainder = false
    private var pendingRemainder: (() -> Void)?
    private let projectionToken = Atomic(value: 0)
    private let isClosed = Atomic(value: false)

    init(context: any AccountContextProtocol, interaction: ChatInteraction, holder: Atomic<ChatLocationContextHolder?>, queue: Queue, size: Atomic<CGSize>,
         plainLayout: Bool, openingView: ChatHistoryViewSignal?, answers: ((ChatHistoryLocationInput) -> Signal<ChatHistoryAnswer, NoError>)? = nil, host: ChatHistoryHost) {
        self.context = context
        self.holder = holder
        self.queue = queue
        self.openingView = openingView
        self.customAnswers = answers
        self.host = host
        mode = interaction.mode
        peerId = interaction.peerId
        floor = interaction.hiddenChatsFloor
        let contents = mode.customChatContents
        projector = ChatHistoryProjector(context: context, interaction: interaction, plainContent: plainLayout || contents?.kind.isAIAssistant == true, size: size)
        machine = ChatHistoryMachine(rules: .init(isCustom: contents != nil, hidesHistory: floor != nil, readsLiveEdge: floor == nil && mode == .history,
                                                  scrollsToUnread: plainLayout))
        machine.expect(\.style)
    }

    deinit { close() }

    var chatLocation: Signal<ChatLocation, NoError> { locations.get() }
    var tag: HistoryViewInputTag? { machine.request?.tag }

    func close() {
        guard !isClosed.swap(true) else { return }
        _ = projectionToken.modify { $0 + 1 }
        awaitingRemainder = false
        if let cancel = pendingRemainder {
            pendingRemainder = nil
            if Thread.isMainThread { cancel() } else { DispatchQueue.main.async(execute: cancel) }
        }
        request?.dispose()
        preload?.dispose()
        edge.dispose()
        sources.dispose()
    }

    func follow(search: Signal<SearchMessagesResultState, NoError>) {
        let context = self.context, peerId = self.peerId, holder = self.holder
        follow(\.search, search)
        follow(\.effects, .single(context.reactions.availableMessageEffects) |> then(context.reactions.messageEffectsValue))
        follow(\.reactions, context.reactions.stateValue)
        follow(\.updatingMedia, context.account.pendingUpdateMessageManager.updatingMessageMedia |> map { $0.filter { $0.key.peerId == peerId } })
        follow(\.threadRead, chatLocation |> mapToSignal { location in
            guard case .thread = location else { return .single(nil) }
            return context.chatLocationOutgoingReadState(for: location, contextHolder: holder)
        })
        if peerId == context.peerId { follow(\.savedTags, context.engine.stickers.savedMessageTagData()) }
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            follow(\.recommended, context.engine.peers.recommendedChannels(peerId: peerId))
            follow(\.discussionRead, context.engine.chatDiscussionReadId(peerId))
        }
        if let contents = mode.customChatContents {
            sources.add((contents.unreadAnchorUpdated |> deliverOnMainQueue).start(next: { [weak self] in self?.send(.unreadAnchor($0)) }))
        }
    }

    private func follow<Value: Equatable>(_ input: WritableKeyPath<ChatHistoryInputs, Value>, _ values: Signal<Value, NoError>) {
        machine.expect(input)
        sources.add((values |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.machine.set(input, value)
            self?.schedule()
        }))
    }

    func show(_ state: ChatControllerState) {
        guard state.isResolved else { return }
        machine.set(\.style, state.history)
        machine.set(\.peer, state.historyPeer)
        machine.set(\.ads, state.ads.feed)
        machine.set(overlay: state.overlay)
        schedule()
    }

    func send(_ event: ChatHistoryMachine.Event) {
        for effect in machine.handle(event) { perform(effect) }
        schedule()
    }

    func jump(to target: ChatHistoryMachine.Jump.Target, scroll: TableScrollState) -> Signal<Void, NoError> {
        Signal { [weak self] subscriber in
            guard let self else { return EmptyDisposable }
            let replaced = self.landing
            self.landing = subscriber
            replaced?.putCompletion()
            self.send(.jump(.init(target: target, scroll: scroll)))
            return ActionDisposable { [weak self] in
                guard let self, self.landing === subscriber else { return }
                self.landing = nil
                self.send(.cancelJump)
            }
        }
    }

    private func perform(_ effect: ChatHistoryMachine.Effect) {
        switch effect {
        case let .load(input):
            cancelRemainder()
            request?.dispose()
            request = start(input)
            locations.set(input.chatLocation)
        case let .preload(input):
            preload?.dispose()
            preload = start(input)
        case .promotePreload:
            cancelRemainder()
            request?.dispose()
            (request, preload) = (preload, nil)
        case .cancelPreload:
            preload?.dispose()
            preload = nil
        case let .readLiveEdge(newest, id):
            edge.set((context.engine.chatLiveEdge(peerId: peerId, above: newest) |> deliverOnMainQueue).start(next: { [weak self] entries in
                guard let self, let host = self.host else { return }
                self.send(.liveEdge(entries, request: id, host.historyPlace))
            }))
        case let .finishJump(landed):
            let subscriber = landing
            landing = nil
            if landed { subscriber?.putNext(()) }
            subscriber?.putCompletion()
        case .loadMoreContents, .leaveMessage, .leaveTopic, .scrollToUnread:
            host?.performHistory(effect)
        }
    }

    private func start(_ input: ChatHistoryLocationInput) -> Disposable {
        ((customAnswers?(input) ?? answers(to: input)) |> deliverOnMainQueue).start(next: { [weak self] answer in
            guard let self, let host = self.host else { return }
            self.send(.answered(answer, host.historyPlace))
        })
    }

    private func answers(to input: ChatHistoryLocationInput) -> Signal<ChatHistoryAnswer, NoError> {
        let context = self.context, floor = self.floor, cache = context.diceCache, contents = mode.customChatContents
        let hiddenChats = HiddenChatsContext.context(for: context.account)
        let main = floor != nil && mode == .history && input.chatLocation.threadId == nil ? hiddenChats.mainMessages(peerId: peerId) : .single([])
        let account = context.account, count = input.content.count, tag = input.tag
        let data = chatHistoryAdditionalData(input.chatLocation, mode: mode)
        let reads: ChatHistoryReads = (
            interest: { account.viewTracker.aroundMessageOfInterestHistoryViewForLocation($0, count: count, tag: tag, additionalData: data) },
            message: { location, id, ignore, cached in
                account.viewTracker.aroundIdMessageHistoryViewForLocation(location, count: count, ignoreRelatedChats: ignore, messageId: id, tag: tag, additionalData: data, includeAnchorWhileLoading: cached)
            },
            window: { location, index, anchor, ignore, states, ids in
                account.viewTracker.aroundMessageHistoryViewForLocation(location, index: index, anchorIndex: anchor, count: count, ignoreRelatedChats: ignore, fixedCombinedReadStates: states, tag: tag, additionalData: data, keepingMessageIdsUnderHoles: ids)
            }
        )
        let updates = chatHistoryViewForLocation(
            input.content, context: context, chatLocation: input.chatLocation, fixedCombinedReadStates: nil, tag: input.tag, mode: mode,
            reads: reads, chatLocationContextHolder: holder,
            keptMessageIds: input.keptMessageIds, initialThreadView: openingView
        )
        openingView = nil
        let serial = Atomic(value: 0)
        return combineLatest(queue: queue, updates |> map { (serial.modify { $0 + 1 }, $0) }, main, cache.animatedEmojiPackGeneration)
        |> mapToQueue { update, main, _ in
            var answer = ChatHistoryAnswer(input: input, serial: update.0, mainMessages: main)
            switch update.1 {
            case let .Loading(initialData, type):
                (answer.initialData, answer.change) = (initialData, .init(type: type))
            case let .HistoryView(view, type, scroll, initialData):
                answer.initialData = initialData
                answer.change = .init(type: type, scroll: scroll, side: input.content.side)
                answer.view = view
                answer.window = ChatHistoryWindow(view, readIndex: contents?.maxReadIndex)
                if case let .InitialSearch(.id(id, _, _), _, _) = input.content, let message = view.entries.first(where: { $0.message.id == id })?.message,
                   floor.map({ hiddenChats.isVisibleWithoutHistory(message.id, timestamp: message.timestamp, floor: $0) }) != false {
                    answer.target = message.index
                }
            }
            #if DEBUG
            if ChatHistoryTrace.enabled {
                ChatHistoryTrace.log("core.update location=\(input.content) change=\(answer.change) window=\(answer.window.map { "\($0.messages.count) earlier=\($0.hasEarlier) later=\($0.hasLater) holes=\($0.holeEarlier),\($0.holeLater)" } ?? "loading")")
            }
            #endif
            var keys = Set<String>()
            if context.sharedContext.baseSettings.bigEmoji {
                let messages = (answer.view?.entries.map(\.message) ?? []) + (answer.view == nil ? [] : answer.initialData.cachedDataMessages?.values.flatMap { $0 } ?? []) + main
                keys = Set(messages.compactMap(animatedEmojiStickerCandidateKey))
            }
            return cache.animatedEmojies(forMessageKeys: keys) |> take(1) |> map { emoji in
                answer.emoji = emoji
                return answer
            }
        }
        |> runOn(queue)
    }

    private func cancelRemainder() {
        guard awaitingRemainder || pendingRemainder != nil else { return }
        awaitingRemainder = false
        pendingRemainder?()
        pendingRemainder = nil
        _ = projectionToken.modify { $0 + 1 }
        isProjecting = false
    }

    private func schedule() {
        if isProjecting, awaitingRemainder, machine.isWaitingForFrame { cancelRemainder() }
        guard !isProjecting, machine.isWaitingForFrame else { return }
        isProjecting = true
        guard let appliedAt else { return project() }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, appliedAt + 1 / 60 - ProcessInfo.processInfo.systemUptime)) { [weak self] in self?.project() }
    }

    private func project() {
        guard let visible = host?.visibleHistoryRows, let frame = machine.frame(timeDifference: context.timeDifference) else {
            isProjecting = false
            return
        }
        let token = projectionToken.modify { $0 + 1 }
        let previous = applied
        queue.async { [weak self, projector, isClosed, projectionToken] in
            let step = projector.project(frame, after: previous, visible: visible, isCancelled: { isClosed.with { $0 } || projectionToken.with { $0 } != token })
            DispatchQueue.main.async { self?.apply(step, token: token) }
        }
    }

    private func apply(_ step: ChatHistoryStep, token: Int) {
        guard !isClosed.with({ $0 }), token == projectionToken.with({ $0 }) else { return }
        if step.isLast { _ = machine.handle(.applied(request: step.view.locationInput.id)) }
        applied = step.applied
        if !step.isUnchanged { host?.applyHistory(step) }
        if let next = step.next {
            guard let host else { return }
            awaitingRemainder = true
            pendingRemainder?()
            pendingRemainder = host.afterHistoryFrame { [weak self] in
                guard let self, !self.isClosed.with({ $0 }), self.projectionToken.with({ $0 }) == token else { return }
                self.pendingRemainder = nil
                self.queue.async { [weak self, isClosed, projectionToken] in
                    guard !isClosed.with({ $0 }), projectionToken.with({ $0 }) == token, let continuation = next() else { return }
                    DispatchQueue.main.async { self?.apply(continuation, token: token) }
                }
            }
            return
        }
        awaitingRemainder = false
        appliedAt = ProcessInfo.processInfo.systemUptime
        isProjecting = false
        schedule()
    }
}

private extension TelegramEngine {
    func chatDiscussionReadId(_ peerId: PeerId) -> Signal<MessageId?, NoError> {
        data.subscribe(EngineData.Item.Peer.CachedData(id: peerId), EngineData.Item.Peer.Peer(id: peerId))
        |> map { data, peer -> PeerId? in
            guard case let .channel(channel)? = peer, case .broadcast = channel.info,
                  let data = data as? CachedChannelData, case let .known(id) = data.linkedDiscussionPeerId else { return nil }
            return id
        }
        |> distinctUntilChanged
        |> mapToSignal { [account] id -> Signal<MessageId?, NoError> in
            guard let id else { return .single(nil) }
            let key = PostboxViewKey.combinedReadState(peerId: id, handleThreads: false)
            return account.postbox.combinedView(keys: [key]) |> map { views -> MessageId? in
                guard let states = (views.views[key] as? CombinedReadStateView)?.state?.states else { return nil }
                for (namespace, value) in states where namespace == Namespaces.Message.Cloud {
                    if case let .idBased(read, _, _, _, _) = value { return MessageId(peerId: id, namespace: namespace, id: read) }
                }
                return nil
            }
        }
    }
}
