import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import AlertsUI
import ChatHistoryModel
import MessageUtils
import TelegramContext
import InputView
import HiddenChats
import AudioPlayerCore

extension ChatController {
    func installNavigationActions(chatLocation: @escaping ()->ChatLocation) {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: PeerId = self.chatInteraction.peerId
        chatInteraction.jumpToDate = { [weak self] date in
            if let strongSelf = self, let window = self?.window, let peerId = self?.chatInteraction.peerId {
                strongSelf.cancelMessageFocus()
                let requestId = strongSelf.messageFocusRequestId
                let chatLocation = strongSelf.chatLocation
                let locationTag = strongSelf.locationValue?.tag
                
                if strongSelf.chatInteraction.hiddenChatsFloor != nil {
                    let timestamp = Int32(date.timeIntervalSince1970)
                    var newestItem: ChatHistoryMessageRow?
                    var targetItem: ChatHistoryMessageRow?
                    strongSelf.genericView.history.enumerateItems(with: { item -> Bool in
                        guard let item = item as? ChatHistoryMessageRow, let message = item.message else {
                            return true
                        }
                        if newestItem == nil {
                            newestItem = item
                        }
                        if message.timestamp >= timestamp {
                            targetItem = item
                            return true
                        }
                        return false
                    })
                    if let item = targetItem ?? newestItem {
                        let topInset = strongSelf.genericView.history.contentInsets.top
                        let inset: CGFloat = topInset + 30 + 10
                        strongSelf.genericView.history.scroll(to: .top(id: item.stableId, innerId: nil, animated: true, focus: .init(focus: false), inset: inset))
                    }
                    return
                }
                
                switch strongSelf.mode {
                case .history, .thread, .preview:
                    let signal = context.engine.messages.searchMessageIdByTimestamp(peerId: peerId, threadId: chatLocation.threadId, timestamp: Int32(date.timeIntervalSince1970))
                    
                    strongSelf.dateDisposable.set(showModalProgress(signal: signal |> deliverOnMainQueue, for: window).start(next: { [weak strongSelf] messageId in
                        guard let strongSelf, strongSelf.messageFocusRequestId == requestId,
                              strongSelf.chatLocation == chatLocation, strongSelf.locationValue?.tag == locationTag else { return }
                        if let messageId = messageId {
                            let topInset = strongSelf.genericView.history.contentInsets.top
                            let inset: CGFloat = topInset + 30 + 10
                            strongSelf.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .top(id: 0, innerId: nil, animated: true, focus: .init(focus: false), inset: inset))
                        }
                    }))
                case .scheduled:
                    let targetDay = chatDateId(for: Int32(date.timeIntervalSince1970))
                    var previousItem: ChatHistoryMessageRow?
                    var targetItem: ChatHistoryMessageRow?
                    strongSelf.genericView.history.enumerateItems(with: { item -> Bool in
                        if let item = item as? ChatHistoryDateSeparator {
                            if Int64(item.timestamp) == targetDay {
                                targetItem = previousItem
                                return false
                            }
                            previousItem = nil
                        } else if let item = item as? ChatHistoryMessageRow {
                            previousItem = item
                        }
                        return true
                    })
                    if let targetItem {
                        let topInset = strongSelf.genericView.history.contentInsets.top
                        let inset: CGFloat = topInset + 30 + 10
                        strongSelf.genericView.history.scroll(to: .top(id: targetItem.stableId, innerId: nil, animated: true, focus: .init(focus: false), inset: inset))
                    }
                case .pinned:
                    break
                case .customChatContents:
                    break
                case .customLink:
                    break
                }
                
                
            }
        }

        chatInteraction.scrollToLatest = { [weak self] removeStack in
            if let strongSelf = self {
                if removeStack {
                    strongSelf.historyState = strongSelf.historyState.withClearReplies()
                }
                strongSelf.scrollup(force: removeStack)
            }
        }

        chatInteraction.inlineAudioPlayer = { [weak self] controller in
            if let floor = self?.chatInteraction.hiddenChatsFloor, let controller = controller as? APChatController {
                let hiddenChatsContext = HiddenChatsContext.context(for: context.account)
                controller.messageFilter = { message in
                    return hiddenChatsContext.isVisibleWithoutHistory(message, floor: floor)
                }
            }
            self?.showInlineAudioPlayer(controller)
        }

        chatInteraction.searchPeerMessages = { [weak self] peer in
            guard let `self` = self else { return }
            self.chatInteraction.update({ current in
                return current.updatedSearchMode(.init(inSearch: true, peer: .init(peer), query: nil, tag: nil))
            })
        }

        chatInteraction.movePeerToInput = { [weak self] (peer) in
            if let strongSelf = self {
                let textInputState = strongSelf.chatInteraction.presentation.effectiveInput
                if let (range, _, _) = textInputStateContextQueryRangeAndType(textInputState, includeContext: false) {
                    let inputText = textInputState.inputText
                    
                    let name:String = peer.addressName ?? peer.compactDisplayTitle
                    
                    let distance = inputText.utf16.distance(from: range.lowerBound, to: range.upperBound)
                    let replacementText = name + " "
                    
                    let atLength = peer.addressName != nil ? 0 : 1
                    
                    let range = strongSelf.chatInteraction.appendText(replacementText, selectedRange: textInputState.selectionRange.lowerBound - distance - atLength ..< textInputState.selectionRange.upperBound)
                    
                    if peer.addressName == nil, range.upperBound > range.lowerBound {
                        let state = strongSelf.chatInteraction.presentation.effectiveInput
                        var attributes = state.attributes
                        attributes.append(.uid(range.lowerBound ..< range.upperBound - 1, peer.id.id._internalGetInt64Value()))
                        let updatedState = ChatTextInputState(inputText: state.inputText, selectionRange: state.selectionRange, attributes: attributes)
                        strongSelf.chatInteraction.update({$0.withUpdatedEffectiveInputState(updatedState)})
                    }
                }
            }
        }

