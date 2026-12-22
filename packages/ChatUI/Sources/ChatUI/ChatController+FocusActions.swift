import InputDataUI
import Foundation
import LoomAppKit; import FoundationUtils
import TelegramCore
import Postbox
import SwiftSignalKit
import ChatHistoryModel
import ChatModeTypes
import HiddenChats
import TelegramContext

private func localSearchMessage(_ message: Message, in location: ChatLocation, engine: TelegramEngine) -> Signal<Message?, NoError> {
    guard message.id.peerId == location.peerId, location.threadId == nil || message.threadId == location.threadId,
          engine.messages.synchronouslyIsMessageDeletedInteractively(ids: [message.id]).isEmpty,
          engine.messages.synchronouslyIsMessageDeletedRemotely(ids: [message.id]).isEmpty else {
        return .complete()
    }
    engine.messages.ensureMessagesAreLocallyAvailable(messages: [EngineMessage(message)])
    return engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: message.id))
    |> map { stored in
        guard let stored, location.threadId == nil || stored.threadId == location.threadId else {
            return nil
        }
        return stored._asMessage()
    }
}

extension ChatController {
    func installFocusActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.focusMessageId = { [weak self] fromId, focusTarget, state in

            if let strongSelf = self {
                strongSelf.cancelMessageFocus()
                let requestId = strongSelf.messageFocusRequestId
                let chatLocation = strongSelf.chatLocation
                let locationTag = strongSelf.locationValue?.tag

                if strongSelf.mode.customChatContents != nil, strongSelf.messageInCurrentHistoryView(focusTarget.messageId) != nil {
                    let table = strongSelf.genericView.history
                    for index in 0 ..< table.count {
                        if let item = table.item(at: index) as? ChatHistoryMessageRow, item.message?.id == focusTarget.messageId {
                            table.scroll(to: .center(id: item.stableId, innerId: nil, animated: true, focus: .init(focus: true), inset: 0), toVisible: true)
                            return
                        }
                    }
                }
                let isExternal = focusTarget.messageId.peerId != strongSelf.chatInteraction.peerId && (strongSelf.mode.customChatContents == nil || strongSelf.messageInCurrentHistoryView(focusTarget.messageId) == nil)
                if isExternal, strongSelf.mode.customChatContents?.focusExternalMessage(focusTarget.messageId) == true {
                    return
                }
                if isExternal {
                    let peer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: focusTarget.messageId.peerId)) |> deliverOnMainQueue
                    strongSelf.focusMessageDisposable.set(peer.start(next: { [weak strongSelf] value in
                        guard let strongSelf, strongSelf.messageFocusRequestId == requestId else {
                            return
                        }
                        let accept: Bool
                        switch value {
                        case let .channel(channel):
                            accept = channel.participationStatus == .member || value?.addressName != nil
                        case let .legacyGroup(group):
                            accept = group.membership == .Member || value?.addressName != nil
                        default:
                            accept = false
                        }
                        if accept {
                            strongSelf.navigationController?.push(ChatController.makePage(context: context, chatLocation: .peer(focusTarget.messageId.peerId), focusTarget: focusTarget, additional: true))
                        } else {
                            guard let text = ChatControllerToasts.text(["kind": .string("quoteUnavailable"), "peer": ChatControllerToasts.peer(value?._asPeer())]) else { return }
                            LoomAppUI.toast(text, for: context.window)
                        }
                    }))
                    return
                }

