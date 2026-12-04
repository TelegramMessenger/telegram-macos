import AppKit
import LoomCore
import LoomUI

typealias MessageTextEntity = Value

enum CachedUserData {
    struct Note {
        let text: String
        let entities: [MessageTextEntity]
    }
}

typealias Note = CachedUserData.Note

struct UserInfoEditingState {
    var editingFirstName: String?
    var editingLastName: String?
    var editingNotes: Note?
}

enum LoomRichText {
    static func records(_ entities: [MessageTextEntity]) -> Value { .list(entities) }
}

protocol PeerInfoEntry {}

struct FixtureUserView {
    let isBot: Bool
    let peerIsContact: Bool
}

func peerViewMainPeer(_ view: FixtureUserView) -> FixtureUserView? { view }

struct FixtureUserState {
    let editingState: UserInfoEditingState?
}

enum GroupInfoEntry: PeerInfoEntry {
    case setTitle(Int, String, PeerInfoViewType)
    case groupDescriptionSetup(Int, String, PeerInfoViewType)
    case groupAboutDescription(Int, PeerInfoViewType)
}

enum ChannelSection: Int { case info }

enum ChannelInfoEntry: PeerInfoEntry {
    case setTitle(ChannelSection, String, PeerInfoViewType)
    case aboutInput(ChannelSection, String, PeerInfoViewType)
    case aboutDesc(ChannelSection, PeerInfoViewType)
}

enum PeerInfoView<Context> { static var profileSectionSpacing: CGFloat { 16 } }
struct LoomUIEnvironment {}
struct TelegramUser {}

struct PeerInfoLoomEditEntry: PeerInfoEntry {
    let session: Int
    let rows: [PeerInfoEntry]
    let cards: [PeerInfoEditCard]
    let contactEditTheme: PeerInfoRowTheme?
    let environment: LoomUIEnvironment?
    var contactEditPeer: TelegramUser?
}

struct Colors {
    var background = NSColor.white
    var listBackground = NSColor.lightGray
    var grayText = NSColor.gray
    var grayIcon = NSColor.darkGray
    var redUI = NSColor.red
    var border = NSColor.gray
    var text = NSColor.black
}

struct TelegramPresentationTheme { var colors = Colors() }
var theme = TelegramPresentationTheme()

struct PeerInfoRowTheme {
    var backgroundColor = NSColor.clear
    var grayTextColor = NSColor.cyan
    var redColor = NSColor.white
    var borderColor = NSColor.white
    var textColor = NSColor.white
}

enum PeerInfoCardAppearance {
    static let cardLayout = PeerInfoCardLayout(maxWidth: 674, horizontalInset: 20, cornerRadius: 26)
}

enum PeerInfoLoomRowsItem {
    static func hex(_ color: NSColor) -> String { color.loomSRGBHex(uppercase: false) }
}

extension NSEdgeInsets: @retroactive Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool { NSEdgeInsetsEqual(lhs, rhs) }
}
