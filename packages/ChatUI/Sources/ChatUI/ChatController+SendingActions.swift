import TelegramEngineBackend
import Foundation
import LoomUI; import PlatformServices
import TelegramCore
import SwiftSignalKit
import ChatHistoryModel
import ChatModeTypes
import FeatureNavigation
import InAppSettings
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
    func complete(expectedCount: Int, ids: [EngineMessage.Id?]) {
        complete(expectedCount: expectedCount, resultCount: ids.count, acceptedCount: ids.compactMap { $0 }.count)
    }
}

private extension ChatTextInputState {
    func typed(after sent: String?) -> ChatTextInputState {
        guard let sent else { return ChatTextInputState() }
        guard inputText.hasPrefix(sent) else { return self }
        let typed = textInputState().fragment(in: sent.length ..< max(sent.length, inputText.length)).textInputState()
        return typed.withUpdatedRange(typed.inputText.length ..< typed.inputText.length)
    }
}

extension ChatController {
    private func sendOrSchedule(_ schedule: ChatInteraction.Schedule?, context: AnalyticsContext, deferPicker: Bool = true,
                                onInvalidated: @escaping () -> Void = {}, send: @escaping (ChatController, Date?, Int32?) -> Void) {
        switch mode {
        case .scheduled where schedule == nil:
            guard let peer = chatInteraction.peer else { return }
            let show = { [action = chatInteraction.captureDeferredSendAction()] in
                showDateSelector(context: self.context, mode: .schedule(peer.id), analyticsContext: context, selectedAt: { [weak self] date, repeatPeriod in
                    guard action.takeIfCurrent(onInvalidated: onInvalidated), let self else { return }
                    send(self, date, repeatPeriod)
                })
            }
            if deferPicker { DispatchQueue.main.async(execute: show) } else { show() }
        case .history, .thread, .customChatContents, .scheduled: send(self, schedule?.date, schedule?.repeatPeriod)
        case .pinned, .customLink, .preview: break
        }
    }

    private func canSend(_ media: EngineRawMedia? = nil) -> Bool {
        guard let text = chatInteraction.presentation.sendRefusal(for: media) else { return true }
        LoomAppUI.toast(text, for: context.window)
        return false
    }

    private var canSendRichDraft: Bool {
        let presentation = chatInteraction.presentation, suggestion = presentation.interfaceState.suggestPost
        return presentation.state == .normal && presentation.textRestriction == nil && (suggestion == nil || suggestion?.amount != nil)
            && presentation.slowMode?.hasLocked != true && !presentation.slowModeMultipleLocked
    }

    private func setEditLoadingState(_ state: EditStateLoading) {
        chatInteraction.update {
            $0.updatedInterfaceState {
                $0.updatedEditState { $0?.withUpdatedLoadingState(state) }
            }
        }
    }

    func installSendingActions() {
        let context = self.context, chatInteraction = self.chatInteraction
        let peerId = chatInteraction.peerId, mode = chatInteraction.mode, customChatContents = mode.customChatContents
        var mediaEnqueued = Signal<Void, NoError>.single(())
        let scrollAfterSend:()->Void = { [weak self] in
            guard let `self` = self else { return }
            if !self.sentPromptKeepsPlace { self.chatInteraction.scrollToLatest(true) }
            (self.context.bindings.entertainment() as? LoomScreenHost)?.closePopover()
            self.context.cancelGlobalSearch.set(true)
        }

        let afterSentTransition: (Bool, Bool, ChatInterfaceState) -> Void = { [weak self] flushInput, sentOffer, sent in
            self?.chatInteraction.update({ presentation in
                let suggestsEdit = presentation.interfaceState.suggestPost.map { $0.mode != .new } == true
                let keepsEdit = !flushInput && !suggestsEdit && presentation.interfaceState.editState?.inputState.inputText.isEmpty == false
                let keepsOffer = !flushInput && !sentOffer && !suggestsEdit && !presentation.interfaceState.inputState.inputText.isEmpty
                let keepsInput = keepsEdit || ((!flushInput || presentation.textRestriction != nil) && presentation.interfaceState.editState == nil && !presentation.interfaceState.inputState.inputText.isEmpty)
                return presentation.updatedInputQueryResult { keepsInput ? $0 : nil }.updatedInterfaceState { current in
                    var value = current.withUpdatedMessageEffect(nil)
                    if !keepsInput {
                        value = value
                            .withUpdatedInputState(current.inputState.typed(after: flushInput ? sent.inputState.inputText : nil))
                            .withUpdatedEffectiveComposeDisableUrlPreview(nil)
                            .withUpdatedLinkBelowMessage(true)
                            .withUpdatedLargeMedia(nil)
                    }
                    if flushInput, sent.forwardMessageIds == current.forwardMessageIds { value = value.withoutForwardMessages() }
                    if sent.replyMessageId == current.replyMessageId { value = value.withUpdatedReplyMessageId(nil) }
                    if !keepsOffer { value = value.withUpdatedSuggestPost(nil) }
                    if !keepsEdit { value = value.withoutEditMessage() }
                    if let message = presentation.keyboardButtonsMessage, message.replyMarkup?.flags.contains(.setupReply) == true {
                        value = value.withUpdatedDismissedForceReplyId(message.id)
                    }
                    return value
                }.updatedUrlPreview(keepsInput ? presentation.urlPreview : nil).updatingHeader { $0.botMenu?.revealed = false }
            })
            self?.chatInteraction.saveState(scrollState: self?.immediateScrollState())
            if !context.isLite(.animations) {
                self?.context.bindings.doGlobalBackgroundAction()
            }
        }

        func clearWhenSent(_ controller: ChatController, sentOffer: Bool = false, sent: ChatInterfaceState? = nil, atDate: Date?) {
            let sent = sent ?? controller.chatInteraction.forSending.interfaceState
            _ = controller.nextTransaction.modify { $0 ?? { afterSentTransition(false, sentOffer, sent) } }
            if atDate != nil { DispatchQueue.main.async { [weak controller] in controller?.nextTransaction.swap(nil)?() } }
        }

        let editMessage:(ChatEditState, Date?)->Void = { [weak self] field, atDate in
            guard let `self` = self else {return}
            let state = RefusedEdits.shared.includingPendingMedia(field, account: context.peerId)
            let link = self.chatInteraction.linkPreview(of: state)
            guard atDate != nil || field.withPreview(link.preview).hasUnsavedChanges else { return self.chatInteraction.beginEditingMessage(nil) }
            let (analyticsContext, analyticsPresentation) = self.chatInteraction.captureAnalyticsContext(sourcePeerId: state.message.id.peerId).presenting()
            defer { analyticsPresentation.end() }
            let rawLength = state.inputState.inputText.length
            let isTooLong = rawLength > ChatTextInputState.markdownParsingLimit && rawLength > Int(self.chatInteraction.maxInputCharacters)
            let inputState = isTooLong ? ChatTextInputState(inputText: state.inputState.inputText) : state.inputState.subInputState(from: NSMakeRange(0, rawLength))

            let text = inputState.inputText.trimmed
            if text.length > self.chatInteraction.maxInputCharacters {
                self.chatInteraction.blockMediaEdit(.captionLimit)
                if let spec = ChatSendPresentation.output("captionLimit", fields: [
                    "length": .int(text.length), "limit": .int(Int(self.chatInteraction.maxInputCharacters)),
                    "premium": .bool(context.isPremium), "premiumBlocked": .bool(context.premiumIsBlocked),
                ]), case .record = spec {
                    LoomAsk.present(for: context.window, spec: spec, appName: appName, images: nil) { answer in
                        guard case let .record(result) = answer, result["button"] == .string("third") else { return }
                        analyticsContext.withChatPresentation { AppActions.perform(.featureShowPremiumLimit, context, (.caption(text.length), nil)) }
                    }
                }
                return
            }

            Analytics.shared.send(AnalyticsEvents.chatMessageEdit(kind: chatAnalyticsMessageKind(state.message.anyMedia.map(EngineMedia.init))))
            self.urlPreviewQueryState?.1.dispose()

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

            func failure(_ error: RequestEditMessageError) -> AnalyticsMediaEditJourney.Result {
                if case .restricted = error { return .failed(.permission) }
                return .failed(.requestFailed)
            }
            let (editSubmissionId, mediaEditSubmission) = self.chatInteraction.beginMediaEditSubmission(context: analyticsContext, scheduled: atDate != nil || state.message.id.namespace == Namespaces.Message.ScheduledCloud, keepsEditingOnFailure: atDate != nil, media: link.media)
            if atDate == nil {
                self.chatInteraction.submitEdit(state.withPreview(link.preview), text: inputState.inputText, entities: inputState.messageTextEntities(extractDates: state.message.id.peerId.namespace == Namespaces.Peer.CloudUser), media: link.media, webpagePreview: link.look, disableUrlPreview: link.isHidden, analyticsContext) { result in
                    mediaEditSubmission?.complete {
                        switch result {
                        case .applied: return .applied
                        case let .failed(error):
                            return failure(error)
                        default: return nil
                        }
                    }
                }
                self.chatInteraction.beginEditingMessage(nil)
            } else {
                self.chatInteraction.update({$0.updatedUrlPreview(nil).updatedInterfaceState({$0.updatedEditState({$0?.withUpdatedLoadingState(state.editMedia == .keep ? .loading : .progress(0.2))})})})
                        
                let scheduleAttr = atDate.map {
                    OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32($0.timeIntervalSince1970), repeatPeriod: nil)
                }

                self.chatInteraction.editDisposable.set(analyticsContext.preservingPresentation(context.engine.messages.requestEditMessage(messageId: state.message.id, text: inputState.inputText, media: link.media, entities: TextEntitiesMessageAttribute(entities: inputState.messageTextEntities()), richText: nil, inlineStickers: inputState.inlineMedia, webpagePreviewAttribute: link.look, invertMediaAttribute: state.invertMedia && link.look == nil ? InvertMediaMessageAttribute() : nil, disableUrlPreview: link.isHidden, scheduleInfoAttribute: scheduleAttr) |> deliverOnMainQueue).start(next: { [weak self] progress in
                    guard let self, self.chatInteraction.isCurrentMediaEditSubmission(editSubmissionId), self.chatInteraction.presentation.interfaceState.editState?.message.id == state.message.id else { return }
                    if case let .done(applied) = progress {
                        mediaEditSubmission?.complete { applied ? .applied : nil }
                    }
                    if case let .progress(progress) = progress, state.editMedia != .keep {
                        self.setEditLoadingState(.progress(max(progress, 0.2)))
                    }
                    }, error: { [weak self] error in
                        guard let self, self.chatInteraction.isCurrentMediaEditSubmission(editSubmissionId), self.chatInteraction.presentation.interfaceState.editState?.message.id == state.message.id else { return }
                        mediaEditSubmission?.complete { failure(error) }
                        self.setEditLoadingState(.none)
                        ChatSendPresentation.present(ChatSendPresentation.output("editFailed"), in: context)
                    }, completed: { [weak self] in
                        mediaEditSubmission?.discard()
                        guard let self, self.chatInteraction.isCurrentMediaEditSubmission(editSubmissionId), self.chatInteraction.presentation.interfaceState.editState?.message.id == state.message.id else { return }
                        self.chatInteraction.beginEditingMessage(nil)
                }))
            }
        }

