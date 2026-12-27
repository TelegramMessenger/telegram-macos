import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import ChatHistoryModel
import ChatModeTypes
import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramMedia
import TelegramUtils

extension ChatController {
    var refusedEditPlace: SubmittedEdit.Place { .init(account: context.peerId, location: chatLocation, mode: mode) }

    func followRefusedEdits(_ page: LoomScreenController) {
        guard mode != .preview else { return }
        RefusedEdits.shared.restore(context.peerId, from: context.account.postbox)
        let isFree = combineLatest(page.viewOnStage, chatCoveringModalSignal(context)) |> map { $0 && !$1 }
        let editIsClosed = chatInteraction.presentationUpdates |> map { $0.value.interfaceState.editState == nil } |> distinctUntilChanged
        show(combineLatest(queue: .mainQueue(), isFree, RefusedEdits.shared.changes, editIsClosed)) { chat, update in
            let state = chat.chatInteraction.presentation
            guard update.0, chat.nextTransaction.with({ $0 == nil }), !chat.chatInteraction.isPreparingForwardSend, chat.chatInteraction.hiddenChatsFloor == nil, chat.chatInteraction.richTextDraft == nil, state.recordingState == nil, state.selectionState == nil,
                  let message = RefusedEdits.shared.next(in: chat.refusedEditPlace, over: state.interfaceState) else { return }
            chat.chatInteraction.beginEditingMessage(message)
        }
    }

    func installEditingActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: PeerId = self.chatInteraction.peerId
        chatInteraction.updateEditingMessageMedia = { [weak self] exts, asMedia in
            guard let self, let messageId = self.chatInteraction.presentation.interfaceState.editState?.message.id else { return }
            let analyticsContext = self.chatInteraction.captureAnalyticsContext(sourcePeerId: messageId.peerId)
            let analyticsPresentation = analyticsContext.beginPresentation()
            defer { analyticsPresentation.end() }
            let replacement = self.chatInteraction.beginMediaReplacement(entry: .replacementPicker, mode: asMedia ? .media : .file, context: analyticsContext)
            let editingSessionId = self.editingSessionId
            self.cancel(.editedPhoto)
            self.cancel(.editedMedia)

            FeatureFilePanelsHooks.filePanel(with: exts, allowMultiple: false, for: context.window, analyticsContext: analyticsContext, cancelled: { [weak self] in
                self?.chatInteraction.cancelMediaReplacement(replacement)
            }, completion: { [weak self] files in
                guard let self, self.editingSessionId == editingSessionId, self.chatInteraction.presentation.interfaceState.editState?.message.id == messageId else { return }
                if let file = files?.first {
                    self.run(.editedMedia, analyticsContext.preservingPresentation(Sender.generateMedia(for: MediaSenderContainer(path: file, isFile: !asMedia), account: context.account, isSecretRelated: peerId.namespace == Namespaces.Peer.SecretChat) |> deliverOnMainQueue).start(next: { [weak self] media, _ in
                        guard let self, self.chatInteraction.presentation.interfaceState.editState?.message.id == messageId else { return }
                        self.chatInteraction.applyMediaReplacement(media, request: replacement)
                    }))
                } else if files != nil {
                    self.chatInteraction.failMediaReplacement(replacement, reason: .emptySelection)
                } else {
                    self.chatInteraction.discardMediaReplacement(replacement)
                }
            })
        }

        chatInteraction.beginEditingMessage = { [weak self] original in
            let message = original.map { message in
                guard let queued = message.attributes.first(where: { $0 is ChatQueuedMessageAttribute }) as? ChatQueuedMessageAttribute else { return message }
                return message.withUpdatedText(queued.caption)
            }
            guard self?.mode != .preview else { return }
            if message != nil {
                self?.textSendFlight?.finishAll()
            }

            if #available(macOS 12, *), let self = self, let message = message, message.attributes.contains(where: { $0 is RichTextMessageAttribute }) {
                showRichTextEditor(chatInteraction: self.chatInteraction, editing: message)
                return
            }

