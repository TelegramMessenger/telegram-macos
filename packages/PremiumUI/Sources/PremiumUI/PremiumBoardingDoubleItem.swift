import Cocoa
import Foundation
import LoomNative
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

public enum PremiumBoardingDoubleItem {
    case channels
    case pinnedChats
    case publicLinks
    case savedGifs
    case favoriteStickers
    case bio
    case captions
    case folders
    case chatsInFolder
    case accounts
    
    public static var all: [PremiumBoardingDoubleItem] {
        return [.channels,
                .pinnedChats,
                .publicLinks,
                .savedGifs,
                .favoriteStickers,
                .bio,
                .captions,
                .folders,
                .chatsInFolder,
                .accounts]
    }
    
    public func title(_ limits: PremiumLimitConfig) -> String {
        switch self {
        case .channels:
            return L.premium.boardingDoubleGroupsAndChannels
        case .pinnedChats:
            return L.premium.boardingDoublePinnedChats
        case .publicLinks:
            return L.premium.boardingDoublePublicLinks
        case .savedGifs:
            return L.premium.boardingDoubleSavedGifs
        case .favoriteStickers:
            return L.premium.boardingDoubleFavedStickers
        case .bio:
            return L.premium.boardingDoubleBio
        case .captions:
            return L.premium.boardingDoubleCaptions
        case .folders:
            return L.premium.boardingDoubleFolders
        case .chatsInFolder:
            return L.premium.boardingDoubleChatsPerFolder
        case .accounts:
            return L.premium.boardingDoubleAccounts
        }
    }
    public func info(_ limits: PremiumLimitConfig) -> String {
        switch self {
        case .channels:
            return L.premium.boardingDoubleGroupsAndChannelsInfo("\(limits.channels_limit_premium)")
        case .pinnedChats:
            return L.premium.boardingDoublePinnedChatsInfo("\(limits.dialog_pinned_limit_premium)")
        case .publicLinks:
            return L.premium.boardingDoublePublicLinksInfo("\(limits.channels_public_limit_premium)")
        case .savedGifs:
            return L.premium.boardingDoubleSavedGifsInfo("\(limits.saved_gifs_limit_premium)")
        case .favoriteStickers:
            return L.premium.boardingDoubleFavedStickersInfo("\(limits.stickers_faved_limit_premium)")
        case .bio:
            return L.premium.boardingDoubleBioInfo
        case .captions:
            return L.premium.boardingDoubleCaptionsInfo
        case .folders:
            return L.premium.boardingDoubleFoldersInfo("\(limits.dialog_filters_limit_premium)")
        case .chatsInFolder:
            return L.premium.boardingDoubleChatsPerFolderInfo("\(limits.dialog_filters_chats_limit_premium)")
        case .accounts:
            return L.premium.boardingDoubleAccountsInfo("\(4)")
        }
    }
    
    public var color: NSColor {
        switch self {
        case .channels:
            return NSColor(rgb: 0x5ba0ff)
        case .pinnedChats:
            return NSColor(rgb: 0x798aff)
        case .publicLinks:
            return NSColor(rgb: 0x9377ff)
        case .savedGifs:
            return NSColor(rgb: 0xac64f3)
        case .favoriteStickers:
            return NSColor(rgb: 0xc456ae)
        case .bio:
            return NSColor(rgb: 0xcf579a)
        case .captions:
            return NSColor(rgb: 0xdb5887)
        case .folders:
            return NSColor(rgb: 0xdb496f)
        case .chatsInFolder:
            return NSColor(rgb: 0xe95d44)
        case .accounts:
            return NSColor(rgb: 0xf2822a)
        }
    }
    public func defaultLimit(_ limits: PremiumLimitConfig) -> String {
        switch self {
        case .channels:
            return "\(limits.channels_limit_default)"
        case .pinnedChats:
            return "\(limits.dialog_pinned_limit_default)"
        case .publicLinks:
            return "\(limits.channels_public_limit_default)"
        case .savedGifs:
            return "\(limits.saved_gifs_limit_default)"
        case .favoriteStickers:
            return "\(limits.stickers_faved_limit_default)"
        case .bio:
            return "\(limits.about_length_limit_default)"
        case .captions:
            return "\(limits.caption_length_limit_default)"
        case .folders:
            return "\(limits.dialog_filters_limit_default)"
        case .chatsInFolder:
            return "\(limits.dialog_filters_chats_limit_default)"
        case .accounts:
            return "\(normalAccountsLimit)"
        }
    }
    public func premiumLimit(_ limits: PremiumLimitConfig) -> String {
        switch self {
        case .channels:
            return "\(limits.channels_limit_premium)"
        case .pinnedChats:
            return "\(limits.dialog_pinned_limit_premium)"
        case .publicLinks:
            return "\(limits.channels_public_limit_premium)"
        case .savedGifs:
            return "\(limits.saved_gifs_limit_premium)"
        case .favoriteStickers:
            return "\(limits.stickers_faved_limit_premium)"
        case .bio:
            return "\(limits.about_length_limit_premium)"
        case .captions:
            return "\(limits.caption_length_limit_premium)"
        case .folders:
            return "\(limits.dialog_filters_limit_premium)"
        case .chatsInFolder:
            return "\(limits.dialog_filters_chats_limit_premium)"
        case .accounts:
            return "\(normalAccountsLimit + 1)"
        }
    }
}

