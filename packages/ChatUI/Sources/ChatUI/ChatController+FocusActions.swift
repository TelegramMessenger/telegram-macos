import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import ChatHistoryModel
import ChatModeTypes
import HiddenChats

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
                            table.scroll(to: .center(id: item.stableId, innerId: nil, animated: true, focus: .init(focus: true), inset: 0), inset: NSEdgeInsets(), toVisible: true)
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
                        if let value = value {
                            switch value {
                            case let .channel(channel):
                                accept = channel.participationStatus == .member || value.addressName != nil
                            case let .legacyGroup(group):
                                accept = group.membership == .Member || value.addressName != nil
                            default:
                                accept = false
                            }

                        } else {
                            accept = false
                        }
                        if accept {
                            strongSelf.navigationController?.push(ChatAdditionController(context: context, chatLocation: .peer(focusTarget.messageId.peerId), focusTarget: focusTarget))
                        } else {
                            let text: String
                            if let peer = value {
                                if peer._asPeer().isChannel {
                                    text = L.chat.toastQuoteChatUnavailbalePrivateChannel
                                } else if peer._asPeer().isGroup || peer._asPeer().isSupergroup {
                                    text = L.chat.toastQuoteChatUnavailbalePrivateGroup
                                } else {
                                    text = L.chat.toastQuoteChatUnavailbalePrivateChat
                                }
                            } else {
                                text = L.chat.toastQuoteChatUnavailbalePrivateChat
                            }
                            showModalText(for: context.window, text: text)
                        }
                    }))
                    return
                }

                switch strongSelf.mode {
                case .history, .thread, .customChatContents:
                    var fromIndex: MessageIndex?
                    let innerId: AnyHashable?

                    if let fromId = fromId, let message = strongSelf.messageInCurrentHistoryView(fromId) {
                        fromIndex = MessageIndex(message)
                    } else {
                        if let message = strongSelf.anchorMessageInCurrentHistoryView() {
                            fromIndex = MessageIndex(message)
                        }
                    }
                    if let pollOptionData = focusTarget.pollOptionId {
                        innerId = pollOptionData
                    } else if let fromId = fromId, let message = strongSelf.messageInCurrentHistoryView(fromId) {
                        switch message.replyAttribute?.innerSubject {
                        case let .todoItem(id):
                            innerId = id
                        case let .pollOption(data):
                            innerId = data
                        case nil:
                            innerId = nil
                        }
                    } else {
                        innerId = nil
                    }
                    let historyView = preloadedChatHistoryViewForLocation(.InitialSearch(location: .id(focusTarget.messageId, focusTarget.string, focusTarget.range), count: strongSelf.requestCount), context: context, chatLocation: chatLocation, chatLocationContextHolder: strongSelf.chatLocationContextHolder, tag: locationTag, additionalData: [])


                    let signal = historyView
                        |> mapToSignal { historyView -> Signal<(Message?, Bool), NoError> in
                            switch historyView {
                            case .Loading:
                                return .single((nil, true))
                            case let .HistoryView(view, _, _, _):
                                for entry in view.entries {
                                    if entry.message.id == focusTarget.messageId {
                                        return .single((entry.message, false))
                                    }
                                }
                                return .single((nil, false))
                            }
                        } |> take(until: { index in
                            return SignalTakeAction(passthrough: index.0 != nil, complete: !index.1)
                        }) |> map { $0.0 }

                    strongSelf.chatInteraction.loadingMessage.set(.single(true) |> delay(0.2, queue: Queue.mainQueue()))
                    strongSelf.messageIndexDisposable.set(showModalProgress(signal: signal, for: context.window).start(next: { [weak strongSelf] message in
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
                            let scroll = state
                                .swap(to: ChatHistoryEntryId.message(message)).text(string: focusTarget.string, range: focusTarget.range, innerId: innerId)
                                .focus(action: { [weak strongSelf] view in
                                    guard let strongSelf, strongSelf.messageFocusRequestId == requestId,
                                          strongSelf.chatLocation == chatLocation, strongSelf.locationValue?.tag == locationTag else {
                                        return
                                    }
                                    if strongSelf.locationValue?.id == locationId {
                                        let content: ChatHistoryLocation = .Scroll(index: .message(toIndex), anchorIndex: .message(toIndex), sourceIndex: .message(fromIndex), scrollPosition: .none(nil), count: requestCount, animated: state.animated)
                                        strongSelf.setLocation(content)
                                    }
                                    state.action?(view)
                                })
                            let content: ChatHistoryLocation = .Scroll(index: .message(toIndex), anchorIndex: .message(toIndex), sourceIndex: .message(fromIndex), scrollPosition: scroll, count: requestCount, animated: state.animated)
                            strongSelf.setLocation(.init(content: content, chatLocation: chatLocation, tag: locationTag, id: locationId))
                        }
                    }, completed: { [weak strongSelf] in
                        guard let strongSelf, strongSelf.messageFocusRequestId == requestId else {
                            return
                        }
                        strongSelf.chatInteraction.loadingMessage.set(.single(false))
                    }))
                case .scheduled:
                    strongSelf.navigationController?.back()
                    (strongSelf.navigationController?.controller as? ChatController)?.chatInteraction.focusMessageId(fromId, focusTarget, state)
                case .pinned:
                    break
                case .customLink:
                    break
                case .preview:
                    break
                }
            }

        }
    }
}
