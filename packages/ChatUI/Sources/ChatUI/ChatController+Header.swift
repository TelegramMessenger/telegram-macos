import ChatHeaderPanels
import ChatHistoryModel
import ChatModeTypes
import Foundation
import HiddenChats
import InAppSettings
import InputDataUI
import PlatformServices
import MediaRecorder
import LoomApp
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

struct ChatDismissedPins: Equatable {
    let ids: [EngineMessage.Id]
    let tempMaxId: EngineMessage.Id?
}

struct ChatTopicSource: Equatable {
    enum List { case savedChats, forum }
    var list: List?
    var keepsEmpty = true
    var startsEmpty = false

    init(peer: EngineRawPeer?, parent: EngineRawPeer?, mode: ChatMode, isOwnChat: Bool, hidesHistory: Bool, layout: LoomSplitState) {
        if isOwnChat, mode == .history || mode.isSavedMessagesThread {
            (list, keepsEmpty) = (.savedChats, mode != .history)
            return
        }
        guard !hidesHistory else { return }
        if let channel = peer as? TelegramChannel {
            if channel.flags.contains(.isMonoforum), (parent ?? channel).groupAccess.canManageDirect {
                list = .savedChats
            } else if channel.isForum, channel.displayForumAsTabs(splitState: layout) || channel.flags.contains(.displayForumAsSidebar) {
                list = .forum
            }
        } else if let flags = (peer as? TelegramUser)?.botInfo?.flags, flags.contains(.hasForum) {
            startsEmpty = flags.contains(.displayForumAsSidebar)
            (list, keepsEmpty) = (.forum, startsEmpty)
        }
    }
}

