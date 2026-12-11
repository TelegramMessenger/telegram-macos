import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import FeatureNavigation
import InputDataUI

public protocol BoostPremiumConfiguration {
    var minChannelNameColorLevel: Int32 { get }
    var minChannelNameIconLevel: Int32 { get }
    var minChannelProfileColorLevel: Int32 { get }
    var minChannelProfileIconLevel: Int32 { get }
    var minChannelEmojiStatusLevel: Int32 { get }
    var minChannelWallpaperLevel: Int32 { get }
    var minChannelCustomWallpaperLevel: Int32 { get }
    var minChannelRestrictAdsLevel: Int32 { get }
    var minChannelWearGiftLevel: Int32 { get }
    var minChannelAutotranslationLevel: Int32 { get }
    var minGroupProfileIconLevel: Int32 { get }
    var minGroupEmojiStatusLevel: Int32 { get }
    var minGroupWallpaperLevel: Int32 { get }
    var minGroupCustomWallpaperLevel: Int32 { get }
    var minGroupEmojiPackLevel: Int32 { get }
    var minGroupAudioTranscriptionLevel: Int32 { get }
}

public extension AppAction where Input == Void, Output == any BoostPremiumConfiguration {
    static var boostPremiumConfiguration: Self { .init("boost.premiumConfiguration") }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var boostOpenChat: Self { .init("boost.openChat") }
}

public extension AppAction where Input == (String, Window), Output == Void {
    static var boostShareLink: Self { .init("boost.shareLink") }
}

public extension AppAction where Input == (NavigationViewController, PeerId), Output == Void {
    static var boostOpenPeerInfo: Self { .init("boost.openPeerInfo") }
}

public extension AppAction where Input == (ChatLocation, ChatFocusTarget?), Output == ViewController {
    static var boostMakeChatAdditionControllerWithFocus: Self { .init("boost.makeChatAdditionControllerWithFocus") }
}

public extension AppAction where Input == (PeerId, () -> Void), Output == Void {
    static var boostConfirmLockdownChatNavigation: Self { .init("boost.confirmLockdownChatNavigation") }
}

public struct BoostGiveawayChooseRandomlyItem {
    public let title: String
    public let color: NSColor
    public let icon: CGImage
    public let action: () -> Void

    public init(title: String, color: NSColor, icon: CGImage, action: @escaping () -> Void) {
        self.title = title
        self.color = color
        self.icon = icon
        self.action = action
    }
}

public struct BoostHooks {
    public let generalPrepaidGiveawayIcon: (NSColor, NSAttributedString) -> CGImage
    public let iconBoostLighting: () -> NSImage
    public let iconGiveawayPremium: () -> NSImage
    public let iconGiveawayStars: () -> NSImage
    public let iconGiveawayRandom: () -> NSImage
    public let iconGiveawayRandomResult: () -> NSImage
    public let selectGiveawayRecipients: (Window, any AccountContextProtocol, PeerId, String, Set<PeerId>, BoostGiveawayChooseRandomlyItem?) -> Signal<[PeerId], NoError>
    public let selectGiveawayChannel: (Window, any AccountContextProtocol, Bool, [PeerId], String) -> Signal<[PeerId], NoError>

    public init(generalPrepaidGiveawayIcon: @escaping (NSColor, NSAttributedString) -> CGImage,
                iconBoostLighting: @escaping () -> NSImage,
                iconGiveawayPremium: @escaping () -> NSImage,
                iconGiveawayStars: @escaping () -> NSImage,
                iconGiveawayRandom: @escaping () -> NSImage,
                iconGiveawayRandomResult: @escaping () -> NSImage,
                selectGiveawayRecipients: @escaping (Window, any AccountContextProtocol, PeerId, String, Set<PeerId>, BoostGiveawayChooseRandomlyItem?) -> Signal<[PeerId], NoError> = { _, _, _, _, _, _ in .complete() },
                selectGiveawayChannel: @escaping (Window, any AccountContextProtocol, Bool, [PeerId], String) -> Signal<[PeerId], NoError> = { _, _, _, _, _ in .complete() }) {
        self.generalPrepaidGiveawayIcon = generalPrepaidGiveawayIcon
        self.iconBoostLighting = iconBoostLighting
        self.iconGiveawayPremium = iconGiveawayPremium
        self.iconGiveawayStars = iconGiveawayStars
        self.iconGiveawayRandom = iconGiveawayRandom
        self.iconGiveawayRandomResult = iconGiveawayRandomResult
        self.selectGiveawayRecipients = selectGiveawayRecipients
        self.selectGiveawayChannel = selectGiveawayChannel
    }

    private static var _shared: BoostHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: BoostHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("BoostHooks.install must be called before the boost screens are used")
        return .placeholder
    }

    public static func install(_ hooks: BoostHooks) {
        assert(Thread.isMainThread, "BoostHooks.install must be called on the main thread")
        _shared = hooks
        AppActions.register(.featureMakeBoostChannelModal) { context, input in
            BoostChannelModalController(context: context, peer: input.0, boosts: input.1, myStatus: input.2, source: input.3)
        }
    }

    public static let placeholder = BoostHooks(
        generalPrepaidGiveawayIcon: { _, _ in generateImage(NSMakeSize(1, 1), contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
        })! },
        iconBoostLighting: { NSImage() },
        iconGiveawayPremium: { NSImage() },
        iconGiveawayStars: { NSImage() },
        iconGiveawayRandom: { NSImage() },
        iconGiveawayRandomResult: { NSImage() }
    )
}

struct BoostPlaceholderPremiumConfiguration: BoostPremiumConfiguration {
    var minChannelNameColorLevel: Int32 { return 1 }
    var minChannelNameIconLevel: Int32 { return 4 }
    var minChannelProfileColorLevel: Int32 { return 5 }
    var minChannelProfileIconLevel: Int32 { return 7 }
    var minChannelEmojiStatusLevel: Int32 { return 8 }
    var minChannelWallpaperLevel: Int32 { return 9 }
    var minChannelCustomWallpaperLevel: Int32 { return 10 }
    var minChannelRestrictAdsLevel: Int32 { return 50 }
    var minChannelWearGiftLevel: Int32 { return 8 }
    var minChannelAutotranslationLevel: Int32 { return 3 }
    var minGroupProfileIconLevel: Int32 { return 7 }
    var minGroupEmojiStatusLevel: Int32 { return 8 }
    var minGroupWallpaperLevel: Int32 { return 9 }
    var minGroupCustomWallpaperLevel: Int32 { return 9 }
    var minGroupEmojiPackLevel: Int32 { return 9 }
    var minGroupAudioTranscriptionLevel: Int32 { return 9 }
}
