import HostedRows
import TGUIKit
import TelegramCore
import SwiftSignalKit
import AlertsUI
import ChatHistoryModel
import TelegramTheme

extension ChatController {
    func installPollsActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.revealFactCheck = { [weak self] messageId in
            self?.updateState { current in
                var current = current
                if current.factCheck.contains(messageId) {
                    current.factCheck.remove(messageId)
                } else {
                    current.factCheck.insert(messageId)
                }
                return current
            }
        }

        chatInteraction.togglePollSolution = { [weak self] messageId in
            self?.updateState { current in
                var current = current
                if current.solutionRevealed.contains(messageId) {
                    current.solutionRevealed.remove(messageId)
                } else {
                    current.solutionRevealed.insert(messageId)
                }
                return current
            }
        }

        chatInteraction.vote = { [weak self] messageId, opaqueIdentifiers, submit in
            guard let `self` = self else {return}
            
            self.updateState { state in
                var state = state
                var data = state.pollAnswers
                data[messageId] = ChatPollStateData(identifiers: opaqueIdentifiers, isLoading: submit && !opaqueIdentifiers.isEmpty)
                state.pollAnswers = data
                return state
            }
            
            let signal:Signal<TelegramMediaPoll?, RequestMessageSelectPollOptionError>

            if submit {
                if opaqueIdentifiers.isEmpty {
                    signal = showModalProgress(signal: (context.engine.messages.requestMessageSelectPollOption(messageId: messageId, opaqueIdentifiers: []) |> deliverOnMainQueue), for: context.window)
                } else {
                    signal = (context.engine.messages.requestMessageSelectPollOption(messageId: messageId, opaqueIdentifiers: opaqueIdentifiers) |> deliverOnMainQueue)
                }
                
                self.selectMessagePollOptionDisposables.set(signal.start(next: { [weak self] poll in
                    if let poll = poll {
                        self?.updateState { state in
                            var state = state
                            var data = state.pollAnswers
                            data.removeValue(forKey: messageId)
                            state.pollAnswers = data
                            return state
                        }
                        var once: Bool = true
                        self?.afterNextTransaction = { [weak self] in
                            if let tableView = self?.genericView.history, once {
                                tableView.enumerateItems(with: { item -> Bool in
                                    if let item = item as? ChatHistoryMessageRow, let message = item.message, message.id == messageId, let `self` = self {
                                        
                                        let entry = item.entry.withUpdatedMessageMedia(poll)
                                        let size = self.atomicSize.with { $0 }
                                        let updatedItem: HostedRowItem = ChatLoomHistoryItems.item(size, entry: entry, interaction: self.chatInteraction, presentation: theme, channelCommentButton: item.historyChannelCommentButton)

                                        _ = updatedItem.makeSize(size.width, oldWidth: 0)

                                        tableView.merge(with: .init(deleted: [], inserted: [], updated: [(item.index, updatedItem)], animated: true))
                                        
                                        delay(0.25, closure: { [weak self] in
                                            if let location = self?._locationValue.with({$0}) {
                                                self?.setLocation(location)
                                            }
                                        })
                                        
                                        if let message = entry.message {
                                            ChatPollVoteFeedback.give(message, interaction: self.chatInteraction)
                                        }
                                        return false
                                    }
                                    return true
                                })
                                once = false
                            }
                        }
                        
                        if opaqueIdentifiers.isEmpty {
                            self?.afterNextTransaction?()
                        }
                    }

                }, error: { [weak self] error in
                    switch error {
                    case .generic:
                        let restrictionSignal = context.account.postbox.transaction { transaction -> String? in
                            guard let message = transaction.getMessage(messageId) else {
                                return nil
                            }
                            guard let poll = message.anyMedia as? TelegramMediaPoll else {
                                return nil
                            }
                            return pollVoteRestrictionText(poll: poll, chatPeer: message.peers[message.id.peerId])
                        } |> deliverOnMainQueue
                        _ = restrictionSignal.start(next: { text in
                            if let text {
                                showModalText(for: context.window, text: text)
                            } else {
                                alert(for: context.window, info: L.unscoped.unknownError)
                            }
                        })
                    case .restrictedToSubscribers:
                        let restrictionSignal = context.account.postbox.transaction { transaction -> String? in
                            guard let message = transaction.getMessage(messageId) else {
                                return nil
                            }
                            guard let poll = message.anyMedia as? TelegramMediaPoll else {
                                return nil
                            }
                            return pollVoteRestrictionText(poll: poll, chatPeer: message.peers[message.id.peerId])
                        } |> deliverOnMainQueue
                        _ = restrictionSignal.start(next: { text in
                            if let text {
                                showModalText(for: context.window, text: text)
                            } else {
                                alert(for: context.window, info: L.unscoped.unknownError)
                            }
                        })
                    }
                    self?.updateState { state in
                        var state = state
                        var data = state.pollAnswers
                        data.removeValue(forKey: messageId)
                        state.pollAnswers = data
                        return state
                    }

                }), forKey: messageId)
            }
            
        }

        chatInteraction.closePoll = { [weak self] messageId in
            guard let `self` = self else {return}
            self.selectMessagePollOptionDisposables.set(context.engine.messages.requestClosePoll(messageId: messageId).start(), forKey: messageId)
        }

        chatInteraction.addPollOption = { [weak self] messageId, pollOption in
            guard let `self` = self else { return }
            self.selectMessagePollOptionDisposables.set(context.engine.messages.addPollOption(messageId: messageId, text: pollOption.text, entities: pollOption.entities, mediaReference: pollOption.media.flatMap( { AnyMediaReference.standalone(media:$0) })).start(), forKey: messageId)
        }

        chatInteraction.deletePollOption = { [weak self] messageId, opaqueIdentifier in
            guard let `self` = self else { return }
            self.selectMessagePollOptionDisposables.set(context.engine.messages.deletePollOption(messageId: messageId, opaqueIdentifier: opaqueIdentifier).start(), forKey: messageId)
        }
    }
}
