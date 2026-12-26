import AppAnalytics; import Foundation
import Postbox
import TelegramContext
import TelegramCore
import TelegramLinks

public typealias LinkPeerOpener = (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void

public extension AppAction {
    static var linkOpen: AppAction<(String, Bool, AnalyticsContext?, (Bool) -> Void, LinkPeerOpener?), Void> { .init("link.open") }
    static var linkInText: AppAction<([MessageTextEntity], String, Int, LinkPeerOpener), Any?> { .init("link.inText") }
}

public extension AccountContextProtocol {
    func openLink(_ url: String, confirm: Bool = false, analyticsContext: AnalyticsContext? = nil, completed: @escaping (Bool) -> Void = { _ in }, openPeer: LinkPeerOpener? = nil) {
        AppActions.perform(.linkOpen, self, (url, confirm, analyticsContext, completed, openPeer))
    }

    func username(inLink link: String, peerId: PeerId? = nil) -> (username: String, postId: Int32?)? {
        guard case let .followResolvedName(_, username, postId, _, _) = parseInAppLink(link as NSString, options: .init(peerId: peerId, urlAuthDomains: linkAuthenticationDomains(in: appConfiguration), hasContext: true, hasOpenInfo: true)) else { return nil }
        return (username, postId)
    }

    func link(in text: String, _ entities: [MessageTextEntity], at offset: Int, openPeer: @escaping LinkPeerOpener = { _, _, _, _ in }) -> Any? {
        AppActions.perform(.linkInText, self, (entities, text, offset, openPeer)) ?? nil
    }
}
