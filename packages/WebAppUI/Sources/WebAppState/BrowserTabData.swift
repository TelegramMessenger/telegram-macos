public struct BrowserTabData: ValueComparable {
    public enum LoadingState: Equatable {
        case none, loading, error(RequestWebViewError)
    }

    public enum Unique: Hashable {
        case webapp(Int64)
        case url(String)
        case instantView(MediaId)
        case game(MessageId)
    }

    public enum Data: Equatable {
        case mainapp(bot: EnginePeer, source: RequestSimpleWebViewSource)
        case webapp(bot: EnginePeer, peerId: PeerId, buttonText: String, url: String?, payload: String?, threadId: Int64?, replyTo: MessageId?, fromMenu: Bool)
        case simple(bot: EnginePeer, url: String?, buttonText: String, source: RequestSimpleWebViewSource)
        case straight(bot: EnginePeer, peerId: PeerId, title: String, result: RequestWebViewResult)
        case tonsite(url: String)
        case instantView(url: String, webPage: TelegramMediaWebpage, anchor: String?)
        case game(url: String, peerId: PeerId, messageId: MessageId)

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

        public var newUniqueId: Unique {
            switch self {
            case let .mainapp(bot, _): return .webapp(bot.id.toInt64())
            case let .webapp(bot, _, _, _, _, _, _, fromMenu): return .webapp(fromMenu ? bot.id.toInt64() : arc4random64())
            case let .simple(bot, _, _, source):
                if case .generic = source { return .webapp(arc4random64()) }
                return .webapp(bot.id.toInt64())
            case .straight: return .webapp(arc4random64())
            case let .tonsite(url): return .url(url)
            case let .instantView(_, webPage, _): return .instantView(webPage.webpageId)
            case let .game(_, _, messageId): return .game(messageId)
            }
        }
    }

    public var titleText: String { contentTitle ?? L.webBrowser.instantView }

    var contentTitle: String? {
        switch data {
        case let .mainapp(peer, _), let .simple(peer, _, _, _), let .webapp(peer, _, _, _, _, _, _, _):
            return peer._asPeer().displayTitle
        case let .straight(_, _, title, _):
            return title
        case let .tonsite(url):
            return external?.title ?? URL(string: url)?.host ?? (URL(string: url) == nil ? url : "")
        case .instantView:
            return external?.title
        case .game:
            return external?.title ?? "Game"
        }
    }

    public var index: Int
    public let unique: Unique
    public let data: Data
    public var loadingState: LoadingState = .none
    public var external: WebpageModalState? = nil
    public var selected: Bool

    public func isValueLess(than rhs: BrowserTabData) -> Bool { index < rhs.index }
    public var peer: EnginePeer? { external?.peer ?? data.peer }

    public init(index: Int, unique: Unique, data: Data, loadingState: LoadingState = .none, external: WebpageModalState? = nil, selected: Bool) {
        self.index = index; self.unique = unique; self.data = data; self.loadingState = loadingState
        self.external = external; self.selected = selected
    }
}
