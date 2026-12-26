import ChatCore
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import LockdownDialogs
import TelegramTheme
import ChatModeTypes
import ChatPermissions
import InputDataUI
import LoomCore

func peerMediaDeleteAdmins(_ subscribe: @escaping (@escaping (ChannelMemberListState) -> Void) -> Disposable) -> Signal<[RenderedChannelParticipant], NoError> {
    Signal { subscriber in
        subscribe { state in
            if case .loading = state.loadingState, state.list.isEmpty { return }
            subscriber.putNext(state.list)
            subscriber.putCompletion()
        }
    }
}

enum PeerMediaModeration: CaseIterable {
    case delete, ban, reportSpam, deleteAll

    static func members(_ deletion: MessageDeletion, admins: [RenderedChannelParticipant]) -> [PeerId] {
        deletion.members.filter { member in !admins.contains { $0.peer.id == member } }
    }

    static func choices(_ deletion: MessageDeletion) -> [Self] {
        allCases.filter { $0 != .ban || deletion.bansMembers }
    }

    func title(messages: Int, members: Int) -> String {
        switch self {
        case .delete: return messages == 1 ? L.supergroup.deleteRestrictionDeleteMessage : L.supergroup.deleteRestrictionDeleteMessageMulti
        case .ban: return members == 1 ? L.supergroup.deleteRestrictionBanUser : L.supergroup.deleteRestrictionBanUserMulti
        case .reportSpam: return L.supergroup.deleteRestrictionReportSpam
        case .deleteAll: return members == 1 ? L.supergroup.deleteRestrictionDeleteAllMessages : L.supergroup.deleteRestrictionDeleteAllMessagesMulti
        }
    }

    func run(_ context: any AccountContextProtocol, peerId: PeerId, messageIds: [MessageId], members: [PeerId]) -> [Signal<Void, NoError>] {
        switch self {
        case .delete: return [context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: .forEveryone)]
        case .ban:
            let rights = TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max)
            return members.map { context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: peerId, memberId: $0, bannedRights: rights) }
        case .reportSpam: return [context.engine.peers.reportPeerMessages(messageIds: messageIds, reason: .spam, message: "")]
        case .deleteAll: return members.map { context.engine.messages.clearAuthorHistory(peerId: peerId, memberId: $0) }
        }
    }
}

func peerMediaDeleteMessages(context: any AccountContextProtocol, peer: Peer, peerId: PeerId, interactions: ChatInteraction, messageIds: [MessageId], disposable: MetaDisposable) {
                let pendingWork = PeerInfoWork.current
                let admins = peerMediaDeleteAdmins { updated in
                    context.peerChannelMemberCategoriesContextsManager.admins(peerId: peerId, updated: updated).0
                }
                
                disposable.set(combineLatest(queue: .mainQueue(), context.engine.profileMessages(messageIds), admins).start( next:{ [weak interactions] messages, admins in
                    if let interactions = interactions {
                        if messages.isEmpty {
                            interactions.update { $0.withoutSelectionState() }
                            return
                        }

                        if !messageIds.contains(where: isExpandedSharedMediaMessageId), messages.allSatisfy({ canDeleteMessage($0, account: context.account, chatLocation: interactions.chatLocation, mode: .history) && !isRichSharedMediaItem($0) }) {
                            let deletion = MessageDeletion(messages, context: context)
                            let members = PeerMediaModeration.members(deletion, admins: admins)
                            if !members.isEmpty {
                                let choices = PeerMediaModeration.choices(deletion)
                                let options = choices.map { Value.record(["title": .string($0.title(messages: messages.count, members: members.count)), "editable": .bool(true)]) }
                                LoomScreens.present("input.options", context: context, state: ["promptTitle": .record(["text": .string(L.supergroup.deleteRestrictionTitle)]), "button": .record(["title": .string(L.modal.ok)]), "options": .list(options), "selection": .list(choices.map { .bool($0 == .delete) })]) { [weak interactions] value in
                                    guard let result = value.asList, result.count == choices.count else { return }
                                    confirmLockdownDestructiveAction(for: context.window, scope: .extended, title: L.supergroup.deleteRestrictionTitle, information: peer.compactDisplayTitle + "\n\n" + L.chat.confirmDeleteMessages1(messages.count), action: L.confirm.delete) { [weak interactions] confirmed in
                                        guard confirmed else { return }
                                        let signals = zip(choices, result).flatMap { $1 == .bool(true) ? $0.run(context, peerId: peer.id, messageIds: messageIds, members: members) : [] }
                                        _ = peerInfoWork(combineLatest(signals), work: pendingWork, window: context.window).start()
                                        interactions?.update { $0.withoutSelectionState() }
                                    }
                                }
                            } else {
                                confirmMessageDeletion(deletion.question(count: messages.count, in: peer), scope: .extended, for: context.window, type: deletion.type) { [weak interactions] type in
                                    _ = context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: type).start()
                                    interactions?.update { $0.withoutSelectionState() }
                                }
                            }
                        }
                    }
                }))
}
