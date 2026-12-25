import ApiCredentials
import Foundation
import PlatformServices
import FeatureScreensUI
import Postbox
import SwiftSignalKit
import Colors; import ImageDecodeXPC
import TelegramTheme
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
import StatisticsUI
import StoriesUI

let telegramLoomLibraries: LoomLibraries = {
    let libraries = LoomTelegramLibraries.registry()
    #if DEBUG
    libraries.stubs = { LoomLiveStubs.shared?.libraries }
    #endif
    LoomAppMenuHooks.customPresenter = { menu, options in
        guard let event = options.event, let anchor = options.anchor else { return false }
        return StoryVolumeLoomMenu.present(menu, event: event, for: anchor, media: LoomMediaControl.menuFactory(nil))
            || StoryViewerLoomMenus.present(menu, event: event, for: anchor, media: LoomMediaControl.menuFactory(nil))
    }
    let account = LoomAppDataInstall.account, window = AppCall.stageWindow
    func accountAction(_ name: String, _ body: @escaping (AccountContext, [Value], LoomCall) -> Void) {
        libraries.implementAction(name) { args, call in if let context = account(call) { body(context, args, call) } }
    }
    AppLibrary.install(libraries, walletBalance: { context in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { return .single(nil) }
        return WalletUI.walletLogoutWarningBalance(walletContext: context.walletContext, appConfiguration: context.appConfiguration)
    })
    libraries.implementSource("device.systemName") { _, _, update in
        update(.string(ApiEnvironment.systemDeviceModel ?? ""))
        return {}
    }
    LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: window, account: account, menu: { call in
        let context = account(call)
        return ((context?.loomUI ?? telegramLoomUI).context, LoomMediaControl.menuFactory(context))
    }))

    accountAction("navigate.faq") { context, _, _ in openFaq(context: context) }
    accountAction("navigate.aiChat") { context, _, _ in openAIAssistantChat(context) }
    accountAction("navigate.plugins") { context, _, _ in SettingsPluginHooks.open?(context) }
    accountAction("navigate.loomDeveloper") { context, _, _ in if DeveloperLoomTools.showsInGeneralSettings { LoomDeveloperWindow.open(context: context) } }
    LoomAppDataInstall.install(libraries)
    #if !APP_STORE
    libraries.implementSource("aiTools.state") { _, _, update in
        let tools = LoomDeveloperTools.shared
        update(tools.state)
        return tools.observe { update(tools.state) }
    }
    libraries.implementAction("aiTools.setEnabled") { args, _ in LoomDeveloperTools.shared.setEnabled(args.first?.isTruthy ?? false) }
    libraries.implementAsync("aiTools.remove") { args, call in
        guard let name = args.first?.asString else { return call.reply() }
        do {
            try LoomDeveloperTools.shared.remove(name)
            call.reply()
        } catch {
            call.fail(.string(error.localizedDescription))
        }
    }
    libraries.implementAction("aiTools.copySetup") { args, _ in if let client = args.first?.asString { _ = LoomDeveloperMCPLaunch.copy(client) } }
    libraries.implementAsync("aiTools.addToClaude") { _, call in
        let result = LoomDeveloperMCPLaunch.addToClaudeDesktop()
        LoomDeveloperMCPLaunch.claudeAdded = result == .added || result == .alreadyAdded
        switch result {
        case .added: call.reply(.string("added"))
        case .alreadyAdded: call.reply(.string("already"))
        case .notInstalled: call.reply(.string("missing"))
        case .unreadable, .failed: call.reply(.string("failed"))
        }
    }
    #endif
    return libraries
}()
