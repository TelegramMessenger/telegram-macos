import AppKit
import LoomCore

struct PeerId: Hashable {
    let value: Int64
    init(_ value: Int64) { self.value = value }
    func toInt64() -> Int64 { value }
    var isAnonymousSavedMessages: Bool { self == PeerId(2666000) }
}

let repliesPeerId = PeerId(1271266957)

struct Peer {
    let id: PeerId
    var displayTitle = ""
    var compactDisplayTitle = ""
    var emojiStatus: Int64?
    var verificationIconFileId: Int64?
    var isVerified = false
    var isPremium = false
    var isScam = false
    var isFake = false
    var isBot = false
    var isGroup = false
    var isSupergroup = false
    var isChannel = false
    var addressName: String?
}

struct SelectPeersTheme {
    var accentColor = NSColor.blue
    var grayTextColor = NSColor.gray
}

struct SelectPeerRightActions {
    struct Action {
        let index: Int
        let icon: CGImage
        let accessibilityLabel: String?
    }
    var actions: [Action] = []
}

struct SelectPeerValue {
    let peer: Peer
    var isLookSavedMessage = true
    var savedStatus: String?
    var statusText: String?
    var statusColor = NSColor.gray
    var customTheme: SelectPeersTheme?
    var selectLeft = false
    var passLeftAction = false
    var rightActions = SelectPeerRightActions()

    var presence: Any? { statusText.map { TelegramUserPresence(text: $0, color: statusColor) } }
    var subscribers: Int?
    var ignoreStatus = false
}

enum SelectPeerEntry: Comparable {
    case search(SelectPeersTheme)
    case requirements(NSAttributedString)
    case actionButton(String, CGImage, Int, SelectPeersTheme, (Int) -> Void, Bool, NSColor)
    case separator(Int32, SelectPeersTheme, String)
    case peer(SelectPeerValue, Int32, Bool)
    case searchEmpty(SelectPeersTheme, CGImage)
    case botRequestEmpty(requirements: NSAttributedString, button: String, create: (() -> Void)?)

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.index == rhs.index }
}

struct Account {
    struct Network {
        let globalTime: TimeInterval = 0
    }
    let network = Network()
}

struct TelegramUserPresence {
    let text: String
    let color: NSColor
}

struct UserPresenceColors {
    let grayTextColor: NSColor
    let accentColor: NSColor
}

func userPresenceText(_ presence: TelegramUserPresence, timeDifference: TimeInterval, relativeTo: Int32, customTheme: UserPresenceColors?) -> (String, Bool, NSColor) {
    (presence.text, false, presence.color)
}

extension String {
    var nsstring: NSString { self as NSString }
    var length: Int { nsstring.length }
}
struct Context {
    let account = Account()
    let peerId = PeerId(1)
}

struct Behavior {
    var limit: Int32 = 2
    var okTitle: String?
}

struct LimitsConfiguration {
    let maxGroupMemberCount: Int32
    let maxSupergroupMemberCount: Int32
}

struct Colors {
    let grayText = NSColor.gray
    let listGrayText = NSColor.lightGray
    let text = NSColor.black
    let accent = NSColor.blue
}

let theme = (colors: Colors(), name: "fixture")

enum System {
    static let backingScale: CGFloat = 2
}

struct ImageSource {
    func set(_ images: [String: CGImage]) {}
}

class FixtureSession {
    let context = Context()
    var behavior = Behavior()
    var okTitle = "OK"
    var preventsConcurrent = false
    var isNewGroup = false
    var actionButtons: [String: (index: Int, action: (Int) -> Void)] = [:]
    var peerRightActions: [PeerId: SelectPeerRightActions] = [:]
    var searchRevision = 0
    let imageSource = ImageSource()

    func remember(_ peers: [Peer]) {}
}
