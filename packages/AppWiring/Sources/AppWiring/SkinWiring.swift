import ChatListUI
import ChatModeTypes
import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomUpdates
import SettingsUI
import TelegramContext
import TelegramEngineBackend

private protocol SkinDrawerShell: MainShell {
    var hasNewsTab: Bool { get }
    func showContacts()
    func showNews(inChatPane: Bool)
}

extension AppShell: SkinDrawerShell {}

public extension AppData {
    static let skins: (LoomAppDataAppHooks.SkinCatalog, (String) -> Void, (LoomCall, String, String, String) -> Void) = (TelegramSkins.shared.observeCatalog, TelegramSkins.shared.choose, { call, action, id, name in
        guard TelegramSkins.makesOwn else { return }
        TelegramSkins.shared.manage(action, id: id, name: name, context: AppCall.account(call), window: AppCall.window(call))
    })
}

public extension AppScreenUpdates {
    func installWithSkins() {
        TelegramSkins.verify = { [stamp, verify] bytes, signature in
            guard let key = stamp.publicKey.flatMap({ Data(base64Encoded: $0) }), key.count == 32, signature.count == 64 else { return false }
            return verify(Data("Telegram macOS Official Skin v1\0".utf8) + bytes, signature, key)
        }
        TelegramSkins.launchStamp = { [stamp] in stamp.launch }
        TelegramSkins.navigate = Self.open
        TelegramSkins.hasNews = { ($0.mainShell as? any SkinDrawerShell)?.hasNewsTab == true }
        TelegramSkins.shared.install(resolver)
        prelude.restoresStaleLaunchIndex = TelegramSkins.restoresStaleLaunchPackage
        install { store in
            store.validateSkin = { TelegramSkins.shared.validateDownloadedOfficial($0, data: $1, signature: $2) }
            store.onSkins = { TelegramSkins.shared.officialSkinsChanged() }
            TelegramSkins.downloaded = { store.skin(id: $0) }
            TelegramSkins.downloadedIDs = { store.skinIDs }
            TelegramSkins.downloadedProblem = { store.reportSkin(id: $0, problem: $1) }
            DeveloperLoomUpdates.status = { store.status }
        }
    }

    func launch() {
        TelegramSkins.shared.launch()
        prelude.launch()
    }

    private static func open(_ context: any AccountContextProtocol, to destination: String) {
        guard let main = context.mainShell as? any SkinDrawerShell else { return }
        switch destination {
        case "story": AppActions.perform(.featureShowStoryCreator, context, (context.window, nil, nil))
        case "secret": context.composeCreateSecretChat()
        case "group": context.composeCreateGroup()
        case "channel": context.composeCreateChannel()
        case "saved": context.pushChat(context.peerId)
        case "calls": main.showCalls()
        case "settings": main.showPreferences()
        case "news", "newsFeed": main.showNews(inChatPane: destination == "newsFeed")
        case "contacts": main.showContacts()
        default: break
        }
    }
}