                switch strongSelf.mode {
                case .history, .thread, .customChatContents:
                    let innerId: AnyHashable?

                    let fromMessage = fromId.flatMap { strongSelf.messageInCurrentHistoryView($0) }
                    let fromIndex = (fromMessage ?? strongSelf.anchorMessageInCurrentHistoryView()).map { MessageIndex($0) }
                    if let pollOptionData = focusTarget.pollOptionId {
                        innerId = pollOptionData
                    } else {
                        switch fromMessage?.replyAttribute?.innerSubject {
                        case let .todoItem(id):
                            innerId = id
                        case let .pollOption(data):
                            innerId = data
                        case nil:
                            innerId = nil
                        }
                    }
                    let signal: Signal<Message?, NoError>
                    let keptMessageIds: Set<MessageId>
                    if let message = focusTarget.searchMessage, message.id == focusTarget.messageId,
                       locationTag == nil, (strongSelf.mode == .history || strongSelf.mode.isTopicMode) {
                        signal = localSearchMessage(message, in: chatLocation, engine: context.engine)
                        keptMessageIds = [message.id]
                    } else {
                        keptMessageIds = []
                        signal = preloadedChatHistoryViewForLocation(.InitialSearch(location: .id(focusTarget.messageId, focusTarget.string, focusTarget.range), count: strongSelf.requestCount), context: context, chatLocation: chatLocation, chatLocationContextHolder: strongSelf.chatLocationContextHolder, tag: locationTag, additionalData: [])
                        |> mapToSignal { historyView -> Signal<(Message?, Bool), NoError> in
                            switch historyView {
                            case .Loading:
                                return .single((nil, true))
                            case let .HistoryView(view, _, _, _):
                                return .single((view.entries.first(where: { $0.message.id == focusTarget.messageId })?.message, false))
                            }
                        } |> take(until: { index in
                            return SignalTakeAction(passthrough: index.0 != nil, complete: !index.1)
                        }) |> map { $0.0 }
                    }

                    let shown = withLoomSpinner(signal, progress: LoomSpinnerBinding.current, window: context.window)
                    strongSelf.chatInteraction.loadingMessage.set(.single(true) |> delay(0.2, queue: Queue.mainQueue()))
                    strongSelf.messageIndexDisposable.set(shown.start(next: { [weak strongSelf] message in
                        guard let strongSelf, strongSelf.messageFocusRequestId == requestId,
                              strongSelf.chatLocation == chatLocation, strongSelf.locationValue?.tag == locationTag else {
                            return
                        }
                        strongSelf.chatInteraction.loadingMessage.set(.single(false))
                        if let message, strongSelf.chatInteraction.hiddenChatsFloor.map({ HiddenChatsContext.context(for: context.account).isVisibleWithoutHistory(message, floor: $0) }) ?? true {
                            if let fromId {
                                strongSelf.historyState = strongSelf.historyState.withAddingReply(fromId)
                            }
                            let toIndex = MessageIndex(message)
                            let fromIndex = fromIndex ?? toIndex
                            let locationId = strongSelf.takeNextHistoryLocationId()
                            let requestCount = strongSelf.requestCount
                            let scroll = state.swap(to: ChatHistoryEntryId.message(message)) { previous in
                                TableScrollFocus(focus: previous.focus, string: focusTarget.string, range: focusTarget.range, innerId: innerId) { [weak strongSelf] in
                                    guard let strongSelf, strongSelf.messageFocusRequestId == requestId,
                                          strongSelf.chatLocation == chatLocation, strongSelf.locationValue?.tag == locationTag else {
                                        return
                                    }
                                    if strongSelf.locationValue?.id == locationId {
                                        let content: ChatHistoryLocation = .Scroll(index: .message(toIndex), anchorIndex: .message(toIndex), sourceIndex: .message(fromIndex), scrollPosition: .none(liveUpdate: false), count: requestCount, animated: state.animated)
                                        strongSelf.setLocation(content)
                                    }
                                    previous.action?()
                                }
                            }
                            let content: ChatHistoryLocation = .Scroll(index: .message(toIndex), anchorIndex: .message(toIndex), sourceIndex: .message(fromIndex), scrollPosition: scroll, count: requestCount, animated: state.animated)
                            strongSelf.setLocation(.init(content: content, chatLocation: chatLocation, tag: locationTag, id: locationId, keptMessageIds: keptMessageIds))
                        }
                    }, completed: { [weak strongSelf] in
                        guard let strongSelf, strongSelf.messageFocusRequestId == requestId else {
                            return
                        }
                        strongSelf.chatInteraction.loadingMessage.set(.single(false))
                    }))
                case .scheduled:
                    strongSelf.navigationController?.back()
                    ChatController.binding(strongSelf.navigationController?.controller)?.chatInteraction.focusMessageId(fromId, focusTarget, state)
                case .pinned, .customLink, .preview:
                    break
                }
            }

        }
    }
}
