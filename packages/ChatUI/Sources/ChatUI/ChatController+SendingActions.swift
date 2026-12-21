import Foundation
import ChatPermissions
import LoomAppKit
import TelegramCore
import Postbox
import SwiftSignalKit
import ChatHistoryModel
import ChatModeTypes
import FeatureNavigation
import InputDataUI
import InstantPageRendering
import TelegramContext
import TelegramMedia
import TelegramTheme
import TelegramUtils
import InputView
import HTMLBubbles
import AppAnalytics
import LoomCore

private extension AnalyticsMessageSend {
    func complete(expectedCount: Int, ids: [MessageId?]) {
        complete(expectedCount: expectedCount, resultCount: ids.count, acceptedCount: ids.compactMap { $0 }.count)
    }
}

extension ChatController {
    private func selectSendDate(for peerId: PeerId, analyticsContext: AnalyticsContext, action: ChatDeferredSendAction?, onInvalidated: @escaping () -> Void = {}, selected: @escaping (ChatController, Date, Int32?) -> Void) {
        showDateSelector(context: self.context, mode: .schedule(peerId), analyticsContext: analyticsContext, selectedAt: { [weak self] date, repeatPeriod in
            guard action?.takeIfCurrent(onInvalidated: onInvalidated) == true, let self else { return }
            selected(self, date, repeatPeriod)
        })
    }

    private func canSend(to peer: Peer, media: Media? = nil) -> Bool {
        let presentation = chatInteraction.presentation
        return peer.canSendMessage(mode.isThreadMode, media: media, threadData: presentation.threadInfo, cachedData: presentation.cachedData)
    }

    private func setEditLoadingState(_ state: EditStateLoading) {
        chatInteraction.update {
            $0.updatedInterfaceState {
                $0.updatedEditState { $0?.withUpdatedLoadingState(state) }
            }
        }
    }

    func installSendingActions(makePeerId: @escaping ()->PeerId, makeThreadId64: @escaping (Bool)->Int64?, takePaidMessageStars: @escaping ()->StarsAmount?, takeReplyId: @escaping ()->EngineMessageReplySubject?, threadId64: @escaping ()->Int64?) {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: PeerId = self.chatInteraction.peerId
        let customChatContents = chatInteraction.mode.customChatContents
        let scrollAfterSend:()->Void = { [weak self] in
            guard let `self` = self else { return }
            if !self.sentPromptKeepsPlace {
                self.chatInteraction.scrollToLatest(true)
            }
            ChatUIHooks.shared.closeEntertainmentPopover(self.context)
            self.context.cancelGlobalSearch.set(true)
        }

        let _afterSentTransition:(Bool)->Void = { [weak self] flushInput in
            self?.chatInteraction.update({ presentation in
                let keepsInput = (!flushInput || presentation.textRestriction != nil) && presentation.interfaceState.editState == nil && !presentation.interfaceState.inputState.inputText.isEmpty
                return presentation.updatedInputQueryResult { current in
                    return keepsInput ? current : nil
                }.updatedInterfaceState { current in
                
                    var value: ChatInterfaceState = current
                    if !keepsInput {
                        value = value
                            .withUpdatedInputState(ChatTextInputState())
                            .withUpdatedEffectiveComposeDisableUrlPreview(nil)
                    }
                    if flushInput {
                        value = value.withUpdatedForwardMessageIds([])
                    }
                    value = value.withUpdatedReplyMessageId(nil)
                        .withUpdatedMessageEffect(nil)
                        .withUpdatedSuggestPost(nil)
                        .withoutEditMessage()
                
                    if let message = presentation.keyboardButtonsMessage, let replyMarkup = message.replyMarkup {
                        if replyMarkup.flags.contains(.setupReply) {
                            value = value.withUpdatedDismissedForceReplyId(message.id)
                        }
                    }
                    return value
                }.updatedUrlPreview(keepsInput ? presentation.urlPreview : nil).updateBotMenu({ current in
                    var current = current
                    current?.revealed = false
                    return current
                }).withUpdatedAcknowledgedPaidMessage(false)
            
            })
            self?.chatInteraction.saveState(scrollState: self?.immediateScrollState())
            if !context.isLite(.animations) {
                self?.context.bindings.doGlobalBackgroundAction()
            }
        }

        let afterSentTransition:()->Void = {
            _afterSentTransition(true)
        }

        let editMessage:(ChatEditState, Date?)->Void = { [weak self] state, atDate in
            guard let `self` = self else {return}
            let chatInteraction = self.chatInteraction
            let analyticsContext = chatInteraction.captureAnalyticsContext(sourcePeerId: state.message.id.peerId)
            let analyticsPresentation = analyticsContext.beginPresentation()
            defer { analyticsPresentation.end() }
            let presentation = chatInteraction.presentation

            let rawLength = state.inputState.inputText.length
            let inputState: ChatTextInputState
            if rawLength > ChatTextInputState.markdownParsingLimit && rawLength > Int(chatInteraction.maxInputCharacters) {
                inputState = ChatTextInputState(inputText: state.inputState.inputText)
            } else {
                inputState = state.inputState.subInputState(from: NSMakeRange(0, rawLength))
            }

            let text = inputState.inputText.trimmed
            if text.length > chatInteraction.maxInputCharacters {
                chatInteraction.blockMediaEdit(.captionLimit)
                if let spec = ChatSendPresentation.output("captionLimit", fields: [
                    "length": .int(text.length), "limit": .int(Int(chatInteraction.maxInputCharacters)),
                    "premium": .bool(context.isPremium), "premiumBlocked": .bool(context.premiumIsBlocked),
                ]), case .record = spec {
                    LoomAsk.present(for: context.window, spec: spec, appName: appName, images: nil) { answer in
                        guard case let .record(result) = answer, result["button"] == .string("third") else { return }
                        let presentation = analyticsContext.beginPresentation()
                        defer { presentation.end() }
                        AppActions.perform(.featureShowPremiumLimit, context, (.caption(text.length), nil))
                    }
                }
                return
            }

            Analytics.shared.send(AnalyticsEvents.chatMessageEdit(kind: chatAnalyticsMessageKind(state.message.anyMedia)))
            let urlPreview = urlPreviewMatchesInput(presentation, context: context) ? presentation.urlPreview : nil
            let disableUrlPreview = presentation.interfaceState.effectiveComposeDisableUrlPreview != nil && (urlPreview == nil || urlPreview?.0 == presentation.interfaceState.effectiveComposeDisableUrlPreview)

            self.urlPreviewQueryState?.1.dispose()
            
            
            let webpagePreviewAttribute: WebpagePreviewMessageAttribute?
            
            let media: RequestEditMessageMedia
            if let webpreview = urlPreview?.1 {
                webpagePreviewAttribute = .init(leadingPreview: !presentation.interfaceState.linkBelowMessage, forceLargeMedia: presentation.interfaceState.largeMedia, isManuallyAdded: false, isSafe: true)
                if urlPreview?.0 == presentation.interfaceState.effectiveComposeDisableUrlPreview {
                    media = .keep
                } else {
                    media = .update(.webPage(webPage: WebpageReference(webpreview), media: webpreview))
                }
            } else {
                webpagePreviewAttribute = nil
                media = state.editMedia
            }
            
            if let contents = self.mode.customChatContents, contents.kind.isAIAssistant {
                let queued = state.message.attributes.first { $0 is ChatQueuedMessageAttribute } as? ChatQueuedMessageAttribute
                if text.isEmpty && queued?.hasFile != true {
                    self.genericView.inputView.textFieldContainer.shake()
                    return
                }
                if let queued, let composer = contents as? ChatCustomComposer {
                    composer.editQueuedMessage(state.message.id, token: queued.token, text: inputState.inputText)
                } else {
                    contents.editMessage(id: state.message.id, text: inputState.inputText)
                }
                self.chatInteraction.beginEditingMessage(nil)
                return
            }

            let invertMediaAttribute = state.invertMedia ? InvertMediaMessageAttribute() : nil
            
            
            let (editSubmissionId, mediaEditSubmission) = chatInteraction.beginMediaEditSubmission(context: analyticsContext, scheduled: atDate != nil || state.message.id.namespace == Namespaces.Message.ScheduledCloud, keepsEditingOnFailure: atDate != nil, media: media)
            if atDate == nil {
                let pendingEditPresentation = analyticsContext.beginPresentation()
                self.context.account.pendingUpdateMessageManager.add(messageId: state.message.id, text: inputState.inputText, media: media, entities: TextEntitiesMessageAttribute(entities: inputState.messageTextEntities(extractDates: state.message.id.peerId.namespace == Namespaces.Peer.CloudUser)), richText: nil, inlineStickers: inputState.inlineMedia, webpagePreviewAttribute: webpagePreviewAttribute, invertMediaAttribute: invertMediaAttribute, disableUrlPreview: disableUrlPreview, completion: { result in
                    mediaEditSubmission?.complete {
                        switch result {
                        case .applied: return .applied
                        case let .failed(error):
                            if case .restricted = error { return .failed(.permission) }
                            return .failed(.requestFailed)
                        default: return nil
                        }
                    }
                    pendingEditPresentation.end()
                })
                
                self.chatInteraction.beginEditingMessage(nil)
                self.setEditLoadingState(.none)
                
            } else {
                self.chatInteraction.update({$0.updatedUrlPreview(nil).updatedInterfaceState({$0.updatedEditState({$0?.withUpdatedLoadingState(state.editMedia == .keep ? .loading : .progress(0.2))})})})
                        
                let scheduleAttr = atDate.map {
                    OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32($0.timeIntervalSince1970), repeatPeriod: nil)
                }
                
                
                self.chatInteraction.editDisposable.set(analyticsContext.preservingPresentation(context.engine.messages.requestEditMessage(messageId: state.message.id, text: inputState.inputText, media: media, entities: TextEntitiesMessageAttribute(entities: inputState.messageTextEntities()), richText: nil, inlineStickers: inputState.inlineMedia, webpagePreviewAttribute: webpagePreviewAttribute, invertMediaAttribute: invertMediaAttribute, disableUrlPreview: disableUrlPreview, scheduleInfoAttribute: scheduleAttr) |> deliverOnMainQueue).start(next: { [weak self] progress in
                    guard let self, self.chatInteraction.isCurrentMediaEditSubmission(editSubmissionId), self.chatInteraction.presentation.interfaceState.editState?.message.id == state.message.id else { return }
                    if case let .done(applied) = progress {
                        mediaEditSubmission?.complete { applied ? .applied : nil }
                    }
                    if case let .progress(progress) = progress, state.editMedia != .keep {
                        self.setEditLoadingState(.progress(max(progress, 0.2)))
                    }
                    }, error: { [weak self] error in
                        guard let self, self.chatInteraction.isCurrentMediaEditSubmission(editSubmissionId), self.chatInteraction.presentation.interfaceState.editState?.message.id == state.message.id else { return }
                        mediaEditSubmission?.complete {
                            if case .restricted = error { return .failed(.permission) }
                            return .failed(.requestFailed)
                        }
                        self.setEditLoadingState(.none)
                        ChatSendPresentation.present(ChatSendPresentation.output("editFailed"), for: context.window)
                    }, completed: { [weak self] in
                        mediaEditSubmission?.discard()
                        guard let self, self.chatInteraction.isCurrentMediaEditSubmission(editSubmissionId), self.chatInteraction.presentation.interfaceState.editState?.message.id == state.message.id else { return }
                        self.chatInteraction.beginEditingMessage(nil)
                        self.setEditLoadingState(.none)
                }))
            }
            
        }

