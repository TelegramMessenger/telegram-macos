import Cocoa
import LoomCore

struct TelegramMediaFile {
    enum Attribute {
        case Sticker(String, Int, Int)
        case CustomEmoji(Int, Int, String, Int)
    }
    var attributes: [Attribute] = []
}

struct EnginePeer {
    var displayTitle: String
    func _asPeer() -> Self { self }
}

enum StarGift {
    struct Gift {
        enum Flag { case requiresPremium }
        var id: Int64 = 1
        var title: String?
        var file = TelegramMediaFile()
        var flags: Set<Flag> = []
        var isAuction = false
        var soldOut: Int?
        var upgradeStars: Int64?
    }
    struct UniqueGift {
        var id: Int64 = 2
        var title: String
        var number: Int32
        var craftChancePermille: Int32?
        var backdrop: [NSColor]?
        var resellForTonOnly = false
        var isListedOnchain = false
    }
    case generic(Gift)
    case unique(UniqueGift)

    var generic: Gift? {
        guard case let .generic(gift) = self else { return nil }
        return gift
    }
    var unique: UniqueGift? {
        guard case let .unique(gift) = self else { return nil }
        return gift
    }
    var id: Int64 { generic?.id ?? unique?.id ?? 0 }
}

struct PeerStarGift { var native: StarGift }
enum ProfileGiftsContext {
    enum State {
        struct StarGift { var gift: GiftCardsFixture.StarGift }
    }
}
struct PremiumPaymentOption {
    struct Option { var amount: Int64 }
    struct Product { var giftOption: Option }
    var starProduct: Product?
}

enum GradientImageDirection { case mirroredDiagonal }
typealias LottieColor = NSColor

struct FixtureTheme {
    struct Colors {
        var isDark = false
        let background = NSColor.white
        let accent = NSColor.blue
    }
    struct Filter { func apply(_ color: NSColor) -> NSColor { color } }
    var colors = Colors()
    let contentFilter = Filter()
}

var theme = FixtureTheme()
enum System {
    static var liquidGlass = false
    static let backingScale: CGFloat = 2
}
func floorToScreenPixels(_ scale: CGFloat, _ value: CGFloat) -> CGFloat { floor(value * scale) / scale }

extension NSColor {
    convenience init(_ rgb: Int) {
        self.init(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    func mixedWith(_ other: NSColor, alpha: CGFloat) -> NSColor { blended(withFraction: alpha, of: other) ?? self }
}

enum GiftRibbonPalette {
    static func collectible(outer: NSColor) -> [NSColor] { [.white, outer] }
    static func blue(isDark: Bool) -> [NSColor] { [.blue, .cyan] }
}

struct UniqueGiftBackgroundContent {
    struct Colors { var cardGlassTint: NSColor }
    let colors: Colors
    init?(gift: StarGift) {
        guard let tint = gift.unique?.backdrop?.last else { return nil }
        colors = Colors(cardGlassTint: tint)
    }
}
struct FixtureBackdrops {
    enum Style { case item(giftCenterY: CGFloat, cornerRadius: CGFloat, patternOnly: Bool = false) }
    func backdrop(_ content: UniqueGiftBackgroundContent, style: Style) -> String {
        switch style {
        case let .item(center, radius, pattern):
            return "fixtureBackdrop:\(center):\(radius):\(pattern)"
        }
    }
}

let clown = "🤡"
let clown_space = clown + "\u{2009}\u{2009}"
let GOLD = NSColor(0xD2720B)

extension CGFloat { static let text: CGFloat = 13 }
extension NSFont {
    static func semibold(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .semibold) }
    static func medium(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .medium) }
}
extension NSAttributedString {
    static func initialize(string: String, color: NSColor, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
    }
}
enum LocalAnimatedSticker {
    case star_currency_mono
    var file: TelegramMediaFile { TelegramMediaFile() }
}
enum FixtureAttachment { case embeddedAnimated(TelegramMediaFile, color: NSColor) }
extension NSMutableAttributedString {
    func insertEmbedded(_ item: FixtureAttachment, for marker: String) {}
}
struct LoomHostTextLayout {
    var size: CGSize
    var emojis: [(id: String, rect: CGRect)] = []
}
extension GiftCardsLoom {
    struct Label {
        let spans: Value
        let size: CGSize
    }
    static func starID(_ color: NSColor) -> String { "fixtureStar" + hex(color) }
    static func spans(_ text: NSAttributedString) -> Value { [["text": .string(text.string)]] }
    static func alternateStarsLayout(_ source: NSAttributedString) -> LoomHostTextLayout? {
        source.length == 0 ? nil : LoomHostTextLayout(size: source.size())
    }
    func priceLabel(_ source: NSAttributedString, marker: String?, key: String, alternate: Bool = false, measured: LoomHostTextLayout? = nil) -> Label? {
        guard source.length > 0 else { return nil }
        return Label(spans: Self.spans(source), size: measured?.size ?? source.size())
    }
}
