import AppKit
import LoomCore
import LoomTelegram
import LoomUI

typealias EnginePeer = Peer
typealias PeerId = Int64
struct MessageTextEntity: Equatable {
    enum Kind: Equatable { case TextUrl(String), Url, TextMention(PeerId), code, emoji, spoiler }
    let range: Range<Int>
    let type: Kind
}
typealias AccountContextProtocol = FixtureAccount
protocol FixtureAccount {
    var peerId: PeerId { get }
    var meUrlPrefix: String { get }
}
struct Account: FixtureAccount {
    var timestamp: Int32 = 1767225600
    let timeDifference = 0
    let isPremium = true
    let appConfiguration = Configuration()
    struct Configuration {
        func getGeneralValue(_ key: String, orElse value: Int32) -> Int32 { value }
    }
    let peerId: PeerId = 1
    let meUrlPrefix = "https://t.me/"
    let meUrlDisplayPrefix = "t.me/"
}

struct PeerModel: Equatable {
    var id: PeerId
    var displayTitle: String
    var addressName: String?
    var isChannel: Bool
    var groupAccess: Access
    struct Access: Equatable {
        var isCreator = false
        var canManageGifts = false
    }
    enum Flag { case isCreator }
    var flags: Set<Flag> { groupAccess.isCreator ? [.isCreator] : [] }
    var isUser: Bool { !isChannel }
    var compactDisplayTitle: String { displayTitle }
}

enum Peer: Equatable {
    case user(PeerModel), channel(PeerModel)
    init(id: PeerId = 2, displayTitle: String = "Alice", addressName: String? = nil, isChannel: Bool = false, groupAccess: PeerModel.Access = .init()) {
        let peer = PeerModel(id: id, displayTitle: displayTitle, addressName: addressName, isChannel: isChannel, groupAccess: groupAccess)
        self = isChannel ? .channel(peer) : .user(peer)
    }
    func _asPeer() -> PeerModel {
        switch self { case let .user(peer), let .channel(peer): return peer }
    }
    var id: PeerId { _asPeer().id }
    var addressName: String? { _asPeer().addressName }
}

enum StarGiftReference: Equatable { case message, peer(PeerId, Int) }
enum Owner: Equatable { case peerId(PeerId), unknown }
enum StarGift: Equatable {
    case generic(Generic)
    case unique(UniqueGift)

    struct Availability: Equatable { var remains = 5, issued = 10, total = 15 }
    struct SoldOut: Equatable { let firstSale: Int32, lastSale: Int32 }
    struct Generic: Equatable {
        var title = ""
        var price: Int64 = 100
        var availability: Availability?
        var soldOut: SoldOut?
        var upgradeStars: Int64?
    }
    struct UniqueGift: Equatable {
        enum Attribute: Equatable {
            enum Rarity: Equatable {
                case permille(Int32), rare, epic, legendary, uncommon
            }
            case model(String, Int, Rarity, Int)
            case pattern(String, Int, Rarity)
            case backdrop(String, Int, Int, Int, Int, Int, Rarity)
            case other
        }
        var title = "Desk"
        var number: Int32 = 9
        var owner: Owner = .peerId(1)
        var availability = Availability()
        var attributes: [Attribute] = []
    }
    var generic: Generic? { if case let .generic(value) = self { return value }; return nil }
    var unique: UniqueGift? { if case let .unique(value) = self { return value }; return nil }
    var title: String { generic?.title ?? unique?.title ?? "" }
}

enum Namespaces { enum Peer { static let CloudChannel = 2 } }
enum Flag { case isReaction, isStarGiftAuctionBid, isGift, isStarGiftResale, isRefund, isFailed, isPending }
enum TransactionPeer { case appStore, fragment, playMarket, premiumBot, ads, unsupported, peer(Peer), apiLimitExtension }
struct CurrencyAmount {
    enum Currency { case stars, ton }
    struct Amount: Comparable {
        static let zero = Amount(value: 0)
        static func <(lhs: Self, rhs: Self) -> Bool { lhs.value == rhs.value ? lhs.nanos < rhs.nanos : lhs.value < rhs.value }
        var value: Int64 = 100
        var nanos: Int32 = 0
        var totalValue: Double { Double(value) + Double(nanos) / 1_000_000_000 }
        func string(_ currency: Currency) -> String { formatCurrencyAmount(value, currency: TON).prettyCurrencyNumberUsd }
    }
    var amount = Amount()
    var currency = Currency.stars
}
struct MessageId { var id: Int32 = 21 }
struct TelegramMediaFile {}
enum StarsContext { enum State { typealias Transaction = FixtureTransaction } }
struct FixtureTransaction {
    var peer: TransactionPeer = .peer(Peer())
    var starGift: StarGift?
    var giveawayMessageId: MessageId?
    var paidMessageId: MessageId?
    var flags: Set<Flag> = []
    var subscriptionPeriod: Int32?
    var starrefCommissionPermille: Int32?
    var starrefPeerId: PeerId?
    var paidMessageCount: Int32?
    var media: [Any] = []
    var title: String?
    var description: String?
    var count = CurrencyAmount()
    var photo: Int?
    var date: Int32 = 1767225600
    var id = ""
    var transactionUrl: String?
    var premiumGiftMonths: Int32?
    var floodskipNumber: Int32?
    var outgoingTonTitle: String? { count.currency == .ton && count.amount.totalValue < 0 && title != "" ? title : nil }
    var outgoingTonStatus: String? {
        guard count.currency == .ton, count.amount < .zero else { return nil }
        if flags.contains(.isFailed) { return L.monetization.transactionFailed }
        return flags.contains(.isPending) ? L.monetization.transactionPending : nil
    }
}
struct State {
    var transaction = FixtureTransaction()
    var currency = CurrencyAmount.Currency.stars
    var purpose = Star_TransactionPurpose.payment
    var peer: Peer?
    var paidPeer: Peer?
    var starrefPeer: Peer?
    var ownerPeer: Peer?
    var author: Peer?
    var canDeleteGift = false
}
final class Session {
    var locale = Locale(identifier: "en")
    var timeZone = TimeZone(secondsFromGMT: 0)
    func makeNewDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        return formatter
    }
    var revision = 0
    var purpose: Star_TransactionPurpose { state.purpose }
    var state = State()
    var context = Account()
    var initialPeer: EnginePeer? = Peer()
    struct Images { func backdrop(_ image: Int, style: Int) -> String { "fixture.backdrop" } }
    static let backdropStyle = 0
    var currentUniqueContent: Int? { state.transaction.starGift?.unique == nil ? nil : 1 }
    let backdropImages: Images? = Images()
    var reference: StarGiftReference?
    var showAnimatedScene = true
    let rightTextStore = StarTransactionRightTextStore()
}
let servicePeerId: PeerId = 777000
let clown = "🤡"
let TON = "TON"

