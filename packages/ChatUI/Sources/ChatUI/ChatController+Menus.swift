import ChatModeTypes
import ChatCore
import Foundation
import LoomUI; import PlatformServices
import Postbox
import TelegramCore
import SwiftSignalKit
import LockdownDialogs
import ChatHistoryModel
import FeatureNavigation
import InputDataUI
import InAppSettings
import TelegramContext
import TelegramUtils
import LoomCore

private extension TelegramEngine {
    func clearScheduledMessages(peerId: PeerId, threadId: Int64?) -> Signal<Void, NoError> {
        guard let threadId else {
            return messages.clearHistoryInteractively(peerId: peerId, threadId: nil, type: .scheduledMessages)
        }
        return account.postbox.transaction { transaction in
            var ids: [MessageId] = []
            for namespace in Namespaces.Message.allScheduled {
                transaction.withAllMessages(peerId: peerId, namespace: namespace) { message in
                    if message.threadId == threadId { ids.append(message.id) }
                    return true
                }
            }
            return ids
        } |> mapToSignal { self.messages.deleteMessagesInteractively(messageIds: $0, type: .forLocalPeer) }
    }
}

extension ChatController {
    func buildChatActionsMenu() -> LoomMenuHost? {
        let context = self.context
        let chatLocation = self.chatLocation

        guard !context.isFrozen else {
            return nil
        }

        let chatInteraction = self.chatInteraction
        var facts: [String: Value] = [:]
        var actions: [String: () -> Void] = [:]
        var customRows: [String: [ContextMenuItem]] = [:]

        if let user = chatInteraction.presentation.mainPeer as? TelegramUser,
           let botInfo = user.botInfo,
           botInfo.flags.contains(.hasForum),
           user.restrictionText(context.contentSettings) == nil {
            facts["botForum"] = .record(["managedByUser": .bool(botInfo.flags.contains(.forumManagedByUser))])
            actions["search"] = { [weak self] in
                self?.chatInteraction.update { current in
                    current.updatedSearchMode(.init(inSearch: true))
                }
                self?.genericView.applySearchResponder()
            }
            actions["createTopic"] = { [weak self] in
                self?.chatInteraction.updateChatLocationThread(Message.newTopicThreadId)
            }
        } else {
            guard let peerView = self.currentPeerView, peerViewMainPeer(peerView)?.restrictionText(context.contentSettings) == nil else {
                return nil
            }
            buildChatActionsFacts(&facts, actions: &actions, customRows: &customRows, peerView: peerView)
        }

        let items = LoomMenuHost.items("chat.actions.menu", bundle: .module, data: .record(LoomRecord(facts)), custom: { fields in
            customRows[fields["custom"]?.text ?? ""] ?? []
        }, pick: { id in
            actions[id.asList.map { $0.map { $0.text }.joined(separator: ":") } ?? id.text]?()
        })
        guard !items.isEmpty else {
            return nil
        }
        return LoomMenuHost.menu(items, betterInside: true)
    }

