import Cocoa
import ChatPermissions
import TGUIKit
import TelegramCore
import SwiftSignalKit
import ChatModeTypes
import InputDataUI

extension ChatController {
    func installHistoryInteractions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let mode = self.mode
        chatInteraction.updateFrame = { [weak self] frame, transition in
//            self?.reactionManager?.updateLayout(size: frame.size, transition: transition)
            self?.genericView.loomHistoryList?.floatingAvatars.invalidate(animated: transition.isAnimated)
        }

        chatInteraction.setupReplyMessage = { [weak self] message, subject in
            guard let `self` = self else { return }
            
            switch self.mode {
            case .scheduled, .pinned, .preview:
                return
            default:
                break
            }
            
            if let peer = self.chatInteraction.presentation.mainPeer {
                let threadInfo = self.chatInteraction.presentation.threadInfo
                let composerIsOpen = self.chatInteraction.presentation.textRestriction != nil && self.chatInteraction.presentation.state == .normal
                if let subject = subject, !composerIsOpen, !peer.canSendMessage(self.mode.isThreadMode, threadData: threadInfo, cachedData: self.chatInteraction.presentation.cachedData) {
                    self.chatInteraction.replyToAnother(subject, false)
                    return
                }
            }
            
            
            self.chatInteraction.focusInputField()
            self.replyMessageDisposable.set(nil)
            let replyMessage = message.flatMap { $0.id == subject?.messageId ? $0 : nil }
            self.chatInteraction.update({ current in
                var current = current.updatedInterfaceState({ $0.withUpdatedReplyMessageId(subject).withUpdatedReplyMessage(replyMessage) })
                if subject?.messageId == current.keyboardButtonsMessage?.replyAttribute?.messageId {
                    current = current.updatedInterfaceState({ $0.withUpdatedDismissedForceReplyId(subject?.messageId) })
                }
                return current
            })
            guard let subject, replyMessage == nil else { return }
            self.replyMessageDisposable.set((self.chatInteraction.interactionContext.account.postbox.messageAtId(subject.messageId) |> deliverOnMainQueue).start(next: { [weak self] message in
                self?.chatInteraction.update({ current in
                    guard current.interfaceState.replyMessageId == subject else { return current }
                    return current.updatedInterfaceState({ $0.withUpdatedReplyMessage(message) })
                })
            }))
            
            
        }

        installRecordingActions()

