import InputDataUI
import LoomAppKit
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public enum WebAppLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("webapp.sharemessage", bundle: .module, requiresAccount: true, make: shareMessage)
        LoomScreenRegistry.registerScreen("webapp.transferdata", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let peer = arguments.native("peer", as: EnginePeer.self),
                  let storedKeys = arguments.native("storedKeys", as: [WebAppSecureStorage.ExistingKey].self) else {
                return nil
            }
            let completion = arguments.native("completion", as: ((String?) -> Void).self) ?? { _ in }
            let result = OneShot(completion, onDeinit: { nil })
            let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(20) })
            avatars.update([peer._asPeer()])
            return LoomScreenConfiguration(state: ["model": .record([
                "bot": WebAppLoomPeer.model(peer._asPeer()),
                "botId": .int(Int(peer.id.toInt64())),
                "accounts": .list(storedKeys.map { .record(["name": .string($0.accountName), "timestamp": .int(Int($0.timestamp))]) })
            ])], images: avatars, onResult: { value in
                guard let index = value.asInt, storedKeys.indices.contains(index) else { return }
                result.finish(storedKeys[index].uuid)
            })
        }
        LoomScreenRegistry.register("webapp.popup", bundle: .module)
        LoomScreenRegistry.registerScreen("webapp.emojistatus_permission", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context,
                  let bot = arguments.native("bot", as: EnginePeer.self),
                  let account = arguments.native("account", as: EnginePeer.self) else {
                return nil
            }
            let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(10) })
            avatars.update([account._asPeer()])
            return LoomScreenConfiguration(state: ["data": .record([
                "ready": true, "bot": .string(bot._asPeer().displayTitle), "name": .string(account._asPeer().displayTitle),
                "avatar": .string(LoomPeerAvatars.name(account.id))
            ])], images: avatars)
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
