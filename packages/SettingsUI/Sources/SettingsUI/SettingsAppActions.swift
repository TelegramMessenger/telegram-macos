import Foundation
import AppAnalytics
import Postbox
import SwiftSignalKit
import LoomUI; import PlatformServices
import TelegramContext
import TelegramCore
import TelegramUtils
import ColorPalette
import LoomCore
import InputDataUI

public extension AppAction {
    static var settingsWithWalletAvailability: AppAction<(Bool) -> Void, Void> { .init("settings.withWalletAvailability") }
    static var settingsHasWallet: AppAction<Void, Bool> { .init("settings.hasWallet") }
    static var settingsShowWallet: AppAction<(PlatformWindow, (() -> LoomHost?)?), Void> { .init("settings.showWallet") }
    static var settingsWalletBalance: AppAction<Void, Signal<Int64?, NoError>> { .init("settings.walletBalance") }
    static var settingsDictatorStatus: AppAction<Void, Signal<Value?, NoError>> { .init("settings.dictatorStatus") }
    static var settingsDictatorOpen: AppAction<Void, Void> { .init("settings.dictatorOpen") }
    static var settingsPrefetchQrStudio: AppAction<Void, Void> { .init("settings.prefetchQrStudio") }
    static var settingsOpenQrStudio: AppAction<((() -> LoomHost?)?, AnalyticsContext), Void> { .init("settings.openQrStudio") }
    static var settingsShowStarsList: AppAction<(SettingsStarsCurrency, (() -> LoomHost?)?), Void> { .init("settings.showStarsList") }
    static var settingsShowPremiumBoarding: AppAction<(SettingsPremiumSource, Bool, PlatformWindow, (() -> LoomHost?)?), Void> { .init("settings.showPremiumBoarding") }
    static var settingsShowPhotosGallery: AppAction<(PeerId, AnyHashable, InteractionContentViewProtocol?), Void> { .init("settings.showPhotosGallery") }
    static var settingsOpenWebBot: AppAction<(AttachMenuBot, AnalyticsContext), Void> { .init("settings.openWebBot") }
    static var settingsOpenInstantView: AppAction<(String, TelegramMediaWebpage, String?), Void> { .init("settings.openInstantView") }
    static var settingsCachedInstantPage: AppAction<String, Signal<SettingsCachedInstantPage?, NoError>> { .init("settings.cachedInstantPage") }
    static var settingsUpdateCachedInstantPage: AppAction<(String, TelegramMediaWebpage?), Signal<Void, NoError>> { .init("settings.updateCachedInstantPage") }
    static var settingsSelectPrivacyPeers: AppAction<(PlatformWindow, String, Bool, Bool, Set<PeerId>), Signal<[PeerId], NoError>> { .init("settings.selectPrivacyPeers") }
    static var settingsDownloadAndApplyCloudTheme: AppAction<(TelegramTheme, ColorPalette?, Bool), Signal<Never, Void>> { .init("settings.downloadAndApplyCloudTheme") }
    static var settingsInAppLink: AppAction<NSString, AppearanceInAppLink> { .init("settings.inAppLink") }
    static var settingsCloudThemes: AppAction<Void, Signal<CloudThemesCachedData, NoError>> { .init("settings.cloudThemes") }
    static var settingsUpdatePrivacy: AppAction<(SelectivePrivacySettings, SelectivePrivacySettingsKind), Void> { .init("settings.updatePrivacy") }
    static var settingsPushPeerInfo: AppAction<(LoomNavigationHost, PeerId, Bool), Void> { .init("settings.pushPeerInfo") }
    static var settingsOpenAccount: AppAction<AccountRecordId, Void> { .init("settings.openAccount") }
    static var settingsAccountUnreadCount: AppAction<Account, Signal<Int32, NoError>> { .init("settings.accountUnreadCount") }
    static var settingsShowStories: AppAction<(Bool, StoryInitialIndex?, Bool, AnalyticsContext), Void> { .init("settings.showStories") }
    static var settingsSelectVideoAvatar: AppAction<(String, String, (Signal<(SettingsAvatarVideoState, LoomPixelImage?), NoError>) -> Void), Void> { .init("settings.selectVideoAvatar") }
    static var settingsShowAvatarConstructor: AppAction<(PlatformWindow, (SettingsAvatarConstructorSelection) -> Void), Void> { .init("settings.showAvatarConstructor") }
}

public enum SettingsAvatarVideoState: Equatable {
    case start(thumb: String)
    case progress(Float)
    case complete(thumb: String, video: String, keyFrame: Double?)
    case error
}

public struct SettingsAvatarConstructorSelection {
    public let apply: (@escaping (Signal<LoomPixelImage, NoError>) -> Void, @escaping (Signal<(SettingsAvatarVideoState, LoomPixelImage?), NoError>) -> Void) -> Void

    public init(apply: @escaping (@escaping (Signal<LoomPixelImage, NoError>) -> Void, @escaping (Signal<(SettingsAvatarVideoState, LoomPixelImage?), NoError>) -> Void) -> Void) {
        self.apply = apply
    }
}

enum SettingsAppActions {
    static func openQrStudioObserved(_ context: any AccountContextProtocol, _ morphSource: (() -> LoomHost?)?, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.settingsOpenQrStudio, context, (morphSource, analyticsContext))
    }

    static func openWebBotObserved(_ context: any AccountContextProtocol, _ bot: AttachMenuBot, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: bot.peer.id, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.settingsOpenWebBot, context, (bot, origin))
    }

    static func showStoriesObserved(_ context: any AccountContextProtocol, _ isHidden: Bool, _ initialId: StoryInitialIndex?, _ singlePeer: Bool, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: initialId?.peerId ?? context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.settingsShowStories, context, (isHidden, initialId, singlePeer, origin))
    }
}
