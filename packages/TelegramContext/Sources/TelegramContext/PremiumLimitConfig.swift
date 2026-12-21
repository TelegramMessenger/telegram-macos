import TelegramCore
import InAppSettings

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

public final class PremiumLimitConfig {
    public let channels_limit_default: Int
    public let channels_limit_premium: Int
    
    public let channels_public_limit_default: Int
    public let channels_public_limit_premium: Int
    
    public let saved_gifs_limit_default: Int
    public let saved_gifs_limit_premium: Int
    
    public let stickers_faved_limit_default: Int
    public let stickers_faved_limit_premium: Int
    
    public let dialog_filters_limit_default: Int
    public let dialog_filters_limit_premium: Int
    
    public let dialog_filters_chats_limit_default: Int
    public let dialog_filters_chats_limit_premium: Int
    
    public let dialog_filters_pinned_limit_default: Int
    public let dialog_filters_pinned_limit_premium: Int
    
    
    public let dialog_pinned_limit_default: Int
    public let dialog_pinned_limit_premium: Int

    public let caption_length_limit_default: Int
    public let caption_length_limit_premium: Int

    public let message_length_limit_default: Int
    public let message_length_limit_premium: Int
    
    public let upload_max_fileparts_default: Int
    public let upload_max_fileparts_premium: Int
    
    public let dialogs_folder_pinned_limit_default: Int
    public let dialogs_folder_pinned_limit_premium: Int

    
    public let about_length_limit_default: Int
    public let about_length_limit_premium: Int
    
    public let premium_purchase_blocked: Bool
    public let show_premium_gift_in_attach_menu: Bool
    
    public let community_invites_limit_default: Int
    public let community_invites_limit_premium: Int

    public let communities_joined_limit_default: Int
    public let communities_joined_limit_premium: Int

    public static func isPurchaseBlocked(in configuration: AppConfiguration) -> Bool {
        guard case let .dictionary(values)? = configuration.data, case let .bool(blocked)? = values["premium_purchase_blocked"] else {
            return true
        }
        return blocked
    }

    public init(appConfiguration: AppConfiguration) {
        self.premium_purchase_blocked = Self.isPurchaseBlocked(in: appConfiguration)
        if case let .dictionary(values)? = appConfiguration.data {
            func limit(_ key: String, _ fallback: Int) -> Int {
                guard case let .number(value)? = values[key] else { return fallback }
                return Int(exactly: value.rounded(.towardZero)) ?? fallback
            }

            func uploadLimit(_ key: String, _ fallback: Int) -> Int {
                let megabytes = limit(key, fallback) / 2
                let (bytes, overflow) = megabytes.multipliedReportingOverflow(by: 1024 * 1024)
                return overflow ? fallback / 2 * 1024 * 1024 : bytes
            }

            self.channels_limit_default = limit("channels_limit_default", 500)
            self.channels_limit_premium = limit("channels_limit_premium", 1000)

            self.channels_public_limit_default = limit("channels_public_limit_default", 5)
            self.channels_public_limit_premium = limit("channels_public_limit_premium", 10)

            self.saved_gifs_limit_default = limit("saved_gifs_limit_default", 25)
            self.saved_gifs_limit_premium = limit("saved_gifs_limit_premium", 200)

            self.stickers_faved_limit_default = limit("stickers_faved_limit_default", 5)
            self.stickers_faved_limit_premium = limit("stickers_faved_limit_premium", 200)

            self.dialog_filters_limit_default = limit("dialog_filters_limit_default", 10)
            self.dialog_filters_limit_premium = limit("dialog_filters_limit_premium", 20)

            self.dialog_filters_chats_limit_default = limit("dialog_filters_chats_limit_default", 100)
            self.dialog_filters_chats_limit_premium = limit("dialog_filters_chats_limit_premium", 200)

            self.dialog_filters_pinned_limit_default = self.dialog_filters_chats_limit_default
            self.dialog_filters_pinned_limit_premium = self.dialog_filters_chats_limit_premium

            self.dialog_pinned_limit_default = limit("dialog_pinned_limit_default", 5)
            self.dialog_pinned_limit_premium = limit("dialog_pinned_limit_premium", 10)

            self.caption_length_limit_default = limit("caption_length_limit_default", 1024)
            self.caption_length_limit_premium = limit("caption_length_limit_premium", 2048)

            self.message_length_limit_default = max(4096, limit("message_length_limit_default", 4096))
            self.message_length_limit_premium = max(4096, limit("message_length_limit_premium", 4096))

            self.upload_max_fileparts_default = uploadLimit("upload_max_fileparts_default", 4000)
            self.upload_max_fileparts_premium = uploadLimit("upload_max_fileparts_premium", 8000)

            self.dialogs_folder_pinned_limit_default = limit("dialogs_folder_pinned_limit_default", 100)
            self.dialogs_folder_pinned_limit_premium = limit("dialogs_folder_pinned_limit_premium", 200)

            self.about_length_limit_default = limit("about_length_limit_default", 70)
            self.about_length_limit_premium = limit("about_length_limit_premium", 140)

            self.show_premium_gift_in_attach_menu = appConfiguration.getBoolValue("premium_gift_attach_menu_icon", orElse: false)

            self.community_invites_limit_default = limit("community_invites_limit_default", 3)
            self.community_invites_limit_premium = limit("community_invites_limit_premium", 100)

            self.communities_joined_limit_default = limit("communities_joined_limit_default", 2)
            self.communities_joined_limit_premium = limit("communities_joined_limit_premium", 20)
        } else {
            self.channels_limit_default = 500
            self.channels_limit_premium = 1000

            self.channels_public_limit_default = 5
            self.channels_public_limit_premium = 10

            self.saved_gifs_limit_default = 25
            self.saved_gifs_limit_premium = 200

            self.stickers_faved_limit_default = 5
            self.stickers_faved_limit_premium = 200
            
            self.dialog_filters_limit_default = 10
            self.dialog_filters_limit_premium = 20

            self.dialog_filters_chats_limit_default = 100
            self.dialog_filters_chats_limit_premium = 200

            self.dialog_filters_pinned_limit_default = 100
            self.dialog_filters_pinned_limit_premium = 200
            
            self.dialog_pinned_limit_default = 5
            self.dialog_pinned_limit_premium = 10
            
            self.caption_length_limit_default = 1024
            self.caption_length_limit_premium = 2048

            self.message_length_limit_default = 4096
            self.message_length_limit_premium = 4096
            
            self.upload_max_fileparts_default = 4000 / 2 * 1024 * 1024
            self.upload_max_fileparts_premium = 8000 / 2 * 1024 * 1024
            
            self.dialogs_folder_pinned_limit_default = 100
            self.dialogs_folder_pinned_limit_premium = 200
            
            self.about_length_limit_default = 70
            self.about_length_limit_premium = 140
            
            self.show_premium_gift_in_attach_menu = false
            
            self.community_invites_limit_default = 3
            self.community_invites_limit_premium = 100

            self.communities_joined_limit_default = 2
            self.communities_joined_limit_premium = 20


        }
    }
}
