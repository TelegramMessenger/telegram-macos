import Cocoa
import ChatPermissions
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import AlertsUI
import ChatHistoryModel
import ChatModeTypes
import FeatureNavigation
import InputDataUI
import InstantPageRendering
import LocalAnimations
import MessageTextUtils
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import InputView
import HTMLBubbles
import AppAnalytics

extension ChatController {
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
//            self.reactionManager?.clearAndTempLock()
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
                if context.isPremium || context.premiumIsBlocked {
                    alert(for: context.window, info: L.chat.inputErrorMessageTooLong(text.length - Int(chatInteraction.maxInputCharacters)))
                } else if !context.premiumIsBlocked {
                    verifyAlert_button(for: context.window, information: L.chat.inputErrorMessageTooLong(text.length - Int(chatInteraction.maxInputCharacters)), ok: L.alert.ok, cancel: "", option: L.premium.getPremiumDouble, successHandler: { result in
                        let presentation = analyticsContext.beginPresentation()
                        defer { presentation.end() }
                        switch result {
                        case .thrid:
                            AppActions.perform(.featureShowPremiumLimit, context, (.caption(text.length), nil))
                        default:
                            break
                        }

                    })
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
                    self.genericView.inputView.textView.shake()
                    return
                }
                if let queued, let composer = contents as? ChatCustomComposer {
                    composer.editQueuedMessage(state.message.id, token: queued.token, text: inputState.inputText)
                } else {
                    contents.editMessage(id: state.message.id, text: inputState.inputText, media: media, entities: TextEntitiesMessageAttribute(entities: inputState.messageTextEntities()), webpagePreviewAttribute: webpagePreviewAttribute, disableUrlPreview: disableUrlPreview)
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
                self.chatInteraction.update({
                    $0.updatedInterfaceState({
                        $0.updatedEditState({
                            $0?.withUpdatedLoadingState(.none)
                        })
                    })
                })
                
            } else {
                let scheduleTime:Int32? = atDate != nil ? Int32(atDate!.timeIntervalSince1970) : nil
                
               
                self.chatInteraction.update({$0.updatedUrlPreview(nil).updatedInterfaceState({$0.updatedEditState({$0?.withUpdatedLoadingState(state.editMedia == .keep ? .loading : .progress(0.2))})})})
                        
                let scheduleAttr = scheduleTime.flatMap {
                    OutgoingScheduleInfoMessageAttribute(scheduleTime: $0, repeatPeriod: nil)
                }
                
                
                self.chatInteraction.editDisposable.set(analyticsContext.preservingPresentation(context.engine.messages.requestEditMessage(messageId: state.message.id, text: inputState.inputText, media: media, entities: TextEntitiesMessageAttribute(entities: inputState.messageTextEntities()), richText: nil, inlineStickers: inputState.inlineMedia, webpagePreviewAttribute: webpagePreviewAttribute, invertMediaAttribute: invertMediaAttribute, disableUrlPreview: disableUrlPreview, scheduleInfoAttribute: scheduleAttr) |> deliverOnMainQueue).start(next: { [weak self] progress in
                    guard let self, self.chatInteraction.isCurrentMediaEditSubmission(editSubmissionId), self.chatInteraction.presentation.interfaceState.editState?.message.id == state.message.id else { return }
                    if case let .done(applied) = progress {
                        mediaEditSubmission?.complete { applied ? .applied : nil }
                    }
                    switch progress {
                    case let .progress(progress):
                        if state.editMedia != .keep {
                            self.chatInteraction.update({$0.updatedInterfaceState({$0.updatedEditState({$0?.withUpdatedLoadingState(.progress(max(progress, 0.2)))})})})
                        }
                    default:
                        break
                    }
                    
                    }, error: { [weak self] error in
                        guard let self, self.chatInteraction.isCurrentMediaEditSubmission(editSubmissionId), self.chatInteraction.presentation.interfaceState.editState?.message.id == state.message.id else { return }
                        mediaEditSubmission?.complete {
                            if case .restricted = error { return .failed(.permission) }
                            return .failed(.requestFailed)
                        }
                        self.chatInteraction.update({ $0.updatedInterfaceState({ $0.updatedEditState({ $0?.withUpdatedLoadingState(.none) }) }) })
                        alert(for: context.window, info: L.unscoped.unknownError)
                    }, completed: { [weak self] in
                        mediaEditSubmission?.discard()
                        guard let self, self.chatInteraction.isCurrentMediaEditSubmission(editSubmissionId), self.chatInteraction.presentation.interfaceState.editState?.message.id == state.message.id else { return }
                        self.chatInteraction.beginEditingMessage(nil)
                        self.chatInteraction.update({
                            $0.updatedInterfaceState({
                                $0.updatedEditState({
                                    $0?.withUpdatedLoadingState(.none)
                                })
                            })
                        })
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
                showModalText(for: strongSelf.context.window, text: reason)
                return
            }
            if let strongSelf = self,
               let contents = strongSelf.mode.customChatContents as? HTMLDemoChatContents,
               contents.handleGameCommand(strongSelf.chatInteraction.presentation.effectiveInput.inputText) {
                strongSelf.chatInteraction.updateInput(with: "")
                return
            }
            #if DEBUG
            if let strongSelf = self,
               isChatSyntheticButtonsCommand(strongSelf.chatInteraction.presentation.effectiveInput.inputText) {
                insertSyntheticButtonsMessages(
                    context: strongSelf.context,
                    peerId: strongSelf.chatInteraction.peerId,
                    threadId: strongSelf.chatInteraction.chatLocation.threadId
                )
                strongSelf.chatInteraction.updateInput(with: "")
                return
            }
            if let strongSelf = self,
               isChatUnsupportedMessageCommand(strongSelf.chatInteraction.presentation.effectiveInput.inputText) {
                insertUnsupportedMockMessages(
                    context: strongSelf.context,
                    peerId: strongSelf.chatInteraction.peerId,
                    threadId: strongSelf.chatInteraction.chatLocation.threadId
                )
                strongSelf.chatInteraction.updateInput(with: "")
                return
            }
            if let strongSelf = self,
               isChatUnsupportedMessage2Command(strongSelf.chatInteraction.presentation.effectiveInput.inputText) {
                insertSupportedFileMockMessage(
                    context: strongSelf.context,
                    peerId: strongSelf.chatInteraction.peerId,
                    threadId: strongSelf.chatInteraction.chatLocation.threadId
                )
                strongSelf.chatInteraction.updateInput(with: "")
                return
            }
            if let strongSelf = self,
               isChatGramsModalCommand(strongSelf.chatInteraction.presentation.effectiveInput.inputText) {
                strongSelf.chatInteraction.updateInput(with: "")
                ChatNavigationHooks.shared.showFirstGramsModal(strongSelf.context, strongSelf.context.window)
                return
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
                    showModalText(for: context.window, text: L.chat.emptyMessageError)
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
                    let message: EnqueueMessage = .message(text: text, attributes: attributes, inlineStickers: [:],
                                                           mediaReference: nil, threadId: ci.chatLocation.threadId,
                                                           replyToMessageId: ci.presentation.interfaceState.replyMessageId ?? richTextThreadReplySubject(chatInteraction: ci), replyToStoryId: nil, localGroupingKey: nil,
                                                           correlationId: nil, bubbleUpEmojiOrStickersets: [])
                    let resultGroup = submission?.group(part: part, count: 1)
                    if let customChatContents = ci.mode.customChatContents {
                        submission?.discard()
                        _ = analyticsContext.preservingPresentation(customChatContents.enqueueMessages(messages: [message])).start()
                    } else {
                        _ = analyticsContext.preservingPresentation(enqueueMessages(account: context.account, peerId: ci.peerId, messages: [message])).start(next: { ids in
                            sendObservation?.complete(expectedCount: 1, resultCount: ids.count, acceptedCount: ids.compactMap { $0 }.count)
                            resultGroup?.complete(index: 0, buildResult: { chatAnalyticsEnqueueResult(ids) })
                        }, completed: {
                            resultGroup?.end()
                        })
                    }
                    ci.update { $0.updatedInterfaceState { $0.withUpdatedReplyMessageId(nil) } }
                    if ci.mode != .scheduled, date != nil {
                        delay(0.1, closure: { [weak ci] in
                            guard let ci else { return }
                            let origin = ci.captureAnalyticsContext(inherited: analyticsContext)
                            let analyticsPresentation = origin.beginPresentation()
                            defer { analyticsPresentation.end() }
                            ci.openScheduledMessages()
                        })
                    }
                }
                func applyRichDraft(_ date: Date?, _ repeatPeriod: Int32?, text: String = "", attributes: [MessageAttribute]) {
                    confirmChatPaidMessages(ci, count: 1, analyticsContext: schedulingAnalyticsContext, invoke: {
                        enqueueRichDraft(date, repeatPeriod, text: text, attributes: attributes)
                    }, cancelled: {
                        submission?.discard()
                    })
                }
                if ci.peerId.namespace == Namespaces.Peer.SecretChat {
                    confirmSecretChatRichTextFallback(window: context.window, blocks: outgoing) { text, attributes in
                        ci.storePendingRichTextDraft?()
                        guard deferredSendAction?.takeIfCurrent(onInvalidated: { submission?.discard() }) == true else { return }
                        applyRichDraft(nil, nil, text: text, attributes: attributes)
                    }
                    return
                }
                let attributes: [MessageAttribute] = [RichTextMessageAttribute(instantPage: draft, fullInstantPage: nil)]
                if let atDate {
                    applyRichDraft(atDate.date, atDate.repeatPeriod, attributes: attributes)
                } else if strongSelf.mode == .scheduled, let peer = ci.peer {
                    DispatchQueue.main.async {
                        showDateSelector(chatDateSelector(context: context, mode: .schedule(peer.id), analyticsContext: schedulingAnalyticsContext, selectedAt: { date, repeatPeriod in
                            guard deferredSendAction?.takeIfCurrent(onInvalidated: { submission?.discard() }) == true else { return }
                            applyRichDraft(date, repeatPeriod, attributes: attributes)
                        }), for: context.window)
                    }
                } else {
                    applyRichDraft(nil, nil, attributes: attributes)
                }
                return
            }
            if let strongSelf = self, !strongSelf.nextTransaction.isExutable, !strongSelf.chatInteraction.isPreparingForwardSend {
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
                        
                        let suggest = presentation.interfaceState.suggestPost
                        
                        var isSuggestEditing: Bool = false
                        if let suggest {
                            switch suggest.mode {
                            case .edit, .suggest:
                                isSuggestEditing = true
                            default:
                                break
                            }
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
                            if !presentation.inputForSending.inputText.trimmed.isEmpty {
                                setNextToTransaction = true
                                let paidMessageStars = takePaidMessageStars()
                                let urlPreview = urlPreviewMatchesInput(presentation, context: context) ? presentation.urlPreview : nil
                                let disabledUrl = presentation.interfaceState.effectiveComposeDisableUrlPreview
                                let disablePreview = disabledUrl != nil && (urlPreview == nil || urlPreview?.0 == disabledUrl)
                                makeTextSignal = { [weak controller] textContext in
                                    guard let controller else { submission?.discard(); return .complete() }
                                    if customChatContents == nil, let observe = ChatAgentHooks.shared.observe {
                                        observe(destinationPeerId, controller.chatInteraction.peer?.displayTitle ?? "", .messageSent(text: presentation.inputForSending.inputText))
                                    }
                                    let sendObservation = controller.makeMessageSendObservation(.text, analyticsContext: textContext, scheduled: atDate != nil, silent: silent)
                                    return Sender.enqueue(input: rewrittenInput ?? presentation.inputForSending, context: context, peerId: destinationPeerId, replyId: destinationReply, threadId: destinationThreadId, disablePreview: disablePreview, linkBelowMessage: presentation.interfaceState.linkBelowMessage, largeMedia: presentation.interfaceState.largeMedia, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, sendAsPeerId: currentSendAsPeerId, mediaPreview: rewrittenInput == nil ? urlPreview?.1 : nil, emptyHandler: { [weak controller] in
                                        _ = controller?.nextTransaction.execute()
                                    }, customChatContents: customChatContents, messageEffect: messageEffect, sendPaidMessageStars: paidMessageStars, suggestPost: presentation.interfaceState.suggestPost, observedResult: { expectedCount, ids in
                                        sendObservation?.complete(expectedCount: expectedCount, resultCount: ids.count, acceptedCount: ids.compactMap { $0 }.count)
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
                                            controller.nextTransaction.set(handler: afterSentTransition)
                                        }
                                    }
                                }
                                let invokeSignal: Signal<Never, NoError>
                                if !fwdIds.isEmpty {
                                    setNextToTransaction = true
                                    
                                    
                                    invokeSignal = controller.chatInteraction.prepareForwardSend(onInvalidated: { submission?.discard() }, request: {
                                        combineLatest(queue: .mainQueue(), context.account.postbox.messagesAtIds(fwdIds), context.account.postbox.loadedPeerWithId(peerId))
                                    }) |> mapToSignal { [weak controller] messages, peer -> Signal<Never, NoError> in
                                        guard let controller else { submission?.discard(); return .complete() }
                                        var forwardingContext = controller.chatInteraction.captureAnalyticsContext(inherited: origin).restricting(peerId: peer.id)
                                        for message in messages {
                                            if message.containsSecretMedia { forwardingContext = Analytics.shared.unresolvedContext() }
                                            forwardingContext = forwardingContext.restricting(peerId: message.id.peerId)
                                        }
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
                                                alert(for: context.window, info: errors.joined(separator: "\n\n"), onDeinit: {
                                                    alertPresentation.end()
                                                })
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

                                if fwdIds.isEmpty, atDate == nil, !presentation.inputForSending.inputText.trimmed.isEmpty, presentation.botMenu?.revealed != true, controller.historyState.isDownOfHistory {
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
                                showDateSelector(chatDateSelector(context: context, mode: .schedule(peer.id), analyticsContext: schedulingAnalyticsContext, selectedAt: { [weak strongSelf] date, repeatPeriod in
                                    guard deferredSendAction?.takeIfCurrent(onInvalidated: { submission?.discard() }) == true else { return }
                                    if let strongSelf = strongSelf {
                                        apply(strongSelf, atDate: date, repeatPeriod: repeatPeriod)
                                    }
                                }), for: context.window)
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
                        strongSelf.navigationController?.invokeBack(checkLock: false)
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
                            strongSelf.genericView.inputView.textView.shake()
                            return
                        }
                        if editState.message.media.isEmpty || editState.message.anyMedia is TelegramMediaWebpage {
                            strongSelf.chatInteraction.deleteMessages([editState.message.id], nil)
                            return
                        }
                    }
                    let actionView = strongSelf.genericView.inputView.currentActionView
                    if let slowMode = presentation.slowMode {
                        if let errorText = presentation.slowModeErrorText {
                            if let slowMode = presentation.slowMode, slowMode.timeout != nil {
                                showSlowModeTimeoutTooltip(slowMode, for: actionView)
                            } else {
                                tooltip(for: actionView, text: errorText)
                            }
                            if let last = slowMode.sendingIds.last {
                                strongSelf.chatInteraction.focusMessageId(nil, .init(messageId: last, string: nil), .CenterEmpty)
                            } else {
                                strongSelf.genericView.inputView.textView.shake()
                            }
                        } else {
                            strongSelf.genericView.inputView.textView.shake()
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
                  !self.nextTransaction.isExutable, !interaction.isPreparingForwardSend else {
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
            if !context.isLite(.animations), !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
               let send = inputView.sendButton.aiRewriteSend,
               let animation = ChatAIRewriteAnimation(field: inputView.textFieldContainer, send: send, text: inputView.textView.inputView) {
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
                    showModalText(for: context.window, text: message)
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
                inputView.container.aiRewriteHeightFloor = inputView.textView.frame.height
                self.alwaysUseAIPreviewDraft = input
                interaction.update(animated: false) { $0.withUpdatedEffectiveInputState(input) }
                inputView.inputDidUpdateLayout(animated: false)
                inputView.layoutSubtreeIfNeeded()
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
            guard let self else {
                return .single(nil)
            }
            let presentation = self.chatInteraction.presentation
            let chatInteraction = self.chatInteraction
            let origin = chatInteraction.captureAnalyticsContext()
            let analyticsPresentation = origin.beginPresentation()
            defer { analyticsPresentation.end() }
            
            guard let peer = presentation.peer else {
                return .single(nil)
            }
            
            let context = context
            if let slowMode = presentation.slowMode, slowMode.hasLocked {
                return .single(nil)
            }
            if presentation.state != .normal {
                return .single(nil)
            }
            var items:[ContextMenuItem] = []

            if fromEffect {
                switch chatInteraction.mode {
                case .history, .thread:
                    items.append(ContextMenuItem(L.modal.remove, handler: { [weak self] in
                        self?.chatInteraction.update {
                            $0.updatedInterfaceState {
                                $0.withUpdatedMessageEffect(nil)
                            }
                        }
                    }, itemMode: .destruct, itemImage: MenuAnimation.menu_clear_history.value))
                default:
                    break
                }
            } else {
                items = sendMessageMenuItems(chatInteraction: chatInteraction, send: { [weak chatInteraction] silent, schedule in
                    chatInteraction?.sendMessage(silent, schedule, chatInteraction?.presentation.messageEffect)
                }) ?? []
            }
            if ChatVoiceTranscription.isLiveDictationSupported, chatInteraction.voiceTranscription != nil, chatInteraction.presentation.state == .normal, chatInteraction.presentation.recordingState == nil {
                if !items.isEmpty {
                    items.append(ContextSeparatorItem())
                }
                items.append(ContextMenuItem(L.chat.inputDictationStart, handler: { [weak chatInteraction] in
                    chatInteraction?.startDictation()
                }, itemImage: MenuAnimation.menu_voice.value, keyEquivalent: .cmdr))
                items.append(ChatDictationShortcut.menuItem())
            }

            let reactions:Signal<[AvailableMessageEffects.MessageEffect], NoError> = context.diceCache.availableMessageEffects |> map { view in
                return view?.messageEffects ?? []
            } |> deliverOnMainQueue |> take(1)
                        
            return origin.preservingPresentation(reactions) |> map { [weak self] reactions in
                
                let width = ContextAddReactionsListView.width(for: reactions.count, maxCount: 7, allowToAll: true)
                let aboveText: String = L.chat.contextMessageEffectAdd
                
                let w_width = width + 20
                let color = theme.colors.darkGrayText.withAlphaComponent(0.8)
                let link = theme.colors.link.withAlphaComponent(0.8)
                let attributed = parseMarkdownIntoAttributedString(aboveText, attributes: .init(body: .init(font: .normal(.text), textColor: color), bold: .init(font: .medium(.text), textColor: color), link: .init(font: .normal(.text), textColor: link), linkAttribute: { link in
                    return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink("", { _ in
                        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: chatInteraction.peerId, inherited: origin)
                        let presentation = origin.beginPresentation()
                        defer { presentation.end() }
                        AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .messageEffects, true, nil, origin))
                    }))
                })).detectBold(with: .medium(.text))
                let aboveLayout = TextViewLayout(attributed, maximumNumberOfLines: 2, alignment: .center)
                aboveLayout.measure(width: w_width - 24)
                aboveLayout.interactions = LinkHooks.shared.globalLinkExecutor()
                
                let rect = NSMakeRect(0, 0, w_width, 40 + 20 + aboveLayout.layoutSize.height + 4)
                
                let panel = MenuPanelWindow(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
                panel._canBecomeMain = false
                panel._canBecomeKey = false
                panel.level = .popUpMenu
                panel.backgroundColor = .clear
                panel.isOpaque = false
                panel.hasShadow = false
                

                let reveal:((ContextAddReactionsListView & StickerFramesCollector)->Void)?
                
                
                var selectedItems: [ChatUIEmojiSelectedItem] = []
                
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
                        $0.updatedInterfaceState {
                            $0.withUpdatedMessageEffect(value)
                        }
                    }
                }
                
                reveal = { view in
                    ChatUIHooks.shared.showMessageEffectsWindow(context, peerId, selectedItems, { sticker, fromRect in
                        update(sticker.file.fileId.id, fromRect)
                    }, view)
                }
                
                let available: [ContextReaction] = Array(reactions.map { value in
                    return .custom(value: .custom(value.effectSticker.fileId.id), fileId: value.effectSticker.fileId.id, value.effectSticker._parse(), isSelected: presentation.interfaceState.messageEffect?.effect.effectSticker.fileId.id == value.effectSticker.fileId.id)
                }.prefix(7))
                
                let view = ContextAddReactionsListView(frame: rect, context: context, list: available, add: { value, checkPrem, fromRect in
                    switch value {
                    case let .custom(fileId):
                        update(fileId, fromRect)
                    default:
                        break
                    }
                }, radiusLayer: nil, revealReactions: reveal, aboveText: aboveLayout)
                
                
                panel.contentView?.addSubview(view)
                panel.contentView?.wantsLayer = true
                view.autoresizingMask = [.width, .height]
                
                let menu = ContextMenu(bottomAnchor: true)
                if peer.isUser, peer.id != context.peerId {
                    menu.topWindow = panel
                }
                
                for item in items {
                    menu.addItem(item)
                }
                return menu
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
            guard peer.canSendMessage(strongSelf.mode.isThreadMode, threadData: strongSelf.chatInteraction.presentation.threadInfo, cachedData: strongSelf.chatInteraction.presentation.cachedData) else {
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

        chatInteraction.afterSentTransition = afterSentTransition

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
                            sendObservation?.complete(expectedCount: 1, resultCount: ids.count, acceptedCount: ids.compactMap { $0 }.count)
                        })
                        controller.nextTransaction.set(handler: afterSentTransition)
                    }
                    switch strongSelf.mode {
                    case .history, .thread, .customChatContents:
                        apply(strongSelf, atDate: nil)
                    case .scheduled:
                        if let peer = strongSelf.chatInteraction.peer {
                            showDateSelector(chatDateSelector(context: context, mode: .schedule(peer.id), analyticsContext: schedulingAnalyticsContext, selectedAt: { [weak strongSelf] date, _ in
                                guard deferredSendAction?.takeIfCurrent() == true else { return }
                                if let strongSelf = strongSelf {
                                    apply(strongSelf, atDate: Int32(date.timeIntervalSince1970))
                                }
                            }), for: context.window)
                        }
                    case .pinned:
                        break
                    case .customLink:
                        break
                    case  .preview:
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
            if customChatContents != nil { recordingRequest?.end() }
            if customChatContents != nil {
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
                            let analyticsPresentation = analyticsContext.beginPresentation()
                            defer { analyticsPresentation.end() }
                            let submission = journey?.beginSubmission(parts: 1, via: .direct, scheduled: true, silent: false)
                            let resultGroup = submission?.group(part: 0, count: 1)
                            let recordingSubmission = recordingRequest?.commit(scheduled: true)
                            let _ = analyticsContext.preservingPresentation(Sender.enqueue(media: media, context: context, peerId: destination, replyId: takeReplyId(), threadId: threadId64(), atDate: date, repeatPeriod: repeatPeriod, sendAsPeerId: currentSendAsPeerId, customChatContents: customChatContents, sendPaidMessageStars: takePaidMessageStars()) |> deliverOnMainQueue).start(next: { ids in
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
                            strongSelf.nextTransaction.set(handler: afterSentTransition)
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
                    let submission = journey?.beginSubmission(parts: 1, via: .direct, scheduled: false, silent: false)
                    let resultGroup = submission?.group(part: 0, count: 1)
                    let recordingSubmission = recordingRequest?.commit(scheduled: false)
                    let _ = analyticsContext.preservingPresentation(Sender.enqueue(media: media, context: context, peerId: peerId, replyId: takeReplyId(), threadId: threadId64(), sendAsPeerId: currentSendAsPeerId, customChatContents: customChatContents, sendPaidMessageStars: takePaidMessageStars()) |> deliverOnMainQueue).start(next: { ids in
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
                    strongSelf.nextTransaction.set(handler: afterSentTransition)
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
            if peer.canSendMessage(strongSelf.mode.isThreadMode, media: file, threadData: strongSelf.chatInteraction.presentation.threadInfo, cachedData: strongSelf.chatInteraction.presentation.cachedData) {

                let invoke:()->Void = { [strongSelf] in
                    let origin = strongSelf.chatInteraction.captureAnalyticsContext(inherited: analyticsContext).restricting(peerId: makePeerId())
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    stickerRequest?.restrict(to: origin)
                    func apply(_ controller: ChatController, atDate: Date?, repeatPeriod: Int32?) {
                        let replyId = takeReplyId()
                        _ = controller.nextTransaction.execute()
                        let hasFwd = !controller.chatInteraction.presentation.interfaceState.forwardMessageIds.isEmpty
                        let resultContext = controller.chatInteraction.captureAnalyticsContext(inherited: origin).restricting(peerId: makePeerId())
                        let presentation = resultContext.beginPresentation()
                        defer { presentation.end() }
                        stickerRequest?.restrict(to: resultContext)
                        let sendObservation = controller.makeMessageSendObservation(chatAnalyticsMessageKind(file), analyticsContext: resultContext, scheduled: atDate != nil, silent: silent)
                        let observedResult: (Int, [MessageId?]) -> Void = { expectedCount, ids in
                            sendObservation?.complete(expectedCount: expectedCount, resultCount: ids.count, acceptedCount: ids.compactMap { $0 }.count)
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
                                    let presentation = resultContext.beginPresentation()
                                    defer { presentation.end() }
                                    self?.chatInteraction.sendMessage(false, nil, self?.chatInteraction.presentation.messageEffect)
                                }
                            } else {
                                _afterSentTransition(false)
                            }
                        }
                        if atDate != nil {
                            afterSent()
                        } else {
                            controller.nextTransaction.set(handler: afterSent)
                        }
                    }

                    if let preSchedule = preSchedule {
                        apply(strongSelf, atDate: preSchedule.date, repeatPeriod: preSchedule.repeatPeriod)
                        return
                    }

                    let shouldSchedule: Bool
                    switch strongSelf.mode {
                    case .scheduled:
                        shouldSchedule = true
                    default:
                        shouldSchedule = schedule
                    }

                    if shouldSchedule {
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
                            let presentation = origin.beginPresentation()
                            defer { presentation.end() }
                            stickerRequest?.end()
                        })
                    } else {
                        apply(strongSelf, atDate: nil, repeatPeriod: nil)
                    }
                }
                
                let chatInteraction = strongSelf.chatInteraction
                let presentation = chatInteraction.presentation
                let messagesCount = 1
                
                if let payStars = presentation.sendPaidMessageStars, let peer = presentation.peer, let starsState = presentation.starsState {
                    let starsPrice = Int(payStars.value * Int64(messagesCount))
                    let amount = L.star.listItemCount(starsPrice)
                    let showPurchase: () -> Void = {
                        let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
                        let presentation = origin.beginPresentation()
                        defer { presentation.end() }
                        stickerRequest?.fail(.paymentRequired)
                        AppActions.perform(.featureShowStarsPurchase, context, (context.window, .stars, nil, Int64(starsPrice), origin))
                    }
                    
                    if !presentation.alwaysPaidMessage {
                        
                        let messageCountText = L.chat.payStarsConfirmMessages(messagesCount)
                        
                        stickerRequest?.step(.openConfirmation)
                        let confirmationPresentation = analyticsContext.beginPresentation()
                        var confirmationResolved = false
                        verifyAlert(for: chatInteraction.interactionContext.window, header: L.chat.payStarsConfirmTitle, information: L.chat.payStarsConfirmText(peer.displayTitle, L.star.listItemCount(Int(payStars.value)), amount, messageCountText), ok: L.chat.payStarsConfirmPay(messagesCount), option: L.chat.payStarsConfirmCheckbox, optionIsSelected: false, successHandler: { result in
                            let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
                            let presentation = origin.beginPresentation()
                            defer { presentation.end() }
                            stickerRequest?.restrict(to: origin)
                            confirmationResolved = true
                            guard chatPaidMessagePriceIsCurrent(chatInteraction, payStars) else { return }
                            if starsState.balance.value >= starsPrice {
                                chatInteraction.update({ current in
                                    return current
                                        .withUpdatedAlwaysPaidMessage(result == .thrid)
                                })
                                if result == .thrid {
                                    FastSettings.toggleCofirmPaid(peer.id, price: Int(payStars.value))
                                }
                                invoke()
                            } else {
                                showPurchase()
                            }
                        }, cancelHandler: {
                            let presentation = analyticsContext.beginPresentation()
                            defer { presentation.end() }
                            confirmationResolved = true
                            stickerRequest?.step(.cancelConfirmation)
                            stickerRequest?.cancel()
                        }, onDeinit: {
                            DispatchQueue.main.async {
                                if !confirmationResolved { stickerRequest?.end() }
                                confirmationPresentation.end()
                            }
                        })
                        
                    } else {
                        if starsState.balance.value >= starsPrice {
                            invoke()
                        } else {
                            showPurchase()
                        }
                    }
                } else {
                    invoke()
                }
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
                _ = strongSelf.context.window.makeFirstResponder(strongSelf.genericView.inputView.textView.inputView)
                return
            }
            if let strongSelf = self, let peer = strongSelf.chatInteraction.peer {
                
                let presentation = strongSelf.chatInteraction.presentation
                
                let canSend = medias.map {
                    return peer.canSendMessage(strongSelf.mode.isThreadMode, media: $0, threadData: strongSelf.chatInteraction.presentation.threadInfo, cachedData: strongSelf.chatInteraction.presentation.cachedData)
                }.allSatisfy { $0 } && ((additionText?.inputText.isEmpty ?? true) || presentation.textRestriction == nil)
                
                if canSend {
                    
                    let invoke:()->Void = { [strongSelf] in
                        func apply(_ controller: ChatController, atDate: Date?, repeatPeriod: Int32?) {
                            let destinationPeerId = makePeerId()
                            let schedulingAnalyticsContext = controller.chatInteraction.captureAnalyticsContext(inherited: schedulingAnalyticsContext).restricting(peerId: destinationPeerId)
                            submission?.restrict(to: schedulingAnalyticsContext)
                            let analyticsPresentation = schedulingAnalyticsContext.beginPresentation()
                            defer { analyticsPresentation.end() }
                            let sendObservation = controller.makeMessageSendObservation(medias.count > 1 && isCollage ? .album : chatAnalyticsMessageKind(medias.first), analyticsContext: schedulingAnalyticsContext.restricting(peerId: destinationPeerId), scheduled: atDate != nil, silent: silent)
                            let resultGroup = submission?.group(part: part, count: 1)
                            let _ = schedulingAnalyticsContext.preservingPresentation(Sender.enqueue(media: medias, caption: caption, context: context, peerId: destinationPeerId, replyId: takeReplyId(), threadId: threadId64(), isCollage: isCollage, additionText: additionText, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, isSpoiler: isSpoiler, customChatContents: customChatContents, messageEffect: messageEffect, leadingText: leadingText, sendPaidMessageStars: takePaidMessageStars(), suggestPost: presentation.interfaceState.suggestPost, spoilerIndices: spoilerIndices, observedResult: { expectedCount, ids in
                                sendObservation?.complete(expectedCount: expectedCount, resultCount: ids.count, acceptedCount: ids.compactMap { $0 }.count)
                            }) |> deliverOnMainQueue).start(next: { ids in
                                resultGroup?.complete(index: 0, buildResult: { chatAnalyticsEnqueueResult(ids) })
                            }, completed: {
                                resultGroup?.end()
                                scrollAfterSend()
                            })
                            if !controller.nextTransaction.isExutable {
                                controller.nextTransaction.set(handler: {
                                    _afterSentTransition(false)
                                })
                            }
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
                                showDateSelector(chatDateSelector(context: context, mode: .schedule(peer.id), analyticsContext: schedulingAnalyticsContext, selectedAt: { [weak strongSelf] date, repeatPeriod in
                                    guard deferredSendAction?.takeIfCurrent(onInvalidated: { submission?.discard() }) == true else { return }
                                    if let strongSelf = strongSelf {
                                        apply(strongSelf, atDate: date, repeatPeriod: repeatPeriod)
                                    }
                                }), for: context.window)
                            }
                        case .pinned:
                            break
                        case .customLink:
                            break
                        case .preview:
                            break
                        }
                    }
                    invoke()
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
                    let canSend = peer.canSendMessage(strongSelf.mode.isThreadMode, media: media, threadData: strongSelf.chatInteraction.presentation.threadInfo, cachedData: strongSelf.chatInteraction.presentation.cachedData)
                    if canSend {
                        let analyticsContext = strongSelf.chatInteraction.captureAnalyticsContext(sourcePeerId: replyId?.peerId)
                        confirmChatPaidMessages(strongSelf.chatInteraction, count: 1, analyticsContext: analyticsContext, invoke: { [weak strongSelf] in
                            guard let strongSelf else { return }
                            let sendObservation = strongSelf.makeMessageSendObservation(.contact, analyticsContext: analyticsContext.restricting(peerId: peerId), scheduled: false, silent: false, hasReply: replyId != nil)
                            _ = (Sender.shareContact(context: context, peerId: peerId, media: media, replyId: replyId.flatMap { .init(messageId: $0, quote: nil, innerSubject: nil) }, threadId: threadId64(), sendPaidMessageStars: takePaidMessageStars()) |> deliverOnMainQueue).start(next: { ids in
                                sendObservation?.complete(expectedCount: 1, resultCount: ids.count, acceptedCount: ids.compactMap { $0 }.count)
                            }, completed: scrollAfterSend)
                            strongSelf.nextTransaction.set(handler: afterSentTransition)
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
            if let strongSelf = self, let peer = strongSelf.chatInteraction.peer, peer.canSendMessage(strongSelf.mode.isThreadMode, threadData: strongSelf.chatInteraction.presentation.threadInfo, cachedData: strongSelf.chatInteraction.presentation.cachedData) {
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
                            sendObservation?.complete(expectedCount: expectedCount, resultCount: ids.count, acceptedCount: ids.compactMap { $0 }.count)
                        }) |> deliverOnMainQueue).start(completed: scrollAfterSend)
                        controller.chatInteraction.updateInput(with: "")
                        controller.nextTransaction.set(handler: afterSentTransition)
                    })
                }
                switch strongSelf.mode {
                case .scheduled:
                    DispatchQueue.main.async { [strongSelf] in
                        showDateSelector(chatDateSelector(context: context, mode: .schedule(peer.id), analyticsContext: schedulingAnalyticsContext, selectedAt: { [weak strongSelf] date, repeatPeriod in
                            guard deferredSendAction?.takeIfCurrent() == true else {
                                return
                            }
                            if let strongSelf = strongSelf {
                                apply(strongSelf, atDate: date, repeatPeriod: repeatPeriod)
                            }
                        }), for: context.window)
                    }
                case .history, .thread, .customChatContents:
                    apply(strongSelf, atDate: nil, repeatPeriod: nil)
                case .pinned:
                    break
                case .customLink:
                    break
                case .preview:
                    break
                }
            }
        }

        chatInteraction.presentPreviewSender = { [weak self] urls, asMedia, attributedString, analyticsContext in
            self?.chatInteraction.presentPreviewSenderWithJourney?(urls, asMedia, attributedString, analyticsContext, nil)
        }

        chatInteraction.presentPreviewSenderWithJourney = { [weak self] urls, asMedia, attributedString, analyticsContext, journey in
            if let `self` = self {
                let analyticsContext = self.chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
                journey?.restrict(to: analyticsContext)
                let analyticsPresentation = analyticsContext.beginPresentation()
                defer { analyticsPresentation.end() }
                if let slowMode = self.chatInteraction.presentation.slowMode, let errorText = slowMode.errorText {
                    journey?.fail(.slowMode)
                    tooltip(for: self.genericView.inputView.attachMorphSource ?? self.genericView.inputView, text: errorText)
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
                        if let attributedString, attributedString.length > 0 {
                            self.chatInteraction.appendText(attributedString)
                        }
                        _ = self.context.window.makeFirstResponder(self.genericView.inputView.textView.inputView)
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
                                alert(for: context.window, info: L.chat.editAttachError)
                            }
                        } else {
                            if updated.count < urls.count {
                                journey?.blocked(.missingFiles)
                            }
                            journey?.selected(count: updated.count, mode: asMedia ? .media : .file)
                            if let preview = ChatUIHooks.shared.makePreviewSender(updated, self.chatInteraction, asMedia, attributedString, analyticsContext) {
                                if let journey = journey {
                                    ChatUIHooks.shared.attachPreviewJourney(preview, journey)
                                }
                                _ = ChatUIHooks.shared.bindPreviewSendValidation(preview, { [weak self] in
                                    guard let self else { return false }
                                    guard let navigation = self.navigationController else { return true }
                                    return navigation.controller === self
                                })
                                showModal(with: preview, for: context.window, morphSource: { [weak self] in self?.genericView.inputView.attachMorphSource })
                            } else {
                                journey?.discard()
                            }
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
            if let peer = strongSelf.chatInteraction.peer, peer.canSendMessage(strongSelf.mode.isThreadMode, threadData: strongSelf.chatInteraction.presentation.threadInfo, cachedData: strongSelf.chatInteraction.presentation.cachedData) {
                _ = (context.engine.peers.setChatMessageAutoremoveTimeoutInteractively(peerId: peer.id, timeout: seconds) |> deliverOnMainQueue).start(completed: scrollAfterSend)
                strongSelf.nextTransaction.set(handler: afterSentTransition)
            }
            scrollAfterSend()
        }

        chatInteraction.shareContact = { [weak self] peer in
            if self?.mode.customChatContents?.kind.isLocalConversation == true {
                return
            }
            if let strongSelf = self, let main = strongSelf.chatInteraction.peer {
                if let permissionText = permissionText(from: main, for: .banSendText, cachedData: strongSelf.chatInteraction.presentation.cachedData) {
                    showModalText(for: context.window, text: permissionText)
                    return
                }
                let media = TelegramMediaContact(firstName: peer.firstName ?? "", lastName: peer.lastName ?? "", phoneNumber: peer.phone ?? "", peerId: peer.id, vCardData: nil)
                let canSend = main.canSendMessage(strongSelf.mode.isThreadMode, media: media, threadData: strongSelf.chatInteraction.presentation.threadInfo, cachedData: strongSelf.chatInteraction.presentation.cachedData)
                if canSend {
                    _ = (Sender.shareContact(context: context, peerId: makePeerId(), media: media, replyId: takeReplyId(), threadId: threadId64(), sendPaidMessageStars: takePaidMessageStars()) |> deliverOnMainQueue).start(completed: scrollAfterSend)
                    strongSelf.nextTransaction.set(handler: afterSentTransition)
                }
            }
        }
    }
}
