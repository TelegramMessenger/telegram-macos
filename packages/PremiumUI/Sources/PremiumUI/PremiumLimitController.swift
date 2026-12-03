import Cocoa
import AppAnalytics
import Foundation
import TGUIKit
import TelegramMedia
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import AvatarUI
import AlertsUI
import LocalAnimations
import CurrencyFormat
import SceneEffects
import InAppPurchaseManager
import InlineStickers
import ObjcUtils
import HiddenChats


extension PremiumLimitController.LimitType {
    public var icon: CGImage {
        switch self {
        case .pin:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitPin).precomposed(NSColor(hexString: "#FFFFFF"))
        case .pinInArchive:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitPin).precomposed(NSColor(hexString: "#FFFFFF"))
        case .chatInFolders:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitChats).precomposed(NSColor(hexString: "#FFFFFF"))
        case .channels:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitChats).precomposed(NSColor(hexString: "#FFFFFF"))
        case .pinInFolders:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitPin).precomposed(NSColor(hexString: "#FFFFFF"))
        case .faveStickers:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitSticker).precomposed(NSColor(hexString: "#FFFFFF"))
        case .folders:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitFolders).precomposed(NSColor(hexString: "#FFFFFF"))
        case .publicLink:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitLink).precomposed(NSColor(hexString: "#FFFFFF"))
        case .savedGifs:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitGIF).precomposed(NSColor(hexString: "#FFFFFF"))
        case .uploadFile:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitFile).precomposed(NSColor(hexString: "#FFFFFF"))
        case .caption:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitChats).precomposed(NSColor(hexString: "#FFFFFF"))
        case .about:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitChats).precomposed(NSColor(hexString: "#FFFFFF"))
        case .accounts:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitAccounts).precomposed(NSColor(hexString: "#FFFFFF"))
        case .sharedInvites:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitLink).precomposed(NSColor(hexString: "#FFFFFF"))
        case .sharedFolders:
            return TelegramThemeHooks.shared.image(.iconPremiumLimitFolders).precomposed(NSColor(hexString: "#FFFFFF"))
        }
    }
    public var acceptText: String {
        switch self {
        default:
            return L.premium.limitIncrease
        }
    }
    public var titleText: String {
        switch self {
        default:
            return L.premium.limitReached
        }
    }
    public func descText(_ limits: PremiumLimitConfig, alreadyPremiumLimit: Bool = false) -> String {
        if limits.premium_purchase_blocked || alreadyPremiumLimit {
            switch self {
            case .pin:
                return L.premium.limitLockedPinInfo(defaultLimit(limits))
            case .pinInArchive:
                return L.premium.limitLockedPinInArchiveInfo("\(defaultLimit(limits))")
            case .savedGifs:
                return L.premium.limitLockedSavedGifsInfo("\(defaultLimit(limits))")
            case .publicLink:
                return L.premium.limitLockedPublicLinkInfo
            case .folders:
                return L.premium.limitLockedFoldersInfo("\(defaultLimit(limits))")
            case .faveStickers:
                return L.premium.limitLockedFaveStickersInfo("\(defaultLimit(limits))")
            case .chatInFolders:
                return L.premium.limitLockedChatInFoldersInfo("\(defaultLimit(limits))")
            case .pinInFolders:
                return L.premium.limitLockedPinInFoldersInfo("\(defaultLimit(limits))")
            case .channels:
                return L.premium.limitLockedChannelsInfo("\(defaultLimit(limits))")
            case .uploadFile:
                return L.premium.limitLockedFileSizeInfo("\(defaultLimit(limits))")
            case .caption:
                return L.premium.limitLockedCaptionInfo("\(defaultLimit(limits))")
            case .about:
                return L.premium.limitLockedAboutInfo("\(defaultLimit(limits))")
            case .accounts:
                return L.premium.limitLockedAccountsInfo("\(defaultLimit(limits))")
            case .sharedFolders:
                return L.premium.limitLockedSharedFoldersInfo("\(defaultLimit(limits))")
            case .sharedInvites:
                return L.premium.limitLockedSharedFoldersInvitesInfo("\(defaultLimit(limits))")


            }
        } else {
            switch self {
            case .pin:
                return L.premium.limitPinInfo("\(defaultLimit(limits))", "\(premiumLimit(limits))")
            case .pinInArchive:
                return L.premium.limitPinInArchiveInfo("\(defaultLimit(limits))", "\(premiumLimit(limits))")
            case .savedGifs:
                return L.premium.limitSavedGifsInfo("\(defaultLimit(limits))", "\(premiumLimit(limits))")
            case .publicLink:
                return L.premium.limitPublicLinkInfo("\(premiumLimit(limits))")
            case .folders:
                return L.premium.limitFoldersInfo("\(defaultLimit(limits))", "\(premiumLimit(limits))")
            case .faveStickers:
                return L.premium.limitFaveStickersInfo("\(defaultLimit(limits))", "\(premiumLimit(limits))")
            case .chatInFolders:
                return L.premium.limitChatInFoldersInfo("\(defaultLimit(limits))", "\(premiumLimit(limits))")
            case .pinInFolders:
                return L.premium.limitPinInFoldersInfo("\(defaultLimit(limits))", "\(premiumLimit(limits))")
            case .channels:
                return L.premium.limitChannelsInfo("\(defaultLimit(limits))", "\(premiumLimit(limits))")
            case .uploadFile:
                return L.premium.limitFileSizeInfo("\(defaultLimit(limits))", "\(premiumLimit(limits))")
            case .caption:
                return L.premium.limitCaptionInfo("\(defaultLimit(limits))", "\(premiumLimit(limits))")
            case .about:
                return L.premium.limitAboutInfo("\(defaultLimit(limits))", "\(premiumLimit(limits))")
            case .accounts:
                return L.premium.limitAccountsInfo("\(defaultLimit(limits))")
            case .sharedFolders:
                return L.premium.limitSharedFoldersInfo("\(defaultLimit(limits))", "\(premiumLimit(limits))")
            case .sharedInvites:
                return L.premium.limitSharedFoldersInvitesInfo("\(defaultLimit(limits))", "\(premiumLimit(limits))")
            }
        }
    }
    
    public func percent(_ limits: PremiumLimitConfig, counts: PremiumLimitController.Counts? = nil) -> CGFloat {
        switch self {
        case .pin:
            return CGFloat(counts?.pinnedCount ?? limits.dialog_pinned_limit_default) / CGFloat(limits.dialog_pinned_limit_premium)
        case .pinInArchive:
            return CGFloat(counts?.pinnedCount ?? limits.dialogs_folder_pinned_limit_default) / CGFloat(limits.dialogs_folder_pinned_limit_premium)
        case .savedGifs:
            return CGFloat(counts?.savedGifsCount ?? limits.saved_gifs_limit_default) / CGFloat(limits.saved_gifs_limit_premium)
        case .publicLink:
            return CGFloat(counts?.publicLinksCount ?? limits.channels_public_limit_default) / CGFloat(limits.channels_public_limit_premium)
        case .folders:
            return CGFloat(counts?.foldersCount ?? limits.dialog_filters_limit_default) / CGFloat(limits.dialog_filters_limit_premium)
        case .faveStickers:
            return CGFloat(counts?.savedStickersCount ?? limits.stickers_faved_limit_default) / CGFloat(limits.stickers_faved_limit_premium)
        case .chatInFolders:
            return CGFloat(limits.dialog_filters_chats_limit_default) / CGFloat(limits.dialog_filters_chats_limit_premium)
        case .pinInFolders:
            return CGFloat(counts?.pinnedCount ?? limits.dialog_filters_pinned_limit_default) / CGFloat(limits.dialog_filters_pinned_limit_premium)
        case .channels:
            return CGFloat(limits.channels_limit_default) / CGFloat(limits.channels_limit_premium)
        case let .caption(count):
            return CGFloat(counts != nil ? count : limits.caption_length_limit_default) / CGFloat(limits.caption_length_limit_premium)
        case let .about(count):
            return CGFloat(counts != nil ? count : limits.about_length_limit_default) / CGFloat(limits.about_length_limit_premium)
        case let .accounts(count):
            if count == 3 {
                return 0.5
            } else if count == 2 {
                return 0.3
            } else if count == 1 {
                return 0
            } else {
                return 1
            }
        case let .uploadFile(count):
            if counts != nil, let count = count {
                return CGFloat(count) / CGFloat(limits.upload_max_fileparts_premium)
            } else {
                return CGFloat(limits.upload_max_fileparts_default) / CGFloat(limits.upload_max_fileparts_premium)
            }
        case .sharedFolders:
            return 0.5
        case .sharedInvites:
            return 0.5
        }
    }
    
    public func defaultLimit(_ limits: PremiumLimitConfig, counts: PremiumLimitController.Counts? = nil) -> String {
        switch self {
        case .pin:
            return "\(counts?.pinnedCount ?? limits.dialog_pinned_limit_default)"
        case .pinInArchive:
            return "\(counts?.pinnedCount ?? limits.dialogs_folder_pinned_limit_default)"
        case .savedGifs:
            return "\(counts?.savedGifsCount ?? limits.saved_gifs_limit_default)"
        case .publicLink:
            return "\(counts?.publicLinksCount ?? limits.channels_public_limit_default)"
        case .folders:
            return "\(counts?.foldersCount ?? limits.dialog_filters_limit_default)"
        case .faveStickers:
            return "\(counts?.savedStickersCount ?? limits.stickers_faved_limit_default)"
        case .chatInFolders:
            return "\(counts?.pinnedCount ?? limits.dialog_filters_chats_limit_default)"
        case .pinInFolders:
            return "\(limits.dialog_filters_pinned_limit_default)"
        case .accounts:
            return "\(normalAccountsLimit)"
        case .channels:
            return "\(limits.channels_limit_default)"
        case let .caption(count):
            return "\(counts != nil ? count : limits.caption_length_limit_default)"
        case let .about(count):
            return "\(counts != nil ? count : limits.about_length_limit_default)"
        case .sharedFolders:
            return "\(limits.communities_joined_limit_default)"
        case .sharedInvites:
            return "\(limits.community_invites_limit_default)"
        case let .uploadFile(count):
            if counts != nil, let count = count {
                return String.prettySized(with: count, afterDot: 1)
            } else {
                return String.prettySized(with: limits.upload_max_fileparts_default, afterDot: 0, round: true)
            }
        }
    }
    public func premiumLimit(_ limits: PremiumLimitConfig) -> String {
        switch self {
        case .pin:
            return "\(limits.dialog_pinned_limit_premium)"
        case .pinInArchive:
            return "\(limits.dialogs_folder_pinned_limit_premium)"
        case .savedGifs:
            return "\(limits.saved_gifs_limit_premium)"
        case .publicLink:
            return "\(limits.channels_public_limit_premium)"
        case .folders:
            return "\(limits.dialog_filters_limit_premium)"
        case .faveStickers:
            return "\(limits.stickers_faved_limit_premium)"
        case .chatInFolders:
            return "\(limits.dialog_filters_chats_limit_premium)"
        case .pinInFolders:
            return "\(limits.dialog_filters_pinned_limit_premium)"
        case .channels:
            return "\(limits.channels_limit_premium)"
        case .caption:
            return "\(limits.caption_length_limit_premium)"
        case .accounts:
            return "\(normalAccountsLimit + 1)"
        case .sharedFolders:
            return "\(limits.communities_joined_limit_premium)"
        case .sharedInvites:
            return "\(limits.community_invites_limit_premium)"
        case .uploadFile:
            return "\(String.prettySized(with: limits.upload_max_fileparts_premium, afterDot: 0, round: true))"
        case .about:
            return "\(limits.about_length_limit_premium)"
        }
    }
}

