import ChatCore
import SwiftSignalKit
import TelegramCore
import TelegramContext
import LockdownDialogs
import TelegramTheme
import ChatModeTypes
import ChatPermissions
import InputDataUI

func peerMediaDeleteMessages(context: any AccountContextProtocol, peer: EnginePeer, interactions: ChatInteraction, messageIds: [EngineMessage.Id], disposable: MetaDisposable) {
                disposable.set((context.engine.data.get(EngineDataList(messageIds.map(TelegramEngine.EngineData.Item.Messages.Message.init(id:)))) |> deliverOnMainQueue).start(next: { [weak interactions] found in
                    let messages = found.compactMap { $0?._asMessage() }
                    if let interactions = interactions {
                        if messages.isEmpty {
                            interactions.update { $0.withoutSelectionState() }
                            return
                        }

                        if !messageIds.contains(where: isExpandedSharedMediaMessageId), messages.allSatisfy({ canDeleteMessage($0, account: context.account, chatLocation: interactions.chatLocation, mode: .history) && !isRichSharedMediaItem($0) }) {
                            let deletion = MessageDeletion(messages, context: context)
                            if !deletion.members.isEmpty {
                                _ = AppActions.perform(.moderateGroupMessages, context, (messages, context.window, { [weak interactions] in
                                    interactions?.update { $0.withoutSelectionState() }
                                }))
                            } else {
                                confirmMessageDeletion(deletion.question(count: messages.count, in: peer._asPeer()), scope: .extended, for: context.window, type: deletion.type) { [weak interactions] type in
                                    _ = context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: type).start()
                                    interactions?.update { $0.withoutSelectionState() }
                                }
                            }
                        }
                    }
                }))
}
