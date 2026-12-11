import FeatureNavigation
import InputDataUI
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum WebAppLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("webapp.transferdata", bundle: .module) { context, arguments in
            guard let peer = arguments.native("peer", as: EnginePeer.self),
                  let storedKeys = arguments.native("storedKeys", as: [WebAppSecureStorage.ExistingKey].self) else {
                return nil
            }
            let completion = arguments.native("completion", as: ((String?) -> Void).self) ?? { _ in }
            return WebAppTransferLoomLibrary.make(context: context, bot: peer, storedKeys: storedKeys, completion: completion)
        }
        LoomScreenRegistry.register("webapp.popup", bundle: .module)
        LoomScreenRegistry.registerScreen("webapp.emojistatus_permission", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context,
                  let bot = arguments.native("bot", as: EnginePeer.self),
                  let account = arguments.native("account", as: EnginePeer.self) else {
                return nil
            }
            return WebAppEmojiStatusPermissionLoomLibrary.make(context: context, bot: bot, account: account)
        }
        AppActions.register(.featureOpenMainMiniApp) { context, bot in
            BrowserStateContext.get(context).open(tab: .mainapp(bot: bot, source: .generic))
        }
        AppActions.register(.featureHasOpenMiniApps) { context, _ in
            BrowserStateContext.get(context).fullState()
                |> map { $0.opened.contains { $0.data.peer != nil } }
                |> distinctUntilChanged
        }
        AppActions.register(.featureBringMiniAppsToFront) { context, _ in
            BrowserStateContext.get(context).browser?.makeKeyAndOrderFront()
        }
    }
}