public enum PremiumLimitController {
    
    public enum LimitType {
        case pin
        case pinInArchive
        case savedGifs
        case folders
        case chatInFolders
        case pinInFolders(PeerGroupId)
        case faveStickers
        case publicLink
        case channels
        case uploadFile(Int?)
        case caption(Int)
        case about(Int)
        case accounts(Int)
        case sharedFolders
        case sharedInvites
        public var eventSource: PremiumLogEventsSource {
            switch self {
            case .pin:
                return .double_limits(.dialog_pinned)
            case .pinInArchive:
                return .double_limits(.dialogs_folder_pinned)
            case .savedGifs:
                return .double_limits(.saved_gifs)
            case .folders:
                return .double_limits(.dialog_filters)
            case .chatInFolders:
                return .double_limits(.dialog_filters_chats)
            case .pinInFolders:
                return .double_limits(.dialog_filters_pinned)
            case .faveStickers:
                return .double_limits(.stickers_faved)
            case .publicLink:
                return .double_limits(.channels_public)
            case .channels:
                return .double_limits(.channels)
            case .uploadFile:
                return .double_limits(.upload_max_fileparts)
            case .caption:
                return .double_limits(.caption_length)
            case .accounts:
                return .double_limits(.accounts)
            case .about:
                return .double_limits(.about)
            case .sharedFolders:
                return .double_limits(.communities_joined)
            case .sharedInvites:
                return .double_limits(.community_invites)
            }
        }
    }
    
    public struct Counts : Equatable {
        public let pinnedCount: Int?
        public let foldersCount: Int?
        public let savedGifsCount: Int?
        public let savedStickersCount: Int?
        public let publicLinksCount: Int?
        public init(pinnedCount: Int? = nil, foldersCount: Int? = nil, savedGifsCount: Int? = nil, savedStickersCount: Int? = nil, publicLinksCount: Int? = nil) {
            self.pinnedCount = pinnedCount
            self.foldersCount = foldersCount
            self.savedGifsCount = savedGifsCount
            self.savedStickersCount = savedStickersCount
            self.publicLinksCount = publicLinksCount
        }
    }
}

public func showPremiumLimit(context: (any AccountContextProtocol), type: PremiumLimitController.LimitType) {
    if context.isPremium {
        alert(for: context.window, info: type.descText(context.premiumLimits, alreadyPremiumLimit: true))
    } else {
        LoomScreens.open("premium.limit", context: context, native: ["type": type], presentation: .modal)
    }
}
