import HiddenChats
import Foundation
import InAppSettings
import LockdownMode
import PlatformServices

extension PlatformWebStore {
    static func account(isDefault: Bool, profile: UUID?) -> PlatformWebStore {
        isDefault ? .shared : profile.map(PlatformWebStore.profile) ?? .shared
    }

    static func miniApp(account: PlatformWebStore, isPrivateSpace: Bool, isHiddenBot: Bool) -> PlatformWebStore {
        isPrivateSpace || isHiddenBot ? .ephemeral : account
    }

    static func account(_ id: Int64) -> PlatformWebStore {
        guard #available(macOS 14.0, *) else { return .shared }
        let isDefault = DeviceSettings.isDefaultAccount(id)
        return .account(isDefault: isDefault, profile: isDefault ? nil : AccountPreferences(id).webProfile())
    }

    static func tab(_ data: BrowserTabData.Data, account id: Int64, visibility: HiddenChatsVisibility) -> PlatformWebStore {
        guard let bot = data.peer else { return .account(id) }
        return .miniApp(account: .account(id), isPrivateSpace: visibility.isPrivate, isHiddenBot: visibility.hiddenPeerIds.contains(bot.id))
    }
}

extension PlatformWebViewSetup {
    static func telegramPage(_ scripts: [PlatformWebScript], store: PlatformWebStore = .shared) -> PlatformWebViewSetup {
        let setup = PlatformWebViewSetup(messageName: "performAction", store: store)
        (setup.scripts, setup.isInspectable) = (scripts, DeviceSettings.debugWebApp)
        LockdownMode.applyWebLockdown(to: setup)
        return setup
    }
}
