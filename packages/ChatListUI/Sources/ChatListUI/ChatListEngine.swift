import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils

extension TelegramEngine {
    func chatListAccountPeer(_ id: PeerId) -> Signal<PeerEquatable?, NoError> {
        getPeerView(peerId: id, postbox: account.postbox) |> map { $0.map { PeerEquatable($0) } }
    }

    func protectingPreviews(of list: EngineChatList) -> Signal<EngineChatList, NoError> {
        let pictured = list.items.flatMap(\.messages).filter { $0.media.contains { $0 is TelegramMediaImage || $0 is TelegramMediaFile } }
        return copyProtectedChats(Set(pictured.map(\.id.peerId))) |> map { chats in
            chats.isEmpty ? list : EngineChatList(items: list.items.map { item in
                guard item.messages.contains(where: { chats.contains($0.id.peerId) }) else { return item }
                return item.withUpdatedCommunitySummary(messages: item.messages.map { message in
                    chats.contains(message.id.peerId) ? EngineMessage(message._asMessage().withUpdatedFlags(message.flags.union(.CopyProtected))) : message
                }, readCounters: item.readCounters)
            }, groupItems: list.groupItems, additionalItems: list.additionalItems, hasEarlier: list.hasEarlier, hasLater: list.hasLater, isLoading: list.isLoading)
        }
    }

    func chatListForum(_ id: PeerId) -> Signal<PeerListState.ForumData?, NoError> {
        account.postbox.peerView(id: id) |> map { view in
            guard let peer = peerViewMainPeer(view) as? TelegramChannel, peerIsChannelForum(peer) else { return nil }
            return .init(peer: peer, peerView: view, online: 0)
        }
    }

    func chatListConfiguration() -> Signal<AppConfiguration, NoError> {
        account.postbox.preferencesView(keys: [PreferencesKeys.appConfiguration]) |> map {
            $0.values[PreferencesKeys.appConfiguration]?.get(AppConfiguration.self) ?? AppConfiguration.defaultValue
        }
    }

    func chatListSessions() -> Signal<[NewSessionReview], NoError> {
        newSessionReviews(postbox: account.postbox)
    }

    func chatListBirthdays(_ birthdays: [PeerId: TelegramBirthday], dismissed: [String]) -> Signal<[UIChatListBirthday], NoError> {
        account.postbox.transaction { transaction in
            guard !dismissed.contains(ServerProvidedSuggestion.todayBirthdays.id) else { return [] }
            return birthdays.compactMap { id, birthday in
                transaction.getPeer(id).map { UIChatListBirthday(birthday: birthday, peer: .init($0)) }
            }
        }
    }

    func chatListActivities() -> Signal<PeerListState.InputActivities, NoError> {
        let postbox = account.postbox
        let previousPeerCache = Atomic<[PeerId: Peer]>(value: [:])
        let previousActivities = Atomic<PeerListState.InputActivities?>(value: nil)
        return account.allPeerInputActivities()
            |> mapToSignal { activitiesByPeerId -> Signal<[PeerActivitySpace: [PeerListState.InputActivities.Activity]], NoError> in
                var foundAllPeers = true
                var cachedResult: [PeerActivitySpace: [PeerListState.InputActivities.Activity]] = [:]
                previousPeerCache.with { dict -> Void in
                    for (chatPeerId, activities) in activitiesByPeerId {
                        var cachedChatResult: [PeerListState.InputActivities.Activity] = []
                        for (peerId, activity) in activities {
                            if let peer = dict[peerId] {
                                cachedChatResult.append(.init(peer, activity))
                            } else {
                                foundAllPeers = false
                                break
                            }
                            cachedResult[chatPeerId] = cachedChatResult
                        }
                    }
                }
                if foundAllPeers { return .single(cachedResult) }
                return postbox.transaction { transaction in
                    var result: [PeerActivitySpace: [PeerListState.InputActivities.Activity]] = [:]
                    var peerCache: [PeerId: Peer] = [:]
                    for (chatPeerId, activities) in activitiesByPeerId {
                        result[chatPeerId] = activities.compactMap { peerId, activity in
                            guard let peer = transaction.getPeer(peerId) else { return nil }
                            peerCache[peerId] = peer
                            return .init(peer, activity)
                        }
                    }
                    _ = previousPeerCache.swap(peerCache)
                    return result
                }
            }
            |> map { activities in
                previousActivities.modify { mergePeerListInputActivities(current: $0, next: activities) } ?? .init(activities: [:])
            }
    }
}
