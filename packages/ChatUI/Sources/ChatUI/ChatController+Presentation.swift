import TelegramCore; import TelegramEngineBackend; import InputDataUI
import TelegramMedia
import SwiftSignalKit
import InAppSettings
import ChatHistoryModel
import Foundation; import InputTextView
import MediaRecorder
import ChatModeTypes
import TelegramUtils
import LoomCore; import LoomUI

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
                self.context.bindings.panes?.focusEmoji(FastSettings.sidebarShown, animated: false)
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

        if oldValue.recordingState == nil, value.recordingState != nil, let pause = APController.current(context)?.pause() {
            isPausedGlobalPlayer = pause
        } else if value.recordingState == nil, oldValue.recordingState != nil, isPausedGlobalPlayer {
            _ = APController.current(context)?.play()
        }

        applySlowModeChange(value.slowMode)

        if value.inputQueryResult != oldValue.inputQueryResult || value.state != oldValue.state {
            genericView.inputContextHelper.context(with: value.inputQueryResult, for: genericView.view, relativeView: genericView.inputView.textFieldContainer, animated: true,
                                                   anchor: { [weak input = genericView.inputView] in input?.popupAnchor ?? .zero }, mount: { [weak self] in self?.genericView.screenHost.slots.mount(LoomSplitSlot($0), slot: .input) })
        }

        if value.interfaceState.inputState != oldValue.interfaceState.inputState, appliedInitialHistory {
            page?.handle("draftChanged", [.bool(value.interfaceState.inputState.inputText.isEmpty)])
        }

        if let filter = selection?["historyFilter"]?.asString {
            let content: ChatHistoryLocation = .Scroll(index: .upperBound, anchorIndex: .upperBound, sourceIndex: .upperBound, scrollPosition: .down(true), count: requestCount, animated: true)
            showHistory(content, tag: filter == "tag" ? value.searchMode.tag : nil)
        }

        let composer = value.interfaceState, ids = composer.composerMessageIds, engine = context.engine
        if ids != oldValue.interfaceState.composerMessageIds, mode.customChatContents == nil {
            let known = ids.compactMap { $0 }, asked = Set(known.filter { $0.namespace == Namespaces.Message.Cloud })
            let found: Signal<Set<EngineMessage.Id>, NoError> = engine.messages.getMessagesLoadIfNecessary(Array(asked)) |> map { result -> Set<EngineMessage.Id> in if case let .result(found) = result { Set(found.map(\.id)) } else { asked } } |> `catch` { _ in .single([]) }
            var seen = Set((composer.forwardMessages + [composer.replyMessage].compactMap { $0 }).map(\.id))
            run(.composerMessages, (combineLatest(engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Messages(ids: Set(known))), .single(asked) |> then(asked.isEmpty ? .complete() : found)) |> deliverOnMainQueue).start(next: { [weak self] messages, expected in
                seen.formUnion(messages.keys)
                self?.chatInteraction.update(animated: animated) { $0.updatedInterfaceState { $0.composerMessageIds == ids ? $0.withComposerMessages(messages, kept: expected.subtracting(seen).union(messages.keys)) : $0 } }
            }))
        }

        if let menu = selection?["menu"]?.asString {
            genericView.bubblesView.setMenuMode(menu == "done" ? .done : .menu)
        }

        if value.effectiveInput != oldValue.effectiveInput || value.botMenu != oldValue.botMenu {
            applyInputQueries(value, previous: oldValue, animated: animated)
        }

        if appliedInitialHistory, value.pinnedMessageId != oldValue.pinnedMessageId || value.translateState != oldValue.translateState {
            genericView.history.notifyScrollHandlers()
        }

        let chrome = chromePresentation(value, previous: oldValue)
        if case let .record(sidebar)? = chrome?["sidebar"] {
            updateForumSidebar(value)
            let restored = genericView.updateMonoforumState(state: value.monoforumState, items: value.monoforumTopics, threadId: value.chatLocation.threadId, sidebarMode: sidebar["mode"]?.isTruthy == true, saved: sidebar["saved"]?.isTruthy == true, wasSaved: sidebar["wasSaved"]?.isTruthy == true, inherited: inheritedSidebarOpen, available: forumSidebarController != nil, animated: animated)
            if restored { inheritedSidebarOpen = false }
            if let page = self.page { context.bindings.panes?.setTopics(owner: page, page: forumSidebarController, open: genericView.forumSidebarOpen) }
        }

        if chrome?["header"]?.isTruthy == true {
            genericView.bubblesView.updatePresentation(value, force: true)
            genericView.updateHeader(value, animated)
            if appliedInitialHistory && value.searchMode.inSearch && !oldValue.searchMode.inSearch { genericView.header.applySearchResponder(animated: false) }
        }

        if value.chatLocation != oldValue.chatLocation {
            if loader?.machine.request?.chatLocation != value.chatLocation {
                showHistory(.Initial(count: requestCount, scrollPosition: .down(true)), chatLocation: value.chatLocation, tag: loader?.tag)
            }
            updateAnalyticsScreen(chatLocation: value.chatLocation)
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

        if let group = oldValue.peer as? TelegramGroup, group.migrationReference == nil, let supergroup = (value.peer as? TelegramGroup)?.migrationReference?.peerId {
            openSupergroup(supergroup)
        }
        if value.formerGroup != oldValue.formerGroup, appliedInitialHistory { chatInteraction.takeDraft() }

        if value.recordingState != oldValue.recordingState {
            genericView.syncScreenChrome(animated ? "panels" : .null)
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

    private func openSupergroup(_ peerId: EnginePeer.Id) {
        let state = chatInteraction.presentation.recordingState
        let recording = state?.isRoundVideo == true || chatInteraction.voiceTranscription?.isActive == true ? nil : state
        guard navigationController?.controller === page, recording != nil || page?.asksBeforeLeaving(isReplaced: false, then: { [weak self] in self?.openSupergroup(peerId) }) != true else { return }
        let controller = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) as! LoomScreenController
        let next = ChatController.binding(controller)?.chatInteraction
        if let next { chatInteraction.giveDraft(to: next) }
        chatInteraction.update(animated: false) { $0.withoutRecordingState() }
        navigationController?.push(controller, false, style: .none, clearStack: true)
        recording?.autohold = true
        if let recording { next?.update(animated: false) { $0.withRecordingState(recording) } }
    }

    private func applyEditMessageChange(_ messageId: EngineMessage.Id?) {
        editingSessionId += 1
        cancel(.editedPhoto)
        cancel(.editedMedia)
        cancel(.editedMessage)
        guard let messageId, messageId.namespace == Namespaces.Message.Cloud || messageId.namespace == Namespaces.Message.ScheduledCloud else { return }
        var wasThere = false
        run(.editedMessage, (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: messageId)) |> deliverOnMainQueue).start(next: { [weak self] message in
            guard message == nil else { return wasThere = true }
            self?.chatInteraction.leaveGoneArticle?(messageId)
            guard let self, self.chatInteraction.presentation.interfaceState.editState?.message.id == messageId, self.chatInteraction.leaveEditOfGoneMessage(), wasThere else { return }
            LoomAppUI.toast(L.chat.openMessageNotExist, title: nil, for: self.context.window)
        }))
    }

    private func applySelectionStateChange(_ value: ChatPresentationInterfaceState) {
        let mode = chatInteraction.mode
        cancel(.selection)
        cancel(.selectedMessages)
        if let selectionState = value.selectionState {
            selectManager.removeAll()
            var seen = Set<EngineMessage.Id>()
            run(.selectedMessages, (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Messages(ids: selectionState.selectedIds)) |> deliverOnMainQueue).start(next: { [weak self] found in
                let gone = seen.subtracting(found.keys)
                seen.formUnion(found.keys)
                if !gone.isEmpty { self?.chatInteraction.update { $0.withUpdatedSelectedMessages(($0.selectionState?.selectedIds ?? []).subtracting(gone)) } }
            }))
            let messages = chatInteraction.selectionMessages(selectionState.selectedIds)
            let context = self.context
            run(.selection, (messages |> deliverOnMainQueue).start(next: { [weak self] messages, sendNow in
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
        _ = window?.makeFirstResponder(value.selectionState != nil ? selectManager.focus : firstResponder())
        genericView.loomHistoryList.pins.photos.update()
    }

    private func applySlowModeChange(_ slowMode: SlowMode?) {
        run(.slowMode, slowMode?.countdown(now: { [context] in context.serverNow }).start(next: { [weak self] timeout in
            guard let self, let current = self.chatInteraction.presentation.slowMode, current.timeout != timeout else { return }
            self.chatInteraction.update { $0.updatingHeader { $0.slowMode = $0.slowMode?.withUpdatedTimeout(timeout) } }
        }))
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
            let signal = InputSwapSuggestionsPanelItems(String(input.inputText[stringRange]), peerId: chatInteraction.peerId, context: chatInteraction.interactionContext, installedEmoji: chatInteraction.interactionContext.engine.loomReadInstalledEmoji(exactly:)) |> deliverOnMainQueue
            run(.suggestions, signal.start(next: { [weak self] files in
                self?.genericView.updateTextInputSuggestions(files, range: range, animated: animated)
            }))
        } else {
            genericView.updateTextInputSuggestions([], range: NSMakeRange(0, 0), animated: animated)
            cancel(.suggestions)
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
        run(.linkPreview, updateUrl.start(next: { [weak self] result in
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
        let activity: PeerInputActivity = (newState ?? oldState) is ChatRecordingAudioState ? .recordingVoice : .recordingInstantVideo
        if newState != nil {
            let recursive = (Signal<Void, NoError>.single(()) |> then(.single(()) |> suspendAwareDelay(4, queue: .mainQueue()))) |> restart
            run(.recording, recursive.start(next: { [weak self] in
                guard let self, self.chatInteraction.peerIsAccountPeer, newState?.isResting != true else { return }
                self.context.account.updateLocalInputActivity(peerId: .init(peerId: self.chatLocation.peerId, category: mode.activityCategory(threadId)), activity: activity, isPresent: true)
            }))
        } else if let state = oldState {
            if chatInteraction.peerIsAccountPeer {
                context.account.updateLocalInputActivity(peerId: .init(peerId: chatLocation.peerId, category: mode.activityCategory(threadId)), activity: activity, isPresent: false)
            }
            cancel(.recording)
            if let state = state as? ChatRecordingVideoState, !state.isCancelled, let view = videoRecorderModal?.screen.loomView,
               let element = view.element(id: "preview"), let previewView = view.nativeView(for: element), let window = previewView.hostWindow {
                let snapshot = state.pipeline.thumbnail.flatMap { thumbnail -> LoomPixelImage? in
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
            let peerId = chatLocation.peerId, accountId = context.peerId
            let current = tempImportersContext ?? {
                let importersContext = context.engine.peers.peerInvitationImporters(peerId: peerId, subject: .requests(query: nil))
                importersContext.loadMore()
                return importersContext
            }()
            tempImportersContext = current
            run(.joinRequests, (current.state |> filter { !$0.isLoadingMore } |> deliverOnMainQueue).start(next: { [weak self] state in
                let check = FastSettings.canBeShownPendingRequests(state.importers.compactMap { $0.peer.peer?.id }, for: peerId, account: accountId)
                if check || state.importers.isEmpty {
                    self?.chatInteraction.update { $0.withUpdatedInviteRequestsPendingPeers(state.importers) }
                }
            }))
        } else if value.inviteRequestsPending == nil || value.inviteRequestsPending == 0 {
            tempImportersContext = nil
            cancel(.joinRequests)
        }
    }
}