        chatInteraction.sendMessage = { [weak self] silent, atDate, messageEffect in
            self?.chatInteraction.sendMessageWithAnalytics?(silent, atDate, messageEffect, nil, 0)
        }

        let sendMessage: (Bool, ChatInteraction.Schedule?, AvailableMessageEffects.MessageEffect?, AnalyticsMediaSubmission?, Int, ChatTextInputState?) -> Void = { [weak self] silent, atDate, messageEffect, submission, part, rewrittenInput in
            if submission == nil, self?.chatInteraction.holdsSending() == true { return }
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
            guard let self else {
                if customChatContents != nil { submission?.discard() }
                return
            }
            self.chatInteraction.observePresentation(inherited: submission?.context ?? self.chatInteraction.captureAnalyticsContext(),
                                                     restrict: { submission?.restrict(to: $0) }) { schedulingAnalyticsContext in
                if customChatContents != nil { submission?.discard() }
                if let reason = self.mode.customChatContents?.inputLockedReason {
                    LoomAppUI.toast(reason, for: self.context.window)
                    return
                }
                if let contents = self.mode.customChatContents as? HTMLDemoChatContents,
                   contents.handleGameCommand(self.chatInteraction.presentation.effectiveInput.inputText) {
                    self.chatInteraction.updateInput(with: "")
                    return
                }
                #if DEBUG
                let input = self.chatInteraction.presentation.effectiveInput.inputText
                let command = input.trimmingCharacters(in: .whitespacesAndNewlines)
                if command == "/grams_modal" {
                    self.chatInteraction.updateInput(with: "")
                    self.context.openFeaturePage("grams")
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
                #endif
                if let composer = self.mode.customChatContents as? ChatCustomComposer, submission == nil, rewrittenInput == nil,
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
                if let contents = self.mode.customChatContents, contents.hasStagedFiles, self.chatInteraction.presentation.interfaceState.editState == nil {
                    contents.sendStagedFiles(caption: self.chatInteraction.presentation.effectiveInput.inputText.trimmingCharacters(in: .whitespacesAndNewlines), replyTo: self.chatInteraction.presentation.interfaceState.replyMessageId?.messageId)
                    self.chatInteraction.updateInput(with: "")
                    self.chatInteraction.update({ $0.updatedInterfaceState({ $0.withUpdatedReplyMessageId(nil).withUpdatedReplyMessage(nil) }) })
                    return
                }
                if self.beginAgentSend(resend: { [weak self] in
                    self?.chatInteraction.sendMessageWithAnalytics?(silent, atDate, messageEffect, submission, part)
                }) {
                    return
                }
                if self.chatInteraction.presentation.textRestriction == nil {
                    self.chatInteraction.flushRichTextDraft?()
                }
                if let draft = self.chatInteraction.richTextDraft, self.canSendRichDraft {
                    let ci = self.chatInteraction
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
                    func enqueueRichDraft(_ date: Date?, _ repeatPeriod: Int32?, text: String = "", attributes: [EngineMessage.Attribute]) {
                        ci.observePresentation(inherited: schedulingAnalyticsContext, peerId: ci.peerId, restrict: { submission?.restrict(to: $0) }) { analyticsContext in
                            let sendObservation = self.makeMessageSendObservation(.text, analyticsContext: analyticsContext, scheduled: date != nil, silent: silent)
                            ci.setRichTextDraft(nil)
                            let group = submission?.group(part: part, count: 1)
                            ci.submitDraft(text, attributes, silent: silent, schedule: date.map { .init(date: $0, repeatPeriod: repeatPeriod) }, analyticsContext, custom: { submission?.discard() }, sent: { ids in
                                sendObservation?.complete(expectedCount: 1, ids: ids)
                                group?.complete(index: 0, buildResult: { chatAnalyticsEnqueueResult(ids) })
                            }, completed: { group?.end() })
                        }
                    }
                    func applyRichDraft(_ date: Date?, _ repeatPeriod: Int32?, text: String = "", attributes: [EngineMessage.Attribute]) {
                        confirmChatPaidMessages(ci, count: 1, analyticsContext: schedulingAnalyticsContext, invoke: {
                            enqueueRichDraft(date, repeatPeriod, text: text, attributes: attributes)
                        }, cancelled: {
                            submission?.discard()
                        })
                    }
                    if ci.peerId.namespace == Namespaces.Peer.SecretChat {
                        let deferredSendAction = ci.captureDeferredSendAction()
                        let fallback = secretChatRichTextFallback(from: outgoing)
                        let spec = ChatSendPresentation.output("secretRichText", fields: ["hasPlainText": .bool(fallback != nil)])
                        ChatSendPresentation.present(spec, in: context, completion: { _ in
                            guard let fallback else { return }
                            ci.storePendingRichTextDraft?()
                            guard deferredSendAction.takeIfCurrent(onInvalidated: { submission?.discard() }) else { return }
                            let attributes = fallback.entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: fallback.entities)]
                            applyRichDraft(nil, nil, text: fallback.text, attributes: attributes)
                        })
                        return
                    }
                    let attributes: [EngineMessage.Attribute] = [RichTextMessageAttribute(instantPage: draft, fullInstantPage: nil)]
                    guard self.mode == .scheduled else { return applyRichDraft(atDate?.date, atDate?.repeatPeriod, attributes: attributes) }
                    return self.sendOrSchedule(atDate, context: schedulingAnalyticsContext, onInvalidated: { submission?.discard() }) { _, date, repeatPeriod in
                        applyRichDraft(date, repeatPeriod, attributes: attributes)
                    }
                }
                if self.nextTransaction.with({ $0 == nil }), !self.chatInteraction.isPreparingForwardSend {
                    let chatInteraction = self.chatInteraction
                    let presentation = chatInteraction.forSending
                    if presentation.abilityToSend {
                        func apply(_ controller: ChatController, atDate: Date?, repeatPeriod: Int32?) {
                            let confirmationAction = chatInteraction.captureDeferredSendAction()
                            controller.chatInteraction.observePresentation(inherited: schedulingAnalyticsContext, peerId: peerId, restrict: { submission?.restrict(to: $0) }) { schedulingAnalyticsContext in
                                let destinationReply = chatInteraction.replySubject
                                let destinationThreadId = chatInteraction.sendingThread(forwarding: true)
                                var makeTextSignal: (AnalyticsContext) -> Signal<Never, NoError> = { _ in .complete() }
                                let isSuggestEditing = presentation.interfaceState.suggestPost.map { $0.mode != .new } == true

                                if let state = presentation.interfaceState.editState, !isSuggestEditing {
                                    submission?.discard()
                                    editMessage(state, atDate)
                                    return
                                } else {
                                    let hasText = !presentation.inputForSending.inputText.trimmed.isEmpty
                                    let fwdIds = presentation.interfaceState.forwardMessageIds
                                    let resultGroup = submission?.group(part: part, count: (hasText ? 1 : 0) + (fwdIds.isEmpty ? 0 : 1))
                                    let paidMessageStars = chatInteraction.presentation.sendPaidMessageStars
                                    if hasText {
                                        let urlPreview = urlPreviewMatchesInput(presentation, context: context) ? presentation.urlPreview : nil
                                        let disabledUrl = presentation.interfaceState.effectiveComposeDisableUrlPreview
                                        let disablePreview = disabledUrl != nil && (urlPreview == nil || urlPreview?.0 == disabledUrl)
                                        makeTextSignal = { [weak controller] textContext in
                                            guard let controller else {
                                                submission?.discard()
                                                return .complete()
                                            }
                                            if customChatContents == nil, let observe = ChatAgentHooks.observeInAccount {
                                                observe(context.peerId.toInt64(), peerId, controller.chatInteraction.peer?.displayTitle ?? "", .messageSent(text: presentation.inputForSending.inputText))
                                            }
                                            let sendObservation = controller.makeMessageSendObservation(.text, analyticsContext: textContext, scheduled: atDate != nil, silent: silent)
                                            return Sender.enqueue(input: rewrittenInput ?? presentation.inputForSending, context: context, peerId: peerId, replyId: destinationReply, threadId: destinationThreadId, disablePreview: disablePreview, linkBelowMessage: presentation.interfaceState.effectiveLinkBelowMessage, largeMedia: presentation.interfaceState.effectiveLargeMedia, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, mediaPreview: rewrittenInput == nil ? urlPreview?.1 : nil, emptyHandler: { [weak controller] in
                                                controller?.nextTransaction.swap(nil)?()
                                            }, customChatContents: customChatContents, messageEffect: messageEffect, sendPaidMessageStars: paidMessageStars, suggestPost: presentation.interfaceState.suggestPost, observedResult: { expectedCount, ids in
                                                sendObservation?.complete(expectedCount: expectedCount, ids: ids)
                                            }) |> deliverOnMainQueue |> afterNext { ids in
                                                resultGroup?.complete(index: 0, buildResult: { chatAnalyticsEnqueueResult(ids) })
                                            } |> ignoreValues
                                        }
                                    }

                                    let invoke: () -> Void = { [controller] in
                                        guard confirmationAction.takeIfCurrent(onInvalidated: { submission?.discard() }) else { return }
                                        controller.chatInteraction.observePresentation(inherited: schedulingAnalyticsContext, peerId: peerId, restrict: { submission?.restrict(to: $0) }) { origin in
                                            var startedSending = false
                                            let startSending: (Bool) -> Void = { [weak controller] goesOut in
                                                guard goesOut, let controller else { return }
                                                startedSending = true
                                                if atDate != nil {
                                                    afterSentTransition(true, true, presentation.interfaceState)
                                                    if controller.mode != .scheduled { DispatchQueue.main.async { [weak controller] in controller?.openScheduledChat() } }
                                                } else {
                                                    _ = controller.nextTransaction.swap { afterSentTransition(true, true, presentation.interfaceState) }
                                                }
                                            }
                                            let invokeSignal: Signal<Never, NoError>
                                            if !fwdIds.isEmpty {
                                                invokeSignal = controller.chatInteraction.prepareForwardSend(onInvalidated: { submission?.discard() }, request: {
                                                    combineLatest(queue: .mainQueue(), context.engine.chatMessages(fwdIds), context.engine.loadedChatPeer(peerId))
                                                }) |> mapToSignal { [weak controller] messages, peer -> Signal<Never, NoError> in
                                                    let current = controller?.chatInteraction.presentation.interfaceState
                                                    guard let controller, let current, current.replyMessageId == nil || messages.count == fwdIds.count,
                                                          current.forwardIdsForSending == fwdIds || current.forwardIdsForSending == messages.map(\.id) else {
                                                        submission?.discard()
                                                        return .complete()
                                                    }
                                                    let forwardingContext = controller.chatInteraction.captureAnalyticsContext(inherited: origin).restricting(peerId: peer.id).restricting(messages: messages)
                                                    submission?.restrict(to: forwardingContext)
                                                    return forwardingContext.withChatPresentation {
                                                        let errors = messages.compactMap { checkForwardPermission($0, for: peer, cachedData: presentation.cachedData) }
                                                        guard errors.isEmpty else {
                                                            for index in 0 ... (hasText ? 1 : 0) { resultGroup?.complete(index: index, result: .rejected) }
                                                            let alertPresentation = forwardingContext.beginPresentation()
                                                            ChatSendPresentation.present(ChatSendPresentation.output("forwardPermission", fields: ["errors": .list(errors.map(Value.string))]),
                                                                                         in: context, onDeinit: { alertPresentation.end() })
                                                            return .complete()
                                                        }
                                                        startSending(hasText || !messages.isEmpty)
                                                        let unsent = Atomic<ChatInterfaceState?>(value: presentation.interfaceState)
                                                        controller.forwardsAfterText = unsent
                                                        return forwardingContext.preservingPresentation(makeTextSignal(forwardingContext) |> then(deferred {
                                                            guard unsent.swap(nil) != nil else {
                                                                resultGroup?.complete(index: hasText ? 1 : 0, result: nil)
                                                                return .complete()
                                                            }
                                                            if messages.count != fwdIds.count {
                                                                resultGroup?.complete(index: hasText ? 1 : 0, result: nil)
                                                            }
                                                            return Sender.forwardMessages(messageIds: messages.map { $0.id }, context: context, peerId: peerId, threadId: destinationThreadId, hideNames: presentation.interfaceState.hideSendersName, hideCaptions: presentation.interfaceState.hideCaptions, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, sendPaidMessageStars: paidMessageStars) |> afterNext { ids in
                                                                resultGroup?.complete(index: hasText ? 1 : 0, buildResult: { chatAnalyticsEnqueueResult(ids) })
                                                            } |> ignoreValues
                                                        }))
                                                    }
                                                }
                                            } else {
                                                startSending(hasText)
                                                invokeSignal = makeTextSignal(origin)
                                            }

                                            if fwdIds.isEmpty, atDate == nil, hasText, presentation.botMenu?.revealed != true, controller.historyState.isDownOfHistory {
                                                controller.textSendFlight?.launch(compactSource: rewrittenInput != nil)
                                            }

                                            _ = origin.preservingPresentation(mediaEnqueued |> mapToSignal { invokeSignal } |> deliverOnMainQueue).start(completed: {
                                                resultGroup?.end()
                                                if startedSending { scrollAfterSend() }
                                            })
                                        }
                                    }

                                    confirmChatPaidMessages(chatInteraction, count: fwdIds.count + (hasText ? presentation.paidTextMessageCount : 0), analyticsContext: schedulingAnalyticsContext, invoke: invoke, cancelled: {
                                        submission?.discard()
                                    })
                                }
                            }
                        }

                        switch self.mode {
                        case .scheduled where presentation.state == .editing, .pinned:
                            apply(self, atDate: atDate?.date, repeatPeriod: atDate?.repeatPeriod)
                        case let .customLink(contents):
                            submission?.discard()
                            contents.saveText?(presentation.effectiveInput) { [weak self] in
                                guard let self, let navigation = self.navigationController, navigation.controller === self.page else { return }
                                navigation.back(checkHandler: false)
                            }
                        default:
                            self.sendOrSchedule(atDate, context: schedulingAnalyticsContext, onInvalidated: { submission?.discard() }, send: apply)
                        }
                    } else {
                        if presentation.inputForSending.inputText.trimmed.isEmpty, presentation.interfaceState.forwardMessageIds.isEmpty, chatInteraction.richTextDraft == nil || presentation.textRestriction != nil, presentation.interfaceState.editState == nil {
                            submission?.skip(part: part)
                        } else {
                            submission?.complete(part: part, result: .rejected)
                        }
                        if let suggest = presentation.interfaceState.suggestPost, suggest.amount == nil {
                            self.chatInteraction.editPostSuggestion(suggest)
                            return
                        }
                        if let editState = presentation.interfaceState.editState, editState.inputState.inputText.isEmpty {
                            if self.mode.customChatContents?.kind.isAIAssistant == true {
                                self.genericView.inputView.textFieldContainer.shake()
                                return
                            }
                            if editState.message.media.isEmpty || editState.message.anyMedia is TelegramMediaWebpage {
                                self.chatInteraction.deleteMessages([editState.message.id], nil)
                                return
                            }
                        }
                        if let slowMode = presentation.slowMode {
                            let inputView = self.genericView.inputView
                            guard let errorText = presentation.slowModeErrorText else { return inputView.textFieldContainer.shake() }
                            if slowMode.timeout == nil {
                                inputView.showActionTooltip(errorText)
                            } else if let action = inputView.currentActionRegion {
                                showSlowModeTimeoutTooltip(slowMode, at: action)
                            }
                            if let last = slowMode.sendingIds.last {
                                self.chatInteraction.focusMessageId(nil, .init(messageId: last, string: nil), .CenterEmpty)
                            } else {
                                inputView.textFieldContainer.shake()
                            }
                        }
                    }
                }
            }
        }

        chatInteraction.sendMessageWithAnalytics = { [weak self] silent, atDate, messageEffect, submission, part in
            guard let self else { submission?.discard(); return }
            let interaction = self.chatInteraction
            if submission == nil, interaction.holdsSending() { return }
            let isFree = interaction.presentation.slowMode == nil && !interaction.isPreparingForwardSend && self.forwardsAfterText?.with { $0 == nil } != false
            let clearSent = isFree ? self.nextTransaction.swap(nil) : nil
            let messageEffect = clearSent != nil && messageEffect == interaction.presentation.messageEffect ? nil : messageEffect
            clearSent?()
            let presentation = interaction.presentation
            let draft = presentation.effectiveInput
            if interaction.appliedAIEditorDraft != nil {
                self.cancelAlwaysUseAIRequest()
                return sendMessage(silent, atDate, messageEffect, submission, part, nil)
            }
            guard let settings = self.alwaysUseAISettings, let mode = settings.mode,
                  interaction.alwaysUseAIEditorPeerId != nil, presentation.state == .normal,
                  presentation.abilityToSend, presentation.interfaceState.editState == nil,
                  presentation.interfaceState.suggestPost == nil, presentation.sendPaidMessageStars == nil,
                  presentation.interfaceState.forwardMessageIds.isEmpty, interaction.richTextDraft == nil,
                  !draft.inputText.trimmed.isEmpty,
                  self.nextTransaction.with({ $0 == nil }), !interaction.isPreparingForwardSend else {
                return sendMessage(silent, atDate, messageEffect, submission, part, nil)
            }
            if self.alwaysUseAIRequestId != nil {
                submission?.discard()
                return
            }
            if let failed = self.alwaysUseAIFailedDraft {
                self.alwaysUseAIFailedDraft = nil
                if failed.inputText == draft.inputText, failed.attributes == draft.attributes {
                    return sendMessage(silent, atDate, messageEffect, submission, part, nil)
                }
            }

            let id = UUID()
            self.alwaysUseAIRequestId = id
            let inputView = self.genericView.inputView
            if !context.isLite(.animations), !Platform.current.accessibility.reduceMotion,
               let animation = ChatAIRewriteAnimation(composer: inputView.sendButton, editor: inputView.textView) {
                self.alwaysUseAIAnimation = animation
            } else {
                inputView.sendButton.rewrite("busy")
            }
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
                    LoomAppUI.toast(L.chat.controllerAIRewriteFailed, for: context.window)
                    return
                }
                guard let animation = self.alwaysUseAIAnimation else {
                    self.alwaysUseAIRequestId = nil
                    self.genericView.inputView.sendButton.rewrite("end")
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
                var attributes = chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities))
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
            self.run(.rewrite, origin.preservingPresentation(request).start(next: finish))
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
                "shortcut": .string(ChatDictationShortcut.current.rawValue), "shortcutKey": .string(Shortcuts.shared.shortcuts(for: "edit_media").first?.text ?? ""),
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
                            ChatAIEditorSettings.save(nil, engine: context.engine, peerId: peerId)
                            LoomAppUI.toast(L.chat.alwaysUseAIHintOffTitle, for: context.window)
                        })
                    }
                }
            }

            let reactions = context.engine.stickers.availableMessageEffects() |> map { $0?.messageEffects ?? [] } |> deliverOnMainQueue |> take(1)
                        
            return origin.preservingPresentation(reactions) |> map { [weak self] reactions in
                let openPremium = {
                    withChatPresentation(context, chatInteraction.peerId, inherited: origin) { context.showPremium(.message_effects, features: true, analyticsContext: $0) }
                }
                let selected = presentation.interfaceState.messageEffect?.effect.effectSticker.fileId.id
                let selectedItems = selected.map { [ChatHistoryEmojiSelectedItem(source: .custom($0), type: .transparent)] } ?? []

                let update:(Int64, NSRect?)->Void = { fileId, fromRect in
                    let effect = reactions.first { $0.effectSticker.fileId.id == fileId }
                    self?.chatInteraction.update {
                        $0.updatedInterfaceState { $0.withUpdatedMessageEffect($0.messageEffect?.effect == effect ? nil : effect.map { .init(effect: $0, fromRect: fromRect) }) }
                    }
                }
                
                let reveal: (StickerFrameSource) -> Void = { source in
                    let show = ChatHistoryUIHooks.makeReactionsWindow(context, peerId, selectedItems, .messageEffects, { sticker, fromRect in
                        update(sticker.file.fileId.id, fromRect)
                    }, nil)
                    ChatReactionSlot.reveal(source, using: show)
                }
                
                let panel = ContextAddReactionsListView.messageEffectsPanel(context: context, effects: reactions, selected: selected,
                    title: L.chat.contextMessageEffectAdd, openPremium: openPremium, reveal: reveal, update: update)
                return ChatSendMenuFacts(facts: facts, actions: actions, topWindow: peer.isUser && peer.id != context.peerId ? panel : nil)
            }
        }

        chatInteraction.appendAttributedText = { [weak self] attr in
            _ = self?.chatInteraction.appendText(attr)
        }

        chatInteraction.sendPlainText = { [weak self] text in
            guard let self, self.chatInteraction.presentation.peer != nil else { return }
            let analyticsContext = Analytics.shared.unresolvedContext().restricting(peerId: peerId)
            let analyticsPresentation = analyticsContext.beginPresentation()
            defer { analyticsPresentation.end() }
            guard self.canSend() else { return }
            let input = ChatTextInputState(inputText: text)
            confirmChatPaidMessages(self.chatInteraction, count: chatPaidMessageTextCount(input), analyticsContext: analyticsContext, invoke: {
                let interaction = self.chatInteraction
                let signal = Sender.enqueue(input: input, context: context, peerId: peerId, replyId: interaction.replySubject, threadId: interaction.sendingThread(), customChatContents: customChatContents, sendPaidMessageStars: interaction.presentation.sendPaidMessageStars)
                _ = analyticsContext.preservingPresentation(signal |> deliverOnMainQueue).start(completed: scrollAfterSend)
            })
        }

        chatInteraction.hashtag = { [weak self] in context.bindings.globalSearch($0, self?.chatInteraction.hiddenChatsFloor == nil ? peerId : nil, nil) }

        chatInteraction.sendLocation = { [weak self] coordinate, venue in
            let media = TelegramMediaMap(latitude: coordinate.latitude, longitude: coordinate.longitude, heading: nil, accuracyRadius: nil, venue: venue, liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil)
            self?.chatInteraction.sendMedias([media], ChatTextInputState(), false, nil, false, self?.chatInteraction.locationSchedule, false, nil, false)
            self?.chatInteraction.locationSchedule = nil
        }

        chatInteraction.sendMessageShortcut = { item in if let id = item.id { context.engine.accountData.sendMessageShortcut(peerId: peerId, id: id) } }

        chatInteraction.sendInlineResult = { [weak self] (results,result) in
            let confirmationAction = self?.chatInteraction.captureDeferredSendAction()
            let schedulingAnalyticsContext = self?.chatInteraction.captureAnalyticsContext() ?? Analytics.shared.unresolvedContext()
            if let strongSelf = self {
                let invoke:()->Void = { [weak strongSelf] in
                    guard confirmationAction?.takeIfCurrent() == true, let strongSelf else { return }
                    strongSelf.sendOrSchedule(nil, context: schedulingAnalyticsContext, deferPicker: false) { controller, atDate, repeatPeriod in
                        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: schedulingAnalyticsContext.restricting(peerId: results.botId))
                        let presentation = origin.beginPresentation()
                        defer { presentation.end() }
                        guard let message = context.engine.messages.outgoingMessageWithChatContextResult(to: peerId, threadId: controller.chatInteraction.sendingThread(), botId: results.botId, result: result, replyToMessageId: controller.chatInteraction.replySubject, replyToStoryId: nil, hideVia: false, silentPosting: AccountPreferences(context.account.id.int64).isChannelMessagesMuted(peerId), scheduleTime: atDate.map { Int32($0.timeIntervalSince1970) }, sendPaidMessageStars: controller.chatInteraction.presentation.sendPaidMessageStars, postpone: false, correlationId: nil) else { return }
                        let sendObservation = controller.makeMessageSendObservation(chatAnalyticsMessageKind(result), analyticsContext: origin, scheduled: atDate != nil, silent: false)
                        let messages = [message.withUpdatedAttributes { $0.map { ($0 as? OutgoingScheduleInfoMessageAttribute)?.withUpdatedRepeatPeriod(repeatPeriod) ?? $0 } }]
                        _ = origin.preservingPresentation(customChatContents?.enqueueMessages(messages: messages) ?? Sender.enqueue(messages: messages, context: context, peerId: peerId)).start(next: { sendObservation?.complete(expectedCount: 1, ids: $0) })
                        controller.chatInteraction.clearInput()
                        clearWhenSent(controller, atDate: atDate)
                    }
                }
                confirmChatPaidMessages(strongSelf.chatInteraction, count: 1, analyticsContext: schedulingAnalyticsContext, invoke: invoke)
            }
        }

        chatInteraction.sendMedia = { [weak self] in self?.chatInteraction.sendMediaWithJourney?($0, nil, nil) }

        let sendMediaWithAnalytics: ([MediaSenderContainer], AnalyticsMediaJourney?, AnalyticsContext?, AnalyticsRecordingRequest?, ChatInteraction.Schedule?, SendTarget?) -> Void = { [weak self] media, journey, analyticsContext, recordingRequest, schedule, target in
            let inherited = analyticsContext ?? Analytics.shared.unresolvedContext()
            let analyticsContext = (self?.chatInteraction.captureAnalyticsContext(inherited: inherited) ?? inherited).restricting(peerId: peerId)
            journey?.restrict(to: analyticsContext)
            recordingRequest?.restrict(to: analyticsContext)
            let analyticsPresentation = analyticsContext.beginPresentation()
            defer { analyticsPresentation.end() }
            let endAnalytics = { journey?.discard(); recordingRequest?.end() }
            if customChatContents != nil { endAnalytics() }
            if media.isEmpty {
                recordingRequest?.fail(.preparation)
                journey?.fail(.emptySelection)
                self?.chatInteraction.voiceSendFlight?.cancel()
                return
            }
            guard let target = target ?? self?.chatInteraction.sendTarget else { return endAnalytics() }
            func enqueue(analyticsContext: AnalyticsContext, atDate: Date?, repeatPeriod: Int32?) {
                let submission = journey?.beginSubmission(parts: 1, via: .direct, scheduled: atDate != nil, silent: false)
                let resultGroup = submission?.group(part: 0, count: 1)
                let recordingSubmission = recordingRequest?.commit(scheduled: atDate != nil)
                let send = Sender.enqueue(media: media, context: context, peerId: peerId, replyId: target.reply, threadId: target.thread, atDate: atDate, repeatPeriod: repeatPeriod, customChatContents: customChatContents, sendPaidMessageStars: target.stars)
                let previous = mediaEnqueued, enqueued = Promise<Void>()
                mediaEnqueued = enqueued.get() |> take(1)
                _ = analyticsContext.preservingPresentation(previous |> mapToSignal { send } |> deliverOnMainQueue).start(next: { ids in
                    recordingSubmission?.complete { media.count == 1 && ids.count == 1 ? ids[0] != nil : nil }
                    resultGroup?.complete(index: 0, buildResult: { ids.count == media.count ? chatAnalyticsEnqueueResult(ids) : nil })
                }, completed: {
                    enqueued.set(.single(()))
                    recordingSubmission?.end()
                    resultGroup?.end()
                    scrollAfterSend()
                })
                if let self { clearWhenSent(self, sent: target.state, atDate: atDate) }
            }
            switch mode {
            case .scheduled where schedule == nil:
                journey?.step(.openSchedule)
                recordingRequest?.step(.openSchedule)
                FeatureNavigationAppActions.selectDateObserved(context, context.window, nil, nil, .schedule(peerId), analyticsContext: analyticsContext, selectedAt: { date, repeatPeriod in
                    let analyticsContext = (self?.chatInteraction.captureAnalyticsContext(inherited: analyticsContext) ?? analyticsContext).restricting(peerId: peerId)
                    journey?.restrict(to: analyticsContext)
                    recordingRequest?.restrict(to: analyticsContext)
                    analyticsContext.withChatPresentation { enqueue(analyticsContext: analyticsContext, atDate: date, repeatPeriod: repeatPeriod) }
                }, cancelled: {
                    let analyticsContext = self?.chatInteraction.captureAnalyticsContext(inherited: analyticsContext) ?? Analytics.shared.unresolvedContext()
                    journey?.restrict(to: analyticsContext)
                    recordingRequest?.restrict(to: analyticsContext)
                    analyticsContext.withChatPresentation {
                        journey?.step(.cancelSchedule); journey?.cancel()
                        recordingRequest?.step(.cancelSchedule); recordingRequest?.cancel()
                    }
                }, dismissed: endAnalytics)
            case .history, .thread, .scheduled, .customChatContents:
                enqueue(analyticsContext: analyticsContext, atDate: schedule?.date, repeatPeriod: schedule?.repeatPeriod)
            case .pinned, .customLink, .preview: endAnalytics()
            }
        }

        chatInteraction.sendMediaWithJourney = { sendMediaWithAnalytics($0, $1, $2, nil, nil, nil) }
        chatInteraction.sendRecordingMediaWithAnalytics = { sendMediaWithAnalytics($0, nil, $1, $2, $3, nil) }
        chatInteraction.pendingRecordingSend = { [unowned chatInteraction] in
            let target = chatInteraction.sendTarget
            return { sendMediaWithAnalytics($0, nil, $1, $2, $3, target) }
        }

        let sendAppFileWithAnalytics: (TelegramMediaFile, Bool, String?, Bool, EngineItemCollectionId?, ChatTextInputState?, ChatInteraction.Schedule?, AvailableMessageEffects.MessageEffect?, AnalyticsContext?, AnalyticsStickerSendRequest?) -> Void = { [weak self] file, silent, query, schedule, collectionId, caption, preSchedule, messageEffect, inheritedContext, stickerRequest in
            guard let strongSelf = self, let peer = strongSelf.chatInteraction.peer else {
                stickerRequest?.end()
                return
            }
            strongSelf.chatInteraction.observePresentation(inherited: inheritedContext ?? strongSelf.chatInteraction.captureAnalyticsContext(), peerId: peerId,
                                                           restrict: { stickerRequest?.restrict(to: $0) }) { analyticsContext in
                if customChatContents != nil || analyticsContext.scope == nil || caption != nil {
                    stickerRequest?.end()
                }
                if strongSelf.canSend(file) {
                    let invoke: () -> Void = { [strongSelf] in
                        strongSelf.chatInteraction.observePresentation(inherited: analyticsContext, peerId: peerId,
                                                                       restrict: { stickerRequest?.restrict(to: $0) }) { origin in
                            func apply(_ controller: ChatController, atDate: Date?, repeatPeriod: Int32?) {
                                let replyId = controller.chatInteraction.replySubject
                                controller.nextTransaction.swap(nil)?()
                                let forwards = controller.chatInteraction.forSending.interfaceState.forwardMessageIds
                                controller.chatInteraction.observePresentation(inherited: origin, peerId: peerId,
                                                                               restrict: { stickerRequest?.restrict(to: $0) }) { resultContext in
                                    let sendObservation = controller.makeMessageSendObservation(chatAnalyticsMessageKind(.file(file)), analyticsContext: resultContext, scheduled: atDate != nil, silent: silent)
                                    if resultContext.scope == nil { stickerRequest?.end() }
                                    let stickerSubmission = stickerRequest?.commit(scheduled: atDate != nil, silent: silent)
                                    let _ = resultContext.preservingPresentation(Sender.enqueue(media: [file], caption: caption ?? ChatTextInputState(), context: context, peerId: peerId, replyId: replyId, threadId: controller.chatInteraction.sendingThread(), silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, query: query, collectionId: collectionId, customChatContents: customChatContents, messageEffect: messageEffect, sendPaidMessageStars: controller.chatInteraction.presentation.sendPaidMessageStars, observedResult: { expectedCount, ids in
                                        sendObservation?.complete(expectedCount: expectedCount, ids: ids)
                                    }) |> deliverOnMainQueue).start(next: { ids in
                                        stickerSubmission?.complete {
                                            guard ids.count == 1 else { return nil }
                                            return ids[0] != nil ? .accepted : .terminalFailure(.enqueueRejected)
                                        }
                                    }, completed: {
                                        stickerSubmission?.end()
                                        scrollAfterSend()
                                    })
                                    guard !forwards.isEmpty, atDate == nil else { return clearWhenSent(controller, atDate: atDate) }
                                    _ = controller.nextTransaction.swap {
                                        DispatchQueue.main.async {
                                            guard self?.chatInteraction.presentation.interfaceState.forwardIdsForSending == forwards else { return }
                                            resultContext.withChatPresentation { self?.chatInteraction.sendMessage(silent, nil, self?.chatInteraction.presentation.messageEffect) }
                                        }
                                    }
                                }
                            }

                            if preSchedule == nil, strongSelf.mode == .scheduled || schedule {
                                stickerRequest?.step(.openSchedule)
                                FeatureNavigationAppActions.selectDateObserved(context, context.window, nil, nil, .schedule(peer.id), analyticsContext: origin, selectedAt: { [weak strongSelf] date, repeatPeriod in
                                    if let controller = strongSelf {
                                        apply(controller, atDate: date, repeatPeriod: repeatPeriod)
                                    } else {
                                        stickerRequest?.end()
                                    }
                                }, cancelled: {
                                    origin.withChatPresentation {
                                        stickerRequest?.step(.cancelSchedule)
                                        stickerRequest?.cancel()
                                    }
                                }, dismissed: {
                                    origin.withChatPresentation { stickerRequest?.end() }
                                })
                            } else {
                                apply(strongSelf, atDate: preSchedule?.date, repeatPeriod: preSchedule?.repeatPeriod)
                            }
                        }
                    }

                    ChatSendPresentation.confirmSingleMessagePayment(strongSelf.chatInteraction, analyticsContext: analyticsContext, opened: {
                        stickerRequest?.step(.openConfirmation)
                    }, accept: { interaction, apply in
                        let origin = interaction.captureAnalyticsContext(inherited: analyticsContext)
                        stickerRequest?.restrict(to: origin)
                        origin.withChatPresentation(apply)
                    }, cancel: {
                        analyticsContext.withChatPresentation {
                            stickerRequest?.step(.cancelConfirmation)
                            stickerRequest?.cancel()
                        }
                    }, dismissed: {
                        stickerRequest?.end()
                    }, purchase: { [weak chatInteraction = strongSelf.chatInteraction] price in
                        guard let chatInteraction else { return }
                        let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
                        origin.withChatPresentation {
                            stickerRequest?.fail(.paymentRequired)
                            context.showStars(.buy(amount: price), analyticsContext: origin)
                        }
                    }, send: invoke)
                } else {
                    stickerRequest?.fail(.chatPermission)
                }
            }
        }

        chatInteraction.sendAppFile = { sendAppFileWithAnalytics($0, $1, $2, $3, $4, $5, $6, nil, nil, nil) }
        chatInteraction.sendAppFileWithContext = { sendAppFileWithAnalytics($0, $1, $2, $3, $4, $5, $6, $7, $8, nil) }
        chatInteraction.sendCreatedStickerWithAnalytics = { sendAppFileWithAnalytics($0, false, nil, false, nil, nil, nil, nil, $1, $2) }

        chatInteraction.sendMedias = { [weak self] in self?.chatInteraction.sendMediasWithAnalytics?($0, $1, $2, $3, $4, $5, $6, $7, $8, nil, 0, []) }

        chatInteraction.sendMediasWithAnalytics = { [weak self] medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText, submission, part, spoilerIndices in
            guard let strongSelf = self else {
                submission?.discard()
                return
            }
            strongSelf.chatInteraction.observePresentation(inherited: submission?.context ?? strongSelf.chatInteraction.captureAnalyticsContext(),
                                                           restrict: { submission?.restrict(to: $0) }) { schedulingAnalyticsContext in
                if customChatContents != nil { submission?.discard() }
                if let contents = customChatContents, contents.acceptsStagedFiles, caption.inputText.isEmpty, atDate == nil, contents.stageMedia(medias) {
                    _ = strongSelf.context.window.makeFirstResponder(strongSelf.genericView.inputView.textView.responder)
                    return
                }
                guard strongSelf.chatInteraction.peer != nil else { submission?.discard(); return }
                let presentation = strongSelf.chatInteraction.presentation
                if medias.allSatisfy({ strongSelf.canSend($0) }), additionText?.inputText.isEmpty != false || strongSelf.canSend() {
                    func apply(_ controller: ChatController, atDate: Date?, repeatPeriod: Int32?) {
                        controller.chatInteraction.observePresentation(inherited: schedulingAnalyticsContext, peerId: peerId,
                                                                       restrict: { submission?.restrict(to: $0) }) { schedulingAnalyticsContext in
                            let sendObservation = controller.makeMessageSendObservation(medias.count > 1 && isCollage ? .album : chatAnalyticsMessageKind(medias.first.map(EngineMedia.init)), analyticsContext: schedulingAnalyticsContext, scheduled: atDate != nil, silent: silent)
                            let resultGroup = submission?.group(part: part, count: 1)
                            let _ = schedulingAnalyticsContext.preservingPresentation(Sender.enqueue(media: medias, caption: caption, context: context, peerId: peerId, replyId: controller.chatInteraction.replySubject, threadId: controller.chatInteraction.sendingThread(), isCollage: isCollage, additionText: additionText, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, isSpoiler: isSpoiler, customChatContents: customChatContents, messageEffect: messageEffect, leadingText: leadingText, sendPaidMessageStars: controller.chatInteraction.presentation.sendPaidMessageStars, suggestPost: presentation.interfaceState.suggestPost, spoilerIndices: spoilerIndices, observedResult: { expectedCount, ids in
                                sendObservation?.complete(expectedCount: expectedCount, ids: ids)
                            }) |> deliverOnMainQueue).start(next: { ids in
                                resultGroup?.complete(index: 0, buildResult: { chatAnalyticsEnqueueResult(ids) })
                            }, completed: {
                                resultGroup?.end()
                                scrollAfterSend()
                            })
                            clearWhenSent(controller, sentOffer: true, atDate: atDate)
                        }
                    }
                    strongSelf.sendOrSchedule(atDate, context: schedulingAnalyticsContext, deferPicker: false, onInvalidated: { submission?.discard() }) { controller, date, repeatPeriod in
                        apply(controller, atDate: date, repeatPeriod: repeatPeriod)
                        if date != nil, controller.mode != .scheduled { DispatchQueue.main.async { [weak controller] in controller?.openScheduledChat() } }
                    }
                } else {
                    submission?.complete(part: part, result: .rejected)
                }
            }
        }

        chatInteraction.shareSelfContact = { [weak self] replyId in
            if self?.mode.customChatContents?.kind.isLocalConversation == true { return }
            guard let strongSelf = self, strongSelf.chatInteraction.peer != nil, let myPeer = context.myPeer as? TelegramUser else { return }
            let media = TelegramMediaContact(firstName: myPeer.firstName ?? "", lastName: myPeer.lastName ?? "", phoneNumber: myPeer.phone ?? "", peerId: myPeer.id, vCardData: nil)
            guard strongSelf.canSend(media) else { return }
            let analyticsContext = strongSelf.chatInteraction.captureAnalyticsContext(sourcePeerId: replyId?.peerId)
            confirmChatPaidMessages(strongSelf.chatInteraction, count: 1, analyticsContext: analyticsContext, invoke: { [weak strongSelf] in
                guard let strongSelf else { return }
                let sendObservation = strongSelf.makeMessageSendObservation(.contact, analyticsContext: analyticsContext.restricting(peerId: peerId), scheduled: false, silent: false, hasReply: replyId != nil)
                _ = (Sender.shareContact(context: context, peerId: peerId, media: media, replyId: replyId.flatMap { .init(messageId: $0, quote: nil, innerSubject: nil) }, threadId: strongSelf.chatInteraction.sendingThread(), sendPaidMessageStars: strongSelf.chatInteraction.presentation.sendPaidMessageStars) |> deliverOnMainQueue).start(next: { ids in
                    sendObservation?.complete(expectedCount: 1, ids: ids)
                }, completed: scrollAfterSend)
                strongSelf.chatInteraction.update { $0.updatingHeader { $0.botMenu?.revealed = false } }
            })
        }

        chatInteraction.sendCommand = { [weak self] command in
            guard let strongSelf = self else { return }
            let text = "/" + command.command.text
            if let contents = strongSelf.mode.customChatContents as? HTMLDemoChatContents, contents.handleGameCommand(text) {
                strongSelf.chatInteraction.updateInput(with: "")
                return
            }
            if strongSelf.mode.customChatContents?.inputCommands != nil {
                strongSelf.chatInteraction.updateInput(with: text)
                strongSelf.chatInteraction.sendMessage(false, nil, nil)
                return
            }
            if strongSelf.chatInteraction.peer != nil, strongSelf.canSend() {
                let schedulingAnalyticsContext = strongSelf.chatInteraction.captureAnalyticsContext()
                let draft = strongSelf.chatInteraction.presentation.state == .normal ? strongSelf.chatInteraction.presentation.effectiveInput : nil
                strongSelf.sendOrSchedule(nil, context: schedulingAnalyticsContext) { controller, atDate, repeatPeriod in
                    let name = command.peer.addressName ?? ""
                    let input = ChatTextInputState(inputText: text + (peerId.namespace == Namespaces.Peer.CloudUser || name.isEmpty ? "" : "@" + name))
                    confirmChatPaidMessages(controller.chatInteraction, count: chatPaidMessageTextCount(input), analyticsContext: schedulingAnalyticsContext, invoke: {
                        let ephemeralBotPeerId = command.command.isEphemeral ? command.peer.id : nil
                        let sendObservation = controller.makeMessageSendObservation(.text, analyticsContext: schedulingAnalyticsContext.restricting(peerId: peerId), scheduled: atDate != nil, silent: false)
                        _ = (Sender.enqueue(input: input, context: context, peerId: peerId, replyId: controller.chatInteraction.replySubject, threadId: controller.chatInteraction.sendingThread(), atDate: atDate, repeatPeriod: repeatPeriod, customChatContents: customChatContents, sendPaidMessageStars: controller.chatInteraction.presentation.sendPaidMessageStars, ephemeralBotPeerId: ephemeralBotPeerId, observedResult: { expectedCount, ids in
                            sendObservation?.complete(expectedCount: expectedCount, ids: ids)
                        }) |> deliverOnMainQueue).start(completed: scrollAfterSend)
                        if let draft, controller.chatInteraction.presentation.state == .normal, controller.chatInteraction.presentation.effectiveInput == draft,
                           let (range, kind, _) = textInputStateContextQueryRangeAndType(draft), kind == .command {
                            let end = range.upperBound.utf16Offset(in: draft.inputText) + (draft.inputText[range.upperBound...].hasPrefix(" ") ? 1 : 0)
                            _ = controller.chatInteraction.appendText("", selectedRange: 0 ..< end)
                        }
                        clearWhenSent(controller, atDate: atDate)
                    })
                }
            }
        }

        chatInteraction.presentPreviewSender = { [weak self] in self?.chatInteraction.presentPreviewSenderWithJourney?($0, $1, $2, $3, nil) }

        chatInteraction.presentPreviewSenderWithJourney = { [weak self] urls, asMedia, caption, analyticsContext, journey in
            guard let self else { journey?.discard(); return }
            self.chatInteraction.observePresentation(inherited: analyticsContext, restrict: { journey?.restrict(to: $0) }) { analyticsContext in
                if self.chatInteraction.presentation.interfaceState.editState == nil, let slowMode = self.chatInteraction.presentation.slowMode, let errorText = slowMode.errorText {
                    journey?.fail(.slowMode)
                    self.genericView.inputView.showAttachmentTooltip(errorText)
                    if let last = slowMode.sendingIds.last { self.chatInteraction.focusMessageId(nil, .init(messageId: last, string: nil), .CenterEmpty) }
                } else if let contents = self.mode.customChatContents, contents.acceptsStagedFiles {
                    journey?.discard()
                    contents.stageFiles(urls)
                    if let caption, caption.length > 0 { self.chatInteraction.appendText(caption) }
                    _ = self.context.window.makeFirstResponder(self.genericView.inputView.textView.responder)
                } else if let editState = self.chatInteraction.presentation.interfaceState.editState {
                    let analyticsContext = analyticsContext.restricting(peerId: editState.message.id.peerId)
                    let analyticsPresentation = analyticsContext.beginPresentation()
                    defer { analyticsPresentation.end() }
                    journey?.discard()
                    guard urls.count == 1, editState.takesNewMedia || editState.canEditMedia else { return ChatSendPresentation.present(ChatSendPresentation.output("editAttachment"), in: context) }
                    let replacement = self.chatInteraction.beginMediaReplacement(entry: .attachment, mode: .media, context: analyticsContext)
                    let media = Sender.generateMedia(for: MediaSenderContainer(path: urls[0].path, isFile: false), account: context.account, isSecretRelated: peerId.namespace == Namespaces.Peer.SecretChat)
                    self.run(.editedMedia, analyticsContext.preservingPresentation(self.chatInteraction.readingAttachment(media)).start(next: { [weak self] media, _ in
                        self?.chatInteraction.applyMediaReplacement(media, request: replacement)
                    }))
                } else {
                    journey?.selected(count: urls.count, mode: asMedia ? .media : .file)
                    ChatUIHooks.showPreviewSender(urls, self.chatInteraction, asMedia, caption, analyticsContext, journey, { [weak self, location = self.chatInteraction.chatLocation] in
                        self?.chatInteraction.chatLocation == location
                    }, { [weak self] in self?.genericView.inputView.attachMorphRegion })
                }
            }
        }

        chatInteraction.setChatMessageAutoremoveTimeout = { [weak self] seconds in
            if let self, let peer = self.chatInteraction.peer, self.canSend() {
                _ = (context.engine.setAutoremove(seconds ?? 0, in: peer.id) |> deliverOnMainQueue).start(error: { _ in LoomAppUI.info(L.unscoped.unknownError, for: context.window) }, completed: scrollAfterSend)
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
    ]
    data.merge(facts) { $1 }
    return LoomMenuHost.items("chat.input.send.menu", bundle: ChatInputPanelBundle.bundle, data: .record(LoomRecord(data)), handler: "rows", pick: { value in
        guard let id = value.asString, !ChatDictationShortcut.pick(id) else { return }
        actions[id]?()
    })
}

