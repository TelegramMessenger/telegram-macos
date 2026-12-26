import InputDataUI
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

final class DiscussionPage: LoomBoundLibrary, LoomPageBackend {
    init?(_: LoomScreenArguments) {}

    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let engine = backend.engine, visibility = backend.hooks.visibility, updates: AppDataSignal
        switch read.fields {
        case .discussionCandidates:
            let groups = engine.peers.availableGroupsForChannelDiscussion() |> `catch` { _ -> Signal<[EnginePeer], NoError> in .single([]) }
            updates = combineLatest(groups, visibility) |> map { groups, visibility in
                let peers = groups.map { $0._asPeer() }.filter { visibility.isVisible($0.id) }
                return LoomAppDataUpdate(.list(peers.map { .peerKey($0.id) }), native: peers)
            }
        case let .discussionLink(key):
            guard let id = backend.peerId(key) else { return nil }
            updates = backend.visible(id, combineLatest(engine.account.postbox.peerView(id: id), visibility) |> map { view, visibility in
                let main = peerViewMainPeer(view) as? TelegramChannel
                let linked = (view.cachedData as? CachedChannelData)?.linkedDiscussionPeerId.peerId.flatMap { visibility.isVisible($0) ? view.peers[$0] : nil }, channel = linked as? TelegramChannel
                return LoomAppDataUpdate(["id": .string(linked.map { String($0.id.toInt64()) } ?? ""), "channel": .bool(channel?.isChannel == true),
                                          "mainCanPin": .bool(main?.hasPermission(.pinMessages) == true), "linkedCanPin": .bool(channel?.hasPermission(.pinMessages) == true)], native: linked.map { [$0] })
            } |> distinctUntilChanged(isEqual: { $0.value == $1.value }))
        default: return nil
        }
        return (updates |> deliverOnMainQueue).start(next: emit).dispose
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .setDiscussionLink(key, groupKey, makesHistoryVisible) = write.fields, let channel = backend.peerId(key) else { return false }
        let peers = backend.engine.peers, group = backend.peerId(groupKey), signal: Signal<Bool, Value>
        func failure(_ reason: Value, _ group: PeerId?) -> Value { ["reason": reason, "group": .string(group.map { String($0.toInt64()) } ?? "")] }
        func link(_ group: PeerId?) -> Signal<Bool, Value> {
            peers.updateGroupDiscussionForChannel(channelId: channel, groupId: group) |> mapError { error in
                switch error {
                case .groupHistoryIsCurrentlyPrivate: return failure("privateHistory", group)
                case .hasNotPermissions: return failure("noPermission", group)
                default: return failure("error", group)
                }
            }
        }
        if let group, group.namespace == Namespaces.Peer.CloudGroup {
            signal = peers.convertGroupToSupergroup(peerId: group) |> mapError { failure($0 == .tooManyChannels ? "channelLimit" : "error", group) } |> mapToSignal(link)
        } else if makesHistoryVisible, let group {
            signal = peers.updateChannelHistoryAvailabilitySettingsInteractively(peerId: group, historyAvailableForNewMembers: true)
                |> mapError { failure($0 == .hasNotPermissions ? "noPermission" : "error", group) } |> mapToSignal { _ in link(group) }
        } else {
            signal = link(group)
        }
        backend.whenVisible(channel, otherwise: { call.fail("hidden") }) {
            backend.whenVisible(group ?? channel, otherwise: { call.fail(failure("error", nil)) }) { call.complete(signal, value: Value.bool, error: { $0 }) }
        }
        return true
    }
}
