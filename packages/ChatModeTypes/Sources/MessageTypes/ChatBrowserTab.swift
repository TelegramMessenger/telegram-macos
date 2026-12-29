import TelegramCore

public enum ChatBrowserTab: Equatable {
    case mainapp(bot: EnginePeer, source: RequestSimpleWebViewSource)
    case webapp(bot: EnginePeer, peerId: EnginePeer.Id, buttonText: String, url: String?, payload: String?, threadId: Int64?, replyTo: EngineMessage.Id?, fromMenu: Bool)
    case simple(bot: EnginePeer, url: String?, buttonText: String, source: RequestSimpleWebViewSource)
    case straight(bot: EnginePeer, peerId: EnginePeer.Id, title: String, result: RequestWebViewResult)
    case tonsite(url: String)
    case instantView(url: String, webPage: TelegramMediaWebpage, anchor: String?)
    case game(url: String, peerId: EnginePeer.Id, messageId: EngineMessage.Id)

    public static func == (lhs: ChatBrowserTab, rhs: ChatBrowserTab) -> Bool {
        switch (lhs, rhs) {
        case let (.mainapp(a), .mainapp(b)): return a == b
        case let (.webapp(a), .webapp(b)):
            return a.bot == b.bot && a.peerId == b.peerId && a.buttonText == b.buttonText && a.url == b.url && a.payload == b.payload
                && a.threadId == b.threadId && a.replyTo == b.replyTo && a.fromMenu == b.fromMenu
        case let (.simple(a), .simple(b)): return a == b
        case let (.straight(a), .straight(b)):
            return a.bot == b.bot && a.peerId == b.peerId && a.title == b.title
                && a.result.queryId == b.result.queryId && a.result.flags == b.result.flags && a.result.url == b.result.url
        case let (.tonsite(a), .tonsite(b)): return a == b
        case let (.instantView(a), .instantView(b)): return a == b
        case let (.game(a), .game(b)): return a == b
        case (.mainapp, _), (.webapp, _), (.simple, _), (.straight, _), (.tonsite, _), (.instantView, _), (.game, _): return false
        }
    }

    public var peer: EnginePeer? {
        switch self {
        case let .mainapp(bot, _), let .webapp(bot, _, _, _, _, _, _, _), let .simple(bot, _, _, _), let .straight(bot, _, _, _):
            return bot
        case .tonsite, .instantView, .game:
            return nil
        }
    }

    public var canBeRecent: Bool {
        switch self {
        case .mainapp, .instantView, .game, .tonsite: return true
        case let .webapp(_, _, _, _, _, _, _, fromMenu): return fromMenu
        default: return false
        }
    }
}
