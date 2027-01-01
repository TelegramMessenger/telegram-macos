import Foundation; import PlatformServices
import TelegramCore
import ChatModeTypes
import SwiftSignalKit
import ChatHistoryModel
import TelegramContext
import InputView
import HiddenChats
import TelegramMedia
import InputDataUI
extension ChatController {
    func showLatestProfileHistory() {
        showHistory(.Navigation(index: .upperBound, anchorIndex: .upperBound, count: 100, side: .upper), tag: chatInteraction.isPeerSavedMessages ? nil : .tag(.polls))
    }

    func searchProfile(_ query: String) {
        guard chatInteraction.isPeerSavedMessages else { return }
        if query != profileResults.query {
            profileResetScroll = true
            cancel(.profileSearch)
            profilePollRefreshes = query.isEmpty ? nil : DisposableDict()
            run(.profilePollRefreshes, profilePollRefreshes)
            profileCursor = nil
            profilePollEdits.removeAll()
            profileResults = .init(query, [])
            profileResults.isLoading = !query.isEmpty
            showLatestProfileHistory()
            searchState.set(profileResults)
        } else if profileCursor == nil { return }
        guard !query.isEmpty else { return }
        let location = SearchMessagesLocation.peer(peerId: context.peerId, fromId: nil, tags: nil, reactions: nil, threadId: chatLocation.threadId, minDate: nil, maxDate: nil)
        let request = context.engine.messages.searchMessages(location: location, query: query, state: profileCursor)
        profileCursor = nil
        run(.profileSearch, (request |> delay(0.2, queue: .concurrentBackgroundQueue()) |> deliverOnMainQueue).start(next: { [weak self] result, cursor in
            guard let self, profileResults.query == query else { return }
            profileCursor = result.completed ? nil : cursor
            let messages = result.messages
            profileResults = .init(query, profilePollEdits.isEmpty ? messages : messages.map { $0.applyingProfilePolls(self.profilePollEdits) })
            searchState.set(profileResults)
        }))
    }

    private func jump(to timestamp: Int32) {
        cancelMessageFocus()
        let history = genericView.history, inset = history.contentInsets.top + 40, rows = loadedMessages
        let target: ChatHistoryMessageRow?
        if chatInteraction.hiddenChatsFloor != nil {
            target = rows.last { ($0.message?.timestamp ?? 0) >= timestamp } ?? rows.first
        } else if mode == .scheduled {
            target = rows.last { $0.message.map { chatDateId(for: $0.timestamp) } == chatDateId(for: timestamp) }
        } else if mode == .history, chatLocation.threadId == nil, chatInteraction.peerId.namespace != Namespaces.Peer.SecretChat,
                  (chatInteraction.presentation.cachedData as? CachedChannelData)?.migrationReference == nil,
                  let view = historyView?.originalView, view.tag == nil, !view.isLoading, !view.isAnchorOnlyWhileLoading,
                  chatDateId(for: timestamp) == timestamp, let day = chatDateMessageRange(timestamp: timestamp, timeDifference: context.timeDifference),
                  let first = view.entries.first?.message, first.timestamp < min(timestamp, day.min) || (!view.holeEarlier && view.earlierId == nil),
                  let message = view.entries.first(where: { $0.message.timestamp >= min(timestamp, day.min) })?.message,
                  message.timestamp >= max(timestamp, day.min), message.timestamp <= day.max,
                  message.id.peerId == chatInteraction.peerId, message.id.namespace == Namespaces.Message.Cloud,
                  let row = rows.first(where: { $0.messages.contains { $0.id == message.id } }) {
            target = row
        } else if let window, mode == .history || mode == .preview || mode.threadMode != nil {
            let found = context.engine.messages.searchMessageIdByTimestamp(peerId: chatInteraction.peerId, threadId: chatLocation.threadId, timestamp: timestamp)
            return run(.date, pendingToast(found, for: window).start(next: { [weak self] id in
                guard let self, let id else { return }
                self.chatInteraction.focusMessageId(nil, .init(messageId: id, string: nil), .top(id: 0, innerId: nil, animated: true, focus: .init(focus: false), inset: inset))
            }))
        } else {
            return
        }
        if let target { history.scroll(to: .top(id: target.stableId, innerId: nil, animated: true, focus: .init(focus: false), inset: inset)) }
    }