        chatInteraction.sendMessage = { [weak self] silent, atDate, messageEffect in
            self?.chatInteraction.sendMessageWithAnalytics?(silent, atDate, messageEffect, nil, 0)
        }

        let sendMessage: (Bool, ChatInteraction.Schedule?, AvailableMessageEffects.MessageEffect?, AnalyticsMediaSubmission?, Int, ChatTextInputState?) -> Void = { [weak self] silent, atDate, messageEffect, submission, part, rewrittenInput in
            if let command = ChatPluginHooks.command, let self, customChatContents == nil, self.mode == .history,
               atDate == nil, messageEffect == nil, submission == nil, rewrittenInput == nil, self.chatInteraction.richTextDraft == nil,
               self.chatInteraction.presentation.interfaceState.editState == nil,
               (self.chatInteraction.presentation.peer as? TelegramUser)?.botInfo == nil {
                let input = self.chatInteraction.presentation.inputForSending.inputText
                if input.first == "/", command(self.context, self.chatInteraction.peerId, input) {
                    self.chatInteraction.updateInput(with: "")
                    return
                }
            }
            let inherited = submission?.context ?? self?.chatInteraction.captureAnalyticsContext() ?? Analytics.shared.unresolvedContext()
            let schedulingAnalyticsContext = self?.chatInteraction.captureAnalyticsContext(inherited: inherited) ?? Analytics.shared.unresolvedContext()
            submission?.restrict(to: schedulingAnalyticsContext)
            let analyticsPresentation = schedulingAnalyticsContext.beginPresentation()
            defer { analyticsPresentation.end() }
            if customChatContents != nil {
                submission?.discard()
            }
            if let strongSelf = self, let reason = strongSelf.mode.customChatContents?.inputLockedReason {
                LoomAppUI.toast(reason, for: strongSelf.context.window)
                return
            }
            if let strongSelf = self,
               let contents = strongSelf.mode.customChatContents as? HTMLDemoChatContents,
               contents.handleGameCommand(strongSelf.chatInteraction.presentation.effectiveInput.inputText) {
                strongSelf.chatInteraction.updateInput(with: "")
                return
            }
            #if DEBUG
            if let self {
                let input = self.chatInteraction.presentation.effectiveInput.inputText
                let command = input.trimmingCharacters(in: .whitespacesAndNewlines)
                if command == "/grams_modal" {
                    self.chatInteraction.updateInput(with: "")
                    ChatNavigationHooks.shared.showFirstGramsModal(self.context, self.context.window)
                    return
                }
                if command == "/unsupported_message" || command == "/unsupported_message2" {
                    self.context.engine.insertChatSample(peerId: self.chatInteraction.peerId, threadId: self.chatInteraction.chatLocation.threadId, resolved: command == "/unsupported_message2")
                    self.chatInteraction.updateInput(with: "")
                    return
                }
                if isChatSyntheticButtonsCommand(input) {
                    insertSyntheticButtonsMessages(context: self.context, peerId: self.chatInteraction.peerId, threadId: self.chatInteraction.chatLocation.threadId)
                    self.chatInteraction.updateInput(with: "")
                    return
                }
            }
            #endif
            if let self, let composer = self.mode.customChatContents as? ChatCustomComposer, submission == nil, rewrittenInput == nil,
               self.chatInteraction.richTextDraft == nil, self.chatInteraction.presentation.interfaceState.editState == nil,
               self.chatInteraction.presentation.interfaceState.forwardMessageIds.isEmpty {
                let state = self.chatInteraction.presentation
                if composer.submitComposer(state.effectiveInput.inputText, reply: state.interfaceState.replyMessageId?.messageId) {
                    scrollAfterSend()
                    self.chatInteraction.updateInput(with: "")
                    self.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedReplyMessageId(nil).withUpdatedReplyMessage(nil) } }
                }
                return
            }
            if let strongSelf = self, let contents = strongSelf.mode.customChatContents, contents.hasStagedFiles, strongSelf.chatInteraction.presentation.interfaceState.editState == nil {
                contents.sendStagedFiles(caption: strongSelf.chatInteraction.presentation.effectiveInput.inputText.trimmingCharacters(in: .whitespacesAndNewlines), replyTo: strongSelf.chatInteraction.presentation.interfaceState.replyMessageId?.messageId)
                strongSelf.chatInteraction.updateInput(with: "")
                strongSelf.chatInteraction.update({ $0.updatedInterfaceState({ $0.withUpdatedReplyMessageId(nil).withUpdatedReplyMessage(nil) }) })
                return
            }
            if let strongSelf = self, strongSelf.beginAgentSend(resend: { [weak strongSelf] in
                strongSelf?.chatInteraction.sendMessageWithAnalytics?(silent, atDate, messageEffect, submission, part)
            }) {
                return
            }
            // Flush the live inline editor (if any) into the stored draft / composer text first, so this send
            // posts the current edited content (we don't continuously sync — that loops).
            if self?.chatInteraction.presentation.textRestriction == nil {
                self?.chatInteraction.flushRichTextDraft?()
            }
            let deferredSendAction = self?.chatInteraction.captureDeferredSendAction()
            // A structural rich-text draft (composed in the rich editor, shown as the composer preview) sends
            // as a RichTextMessageAttribute, bypassing the plain text/forward send below — the text input is
            // empty while a draft is present (so `abilityToSend`, which requires non-empty text, can't be used;
            // gate on the permission conditions only: normal state, not slow-locked, not an unpriced suggest).
            let canSendRichDraft: Bool = {
                guard let strongSelf = self else { return false }
                let p = strongSelf.chatInteraction.presentation
                guard p.state == .normal, p.textRestriction == nil else { return false }
                if let suggestPost = p.interfaceState.suggestPost, suggestPost.amount == nil { return false }
                if let slowMode = p.slowMode, slowMode.hasLocked || p.slowModeMultipleLocked { return false }
                return true
            }()
            if let strongSelf = self, let draft = strongSelf.chatInteraction.richTextDraft, canSendRichDraft {
                let ci = strongSelf.chatInteraction
                // Don't send a structurally-present but empty draft (e.g. an empty table) — keep it and warn.
                let outgoing = richTextOutgoing(from: draft).blocks
                if !richTextOutgoingHasContent(outgoing) {
                    submission?.complete(part: part, result: .rejected)
                    if let text = ChatSendPresentation.output("emptyDraft")?.asString {
                        LoomAppUI.toast(text, for: context.window)
                    }
                    return
                }
                if let composer = ci.mode.customChatContents as? ChatCustomComposer {
                    let text = richTextPlainPreview(from: draft).text
                    guard ci.storeAssistantDocument(draft, in: composer), composer.submitComposer(text, reply: ci.presentation.interfaceState.replyMessageId?.messageId) else { return }
                    ci.setRichTextDraft(nil)
                    ci.updateInput(with: "")
                    ci.update { $0.updatedInterfaceState { $0.withUpdatedReplyMessageId(nil).withUpdatedReplyMessage(nil) } }
                    scrollAfterSend()
                    return
                }
                func enqueueRichDraft(_ date: Date?, _ repeatPeriod: Int32?, text: String = "", attributes: [MessageAttribute]) {
                    let analyticsContext = ci.captureAnalyticsContext(inherited: schedulingAnalyticsContext).restricting(peerId: ci.peerId)
                    submission?.restrict(to: analyticsContext)
                    let analyticsPresentation = analyticsContext.beginPresentation()
                    defer { analyticsPresentation.end() }
                    let sendObservation = strongSelf.makeMessageSendObservation(.text, analyticsContext: analyticsContext, scheduled: date != nil, silent: silent)
                    ci.setRichTextDraft(nil)
                    var attributes = attributes
                    if silent {
                        attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
                    }
                    if let price = takePaidMessageStars() {
                        attributes.append(PaidStarsMessageAttribute(stars: price, postponeSending: false))
                    }
                    if let date {
                        attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(min(date.timeIntervalSince1970, Double(scheduleWhenOnlineTimestamp))), repeatPeriod: repeatPeriod))
                    }
                    let group = submission?.group(part: part, count: 1)
                    ci.submitDraft(text, attributes, analyticsContext, custom: { submission?.discard() }, sent: { ids in
                        sendObservation?.complete(expectedCount: 1, ids: ids)
                        group?.complete(index: 0, buildResult: { chatAnalyticsEnqueueResult(ids) })
                    }, completed: { group?.end() })
                }
                func applyRichDraft(_ date: Date?, _ repeatPeriod: Int32?, text: String = "", attributes: [MessageAttribute]) {
                    confirmChatPaidMessages(ci, count: 1, analyticsContext: schedulingAnalyticsContext, invoke: {
                        enqueueRichDraft(date, repeatPeriod, text: text, attributes: attributes)
                    }, cancelled: {
                        submission?.discard()
                    })
                }
                if ci.peerId.namespace == Namespaces.Peer.SecretChat {
                    let fallback = secretChatRichTextFallback(from: outgoing)
                    let spec = ChatSendPresentation.output("secretRichText", fields: ["hasPlainText": .bool(fallback != nil)])
                    ChatSendPresentation.present(spec, for: context.window, completion: { _ in
                        guard let fallback else { return }
                        ci.storePendingRichTextDraft?()
                        guard deferredSendAction?.takeIfCurrent(onInvalidated: { submission?.discard() }) == true else { return }
                        let attributes = fallback.entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: fallback.entities)]
                        applyRichDraft(nil, nil, text: fallback.text, attributes: attributes)
                    })
                    return
                }
                let attributes: [MessageAttribute] = [RichTextMessageAttribute(instantPage: draft, fullInstantPage: nil)]
                if let atDate {
                    applyRichDraft(atDate.date, atDate.repeatPeriod, attributes: attributes)
                } else if strongSelf.mode == .scheduled, let peer = ci.peer {
                    DispatchQueue.main.async {
                        showDateSelector(context: context, mode: .schedule(peer.id), analyticsContext: schedulingAnalyticsContext, selectedAt: { date, repeatPeriod in
                            guard deferredSendAction?.takeIfCurrent(onInvalidated: { submission?.discard() }) == true else { return }
                            applyRichDraft(date, repeatPeriod, attributes: attributes)
                        })
                    }
                } else {
                    applyRichDraft(nil, nil, attributes: attributes)
                }
                return
            }
            if let strongSelf = self, strongSelf.nextTransaction.with({ $0 == nil }), !strongSelf.chatInteraction.isPreparingForwardSend {
                let chatInteraction = strongSelf.chatInteraction
                let presentation = chatInteraction.presentation
                let peerId = strongSelf.chatInteraction.peerId
                let currentSendAsPeerId = presentation.currentSendAsPeerId
                if presentation.abilityToSend {
                    func apply(_ controller: ChatController, atDate: Date?, repeatPeriod: Int32?) {
                        let confirmationAction = chatInteraction.captureDeferredSendAction()
                        let destinationPeerId = makePeerId()
                        let schedulingAnalyticsContext = controller.chatInteraction.captureAnalyticsContext(inherited: schedulingAnalyticsContext).restricting(peerId: destinationPeerId)
                        submission?.restrict(to: schedulingAnalyticsContext)
                        let analyticsPresentation = schedulingAnalyticsContext.beginPresentation()
                        defer { analyticsPresentation.end() }
                        let destinationReply = takeReplyId()
                        let destinationThreadId = makeThreadId64(true)
                        var makeTextSignal: (AnalyticsContext) -> Signal<Never, NoError> = { _ in .complete() }
                        
                        let isSuggestEditing: Bool
                        switch presentation.interfaceState.suggestPost?.mode {
                        case .edit, .suggest:
                            isSuggestEditing = true
                        default:
                            isSuggestEditing = false
                        }
                        
                        var setNextToTransaction = false
                        if let state = presentation.interfaceState.editState, !isSuggestEditing {
                            submission?.discard()
                            editMessage(state, atDate)
                            return
                        } else {
                            let hasText = !presentation.inputForSending.inputText.trimmed.isEmpty
                            let hasForwards = !presentation.interfaceState.forwardMessageIds.isEmpty
                            let resultGroup = submission?.group(part: part, count: (hasText ? 1 : 0) + (hasForwards ? 1 : 0))
                            var messagesCount: Int = presentation.interfaceState.forwardMessageIds.count
                            if hasText {
                                setNextToTransaction = true
                                let paidMessageStars = takePaidMessageStars()
                                let urlPreview = urlPreviewMatchesInput(presentation, context: context) ? presentation.urlPreview : nil
                                let disabledUrl = presentation.interfaceState.effectiveComposeDisableUrlPreview
                                let disablePreview = disabledUrl != nil && (urlPreview == nil || urlPreview?.0 == disabledUrl)
                                makeTextSignal = { [weak controller] textContext in
                                    guard let controller else { submission?.discard(); return .complete() }
                                    if customChatContents == nil, let observe = ChatAgentHooks.shared.observeInAccount {
                                        observe(context.peerId.toInt64(), destinationPeerId, controller.chatInteraction.peer?.displayTitle ?? "", .messageSent(text: presentation.inputForSending.inputText))
                                    }
                                    let sendObservation = controller.makeMessageSendObservation(.text, analyticsContext: textContext, scheduled: atDate != nil, silent: silent)
                                    return Sender.enqueue(input: rewrittenInput ?? presentation.inputForSending, context: context, peerId: destinationPeerId, replyId: destinationReply, threadId: destinationThreadId, disablePreview: disablePreview, linkBelowMessage: presentation.interfaceState.linkBelowMessage, largeMedia: presentation.interfaceState.largeMedia, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, sendAsPeerId: currentSendAsPeerId, mediaPreview: rewrittenInput == nil ? urlPreview?.1 : nil, emptyHandler: { [weak controller] in
                                        controller?.nextTransaction.swap(nil)?()
                                    }, customChatContents: customChatContents, messageEffect: messageEffect, sendPaidMessageStars: paidMessageStars, suggestPost: presentation.interfaceState.suggestPost, observedResult: { expectedCount, ids in
                                        sendObservation?.complete(expectedCount: expectedCount, ids: ids)
                                    }) |> deliverOnMainQueue |> afterNext { ids in
                                        resultGroup?.complete(index: 0, buildResult: { chatAnalyticsEnqueueResult(ids) })
                                    } |> ignoreValues
                                }
                                messagesCount += 1
                            }
                            
                            let invoke:()->Void = { [controller] in
                                guard confirmationAction.takeIfCurrent(onInvalidated: { submission?.discard() }) else { return }
                                let origin = controller.chatInteraction.captureAnalyticsContext(inherited: schedulingAnalyticsContext).restricting(peerId: destinationPeerId)
                                submission?.restrict(to: origin)
                                let analyticsPresentation = origin.beginPresentation()
                                defer { analyticsPresentation.end() }
                                let fwdIds: [MessageId] = presentation.interfaceState.forwardMessageIds
                                let hideNames = presentation.interfaceState.hideSendersName
                                let hideCaptions = presentation.interfaceState.hideCaptions
                                let cachedData = presentation.cachedData
                                var startedSending = false
                                let startSending: () -> Void = { [weak controller] in
                                    guard !startedSending, let controller else { return }
                                    startedSending = true
                                    if setNextToTransaction {
                                        if atDate != nil {
                                            afterSentTransition()
                                        } else {
                                            _ = controller.nextTransaction.swap(afterSentTransition)
                                        }
                                    }
                                }
                                let invokeSignal: Signal<Never, NoError>
                                if !fwdIds.isEmpty {
                                    setNextToTransaction = true
                                    
                                    
                                    invokeSignal = controller.chatInteraction.prepareForwardSend(onInvalidated: { submission?.discard() }, request: {
                                        combineLatest(queue: .mainQueue(), context.engine.chatMessages(fwdIds), context.engine.loadedChatPeer(peerId))
                                    }) |> mapToSignal { [weak controller] messages, peer -> Signal<Never, NoError> in
                                        guard let controller else { submission?.discard(); return .complete() }
                                        let forwardingContext = controller.chatInteraction.captureAnalyticsContext(inherited: origin).restricting(peerId: peer.id).restricting(messages: messages)
                                        submission?.restrict(to: forwardingContext)
                                        let forwardingPresentation = forwardingContext.beginPresentation()
                                        defer { forwardingPresentation.end() }
                                        startSending()
                                        return forwardingContext.preservingPresentation(makeTextSignal(forwardingContext) |> then(deferred {
                                            if messages.count != fwdIds.count {
                                                resultGroup?.complete(index: hasText ? 1 : 0, result: nil)
                                            }
                                            let errors:[String] = messages.compactMap { message in

                                                for attr in message.attributes {
                                                    if let _ = attr as? InlineBotMessageAttribute, peer.hasBannedRights(.banSendInline) {
                                                        return permissionText(from: peer, for: .banSendInline, cachedData: cachedData)
                                                    }
                                                }

                                                if let media = message.anyMedia, !(media is TelegramMediaWebpage) {
                                                    return checkMediaPermission(media, for: peer, cachedData: cachedData)
                                                }

                                                return permissionText(from: peer, for: .banSendText, cachedData: cachedData)
                                            }

                                            if !errors.isEmpty {
                                                resultGroup?.complete(index: hasText ? 1 : 0, result: .rejected)
                                                let alertPresentation = forwardingContext.beginPresentation()
                                                if let spec = ChatSendPresentation.output("forwardPermission", fields: ["errors": .list(errors.map(Value.string))]),
                                                   case .record = spec {
                                                    LoomAsk.present(for: context.window, spec: spec, appName: appName, images: nil) { _ in
                                                        alertPresentation.end()
                                                    }
                                                } else {
                                                    alertPresentation.end()
                                                }

                                                return .complete()
                                            }

                                            return Sender.forwardMessages(messageIds: messages.map { $0.id }, context: context, peerId: destinationPeerId, replyId: destinationReply, threadId: destinationThreadId, hideNames: hideNames, hideCaptions: hideCaptions, silent: silent, atDate: atDate, sendAsPeerId: currentSendAsPeerId) |> afterNext { ids in
                                                resultGroup?.complete(index: hasText ? 1 : 0, buildResult: { chatAnalyticsEnqueueResult(ids) })
                                            } |> ignoreValues
                                        }))
                                    }

                                } else {
                                    startSending()
                                    invokeSignal = makeTextSignal(origin)
                                }

                                if fwdIds.isEmpty, atDate == nil, hasText, presentation.botMenu?.revealed != true, controller.historyState.isDownOfHistory {
                                    controller.textSendFlight?.launch(compactSource: rewrittenInput != nil)
                                }

                                _ = origin.preservingPresentation(invokeSignal |> deliverOnMainQueue).start(completed: {
                                    resultGroup?.end()
                                    if startedSending { scrollAfterSend() }
                                })
                                
                            }
                            
                            confirmChatPaidMessages(chatInteraction, count: messagesCount, analyticsContext: schedulingAnalyticsContext, invoke: invoke, cancelled: {
                                submission?.discard()
                            })
                        }
                    }
                    
                    switch strongSelf.mode {
                    case .scheduled:
                        if let atDate = atDate {
                            apply(strongSelf, atDate: atDate.date, repeatPeriod: atDate.repeatPeriod)
                        } else if presentation.state != .editing, let peer = chatInteraction.peer {
                            DispatchQueue.main.async { [strongSelf] in
                                strongSelf.selectSendDate(for: peer.id, analyticsContext: schedulingAnalyticsContext, action: deferredSendAction, onInvalidated: { submission?.discard() }, selected: apply)
                            }
                        } else {
                            apply(strongSelf, atDate: nil, repeatPeriod: nil)
                        }
                    case .history, .thread, .pinned, .customChatContents:
                        delay(0.1, closure: {
                            if atDate != nil {
                                strongSelf.openScheduledChat()
                            }
                        })
                        apply(strongSelf, atDate: atDate?.date, repeatPeriod: atDate?.repeatPeriod)
                    case let .customLink(contents):
                        submission?.discard()
                        contents.saveText?(presentation.effectiveInput)
                        strongSelf.navigationController?.back(checkHandler: false)
                    case .preview:
                        break
                    }
                    
                } else {
                    if presentation.inputForSending.inputText.trimmed.isEmpty, presentation.interfaceState.forwardMessageIds.isEmpty, chatInteraction.richTextDraft == nil || presentation.textRestriction != nil, presentation.interfaceState.editState == nil {
                        submission?.skip(part: part)
                    } else {
                        submission?.complete(part: part, result: .rejected)
                    }
                    if let suggest = presentation.interfaceState.suggestPost, suggest.amount == nil {
                        strongSelf.chatInteraction.editPostSuggestion(suggest)
                        return
                    }
                    if let editState = presentation.interfaceState.editState, editState.inputState.inputText.isEmpty {
                        if strongSelf.mode.customChatContents?.kind.isAIAssistant == true {
                            strongSelf.genericView.inputView.textFieldContainer.shake()
                            return
                        }
                        if editState.message.media.isEmpty || editState.message.anyMedia is TelegramMediaWebpage {
                            strongSelf.chatInteraction.deleteMessages([editState.message.id], nil)
                            return
                        }
                    }
                    let action = strongSelf.genericView.inputView.currentActionRegion
                    if let slowMode = presentation.slowMode {
                        if let errorText = presentation.slowModeErrorText {
                            if let action {
                                if let slowMode = presentation.slowMode, slowMode.timeout != nil {
                                    showSlowModeTimeoutTooltip(slowMode, for: action.view, rect: action.rect)
                                } else {
                                    strongSelf.genericView.inputView.showActionTooltip(errorText)
                                }
                            }
                            if let last = slowMode.sendingIds.last {
                                strongSelf.chatInteraction.focusMessageId(nil, .init(messageId: last, string: nil), .CenterEmpty)
                            } else {
                                strongSelf.genericView.inputView.textFieldContainer.shake()
                            }
                        } else {
                            strongSelf.genericView.inputView.textFieldContainer.shake()
                        }
                       
                    }
                }
            }
        }

        chatInteraction.sendAIEditorResult = { [weak self] in
            self?.cancelAlwaysUseAIRequest()
            sendMessage(true, nil, nil, nil, 0, nil)
        }

        chatInteraction.sendMessageWithAnalytics = { [weak self] silent, atDate, messageEffect, submission, part in
            guard let self else {
                submission?.discard()
                return
            }
            let interaction = self.chatInteraction
            let presentation = interaction.presentation
            let draft = presentation.effectiveInput
            if interaction.appliedAIEditorDraft != nil {
                self.cancelAlwaysUseAIRequest()
                sendMessage(silent, atDate, messageEffect, submission, part, nil)
                return
            }
            guard let settings = self.alwaysUseAISettings, let mode = settings.mode,
                  interaction.alwaysUseAIEditorPeerId != nil, presentation.state == .normal,
                  presentation.abilityToSend, presentation.interfaceState.editState == nil,
                  presentation.interfaceState.suggestPost == nil, presentation.sendPaidMessageStars == nil,
                  presentation.interfaceState.forwardMessageIds.isEmpty, interaction.richTextDraft == nil,
                  !draft.inputText.trimmed.isEmpty,
                  self.nextTransaction.with({ $0 == nil }), !interaction.isPreparingForwardSend else {
                sendMessage(silent, atDate, messageEffect, submission, part, nil)
                return
            }
            if self.alwaysUseAIRequestId != nil {
                submission?.discard()
                return
            }
            if let failed = self.alwaysUseAIFailedDraft {
                self.alwaysUseAIFailedDraft = nil
                if failed.inputText == draft.inputText, failed.attributes == draft.attributes {
                    sendMessage(silent, atDate, messageEffect, submission, part, nil)
                    return
                }
            }

            let id = UUID()
            self.alwaysUseAIRequestId = id
            let inputView = self.genericView.inputView
            if !context.isLite(.animations), !Platform.current.accessibility.reduceMotion,
               let send = inputView.sendButton.sendAnchor,
               let animation = ChatAIRewriteAnimation(field: inputView.textFieldContainer, send: send, editor: inputView.textView) {
                self.alwaysUseAIAnimation = animation
            }
            inputView.sendButton.setAIRewriteInProgress(true)
            let deferred = interaction.captureDeferredSendAction()
            let origin = interaction.captureAnalyticsContext(inherited: submission?.context ?? Analytics.shared.unresolvedContext())
            let finish: (ChatTextInputState?) -> Void = { [weak self, weak interaction] input in
                guard let self, let interaction, self.alwaysUseAIRequestId == id else {
                    submission?.discard()
                    return
                }
                let current = interaction.presentation.effectiveInput
                guard deferred.takeIfCurrent(onInvalidated: { submission?.discard() }),
                      self.alwaysUseAISettings == settings, current.inputText == draft.inputText, current.attributes == draft.attributes else {
                    self.cancelAlwaysUseAIRequest()
                    submission?.discard()
                    return
                }
                guard let input else {
                    self.cancelAlwaysUseAIRequest()
                    self.alwaysUseAIFailedDraft = draft
                    submission?.discard()
                    let message = L.chat.controllerAIRewriteFailed
                    LoomAppUI.toast(message, for: context.window)
                    return
                }
                guard let animation = self.alwaysUseAIAnimation else {
                    self.alwaysUseAIRequestId = nil
                    self.genericView.inputView.sendButton.setAIRewriteInProgress(false)
                    sendMessage(silent, atDate, messageEffect, submission, part, input)
                    return
                }

                animation.dissolveDraft()
                let inputView = self.genericView.inputView
                inputView.aiRewriteHeightFloor = inputView.textView.scrollView.frame.height
                self.alwaysUseAIPreviewDraft = input
                interaction.update(animated: false) { $0.withUpdatedEffectiveInputState(input) }
                inputView.inputDidUpdateLayout(animated: false)
                inputView.view.layoutSubtreeIfNeeded()
                animation.revealWords()
                let departure = interaction.captureDeferredSendAction()
                DispatchQueue.main.asyncAfter(deadline: .now() + ChatAIRewriteMotion.departureStart + ChatAIRewriteMotion.departureDuration) { [weak self, weak interaction] in
                    guard let self, let interaction, self.alwaysUseAIRequestId == id else {
                        submission?.discard()
                        return
                    }
                    self.alwaysUseAIRequestId = nil
                    self.stopAlwaysUseAIAnimation()
                    let current = interaction.presentation.effectiveInput
                    guard departure.takeIfCurrent(onInvalidated: { submission?.discard() }),
                          self.alwaysUseAISettings == settings, current.inputText == input.inputText, current.attributes == input.attributes else {
                        submission?.discard()
                        return
                    }
                    sendMessage(silent, atDate, messageEffect, submission, part, input)
                }
            }
            let request = context.engine.messages.composeAIMessage(text: .plain(text: draft.inputText, entities: draft.messageTextEntities()), mode: mode)
            |> map { result -> ChatTextInputState? in
                guard case let .plain(text, entities) = result.text, !text.trimmed.isEmpty else { return nil }
                let count = (text as NSString).length
                var attributes = chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities), associatedMedia: draft.inlineMedia)
                if draft.hasExcludedAnalytics {
                    attributes.append(.analyticsExcluded(0..<count))
                }
                return ChatTextInputState(inputText: text, selectionRange: count..<count, attributes: attributes)
            }
            |> `catch` { _ -> Signal<ChatTextInputState?, NoError> in .single(nil) }
            |> timeout(15.0, queue: .mainQueue(), alternate: .single(nil))
            |> deliverOnMainQueue
            |> mapToSignal { [weak self] input -> Signal<ChatTextInputState?, NoError> in
                let remaining = self?.alwaysUseAIAnimation?.remainingProcessingTime ?? 0
                if input != nil, remaining > 0 {
                    return .single(input) |> SwiftSignalKit.delay(remaining, queue: .mainQueue())
                }
                return .single(input)
            }
            self.alwaysUseAIRequestDisposable.set(origin.preservingPresentation(request).start(next: finish))
        }

        chatInteraction.sendMessageMenu = { [weak self] fromEffect in
            guard let self else { return .single(nil) }
            let chatInteraction = self.chatInteraction
            let presentation = chatInteraction.presentation
            guard let peer = presentation.peer, presentation.slowMode?.hasLocked != true, presentation.state == .normal else { return .single(nil) }
            let origin = chatInteraction.captureAnalyticsContext()
            let analyticsPresentation = origin.beginPresentation()
            defer { analyticsPresentation.end() }
            var facts: [String: Value] = [
                "effect": .bool(fromEffect),
                "mode": .string(chatSendMenuMode(chatInteraction.mode)),
                "live": .bool(ChatVoiceTranscription.isLiveDictationEnabled),
                "transcriber": .bool(chatInteraction.voiceTranscription != nil),
                "recording": .bool(chatInteraction.presentation.recordingState != nil),
                "shortcut": .string(ChatDictationShortcut.current.rawValue),
            ]
            var actions: [String: () -> Void] = [
                "removeEffect": { [weak self] in
                    self?.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedMessageEffect(nil) } }
                },
                "dictate": { [weak chatInteraction] in
                    chatInteraction?.startRecording(locked: true, dictate: true)
                },
            ]
            if !fromEffect, let send = sendMessageMenuFacts(chatInteraction: chatInteraction, send: { [weak chatInteraction] silent, schedule in
                chatInteraction?.sendMessage(silent, schedule, chatInteraction?.presentation.messageEffect)
            }) {
                facts.merge(send.facts) { $1 }
                actions.merge(send.actions) { $1 }
                if let peerId = chatInteraction.alwaysUseAIEditorPeerId {
                    facts["hasText"] = .bool(!presentation.effectiveInput.inputText.trimmed.isEmpty)
                    facts["autoRewrite"] = .bool(self.alwaysUseAISettings?.mode != nil)
                    actions["rewrite"] = { [weak chatInteraction] in chatInteraction?.openAIEditor(morphRegion: nil) }
                    actions["stopRewrite"] = {
                        _ = (context.engine.messages.setAiComposeChatStyle(peerId: peerId, style: nil) |> deliverOnMainQueue).startStandalone(error: { _ in
                            LoomAppUI.toast(L.unscoped.unknownError, for: context.window)
                        }, completed: {
                            ChatAIEditorSettings.save(nil, postbox: context.account.postbox, peerId: peerId)
                            LoomAppUI.toast(L.chat.alwaysUseAIHintOffTitle, for: context.window)
                        })
                    }
                }
            }

            let reactions:Signal<[AvailableMessageEffects.MessageEffect], NoError> = context.diceCache.availableMessageEffects |> map { view in
                return view?.messageEffects ?? []
            } |> deliverOnMainQueue |> take(1)
                        
            return origin.preservingPresentation(reactions) |> map { [weak self] reactions in
                
                let width = ContextAddReactionsListView.width(for: reactions.count, maxCount: 7, allowToAll: true)
                let aboveText: String = L.chat.contextMessageEffectAdd
                
                let w_width = width + 20
                let aboveHint = ContextAddReactionsListView.premiumHint(aboveText, width: w_width, openPremium: {
                    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: chatInteraction.peerId, inherited: origin)
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .messageEffects, true, nil, origin))
                })

                let rect = NSMakeRect(0, 0, w_width, 40 + 20 + aboveHint.frame.height + 4)
                
                let panel = MenuPanelWindow(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
                panel._canBecomeMain = false
                panel._canBecomeKey = false
                panel.level = .popUpMenu
                panel.backgroundColor = .clear
                panel.isOpaque = false
                panel.hasShadow = false
                

                var selectedItems: [ChatHistoryEmojiSelectedItem] = []
                
                if let effect = presentation.interfaceState.messageEffect {
                    selectedItems.append(.init(source: .custom(effect.effect.effectSticker.fileId.id), type: .transparent))
                }
                
                let update:(Int64, NSRect?)->Void = { fileId, fromRect in
                    let effect = reactions.first(where: {
                        $0.effectSticker.fileId.id == fileId
                    })
                    let current = self?.chatInteraction.presentation.interfaceState.messageEffect
                    let value: ChatInterfaceMessageEffect?
                    if let effect, current?.effect != effect {
                        value = ChatInterfaceMessageEffect(effect: effect, fromRect: fromRect)
                    } else {
                        value = nil
                    }
                    self?.chatInteraction.update {
                        $0.updatedInterfaceState { $0.withUpdatedMessageEffect(value) }
                    }
                }
                
                let reveal: (StickerFrameSource) -> Void = { source in
                    guard ChatHistoryUIHooks.isInstalled else { return }
                    let show = ChatHistoryUIHooks.shared.makeReactionsWindow(context, peerId, selectedItems, .messageEffects, { sticker, fromRect in
                        update(sticker.file.fileId.id, fromRect)
                    }, nil)
                    ChatReactionSlot.reveal(source, using: show)
                }
                
                let available: [ContextReaction] = Array(reactions.map { value in
                    return .custom(value: .custom(value.effectSticker.fileId.id), fileId: value.effectSticker.fileId.id, value.effectSticker._parse(), isSelected: presentation.interfaceState.messageEffect?.effect.effectSticker.fileId.id == value.effectSticker.fileId.id)
                }.prefix(7))
                
                let view = ContextAddReactionsListView.make(frame: rect, context: context, list: available, add: { value, checkPrem, fromRect in
                    if case let .custom(fileId) = value {
                        update(fileId, fromRect)
                    }
                }, revealReactions: reveal, aboveText: aboveHint)
                
                
                panel.contentView?.addSubview(view)
                panel.contentView?.wantsLayer = true
                view.autoresizingMask = [.width, .height]
                
                return ChatSendMenuFacts(facts: facts, actions: actions, topWindow: peer.isUser && peer.id != context.peerId ? panel : nil)
            }
        }

        chatInteraction.appendAttributedText = { [weak self] attr in
            _ = self?.chatInteraction.appendText(attr)
        }

        let sendPlainText: (String, AnalyticsContext?, AnalyticsRecordingRequest?) -> Void = { [weak self] text, inheritedContext, request in
            guard let strongSelf = self, let peer = strongSelf.chatInteraction.presentation.peer else {
                request?.end()
                return
            }
            let destination = makePeerId()
            let analyticsContext = (inheritedContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: destination)
            let analyticsPresentation = analyticsContext.beginPresentation()
            defer { analyticsPresentation.end() }
            guard strongSelf.canSend(to: peer) else {
                request?.fail(.chatPermission)
                return
            }
            switch strongSelf.mode {
            case .history, .thread:
                if customChatContents != nil { request?.end() }
            default:
                request?.end()
            }
            let input = ChatTextInputState(inputText: text)
            confirmChatPaidMessages(strongSelf.chatInteraction, count: chatPaidMessageTextCount(input), analyticsContext: analyticsContext, invoke: {
                let presentation = strongSelf.chatInteraction.presentation
                let submission = request?.commit(scheduled: false)
                let observedResult: ((Int, [MessageId?]) -> Void)? = submission.map { submission in
                    return { expectedCount, ids in
                        submission.completeEnqueue {
                            guard expectedCount > 0, ids.count == expectedCount else { return nil }
                            if ids.allSatisfy({ $0 != nil }) { return .accepted }
                            return ids.contains(where: { $0 != nil }) ? .partiallyAccepted : .rejected
                        }
                    }
                }
                let signal = Sender.enqueue(input: input, context: context, peerId: destination, replyId: takeReplyId(), threadId: threadId64(), sendAsPeerId: presentation.currentSendAsPeerId, customChatContents: customChatContents, sendPaidMessageStars: takePaidMessageStars(), observedResult: observedResult)
                _ = analyticsContext.preservingPresentation(signal |> deliverOnMainQueue).start(completed: {
                    submission?.end()
                    scrollAfterSend()
                })
            }, cancelled: {
                request?.end()
            })
        }

        chatInteraction.sendPlainText = { text in
            sendPlainText(text, nil, nil)
        }

        chatInteraction.hashtag = { [weak self] hashtag in
            context.bindings.globalSearch(hashtag, self?.chatInteraction.hiddenChatsFloor == nil ? peerId : nil, nil)
        }

        chatInteraction.sendLocation = { [weak self] coordinate, venue in
            let media = TelegramMediaMap(latitude: coordinate.latitude, longitude: coordinate.longitude, heading: nil, accuracyRadius: nil, venue: venue, liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil)
            self?.chatInteraction.sendMedias([media], ChatTextInputState(), false, nil, false, nil, false, nil, false)
        }

        chatInteraction.sendMessageShortcut = { item in
            if let shortcutId = item.id {
                context.engine.accountData.sendMessageShortcut(peerId: peerId, id: shortcutId)
            }
        }

        chatInteraction.sendInlineResult = { [weak self] (results,result) in
            let deferredSendAction = self?.chatInteraction.captureDeferredSendAction()
            let confirmationAction = self?.chatInteraction.captureDeferredSendAction()
            let schedulingAnalyticsContext = self?.chatInteraction.captureAnalyticsContext() ?? Analytics.shared.unresolvedContext()
            if let strongSelf = self {
                let invoke:()->Void = { [weak strongSelf] in
                    guard confirmationAction?.takeIfCurrent() == true else { return }
                    guard let strongSelf = strongSelf else {
                        return
                    }
                    func apply(_ controller: ChatController, atDate: Int32?) {
                        let destinationPeerId = makePeerId()
                        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: destinationPeerId, inherited: schedulingAnalyticsContext.restricting(peerId: results.botId))
                        let presentation = origin.beginPresentation()
                        defer { presentation.end() }
                        guard let message = context.engine.messages.outgoingMessageWithChatContextResult(to: destinationPeerId, threadId: threadId64(), botId: results.botId, result: result, replyToMessageId: takeReplyId(), replyToStoryId: nil, hideVia: false, silentPosting: false, scheduleTime: atDate, sendPaidMessageStars: takePaidMessageStars(), postpone: false, correlationId: nil) else { return }
                        let sendObservation = controller.makeMessageSendObservation(chatAnalyticsMessageKind(result), analyticsContext: origin, scheduled: atDate != nil, silent: false)
                        _ = origin.preservingPresentation(enqueueMessages(account: context.account, peerId: destinationPeerId, messages: [message])).start(next: { ids in
                            sendObservation?.complete(expectedCount: 1, ids: ids)
                        })
                        _ = controller.nextTransaction.swap(afterSentTransition)
                    }
                    switch strongSelf.mode {
                    case .history, .thread, .customChatContents:
                        apply(strongSelf, atDate: nil)
                    case .scheduled:
                        if let peer = strongSelf.chatInteraction.peer {
                            strongSelf.selectSendDate(for: peer.id, analyticsContext: schedulingAnalyticsContext, action: deferredSendAction, selected: { controller, date, _ in
                                apply(controller, atDate: Int32(date.timeIntervalSince1970))
                            })
                        }
                    case .pinned, .customLink, .preview:
                        break
                    }
                }
                
                confirmChatPaidMessages(strongSelf.chatInteraction, count: 1, analyticsContext: schedulingAnalyticsContext, invoke: invoke)

            }
            
        }

        chatInteraction.sendMedia = { [weak self] media in
            self?.chatInteraction.sendMediaWithJourney?(media, nil, nil)
        }

        let sendMediaWithAnalytics: ([MediaSenderContainer], AnalyticsMediaJourney?, AnalyticsContext?, AnalyticsRecordingRequest?) -> Void = { [weak self] media, journey, analyticsContext, recordingRequest in
            let analyticsContext = (self?.chatInteraction.captureAnalyticsContext(inherited: analyticsContext ?? Analytics.shared.unresolvedContext()) ?? Analytics.shared.unresolvedContext()).restricting(peerId: peerId)
            journey?.restrict(to: analyticsContext)
            recordingRequest?.restrict(to: analyticsContext)
            let analyticsPresentation = analyticsContext.beginPresentation()
            defer { analyticsPresentation.end() }
            if customChatContents != nil {
                recordingRequest?.end()
                journey?.discard()
            }
            if media.isEmpty {
                recordingRequest?.fail(.preparation)
                journey?.fail(.emptySelection)
                self?.chatInteraction.voiceSendFlight?.cancel()
                return
            }
            if let strongSelf = self, let peer = strongSelf.chatInteraction.peer {
                let currentSendAsPeerId = strongSelf.chatInteraction.presentation.currentSendAsPeerId
                func enqueue(_ controller: ChatController, to destination: PeerId, analyticsContext: AnalyticsContext, atDate: Date?, repeatPeriod: Int32?) {
                    let submission = journey?.beginSubmission(parts: 1, via: .direct, scheduled: atDate != nil, silent: false)
                    let resultGroup = submission?.group(part: 0, count: 1)
                    let recordingSubmission = recordingRequest?.commit(scheduled: atDate != nil)
                    let _ = analyticsContext.preservingPresentation(Sender.enqueue(media: media, context: context, peerId: destination, replyId: takeReplyId(), threadId: threadId64(), atDate: atDate, repeatPeriod: repeatPeriod, sendAsPeerId: currentSendAsPeerId, customChatContents: customChatContents, sendPaidMessageStars: takePaidMessageStars()) |> deliverOnMainQueue).start(next: { ids in
                        recordingSubmission?.complete {
                            guard media.count == 1, ids.count == 1 else { return nil }
                            return ids[0] != nil
                        }
                        resultGroup?.complete(index: 0, buildResult: {
                            guard ids.count == media.count else { return nil }
                            return chatAnalyticsEnqueueResult(ids)
                        })
                    }, completed: {
                        recordingSubmission?.end()
                        resultGroup?.end()
                        scrollAfterSend()
                    })
                    _ = controller.nextTransaction.swap(afterSentTransition)
                }
                switch strongSelf.mode {
                case .scheduled:
                    journey?.step(.openSchedule)
                    recordingRequest?.step(.openSchedule)
                    strongSelf.chatInteraction.voiceSendFlight?.cancel()
                    FeatureNavigationAppActions.selectDateObserved(strongSelf.context, strongSelf.context.window, nil, nil, .schedule(peer.id), analyticsContext: analyticsContext, selectedAt: { [weak strongSelf] date, repeatPeriod in
                        if let strongSelf = strongSelf {
                            let destination = makePeerId()
                            let analyticsContext = strongSelf.chatInteraction.captureAnalyticsContext(inherited: analyticsContext).restricting(peerId: destination)
                            journey?.restrict(to: analyticsContext)
                            recordingRequest?.restrict(to: analyticsContext)
                            analyticsContext.withChatPresentation { enqueue(strongSelf, to: destination, analyticsContext: analyticsContext, atDate: date, repeatPeriod: repeatPeriod) }
                        } else {
                            journey?.discard()
                            recordingRequest?.end()
                        }
                    }, cancelled: { [weak strongSelf] in
                        let analyticsContext = strongSelf?.chatInteraction.captureAnalyticsContext(inherited: analyticsContext) ?? Analytics.shared.unresolvedContext()
                        journey?.restrict(to: analyticsContext)
                        recordingRequest?.restrict(to: analyticsContext)
                        let analyticsPresentation = analyticsContext.beginPresentation()
                        defer { analyticsPresentation.end() }
                        journey?.step(.cancelSchedule)
                        journey?.cancel()
                        recordingRequest?.step(.cancelSchedule)
                        recordingRequest?.cancel()
                    }, dismissed: {
                        journey?.discard()
                        recordingRequest?.end()
                    })
                case .history, .thread, .customChatContents:
                    enqueue(strongSelf, to: peerId, analyticsContext: analyticsContext, atDate: nil, repeatPeriod: nil)
                case .pinned, .customLink, .preview:
                    journey?.discard()
                    recordingRequest?.end()
                }
            } else {
                journey?.discard()
                recordingRequest?.end()
            }
        }

        chatInteraction.sendMediaWithJourney = { media, journey, analyticsContext in
            sendMediaWithAnalytics(media, journey, analyticsContext, nil)
        }

        chatInteraction.sendRecordingMediaWithAnalytics = { media, analyticsContext, request in
            sendMediaWithAnalytics(media, nil, analyticsContext, request)
        }

        let sendAppFileWithAnalytics: (TelegramMediaFile, Bool, String?, Bool, ItemCollectionId?, ChatTextInputState?, ChatInteraction.Schedule?, AnalyticsContext?, AnalyticsStickerSendRequest?) -> Void = { [weak self] file, silent, query, schedule, collectionId, caption, preSchedule, inheritedContext, stickerRequest in
            let inherited = inheritedContext ?? self?.chatInteraction.captureAnalyticsContext() ?? Analytics.shared.unresolvedContext()
            let analyticsContext = (self?.chatInteraction.captureAnalyticsContext(inherited: inherited) ?? Analytics.shared.unresolvedContext()).restricting(peerId: makePeerId())
            let analyticsPresentation = analyticsContext.beginPresentation()
            defer { analyticsPresentation.end() }
            stickerRequest?.restrict(to: analyticsContext)
            if customChatContents != nil || analyticsContext.scope == nil || caption != nil {
                stickerRequest?.end()
            }
            guard let strongSelf = self, let peer = strongSelf.chatInteraction.peer else {
                stickerRequest?.end()
                return
            }
            if strongSelf.canSend(to: peer, media: file) {

                let invoke:()->Void = { [strongSelf] in
                    let origin = strongSelf.chatInteraction.captureAnalyticsContext(inherited: analyticsContext).restricting(peerId: makePeerId())
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    stickerRequest?.restrict(to: origin)
                    func apply(_ controller: ChatController, atDate: Date?, repeatPeriod: Int32?) {
                        let replyId = takeReplyId()
                        controller.nextTransaction.swap(nil)?()
                        let hasFwd = !controller.chatInteraction.presentation.interfaceState.forwardMessageIds.isEmpty
                        let resultContext = controller.chatInteraction.captureAnalyticsContext(inherited: origin).restricting(peerId: makePeerId())
                        let presentation = resultContext.beginPresentation()
                        defer { presentation.end() }
                        stickerRequest?.restrict(to: resultContext)
                        let sendObservation = controller.makeMessageSendObservation(chatAnalyticsMessageKind(file), analyticsContext: resultContext, scheduled: atDate != nil, silent: silent)
                        let observedResult: (Int, [MessageId?]) -> Void = { expectedCount, ids in
                            sendObservation?.complete(expectedCount: expectedCount, ids: ids)
                        }
                        if resultContext.scope == nil { stickerRequest?.end() }
                        let stickerSubmission = stickerRequest?.commit(scheduled: atDate != nil, silent: silent)
                        let completed: () -> Void = {
                            stickerSubmission?.end()
                            scrollAfterSend()
                        }
                        if let caption = caption {
                            let _ = resultContext.preservingPresentation(Sender.enqueue(media: [file], caption: caption, context: context, peerId: makePeerId(), replyId: replyId, threadId: threadId64(), silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, query: query, collectionId: collectionId, customChatContents: customChatContents, sendPaidMessageStars: takePaidMessageStars(), observedResult: observedResult) |> deliverOnMainQueue).start(completed: completed)
                        } else {
                            let _ = resultContext.preservingPresentation(Sender.enqueue(media: file, context: context, peerId: makePeerId(), replyId: replyId, threadId: threadId64(), silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, query: query, collectionId: collectionId, customChatContents: customChatContents, sendPaidMessageStars: takePaidMessageStars(), observedResult: observedResult) |> deliverOnMainQueue).start(next: { ids in
                                stickerSubmission?.complete {
                                    guard ids.count == 1 else { return nil }
                                    return ids[0] != nil ? .accepted : .terminalFailure(.enqueueRejected)
                                }
                            }, completed: completed)
                        }
                        let afterSent: () -> Void = {
                            let presentation = resultContext.beginPresentation()
                            defer { presentation.end() }
                            if hasFwd {
                                DispatchQueue.main.async {
                                    resultContext.withChatPresentation { self?.chatInteraction.sendMessage(false, nil, self?.chatInteraction.presentation.messageEffect) }
                                }
                            } else {
                                _afterSentTransition(false)
                            }
                        }
                        if atDate != nil {
                            afterSent()
                        } else {
                            _ = controller.nextTransaction.swap(afterSent)
                        }
                    }

                    if let preSchedule = preSchedule {
                        apply(strongSelf, atDate: preSchedule.date, repeatPeriod: preSchedule.repeatPeriod)
                        return
                    }

                    if strongSelf.mode == .scheduled || schedule {
                        stickerRequest?.step(.openSchedule)
                        FeatureNavigationAppActions.selectDateObserved(context, context.window, nil, nil, .schedule(peer.id), analyticsContext: origin, selectedAt: { [weak strongSelf] date, repeatPeriod in
                            if let controller = strongSelf {
                                apply(controller, atDate: date, repeatPeriod: repeatPeriod)
                            } else {
                                stickerRequest?.end()
                            }
                        }, cancelled: {
                            let presentation = origin.beginPresentation()
                            defer { presentation.end() }
                            stickerRequest?.step(.cancelSchedule)
                            stickerRequest?.cancel()
                        }, dismissed: {
                            origin.withChatPresentation { stickerRequest?.end() }
                        })
                    } else {
                        apply(strongSelf, atDate: nil, repeatPeriod: nil)
                    }
                }
                
                ChatSendPresentation.confirmSingleMessagePayment(strongSelf.chatInteraction, analyticsContext: analyticsContext, opened: {
                    stickerRequest?.step(.openConfirmation)
                }, accept: { interaction, apply in
                    let origin = interaction.captureAnalyticsContext(inherited: analyticsContext)
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    stickerRequest?.restrict(to: origin)
                    apply()
                }, cancel: {
                    let presentation = analyticsContext.beginPresentation()
                    defer { presentation.end() }
                    stickerRequest?.step(.cancelConfirmation)
                    stickerRequest?.cancel()
                }, dismissed: {
                    stickerRequest?.end()
                }, purchase: { [weak chatInteraction = strongSelf.chatInteraction] price in
                    guard let chatInteraction else { return }
                    let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    stickerRequest?.fail(.paymentRequired)
                    AppActions.perform(.featureShowStarsPurchase, context, (context.window, .stars, nil, price, origin))
                }, send: invoke)
            } else {
                stickerRequest?.fail(.chatPermission)
            }
        }

        chatInteraction.sendAppFile = { file, silent, query, schedule, collectionId, caption, preSchedule in
            sendAppFileWithAnalytics(file, silent, query, schedule, collectionId, caption, preSchedule, nil, nil)
        }

        chatInteraction.sendAppFileWithContext = { file, silent, query, schedule, collectionId, caption, preSchedule, analyticsContext in
            sendAppFileWithAnalytics(file, silent, query, schedule, collectionId, caption, preSchedule, analyticsContext, nil)
        }

        chatInteraction.sendCreatedStickerWithAnalytics = { file, analyticsContext, request in
            sendAppFileWithAnalytics(file, false, nil, false, nil, nil, nil, analyticsContext, request)
        }

        chatInteraction.sendMedias = { [weak self] medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText in
            self?.chatInteraction.sendMediasWithAnalytics?(medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText, nil, 0, [])
        }

        chatInteraction.sendMediasWithAnalytics = { [weak self] medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText, submission, part, spoilerIndices in
            let deferredSendAction = self?.chatInteraction.captureDeferredSendAction()
            let inherited = submission?.context ?? self?.chatInteraction.captureAnalyticsContext() ?? Analytics.shared.unresolvedContext()
            let schedulingAnalyticsContext = self?.chatInteraction.captureAnalyticsContext(inherited: inherited) ?? Analytics.shared.unresolvedContext()
            submission?.restrict(to: schedulingAnalyticsContext)
            let analyticsPresentation = schedulingAnalyticsContext.beginPresentation()
            defer { analyticsPresentation.end() }
            if customChatContents != nil {
                submission?.discard()
            }
            if let strongSelf = self, let contents = customChatContents, contents.acceptsStagedFiles, caption.inputText.isEmpty, atDate == nil, contents.stageMedia(medias) {
                _ = strongSelf.context.window.makeFirstResponder(strongSelf.genericView.inputView.textView.responder)
                return
            }
            if let strongSelf = self, let peer = strongSelf.chatInteraction.peer {
                
                let presentation = strongSelf.chatInteraction.presentation
                
                let canSend = medias.allSatisfy { strongSelf.canSend(to: peer, media: $0) } && ((additionText?.inputText.isEmpty ?? true) || presentation.textRestriction == nil)
                
                if canSend {
                    func apply(_ controller: ChatController, atDate: Date?, repeatPeriod: Int32?) {
                        let destinationPeerId = makePeerId()
                        let schedulingAnalyticsContext = controller.chatInteraction.captureAnalyticsContext(inherited: schedulingAnalyticsContext).restricting(peerId: destinationPeerId)
                        submission?.restrict(to: schedulingAnalyticsContext)
                        let analyticsPresentation = schedulingAnalyticsContext.beginPresentation()
                        defer { analyticsPresentation.end() }
                        let sendObservation = controller.makeMessageSendObservation(medias.count > 1 && isCollage ? .album : chatAnalyticsMessageKind(medias.first), analyticsContext: schedulingAnalyticsContext.restricting(peerId: destinationPeerId), scheduled: atDate != nil, silent: silent)
                        let resultGroup = submission?.group(part: part, count: 1)
                        let _ = schedulingAnalyticsContext.preservingPresentation(Sender.enqueue(media: medias, caption: caption, context: context, peerId: destinationPeerId, replyId: takeReplyId(), threadId: threadId64(), isCollage: isCollage, additionText: additionText, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, isSpoiler: isSpoiler, customChatContents: customChatContents, messageEffect: messageEffect, leadingText: leadingText, sendPaidMessageStars: takePaidMessageStars(), suggestPost: presentation.interfaceState.suggestPost, spoilerIndices: spoilerIndices, observedResult: { expectedCount, ids in
                            sendObservation?.complete(expectedCount: expectedCount, ids: ids)
                        }) |> deliverOnMainQueue).start(next: { ids in
                            resultGroup?.complete(index: 0, buildResult: { chatAnalyticsEnqueueResult(ids) })
                        }, completed: {
                            resultGroup?.end()
                            scrollAfterSend()
                        })
                        _ = controller.nextTransaction.modify { $0 ?? { _afterSentTransition(false) } }
                    }
                    switch strongSelf.mode {
                    case .history, .thread, .customChatContents:
                        DispatchQueue.main.async { [weak strongSelf] in
                            if let _ = atDate {
                                strongSelf?.openScheduledChat()
                            }
                        }
                        apply(strongSelf, atDate: atDate?.date, repeatPeriod: atDate?.repeatPeriod)
                    case .scheduled:
                        if let atDate = atDate {
                            apply(strongSelf, atDate: atDate.date, repeatPeriod: atDate.repeatPeriod)
                        } else {
                            strongSelf.selectSendDate(for: peer.id, analyticsContext: schedulingAnalyticsContext, action: deferredSendAction, onInvalidated: { submission?.discard() }, selected: apply)
                        }
                    case .pinned, .customLink, .preview:
                        break
                    }
                } else {
                    submission?.complete(part: part, result: .rejected)
                }
            } else {
                submission?.discard()
            }
        }

        chatInteraction.shareSelfContact = { [weak self] replyId in
            if self?.mode.customChatContents?.kind.isLocalConversation == true {
                return
            }
            if let strongSelf = self, let peer = strongSelf.chatInteraction.peer {
                if let myPeer = context.myPeer as? TelegramUser {
                    let media = TelegramMediaContact(firstName: myPeer.firstName ?? "", lastName: myPeer.lastName ?? "", phoneNumber: myPeer.phone ?? "", peerId: myPeer.id, vCardData: nil)
                    let canSend = strongSelf.canSend(to: peer, media: media)
                    if canSend {
                        let analyticsContext = strongSelf.chatInteraction.captureAnalyticsContext(sourcePeerId: replyId?.peerId)
                        confirmChatPaidMessages(strongSelf.chatInteraction, count: 1, analyticsContext: analyticsContext, invoke: { [weak strongSelf] in
                            guard let strongSelf else { return }
                            let sendObservation = strongSelf.makeMessageSendObservation(.contact, analyticsContext: analyticsContext.restricting(peerId: peerId), scheduled: false, silent: false, hasReply: replyId != nil)
                            _ = (Sender.shareContact(context: context, peerId: peerId, media: media, replyId: replyId.flatMap { .init(messageId: $0, quote: nil, innerSubject: nil) }, threadId: threadId64(), sendPaidMessageStars: takePaidMessageStars()) |> deliverOnMainQueue).start(next: { ids in
                                sendObservation?.complete(expectedCount: 1, ids: ids)
                            }, completed: scrollAfterSend)
                            _ = strongSelf.nextTransaction.swap(afterSentTransition)
                        })
                    }
                }
            }
        }

        chatInteraction.sendCommand = { [weak self] command in
            let deferredSendAction = self?.chatInteraction.captureDeferredSendAction()
            let schedulingAnalyticsContext = self?.chatInteraction.captureAnalyticsContext() ?? Analytics.shared.unresolvedContext()
            if let strongSelf = self,
               let contents = strongSelf.mode.customChatContents as? HTMLDemoChatContents,
               contents.handleGameCommand("/" + command.command.text) {
                strongSelf.chatInteraction.updateInput(with: "")
                return
            }
            if let strongSelf = self, strongSelf.mode.customChatContents?.inputCommands != nil {
                strongSelf.chatInteraction.updateInput(with: "/" + command.command.text)
                strongSelf.chatInteraction.sendMessage(false, nil, nil)
                return
            }
            if let strongSelf = self, let peer = strongSelf.chatInteraction.peer, strongSelf.canSend(to: peer) {
                func apply(_ controller: ChatController, atDate: Date?, repeatPeriod: Int32?) {
                    var commandText = "/" + command.command.text
                    if controller.chatInteraction.peerId.namespace != Namespaces.Peer.CloudUser, let addressName = command.peer.addressName, !addressName.isEmpty {
                        commandText += "@" + addressName
                    }
                    let input = ChatTextInputState(inputText: commandText)
                    confirmChatPaidMessages(controller.chatInteraction, count: chatPaidMessageTextCount(input), analyticsContext: schedulingAnalyticsContext, invoke: {
                        let destinationPeerId = makePeerId()
                        let ephemeralBotPeerId = command.command.isEphemeral ? command.peer.id : nil
                        let sendObservation = controller.makeMessageSendObservation(.text, analyticsContext: schedulingAnalyticsContext.restricting(peerId: destinationPeerId), scheduled: atDate != nil, silent: false)
                        _ = (Sender.enqueue(input: input, context: context, peerId: destinationPeerId, replyId: takeReplyId(), threadId: threadId64(), atDate: atDate, repeatPeriod: repeatPeriod, customChatContents: customChatContents, sendPaidMessageStars: takePaidMessageStars(), ephemeralBotPeerId: ephemeralBotPeerId, observedResult: { expectedCount, ids in
                            sendObservation?.complete(expectedCount: expectedCount, ids: ids)
                        }) |> deliverOnMainQueue).start(completed: scrollAfterSend)
                        controller.chatInteraction.updateInput(with: "")
                        _ = controller.nextTransaction.swap(afterSentTransition)
                    })
                }
                switch strongSelf.mode {
                case .scheduled:
                    DispatchQueue.main.async { [strongSelf] in
                        strongSelf.selectSendDate(for: peer.id, analyticsContext: schedulingAnalyticsContext, action: deferredSendAction, selected: apply)
                    }
                case .history, .thread, .customChatContents:
                    apply(strongSelf, atDate: nil, repeatPeriod: nil)
                case .pinned, .customLink, .preview:
                    break
                }
            }
        }

        chatInteraction.presentPreviewSender = { [weak self] urls, asMedia, caption, analyticsContext in
            self?.chatInteraction.presentPreviewSenderWithJourney?(urls, asMedia, caption, analyticsContext, nil)
        }

        chatInteraction.presentPreviewSenderWithJourney = { [weak self] urls, asMedia, caption, analyticsContext, journey in
            if let `self` = self {
                let analyticsContext = self.chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
                journey?.restrict(to: analyticsContext)
                let analyticsPresentation = analyticsContext.beginPresentation()
                defer { analyticsPresentation.end() }
                if let slowMode = self.chatInteraction.presentation.slowMode, let errorText = slowMode.errorText {
                    journey?.fail(.slowMode)
                    self.genericView.inputView.showAttachmentTooltip(errorText)
                    if !slowMode.sendingIds.isEmpty {
                        self.chatInteraction.focusMessageId(nil, .init(messageId: slowMode.sendingIds.last!, string: nil), .CenterEmpty)
                    }
                } else {
                                        
                    var updated:[URL] = []
                    for url in urls {
                        if url.path.contains("/T/TemporaryItems/") {
                            let newUrl = URL(fileURLWithPath: NSTemporaryDirectory() + url.path.nsstring.lastPathComponent)
                            try? FileManager.default.moveItem(at: url, to: newUrl)
                            if FileManager.default.fileExists(atPath: newUrl.path) {
                                updated.append(newUrl)
                            }
                        } else {
                            if FileManager.default.fileExists(atPath: url.path) {
                                updated.append(url)
                            }
                        }
                    }
                    
                    if !updated.isEmpty, let contents = self.mode.customChatContents, contents.acceptsStagedFiles {
                        journey?.discard()
                        contents.stageFiles(updated)
                        if let caption, caption.length > 0 {
                            self.chatInteraction.appendText(caption)
                        }
                        _ = self.context.window.makeFirstResponder(self.genericView.inputView.textView.responder)
                    } else if !updated.isEmpty {
                        if let editState = self.chatInteraction.presentation.interfaceState.editState {
                            let analyticsContext = analyticsContext.restricting(peerId: editState.message.id.peerId)
                            let analyticsPresentation = analyticsContext.beginPresentation()
                            defer { analyticsPresentation.end() }
                            journey?.discard()
                            if editState.message.media.isEmpty, updated.count == 1 {
                                if let media = updated.first {
                                    let replacement = self.chatInteraction.beginMediaReplacement(entry: .attachment, mode: .media, context: analyticsContext)
                                    self.updateMediaDisposable.set(analyticsContext.preservingPresentation(Sender.generateMedia(for: MediaSenderContainer(path: media.path, isFile: false), account: context.account, isSecretRelated: peerId.namespace == Namespaces.Peer.SecretChat) |> deliverOnMainQueue).start(next: { [weak self] media, _ in
                                        self?.chatInteraction.applyMediaReplacement(media, request: replacement)
                                    }))
                                }

                            } else {
                                ChatSendPresentation.present(ChatSendPresentation.output("editAttachment"), for: context.window)
                            }
                        } else {
                            if updated.count < urls.count {
                                journey?.blocked(.missingFiles)
                            }
                            journey?.selected(count: updated.count, mode: asMedia ? .media : .file)
                            ChatUIHooks.shared.showPreviewSender(updated, self.chatInteraction, asMedia, caption, analyticsContext, journey, { [weak self] in
                                guard let self else { return false }
                                guard let navigation = self.navigationController else { return true }
                                return navigation.controller === self.page
                            }, { [weak self] in self?.genericView.inputView.attachMorphRegion })
                        }
                    } else {
                        journey?.fail(urls.isEmpty ? .emptySelection : .missingFiles)
                    }
                }
            } else {
                journey?.discard()
            }
        }

        chatInteraction.setChatMessageAutoremoveTimeout = { [weak self] seconds in
            guard let strongSelf = self else {
                return
            }
            if let peer = strongSelf.chatInteraction.peer, strongSelf.canSend(to: peer) {
                _ = (context.engine.peers.setChatMessageAutoremoveTimeoutInteractively(peerId: peer.id, timeout: seconds) |> deliverOnMainQueue).start(completed: scrollAfterSend)
                _ = strongSelf.nextTransaction.swap(afterSentTransition)
            }
            scrollAfterSend()
        }
    }
}

