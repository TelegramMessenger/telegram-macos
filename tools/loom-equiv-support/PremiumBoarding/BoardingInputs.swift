import AppKit
import LoomCore
import LoomTelegram

struct Gift: Equatable {
    struct Limit: Equatable { let total: Int }
    let perUserLimit: Limit?
}

enum Source: Equatable {
    case other, business, business_standalone, grace_period
    case limitedGift(Gift)
    case gift(Int, Int, Int, String?, Bool)
}

struct BoardingContext {
    let source: Source
    let effect: (String, [Value]) -> Void
    let peerId = 1
    let meUrlDisplayPrefix: String
    let premiumOrder: Order
    let premiumLimits: Limits

    struct Order { let premiumValues: [PremiumValue] }
    struct Limits {
        let upload_max_fileparts_default: Int
        let channels_limit_premium = 1000
        let dialog_filters_limit_premium = 20
        let dialog_pinned_limit_premium = 10
        let channels_public_limit_premium = 8
    }
}

struct Peer {
    let displayTitle: String
    let emojiStatus: Int?
}

struct PremiumPromoConfiguration {
    struct PremiumProductOption {
        let months: Int32
        let amount: Int64
        let currency = "USD"
        let storeProductId: String?
    }

    var premiumProductOptions: [PremiumProductOption] = []
    let statusEntities: [Int] = []
    let status = "Premium status"
}

enum InAppPurchaseManager {
    struct Product {
        let id: String
        let priceCurrencyAndAmount: (currency: String, amount: Int64)
    }
}

struct TelegramMediaFile {
    let fileId = (id: 1234, namespace: 0)
    func _parse() -> Self { self }
}

struct Status {
    struct Pack {
        let title: String
        let shortName = "pack"
    }
    struct Item { let file: TelegramMediaFile }
    let info: Pack?
    let items: [Item] = []
    let file = TelegramMediaFile()
}

let clown = "🤡"
let presentation = Theme()

enum LinkHooks {
    static let shared = Hooks()
    struct Hooks {
        func callbackLink(_ name: String, _ open: @escaping (String) -> Void) -> String { "stickerPack" }
    }
}

enum FastSettings {
    static func dismissPremiumPerk(_ id: String) {}
}

enum PremiumAppActions {
    static func openBusinessFeatureObserved(_ context: BoardingContext, _ value: PremiumValue, analyticsContext: Int) {
        context.effect("businessFeature", [.string(value.rawValue)])
    }

    static func showStickerPackPreviewObserved(_ context: BoardingContext, _ shortName: String, analyticsContext: Int) {}
}

struct Theme {
    struct Colors {
        let grayText = NSColor.gray
        let peerAvatarVioletBottom = NSColor.purple
        let text = NSColor.black
        let listGrayText = NSColor.gray
        let premium = NSColor.purple
        let blackTransparent = NSColor.black.withAlphaComponent(0.4)
        let isDark = false
    }
    let colors = Colors()
    let bubbled = false
}

enum FontSize: CGFloat { case text = 13, header = 15 }

extension NSFont {
    static func bold(_ size: FontSize) -> NSFont { .systemFont(ofSize: size.rawValue, weight: .bold) }
    static func normal(_ size: FontSize) -> NSFont { .systemFont(ofSize: size.rawValue) }
    static func medium(_ size: FontSize) -> NSFont { .systemFont(ofSize: size.rawValue, weight: .medium) }
}

enum AppActions {
    enum Action { case premiumApplyMessageEntities }
    static func perform(_ action: Action, _ context: BoardingContext, _ input: ([Int], String, CGFloat, (Int, Bool, Int?, Int?) -> Void, NSColor?, Bool, Bool)) -> NSAttributedString? {
        NSAttributedString(string: input.1, attributes: [.font: NSFont.systemFont(ofSize: input.2)])
    }
}

enum TextInputAttributes {
    static let embedded = NSAttributedString.Key("Attribute__EmbeddedItem")
}

class BoardingInputs {
    let context: BoardingContext
    var source: Source { context.source }
    let presentation = Theme()
    var premiumConfiguration = PremiumPromoConfiguration()
    let analyticsContext = 0
    var status: Status?
    var peer: Peer?
    var isPremium = false
    var canMakePayment = true
    var periods: [PremiumPeriod] = []
    var palette = 3
    var revision = 1
    var publish: ((Value) -> Void)?
    var loaded: [() -> Void] = []
    var selectedMonths: Int?
    var newPerks = ["stories", "business_intro"]
    var adsEnabled = false
    var pageValue: PremiumValue?
    var pageAnimated = false
    var links: [Any] = []

    init(context: BoardingContext) { self.context = context }

    func stop() { publish = nil }
    func openInitialFeature() {}
    func retirePage(animated: Bool) {}
    func copyToClipboard(_ text: String) { context.effect("clipboard", [.string(text)]) }
    func openInfo(_ peer: Int, _ action: Int?) {}
}

public struct BoardingSample {
    public enum Entry {
        case other, business, standalone, grace
        case gift(sent: Bool, recipient: Bool, slug: String?, unclaimed: Bool)
        case limited(Int?)
    }

    public var entry: Entry = .other
    public var order: [String] = []
    public var months = [1]
    public var prices: [Int64] = []
    public var giftDays = 30
    public var packTitle: String?
    public var bytes = 2_097_152_000
    public var prefix = "t.me/"
    public var name: String?
    public var emojiStatus = false
    public var premium = false
    public var canPay = true
    public var ads = false
    public var openPage = false

    public init() {}

    public func library(effect: @escaping (String, [Value]) -> Void) -> LoomLibraries {
        let source: Source
        switch entry {
        case .other: source = .other
        case .business: source = .business
        case .standalone: source = .business_standalone
        case .grace: source = .grace_period
        case let .limited(limit): source = .limitedGift(Gift(perUserLimit: limit.map(Gift.Limit.init)))
        case let .gift(sent, recipient, slug, unclaimed):
            source = .gift(sent ? 1 : 2, recipient ? 1 : 3, giftDays, slug, unclaimed)
        }
        let context = BoardingContext(source: source, effect: effect, meUrlDisplayPrefix: prefix,
                                      premiumOrder: .init(premiumValues: order.compactMap(PremiumValue.init(rawValue:))),
                                      premiumLimits: .init(upload_max_fileparts_default: bytes))
        let model = BoardingModel(context: context, source: source)
        model.isPremium = premium
        model.canMakePayment = canPay
        model.adsEnabled = ads
        model.pageValue = openPage ? .stories : nil
        model.pageAnimated = openPage
        model.peer = name.map { Peer(displayTitle: $0, emojiStatus: emojiStatus ? 1 : nil) }
        model.status = emojiStatus ? Status(info: packTitle.map(Status.Pack.init)) : nil
        model.premiumConfiguration.premiumProductOptions = months.enumerated().map { index, duration in
            let amount = prices.indices.contains(index) ? prices[index] : Int64(1500 + 250 * duration)
            return .init(months: Int32(duration), amount: amount, storeProductId: nil)
        }
        model.periods = BoardingModel.periods(model.premiumConfiguration, products: [])
        return model.library()
    }
}
