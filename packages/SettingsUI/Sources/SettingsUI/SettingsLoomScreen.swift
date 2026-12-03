import AlertsUI
import AppKit
import ColorPalette
import Foundation
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import TGUIKit
import SwiftSignalKit

public func settingsLoomScreen(_ id: String) -> LoomScreenSource {
    .bundled(id: id, bundle: .module)
}

public enum NotificationAuthorizationStatus: Int {
    case notDetermined = 0
    case denied = 1
    case authorized = 2
    case provisional = 3
}

public extension AppAction where Input == Void, Output == Void {
    static var hiddenChatsOpen: Self { .init("hiddenChats.open") }
    static var hiddenChatsLeave: Self { .init("hiddenChats.leave") }
    static var developerUpdateGraphicContext: Self { .init("developer.updateGraphicContext") }
}

public extension AppAction where Input == Void, Output == Signal<Bool, NoError> {
    static var hiddenChatsIsPrivate: Self { .init("hiddenChats.isPrivate") }
}

public extension AppAction where Input == Void, Output == Signal<NotificationAuthorizationStatus, NoError> {
    static var notificationAuthorizationStatus: Self { .init("notifications.authorizationStatus") }
}

public extension AppAction where Input == (NavigationViewController, PeerId), Output == Void {
    static var blockedPeersOpenPeerInfo: Self { .init("blockedPeers.openPeerInfo") }
}

