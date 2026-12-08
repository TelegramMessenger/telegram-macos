import Cocoa
import Localization
import LoomCore
import SwiftSignalKit

struct PeerId: Hashable {
    let value: Int64

    init(_ value: Int64) { self.value = value }
    func toInt64() -> Int64 { value }
    var isAnonymousSavedMessages: Bool { value == -1 }
}

protocol Peer {
    var id: PeerId { get }
}

class FixturePeer: Peer {
    let id: PeerId
    init(_ id: PeerId) { self.id = id }
}

final class TelegramGroup: FixturePeer {
    let title: String
    init(_ id: PeerId, _ title: String) {
        self.title = title
        super.init(id)
    }
}

final class TelegramChannel: FixturePeer {
    let title: String
    init(_ id: PeerId, _ title: String) {
        self.title = title
        super.init(id)
    }
}

final class TelegramCommunity: FixturePeer {
    let title: String
    init(_ id: PeerId, _ title: String) {
        self.title = title
        super.init(id)
    }
}

final class TelegramFilterCategory: FixturePeer {
    var displayTitle: String?
}

final class TelegramStoryRepostPeerObject: FixturePeer {
    var displayTitle: String?
}

final class TelegramUser: FixturePeer {
    var firstName: String?
    var lastName: String?
    var phone: String?
}

enum L {
    enum chatList {
        static var authorHidden: String { Localization.translate(key: "ChatList.AuthorHidden", hash: 0x5ec9c8052bb4b61d) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
    }
}

struct RenderedPeer {
    let peerId: PeerId
    let chatMainPeer: Peer?
}

struct HiddenChatsVisibility {
    let hiddenPeerIds: Set<PeerId>
    let privatePeerIds: Set<PeerId>?
}

protocol AccountContextProtocol {
    var account: Void { get }
}

struct FixtureAccount: AccountContextProtocol {
    let account: Void = ()
}

struct LoomPeerAvatars {
    init(account: Void) {}
    func update(_ peers: [Peer]) {}
}

public enum PageState: Equatable {
    case loading
    case ready(canLoadMore: Bool)
}

typealias GroupsInCommonDataState = PageState

public func groupsLibrary(
    rows: [(Int64, String?)],
    themed: Bool,
    page: PageState?,
    hidden: [Int64],
    privateIds: [Int64]?,
    nextPage: [(Int64, String?)]?,
    unconvertibleColor: Bool = false,
    onAction: @escaping (String, [Value]) -> Void
) -> LoomLibraries {
    func model(_ rows: [(Int64, String?)]) -> [RenderedPeer] {
        rows.map { id, title in
            let id = PeerId(id)
            let peer = title.map { title -> Peer in
                switch title {
                case "<unknown>": return FixturePeer(id)
                case "<anonymous>", "<deleted>": return TelegramUser(id)
                case "<community>": return TelegramCommunity(id, "Community")
                case "<folder>": return TelegramFilterCategory(id)
                case "<repost>": return TelegramStoryRepostPeerObject(id)
                case "<phone>":
                    let user = TelegramUser(id)
                    user.firstName = ""
                    user.phone = "15551234567"
                    return user
                case "<named>":
                    let user = TelegramUser(id)
                    user.firstName = ""
                    user.lastName = "Example"
                    return user
                default:
                    return id.value.isMultiple(of: 2) ? TelegramGroup(id, title) : TelegramChannel(id, title)
                }
            }
            return RenderedPeer(peerId: id, chatMainPeer: peer)
        }
    }
    let theme = themed ? GroupsInCommonColors(
        text: NSColor(srgbRed: 0.5, green: 0, blue: 1, alpha: 1),
        background: NSColor(srgbRed: 0.03, green: 0.2, blue: 0.4, alpha: 1),
        border: unconvertibleColor ? NSColor(patternImage: NSImage(size: CGSize(width: 1, height: 1))) : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.15)
    ) : nil
    let visibility = HiddenChatsVisibility(hiddenPeerIds: Set(hidden.map(PeerId.init)), privatePeerIds: privateIds.map { Set($0.map(PeerId.init)) })
    let state = Promise<GroupsInCommonLoomLibrary.State>()
    func publish(_ rows: [(Int64, String?)], _ page: PageState) {
        state.set(.single(fixtureState(peers: model(rows), theme: theme, visibility: visibility, page: page)))
    }
    if let page { publish(rows, page) }
    return GroupsInCommonLoomLibrary.make(context: FixtureAccount(), state: state.get(), loadMore: {
        onAction("loadMore", [])
        if let nextPage { publish(rows + nextPage, .ready(canLoadMore: false)) }
    }, open: { id in
        onAction("open", [.string(String(id.toInt64()))])
    }).libraries
}
