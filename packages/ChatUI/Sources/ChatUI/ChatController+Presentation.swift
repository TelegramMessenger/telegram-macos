import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import ChatHistoryModel
import InputTextView
import MediaRecorder
import ChatModeTypes
import TelegramUtils
import LoomCore

extension ChatController {
    func applyPresentation(_ value: ChatPresentationInterfaceState, previous oldValue: ChatPresentationInterfaceState, animated: Bool) {
        guard value !== oldValue else { return }

        if alwaysUseAIRequestId != nil {
            let input = value.effectiveInput
            let expected = alwaysUseAIPreviewDraft ?? oldValue.effectiveInput
            if value.state != .normal || input.inputText != expected.inputText || input.attributes != expected.attributes {
                cancelAlwaysUseAIRequest()
            }
        }

        if value.state != oldValue.state, !entertainmentUpdateScheduled {
            entertainmentUpdateScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.entertainmentUpdateScheduled = false
                guard self.context.bindings.rootNavigation().controller === self.page else { return }
                ChatInputUIHooks.shared.updateEntertainmentSidebar(false)
            }
        }

        if value.interfaceState.editState?.message.id != oldValue.interfaceState.editState?.message.id {
            applyEditMessageChange(value.interfaceState.editState?.message.id)
        }

        let selection = ChatScreenLoomLayout.presentation("selectionPresentation", [
            "selecting": .bool(value.selectionState != nil), "wasSelecting": .bool(oldValue.selectionState != nil),
            "selectionChanged": .bool(value.selectionState != oldValue.selectionState), "reportChanged": .bool(value.reportMode != oldValue.reportMode),
            "tagChanged": .bool(value.searchMode.tag != oldValue.searchMode.tag), "showAll": .bool(value.searchMode.showAll),
            "wasShowingAll": .bool(oldValue.searchMode.showAll)
        ])
        if selection?["presenceChanged"]?.isTruthy == true {
            genericView.loomHistoryList.selectionPresenceChanged()
            if chatInteraction.assistantLayout { relayoutForSelectionColumn(animated: animated) }
        }
        if selection?["actionsChanged"]?.isTruthy == true {
            applySelectionStateChange(value)
        }

        if oldValue.recordingState == nil, value.recordingState != nil, let pause = ChatMediaUIHooks.shared.getAudioPlayer(context)?.pause() {
            isPausedGlobalPlayer = pause
        } else if value.recordingState == nil, oldValue.recordingState != nil, isPausedGlobalPlayer {
            _ = ChatMediaUIHooks.shared.getAudioPlayer(context)?.play()
        }

        applySlowModeChange(value.slowMode)

        if value.inputQueryResult != oldValue.inputQueryResult || value.state != oldValue.state {
            genericView.inputContextHelper.context(with: value.inputQueryResult, for: genericView.view, relativeView: genericView.inputView.textFieldContainer, animated: true, composerView: genericView.composerInputView)
        }

        if value.interfaceState.inputState != oldValue.interfaceState.inputState, appliedInitialHistory {
            page?.handle("draftChanged", [.bool(value.interfaceState.inputState.inputText.isEmpty)])
        }

        if let filter = selection?["historyFilter"]?.asString {
            let content: ChatHistoryLocation = .Scroll(index: .upperBound, anchorIndex: .upperBound, sourceIndex: .upperBound, scrollPosition: .down(true), count: requestCount, animated: true)
            setLocation(.init(content: content, chatLocation: chatLocation, tag: filter == "tag" ? value.searchMode.tag : nil, id: takeNextHistoryLocationId()))
        }

        if value.interfaceState.forwardMessageIds != oldValue.interfaceState.forwardMessageIds {
            forwardMessagesDisposable.set((context.engine.chatMessages(value.interfaceState.forwardMessageIds) |> deliverOnMainQueue).start(next: { [weak self] messages in
                self?.chatInteraction.update(animated: animated) { $0.updatedInterfaceState { $0.withUpdatedForwardMessages(messages) } }
            }))
        }

        if let menu = selection?["menu"]?.asString {
            genericView.bubblesView.setMenuMode(menu == "done" ? .done : .menu)
        }

        if value.effectiveInput != oldValue.effectiveInput || value.botMenu != oldValue.botMenu {
            applyInputQueries(value, previous: oldValue, animated: animated)
        }

