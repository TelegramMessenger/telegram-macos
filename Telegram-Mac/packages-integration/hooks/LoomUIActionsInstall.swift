import Foundation
import PlatformServices
import FeatureScreensUI
import SwiftSignalKit
import Colors; import ImageDecodeXPC
import LoomUI
#if DEBUG
import LoomTools
#endif
import LoomTelegram
import LoomCore
import TelegramCoreBackend
import SettingsUI
import InputDataUI
import TelegramCore
import ChatExportUI
import ChatUI
import ChatModeTypes
import InputTextView
import ChatListUI
import WalletUI
import StarsUI

let telegramLoomLibraries: LoomLibraries = {
    let libraries = LoomTelegramLibraries.registry()
    #if DEBUG
    libraries.stubs = { LoomLiveStubs.shared?.libraries }
    #endif
    let account = LoomAppDataInstall.account, window = AppCall.stageWindow
    func accountAction(_ name: String, _ body: @escaping (AccountContext, [Value], LoomCall) -> Void) {
        libraries.implementAction(name) { args, call in if let context = account(call) { body(context, args, call) } }
    }
    AppLibrary.install(libraries, walletBalance: { context in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { return .single(nil) }
        return WalletUI.walletLogoutWarningBalance(walletContext: context.walletContext, appConfiguration: context.appConfiguration)
    })
    LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: window, account: account, menu: { call in
        let context = account(call)
        return ((context?.loomUI ?? telegramLoomUI).context, LoomMediaControl.menuFactory(context))
    }))

    accountAction("navigate.aiChat") { context, _, _ in openAIAssistantChat(context) }
    accountAction("navigate.loomDeveloper") { context, _, _ in if DeveloperLoomTools.showsInGeneralSettings { LoomDeveloperWindow.open(context: context) } }
    LoomAppDataInstall.install(libraries)
    #if !APP_STORE
    LoomDeveloperTools.install(in: libraries)
    #endif
    return libraries
}()