    private func buildChatActionsFacts(_ facts: inout [String: Value], actions: inout [String: () -> Void], customRows: inout [String: [ContextMenuItem]], peerView: PeerView) {
        let context = self.context
        let chatLocation = self.chatLocation
        let chatInteraction = self.chatInteraction
        let mode = self.mode
        let peerId = chatLocation.peerId

        actions["edit"] = { [weak self] in
            self?.toggleSelection()
        }

        switch mode {
        case .scheduled:
            facts["mode"] = .string("scheduled")
            actions["clearScheduled"] = {
                LoomAppUI.ask(L.chat.contextClearScheduledConfirmInfo, title: L.chat.contextClearScheduledConfirmHeader, ok: L.chat.contextClearScheduledConfirmOK, for: context.window) { answer in
                    guard answer.ok else { return }
                    confirmLockdownDestructiveAction(for: context.window, scope: .extended, title: L.chat.contextClearScheduledConfirmHeader, information: L.chat.contextClearScheduledConfirmInfo, action: L.chat.contextClearScheduledConfirmOK) { confirmed in
                        guard confirmed else { return }
                        _ = context.engine.clearScheduledMessages(peerId: peerId, threadId: chatLocation.threadId).start()
                    }
                }
            }
        case .history:
            facts["mode"] = .string("history")
            if let peer = peerViewMainPeer(peerView), peerIsChannelForum(peer) && peer.displayForumAsTabs(splitState: context.layout) && chatSidebarKind(chatInteraction.presentation) != .forum {
                facts["forumTab"] = .bool(true)
                actions["newTopic"] = {
                    ChatUIHooks.shared.createForumTopic(peer.id, context)
                }
            }
            if case let .peer(peerId) = chatLocation {
                facts["locationPeer"] = .bool(true)
                facts["repliesChat"] = .bool(peerId == repliesPeerId)
                actions["info"] = { [weak self] in
                    self?.chatInteraction.openInfo(peerId, false, nil, nil)
                }
                if let notificationSettings = peerView.notificationSettings as? TelegramPeerNotificationSettings, !self.isAdChat,
                   chatInteraction.peerId != context.peerId, chatSidebarKind(chatInteraction.presentation) == nil {
                    let isMuted = PeerMuteRules.isMuted(notificationSettings, byDefault: chatInteraction.presentation.mutedByDefault, serverNow: context.timestamp)
                    facts["muted"] = .bool(isMuted)
                    actions["notifications"] = { [weak self] in
                        self?.chatInteraction.toggleNotifications(isMuted)
                    }
                }
                if let peer = peerView.peers[peerView.peerId], let mainPeer = peerViewMainPeer(peerView), !mainPeer.isMonoForum {
                    buildChatActionsPeerFacts(&facts, actions: &actions, peerView: peerView, peer: peer, mainPeer: mainPeer)
                }
            }
        case .pinned:
            facts["mode"] = .string("pinned")
        case .thread:
            facts["mode"] = .string("thread")
            if let threadId = chatLocation.threadId, let threadData = chatInteraction.presentation.threadInfo, let peer = chatInteraction.peer {
                facts["thread"] = .record([
                    "manages": .bool(threadData.isOwnedByMe || peer.isAdmin),
                    "savedThread": .bool(mode.isSavedMessagesThread),
                    "closed": .bool(threadData.isClosed),
                    "general": .bool(threadId == 1),
                ])
                actions["toggleTopic"] = {
                    _ = context.engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: !threadData.isClosed).start()
                }
                actions["deleteTopic"] = {
                    _ = ChatCore.removeChatInteractively(context: context, peerId: peerId, threadId: threadId, offerDeleteForAll: true).start()
                }
            }
        case let .customChatContents(contents):
            let header = contents.headerMenuItems
            facts["mode"] = .string("custom")
            facts["headerItems"] = .bool(!header.isEmpty)
            if case .aiAssistant = contents.kind {
                facts["assistant"] = .bool(true)
            }
            customRows["header"] = header
        case let .customLink(contents):
            facts["mode"] = .string("customLink")
            actions["editLinkName"] = {
                contents.editName?()
            }
        case .preview:
            facts["mode"] = .string("preview")
        }

