import InputDataUI
import HostedRows
import LoomAppKit
import TelegramCore
import SwiftSignalKit
import ChatHistoryModel
import TelegramTheme

extension ChatController {
    func installPollsActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.revealFactCheck = { [weak self] messageId in
            self?.mutateState { current in
                current.factCheck.formSymmetricDifference([messageId])
            }
        }

        chatInteraction.togglePollSolution = { [weak self] messageId in
            self?.mutateState { current in
                current.solutionRevealed.formSymmetricDifference([messageId])
            }
        }

        chatInteraction.vote = { [weak self] messageId, opaqueIdentifiers, submit in
            guard let `self` = self else {return}
            
            self.mutateState { state in
                state.pollAnswers[messageId] = ChatPollStateData(identifiers: opaqueIdentifiers, isLoading: submit && !opaqueIdentifiers.isEmpty)
            }
            
            if submit {
                let request = context.engine.messages.requestMessageSelectPollOption(messageId: messageId, opaqueIdentifiers: opaqueIdentifiers) |> deliverOnMainQueue
                guard let signal = opaqueIdentifiers.isEmpty ? self.chatInteraction.messageWait(request, on: messageId) : request else { return }
                
                self.selectMessagePollOptionDisposables.set(signal.start(next: { [weak self] poll in
                    if let poll = poll {
                        self?.mutateState { state in
                            state.pollAnswers.removeValue(forKey: messageId)
                        }
                        var once: Bool = true
                        self?.afterNextTransaction = { [weak self] in
                            if let tableView = self?.genericView.history, once {
                                tableView.enumerateItems(with: { item -> Bool in
                                    if let item = item as? ChatHistoryMessageRow, let message = item.message, message.id == messageId, let `self` = self {
                                        
                                        let entry = item.entry.withUpdatedMessageMedia(poll)
                                        guard let size = self.page?.atomicSize.with({ $0 }) else { return false }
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
                    case .generic, .restrictedToSubscribers:
                        let message = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
                        _ = (message |> deliverOnMainQueue).start(next: { result in
                            if let message = result?._asMessage(), let poll = message.anyMedia as? TelegramMediaPoll,
                               let text = pollVoteRestrictionText(poll: poll, chatPeer: message.peers[message.id.peerId]) {
                                LoomAppUI.toast(text, for: context.window)
                            } else {
                                LoomAppUI.info(L.unscoped.unknownError, for: context.window)
                            }
                        })
                    }
                    self?.mutateState { state in
                        state.pollAnswers.removeValue(forKey: messageId)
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