        chatInteraction.updateSearchRequest = { [weak self] state in
            self?.searchState.set(state)
        }

        chatInteraction.setLocation = { [weak self] location in
            self?.setLocation(location)
        }

        chatInteraction.setLocationTag = { [weak self] tag in
            guard let `self` = self else {
                return
            }
            self.chatInteraction.update { current in
                return current.updatedSearchMode(.init(inSearch: true, peer: current.searchMode.peer, query: current.searchMode.query, tag: tag == current.searchMode.tag ? nil : tag))
            }
            
        }

        chatInteraction.scrollToTheFirst = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.cancelMessageFocus()
            let requestId = strongSelf.messageFocusRequestId
            let chatLocation = strongSelf.chatLocation
            let locationTag = strongSelf.locationValue?.tag
            
            let scroll: ChatHistoryLocation = .Scroll(index: .lowerBound, anchorIndex: .lowerBound, sourceIndex: .lowerBound, scrollPosition: .up(true), count: 50, animated: true)
            
            let historyView = preloadedChatHistoryViewForLocation(scroll, context: context, chatLocation: chatLocation, chatLocationContextHolder: strongSelf.chatLocationContextHolder, tag: locationTag, additionalData: [])
            
            
            let signal = historyView
            |> mapToSignal { historyView -> Signal<(MessageIndex?, Bool), NoError> in
                switch historyView {
                case .Loading:
                    return .single((nil, true))
                case .HistoryView:
                    return .single((nil, false))
                }
            }
            |> take(until: { index in
                return SignalTakeAction(passthrough: !index.1, complete: !index.1)
            })

            
            strongSelf.chatInteraction.loadingMessage.set(.single(true) |> delay(0.2, queue: Queue.mainQueue()))
            strongSelf.messageIndexDisposable.set(showModalProgress(signal: signal, for: context.window).start(next: { [weak strongSelf] _ in
                guard let strongSelf, strongSelf.messageFocusRequestId == requestId,
                      strongSelf.chatLocation == chatLocation, strongSelf.locationValue?.tag == locationTag else { return }
                strongSelf.setLocation(scroll)
            }, completed: { [weak strongSelf] in
                guard let strongSelf, strongSelf.messageFocusRequestId == requestId else { return }
                strongSelf.chatInteraction.loadingMessage.set(.single(false))
            }))
        }

        chatInteraction.openFocusedMedia = { [weak self] timemark in
            if let focusTarget = self?.openingFocusTarget {
                self?.genericView.history.enumerateItems(with: { item in
                    if let item = item as? ChatCompactMediaItem, let index = item.messages.firstIndex(where: { $0.id == focusTarget.messageId }) {
                        item.openMedia(at: index)
                        return false
                    }
                    return true
                })
            }
        }

        chatInteraction.toggleUnderMouseMessage = { [weak self] in
            if let event = Control.currentInteractionEvent, let `self` = self {
                let row = self.genericView.history.row(atWindowPoint: event.locationInWindow)
                if row != -1 {
                    let item = self.genericView.history.item(at: row)
                    (item as? ChatHistoryMessageRow)?.toggleSelect()
                }
            }
        }

        chatInteraction.restartTopic = {
            switch chatLocation() {
            case let .thread(data):
                _ = context.engine.peers.setForumChannelTopicClosed(id: peerId, threadId: data.threadId, isClosed: false).start()
            default:
                break
            }
        }

        chatInteraction.replyToAnother = { [weak self] subject, reset in
            let message = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: subject.messageId)) |> deliverOnMainQueue

            _ = message.start(next: { message in
                let resetCurrent: () -> Void = {
                    guard reset else { return }
                    self?.chatInteraction.update({ current in
                        guard current.interfaceState.replyMessageId == subject else { return current }
                        return current.updatedInterfaceState({
                            $0.withUpdatedReplyMessageId(nil)
                        })
                    })
                }
                if let message = message?._asMessage(), let modal = ChatUIHooks.shared.makeReplyForwardShareModal(context, message, subject, resetCurrent) {
                    showModal(with: modal, for: context.window)
                }
            })
        }

        chatInteraction.previewTopic = { [weak self] threadId in
            guard let self else { return }
            let peerId = self.chatInteraction.peerId
            let threadMessageId = makeThreadIdMessageId(peerId: peerId, threadId: threadId)
            _ = (fetchAndPreloadReplyThreadInfo(context: context, subject: .groupMessage(threadMessageId), preload: false) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] result in
                self?.navigationController?.push(ChatController(context: context, chatLocation: .thread(result.message), mode: .preview, chatLocationContextHolder: result.contextHolder))
            })
        }

        chatInteraction.closeAfterPeek = { [weak self] peek in
            
            let showConfirm:()->Void = {
                verifyAlert_button(for: context.window, header: L.privateChannel.peekHeader, information: L.privateChannel.peekText, ok: L.privateChannel.peekOK, cancel: L.privateChannel.peekCancel, successHandler: { _ in
                    self?.chatInteraction.joinChannel()
                }, cancelHandler: {
                    self?.navigationController?.back()
                })
            }
            
            let timeout = TimeInterval(peek) - Date().timeIntervalSince1970
            if timeout > 0 {
                let signal = Signal<NoValue, NoError>.complete() |> delay(timeout, queue: .mainQueue())
                self?.peekDisposable.set(signal.start(completed: showConfirm))
            } else {
                showConfirm()
            }
        }
    }
}