extension Int64 {
    var namespace: Int { self == 3 ? 2 : 0 }
    var id: Int64 { self }
    func toInt64() -> Int64 { self }
    func _internalGetInt64Value() -> Int64 { self }
}
func stringForFullDate(timestamp: Int32) -> String { String(timestamp) }
func formatCurrencyAmount(_ value: Int64, currency: String) -> String { String(Double(value) / 1_000_000_000) }
extension String { var prettyCurrencyNumberUsd: String { self } }

extension NSColor {
    convenience init(_ rgb: UInt32) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

public enum FontSize { case text, small }
extension NSFont {
    public static func normal(_ size: FontSize) -> NSFont { .systemFont(ofSize: size == .text ? 13 : 11) }
    public static func bold(_ size: FontSize) -> NSFont { .boldSystemFont(ofSize: 13) }
    static func medium(_ size: FontSize) -> NSFont { .systemFont(ofSize: 13, weight: .medium) }
    static func code(_ size: FontSize) -> NSFont { NSFont(name: "Menlo", size: 13) ?? .systemFont(ofSize: 13) }
}
public enum presentation { public enum colors { public static let grayText = NSColor.gray } }
enum theme {
    static let fontSize: CGFloat = 13
    enum colors {
        static let isDark = false
        static let text = NSColor.black, accent = NSColor.blue, accentIcon = NSColor.blue, grayText = NSColor.gray
        static let redUI = NSColor.red, greenUI = NSColor.green, listGrayText = NSColor.lightGray, link = NSColor.cyan
    }
}
extension NSAttributedString {
    static func initialize(string: String, color: NSColor, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
    }
}
extension NSMutableAttributedString {
    func append(string: String, color: NSColor = .black, font: NSFont = .normal(.text)) {
        append(.initialize(string: string, color: color, font: font))
    }
}
extension CGFloat { static let borderSize: CGFloat = 1 }
enum TextInputAttributes {
    static let quote = NSAttributedString.Key("quote"), formattedDate = NSAttributedString.Key("formattedDate")
    static let embedded = NSAttributedString.Key("embedded"), customEmoji = NSAttributedString.Key("customEmoji")
    static let textMention = NSAttributedString.Key("textMention"), textUrl = NSAttributedString.Key("textUrl")
    static let spoiler = NSAttributedString.Key("spoiler"), underline = NSAttributedString.Key("underline")
}
final class TextViewBlockQuoteData: NSObject {
    struct Header { let size: CGSize }
    let space: CGFloat = 4
    let header: (Header, String)? = (Header(size: CGSize(width: 28, height: 16)), "Code")
}
enum MessageAction { case starsApplyMessageEntities }
enum AppActions {
    static func perform(_ action: MessageAction, _ context: Account,
                        _ input: ([MessageTextEntity], String, CGFloat, (PeerId, Bool, MessageId?, Int?) -> Void, NSColor?, Bool, Bool)) -> NSAttributedString? {
        let text = NSMutableAttributedString(attributedString: .initialize(string: input.1, color: input.4 ?? .black, font: .normal(.text)))
        for entity in input.0 {
            let range = NSRange(entity.range)
            guard NSMaxRange(range) <= text.length else { continue }
            switch entity.type {
            case .code: text.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(), range: range)
            case .spoiler: text.addAttribute(TextInputAttributes.spoiler, value: true, range: range)
            default: break
            }
        }
        return text
    }
}

final class InlineStickerItem: NSObject {
    struct Emoji { let fileId: Int64 }
    let customEmojiAttribute: Emoji? = Emoji(fileId: 42)
    static func loomEmojiId(_ value: Any) -> String? { (value as? InlineStickerItem)?.customEmojiAttribute.map { String($0.fileId) } }
    static func apply(to text: NSMutableAttributedString, associatedMedia: [Int: Int], entities: [MessageTextEntity]?, isPremium: Bool) {
        for entity in entities ?? [] where entity.type == .emoji && entity.range.upperBound <= text.length {
            text.addAttribute(TextInputAttributes.embedded, value: InlineStickerItem(), range: NSRange(entity.range))
        }
    }
}