extension ChatController {
    func follow<Value>(_ input: WritableKeyPath<ChatControllerState, Value>, awaited: Bool = true, _ values: Signal<Value, NoError>) {
        if awaited { mutateState { $0.awaited.insert(input) } }
        presentationDisposable.add((values |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.mutateState {
                $0[keyPath: input] = value
                $0.awaited.remove(input)
            }
        }))
    }

    func followHeader(_ page: LoomScreenController) {
        typealias Items = TelegramEngine.EngineData.Item
        let context = self.context, engine = context.engine, peerId = chatInteraction.peerId, isOwnChat = peerId == context.peerId
        mutateState {
            $0.header.isOwnChat = isOwnChat
            $0.header.savedTopicLayout = AccountPreferences(context.account.id.int64).monoforumState(peerId)
        }
        follow(\.header.peer, peerView.get() |> map(Optional.init))
        follow(\.header.titlePeer, titlePeer)
        follow(\.header.pinned, pinnedMessage(page))
        follow(\.header.topics, topics(page))
        follow(\.header.topic, chatLocationValue |> mapToSignal { location in
            guard let threadId = location.threadId else { return .single(nil) }
            return engine.data.subscribe(Items.Messages.ThreadInfo(peerId: peerId, threadId: threadId))
        })
        follow(\.header.account, engine.data.subscribe(Items.Peer.Peer(id: context.peerId)))
        if mode != .scheduled && mode != .pinned {
            follow(\.header.notifications, engine.data.subscribe(Items.NotificationSettings.Global()) |> map { .init(toBeSynchronized: nil, remote: $0._asGlobalNotificationSettings()) })
            follow(\.header.attachItems, awaited: false, engine.messages.attachMenuBotsUpdates())
            follow(\.header.playedEffects, ApplicationSpecificNotice.playedMessageEffects(accountManager: context.sharedContext.accountManager))
            follow(\.header.stars, awaited: false, context.starsContext.state)
            if mode == .history || mode.threadMode != nil {
                follow(\.header.groupCall, ChatUIHooks.getGroupCallPanelData(context, peerId))
                if chatInteraction.hiddenChatsFloor == nil { follow(\.header.hasScheduled, awaited: false, hasScheduled) }
            }
            if peerId.namespace == Namespaces.Peer.CloudUser {
                follow(\.header.shortcuts, awaited: false, engine.accountData.shortcutMessageList(onlyRemote: true) |> map(Optional.init))
            }
        }
        if mode == .history, peerId.namespace == Namespaces.Peer.CloudUser {
            follow(\.header.connectedBot, engine.data.subscribe(Items.Peer.ChatManagingBot(id: peerId)) |> distinctUntilChanged |> mapToSignal { settings in
                guard let settings else { return .single(nil) }
                return engine.data.subscribe(Items.Peer.Peer(id: settings.id)) |> map { peer in peer.map { ChatBotManagerData(peer: $0, settings: settings) } }
            })
        }
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            follow(\.header.sending, awaited: false, engine.slowModePendingMessages(peerId))
            follow(\.header.isGeneralTopicClosed, engine.data.subscribe(Items.Messages.ThreadInfo(peerId: peerId, threadId: 1)) |> map { $0?.isClosed == true } |> distinctUntilChanged)
        }
        if isOwnChat { follow(\.header.savedTags, savedTags) }
        if mode.customChatContents == nil { follow(\.header.senders, awaited: false, senders) }
        follow(\.header.counters.replies, awaited: false, replyCount)
        follow(\.header.counters.online, awaited: false, onlineCount)
        if case let .customLink(contents) = mode { contents.interfaceUpdate = { [weak self] in self?.headerChanged() } }
    }

    func headerChanged() {
        guard appliedInitialHistory, !isHeaderScheduled else { return }
        isHeaderScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.isHeaderScheduled = false
            self?.applyHeader(animated: true)
        }
    }

    func applyHeader(animated: Bool) {
        let header = uiState.header, mode = self.mode, timestamp = context.timestamp, showsAsStranger = chatInteraction.hiddenChatsFloor != nil
        genericView.updateCopyProtection(!mode.isSavedMessagesThread && header.isCopyProtected)
        chatInteraction.update(animated: animated) { header.presentation(from: $0, mode: mode, showsAsStranger: showsAsStranger, timestamp: timestamp) }
        genericView.bubblesView.update(header.titlePeer ?? header.peer, story: header.stories, counters: header.counters, animated: animated)
        genericView.updateComposer(communityMember: (chatInteraction.peer as? TelegramChannel)?.linkedCommunityId.flatMap { header.peer?.peers[$0] as? TelegramCommunity }?.participationStatus == .member)
        advanceReadMark()
    }

    func openPresentation(_ data: ChatHistoryCombinedInitialData) {
        restoreInterface(data)
        chatInteraction.didRestore()
        if let view = uiState.header.peer, (view.cachedData as? CachedChannelData)?.isNotAccessible == true {
            context.account.viewTracker.forceUpdateCachedPeerData(peerId: view.peerId)
        }
        genericView.layoutOnce {
            applyHeader(animated: false)
            presentationUpdatesDisposable.set((chatInteraction.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] update in
                guard let self, let previous = self.appliedPresentation, previous !== update.value else { return }
                self.appliedPresentation = update.value
                self.applyPresentation(update.value, previous: previous, animated: update.animated && self.appliedInitialHistory)
            }))
            genericView.inputView.updateInterface(with: chatInteraction)
        }
        restoreRecording()
        genericView.header.applySearchResponder(animated: false)
    }

    private func restoreRecording() {
        let chat = chatInteraction.presentation
        guard chatInteraction.storesDraft, mode != .preview, mode != .scheduled, chat.state == .normal, chat.recordingState == nil,
              let recording = ChatRecordingState.kept(in: chatLocation, context: context) else { return }
        if let video = recording as? ChatRecordingVideoState, !presentVideoRecorder(video, analyticsContext: chatInteraction.captureAnalyticsContext()) { return }
        recording.restore()
        chatInteraction.update(animated: false) { $0.withRecordingState(recording) }
    }

    private func restoreInterface(_ data: ChatHistoryCombinedInitialData) {
        defer { chatInteraction.loadPersistentRichTextDraft() }
        guard let stored = data.initialData else { return }
        let context = self.context, mode = self.mode
        let state = chatInteraction.hiddenChatsFloor == nil ? stored.storedInterfaceState.flatMap(_internal_decodeStoredChatInterfaceState) : nil
        let interface = mode.customChatContents is ChatCustomComposer || chatInteraction.hasUnsavedDraft ? nil : ChatInterfaceState.parse(state, in: chatInteraction.hiddenChatsFloor == nil ? chatInteraction.editPlace : nil, of: context.engine)
        chatInteraction.update(animated: false) { current in
            let present = current.updatedInterfaceState { mode == .pinned ? $0 : interface ?? $0 }.withUpdatedContentSettings(context.contentSettings)
            guard mode == .history || mode == .preview || mode.threadMode != nil else { return present }
            let name = context.appConfiguration.getStringValue("freeze_appeal_url", orElse: "https://t.me/spambot").lowercased().components(separatedBy: "t.me/").dropFirst().first?.prefix { $0 == "_" || $0.isASCII && ($0.isLetter || $0.isNumber) }
            return present.withUpdatedLimitConfiguration(data.limitsConfiguration)
                .withUpdatedFreezeAccount(context.appConfiguration.getGeneralValue("freeze_since_date", orElse: 0), appealAddress: name.flatMap { $0.isEmpty ? nil : String($0) })
        }
    }

    func readDraft() {
        guard appliedInitialHistory else { return }
        chatInteraction.readStoredDraft(scrollState: immediateScrollState()) { [weak self] in self?.nextTransaction.with { $0 == nil } ?? false }
    }

    private var titlePeer: Signal<EngineRawPeerView?, NoError> {
        let mode = self.mode, peerId = chatInteraction.peerId, ownId = context.peerId
        let followedId = mode.isSavedMessagesThread ? chatLocation.threadId.map { EnginePeer.Id($0) } ?? peerId : peerId
        let tracker: AccountViewTracker = context.account.viewTracker
        return chatLocationValue |> map { location -> EnginePeer.Id in
            guard case let .thread(data) = location, data.isMonoforumPost || mode.isSavedMessagesThread || (mode == .preview && data.peerId == ownId) else { return peerId }
            return EnginePeer.Id(data.threadId)
        } |> distinctUntilChanged |> mapToSignal { id in id == followedId ? .single(nil) : tracker.peerView(id, updateData: false) |> map(Optional.init) }
    }

    private func topics(_ page: LoomScreenController) -> Signal<[EngineChatList.Item]?, NoError> {
        let context = self.context, mode = self.mode, peerId = chatInteraction.peerId, isOwnChat = peerId == context.peerId
        let hidesHistory = chatInteraction.hiddenChatsFloor != nil, layout = (.single(context.layout) |> then(context.layoutValue)) |> distinctUntilChanged
        let stage = isOwnChat && mode == .history && !inheritedSidebarOpen ? page.viewOnStage |> filter { $0 } |> take(1) : nil
        func list(_ location: ChatListControllerLocation) -> Signal<[EngineChatList.Item], NoError> {
            chatListViewForLocation(chatListLocation: location, location: .Initial(0, nil), filter: nil, account: context.account) |> map { $0.list.items.reversed() }
        }
        return combineLatest(peerView.get(), layout) |> map { view, layout in
            ChatTopicSource(peer: peerViewMainPeer(view), parent: peerViewMonoforumMainPeer(view), mode: mode, isOwnChat: isOwnChat, hidesHistory: hidesHistory, layout: layout)
        } |> distinctUntilChanged
        |> mapToSignal { source -> Signal<[EngineChatList.Item]?, NoError> in
            let items: Signal<[EngineChatList.Item], NoError>
            switch source.list {
            case .forum: items = list(.forum(peerId: peerId))
            case .savedChats: items = combineLatest(list(.savedMessagesChats(peerId: peerId)), HiddenChatsContext.context(for: context.account).visibility)
                |> map { items, visibility in items.filter { visibility.isVisible($0.renderedPeer.peerId) } }
            case nil: return .single(nil)
            }
            let shown = items |> map { items -> [EngineChatList.Item]? in items.isEmpty && !source.keepsEmpty ? nil : items }
            if source.startsEmpty { return .single([]) |> then(shown) }
            guard let stage else { return shown }
            return context.engine.messages.savedMessagesPeersStats() |> take(1) |> map { ($0 ?? 0) > 0 ? [] : nil } |> then(stage |> mapToSignal { _ in shown })
        }
    }

    private var hasScheduled: Signal<Bool, NoError> {
        let messages = context.engine.messages, peerId = chatInteraction.peerId
        let canSend = peerView.get() |> map { (peerViewMainPeer($0) as? TelegramChannel)?.hasPermission(.sendSomething) != false } |> distinctUntilChanged
        return combineLatest(canSend, chatLocationValue) |> mapToSignal { canSend, location in
            guard canSend else { return .single(false) }
            return messages.history(location: .peer(peerId: peerId, threadId: location.threadId), anchor: .scheduled, count: 0) |> map { !$0.view.entries.isEmpty }
        } |> distinctUntilChanged
    }

    private var senders: Signal<[SendAsPeer]?, NoError> {
        let peers = context.engine.peers, peerId = chatInteraction.peerId
        let channel = peerView.get() |> filter { $0.cachedData != nil } |> map { view -> TelegramChannel? in
            guard let channel = peerViewMainPeer(view) as? TelegramChannel else { return nil }
            if channel.isSupergroup || channel.isGigagroup {
                return channel.addressName != nil || (view.cachedData as? CachedChannelData)?.linkedDiscussionPeerId.peerId != nil ? channel : nil
            }
            guard case let .broadcast(info) = channel.info, info.flags.contains(.messagesShouldHaveProfiles), channel.isAdmin else { return nil }
            return channel
        } |> distinctUntilChanged
        return channel |> mapToSignal { $0 == nil ? .single(nil) : peers.sendAsAvailablePeers(peerId: peerId) |> map(Optional.init) }
    }

    private var savedTags: Signal<SavedMessageTagsValue, NoError> {
        let engine = context.engine, peerId = context.peerId, threadId = chatLocation.threadId
        let counts = engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.SavedMessageTagStats(peerId: peerId, threadId: threadId)) |> distinctUntilChanged
        let files = counts |> mapToSignal { counts -> Signal<([MessageReaction.Reaction: Int], [Int64: TelegramMediaFile]), NoError> in
            let ids = counts.keys.compactMap { reaction -> Int64? in if case let .custom(id) = reaction { return id } else { return nil } }
            return engine.stickers.resolveInlineStickersLocal(fileIds: ids) |> mapToSignal { stored in
                let files = EmojiFrames.files(for: engine)
                stored.values.forEach(files.remember)
                return .single(stored) |> then(stored.count == ids.count ? .complete() : files.load(fileIds: ids))
            } |> map { (counts, $0) }
        }
        return combineLatest(files, engine.stickers.savedMessageTagData()) |> map { found, saved in
            let tags = found.0.map { reaction, count in SavedMessageTags.Tag(reaction: reaction, title: saved?.tags.first { $0.reaction == reaction }?.title, count: count) }
            return .init(tags: tags.sorted { ($1.count, $0.reaction) < ($0.count, $1.reaction) }, files: found.1)
        }
    }

    private var replyCount: Signal<Int32?, NoError> {
        typealias Messages = TelegramEngine.EngineData.Item.Messages
        let engine = context.engine, mode = self.mode, peerId = chatInteraction.peerId, ownId = context.peerId
        return chatLocationValue |> mapToSignal { location in
            guard case let .thread(data) = location else { return .single(nil) }
            let isSavedChat = mode.isSavedMessagesThread || (mode == .preview && data.peerId == ownId)
            if isSavedChat || data.isMonoforumPost {
                return engine.data.subscribe(Messages.MessageCount(peerId: peerId, threadId: data.threadId, tag: [])) |> map { $0.map(Int32.init) ?? (isSavedChat ? nil : 0) }
            } else if mode.isThreadMode {
                return engine.data.subscribe(Messages.Message(id: data.effectiveTopId))
                    |> map { $0?._asMessage().attributes.lazy.compactMap { $0 as? ReplyThreadMessageAttribute }.first?.count }
            }
            return engine.data.subscribe(
                Messages.MessageCount(peerId: peerId, threadId: data.threadId, tag: []),
                Messages.MessageCount(peerId: peerId, threadId: data.threadId, tag: [], namespace: Namespaces.Message.Local)
            ) |> map { cloud, local in Int32(max(0, (cloud ?? 0) - (data.threadId == 1 ? 0 : 1)) + (local ?? 0)) }
        }
    }

    private var onlineCount: Signal<Int32?, NoError> {
        let members = context.peerChannelMemberCategoriesContextsManager, peerId = chatInteraction.peerId
        return peerView.get() |> map { view -> Bool? in
            guard let peer = peerViewMainPeer(view), peer.isSupergroup || peer.isGigagroup, let data = view.cachedData as? CachedChannelData else { return nil }
            return (data.participantsSummary.memberCount ?? 0) > 200
        } |> distinctUntilChanged |> mapToSignal { isLarge in
            guard let isLarge else { return .single(nil) }
            return (isLarge ? members.recentOnline(peerId: peerId) : members.recentOnlineSmall(peerId: peerId)) |> map(Optional.init)
        }
    }

    private func pinnedMessage(_ page: LoomScreenController) -> Signal<ChatPinnedMessage?, NoError> {
        let context = self.context, holder = chatLocationContextHolder, hiddenChats = HiddenChatsContext.context(for: context.account)
        let floored = chatInteraction.hiddenChatsFloor != nil
        func pins(_ location: ChatLocation, count: Int) -> Signal<ChatHistoryViewUpdate, NoError> {
            preloadedChatHistoryViewForLocation(.Initial(count: count, scrollPosition: nil), context: context, chatLocation: location,
                                                chatLocationContextHolder: holder, tag: .tag(.pinned))
        }
        func counted(_ location: ChatLocation, count: Int) -> Signal<(ChatHistoryViewUpdate, Int?), NoError> {
            let known = TelegramEngine.EngineData.Item.Messages.MessageCount(peerId: location.peerId, threadId: location.threadId, tag: .pinned)
            return combineLatest(pins(location, count: count), context.engine.data.subscribe(known))
        }
        func total(_ view: EngineRawMessageHistoryView, _ known: Int?) -> Int {
            let facts: [String: Value] = [
                "kind": .string("pinnedTotal"), "loaded": .int(view.entries.count), "known": known.map(Value.int) ?? .null, "floored": .bool(floored),
                "earlier": .bool(view.earlierId != nil), "later": .bool(view.laterId != nil), "holeEarlier": .bool(view.holeEarlier), "holeLater": .bool(view.holeLater)
            ]
            return ChatModePolicy.output(facts)?.asInt ?? view.entries.count
        }
        func pinned(_ messages: [EngineRawMessage], at index: Int, of total: Int? = nil) -> ChatPinnedMessage {
            let newer = messages.count - 1 - index
            return ChatPinnedMessage(messageId: messages[index].id, message: messages[index], others: messages.map(\.id), isLatest: newer == 0, index: newer, totalCount: total ?? messages.count)
        }
        let result: Signal<ChatPinnedMessage?, NoError>
        switch mode {
        case .pinned:
            result = chatLocationValue |> mapToSignal { counted($0, count: 90) } |> map { update, known in
                guard case let .HistoryView(view, _, _, _) = update, let first = view.entries.first?.message else { return nil }
                return ChatPinnedMessage(messageId: first.id, message: first, others: view.entries.map(\.message.id), isLatest: true, totalCount: total(view, known))
            }
        case .history, .thread:
            if mode.isThreadMode, case let .thread(data) = chatLocation {
                result = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: data.effectiveTopId)) |> map { $0.map { pinned([$0._asMessage()], at: 0) } }
                break
            }
            let isReady = page.ready.get() |> filter { $0 } |> take(1)
            let updates = chatLocationValue |> mapToSignal { location in
                .single(6) |> then(isReady |> map { _ in 100 }) |> mapToSignal { count in
                    counted(location, count: count) |> filter { if count > 6, case .Loading = $0.0 { return false } else { return true } } |> map { (location.threadId, $0.0, $0.1) }
                }
            }
            result = combineLatest(queue: queue, updates, newestVisibleMessage.get(), dismissedPinnedIds.get()) |> map { update, newest, dismissed in
                guard case let .HistoryView(view, _, _, _) = update.1 else { return nil }
                let messages = view.entries.map(\.message)
                let facts = messages.map { message -> Value in
                    [
                        "sameThread": .bool(update.0 == message.threadId), "accountThread": .bool(message.threadId == context.peerId.toInt64()),
                        "inRange": .bool(newest.map { message.id <= $0 } ?? false), "dismissed": .bool(dismissed.ids.contains(message.id)),
                        "atLimit": .bool(dismissed.tempMaxId.map { message.id >= $0 } ?? false)
                    ]
                }
                let index = ChatModePolicy.output(["kind": .string("pinnedIndex"), "thread": .bool(update.0 != nil), "pins": .list(facts)])?.asInt
                return index.flatMap { messages.indices.contains($0) ? pinned(messages, at: $0, of: total(view, update.2)) : nil }
            }
        default:
            guard let contents = mode.customChatContents else { return .single(nil) }
            result = combineLatest(contents.pinnedMessages, customPinnedIndex.get()) |> map { messages, index in
                messages.isEmpty ? nil : pinned(messages, at: messages.count - 1 - index % messages.count)
            }
        }
        guard let floor = chatInteraction.hiddenChatsFloor else { return result |> distinctUntilChanged }
        return result |> map { $0?.message.map { hiddenChats.isVisibleWithoutHistory($0.id, timestamp: $0.timestamp, floor: floor) } == true ? $0 : nil } |> distinctUntilChanged
    }
}
