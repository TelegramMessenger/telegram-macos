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
    static var settingsShowWallet: AppAction<(PlatformWindow, (() -> LoomHost?)?), Void> { .init("settings.showWallet") }
    static var settingsWalletBalance: AppAction<Void, Signal<Int64?, NoError>> { .init("settings.walletBalance") }
    static var settingsDictatorStatus: AppAction<Void, Signal<Value?, NoError>> { .init("settings.dictatorStatus") }
    static var settingsDictatorOpen: AppAction<Void, Void> { .init("settings.dictatorOpen") }
    static var settingsDownloadAndApplyCloudTheme: AppAction<(TelegramTheme, ColorPalette?, Bool), Signal<Never, Void>> { .init("settings.downloadAndApplyCloudTheme") }
    static var settingsCloudThemes: AppAction<Void, Signal<CloudThemesCachedData, NoError>> { .init("settings.cloudThemes") }
    static var settingsUpdatePrivacy: AppAction<(SelectivePrivacySettings, SelectivePrivacySettingsKind), Void> { .init("settings.updatePrivacy") }
    static var settingsOpenAccount: AppAction<AccountRecordId, Void> { .init("settings.openAccount") }
    static var settingsAccountUnreadCount: AppAction<Account, Signal<Int32, NoError>> { .init("settings.accountUnreadCount") }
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
        AppActions.perform(.featureOpenQrStudio, context, (context.peerId, morphSource, analyticsContext))
    }

    static func openWebBotObserved(_ context: any AccountContextProtocol, _ bot: AttachMenuBot, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: bot.peer.id, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.featureOpenAttachMenuBot, context, (bot, origin))
    }

    static func showStoriesObserved(_ context: any AccountContextProtocol, _ isHidden: Bool, _ initialId: StoryInitialIndex?, _ singlePeer: Bool, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: initialId?.peerId ?? context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        context.showStories(initialId, isHidden: isHidden, singlePeer: singlePeer, analyticsContext: origin)
    }
}
