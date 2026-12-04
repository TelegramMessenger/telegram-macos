import LoomCore

struct PeerId: ExpressibleByIntegerLiteral, Hashable {
    var raw: Int64
    init(integerLiteral value: Int64) { raw = value }
    func toInt64() -> Int64 { raw }
    var namespace: Namespace { Namespace() }
    struct Namespace { func _internalGetInt32Value() -> Int32 { 0 } }
}

enum ChatListFilterPeerCategories { static let Namespace: Int32 = 1 }
struct FolderTitle { var text: String }
enum ChatListFilter {
    case allChats
    case filter(Int32, FolderTitle, String?, Int)
}

struct ShareUIHooks {
    static let shared = Self()
    func chatListFilterId(_ tab: ChatListFilter) -> Int32 {
        if case let .filter(id, _, _, _) = tab { return id }
        return 0
    }
}

struct Peer {
    var id: PeerId
    var displayTitle: String
    var compactDisplayTitle: String { String(displayTitle.prefix(5)) }
    var isScam = false
    var isFake = false
    var isVerified = false
    var isPremium = false
    var emojiStatus: Int?
    var verificationIconFileId: Int?
    var isMonoForum = false
    var isCommunity = false
    var sendPaidMessageStars: Stars?
    var groupAccess = GroupAccess()
    var info = Info.group(Group())
    var flags: Set<Flag> = []
    var adminRights: Int?
    struct GroupAccess { var canManageDirect = false }
    enum Flag { case isCreator, slowModeEnabled }
    enum Info { case group(Group) }
    struct Group { var flags: Set<Flag> = [.slowModeEnabled] }
    struct Stars { var value: Int }
}

struct RenderedPeer {
    var peer: Peer
    var chatMainPeer: Peer? { peer }
    var chatOrMonoforumMainPeer: Peer? { peer }
}
struct Recent { var peer: RenderedPeer }
struct PeerStatusStringResult {}
struct CachedData { var slowModeValidUntilTimestamp: Int32? }
struct Palette {
    var colors = Colors()
    struct Colors { var accent = "accent" }
}
let theme = Palette()
struct Style { var foregroundColor = "secondary" }
class ShareObject {
    let messagesCount = 1
    func statusString(_ peer: Peer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> String? { "A status" }
    func statusStyle(_ peer: Peer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> Style { Style() }
}
protocol ShareSelectCallbackObject {}
func canDisplaySharePeer(_ peer: Peer, share: ShareObject) -> Bool { true }
struct TelegramUtilsHooks {
    static let shared = Self()
    func peerIsForum(_ peer: Peer) -> Bool { false }
}
enum LoomPeerAvatars {
    static func name(_ id: PeerId) -> String { "peer:\(id.raw)" }
    static func paidBadge(_ text: String) -> (name: String, width: Int) { (text, 30) }
}
extension Int { var prettyNumber: String { String(self) } }
enum AnalyticsShareJourney {
    enum Spec { enum LastBlocker { case slowModeWait, slowModeComment, pendingMessages } }
}
struct Journey { func blocked(_ blocker: AnalyticsShareJourney.Spec.LastBlocker) {} }
struct Single<T> {
    var value: T
    static func single(_ value: T) -> Self { Self(value: value) }
}
final class ShareFixture {
    struct Context { let peerId: PeerId = 1; let timestamp: Int32 = 0 }
    let context = Context()
    let share = ShareObject()
    let presentation: Palette? = nil
    let analyticsShareJourney: Journey? = nil
}
