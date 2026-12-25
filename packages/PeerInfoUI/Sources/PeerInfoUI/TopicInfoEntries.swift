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
        let threadId = (state as! TopicInfoState).threadId
        if currentlyMuted, PeerMuteRules.unmuteNeedsOwnSetting(topic: threadData?.notificationSettings.muteState) {
            // shown as muted only because its chat is: the engine's toggle would mute the topic for ever
            toggleNotificationsDisposable.set(context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: PeerMuteRules.Change.unmute.muteInterval).start())
        } else {
            toggleNotificationsDisposable.set(context.engine.peers.togglePeerMuted(peerId: peerId, threadId: threadId).start())
        }
        notice("muted", [.bool(!currentlyMuted)])
    }
}

struct TopicInfoState: PeerInfoState {
    let threadId: Int64
}

struct TopicInfoEntry<Context: AccountContextProtocol>: PeerInfoPlannedRow {
    enum Content: Equatable {
        case info(view: PeerInfoEntryHeader, threadPeer: EnginePeer?, editing: Bool, threadData: MessageHistoryThreadData, threadId: Int64)
        case shareLink(String)
        case media(PeerInfoEntryMedia)
        case section
    }

    let placement: PeerInfoPlacement
    let content: Content

    func item<C: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<C>) -> HostedRowItem {
        let arguments = arguments as! TopicInfoArguments<Context>
        switch content {
        case let .info(peerView, threadPeer, editable, threadData, threadId):
            return PeerInfoProfileHeader(initialSize, stableId: stableId.hashValue, context: arguments.context, arguments: arguments, peerView: peerView.view, threadData: threadData, threadId: threadId, viewType: viewType, editing: editable, threadPeer: threadPeer)
        case let .shareLink(link):
            return TextAndLabelItem(initialSize, stableId: stableId.hashValue, label: L.peerInfo.sharelink, copyMenuText: L.text.copyLabelShareLink, text: link, context: arguments.context, viewType: viewType, isTextSelectable: false, callback: { [weak arguments] in
                arguments?.showShareLink(link)
            }, selectFullWord: true, _copyToClipboard: { [weak arguments] in arguments?.copy(link) })
        case let .media(media):
            return PeerInfoSharedRows.media(initialSize, stableId: stableId.hashValue, media: media, viewType: viewType, arguments: arguments)
        case .section:
            return PeerInfoRowItem(initialSize, height: 20, stableId: stableId.hashValue, viewType: .separator)
        }
    }
}

func topicInfoEntries<Context: AccountContextProtocol>(
    view: PeerView, threadData: MessageHistoryThreadData, threadPeer: EnginePeer?,
    arguments: PeerInfoArguments<Context>, mediaTabsData: PeerMediaTabsData
) -> [PeerInfoEntry] {
    guard let group = peerViewMainPeer(view), let arguments = arguments as? TopicInfoArguments<Context>,
          let state = arguments.state as? TopicInfoState else { return [] }
    typealias Entry = TopicInfoEntry<Context>
    arguments.threadData = threadData
    let link = topicShareLink(prefix: arguments.context.meUrlPrefix, publicAddress: group.addressName, groupId: group.id.id._internalGetInt64Value(), threadId: state.threadId)
    let controller = arguments.mediaController()
    let plan = PeerInfoStructure.record("topicProfile", ["loaded": .bool(mediaTabsData.loaded && controller != nil), "collections": .int(mediaTabsData.collections.count)])
    return Entry.entries(plan) { key in
        switch key {
        case "header": return .info(view: .init(view: view, matchesSingleMissingPeer: true), threadPeer: threadPeer, editing: false, threadData: threadData, threadId: state.threadId)
        case "shareLink": return .shareLink(link)
        case "gap": return .section
        case "media": return controller.map { .media(.init(controller: $0, isVisible: true, tabs: mediaTabsData)) }
        default: return nil
        }
    }
}