func chatSendMenuItems(facts: [String: Value], actions: [String: () -> Void]) -> [ContextMenuItem] {
    var data: [String: Value] = [
        "effect": .bool(false),
        "send": .bool(false),
        "live": .bool(false),
        "transcriber": .bool(false),
        "recording": .bool(false),
        "shortcut": .string(ChatDictationShortcut.current.rawValue),
    ]
    data.merge(facts) { $1 }
    return LoomMenuHost.items("chat.input.send.menu", bundle: ChatInputPanelBundle.bundle, data: .record(LoomRecord(data)), handler: "rows", pick: { value in
        guard let id = value.asString, !ChatDictationShortcut.pick(id) else { return }
        actions[id]?()
    })
}

extension ChatInteraction {
    func submitDraft(_ text: String, _ attributes: [MessageAttribute], _ origin: AnalyticsContext,
                     custom: () -> Void = {}, sent: @escaping ([MessageId?]) -> Void = { _ in }, completed: @escaping () -> Void = {}) {
        let reply = presentation.interfaceState.replyMessageId ?? makeThreadReplySubject(peerId: peerId, threadId: chatLocation.threadId, isMonoforum: isMonoforum)
        let draft = EnqueueMessage.message(text: text, attributes: attributes, inlineStickers: [:], mediaReference: nil,
                                           threadId: chatLocation.threadId, replyToMessageId: reply, replyToStoryId: nil,
                                           localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        if let contents = mode.customChatContents {
            custom()
            _ = origin.preservingPresentation(contents.enqueueMessages(messages: [draft])).start()
        } else {
            let enqueue = ChatUIHooks.shared.draftMessages(interactionContext).enqueue
            _ = origin.preservingPresentation(enqueue(peerId, draft)).start(next: sent, completed: completed)
        }
        update { $0.updatedInterfaceState { $0.withUpdatedReplyMessageId(nil) } }
        if mode != .scheduled && attributes.contains(where: { $0 is OutgoingScheduleInfoMessageAttribute }) {
            delay(0.1) { [weak self] in
                guard let self else { return }
                self.captureAnalyticsContext(inherited: origin).withChatPresentation { self.openScheduledMessages() }
            }
        }
    }
}