        if value.pinnedMessageId != oldValue.pinnedMessageId {
            genericView.history.notifyScrollHandlers()
        }

        let chrome = chromePresentation(value, previous: oldValue)
        if case let .record(sidebar)? = chrome?["sidebar"] {
            updateForumSidebar(value)
            let restored = genericView.updateMonoforumState(state: value.monoforumState, items: value.monoforumTopics, threadId: value.chatLocation.threadId, sidebarMode: sidebar["mode"]?.isTruthy == true, saved: sidebar["saved"]?.isTruthy == true, wasSaved: sidebar["wasSaved"]?.isTruthy == true, inherited: inheritedSidebarOpen, available: forumSidebarController != nil, animated: animated)
            if restored {
                inheritedSidebarOpen = false
            }
            if let page = self.page { ChatUIHooks.shared.updateForumSidebarPane?(context, page, forumSidebarController, genericView.forumSidebarOpen) }
        }

        if chrome?["header"]?.isTruthy == true {
            genericView.bubblesView.updatePresentation(value, force: true)
            genericView.updateHeader(value, animated)
        }

        if value.chatLocation != oldValue.chatLocation {
            setLocation(.Initial(count: requestCount, scrollPosition: .down(true)), chatLocation: value.chatLocation)
            updateAnalyticsScreen(chatLocation: value.chatLocation)
        }
        if chrome?["watchTopics"]?.isTruthy ?? (value.chatLocation.threadId == nil) {
            subscribeForNewTopicEvents(peerId: value.chatLocation.peerId)
        }
        if chrome?["reportSearch"]?.isTruthy == true {
            genericView.updateHistorySearch(value, animated: animated)
        }
        if value.peer != nil && oldValue.peer == nil {
            page?.analyticsPeer = analyticsPeerValue
        }
        if chrome?["emptyHistory"]?.isTruthy == true {
            updateHistoryEmptyItem()
        }
        if let peer = value.peer {
            updateCaptureExclusion(peer.id.isSecretChat)
        }

        if let group = oldValue.peer as? TelegramGroup, group.migrationReference == nil,
           let updatedGroup = value.peer as? TelegramGroup, let upgradedToPeerId = updatedGroup.migrationReference?.peerId,
           navigationController?.controller === self.page {
            let controller = ChatController.makePage(context: context, chatLocation: .peer(upgradedToPeerId))
            navigationController?.removeAll()
            navigationController?.push(controller, false, style: .none)
        }

        if value.recordingState != oldValue.recordingState {
            genericView.updateFloatingColumn(transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
            applyRecordingActivityChange(from: oldValue.recordingState, to: value.recordingState, threadId: value.chatLocation.threadId)
        }

        dismissedPinnedIds.set(ChatDismissedPins(ids: value.interfaceState.dismissedPinnedMessageId, tempMaxId: value.tempPinnedMaxId))
        applyPendingInviteRequests(value, previous: oldValue)

        if let peer = value.mainPeer, let oldPeer = oldValue.mainPeer,
           !peer.isMonoForum,
           (peerIsChannelForum(peer) && !peerIsChannelForum(oldPeer))
            || (!mode.isSavedMessagesThread && oldValue.threadInfo != nil && value.threadInfo == nil && !peer.displayForumAsTabs(splitState: context.layout)) {
            if (navigationController?.stack.count ?? 0) > 1, let page {
                navigationController?.removeImmediately(page)
            } else if mode == .preview {
                navigationController?.modal?.close()
            }
        }
    }

