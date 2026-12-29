import ChatModeTypes
import SwiftSignalKit
import TelegramCore
import TelegramUtils

extension TelegramEngine {
    func chatListAccountPeer(_ id: EnginePeer.Id) -> Signal<EnginePeer?, NoError> {
        data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id))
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

    func chatListForum(_ id: EnginePeer.Id) -> Signal<PeerListState.ForumData?, NoError> {
        data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id), TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: id), TelegramEngine.EngineData.Item.Peer.GroupCallDescription(id: id), TelegramEngine.EngineData.Item.Peer.CallJoinAsPeerId(id: id)) |> map { peer, count, call, callJoinPeerId in
            guard case let .channel(channel) = peer, peerIsChannelForum(channel) else { return nil }
            let activeCall = call.map { CachedChannelData.ActiveCall(id: $0.id, accessHash: $0.accessHash, title: $0.title, scheduleTimestamp: $0.scheduleTimestamp, subscribedToScheduled: $0.subscribedToScheduled, isStream: $0.isStream) }
            return .init(peer: channel, memberCount: count.map(Int32.init(clamping:)), activeCall: activeCall, callJoinPeerId: callJoinPeerId, online: 0)
        }
    }

    func chatListConfiguration() -> Signal<AppConfiguration, NoError> {
        data.subscribe(TelegramEngine.EngineData.Item.Configuration.App())
    }

    func chatListBirthdays(_ birthdays: [EnginePeer.Id: TelegramBirthday], dismissed: [String]) -> Signal<[UIChatListBirthday], NoError> {
        guard !dismissed.contains(ServerProvidedSuggestion.todayBirthdays.id) else { return .single([]) }
        return data.get(EngineDataMap(birthdays.keys.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> map { peers in
            birthdays.compactMap { id, birthday in
                (peers[id] ?? nil).map { UIChatListBirthday(birthday: birthday, peer: $0) }
            }
        }
    }

    func chatListActivities() -> Signal<PeerListState.InputActivities, NoError> {
        let data = data
        let previousPeerCache = Atomic<[EnginePeer.Id: EnginePeer]>(value: [:])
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
                return data.get(EngineDataMap(Set(activitiesByPeerId.values.joined().map(\.0)).map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> map { peers in
                    var result: [PeerActivitySpace: [PeerListState.InputActivities.Activity]] = [:]
                    var peerCache: [EnginePeer.Id: EnginePeer] = [:]
                    for (chatPeerId, activities) in activitiesByPeerId {
                        result[chatPeerId] = activities.compactMap { peerId, activity in
                            guard let peer = peers[peerId] ?? nil else { return nil }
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