        buildSidebarFacts(&facts, actions: &actions, peerView: peerView)
        if let translation = chatTranslationMenuItem(chatInteraction: chatInteraction) {
            facts["translation"] = .bool(true)
            customRows["translation"] = [translation]
        }
        if mode == .history, let plugins = ChatPluginHooks.chatMenu?(context, peerId), !plugins.isEmpty {
            facts["plugins"] = .bool(true)
            customRows["plugins"] = plugins
        }
    }

    private func buildSidebarFacts(_ facts: inout [String: Value], actions: inout [String: () -> Void], peerView: PeerView) {
        let context = self.context, state = chatInteraction.presentation
        guard let kind = chatSidebarKind(state), let channel = peerViewMainPeer(peerView) as? TelegramChannel else { return }
        let peerId = channel.id, isForum = kind == .forum
        let isMuted = PeerMuteRules.isMuted(peerView.notificationSettings, byDefault: state.mutedByDefault, serverNow: context.timestamp)
        facts["sidebar"] = .record(["messages": .bool(!isForum), "muted": .bool(isMuted), "createTopics": .bool(isForum && channel.hasPermission(.createTopics)),
                                    "inviteMembers": .bool(isForum && channel.hasPermission(.inviteMembers))])
        actions["muteAll"] = { _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: nil, muteInterval: PeerMuteRules.Change.toggle(isMuted: isMuted).muteInterval).start() }
        actions["readAll"] = { _ = context.engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: false).start() }
        actions["addMembers"] = { [weak self] in self?.run(.addMembers, ChatUIHooks.shared.addForumMembers?(context, peerId)) }
        actions["createForumTopic"] = { [weak self] in
            guard let self, !context.isFrozen, context.bindings.rootNavigation().controller === self.page,
                  (self.chatInteraction.presentation.mainPeer as? TelegramChannel)?.hasPermission(.createTopics) == true else { return }
            if self.genericView.forumSidebarOpen { self.forumSidebarController?.handle("createTopic") } else { ChatUIHooks.shared.createForumTopic(peerId, context) }
        }
    }

    private func buildChatActionsPeerFacts(_ facts: inout [String: Value], actions: inout [String: () -> Void], peerView: PeerView, peer: Peer, mainPeer: Peer) {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId = chatLocation.peerId
        var activeCall = (peerView.cachedData as? CachedGroupData)?.activeCall
        activeCall = activeCall ?? (peerView.cachedData as? CachedChannelData)?.activeCall
        let canDeleteForAll: Bool? = (peerView.cachedData as? CachedChannelData)?.flags.contains(.canDeleteHistory)
        var isLiveStream = false
        if let peer = peer as? TelegramChannel {
            isLiveStream = peer.isChannel || peer.flags.contains(.isGigagroup)
        }
        let kind: String = peer.isGroup ? "group" : peer.isChannel ? "channel" : peer.isSupergroup ? "supergroup" : "chat"
        let canExport = self.chatInteraction.hiddenChatsFloor == nil && ChatNavigationHooks.shared.canExportChat(peer, peerView.cachedData)
        let paidMessages = chatInteraction.presentation.sendPaidMessageStars != nil
        let canManageTimer = peer.canManageDestructTimer && context.peerId != peer.id
        var record: [String: Value] = [
            "voiceChat": .bool(peer.groupAccess.canMakeVoiceChat),
            "liveStream": .bool(isLiveStream),
            "user": .bool(peer.isUser),
            "me": .bool(peer.id == context.peerId),
            "bot": .bool(peer.isBot),
            "servicePeer": .bool(isServicePeer(peer)),
            "paidMessages": .bool(paidMessages),
            "exportTitle": canExport ? Value.string(ChatNavigationHooks.shared.chatExportMenuTitle()) : Value.null,
            "clearHistory": .bool(peer.canClearHistory || canManageTimer),
            "kind": .string(kind),
        ]
        if canManageTimer, !isServicePeer(peer), !peer.isSecretChat, !paidMessages {
            var selected: Int32 = 0
            var values: [Int32] = [0, .secondsInDay, .secondsInWeek, .secondsInMonth]
            if let timeout = chatInteraction.presentation.messageSecretTimeout?.timeout {
                if !values.contains(timeout.effectiveValue) {
                    values.append(timeout.effectiveValue)
                }
                selected = timeout.effectiveValue
            }
            record["timer"] = .record([
                "selected": .int(Int(selected)),
                "values": .list(values.map { .record(["value": .int(Int($0)), "label": .string($0 == 0 ? "" : autoremoveLocalized(Int($0)))]) }),
            ])
            for value in values {
                actions["timer:\(value)"] = {
                    _ = pendingToast(context.engine.peers.setChatMessageAutoremoveTimeoutInteractively(peerId: peerId, timeout: value == 0 ? nil : value), for: context.window).start()
                }
            }
        }
        facts["peer"] = .record(LoomRecord(record))
        actions["voiceChat"] = { [weak self] in
            self?.makeVoiceChat(activeCall, callJoinPeerId: nil)
        }
        actions["videoCall"] = { [weak self] in
            self?.chatInteraction.call(isVideo: true)
        }
        actions["createGroup"] = { [weak self] in
            self?.createGroup()
        }
        actions["background"] = { [weak self] in
            self?.showChatThemeSelector()
        }
        actions["export"] = {
            ChatNavigationHooks.shared.showChatExport(context, mainPeer)
        }
        actions["autoDelete"] = {
            clearHistory(context: context, peer: peer, mainPeer: mainPeer, canDeleteForAll: canDeleteForAll)
        }
        actions["clearHistory"] = {
            clearHistory(context: context, peer: peer, mainPeer: mainPeer, canDeleteForAll: canDeleteForAll)
        }
        actions["leave"] = { [weak self] in
            self?.removeChatInteractively()
        }
    }

    func openPhotoFromHeader() {
        let bubbles = genericView.bubblesView
        if bubbles.hasStories {
            guard uiState.header.stories != nil else { return }
            let peerId = chatInteraction.peerId
            ChatUIHooks.shared.showStoriesObserved(context, false, .init(peerId: peerId, id: nil, messageId: nil, transitionSlot: { [weak self] peerId, _, _ in
                return self?.chatInteraction.peerId == peerId ? self?.genericView.bubblesView.storyTransitionSlot : nil
            }, setProgress: { [weak self] signal in
                guard let self else { return }
                SetOpenStoryDisposable(self.genericView.bubblesView.pushStoryLoading(signal: signal))
            }), true, analyticsContext: chatInteraction.captureAnalyticsContext(sourcePeerId: peerId))
        } else if chatInteraction.mode == .history, chatInteraction.peerId != chatInteraction.interactionContext.peerId,
                  let peer = chatInteraction.presentation.mainPeer, let large = peer.largeProfileImage {
            chatInteraction.interactionContext.openGallery(.photos(peer.id, stableId: large.resource.id.stringRepresentation), from: bubbles)
        }
    }

    func updateBubblesBackButton() {
        guard isLoaded() else { return }
        let header = genericView.bubblesView, nav = navigationController, stacked = usesChatStackBack
        let empty = nav?.previousController.map(FeatureNavigationHooks.shared.isEmptyChatController) ?? false
        let action = ChatModePolicy.output([
            "kind": .string("headerBack"), "stackBack": .bool(stacked), "depth": .int(nav?.stack.count ?? 0),
            "single": .bool(context.layout == .single), "empty": .bool(empty), "preview": .bool(mode == .preview)
        ])?.asString
        let close = action == "close", back = close || action == "back"
        guard header.hasBackButton != back || header.isCloseButton != close else { return }
        header.hasBackButton = back
        header.isCloseButton = close
        if stacked { header.updateHeaderLayout?(false) }
    }

    func openPeerInfoFromHeader() {
        let chatInteraction = self.chatInteraction
        if chatInteraction.mode.customChatContents?.openHeaderProfile(in: navigationController) == true {
            return
        }
        if let action = chatInteraction.mode.customChatContents?.headerTitleAction {
            action()
            return
        }
        let origin = chatInteraction.captureAnalyticsContext()
        if chatInteraction.mode == .history {
            guard chatInteraction.presentation.reportMode == nil, chatInteraction.peerId != repliesPeerId else { return }
            if chatInteraction.peerId == chatInteraction.interactionContext.peerId {
                if openSavedDirectory() { return }
                let context = chatInteraction.interactionContext
                pushPeerMedia(from: nil, context: context, peerId: chatInteraction.peerId, thread: nil, inherited: origin)
            } else {
                switch chatInteraction.chatLocation {
                case let .peer(peerId):
                    chatInteraction.openInfoObserved(peerId, false, nil, nil, analyticsContext: origin)
                case let .thread(data):
                    chatInteraction.openInfoObserved(data.isMonoforumPost ? PeerId(data.threadId) : data.peerId, false, nil, nil, analyticsContext: origin)
                }
            }
        } else if chatInteraction.mode == .preview {
            var peerId = chatInteraction.peerId
            var threadInfo: ThreadInfo?
            if case let .thread(data) = chatInteraction.chatLocation, data.threadId != Message.newTopicThreadId {
                if data.isMonoforumPost || data.peerId == context.peerId {
                    peerId = PeerId(data.threadId)
                } else {
                    threadInfo = ThreadInfo(message: data, isChannelPost: false, isMonoforumPost: data.isMonoforumPost, isEmpty: false, contextHolder: chatLocationContextHolder)
                }
            }
            navigationController?.modal?.close()
            ChatUIHooks.shared.pushPeerInfoObserved(nil, context, peerId, threadInfo, nil, nil, nil, analyticsContext: origin)
        } else if chatInteraction.presentation.isTopicMode {
            chatInteraction.openInfoObserved(chatInteraction.peerId, false, nil, nil, analyticsContext: origin)
        } else if chatInteraction.mode.isSavedMessagesThread, let threadId = chatInteraction.chatLocation.threadId {
            chatInteraction.openInfoObserved(PeerId(threadId), false, nil, nil, analyticsContext: origin)
        }
    }

    func removeChatInteractively() {
        let context = self.context
        let signal = ChatCore.removeChatInteractively(context: context, peerId: chatInteraction.peerId, offerDeleteForAll: true) |> filter { $0 } |> mapToSignal { _ -> Signal<ChatLocation?, NoError> in
            return context.globalPeerHandler.get() |> take(1)
        } |> deliverOnMainQueue

        run(.deleteChat, signal.start(next: { [weak self] location in
            if location == self?.chatInteraction.chatLocation {
                self?.context.bindings.rootNavigation().close()
            }
        }))
    }

    func createGroup() {
        ChatUIHooks.shared.createGroupDirectly(context, [self.chatLocation.peerId])
    }

    func groupCallJoiner(_ activeCall: CachedChannelData.ActiveCall, peerId: PeerId, info: GroupCallInfo?, joinHash: String?) -> (PeerId, Date?, Bool) -> Void {
        let context = self.context
        return { joinAs, _, _ in
            _ = ChatUIHooks.shared.requestOrJoinGroupCall(context, peerId, joinAs, activeCall, info, joinHash, nil).start(next: { result in
                switch result {
                case let .samePeer(callContext), let .success(callContext):
                    ChatNavigationHooks.shared.applyGroupCallResult(context.sharedContext, callContext)
                    if case .samePeer = result, let joinHash {
                        callContext.joinAsSpeakerIfNeeded(joinHash)
                    }
                default:
                    LoomAppUI.info(L.error.anError, for: context.window)
                }
            })
        }
    }

    func makeVoiceChat(_ current: CachedChannelData.ActiveCall?, callJoinPeerId: PeerId?) {
        let context = self.context
        let peerId = self.chatLocation.peerId
        if let activeCall = current {
            let join = groupCallJoiner(activeCall, peerId: peerId, info: nil, joinHash: nil)
            
            if let callJoinPeerId = callJoinPeerId {
                join(callJoinPeerId, nil, false)
            } else {
                ChatNavigationHooks.shared.selectGroupCallJoiner(context, peerId, join)
            }
        } else {
            ChatUIHooks.shared.createVoiceChat(context, peerId, true)
        }
    }

}
