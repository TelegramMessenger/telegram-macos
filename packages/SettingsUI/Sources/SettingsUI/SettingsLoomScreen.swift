import ColorPalette
import HiddenChats
import HiddenSpace
import InputDataUI
import LoomCore
import LoomUI
import TelegramCore
import TelegramContext
import TelegramTheme
import LoomAppKit
import SwiftSignalKit
public func settingsLoomScreen(_ id: String) -> LoomScreenSource { .bundled(id: id, bundle: .module) }

func settingsConfirmations(_ window: Window?) -> LoomLibraries {
    let libraries = LoomLibraries()
    libraries.useFullHeaderConfirmations(fallbackWindow: window)
    return libraries
}
public enum NotificationAuthorizationStatus: Int {
    case notDetermined = 0
    case denied = 1
    case authorized = 2
    case provisional = 3
}

public extension AppAction where Input == Void, Output == Void {
    static var hiddenChatsLeave: Self { .init("hiddenChats.leave") }
}

public extension AppAction where Input == Void, Output == Signal<NotificationAuthorizationStatus, NoError> {
    static var notificationAuthorizationStatus: Self { .init("notifications.authorizationStatus") }
}

public enum SettingsLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("hiddenchats.phrase", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            return LoomScreenConfiguration(state: ["spaceActions": .bool(HiddenChatsContext.context(for: context.account).isPrivate), "minLength": .int(HiddenSpacePhrase.minimumLength)])
        }
        LoomScreenRegistry.registerScreen("settings.privacy", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            let settings = AccountPrivacySession(context: context, initialSettings: arguments.native("initialSettings"), twoStep: arguments.native("twoStep"))
            return LoomScreenConfiguration(state: ["groupedSecurity": .bool(LoomSkinHost.token("accountInfoLayout", screen: "settings.privacy") == 1)], configure: { controller in
                _ = (controller as? LoomScreenController)?.hostObject("account.privacy") { settings }
            })
        }
        LoomScreenRegistry.register("settings.skins", bundle: .module)
        LoomScreenRegistry.register("settings.blocked", bundle: .module)
        LoomScreenRegistry.registerScreen("settings.developer", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            return LoomScreenConfiguration(configure: { controller in
                _ = (controller as? LoomScreenController)?.hostObject("developer.settings") { DeveloperPreferences(context) }
            })
        }
        LoomScreenRegistry.register("settings.general", bundle: .module)
        LoomScreenRegistry.register(KeyboardShortcutsCatalog.screenID, bundle: .module)
        LoomScreenRegistry.registerScreen("settings.accent_color", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let update = arguments.native("update", as: ((PaletteAccentColor) -> Void).self) else { return nil }
            return accentPicker(context: context, updateColor: update)
        }
        LoomScreenRegistry.registerScreen("settings.appearance", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            return AppearanceAssets(context: context).configuration(section: arguments.native("themeSection"))
        }
        LoomScreenRegistry.register("settings.aitools", bundle: .module)
        LoomScreenRegistry.register("settings.language", bundle: .module)
        LoomScreenRegistry.register("hiddenchats.about", bundle: .module)
        LoomScreenRegistry.register("settings.litemode", bundle: .module)
        LoomScreenRegistry.register("settings.lockdown", bundle: .module)
        LoomScreenRegistry.register("settings.lockdown.intro", bundle: .module)
        LoomScreenRegistry.register("settings.logout", bundle: .module) { context, _ in settingsConfirmations(context.window) }
        LoomScreenRegistry.register("settings.notifications", bundle: .module) { context, _ in settingsConfirmations(context.window) }
        LoomScreenRegistry.register("settings.notificationsound", bundle: .module)
        LoomScreenRegistry.register("settings.personalchannel", bundle: .module)
        LoomScreenRegistry.register("settings.reactionnotifications", bundle: .module)
        LoomScreenRegistry.register("settings.username", bundle: .module) { context, _ in settingsConfirmations(context.window) }
        LoomScreenRegistry.register("settings.autoremove", bundle: .module)
        LoomScreenRegistry.register("settings.privacy.payment", bundle: .module)
        LoomScreenRegistry.register("settings.archive", bundle: .module)
        LoomScreenRegistry.register("settings.archive.guide", bundle: .module)
        LoomScreenRegistry.registerScreen("settings.privacy.selective", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            return arguments.native("rule", as: PrivacyRuleInput.self)?.configuration(context)
        }
        LoomScreenRegistry.registerScreen("settings.privacy.exceptions", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            return arguments.native("exceptions", as: PrivacyExceptions.self)?.configuration(context)
        }
        LoomScreenRegistry.registerScreen("settings.privacy.messages", bundle: .module, requiresAccount: true) { _, arguments in
            guard let original = arguments.native("noPaidMessages", as: SelectivePrivacySettings.self),
                  let settings = arguments.native("globalSettings", as: GlobalPrivacySettings.self) else { return nil }
            let updated = arguments.native("updated", as: ((SelectivePrivacySettings, GlobalPrivacySettings) -> Void).self)
            let draft = MessageFeeExceptions(original, settings, updated)
            return LoomScreenConfiguration(state: ["initial": ["selection": settings.nonContactChatsPrivacy.loomSelection, "exceptionCounts": selectivePrivacyPeerUsers(draft.peers)]], configure: { controller in
                _ = (controller as? LoomScreenController)?.hostObject("feeExceptions") { draft }
            })
        }
        LoomScreenRegistry.registerScreen("settings.privacy.messages.price", bundle: .module, requiresAccount: true) { _, _ in
            LoomScreenConfiguration()
        }
        LoomScreenRegistry.register("settings.newtheme", bundle: .module)
        LoomScreenRegistry.register("settings.language.suggestion", bundle: .module)
        LoomScreenRegistry.registerScreen("appearance.edittheme", bundle: .module, requiresAccount: true) { environment, arguments in
            guard let context = arguments.context, let cloud = arguments.native("theme", as: TelegramTheme.self),
                  let initial = arguments.native("initial", as: TelegramPresentationTheme.self) else { return nil }
            return AppearanceThemeDraft(context: context, cloud: cloud, editing: initial).editor(environment)
        }
        LoomScreenRegistry.registerScreen("settings.themepreview", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let theme = arguments.native("theme", as: TelegramTheme.self) else {
                return nil
            }
            return AppearanceThemeDraft(context: context, cloud: theme).configuration()
        }
        LoomScreenRegistry.register("settings.cancelreset", bundle: .module)
        LoomScreenRegistry.register("settings.languagepreview", bundle: .module)
        registerTwoStepScreens()
        LoomScreenRegistry.register("settings.notificationcategory", bundle: .module) { context, _ in settingsConfirmations(context.window) }
        LoomScreenRegistry.register("settings.notificationexception", bundle: .module)
        LoomScreenRegistry.register("settings.chatautodelete", bundle: .module)
        LoomScreenRegistry.register("settings.editAccountName", bundle: .module)
        LoomScreenRegistry.registerScreen("settings.editAccountInfo", bundle: .module, requiresAccount: true) { _, arguments in
            arguments.context.map(ProfileMedia.configuration)
        }
        LoomScreenRegistry.register("settings.autonight", bundle: .module)
        LoomScreenRegistry.registerScreen("developer.loomconsent", bundle: .module) { environment, arguments in
            LoomScreenConfiguration(environment: environment, state: arguments.state)
        }
        LoomScreenRegistry.registerScreen("settings.aitools.pair", bundle: .module) { environment, arguments in
            LoomScreenConfiguration(environment: environment, state: arguments.state)
        }
        LoomScreenRegistry.registerScreen("developer.loomsources", bundle: .module) { environment, arguments in
            LoomScreenConfiguration(
                environment: environment,
                state: arguments.state,
                media: arguments.native("media", as: LoomNativeControlFactory.self)
            )
        }
        LoomScreenRegistry.registerScreen("settings.about", bundle: .module) { _, _ in
            LoomScreenConfiguration()
        }
        LoomScreenRegistry.registerScreen("settings.appupdate", bundle: .module) { _, arguments in
            LoomScreenConfiguration(meta: arguments.native("modal", as: Bool.self) == true ? ["presentation": .string("modal")] : [:])
        }
    }
}