private typealias SendTarget = (state: ChatInterfaceState, reply: EngineMessageReplySubject?, thread: Int64?, stars: StarsAmount?)

extension ChatInteraction {
    fileprivate var sendTarget: SendTarget { (forSending.interfaceState, replySubject, sendingThread(), presentation.sendPaidMessageStars) }

    var forSending: ChatPresentationInterfaceState {
        let state = presentation, draft = state.interfaceState
        guard !draft.forwardMessageIds.isEmpty else { return state }
        return state.updatedInterfaceState {
            draft.forwardIdsForSending.isEmpty ? $0.withoutForwardMessages() : $0.withUpdatedReplyMessageId(nil)
        }
    }

    fileprivate func sendingThread(forwarding: Bool = false) -> Int64? {
        chatLocation.threadId ?? (forwarding ? forSending.interfaceState.replyMessage?.threadId : nil) ?? (presentation.threadedBot ? EngineRawMessage.newTopicThreadId : nil)
    }

    fileprivate var replySubject: EngineMessageReplySubject? {
        switch presentation.interfaceState.suggestPost?.mode {
        case let .edit(id), let .suggest(id): return .init(messageId: id, quote: nil, innerSubject: nil)
        default: return forSending.interfaceState.replyMessageId ?? makeThreadReplySubject(peerId: peerId, threadId: sendingThread(), isMonoforum: presentation.isMonoforum)
        }
    }

