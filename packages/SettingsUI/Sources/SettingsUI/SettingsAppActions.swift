import Cocoa
import AppAnalytics
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import ThemeSettings
import ColorPalette
import ChatModeTypes
import InAppSettings

public extension AppAction where Input == (Int32, ([PeerId]) -> Signal<Never, NoError>), Output == Void {
    static var settingsShowApplyAutoremoveToExisting: Self { .init("settings.showApplyAutoremoveToExisting") }
}

public extension AppAction where Input == ((Bool) -> Void), Output == Void {
    static var settingsWithWalletAvailability: Self { .init("settings.withWalletAvailability") }
}

public extension AppAction where Input == Void, Output == Bool {
    static var settingsHasWallet: Self { .init("settings.hasWallet") }
}

public extension AppAction where Input == (Window, (() -> NSView?)?), Output == Void {
    static var settingsShowWallet: Self { .init("settings.showWallet") }
}

public extension AppAction where Input == Void, Output == Signal<Int64?, NoError> {
    static var settingsWalletBalance: Self { .init("settings.walletBalance") }
}

public extension AppAction where Input == Void, Output == Signal<String?, NoError> {
    static var settingsDictatorStatus: Self { .init("settings.dictatorStatus") }
}

public extension AppAction where Input == Void, Output == Void {
    static var settingsDictatorOpen: Self { .init("settings.dictatorOpen") }
    static var settingsPrefetchQrStudio: Self { .init("settings.prefetchQrStudio") }
    static var settingsOpenFaq: Self { .init("settings.openFaq") }
}

public extension AppAction where Input == (() -> NSView?)?, Output == Void {
    static var settingsShowMultigift: Self { .init("settings.showMultigift") }
}

public extension AppAction where Input == ((() -> NSView?)?, AnalyticsContext), Output == Void {
    static var settingsOpenQrStudio: Self { .init("settings.openQrStudio") }
}

public extension AppAction where Input == SettingsFeatureIntro, Output == Void {
    static var settingsShowFeatureIntro: Self { .init("settings.showFeatureIntro") }
}

public extension AppAction where Input == (SettingsStarsCurrency, (() -> NSView?)?), Output == Void {
    static var settingsShowStarsList: Self { .init("settings.showStarsList") }
}

public extension AppAction where Input == Peer, Output == ViewController? {
    static var settingsMakePassportController: Self { .init("settings.makePassportController") }
    static var settingsMakeSelectColorController: Self { .init("settings.makeSelectColorController") }
}

public extension AppAction where Input == Void, Output == ViewController? {
    static var settingsMakeBusinessChatbotController: Self { .init("settings.makeBusinessChatbotController") }
}

public extension AppAction where Input == SettingsPremiumSource, Output == ViewController? {
    static var settingsMakePremiumBoardingController: Self { .init("settings.makePremiumBoardingController") }
}

public extension AppAction where Input == (SettingsPremiumSource, Bool, Window, (() -> NSView?)?), Output == Void {
    static var settingsShowPremiumBoarding: Self { .init("settings.showPremiumBoarding") }
}

public extension AppAction where Input == (PeerId, AnyHashable, InteractionContentViewProtocol?), Output == Void {
    static var settingsShowPhotosGallery: Self { .init("settings.showPhotosGallery") }
}

public extension AppAction where Input == (AttachMenuBot, AnalyticsContext), Output == Void {
    static var settingsOpenWebBot: Self { .init("settings.openWebBot") }
}

public extension AppAction where Input == (String, TelegramMediaWebpage, String?), Output == Void {
    static var settingsOpenInstantView: Self { .init("settings.openInstantView") }
}

public extension AppAction where Input == String, Output == Signal<SettingsCachedInstantPage?, NoError> {
    static var settingsCachedInstantPage: Self { .init("settings.cachedInstantPage") }
}

public extension AppAction where Input == (String, TelegramMediaWebpage?), Output == Signal<Void, NoError> {
    static var settingsUpdateCachedInstantPage: Self { .init("settings.updateCachedInstantPage") }
}

public extension AppAction where Input == String, Output == Void {
    static var settingsShareLink: Self { .init("settings.shareLink") }
}

public extension AppAction where Input == Date, Output == Void {
    static var settingsUpdateBirthday: Self { .init("settings.updateBirthday") }
}

public extension AppAction where Input == (NavigationViewController, PeerId), Output == Void {
    static var settingsOpenPeerInfo: Self { .init("settings.openPeerInfo") }
}

public extension AppAction where Input == (Window, String, Bool, Bool, Set<PeerId>), Output == Signal<[PeerId], NoError> {
    static var settingsSelectPrivacyPeers: Self { .init("settings.selectPrivacyPeers") }
}

