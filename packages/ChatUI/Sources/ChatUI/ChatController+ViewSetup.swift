import Cocoa
import TelegramCore
import SwiftSignalKit
import ChatHistoryModel
import ChatModeTypes
import InputView

extension ChatController {
    func configureChatView() {
        genericView.inputView.sendButton.setAIRewriteAvailable(alwaysUseAISettings?.mode != nil)

        genericView.onForumSidebarToggle = { [weak self] open in
            guard let self else { return }
            ChatUIHooks.shared.updateForumSidebarPane?(self.context, self, self.forumSidebarController, open)
        }

        chatInteraction.canAnimateUpdates = { [weak self] in
            return self?.genericView.window != nil
        }

        self.ableToNextController = { [weak self] controller, f in
            let proceed = { f(controller, true) }
            guard let self else {
                proceed()
                return
            }
            if self.confirmDiscardRecordingIfNeeded(confirmed: proceed) {
                proceed()
            }
        }

        if let contents = mode.customChatContents {
            presentationDisposable.add((contents.kindUpdated |> deliverOnMainQueue).start(next: { [weak self] in
                guard let self else {
                    return
                }
                self.genericView.bubblesView.updatePresentation(self.chatInteraction.presentation, force: true)
                self.genericView.inputView.updatePlaceholder()
            }))
            var shownSetupNote: String?
            presentationDisposable.add((contents.setupPanel |> deliverOnMainQueue).start(next: { [weak self] panel in
                guard let self else {
                    return
                }
                self.genericView.inputView.setCustomSetupPanel(panel, animated: true)
                let note = panel.map { $0.title + "\n" + $0.text }
                if note != shownSetupNote {
                    shownSetupNote = note
                    self.updateHistoryEmptyItem()
                }
            }))
        }

        if let contents = mode.customChatContents as? HashtagSearchGlobalChatContents, let hashtag = contents.kind.hashtag {
            contents.hashtagSearchResultsUpdate = { [weak self] result in
                self?.searchState.set(.init(hashtag, result.0.messages))
            }
        }

        if let contents = mode.customChatContents {
            actionChipsDisposable.set((contents.actionChips |> deliverOnMainQueue).start(next: { [weak self] chips in
                self?.genericView.setActionChips(chips)
            }))
            contents.setReplyAccess(current: { [weak self] in
                return self?.chatInteraction.presentation.interfaceState.replyMessageId?.messageId
            }, clear: { [weak self] in
                self?.chatInteraction.setupReplyMessage(nil, nil)
            })
            presentationDisposable.add((contents.headerAvatarBadge |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] count in
                self?.genericView.bubblesView.setAvatarBadge(count)
            }))
            presentationDisposable.add((contents.replyRequest |> deliverOnMainQueue).start(next: { [weak self] id in
                guard let self, let id else {
                    return
                }
                contents.replyRequestHandled()
                let subject = EngineMessageReplySubject(messageId: id, quote: nil, innerSubject: nil)
                _ = (contents.messagesAtIds([id], album: false) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] messages in
                    self?.chatInteraction.setupReplyMessage(messages.first, subject)
                })
            }))
            presentationDisposable.add((contents.inputTextRequest |> deliverOnMainQueue).start(next: { [weak self] text in
                guard let self, let text else {
                    return
                }
                contents.inputTextRequestHandled()
                let length = (text as NSString).length
                self.chatInteraction.update({ $0.withUpdatedEffectiveInputState(ChatTextInputState(inputText: text, selectionRange: length ..< length, attributes: [])) })
                _ = self.context.window.makeFirstResponder(self.firstResponder())
            }))
        }

        genericView.inputHeightChanged = { [weak self] rawInputHeight in
            guard let self else { return }
            let bottomInset = self.genericView.bottomInset(forInputHeight: rawInputHeight)
            let previous = self.chatInteraction.bottomInset.swap(bottomInset)
            self.genericView.loomHistoryList?.floatingAvatars.setBottomInset(bottomInset, animated: self.genericView.window != nil)
            if previous == bottomInset {
                return
            }
            let table = self.genericView.history
            if let readingSpace = self.readingSpace {
                readingSpace.perform {
                    if readingSpace.isActive, let target = readingSpace.required() {
                        readingSpace.adopt(target)
                    }
                    if let item = table.item(stableId: ChatHistoryEntryId.bottom), let index = table.index(of: item) {
                        table.noteHeightOfRow(index, false)
                    }
                }
                return
            }
            self.draftLift?.insetChanged(by: bottomInset - previous)
            guard let item = table.item(stableId: ChatHistoryEntryId.bottom),
                  let index = table.index(of: item) else {
                return
            }

            if item.view != nil || (self.genericView.loomHistoryList != nil && table.historyRowIsRealized(index)) {
                table.noteHeightOfRowWithVerticalAnimation(index)
            } else {
                CATransaction.begin()
                let visibleItems = table.visibleItems()
                table.noteHeightOfRow(index, false)
                table.saveScrollState(visibleItems)
                CATransaction.commit()
            }

        }

        genericView.bubblesView.backHandler = { [weak self] in
            if self?.mode == .preview, (self?.navigationController?.stackCount ?? 0) <= 1 {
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
            self?.changeState()
        }

        genericView.bubblesView.menuContextMenu = { [weak self] in
            return self?.buildChatActionsMenu()
        }

        keepShortcutDisposable.set(context.engine.accountData.keepShortcutMessageListUpdated().start())

        sizeValue.set(frame.size)

        var previousPresentation = chatInteraction.presentation

        presentationUpdatesDisposable.set((chatInteraction.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] update in
            let previous = previousPresentation
            previousPresentation = update.value
            guard let self, previous !== update.value else { return }
            self.applyPresentation(update.value, previous: previous, animated: update.animated && self.didSetReady)
        }))

        genericView.inputContextHelper.didScroll = { [weak self] in
            self?.genericView.updateTextInputSuggestions([], range: NSMakeRange(0, 0), animated: true)
        }

        genericView.history.addScroll(listener: emojiEffects.scrollUpdater)

        self.genericView.history.addScroll(listener: .init(dispatchWhenVisibleRangeUpdated: true, { [weak self] position in
            guard let `self` = self else {
                return
            }
            self.updateVisibleRange(position.visibleRows)
            
        }))
    }
}
