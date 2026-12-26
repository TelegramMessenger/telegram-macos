import TelegramCore
import InAppSettings
import Postbox

public final class PremiumBuyConfig {
    public let invoiceSlug: String?
    public init(appConfiguration: AppConfiguration) {
        self.invoiceSlug = appConfiguration.data?["premium_invoice_slug"] as? String
    }
}

public final class PremiumPromoOrder {
    public private(set) var premiumValues:[PremiumValue] = []
    public init(appConfiguration: AppConfiguration) {
        if let data = appConfiguration.data {
            if let order = data["premium_promo_order"] as? [String] {
                premiumValues = order.compactMap { PremiumValue(rawValue: $0) }
            }
            if let order = data["business_promo_order"] as? [String] {
                premiumValues.append(contentsOf: order.compactMap { PremiumValue(rawValue: $0) })
            }
            
            #if DEBUG
            premiumValues.append(.rich_formatting)
            #endif
        }
    }
}

public enum PremiumLimit: String, CaseIterable {
    case channels = "channels_limit"
    case publicLinks = "channels_public_limit"
    case savedGifs = "saved_gifs_limit"
    case favoriteStickers = "stickers_faved_limit"
    case folders = "dialog_filters_limit"
    case folderChats = "dialog_filters_chats_limit"
    case folderLinks = "chatlist_invites_limit"
    case sharedFolders = "chatlists_joined_limit"
    case pinnedChats = "dialogs_pinned_limit"
    case archivedPinnedChats = "dialogs_folder_pinned_limit"
    case captionLength = "caption_length_limit"
    case messageLength = "message_length_limit"
    case aboutLength = "about_length_limit"
    case uploadBytes = "upload_max_fileparts"

    var builtIn: (free: Int, premium: Int) {
        switch self {
        case .channels: return (500, 1000)
        case .publicLinks: return (10, 20)
        case .savedGifs: return (200, 400)
        case .favoriteStickers: return (5, 10)
        case .folders: return (10, 30)
        case .folderChats, .archivedPinnedChats: return (100, 200)
        case .folderLinks: return (3, 100)
        case .sharedFolders: return (2, 20)
        case .pinnedChats: return (5, 10)
        case .captionLength: return (1024, 2048)
        case .messageLength: return (4096, 4096)
        case .aboutLength: return (70, 140)
        case .uploadBytes: return (4000, 8000)
        }
    }
}

public struct PremiumLimitConfig {
    private let configuration: AppConfiguration

    public init(appConfiguration: AppConfiguration) { configuration = appConfiguration }

    public var premium_purchase_blocked: Bool { Self.isPurchaseBlocked(in: configuration) }
    public var show_premium_gift_in_attach_menu: Bool { configuration.getBoolValue("premium_gift_attach_menu_icon", orElse: false) }

    public static func isPurchaseBlocked(in configuration: AppConfiguration) -> Bool {
        guard case let .dictionary(values)? = configuration.data, case let .bool(blocked)? = values["premium_purchase_blocked"] else {
            return true
        }
        return blocked
    }

    public func value(_ limit: PremiumLimit, premium: Bool) -> Int {
        let builtIn = premium ? limit.builtIn.premium : limit.builtIn.free
        let number = served(limit.rawValue + (premium ? "_premium" : "_default")) ?? builtIn
        switch limit {
        case .messageLength: return max(4096, number)
        case .uploadBytes:
            let (bytes, overflow) = (number / 2).multipliedReportingOverflow(by: 1024 * 1024)
            return overflow ? builtIn / 2 * 1024 * 1024 : bytes
        default: return number
        }
    }

    public func offersMore(_ limit: PremiumLimit, count: Int, isPremium: Bool) -> Bool {
        !isPremium && !premium_purchase_blocked && count >= value(limit, premium: false)
    }

    public func saveGif(_ gif: FileMediaReference, postbox: Postbox, count: Int, isPremium: Bool) -> Bool {
        _ = addSavedGif(postbox: postbox, fileReference: gif, limit: value(.savedGifs, premium: isPremium)).start()
        return offersMore(.savedGifs, count: count, isPremium: isPremium)
    }

    private func served(_ key: String) -> Int? {
        guard case let .dictionary(values)? = configuration.data, case let .number(value)? = values[key] else { return nil }
        return Int(exactly: value.rounded(.towardZero))
    }
}