public enum SettingsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("settings.privacy", bundle: .module) { context, arguments in
            PrivacySecurityLoomLibrary.make(context: context, initialSettings: arguments.native("initialSettings"), twoStep: arguments.native("twoStep"))
        }
        LoomScreenRegistry.register("settings.blocked", bundle: .module) { context, _ in
            BlockedPeersLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.register("settings.developer", bundle: .module) { context, _ in
            DeveloperLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.register("settings.general", bundle: .module) { context, _ in
            GeneralSettingsLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.register("settings.language", bundle: .module) { context, _ in
            LanguageLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.register("settings.litemode", bundle: .module)
        LoomScreenRegistry.register("settings.lockdown", bundle: .module) { context, _ in
            LockdownLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.registerScreen("settings.logout", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            let libraries = LogoutLoomLibrary.make(context: context)
            return LoomScreenConfiguration(libraries: libraries)
        }
        LoomScreenRegistry.register("settings.notifications", bundle: .module) { context, _ in
            let libraries = NotificationsLoomLibrary.make(context: context)
            libraries.useFullHeaderConfirmations(fallbackWindow: context.window)
            return libraries
        }
        LoomScreenRegistry.register("settings.notificationsound", bundle: .module) { context, arguments in
            NotificationSoundLoomLibrary.make(
                context: context,
                tone: arguments.native("tone", as: Signal<PeerMessageSound, NoError>.self),
                updateTone: arguments.native("updateTone", as: ((PeerMessageSound) -> Void).self)
            )
        }
        LoomScreenRegistry.register("settings.personalchannel", bundle: .module)
        LoomScreenRegistry.register("settings.reactionnotifications", bundle: .module) { context, _ in
            NotificationsLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.register("settings.username", bundle: .module) { context, _ in
            UsernameLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.register("settings.autoremove", bundle: .module) { context, arguments in
            GlobalAutoremoveLoomLibrary.make(
                context: context,
                privacy: arguments.native("privacy", as: AccountPrivacySettings.self),
                updated: arguments.native("updated", as: ((Int32, Bool) -> Void).self) ?? { _, _ in }
            )
        }
        LoomScreenRegistry.register("settings.archive", bundle: .module) { context, arguments in
            ArchiveSettingsLoomLibrary.make(
                context: context,
                privacy: arguments.native("privacy", as: GlobalPrivacySettings.self),
                update: arguments.native("update", as: ((GlobalPrivacySettings) -> Void).self) ?? { _ in }
            )
        }
        LoomScreenRegistry.register("settings.privacy.messages", bundle: .module) { context, arguments in
            guard let noPaidMessages = arguments.native("noPaidMessages", as: SelectivePrivacySettings.self),
                  let globalSettings = arguments.native("globalSettings", as: GlobalPrivacySettings.self) else {
                return nil
            }
            let updated = arguments.native("updated", as: ((SelectivePrivacySettings, GlobalPrivacySettings) -> Void).self) ?? { _, _ in }
            return MessagesPrivacyLoomLibrary.make(context: context, noPaidMessages: noPaidMessages, globalSettings: globalSettings, updated: updated)
        }
        LoomScreenRegistry.registerScreen("settings.privacy.messages.price", bundle: .module, requiresAccount: true) { _, _ in
            LoomScreenConfiguration(
                libraries: MessagesPrivacyLoomLibrary.makePriceEditor()
            )
        }
        LoomScreenRegistry.registerScreen("settings.newtheme", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            let palette = arguments.native("palette", as: ColorPalette.self) ?? theme.colors.withUpdatedWallpaper(theme.wallpaper.paletteWallpaper)
            return LoomScreenConfiguration(
                libraries: NewThemeLoomLibrary.make(context: context, palette: palette)
            )
        }
        LoomScreenRegistry.registerScreen("settings.language.suggestion", bundle: .module, requiresAccount: true) { environment, arguments in
            guard let context = arguments.context, let info = arguments.native("suggestionInfo", as: SuggestedLocalizationInfo.self) else {
                return nil
            }
            let suggestion = LanguageSuggestion(info)
            let title = suggestion.localized("Suggest.Localization.Header")
            return LoomScreenConfiguration(
                environment: SuggestionLocalizationLoomLibrary.environment(environment),
                state: ["layout": SuggestionLocalizationLoomLibrary.layout(title: title)],
                libraries: SuggestionLocalizationLoomLibrary.make(context: context, suggestion: suggestion),
                modal: { screen, interactions, size in
                    interactions?.shadowAsContentMask = false
                    let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
                    screen.modalBottomInset = 0
                    modal.usesLoomStandardChrome = true
                    modal.onAppear = { modal in
                        modal.screen.set("layout", SuggestionLocalizationLoomLibrary.layout(title: title))
                        modal.screen.loomView?.usesWindowPointerForPressTarget = { element in
                            ["current", "en", "other"].contains(element.style.id)
                        }
                    }
                    return modal
                }
            )
        }
        LoomScreenRegistry.registerScreen("settings.themepreview", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let source = arguments.native("source", as: ThemePreviewSource.self) else {
                return nil
            }
            return ThemePreviewLoomLibrary.make(context: context, source: source)
        }
        LoomScreenRegistry.registerScreen("settings.cancelreset", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context,
                  let phone = arguments.native("phone", as: String.self) ?? arguments.state["phone"]?.asString,
                  let data = arguments.native("data", as: CancelAccountResetData.self) else {
                return nil
            }
            return LoomScreenConfiguration(
                libraries: CancelResetAccountLoom.libraries(context: context, phone: phone, data: data)
            )
        }
        func languagePreviewEnvironment(_ environment: LoomUIEnvironment) -> LoomUIEnvironment {
            environment.derived {
                var context = environment.refreshTheme()
                let fonts = theme.fonts
                context.theme.nativeFonts["languagePreviewBody"] = fonts.normal(11.5)
                context.theme.nativeFonts["languagePreviewBody.bold"] = fonts.font(.bold, 11.5)
                return context
            }
        }
        LoomScreenRegistry.registerScreen("settings.languagepreview", bundle: .module, requiresAccount: true) { environment, arguments in
            guard let context = arguments.context, let info = arguments.native("info", as: LocalizationInfo.self) else {
                return nil
            }
            return LoomScreenConfiguration(
                environment: languagePreviewEnvironment(environment),
                libraries: LocalizationPreviewLoomLibrary.make(context: context, info: info),
                modal: { screen, interactions, size in
                    let modal = LoomModalController(screen, modalInteractions: interactions, size: size, keepsHeaderEdgeVisible: true)
                    modal.usesLoomStandardChrome = true
                    return modal
                }
            )
        }
        LoomScreenRegistry.register("settings.twostep", bundle: .module) { context, arguments in
            let presentController = arguments.native("presentController", as: ((ViewController, Bool, Bool) -> Void).self) ?? { controller, _, animated in
                let navigation = context.bindings.rootNavigation()
                if !animated {
                    navigation.stackInsert(controller, at: navigation.stackCount)
                } else {
                    navigation.push(controller)
                }
            }
            return TwoStepLoomLibrary.make(context: context, presentController: presentController)
        }
        LoomScreenRegistry.register("settings.notificationcategory", bundle: .module) { context, arguments in
            guard let category = arguments.native("category", as: NotificationSettingsCategory.self)
                ?? arguments.state["category"]?.asString.flatMap(NotificationSettingsCategory.init(rawValue:)) else { return nil }
            let exceptionsContext = arguments.native("exceptionsContext", as: NotificationExceptionsContext.self) ?? NotificationExceptionsContext(context: context)
            let libraries = NotificationCategoryLoomLibrary.make(context: context, category: category, exceptionsContext: exceptionsContext)
            libraries.useFullHeaderConfirmations(fallbackWindow: context.window)
            return libraries
        }
        LoomScreenRegistry.registerScreen("settings.notificationexception", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context,
                  let peerId = arguments.native("peerId", as: PeerId.self)
                ?? arguments.state["peer"]?.asString.flatMap(Int64.init).map({ PeerId($0) }),
                  let category = arguments.native("category", as: NotificationSettingsCategory.self),
                  let exceptionsContext = arguments.native("exceptionsContext", as: NotificationExceptionsContext.self) else {
                return nil
            }
            return LoomScreenConfiguration(
                libraries: NotificationExceptionLoomLibrary.make(context: context, peerId: peerId, category: category, exceptionsContext: exceptionsContext)
            )
        }
        LoomScreenRegistry.register("settings.chatautodelete", bundle: .module) { context, arguments in
            guard let peer = arguments.native("peer", as: (any Peer).self) else {
                return nil
            }
            return AutoremoveMessagesLoomLibrary.make(context: context, peer: peer)
        }
        LoomScreenRegistry.register("settings.editAccountInfo", bundle: .module) { context, arguments in
            let push = arguments.native("push", as: ((ViewController) -> Void).self) ?? { context.bindings.rootNavigation().push($0) }
            return EditAccountInfoLoomLibrary.make(context: context, push: push)
        }
        LoomScreenRegistry.register("settings.autonight", bundle: .module) { context, _ in
            AutoNightLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.registerScreen("developer.loomconsent", bundle: .module) { environment, arguments in
            LoomScreenConfiguration(environment: environment, state: arguments.state)
        }
        LoomScreenRegistry.registerScreen("developer.loomsources", bundle: .module) { environment, arguments in
            LoomScreenConfiguration(
                environment: environment,
                state: arguments.state,
                media: arguments.native("media", as: LoomNativeControlFactory.self),
                configure: { ($0 as? LoomModalController)?.usesLoomPresentationSurface = true }
            )
        }
        LoomScreenRegistry.registerScreen("settings.about", bundle: .module) { environment, _ in
            LoomScreenConfiguration(
                environment: environment.derived {
                    var context = environment.refreshTheme()
                    let fonts = theme.fonts
                    context.theme.nativeFonts["aboutText"] = fonts.medium(.header)
                    context.theme.nativeFonts["aboutText.medium"] = fonts.medium(.text)
                    context.theme.nativeFonts["aboutText.regular"] = fonts.normal(.text)
                    return context
                },
                state: AboutLoomLibrary.state(),
                libraries: AboutLoomLibrary.make(),
                configure: { ($0 as? LoomModalController)?.usesLoomPresentationSurface = true }
            )
        }
        LoomScreenRegistry.registerScreen("settings.appupdate", bundle: .module) { _, arguments in
            let libraries = arguments.native("libraries", as: LoomLibraries.self)
            let modal = arguments.native("modal", as: Bool.self) ?? false
            return LoomScreenConfiguration(
                libraries: libraries,
                meta: modal ? ["presentation": .string("modal")] : [:]
            )
        }
    }
}
