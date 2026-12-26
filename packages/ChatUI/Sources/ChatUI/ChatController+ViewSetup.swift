import Foundation
import TelegramCore
import SwiftSignalKit
import ChatHistoryModel
import InputView

extension ChatController {
    func configureChatView() {
        genericView.inputView.sendButton.setAIRewriteAvailable(alwaysUseAISettings?.mode != nil)

        genericView.onForumSidebarToggle = { [weak self] open in
            guard let self else { return }
            if let page = self.page { self.context.bindings.panes?.setTopics(owner: page, page: self.forumSidebarController, open: open) }
        }

        chatInteraction.canAnimateUpdates = { [weak self] in
            return self?.genericView.view.window != nil
        }

        page?.ableToNextController = { [weak self] controller, f in
            let proceed = { f(controller, true) }
            guard let self else {
                proceed()
                return
            }
            if self.confirmDiscardRecordingIfNeeded(confirmed: proceed) {
                proceed()
            }
        }

        if let contents = mode.customChatContents as? HashtagSearchGlobalChatContents, let hashtag = contents.kind.hashtag {
            contents.hashtagSearchResultsUpdate = { [weak self] result in
                self?.searchState.set(.init(hashtag, result.0.messages))
            }
        }

        if let contents = mode.customChatContents {
            show(contents.kindUpdated) { chat, _ in
                chat.genericView.bubblesView.updatePresentation(chat.chatInteraction.presentation, force: true)
                chat.genericView.inputView.updatePlaceholder()
            }
            show(contents.setupPanel) { chat, panel in
                chat.genericView.inputView.setCustomSetupPanel(panel, animated: true)
                chat.page?.handle("setupPanelChanged", [panel.map { .string($0.title) } ?? .null, panel.map { .string($0.text) } ?? .null])
            }
            show(contents.actionChips) { $0.genericView.setActionChips($1) }
            show(contents.headerAvatarBadge |> distinctUntilChanged) { $0.genericView.bubblesView.setAvatarBadge($1) }
            contents.setReplyAccess(current: { [weak self] in
                return self?.chatInteraction.presentation.interfaceState.replyMessageId?.messageId
            }, clear: { [weak self] in
                self?.chatInteraction.setupReplyMessage(nil, nil)
            })
            show(contents.replyRequest) { chat, id in
                guard let id else { return }
                contents.replyRequestHandled()
                _ = (contents.messagesAtIds([id], album: false) |> take(1) |> deliverOnMainQueue).start(next: { [weak chat] messages in
                    chat?.chatInteraction.setupReplyMessage(messages.first, EngineMessageReplySubject(messageId: id, quote: nil, innerSubject: nil))
                })
            }
            show(contents.inputTextRequest) { chat, text in
                guard let text else { return }
                contents.inputTextRequestHandled()
                chat.chatInteraction.update { $0.withUpdatedEffectiveInputState(ChatTextInputState(inputText: text)) }
                _ = chat.context.window.makeFirstResponder(chat.firstResponder())
            }
        }

        genericView.bubblesView.backHandler = { [weak self] in
            if self?.mode == .preview, (self?.navigationController?.stack.count ?? 0) <= 1 {
                self?.navigationController?.modal?.close()
            } else {
                self?.navigationController?.back()
            }
        }

        genericView.bubblesView.avatarHandler = { [weak self] in
            self?.openPhotoFromHeader()
        }

        genericView.bubblesView.avatarAccessibilityActionName = { [weak self] in
            return self?.headerPhotoAccessibilityActionName
        }

        genericView.bubblesView.titleHandler = { [weak self] in
            self?.openPeerInfoFromHeader()
        }

        genericView.bubblesView.searchHandler = { [weak self] in
            self?.chatInteraction.update { current in
                current.updatedSearchMode(.init(inSearch: !current.searchMode.inSearch))
            }
        }

        genericView.bubblesView.callHandler = { [weak self] in
            guard let self else { return }
            if let groupCall = self.chatInteraction.presentation.groupCall {
                self.chatInteraction.joinGroupCall(groupCall.activeCall, groupCall.joinHash)
            } else {
                self.chatInteraction.call()
            }
        }

        genericView.bubblesView.doneHandler = { [weak self] in
            self?.toggleSelection()
        }

        genericView.bubblesView.menuContextMenu = { [weak self] in
            return self?.buildChatActionsMenu()
        }

        presentationDisposable.add(context.engine.accountData.keepShortcutMessageListUpdated().start())

        genericView.inputContextHelper.didScroll = { [weak self] in
            self?.genericView.updateTextInputSuggestions([], range: NSMakeRange(0, 0), animated: true)
        }

        genericView.history.addScroll(listener: emojiEffects.scrollUpdater)

        genericView.history.addScroll(listener: .init(dispatchWhenVisibleRangeUpdated: true, { [weak self] in self?.updateVisibleRange($0.visibleRows) }))
    }
}
