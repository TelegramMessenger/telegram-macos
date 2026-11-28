import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentWebSession: Equatable {
    public var domain: String
    public var bot: String?
    public var browser: String
    public var platform: String
    public var region: String
    public var created: Int32
    public var active: Int32

    public init(domain: String, bot: String?, browser: String, platform: String, region: String, created: Int32, active: Int32) {
        self.domain = domain
        self.bot = bot
        self.browser = browser
        self.platform = platform
        self.region = region
        self.created = created
        self.active = active
    }
}

public protocol LocalAgentWebSessionsEnvironment: AnyObject {
    func webSessions() -> [LocalAgentWebSession]?
}

public extension LocalAgentWebSessionsEnvironment {
    func webSessions() -> [LocalAgentWebSession]? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    func performWebSessions(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "web_sessions" else {
            return nil
        }
        return confirmIfNeeded(rule, request(L10n.webSessionsActionsSeeTheWebsitesYouLoggedInToWithTelegram)).flatMap { () -> Result<Any, LocalAgentActionError> in
            guard let sessions = self.environment.webSessions() else {
                return .failure(.failed(L10n.webSessionsActionsConnectedWebsitesDidnTLoadTryAgain))
            }
            let formatter = ISO8601DateFormatter()
            let items = sessions.sorted { $0.active > $1.active }.map { session -> [String: Any] in
                var object: [String: Any] = ["domain": session.domain, "browser": session.browser, "platform": session.platform, "region": session.region, "logged_in_at": formatter.string(from: Date(timeIntervalSince1970: TimeInterval(session.created))), "last_active": formatter.string(from: Date(timeIntervalSince1970: TimeInterval(session.active)))]
                if let bot = session.bot {
                    object["bot"] = bot
                }
                return object
            }
            return .success(["websites": items, "note": L10n.webSessionsActionsWebsitesTheUserLoggedInToWithTelegramDisconnectingOne])
        }
    }
}

private final class WebSessionsHolder {
    var context: WebSessionsContext?
}

extension TelegramAgentEnvironment {
    func webSessions() -> [LocalAgentWebSession]? {
        let engine = context.engine
        let load = Signal<WebSessionsContextState, NoError> { subscriber in
            let holder = WebSessionsHolder()
            let webSessions = engine.privacy.webSessions()
            holder.context = webSessions
            let disposable = webSessions.state.start(next: { state in
                subscriber.putNext(state)
            })
            return ActionDisposable {
                Queue.mainQueue().async {
                    disposable.dispose()
                    holder.context = nil
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> filter { !$0.isLoadingMore }
        |> take(1)
        guard let state = wait(load, timeout: 15) else {
            return nil
        }
        return state.sessions.map { session in
            let bot = state.peers[session.botId].map { peer -> String in
                if let username = peer.addressName {
                    return "@" + username
                }
                return peer.debugDisplayTitle
            }
            return LocalAgentWebSession(domain: session.domain, bot: bot, browser: session.browser, platform: session.platform, region: session.region, created: session.dateCreated, active: session.dateActive)
        }
    }
}
