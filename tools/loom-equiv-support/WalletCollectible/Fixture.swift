import AppKit
import LoomCore
import LoomUI
import LoomTelegram

enum System {
    static let backingScale: CGFloat = 2
    static var liquidGlass = false
}
public struct FixtureColors { public let text = NSColor.black, grayText = NSColor.gray }
public struct FixtureFilter { func apply(_ color: NSColor) -> NSColor { color } }
public let theme = (colors: FixtureColors(), contentFilter: FixtureFilter())
let walletClassicAccent = NSColor.blue

extension CGFloat {
    static let short: CGFloat = 12
    static let text: CGFloat = 13
    static let small: CGFloat = 11
}
extension NSFont {
    static func normal(_ size: CGFloat) -> NSFont { systemFont(ofSize: size) }
    static func medium(_ size: CGFloat) -> NSFont { systemFont(ofSize: size, weight: .medium) }
    static func code(_ size: CGFloat) -> NSFont { NSFont(name: "Menlo", size: size)! }
}
extension NSColor {
    convenience init(_ rgb: UInt32) { self.init(rgb: rgb) }
    convenience init(rgb: UInt32) {
        self.init(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    var lightness: CGFloat {
        let rgb = usingColorSpace(.sRGB)!
        return rgb.redComponent * 0.2126 + rgb.greenComponent * 0.7152 + rgb.blueComponent * 0.0722
    }
}
extension NSAttributedString {
    static func initialize(string: String, color: NSColor, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
    }
}
extension NSMutableAttributedString {
    func append(string: String, color: NSColor, font: NSFont) { append(.initialize(string: string, color: color, font: font)) }
}
func floorToScreenPixels(_ scale: CGFloat, _ value: CGFloat) -> CGFloat { floor(value * scale) / scale }
func formatCurrencyAmount(_ amount: String, currency: String) -> String { amount }
enum TGUIKitAccessibility { static func spokenText(_ string: NSAttributedString) -> String { string.string } }
final class FixtureRegistry {
    private var layouts: [String: LoomHostTextLayout] = [:]
    func registerWalletSpans(_ layout: LoomHostTextLayout, id: String) -> Value {
        layouts[id] = layout
        return .list([.record(["text": .string(layout.string as String), "host": .string(id), "gen": 1])])
    }
    func unregister(_ id: String) { layouts[id] = nil }
    func removeAll() { layouts.removeAll() }
    func layout(_ id: String) -> LoomHostTextLayout? { layouts[id] }
}

enum WalletContext {
    struct Collectible: Equatable {
        enum Kind: Int32 { case gift, username, anonymousNumber, other }
        struct NFT: Equatable {
            var ownerAddress: String
            var gift: StarGift.UniqueGift?
        }
        var kind: Kind = .gift
        var collectionName: String? = "  Collection  "
        var name = "Silver Star #42"
        var address = "EQ1234567890123456789012345"
        var description: String? = "  Description  "
        var collectionUrl: String? = "https://example.test"
        var giftSlug: String? = "Star-42"
        var attributes = ["model": "Silver", "symbol": "Stars", "custom": "Natural", "custom2": "dark"]
        var nft: NFT?
    }
    struct CollectiblesState: Equatable {
        typealias PageId = Int
        var nextPage: PageId?
        var canLoadMore = false
    }
    struct Info: Equatable { var canSign = true, canExportPhrase = true }
    enum Phase: Equatable { case empty, wallet(Info) }
    static func transferAddress(from address: String) -> String? { address.isEmpty ? nil : "display-" + address }
    static func isSelfTransfer(recipient: String, walletAddress: String?) -> Bool { recipient == walletAddress }
}

enum StarGift {
    struct UniqueGift: Equatable {
        struct Attribute { enum Rarity: Equatable { case permille(Int32), rare, epic, legendary, uncommon } }
        struct Availability: Equatable { var issued = 1234, total = 15000 }
        enum Owner: Equatable { case address(String), peer }
        struct Amount: Equatable {
            enum Currency { case ton, stars }
            struct Price: Equatable { let value: Int64 }
            let currency: Currency
            let amount: Price
        }
        var availability = Availability()
        var resellAmounts: [Amount]?
        var isMySale = false, isListedOnchain = false, canChangeOnchainSalePrice = true
        var owner: Owner? = .address("listing owner")
    }
}
struct WalletCollectibleArtwork {
    struct Style { var inner: Int32, outer: Int32 }
    var styleSource: Style?
}
struct WalletUIEnvironment {
    var restrictsCollectibleTrading: Bool
    func rarityBadge(_ rarity: StarGift.UniqueGift.Attribute.Rarity) -> (text: String, color: NSColor?) { (rarity.badgeText, rarity.badgeColor) }
    func rarityBadgeColor(_ rarity: StarGift.UniqueGift.Attribute.Rarity) -> NSColor? { rarity.badgeColor }
}
struct FixtureCardStage {
    struct Sticker { var style: Bool? }
    let sticker: Sticker?
    var restricted = false, canApply = false
    func canCustomizeCard(for address: String) -> Bool { true }
    func cardSticker(for address: String) -> Sticker? { sticker }
    func isColorRestricted(for address: String) -> Bool { restricted }
    func canApplyColor(for address: String) -> Bool { canApply }
}
final class FixtureSession {
    var state: WalletCollectibleDetailsState
    let cardStage: FixtureCardStage?
    init(_ state: WalletCollectibleDetailsState, _ cardStage: FixtureCardStage?) {
        self.state = state
        self.cardStage = cardStage
    }
    func updateState(_ update: (WalletCollectibleDetailsState) -> WalletCollectibleDetailsState) { state = update(state) }
}

public enum CollectibleExample: String, CaseIterable {
    case empty, missingTraits, lowBalance, exactBalance, freeListing, ownListing, foreignListing, peerOwner, walletSeller
    case restricted, restrictedColor, styledSticker, username, anonymousNumber, other, longRTL, emptyOwner, nonGiftListing, large

    private static let actionIcons = [
        "Icon_NFT_Transfer", "Icon_Nft_Sell", "Wallet_Collectible_ApplyColor", "Wallet_Collectible_RemoveColor",
        "Wallet_Collectible_AddToCard", "Wallet_Collectible_RemoveFromCard",
    ].map { name in
        let image = NSImage(size: NSSize(width: 30, height: 30))
        image.setName(name)
        return image
    }

    public func library() -> LoomLibraries {
        _ = Self.actionIcons
        System.liquidGlass = self == .restrictedColor || self == .ownListing
        var gift = StarGift.UniqueGift()
        var collectible = WalletContext.Collectible()
        var wallet: WalletContext.Phase = .wallet(.init())
        var balance: Int64? = 100_000_001
        var owner: String? = "wallet"
        var stage: FixtureCardStage?
        var artwork = WalletCollectibleArtwork()
        var value: String? = "$123"
        var traits = ["model": WalletCollectibleGiftTrait(name: "Golden", rarity: .permille(1))]
        var loaded = true
        switch self {
        case .empty: break
        case .missingTraits:
            loaded = false
            owner = nil
            collectible.attributes = [:]
            collectible.giftSlug = nil
            collectible.name = ""
            collectible.collectionName = nil
            wallet = .empty
        case .lowBalance: balance = 99_999_999
        case .exactBalance: balance = 100_000_000
        case .freeListing, .ownListing, .foreignListing, .peerOwner, .walletSeller:
            let price: Int64 = self == .freeListing ? 0 : (self == .ownListing ? 1_000_000_000 : 12_345_678_901)
            gift.resellAmounts = [.init(currency: .stars, amount: .init(value: 7)), .init(currency: .ton, amount: .init(value: price))]
            gift.isMySale = self == .ownListing
            gift.isListedOnchain = true
            if self == .peerOwner {
                gift.owner = .peer
                gift.resellAmounts = []
            }
            if self == .walletSeller {
                gift.owner = .address("wallet")
                gift.canChangeOnchainSalePrice = false
            }
            if self == .ownListing {
                traits = ["model": .init(name: "Blue", rarity: .rare), "backdrop": .init(name: "Purple", rarity: .epic),
                          "symbol": .init(name: "Amber", rarity: .legendary)]
            } else if self == .foreignListing {
                traits = ["model": .init(name: "Green", rarity: .uncommon), "backdrop": .init(name: "Silver", rarity: .permille(100)),
                          "symbol": .init(name: "Copper", rarity: .permille(-7))]
            }
            collectible.name = "#1000"
            artwork.styleSource = .init(inner: 0xffffff, outer: 0x686868)
        case .restricted: stage = .init(sticker: nil, canApply: true)
        case .restrictedColor: stage = .init(sticker: nil, restricted: true, canApply: true)
        case .styledSticker: stage = .init(sticker: .init(style: true), restricted: true)
        case .username:
            collectible.kind = .username
            collectible.name = "@alice.t.me"
            collectible.attributes = ["edition": "one"]
            collectible.collectionName = ""
            balance = nil
        case .anonymousNumber:
            collectible.kind = .anonymousNumber
            collectible.name = "+888 123"
        case .nonGiftListing:
            collectible.kind = .other
            collectible.name = "#000001234\n"
            collectible.collectionName = "   "
            gift.isListedOnchain = true
            gift.resellAmounts = [.init(currency: .ton, amount: .init(value: 3))]
        case .other, .large:
            collectible.kind = .other
            collectible.collectionUrl = nil
            if self == .large {
                collectible.attributes = Dictionary(uniqueKeysWithValues: (0..<128).map { ("trait-\($0)", "Value \($0)") })
            }
        case .longRTL:
            let rtl = String(repeating: "\u{05e9}\u{05dc}\u{05d5}\u{05dd} ", count: 25)
            collectible.name = rtl + "#999"
            collectible.address = "EQe\u{301}\u{1f1ec}\u{1f1e7}-\u{05e9}\u{05dc}\u{05d5}\u{05dd}"
            collectible.collectionName = rtl
            collectible.attributes = ["zero 02": rtl, "zero 10": "", "\u{05d0}": rtl, "model": "fallback"]
            traits = ["backdrop": .init(name: "", rarity: .permille(0)), "model": .init(name: rtl, rarity: nil)]
            gift.availability = .init(issued: 0, total: 1)
            value = ""
            stage = .init(sticker: .init(style: nil))
        case .emptyOwner:
            owner = ""
            value = nil
            collectible.address = ""
            collectible.giftSlug = ""
        }
        if (collectible.kind == .gift || self == .nonGiftListing), loaded {
            collectible.nft = .init(ownerAddress: "NFT owner", gift: gift)
        }
        var state = WalletCollectibleDetailsState(collectibles: self == .empty ? [] : [collectible], currentAddress: collectible.address,
                                                  collectiblesState: .init(), giftTraits: traits, giftValue: value.map { fixtureGiftValue($0) }, uniqueGift: loaded ? gift : nil,
                                                  ownerAddress: owner, walletPhase: wallet, walletBalance: balance, explorerUrl: "https://example.test/")
        if let slug = collectible.giftSlug, collectible.kind == .gift, loaded { state.profileVisibility.receive(slug: slug, displayed: self != .lowBalance) }
        let session = FixtureSession(state, stage)
        session.refreshCardActions()
        let environment = WalletUIEnvironment(restrictsCollectibleTrading: self == .restricted)
        let registry = FixtureRegistry()
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        installCollectibleLayout(libraries, registry: registry)
        libraries.implementSource("walletCollectible.state") { args, _, update in
            update(collectibleFixtureRecord(session.state, artwork: artwork, environment: environment, registry: registry,
                                            width: CGFloat(args.first?.asDouble ?? 400), scale: self == .longRTL ? 1 : 2))
            return {}
        }
        return libraries
    }
}
