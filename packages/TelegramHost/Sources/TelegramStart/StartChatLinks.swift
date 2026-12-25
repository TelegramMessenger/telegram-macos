import ChatCore
import ChatModeTypes
import Foundation
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

struct StartChatLink: ChatHistoryInAppLinkValue {
    typealias OpenPeer = (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void

    let link: String
    var chatHistoryInAppLink = ChatHistoryInAppLink.other
    var open: () -> Void = {}

    static func web(_ link: String, _ confirm: Bool = false) -> StartChatLink {
        StartChatLink(link: link, chatHistoryInAppLink: .external(link: link, confirm)) { if let url = URL(string: link) { Platform.current.workspace.open(url) } }
    }

    static func text(_ value: String, _ callback: @escaping (String) -> Void) -> StartChatLink { StartChatLink(link: value) { callback(value) } }

    static func name(_ link: String, _ username: String, post: Int32?, profile: Bool, _ context: any AccountContextProtocol, _ action: ChatInitialAction?, _ openPeer: @escaping OpenPeer) -> StartChatLink {
        StartChatLink(link: link, chatHistoryInAppLink: .followResolvedName(link: link, username: username, postId: post, forceProfile: profile, context: context, action: action, callback: openPeer)) {
            _ = (context.engine.peers.resolvePeerByName(name: username, referrer: nil) |> deliverOnMainQueue).start(next: {
                guard case let .result(peer?) = $0 else { return }
                openPeer(peer.id, !profile, post.map { MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: $0) }, action)
            })
        }
    }
}

final class StartForward: ChatHistoryForwardMessagesObject {
    func chatHistoryPerform(to peerIds: [PeerId], threadId: Int64?) -> Signal<Never, String> { .complete() }
    func possibilityPerformTo(_ peer: Peer) -> Bool { false }
    func chatHistoryPerformObserved(to peerId: PeerId, threadId: Int64?) -> Signal<ChatHistoryForwardResult, String> { .single(.sourceUnavailable) }
}

struct StartAntiSpamBot: ChatHistoryAntiSpamBotConfiguration {
    let antiSpamBotId: PeerId? = nil
}
