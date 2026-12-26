import FoundationUtils
import IdentifiedEquatable
import MessageTypes
import Postbox
import TelegramCore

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

    public typealias Data = ChatBrowserTab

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

public extension ChatBrowserTab {
    var newUniqueId: BrowserTabData.Unique {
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