            let process:()->Void = { [weak self] in
                if let message = message {
                    let refused = RefusedEdits.shared.take(message.id, account: context.peerId)
                    if refused != nil { RefusedEdits.shared.forget(message.id, in: context.account.postbox) }
                    self?.chatInteraction.update({ state in
                        var state = state
                        state = state.withEditMessage(message)
                        
                        if let suggestAttr = message.suggestPostAttribute {
                            state = state.updatedInterfaceState({
                                return $0.withUpdatedSuggestPost(.init(amount: suggestAttr.amount, date: suggestAttr.timestamp, mode: message.effectivelyIncoming(context.peerId) ? .suggest(message.id) : .edit(message.id)))
                            })
                        }
                        
                        if let attribute = message.webpagePreviewAttribute {
                            state = state.updatedInterfaceState { current in
                                var current = current
                                current = current.withUpdatedLinkBelowMessage(!attribute.leadingPreview)
                                if let forceLargeMedia = attribute.forceLargeMedia {
                                    current = current.withUpdatedLargeMedia(forceLargeMedia)
                                }
                                return current
                            }
                        }
                        if let refused { state = state.updatedInterfaceState(refused.reopened) }
                        if !context.isPremium && context.peerId != peerId {
                            state = state.updatedInterfaceState { interfaceState in
                                var interfaceState = interfaceState
                                interfaceState = interfaceState.updatedEditState { editState in
                                    if let editState = editState {
                                        return editState.withUpdated(state: editState.inputState.withoutAnimatedEmoji)
                                    }
                                    return editState
                                }
                                return interfaceState
                            }
                        }
                        return state
                    })
                } else {
                    self?.chatInteraction.cancelEditing(true)
                }
                self?.chatInteraction.focusInputField()
                if let message, !message.text.isEmpty, self?.mode.customChatContents?.kind.isAIAssistant == true {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, let editState = self.chatInteraction.presentation.interfaceState.editState, editState.message.id == message.id, editState.inputState.inputText.isEmpty else {
                            return
                        }
                        self.chatInteraction.update({ $0.updatedInterfaceState({ $0.withEditMessage(message) }) })
                    }
                }
            }

            if let message, message.media.first is TelegramMediaTodo, let self {
                self.chatInteraction.showChecklist(.edit(message, taskId: nil))
                return
            }
            
            if let editState = self?.chatInteraction.presentation.interfaceState.editState, let window = self?.window, let _ = message,
               editState.inputState.inputText != editState.message.text {
                LoomAppUI.ask(L.chat.editCancelText, ok: L.alert.discard, for: window) { answer in
                    guard answer.ok else { return }
                    process()
                }
            } else {
                process()
            }
        }

        chatInteraction.appendTask = { [weak self] message in
            guard let self else {
                return
            }
            if !context.isPremium {
                LoomAppUI.toast(L.chat.serviceTodoCompletePremium, for: context.window, callback: { _ in
                    context.showPremium(.todo, features: true)
                })
            } else {
                self.chatInteraction.showChecklist(.addOption(message))
            }
        }

        chatInteraction.editEditingMessagePhoto = { [weak self] media in
            guard let self, let editState = self.chatInteraction.presentation.interfaceState.editState else { return }
            let messageId = editState.message.id
            let analyticsContext = self.chatInteraction.captureAnalyticsContext(sourcePeerId: messageId.peerId)
            let analyticsPresentation = analyticsContext.beginPresentation()
            defer { analyticsPresentation.end() }
            let replacement = self.chatInteraction.beginMediaReplacement(entry: .photoEditor, mode: .media, context: analyticsContext)
            if let resource = media.representationForDisplayAtSize(PixelDimensions(1280, 1280))?.resource {
                let disposables = DisposableSet()
                self.run(.editedPhoto, disposables)
                self.cancel(.editedMedia)
                disposables.add(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .peer(peerId), userContentType: .image, reference: .media(media: .message(message: MessageReference(editState.message), media: media), resource: resource)).start())
                disposables.add(analyticsContext.preservingPresentation(context.account.postbox.mediaBox.resourceData(resource) |> filter { $0.complete } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] resource in
                    guard let self, self.chatInteraction.isCurrentMediaReplacement(replacement) else { return }
                    guard let path = MediaBoxContent.temporaryCopy(path: resource.storagePath, fileName: "image.\(kMediaImageExt)") else {
                        self.chatInteraction.failMediaReplacement(replacement, reason: .preparation)
                        return
                    }
                    let url = URL(fileURLWithPath: path)
                    let editResult = ChatNavigationHooks.editImageObserved(context, url, editState.editedData, analyticsContext: analyticsContext, cancelled: { [weak self] in
                        self?.chatInteraction.cancelMediaReplacement(replacement)
                    }, dismissed: { [weak self] in
                        self?.chatInteraction.discardMediaReplacement(replacement)
                    })
                    disposables.add(analyticsContext.preservingPresentation(editResult |> deliverOnMainQueue).start(next: { [weak self] (new, data) in
                        guard let self, self.chatInteraction.isCurrentMediaReplacement(replacement) else { return }
                        self.chatInteraction.update({$0.updatedInterfaceState({$0.updatedEditState({$0?.withUpdatedEditedData(data)})})})
                        if new != url {
                            self.run(.editedMedia, analyticsContext.preservingPresentation(Sender.generateMedia(for: MediaSenderContainer(path: new.path, isFile: false), account: context.account, isSecretRelated: peerId.namespace == Namespaces.Peer.SecretChat) |> deliverOnMainQueue).start(next: { [weak self] media, _ in
                                guard let self, self.chatInteraction.isCurrentMediaReplacement(replacement) else { return }
                                self.chatInteraction.applyMediaReplacement(media, request: replacement)
                            }))
                        } else {
                            self.chatInteraction.applyMediaReplacement(media, request: replacement)
                        }
                        
                    }))
                }))
            } else {
                self.chatInteraction.failMediaReplacement(replacement, reason: .preparation)
            }
        }
    }
}
