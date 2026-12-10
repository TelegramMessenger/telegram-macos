import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import ChatHistoryModel
import InputTextView
import MediaRecorder
import MessageUtils
import ShortPeerRow
import TelegramUtils

extension ChatController {
    func applyPresentation(_ value: ChatPresentationInterfaceState, previous oldValue: ChatPresentationInterfaceState, animated: Bool) {
        if value !== oldValue {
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
                    guard self.context.bindings.rootNavigation().controller === self else { return }
                    ChatInputUIHooks.shared.updateEntertainmentSidebar(false)
                }
            }

            if value.interfaceState.editState?.message.id != oldValue.interfaceState.editState?.message.id {
                self.editingSessionId += 1
                self.editCurrentMessagePhotoDisposable.set(nil)
                self.updateMediaDisposable.set(nil)
                self.chatInteraction.editDisposable.set(nil)
                self.editedMessageRemovalDisposable.set(nil)
                if let messageId = value.interfaceState.editState?.message.id, messageId.namespace == Namespaces.Message.Cloud || messageId.namespace == Namespaces.Message.ScheduledCloud {
                    let removed = self.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: messageId)) |> filter { $0 == nil } |> take(1) |> deliverOnMainQueue
                    let observation = MetaDisposable()
                    self.editedMessageRemovalDisposable.set(observation)
                    observation.set(removed.start(next: { [weak self] _ in
                        guard let self, self.chatInteraction.presentation.interfaceState.editState?.message.id == messageId else { return }
                        self.chatInteraction.cancelEditing(true)
                    }))
                }
            }
            
            let context = self.context
            let mode = self.chatInteraction.mode
            
            if (value.selectionState == nil) != (oldValue.selectionState == nil) {
                genericView.loomHistoryList?.selectionPresenceChanged()
            }
            if (value.selectionState == nil) != (oldValue.selectionState == nil), chatInteraction.assistantLayout {
                relayoutForSelectionColumn(animated: animated)
            }

            if value.selectionState != oldValue.selectionState {
                loadSelectionMessagesDisposable.set(nil)
                if let selectionState = value.selectionState {
                    let ids = Array(selectionState.selectedIds)
                    let messages: Signal<[Message], NoError>
                    
                    switch mode {
                    case let .customChatContents(contents):
                        messages = contents.messagesAtIds(ids, album: false) |> deliverOnMainQueue
                    default:
                        messages = context.account.postbox.messagesAtIds(ids) |> deliverOnMainQueue
                    }
                    loadSelectionMessagesDisposable.set(messages.start( next:{ [weak self] messages in
                        guard self?.chatInteraction.presentation.selectionState == selectionState else { return }
                        var canDelete:Bool = !messages.isEmpty && !context.isFrozen
                        var canForward:Bool = !messages.isEmpty && !context.isFrozen
                        if let chatInteraction = self?.chatInteraction {
                            for message in messages {
                                if !canDeleteMessage(message, account: context.account, chatLocation: value.chatLocation, mode: mode) {
                                    canDelete = false
                                }
                                if !canForwardMessage(message, chatInteraction: chatInteraction) {
                                    canForward = false
                                }
                            }
                            chatInteraction.update({$0.withUpdatedBasicActions((canDelete, canForward))})
                        }
                        
                    }))
                    
                } else {
                    DispatchQueue.main.async { [weak self] in
                        guard self?.chatInteraction.presentation.selectionState == nil else { return }
                        self?.chatInteraction.update({$0.withUpdatedBasicActions((false, false))})
                    }
                }
                if value.selectionState != nil {
                    _ = window?.makeFirstResponder(selectManager)
                } else {
                    _ = window?.makeFirstResponder(self.firstResponder())
                }
                
                genericView.loomHistoryList?.floatingAvatars.invalidate(animated: false)
            }

            
            if oldValue.recordingState == nil && value.recordingState != nil {
                if let pause = ChatUIHooks.shared.getAudioPlayer(context)?.pause() {
                    isPausedGlobalPlayer = pause
                }
            } else if value.recordingState == nil && oldValue.recordingState != nil {
                if isPausedGlobalPlayer {
                    _ = ChatUIHooks.shared.getAudioPlayer(context)?.play()
                }
            }
            if let until = value.slowMode?.validUntil, until > self.context.timestamp {
                let signal = Signal<Void, NoError>.single(Void()) |> then(.single(Void()) |> delay(0.2, queue: .mainQueue()) |> restart)
                slowModeDisposable.set(signal.start(next: { [weak self] in
                    if let `self` = self {
                        let timestamp = self.context.timestamp
                        let timeout: Int32? = until <= timestamp ? nil : until - timestamp
                        guard let current = self.chatInteraction.presentation.slowMode, current.timeout != timeout else { return }
                        self.chatInteraction.update({$0.updateSlowMode({ $0?.withUpdatedTimeout(timeout) })})
                    }
                }))
                
            } else {
                self.slowModeDisposable.set(nil)
                if let slowMode = value.slowMode, slowMode.timeout != nil {
                    DispatchQueue.main.async { [weak self] in
                        self?.chatInteraction.update({$0.updateSlowMode({ $0?.withUpdatedTimeout(nil) })})
                    }
                }
            }
            
            if value.inputQueryResult != oldValue.inputQueryResult || value.state != oldValue.state {
                genericView.inputContextHelper.context(with: value.inputQueryResult, for: genericView, relativeView: genericView.inputView.textFieldContainer, animated: true)
            }
            if value.interfaceState.inputState != oldValue.interfaceState.inputState, didSetReady {
                if value.interfaceState.inputState.inputText.isEmpty {
                    inputSaveStateDisposable.set(nil)
                    chatInteraction.saveState(false, scrollState: immediateScrollState())
                } else {
                    inputSaveStateDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(0.5, queue: .mainQueue())).start(next: { [weak self] in
                        guard let self else { return }
                        self.chatInteraction.saveState(false, scrollState: self.immediateScrollState())
                    }))
                }
            }
            if value.searchMode.tag != oldValue.searchMode.tag || value.searchMode.showAll != oldValue.searchMode.showAll {
                let content: ChatHistoryLocation = .Scroll(index: MessageHistoryAnchorIndex.upperBound, anchorIndex: MessageHistoryAnchorIndex.upperBound, sourceIndex: MessageHistoryAnchorIndex.upperBound, scrollPosition: .down(true), count: self.requestCount, animated: true)
                if let tag = value.searchMode.tag, !value.searchMode.showAll {
                    self.setLocation(.init(content: content, chatLocation: self.chatLocation, tag: tag, id: self.takeNextHistoryLocationId()))
                } else {
                    self.setLocation(.init(content: content, chatLocation: self.chatLocation, tag: nil, id: self.takeNextHistoryLocationId()))
                }
            }
            
            if value.interfaceState.forwardMessageIds != oldValue.interfaceState.forwardMessageIds {
                let signal = (context.account.postbox.messagesAtIds(value.interfaceState.forwardMessageIds)) |> deliverOnMainQueue
                forwardMessagesDisposable.set(signal.start(next: { [weak self] messages in
                    self?.chatInteraction.update(animated: animated, {
                        $0.updatedInterfaceState {
                            $0.withUpdatedForwardMessages(messages)
                        }
                    })
                }))
            }
            
            if value.selectionState != oldValue.selectionState || value.reportMode != oldValue.reportMode {
                genericView.bubblesView.setMenuMode(value.selectionState != nil ? .done : .menu)
            }
            let input = value.effectiveInput
            if input != oldValue.effectiveInput || value.botMenu != oldValue.botMenu {
                
                let textInputContextState = textInputStateContextQueryRangeAndType(input, includeContext: false)
                
                var cleanup = true
                
                if let textInputContextState = textInputContextState {
                    if textInputContextState.1.contains(.swapEmoji) {
                        let stringRange = textInputContextState.0
                        let range = NSRange(string: input.inputText, range: stringRange)
                        if !input.isAnimatedEmoji(at: range) {
                            let query = String(input.inputText[stringRange])
                            let signal = InputSwapSuggestionsPanelItems(query, peerId: chatInteraction.peerId, context: chatInteraction.interactionContext)
                            |> deliverOnMainQueue
                            self.inputSwapDisposable.set(signal.start(next: { [weak self] files in
                                self?.genericView.updateTextInputSuggestions(files, range: range, animated: animated)
                            }))
                            cleanup = false
                        }
                    }
                }
                if cleanup {
                    self.genericView.updateTextInputSuggestions([], range: NSMakeRange(0, 0), animated: animated)
                    self.inputSwapDisposable.set(nil)
                }
                
                if let (updatedContextQueryState, updatedContextQuerySignal) = contextQueryResultStateForChatInterfacePresentationState(value, context: self.context, currentQuery: self.contextQueryState?.0) {
                    self.contextQueryState?.1.dispose()
                    var inScope = true
                    var inScopeResult: ((ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?)?
                    self.contextQueryState = (updatedContextQueryState, (updatedContextQuerySignal |> deliverOnMainQueue).start(next: { [weak self] result in
                        if let strongSelf = self {
                            if Thread.isMainThread && inScope {
                                inScope = false
                                inScopeResult = result
                            } else {
                                strongSelf.chatInteraction.update(animated: animated, {
                                    $0.updatedInputQueryResult { previousResult in
                                        return result(previousResult)
                                    }
                                })
                                
                            }
                        }
                    }))
                    inScope = false
                    if let inScopeResult = inScopeResult {
                        
                        chatInteraction.update(animated: animated, {
                            $0.updatedInputQueryResult { previousResult in
                                return inScopeResult(previousResult)
                            }
                        })
                        
                    }
                    
                    var disableEditingPreview:((String)->Void)? = nil
                    if let editState = value.interfaceState.editState, oldValue.interfaceState.editState?.message.id != editState.message.id, editState.inputState.inputText == ChatEditState(message: editState.message).inputState.inputText {
                        disableEditingPreview = { [weak self] value in
                            self?.chatInteraction.update({ $0.updatedInterfaceState{
                                $0.updatedEditState { $0?.withUpdatedDisableUrlPreview(value) }
                            }})
                        }
                    }
                    
                    let updateUrl = urlPreviewStateForChatInterfacePresentationState(chatInteraction.presentation, context: context, currentQuery: self.urlPreviewQueryState?.0, disableEditingPreview: disableEditingPreview) |> delay(value.effectiveInput.inputText.isEmpty ? 0.0 : 0.1, queue: .mainQueue()) |> deliverOnMainQueue
                    
                    updateUrlDisposable.set(updateUrl.start(next: { [weak self] result in
                        if let `self` = self, let (updatedUrlPreviewUrl, updatedUrlPreviewSignal) = result {
                            self.urlPreviewQueryState?.1.dispose()
                            var inScope = true
                            var inScopeResult: ((TelegramMediaWebpage?) -> TelegramMediaWebpage?)?
                            self.urlPreviewQueryState = (updatedUrlPreviewUrl, (updatedUrlPreviewSignal |> deliverOnMainQueue).start(next: { [weak self] result in
                                if let strongSelf = self {
                                    if Thread.isMainThread && inScope {
                                        inScope = false
                                        inScopeResult = result
                                    } else {
                                        strongSelf.chatInteraction.update(animated: true, {
                                            if let updatedUrlPreviewUrl = updatedUrlPreviewUrl, let webpage = result($0.urlPreview?.1) {
                                                return $0.updatedUrlPreview((updatedUrlPreviewUrl, webpage))
                                            } else {
                                                return $0.updatedUrlPreview(nil)
                                            }
                                        })
                                    }
                                }
                            }))
                            inScope = false
                            if let inScopeResult = inScopeResult {
                                self.chatInteraction.update(animated: true, {
                                    if let updatedUrlPreviewUrl = updatedUrlPreviewUrl, let webpage = inScopeResult($0.urlPreview?.1) {
                                        return $0.updatedUrlPreview((updatedUrlPreviewUrl, webpage))
                                    } else {
                                        return $0.updatedUrlPreview(nil)
                                    }
                                })
                            }
                        }
                    }))
                }
            }
            
            
            if value.pinnedMessageId != oldValue.pinnedMessageId {
                genericView.history.notifyScrollHandlers()
            }

            let sidebarKind = chatSidebarKind(value)
            let oldSidebarKind = chatSidebarKind(oldValue)
            let sidebarPermissionsChanged = (value.mainPeer as? TelegramChannel)?.hasPermission(.createTopics) != (oldValue.mainPeer as? TelegramChannel)?.hasPermission(.createTopics)
            let forumTopicsChanged = value.monoforumTopics != oldValue.monoforumTopics
            if sidebarPermissionsChanged || value.monoforumState != oldValue.monoforumState || forumTopicsChanged || value.chatLocation != oldValue.chatLocation || sidebarKind != oldSidebarKind || value.mainPeer?.displayTitle != oldValue.mainPeer?.displayTitle {
                updateForumSidebar(value)
                let animateSidebarLayout = animated && sidebarKind != .savedMessages && oldSidebarKind != .savedMessages
                genericView.updateMonoforumState(state: value.monoforumState, items: value.monoforumTopics, threadId: value.chatLocation.threadId, sidebarMode: sidebarKind != nil, animated: animateSidebarLayout)
                if inheritedSidebarOpen, forumSidebarController != nil {
                    inheritedSidebarOpen = false
                    genericView.setForumSidebarOpen(true)
                }
                ChatUIHooks.shared.updateForumSidebarPane?(context, self, forumSidebarController, genericView.forumSidebarOpen)
            }
            
            
            if value.searchMode != oldValue.searchMode || value.pinnedMessageId != oldValue.pinnedMessageId || value.peerStatus != oldValue.peerStatus || value.interfaceState.dismissedPinnedMessageId != oldValue.interfaceState.dismissedPinnedMessageId || value.initialAction != oldValue.initialAction || value.restrictionInfo != oldValue.restrictionInfo || value.hidePinnedMessage != oldValue.hidePinnedMessage || value.groupCall != oldValue.groupCall || value.reportMode != oldValue.reportMode || value.inviteRequestsPendingPeers != oldValue.inviteRequestsPendingPeers || value.threadInfo?.isClosed != oldValue.threadInfo?.isClosed || value.translateState != oldValue.translateState || value.savedMessageTags != oldValue.savedMessageTags || value.connectedBot != oldValue.connectedBot || value.adMessage != oldValue.adMessage || value.historyCount != oldValue.historyCount || value.monoforumState != oldValue.monoforumState || (forumTopicsChanged && value.monoforumState == .horizontal) || value.removePaidMessageFeeData != oldValue.removePaidMessageFeeData || value.chatLocation.threadId != oldValue.chatLocation.threadId || value.managedBotNeedsPhoto != oldValue.managedBotNeedsPhoto {
                genericView.bubblesView.updatePresentation(value, force: true)
                genericView.updateHeader(value, animated, value.hidePinnedMessage != oldValue.hidePinnedMessage)
            }
            
            if value.chatLocation != oldValue.chatLocation {
                self.setLocation(.Initial(count: self.requestCount, scrollPosition: .down(true)), chatLocation: value.chatLocation)
                self.updateAnalyticsScreen(chatLocation: value.chatLocation)
            }
                     
            if value.chatLocation.threadId == nil {
                self.subscribeForNewTopicEvents(peerId: value.chatLocation.peerId)
            }
            
            if value.reportMode != oldValue.reportMode {
                self.genericView.bubblesView.updateSearchButton(hidden: !isSearchAvailable(value), animated: animated)
            }

            if value.peer != nil && oldValue.peer == nil {
                self.analyticsPeer = self.analyticsPeerValue
            }
            if (value.peer != nil && oldValue.peer == nil) || value.isNotAccessible != oldValue.isNotAccessible {
                updateHistoryEmptyItem()
            }

            if let peer = value.peer {
                self.updateCaptureExclusion(peer.id.isSecretChat)
            }

            var upgradedToPeerId: PeerId?
            if let previous = oldValue.peer, let group = previous as? TelegramGroup, group.migrationReference == nil, let updatedGroup = value.peer as? TelegramGroup, let migrationReference = updatedGroup.migrationReference {
                upgradedToPeerId = migrationReference.peerId
            }


            self.state = value.selectionState != nil ? .Edit : .Normal
            
            if let upgradedToPeerId = upgradedToPeerId, navigationController?.controller == self {
                let controller = ChatController(context: context, chatLocation: .peer(upgradedToPeerId))
                navigationController?.removeAll()
                navigationController?.push(controller, false, style: ViewControllerStyle.none)
            }
            
            if value.recordingState != oldValue.recordingState {
                if let state = value.recordingState {
                    let activity: PeerInputActivity = state is ChatRecordingAudioState ? .recordingVoice : .recordingInstantVideo
                    
                    let recursive = (Signal<Void, NoError>.single(Void()) |> then(.single(Void()) |> suspendAwareDelay(4, queue: .mainQueue()))) |> restart
                    
                    recordActivityDisposable.set(recursive.start(next: { [weak self] in
                        guard let `self` = self else {
                            return
                        }
                        if self.chatInteraction.peerIsAccountPeer {
                            self.context.account.updateLocalInputActivity(peerId: .init(peerId: self.chatLocation.peerId, category: mode.activityCategory(value.chatLocation.threadId)), activity: activity, isPresent: true)
                        }
                    }))
                    
                } else if let state = oldValue.recordingState {
                    let activity: PeerInputActivity = state is ChatRecordingAudioState ? .recordingVoice : .recordingInstantVideo
                    if self.chatInteraction.peerIsAccountPeer {
                        self.context.account.updateLocalInputActivity(peerId: .init(peerId: self.chatLocation.peerId, category: mode.activityCategory(value.chatLocation.threadId)), activity: activity, isPresent: false)
                    }
                    recordActivityDisposable.set(nil)
                    if let state = state as? ChatRecordingVideoState, !state.isCancelled, let previewView = self.videoRecorderModal?.previewView, let window = previewView.window {
                        let snapshot = state.pipeline.thumbnail.flatMap { thumbnail -> CGImage? in
                            let side = min(thumbnail.width, thumbnail.height)
                            return thumbnail.cropping(to: CGRect(x: (thumbnail.width - side) / 2, y: (thumbnail.height - side) / 2, width: side, height: side))
                        }
                        self.chatInteraction.mediaSendFlight?.launch(ChatMediaSendFlightSource(rect: previewView.convert(previewView.bounds, to: nil), snapshot: snapshot, cornerRadius: previewView.bounds.width / 2, sourceLayer: previewView.layer, window: window))
                    }
                }
            }
            
            dismissedPinnedIds.set(ChatDismissedPins(ids: value.interfaceState.dismissedPinnedMessageId, tempMaxId: value.tempPinnedMaxId))
           
            
            if value.inviteRequestsPending != oldValue.inviteRequestsPending, let count = value.inviteRequestsPending, count > 0, !self.chatInteraction.presentation.isTopicMode, let peer = value.peer as? TelegramChannel, peer.groupAccess.canCreateInviteLink {
        
                let peerId = self.chatLocation.peerId
                let current:PeerInvitationImportersContext
                if let value = self.tempImportersContext {
                    current = value
                } else {
                    let importersContext = context.engine.peers.peerInvitationImporters(peerId: peerId, subject: .requests(query: nil))
                    importersContext.loadMore()
                    current = importersContext
                }
                self.tempImportersContext = current
                let state = current.state
                |> filter { !$0.isLoadingMore }
                |> deliverOnMainQueue
                tempImportersContextDisposable.set(state.start(next: { [weak self] state in
                    let check = FastSettings.canBeShownPendingRequests(state.importers.compactMap { $0.peer.peer?.id }, for: peerId)
                    if check || state.importers.isEmpty  {
                        self?.chatInteraction.update {
                            $0.withUpdatedInviteRequestsPendingPeers(state.importers)
                        }
                    }
                }))
            } else {
                if value.inviteRequestsPending == nil || value.inviteRequestsPending == 0 {
                    tempImportersContext = nil
                    tempImportersContextDisposable.set(nil)
                }
            }
            
            if let peer = value.mainPeer, let oldPeer = oldValue.mainPeer {
                if TelegramUtilsHooks.shared.peerIsForum(peer) && !TelegramUtilsHooks.shared.peerIsForum(oldPeer) || (!self.mode.isSavedMessagesThread && oldValue.threadInfo != nil && value.threadInfo == nil && !peer.displayForumAsTabs(splitState: context.layout)), !peer.isMonoForum {
                    if (self.navigationController?.stackCount ?? 0) > 1 {
                        self.navigationController?.removeImmediately(self)
                    } else if self.mode == .preview {
                        self.navigationController?.modal?.close()
                    }
                }
            }

        }
        
    }
}
