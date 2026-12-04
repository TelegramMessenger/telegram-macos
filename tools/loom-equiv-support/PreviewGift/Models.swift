import AppKit
import LoomCore
import LoomUI

public enum FixtureSize { case text }
extension NSFont {
    public static func normal(_ size: FixtureSize) -> NSFont { .systemFont(ofSize: 13) }
    public static func bold(_ size: FixtureSize) -> NSFont { .boldSystemFont(ofSize: 13) }
    static func normal(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size) }
    static func bold(_ size: CGFloat) -> NSFont { .boldSystemFont(ofSize: size) }
}
public enum presentation { public enum colors { public static let grayText = NSColor.gray } }
enum theme {
    static var appearance = FixtureAppearance()
    static func withUpdatedChatMode(_ chatMode: Bool) -> FixtureAppearance { appearance }
    static var colors: FixtureAppearance { appearance }
}
extension FixtureAppearance {
    var listGrayText: NSColor { .gray }
    var link: NSColor { .blue }
}
enum TextInputAttributes {
    static let spoiler = NSAttributedString.Key("spoiler")
    static let embedded = NSAttributedString.Key("embedded")
}
struct InlineStickerItem {
    struct Emoji { let fileId: Int64 }
    enum Source { case attribute(Emoji), other }
    let source: Source
}

extension NSFont {
    static func medium(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .medium) }
    static func medium(_ size: FixtureSize) -> NSFont { medium(13) }
}
extension NSAttributedString {
    static func initialize(string: String, color: NSColor, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
    }
}

final class FixtureTextRegistry {
    private var generation: UInt64 = 0
    init(limit: Int, keepsTextForRegistration: Bool) {}
    func register(_ id: String, _ layout: LoomHostTextLayout) -> UInt64 {
        generation += 1
        return generation
    }
    func unregister(_ id: String) { generation += 1 }
}

struct FixtureSession { let previewText = GiftPreviewText() }
struct FixtureAppearance {
    var chatServiceItemTextColor: NSColor { .white }
    var blurServiceColor: NSColor { .black }
    var colors: FixtureAppearance { self }
    var underSelectedColor: NSColor { .white }
    var grayForeground: NSColor { .lightGray }
    var isDark = false
}
enum System { static var liquidGlass = false }
enum FixtureWorkspace {
    static var shared = FixtureWorkspaceSettings()
}
struct FixtureWorkspaceSettings { var accessibilityDisplayShouldReduceMotion = false }

struct EnginePeer {
    var id: Int64 = 1
    var displayTitle = "Alice"
    var compactDisplayTitle = "Alice"
    var isChannel = false
    var addressName: String?
    func _asPeer() -> Self { self }
}
extension Int64 {
    func toInt64() -> Int64 { self }
}
enum LoomPeerAvatars {
    static func name(_ id: Int64) -> String { "peer:\(id)" }
}
enum GiftFlag { case unique, requiresPremium }
typealias TelegramDisallowedGifts = Set<GiftFlag>
struct Availability {
    var remains: Int32
    var total: Int32
    var minResaleStars: Int64?
    var resale: Int64 = 0
}
struct PerUserLimit { var remains: Int32 }
struct GenericGift {
    var availability: Availability?
    var isAuction = false
    var upgradeStars: Int64?
    var convertStars: Int64 = 1
    var flags: Set<GiftFlag> = []
    var auctionGiftsPerRound: Int32?
    var perUserLimit: PerUserLimit?
}
struct NativeGift { var generic: GenericGift? }
struct StarOption {
    var native: NativeGift
    var stars: Int64 = 1
}
struct PremiumOption {
    struct Amount { var amount: Int64 }
    var months: Int32
    var price = "$9.99"
    var giftOption = Amount(amount: 45)
    var priceCurrencyAndAmount = Amount(amount: 48)
}
enum PreviewGiftSource { case starGift(StarOption), premium(PremiumOption, PremiumOption?) }
struct StarsAmount {
    var value: Int64
    var nanos: Int32 = 0
    var totalValue: Double {
        nanos == 0 ? Double(value) : (Double(value) * 1e9 + Double(nanos)) / 1e9
    }
    var stringValue: String { String(format: totalValue.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.02f", totalValue) }
}
enum StarsContext { struct State { var balance: StarsAmount } }
enum GiftAuctionContext {
    enum Phase { case finished, ongoing(Int, Int, Int, Int, Int, Int, Int32, Int32, Int32, Int32, Int, Int) }
    struct State { var auctionState: Phase }
}
enum FixtureLiteMode { case animations }
struct FixtureConfiguration {
    var data: [String: Any]?
    func getGeneralValue(_ key: String, orElse fallback: Int32) -> Int32 {
        (data?[key] as? Double).map(Int32.init) ?? fallback
    }
}
protocol AccountContextProtocol {
    var timestamp: Int32 { get }
    var appConfiguration: FixtureConfiguration { get }
    func isLite(_ feature: FixtureLiteMode) -> Bool
}
struct PreviewInput: AccountContextProtocol {
    var option: PreviewGiftSource
    var peer = EnginePeer()
    var myPeer = EnginePeer(id: 2, displayTitle: "Sam", compactDisplayTitle: "Sam")
    var disallowed: TelegramDisallowedGifts = []
    var balance: StarsAmount? = StarsAmount(value: 10000)
    var fee: StarsAmount?
    var author: EnginePeer?
    var auction: GiftAuctionContext.Phase?
    var peerId: Int64 = 2
    var revision = 1
    var lite = false
    var dark = false
    var glass = false
    var reducedMotion = false
    var timestamp: Int32 = 100
    var appConfiguration = FixtureConfiguration()
    func isLite(_ feature: FixtureLiteMode) -> Bool { lite }
}
