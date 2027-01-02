import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramContext
import InputDataUI

func topicShareLink(prefix: String, publicAddress: String?, groupId: Int64, threadId: Int64) -> String {
    PeerInfoStructure.resolve("share", .record([
        "prefix": .string(prefix), "address": .optionalString(publicAddress),
        "peer": .string(String(groupId)), "thread": .string(String(threadId)),
    ]), document: "peer.info.row-policy", environment: LoomStrings.shared).asString ?? ""
}

final class TopicInfoArguments<Context: AccountContextProtocol>: PeerInfoArguments<Context> {
    fileprivate(set) var threadData: MessageHistoryThreadData?

    override func updateEditable(_ editable: Bool, mainPeer: EngineRawPeer?, cachedData: EngineCachedPeerData?, controller: PeerInfoSession<Context>) -> Bool {
        if let data = threadData, let state = state as? TopicInfoState, let navigation = pullNavigation() {
            context.openEditForumTopic(peerId, data: data, threadId: state.threadId, navigation: navigation)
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
}

struct TopicInfoState: PeerInfoState {
    let threadId: Int64
}

func topicInfoEntries<Context: AccountContextProtocol>(
    view: EngineRawPeerView, threadData: MessageHistoryThreadData, threadPeer: EnginePeer?,
    arguments: PeerInfoArguments<Context>, mediaTabsData: PeerMediaTabsData
) -> [PeerInfoEntry] {
    guard let group = peerViewMainPeer(view), let arguments = arguments as? TopicInfoArguments<Context>,
          let state = arguments.state as? TopicInfoState else { return [] }
    arguments.threadData = threadData
    let plan = PeerInfoStructure.record("topicProfile", [
        "loaded": .bool(mediaTabsData.loaded && arguments.profileSession?.mediaController != nil), "collections": .int(mediaTabsData.collections.count),
        "prefix": .string(arguments.context.meUrlPrefix), "address": .optionalString(group.addressName),
        "peer": .string(String(group.id.id._internalGetInt64Value())), "thread": .string(String(state.threadId)),
    ], environment: LoomStrings.shared)
    return PeerInfoEntry.Content.entries(plan, arguments) { key, role in
        switch key {
        case "header": return .header(arguments, .init(view: view, matchesSingleMissingPeer: true), thread: threadData, threadId: state.threadId, threadPeer: threadPeer)
        case "shareLink":
            let link = role["text"]?.asString ?? ""
            return .init { [arguments] entry, size in
                TextAndLabelItem(size, stableId: entry.stableId.hashValue, label: entry.title, copyMenuText: role["copy"]?.asString ?? "", text: link, context: arguments.context, viewType: entry.viewType, isTextSelectable: false, callback: { [weak arguments] in
                    arguments?.showShareLink(link)
                }, selectFullWord: true, _copyToClipboard: { [weak arguments] in arguments?.copy(link) })
            }
        case "media": return .media(arguments, mediaTabsData, visible: true)
        default: return nil
        }
    }
}