    func installNavigationActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: EnginePeer.Id = self.chatInteraction.peerId
        chatInteraction.calendarBounds = { [weak self] in
            guard let view = self?.historyView?.originalView, !view.isLoading else { return (nil, nil) }
            return (view.holeEarlier || view.earlierId != nil ? nil : view.entries.first?.message.timestamp,
                    view.holeLater || view.laterId != nil ? nil : view.entries.last?.message.timestamp)
        }
        chatInteraction.jumpToDate = { [weak self] date in self?.jump(to: Int32(date.timeIntervalSince1970)) }
        chatInteraction.scrollToLatest = { [weak self] removeStack in
            if removeStack { self?.clearReplyStack() }
            self?.scrollup(force: removeStack)
        }
        chatInteraction.inlineAudioPlayer = { [weak self] controller in
            if let floor = self?.chatInteraction.hiddenChatsFloor, let controller = controller as? APChatController {
                let hiddenChatsContext = HiddenChatsContext.context(for: context.account)
                controller.messageFilter = { message in
                    return hiddenChatsContext.isVisibleWithoutHistory(message.id, timestamp: message.timestamp, floor: floor)
                }
            }
            self?.showInlineAudioPlayer(controller)
        }
        chatInteraction.searchPeerMessages = { [weak self] in self?.genericView.header.searchMessages(from: EnginePeer($0)) }
        chatInteraction.movePeerToInput = { [weak self] peer in
            guard let self, case let chat = self.chatInteraction.presentation, chat.state == .normal || chat.state == .editing, let input = chat.effectiveInput.replacingMention(with: peer) else { return }
            self.chatInteraction.update { $0.withUpdatedEffectiveInputState(input) }
        }

        chatInteraction.updateSearchRequest = { [weak self] state in
            self?.searchState.set(state)
        }

        chatInteraction.setLocationTag = { [weak self] tag in
            self?.chatInteraction.update { current in
                current.updatedSearchMode(.init(inSearch: true, peer: current.searchMode.peer, query: current.searchMode.query, tag: tag == current.searchMode.tag ? nil : tag))
            }
        }

        chatInteraction.scrollToTheFirst = { [weak self] in
            guard let self, let loader = self.loader else { return }
            self.cancelMessageFocus()
            self.chatInteraction.loadingMessage.set(.single(true) |> delay(0.2, queue: .mainQueue()))
            self.run(.jump, pendingToast(loader.jump(to: .oldest, scroll: .up(true)), for: context.window).start(completed: { [weak self] in
                self?.chatInteraction.loadingMessage.set(.single(false))
            }))
        }

        chatInteraction.openFocusedMedia = { [weak self] timemark in
            guard let self, let id = self.openingFocusTarget?.messageId else { return }
            for row in self.loadedMessages {
                if let item = row as? ChatCompactMediaItem, let index = item.messages.firstIndex(where: { $0.id == id }) { return item.openMedia(at: index) }
            }
        }

        chatInteraction.toggleUnderMouseMessage = { [weak self] in
            if let event = Platform.current.input.currentEvent, let `self` = self {
                let row = self.genericView.history.row(atWindowPoint: event.locationInWindow)
                if row != -1 {
                    let item = self.genericView.history.item(at: row)
                    (item as? ChatHistoryMessageRow)?.toggleSelect()
                }
            }
        }

        chatInteraction.restartTopic = { [weak self] in
            guard case let .thread(data)? = self?.chatLocation else { return }
            context.sayIfRefused(context.engine.peers.setForumChannelTopicClosed(id: peerId, threadId: data.threadId, isClosed: false))
        }

        chatInteraction.replyToAnother = { [weak self] subject, reset in
            let message = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: subject.messageId)) |> deliverOnMainQueue

            _ = message.start(next: { message in
                let resetCurrent: () -> Void = {
                    guard reset else { return }
                    self?.chatInteraction.update { $0.updatedInterfaceState { $0.replyMessageId == subject ? $0.withUpdatedReplyMessageId(nil) : $0 } }
                }
                if let message = message?._asMessage() {
                    LoomScreens.present("share.modal", context: context, native: ["request": ShareRequest.reply(message, subject, reset: resetCurrent)])
                }
            })
        }

        chatInteraction.closeAfterPeek = { [weak self] peek in
            
            let showConfirm:()->Void = {
                LoomAppUI.ask(L.privateChannel.peekText, title: L.privateChannel.peekHeader, ok: L.privateChannel.peekOK, cancel: L.privateChannel.peekCancel, for: context.window) { answer in
                    if answer.ok {
                        self?.chatInteraction.joinChannel()
                    } else {
                        self?.navigationController?.back()
                    }
                }

            }
            
            let timeout = TimeInterval(peek) - context.serverNow
            if timeout > 0 {
                let signal = Signal<NoValue, NoError>.complete() |> delay(timeout, queue: .mainQueue())
                self?.run(.peek, signal.start(completed: showConfirm))
            } else {
                showConfirm()
            }
        }
    }
}