public extension AppAction where Input == (TelegramTheme, ColorPalette?, Bool), Output == Signal<Never, Void> {
    static var settingsDownloadAndApplyCloudTheme: Self { .init("settings.downloadAndApplyCloudTheme") }
}

public extension AppAction where Input == NSString, Output == AppearanceInAppLink {
    static var settingsInAppLink: Self { .init("settings.inAppLink") }
}

public extension AppAction where Input == Void, Output == Signal<CloudThemesCachedData, NoError> {
    static var settingsCloudThemes: Self { .init("settings.cloudThemes") }
}

public extension AppAction where Input == ([MessageAttribute], String, CGFloat, Bool, Bool), Output == NSAttributedString {
    static var settingsApplyMessageEntities: Self { .init("settings.applyMessageEntities") }
}

public extension AppAction where Input == String, Output == String {
    static var settingsFormatPhoneNumber: Self { .init("settings.formatPhoneNumber") }
}

public extension AppAction where Input == (SelectivePrivacySettings, SelectivePrivacySettingsKind), Output == Void {
    static var settingsUpdatePrivacy: Self { .init("settings.updatePrivacy") }
}

public extension AppAction where Input == ChatLocation, Output == ViewController {
    static var settingsMakeChatController: Self { .init("settings.makeChatController") }
}

public extension AppAction where Input == (NavigationViewController, PeerId, Bool), Output == Void {
    static var settingsPushPeerInfo: Self { .init("settings.pushPeerInfo") }
}

public extension AppAction where Input == AccountRecordId, Output == Void {
    static var settingsOpenAccount: Self { .init("settings.openAccount") }
}

public extension AppAction where Input == Account, Output == Signal<Int32, NoError> {
    static var settingsAccountUnreadCount: Self { .init("settings.accountUnreadCount") }
}

public extension AppAction where Input == Void, Output == ViewController {
    static var settingsMakeChatListFiltersListController: Self { .init("settings.makeChatListFiltersListController") }
}

public extension AppAction where Input == (Bool, StoryInitialIndex?, Bool, AnalyticsContext), Output == Void {
    static var settingsShowStories: Self { .init("settings.showStories") }
}

public extension AppAction where Input == (Date, (Date) -> Void), Output == ModalViewController? {
    static var settingsMakeBirthdayCalendarController: Self { .init("settings.makeBirthdayCalendarController") }
}

public extension AppAction where Input == SettingsPremiumLimit, Output == Void {
    static var settingsShowPremiumLimit: Self { .init("settings.showPremiumLimit") }
}

public enum SettingsAvatarVideoState: Equatable {
    case start(thumb: String)
    case progress(Float)
    case complete(thumb: String, video: String, keyFrame: Double?)
    case error
}

public extension AppAction where Input == (String, String, (Signal<(SettingsAvatarVideoState, NSImage?), NoError>) -> Void), Output == Void {
    static var settingsSelectVideoAvatar: Self { .init("settings.selectVideoAvatar") }
}

public struct SettingsAvatarConstructorSelection {
    public let apply: (@escaping (Signal<NSImage, NoError>) -> Void, @escaping (Signal<(SettingsAvatarVideoState, NSImage?), NoError>) -> Void) -> Void

    public init(apply: @escaping (@escaping (Signal<NSImage, NoError>) -> Void, @escaping (Signal<(SettingsAvatarVideoState, NSImage?), NoError>) -> Void) -> Void) {
        self.apply = apply
    }
}

public extension AppAction where Input == (Window, (SettingsAvatarConstructorSelection) -> Void), Output == Void {
    static var settingsShowAvatarConstructor: Self { .init("settings.showAvatarConstructor") }
}

public extension AppAction where Input == (URL, CGImage, (URL) -> Void, () -> Void), Output == ModalViewController? {
    static var settingsMakeSquareCircleEditImageModal: Self { .init("settings.makeSquareCircleEditImageModal") }
}

public extension AppAction where Input == (URL, (URL) -> Void, (ModalViewController?) -> Void), Output == Void {
    static var settingsLoadSquareCircleEditImageModal: Self { .init("settings.loadSquareCircleEditImageModal") }
}

public enum SettingsAppActions {
    public static func openQrStudioObserved(_ context: any AccountContextProtocol, _ morphSource: (() -> NSView?)?, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.settingsOpenQrStudio, context, (morphSource, analyticsContext))
    }

    public static func openWebBotObserved(_ context: any AccountContextProtocol, _ bot: AttachMenuBot, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: bot.peer.id, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.settingsOpenWebBot, context, (bot, origin))
    }

    public static func showStoriesObserved(_ context: any AccountContextProtocol, _ isHidden: Bool, _ initialId: StoryInitialIndex?, _ singlePeer: Bool, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: initialId?.peerId ?? context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.settingsShowStories, context, (isHidden, initialId, singlePeer, origin))
    }
}