    func linkPreview(of state: ChatEditState) -> (media: RequestEditMessageMedia, look: WebpagePreviewMessageAttribute?, isHidden: Bool, preview: (String, TelegramMediaWebpage)?) {
        guard state.article == nil else { return (state.editMedia, nil, false, nil) }
        let edited = presentation.updatedInterfaceState { $0.updatedEditState { _ in state } }
        let preview = previewForEdit(edited, context: interactionContext)
        guard !state.addedMedia, let (_, page) = preview.page else { return (state.editMedia, nil, preview.hidden, preview.page) }
        let original = (state.message.anyMedia as? TelegramMediaWebpage) == page ? state.message.webpagePreviewAttribute : nil
        return (.update(.webPage(webPage: WebpageReference(page), media: page)),
                WebpagePreviewMessageAttribute(leadingPreview: !state.linkBelowMessage, forceLargeMedia: state.largeMedia, isManuallyAdded: original?.isManuallyAdded == true, isSafe: original?.isSafe == true), false, preview.page)
    }

    func submitEdit(_ state: ChatEditState, text: String, entities: [MessageTextEntity], media: RequestEditMessageMedia, webpagePreview: WebpagePreviewMessageAttribute? = nil, disableUrlPreview: Bool = false,
                    _ origin: AnalyticsContext, finished: @escaping (PendingUpdateMessageResult) -> Void = { _ in }) {
        weak var account = interactionContext.account, window = interactionContext.window
        let presented = origin.beginPresentation()
        let submitted = RefusedEdits.shared.submit(state, in: editPlace, over: presentation.interfaceState)
        RefusedEdits.shared.keep(submitted, in: interactionContext.engine)
        let manager: PendingUpdateMessageManager = interactionContext.account.pendingUpdateMessageManager
        var stored: EngineRawMessage?, isGone = false
        let message = (interactionContext.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: state.message.id)) |> deliverOnMainQueue).start(next: { (stored, isGone) = ($0?._asMessage(), $0 == nil) })
        RefusedEdits.shared.setPendingMedia(media, preview: webpagePreview, automaticPreviewText: media == .keep && !disableUrlPreview ? text : nil, for: submitted)
        let richText = state.article.map { RichTextMessageAttribute(instantPage: $0, fullInstantPage: nil) }
        let inversion = state.invertMedia && webpagePreview == nil && !(state.message.anyMedia is TelegramMediaWebpage) ? InvertMediaMessageAttribute() : nil
        func complete(_ submitted: SubmittedEdit, _ result: PendingUpdateMessageResult) {
            finished(result)
            presented.end()
            Queue.mainQueue().async {
                message.dispose()
                RefusedEdits.shared.setPendingMedia(.keep, for: submitted)
                if case .interrupted = result { return }
                guard let engine = account.map(TelegramEngine.init) else { return }
                let isLeftOut = stored.map { text.isEmpty && $0.media.contains { !($0 is TelegramMediaImage || $0 is TelegramMediaFile || $0 is TelegramMediaTodo) } } ?? !isGone
                let isLost = isGone && (state.usesArticleEditor || state.message.richText != nil)
                switch result {
                case .failed,
                     .unconfirmed where isLeftOut || isLost:
                    break
                default:
                    return RefusedEdits.shared.forget(submitted, in: engine)
                }
                if isLost { RefusedEdits.shared.forget(submitted, in: engine) }
                guard let isOpen = isLost ? false : RefusedEdits.shared.refuse(submitted, stored: stored), let window else { return }
                if isOpen, let spec = ChatSendPresentation.output("editFailed") {
                    showModalAlert(for: window, data: LoomAsk.data(spec, appName: appName, images: nil), completion: { _ in })
                } else {
                    LoomAppUI.toast(L.unscoped.unknownError, for: window)
                }
            }
        }
        let stickers = state.inputState.inlineMedia
        submitted.resolveCaption(in: manager) { resolved in
            manager.add(messageId: state.message.id, text: text, media: media == .keep ? resolved.edit.editMedia : media,
                entities: richText == nil ? TextEntitiesMessageAttribute(entities: entities) : nil, richText: richText, inlineStickers: stickers,
                webpagePreviewAttribute: webpagePreview, invertMediaAttribute: inversion, disableUrlPreview: disableUrlPreview) { complete(resolved, $0) }
        }
    }

    func submitDraft(_ text: String, _ attributes: [EngineMessage.Attribute], silent: Bool, schedule: Schedule?, _ origin: AnalyticsContext,
                     custom: () -> Void = {}, sent: @escaping ([EngineMessage.Id?]) -> Void = { _ in }, completed: @escaping () -> Void = {}) {
        let delivery = Sender.deliveryAttributes(peerId, account: context.account.id.int64, silent: silent, atDate: schedule?.date, repeatPeriod: schedule?.repeatPeriod, effect: presentation.messageEffect, suggestPost: presentation.interfaceState.suggestPost, paidStars: presentation.sendPaidMessageStars)
        let draft = EnqueueMessage.message(text: text, attributes: attributes + delivery, inlineStickers: [:], mediaReference: nil,
                                           threadId: sendingThread(), replyToMessageId: replySubject, replyToStoryId: nil,
                                           localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        if let contents = mode.customChatContents {
            custom()
            _ = origin.preservingPresentation(contents.enqueueMessages(messages: [draft])).start()
        } else {
            _ = origin.preservingPresentation(Sender.enqueue(messages: [draft], context: interactionContext, peerId: peerId)).start(next: sent, completed: completed)
        }
        update { $0.updatedInterfaceState { $0.withUpdatedReplyMessageId(nil).withUpdatedMessageEffect(nil).withUpdatedSuggestPost(nil) } }
        if mode != .scheduled && schedule != nil {
            delay(0.1) { [weak self] in self?.captureAnalyticsContext(inherited: origin).withChatPresentation { self?.openScheduledMessages() } }
        }
    }
}