        if #available(macOS 10.15, *) {
            chatInteraction.walletTransferAnimation = ChatWalletTransferAnimation(chatInteraction: chatInteraction, tableView: genericView.history)
        }

        chatInteraction.voiceSendFlight = ChatVoiceSendFlight(tableView: genericView.history)

        chatInteraction.voiceTranscription = ChatVoiceTranscription(chatInteraction: chatInteraction, host: genericView)

        self.textSendFlight = ChatTextSendFlight(view: genericView)

        self.textSendFlight?.active = chatInteraction.sendFlightActive

        genericView.launchChipFlight = { [weak self] source in
            self?.textSendFlight?.launchChip(source)
        }

        if ChatHistoryPositionBridge.isEnabled, let model = genericView.history as? ChatLoomHistoryModel {
            model.positionBridge.onLoadWindow = { [weak self] target in
                self?.loadPositionWindow(target) ?? false
            }
            if mode.customChatContents?.kind.isAIAssistant == true {
                model.instantRowGeometry = true
                model.liftsSentPrompts = true
                model.promptRole = { item in
                    guard let item = item as? ChatHistoryMessageRow, let message = item.message else {
                        return .other
                    }
                    if !message.flags.contains(.Incoming), abs(Int32(Date().timeIntervalSince1970) - message.timestamp) < 120 {
                        return .prompt
                    }
                    return .message
                }
            } else if mode.customChatContents == nil, mode == .history || (mode.threadMode != nil && !mode.isSavedMessagesThread) {
                model.promptRole = { item in
                    guard let item = item as? ChatHistoryMessageRow, let message = item.message else {
                        return .other
                    }
                    if message.attributes.contains(where: { ($0 as? TypingDraftMessageAttribute)?.isStopped == false }) {
                        return .liveDraft
                    }
                    if !message.flags.contains(.Incoming), message.id.namespace == Namespaces.Message.Cloud {
                        return .prompt
                    }
                    return .message
                }
            }
        }

        if !ChatHistoryPositionBridge.isEnabled, mode.customChatContents?.kind.isAIAssistant == true, let readingSurface = genericView.readingSurface {
            let readingValue = chatInteraction.readingSpace
            let bottomInset = chatInteraction.bottomInset
            let readingSpace = ChatReadingSpace(surface: readingSurface, spacerId: AnyHashable(ChatHistoryEntryId.bottom), base: {
                return bottomInset.with { $0 }
            }, apply: { value in
                _ = readingValue.swap(value)
            })
            self.readingSpace = readingSpace
            readingSpace.onSettle = { [weak self] in
                self?.textSendFlight?.sync()
                self?.chatInteraction.voiceSendFlight?.sync()
                self?.followBubbleGradients()
            }
            self.textSendFlight?.readingSpace = readingSpace
            self.textSendFlight?.matchesSentMessages = true
            self.textSendFlight?.onLand = { [weak self] in
                self?.followBubbleGradients()
                self?.readingSpace?.scheduleRepair()
            }
            chatInteraction.voiceSendFlight?.readingSpace = readingSpace
            chatInteraction.voiceSendFlight?.matchesSentMessages = true
            if !ChatController.debugLegacyMotion, let loomHistory = genericView.loomHistoryList {
                let model = loomHistory.model
                model.afterSetupItem = { [weak self] view, _ in
                    self?.readingSpace?.attach(view)
                }
                model.instantRowGeometry = true
                model.keepsOverscroll = { [weak model] in
                    return model?.liveScrolling == true
                }
                model.changeCoordinator = { [weak readingSpace] change in
                    if let readingSpace {
                        readingSpace.perform(change)
                    } else {
                        change()
                    }
                }
                let onItems = model.onItems
                model.onItems = { [weak self] items in
                    onItems?(items)
                    self?.readingSpace?.attachRealized()
                }
            }
            genericView.onBoundsChange = { [weak self] in
                self?.textSendFlight?.sync(glide: false)
                self?.chatInteraction.voiceSendFlight?.sync(glide: false)
            }
            genericView.history.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
                self?.readingSpace?.attachRealized()
                self?.textSendFlight?.sync(glide: false)
                self?.chatInteraction.voiceSendFlight?.sync(glide: false)
                self?.followBubbleGradients()
            }))
            genericView.didLeaveWindow = { [weak self] in
                self?.resetReadingSpace()
            }
        } else if !ChatHistoryPositionBridge.isEnabled, mode.customChatContents == nil, mode == .history || (mode.threadMode != nil && !mode.isSavedMessagesThread) {
            let bottomInset = chatInteraction.bottomInset
            let liftValue = chatInteraction.readingSpace
            self.draftLift = ChatDraftLift(table: genericView.history, spacerId: AnyHashable(ChatHistoryEntryId.bottom), base: {
                return bottomInset.with { $0 }
            }, apply: { value in
                _ = liftValue.swap(value)
            }, classify: { item in
                guard let item = item as? ChatHistoryMessageRow, let message = item.message else {
                    return .other
                }
                if message.attributes.contains(where: { ($0 as? TypingDraftMessageAttribute)?.isStopped == false }) {
                    return .liveDraft
                }
                if !message.flags.contains(.Incoming), message.id.namespace == Namespaces.Message.Cloud {
                    return .prompt
                }
                return .message
            }, setAnchor: { item, anchor in
                (item as? ChatHistoryMessageRow)?.draftLiftAnchor = anchor
            })
            genericView.onContentInsetsChange = { [weak self] in
                self?.draftLift?.update()
            }
            let table = genericView.history
            table.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self, weak table] _ in
                guard let self, let draftLift = self.draftLift, draftLift.space > 0, let table else {
                    return
                }
                let byUser: Bool
                if let event = NSApp.currentEvent {
                    byUser = table.liveScrolling || event.type == .scrollWheel || event.type == .leftMouseDragged || event.type == .keyDown
                } else {
                    byUser = table.liveScrolling
                }
                draftLift.scrolled(byUser: byUser)
            }))
            let endedLiveScrolling = table.scrollDidEndLiveScrolling
            table.scrollDidEndLiveScrolling = { [weak self] in
                endedLiveScrolling?()
                self?.draftLift?.scrollEnded()
            }
        }

        chatInteraction.mediaSendFlight = ChatMediaSendFlight(view: genericView, canLaunch: { [weak self] in
            guard let self, !self.isCaptureProtected else {
                return false
            }
            switch self.mode {
            case .history, .thread:
                return self.historyState.isDownOfHistory
            default:
                return false
            }
        })

        genericView.history.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
            self?.chatInteraction.mediaSendFlight?.historyDidScroll()
        }))

        chatInteraction.reportMessages = { [weak self] value, ids in
            LoomScreens.open("report.details", context: context, state: ["comment": .string(value.comment)], presentation: .modal, onResult: { [weak self] result in
                guard let comment = result.asString else { return }
                _ = showModalProgress(signal: context.engine.peers.reportPeerMessages(messageIds: ids, reason: value.reason, message: comment), for: context.window).start(completed: { [weak self] in
                    showModalText(for: context.window, text: L.peerInfo.channelReported)
                    self?.changeState()
                })
            })
        }

        installForwardingActions()
    }
}