    private func applyEditMessageChange(_ messageId: MessageId?) {
        editingSessionId += 1
        editCurrentMessagePhotoDisposable.set(nil)
        updateMediaDisposable.set(nil)
        chatInteraction.editDisposable.set(nil)
        editedMessageRemovalDisposable.set(nil)
        guard let messageId, messageId.namespace == Namespaces.Message.Cloud || messageId.namespace == Namespaces.Message.ScheduledCloud else { return }
        let removed = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: messageId)) |> filter { $0 == nil } |> take(1) |> deliverOnMainQueue
        let observation = MetaDisposable()
        editedMessageRemovalDisposable.set(observation)
        observation.set(removed.start(next: { [weak self] _ in
            guard let self, self.chatInteraction.presentation.interfaceState.editState?.message.id == messageId else { return }
            self.chatInteraction.cancelEditing(true)
        }))
    }

    private func applySelectionStateChange(_ value: ChatPresentationInterfaceState) {
        let mode = chatInteraction.mode
        loadSelectionMessagesDisposable.set(nil)
        if let selectionState = value.selectionState {
            let messages = chatInteraction.selectionMessages(selectionState.selectedIds)
            let context = self.context
            loadSelectionMessagesDisposable.set((messages |> deliverOnMainQueue).start(next: { [weak self] messages, sendNow in
                guard let self, self.chatInteraction.presentation.selectionState == selectionState else { return }
                let allowed = !messages.isEmpty && !context.isFrozen
                let canDelete = allowed && messages.allSatisfy { canDeleteMessage($0, account: context.account, chatLocation: value.chatLocation, mode: mode) }
                let canForward = allowed && messages.allSatisfy { canForwardMessage($0, chatInteraction: self.chatInteraction) }
                self.chatInteraction.update { $0.withUpdatedBasicActions((canDelete, canForward), sendNow: sendNow) }
            }))
        } else {
            DispatchQueue.main.async { [weak self] in
                guard self?.chatInteraction.presentation.selectionState == nil else { return }
                self?.chatInteraction.update { $0.withUpdatedBasicActions((false, false)) }
            }
        }
        _ = window?.makeFirstResponder(value.selectionState != nil ? selectManager : firstResponder())
        genericView.loomHistoryList.floatingAvatars.invalidate(animated: false)
    }

    private func applySlowModeChange(_ slowMode: SlowMode?) {
        if let until = slowMode?.validUntil, until > context.timestamp {
            let signal = Signal<Void, NoError>.single(()) |> then(.single(()) |> delay(0.2, queue: .mainQueue()) |> restart)
            slowModeDisposable.set(signal.start(next: { [weak self] in
                guard let self else { return }
                let timestamp = self.context.timestamp
                let timeout: Int32? = until <= timestamp ? nil : until - timestamp
                guard let current = self.chatInteraction.presentation.slowMode, current.timeout != timeout else { return }
                self.chatInteraction.update { $0.updateSlowMode { $0?.withUpdatedTimeout(timeout) } }
            }))
        } else {
            slowModeDisposable.set(nil)
            if slowMode?.timeout != nil {
                DispatchQueue.main.async { [weak self] in
                    self?.chatInteraction.update { $0.updateSlowMode { $0?.withUpdatedTimeout(nil) } }
                }
            }
        }
    }

    private func bindMainQueryState<Key, Result>(_ storage: ReferenceWritableKeyPath<ChatController, (Key, Disposable)?>, key: Key, signal: Signal<Result, NoError>, apply: @escaping (ChatController, Result) -> Void) {
        self[keyPath: storage]?.1.dispose()
        var inScope = true
        var inScopeResult: Result?
        let disposable = (signal |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            if Thread.isMainThread && inScope {
                inScope = false
                inScopeResult = result
            } else {
                apply(self, result)
            }
        })
        self[keyPath: storage] = (key, disposable)
        inScope = false
        if let inScopeResult {
            apply(self, inScopeResult)
        }
    }

    private func applyInputQueries(_ value: ChatPresentationInterfaceState, previous oldValue: ChatPresentationInterfaceState, animated: Bool) {
        let input = value.effectiveInput
        if let (stringRange, types, _) = textInputStateContextQueryRangeAndType(input, includeContext: false), types.contains(.swapEmoji),
           case let range = NSRange(string: input.inputText, range: stringRange), !input.isAnimatedEmoji(at: range) {
            let signal = InputSwapSuggestionsPanelItems(String(input.inputText[stringRange]), peerId: chatInteraction.peerId, context: chatInteraction.interactionContext) |> deliverOnMainQueue
            inputSwapDisposable.set(signal.start(next: { [weak self] files in
                self?.genericView.updateTextInputSuggestions(files, range: range, animated: animated)
            }))
        } else {
            genericView.updateTextInputSuggestions([], range: NSMakeRange(0, 0), animated: animated)
            inputSwapDisposable.set(nil)
        }

        guard let (updatedContextQueryState, updatedContextQuerySignal) = contextQueryResultStateForChatInterfacePresentationState(value, context: context, currentQuery: contextQueryState?.0) else { return }
        bindMainQueryState(\.contextQueryState, key: updatedContextQueryState, signal: updatedContextQuerySignal) { controller, result in
            controller.chatInteraction.update(animated: animated) { $0.updatedInputQueryResult(result) }
        }

        var disableEditingPreview: ((String) -> Void)?
        if let editState = value.interfaceState.editState, oldValue.interfaceState.editState?.message.id != editState.message.id,
           editState.inputState.inputText == ChatEditState(message: editState.message).inputState.inputText {
            disableEditingPreview = { [weak self] url in
                self?.chatInteraction.update { $0.updatedInterfaceState { $0.updatedEditState { $0?.withUpdatedDisableUrlPreview(url) } } }
            }
        }

        let updateUrl = urlPreviewStateForChatInterfacePresentationState(chatInteraction.presentation, context: context, currentQuery: urlPreviewQueryState?.0, disableEditingPreview: disableEditingPreview)
            |> delay(input.inputText.isEmpty ? 0.0 : 0.1, queue: .mainQueue())
            |> deliverOnMainQueue
        updateUrlDisposable.set(updateUrl.start(next: { [weak self] result in
            guard let self, let (updatedUrlPreviewUrl, updatedUrlPreviewSignal) = result else { return }
            self.bindMainQueryState(\.urlPreviewQueryState, key: updatedUrlPreviewUrl, signal: updatedUrlPreviewSignal) { controller, resolve in
                controller.chatInteraction.update(animated: true) { state in
                    state.updatedUrlPreview(updatedUrlPreviewUrl.flatMap { url in resolve(state.urlPreview?.1).map { (url, $0) } })
                }
            }
        }))
    }

    private func chromePresentation(_ value: ChatPresentationInterfaceState, previous oldValue: ChatPresentationInterfaceState) -> LoomRecord? {
        func sidebarKind(_ kind: ChatSidebarKind?) -> Value {
            switch kind {
            case .forum: return .string("forum")
            case .savedMessages: return .string("saved")
            case .channelMessages: return .string("channel")
            case nil: return .null
            }
        }
        func topicMode(_ mode: MonoforumUIState?) -> Value {
            switch mode {
            case .vertical: return .string("vertical")
            case .horizontal: return .string("horizontal")
            case .sidebar: return .string("sidebar")
            case nil: return .null
            }
        }
        return ChatScreenLoomLayout.presentation("chromePresentation", [
            "sidebar": sidebarKind(chatSidebarKind(value)), "oldSidebar": sidebarKind(chatSidebarKind(oldValue)),
            "createTopics": ((value.mainPeer as? TelegramChannel)?.hasPermission(.createTopics)).map(Value.bool) ?? .null,
            "oldCreateTopics": ((oldValue.mainPeer as? TelegramChannel)?.hasPermission(.createTopics)).map(Value.bool) ?? .null,
            "topicMode": topicMode(value.monoforumState), "oldTopicMode": topicMode(oldValue.monoforumState),
            "topicsChanged": .bool(value.monoforumTopics != oldValue.monoforumTopics), "locationChanged": .bool(value.chatLocation != oldValue.chatLocation),
            "title": (value.mainPeer?.displayTitle).map(Value.string) ?? .null, "oldTitle": (oldValue.mainPeer?.displayTitle).map(Value.string) ?? .null,
            "thread": value.chatLocation.threadId.map { .string(String($0)) } ?? .null,
            "oldThread": oldValue.chatLocation.threadId.map { .string(String($0)) } ?? .null,
            "hidePin": .bool(value.hidePinnedMessage), "oldHidePin": .bool(oldValue.hidePinnedMessage), "reportChanged": .bool(value.reportMode != oldValue.reportMode),
            "historyCount": value.historyCount.map(Value.int) ?? .null, "oldHistoryCount": oldValue.historyCount.map(Value.int) ?? .null,
            "peer": .bool(value.peer != nil), "oldPeer": .bool(oldValue.peer != nil),
            "inaccessible": .bool(value.isNotAccessible), "oldInaccessible": .bool(oldValue.isNotAccessible),
            "paidChanged": .bool(value.sendPaidMessageStars != oldValue.sendPaidMessageStars),
            "headerFacts": .list([
                value.searchMode != oldValue.searchMode, value.pinnedMessageId != oldValue.pinnedMessageId, value.peerStatus != oldValue.peerStatus,
                value.interfaceState.dismissedPinnedMessageId != oldValue.interfaceState.dismissedPinnedMessageId, value.initialAction != oldValue.initialAction,
                value.restrictionInfo != oldValue.restrictionInfo, value.groupCall != oldValue.groupCall,
                value.inviteRequestsPendingPeers != oldValue.inviteRequestsPendingPeers, value.threadInfo?.isClosed != oldValue.threadInfo?.isClosed,
                value.translateState != oldValue.translateState, value.savedMessageTags != oldValue.savedMessageTags,
                value.connectedBot != oldValue.connectedBot, value.adMessage != oldValue.adMessage,
                value.removePaidMessageFeeData != oldValue.removePaidMessageFeeData, value.managedBotNeedsPhoto != oldValue.managedBotNeedsPhoto
            ].map(Value.bool))
        ])
    }

    private func applyRecordingActivityChange(from oldState: ChatRecordingState?, to newState: ChatRecordingState?, threadId: Int64?) {
        let mode = chatInteraction.mode
        if let state = newState {
            let activity: PeerInputActivity = state is ChatRecordingAudioState ? .recordingVoice : .recordingInstantVideo
            let recursive = (Signal<Void, NoError>.single(()) |> then(.single(()) |> suspendAwareDelay(4, queue: .mainQueue()))) |> restart
            recordActivityDisposable.set(recursive.start(next: { [weak self] in
                guard let self, self.chatInteraction.peerIsAccountPeer else { return }
                self.context.account.updateLocalInputActivity(peerId: .init(peerId: self.chatLocation.peerId, category: mode.activityCategory(threadId)), activity: activity, isPresent: true)
            }))
        } else if let state = oldState {
            let activity: PeerInputActivity = state is ChatRecordingAudioState ? .recordingVoice : .recordingInstantVideo
            if chatInteraction.peerIsAccountPeer {
                context.account.updateLocalInputActivity(peerId: .init(peerId: chatLocation.peerId, category: mode.activityCategory(threadId)), activity: activity, isPresent: false)
            }
            recordActivityDisposable.set(nil)
            if let state = state as? ChatRecordingVideoState, !state.isCancelled, let view = videoRecorderModal?.screen.loomView,
               let element = view.element(id: "preview"), let previewView = view.nativeView(for: element), let window = previewView.window {
                let snapshot = state.pipeline.thumbnail.flatMap { thumbnail -> CGImage? in
                    let side = min(thumbnail.width, thumbnail.height)
                    return thumbnail.cropping(to: CGRect(x: (thumbnail.width - side) / 2, y: (thumbnail.height - side) / 2, width: side, height: side))
                }
                chatInteraction.mediaSendFlight?.launch(ChatMediaSendFlightSource(rect: previewView.convert(previewView.bounds, to: nil), snapshot: snapshot, cornerRadius: previewView.bounds.width / 2, sourceLayer: previewView.layer, window: window))
            }
        }
    }

    private func applyPendingInviteRequests(_ value: ChatPresentationInterfaceState, previous oldValue: ChatPresentationInterfaceState) {
        if value.inviteRequestsPending != oldValue.inviteRequestsPending,
           let count = value.inviteRequestsPending, count > 0,
           !chatInteraction.presentation.isTopicMode,
           let peer = value.peer as? TelegramChannel, peer.groupAccess.canCreateInviteLink {
            let peerId = chatLocation.peerId
            let current = tempImportersContext ?? {
                let importersContext = context.engine.peers.peerInvitationImporters(peerId: peerId, subject: .requests(query: nil))
                importersContext.loadMore()
                return importersContext
            }()
            tempImportersContext = current
            tempImportersContextDisposable.set((current.state |> filter { !$0.isLoadingMore } |> deliverOnMainQueue).start(next: { [weak self] state in
                let check = FastSettings.canBeShownPendingRequests(state.importers.compactMap { $0.peer.peer?.id }, for: peerId)
                if check || state.importers.isEmpty {
                    self?.chatInteraction.update { $0.withUpdatedInviteRequestsPendingPeers(state.importers) }
                }
            }))
        } else if value.inviteRequestsPending == nil || value.inviteRequestsPending == 0 {
            tempImportersContext = nil
            tempImportersContextDisposable.set(nil)
        }
    }
}
