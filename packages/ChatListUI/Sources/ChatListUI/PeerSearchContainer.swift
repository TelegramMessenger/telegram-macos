import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramContext
import InputDataUI
import LoomUI

func forumSearchTopicIconIDs(context: any AccountContextProtocol, peerId: EnginePeer.Id) -> Signal<[Int64], NoError> {
    context.engine.messages.requestForumTopics(peerId: peerId, limit: 20)
    |> map { $0.topIconEmojiIds ?? [] }
    |> `catch` { _ -> Signal<[Int64], NoError> in .single([]) }
    |> deliverOnMainQueue
}

func makePeerSearchTabs(context: any AccountContextProtocol, section: LoomSections, frame: NSRect) -> LoomEmbeddedScreen? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomEmbeddedScreen(.bundled(id: "chatlist.search-tabs", bundle: .module), environment: environment, account: context,
                              frame: frame, state: ["hostsResults": .bool(true)], media: { [results = section.view] element, _ in
        guard element.style.image == "chatlist.search.results" else { return nil }
        return LoomHostedControl(results, opacity: true, motion: true)
    }, layers: { element in
        guard element.style.image.hasPrefix(ChatListLoomBody.TopicIconLayer.prefix) else { return nil }
        return ChatListLoomBody.TopicIconLayer(context: context)
    })
}

func configurePeerSearchTabs(_ tabs: LoomEmbeddedScreen?, state: PeerListState, pages: [PeerListState.SelectedSearchTag]?) {
    guard state.searchState == .Focus, let tabs else { return }
    tabs.handle("configureTabs", [.record([
        "selected": .string(String(state.selectedTag.rawValue)),
        "hashtagPeer": state.hashtag?.peer.map { .string($0._asPeer().compactDisplayTitle) } ?? .null,
        "hasHashtag": .bool(state.hashtag != nil),
        "hasForumPeer": .bool(state.forumPeer != nil),
        "hasPeerTag": .bool(state.peerTag != nil),
        "isForumLike": .bool(state.mode.isForumLike),
        "isCommunity": .bool(state.mode.isCommunity),
        "hasDownloads": .bool(state.hasDownloads),
        "pages": pages.map { .list($0.map { .string(String($0.rawValue)) }) } ?? .null,
    ])])
}
