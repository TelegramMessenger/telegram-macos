import Foundation
import TelegramCore
import HostedRows
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI

func topicShareLink(prefix: String, publicAddress: String?, groupId: Int64, threadId: Int64) -> String {
    PeerInfoRowPolicy.shareLink(prefix: prefix, address: publicAddress, peer: String(groupId), thread: String(threadId))
}

final class TopicInfoArguments<Context: AccountContextProtocol>: PeerInfoArguments<Context> {
    fileprivate(set) var threadData: MessageHistoryThreadData?

    override func updateEditable(_ editable: Bool, peerView: PeerView, controller: PeerInfoSession<Context>) -> Bool {
        if let data = threadData, let state = state as? TopicInfoState {
            pushLoomScreen("forum.topic", state: ["peer": .string(String(peerId.toInt64())), "threadId": .string(String(state.threadId)),
                "name": .string(data.info.title), "originalIcon": .string(data.info.icon.map(String.init) ?? ""),
                "originalColor": .int(Int(data.info.iconColor)), "hidden": .bool(data.isHidden)])
        }
        return false
    }

    func share() {
        let context = self.context
        let threadId = (state as! TopicInfoState).threadId
        let peerData = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue
        _ = peerData.start(next: { peer in
            guard let peer = peer?._asPeer() else { return }
            let link = topicShareLink(prefix: context.meUrlPrefix, publicAddress: peer.addressName, groupId: peer.id.id._internalGetInt64Value(), threadId: threadId)
            LoomScreens.present("share.modal", context: context, state: ["link": .string(link)])
        })
    }

    override func toggleNotifications(_ currentlyMuted: Bool) {
        toggleNotificationsDisposable.set(PeerMuteRules.toggle(context.engine, peerId: peerId, threadId: (state as! TopicInfoState).threadId).start())
        notice("muted", [.bool(!currentlyMuted)])
    }
}

struct TopicInfoState: PeerInfoState {
    let threadId: Int64
}

func topicInfoEntries<Context: AccountContextProtocol>(
    view: PeerView, threadData: MessageHistoryThreadData, threadPeer: EnginePeer?,
    arguments: PeerInfoArguments<Context>, mediaTabsData: PeerMediaTabsData
) -> [PeerInfoEntry] {
    guard let group = peerViewMainPeer(view), let arguments = arguments as? TopicInfoArguments<Context>,
          let state = arguments.state as? TopicInfoState else { return [] }
    arguments.threadData = threadData
    let link = topicShareLink(prefix: arguments.context.meUrlPrefix, publicAddress: group.addressName, groupId: group.id.id._internalGetInt64Value(), threadId: state.threadId)
    let plan = PeerInfoStructure.record("topicProfile", ["loaded": .bool(mediaTabsData.loaded && arguments.mediaController() != nil), "collections": .int(mediaTabsData.collections.count)], environment: LoomStrings.shared)
    return PeerInfoEntry.Content.entries(plan, arguments) { key, role in
        switch key {
        case "header": return .header(arguments, .init(view: view, matchesSingleMissingPeer: true), thread: threadData, threadId: state.threadId, threadPeer: threadPeer)
        case "shareLink":
            return .init([link]) { [arguments] entry, size in
                TextAndLabelItem(size, stableId: entry.stableId.hashValue, label: entry.title, copyMenuText: role["copy"]?.asString ?? "", text: link, context: arguments.context, viewType: entry.viewType, isTextSelectable: false, callback: { [weak arguments] in
                    arguments?.showShareLink(link)
                }, selectFullWord: true, _copyToClipboard: { [weak arguments] in arguments?.copy(link) })
            }
        case "media": return .media(arguments, mediaTabsData, visible: true)
        default: return nil
        }
    }
}
