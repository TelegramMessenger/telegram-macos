import ApiCredentials
import Foundation
import PlatformServices
import FeatureScreensUI
import Postbox
import TelegramUtils
import SwiftSignalKit
import Colors; import ImageDecodeXPC
import TelegramTheme
import LoomUI
#if DEBUG
import LoomTools
#endif
import LoomTelegram
import AppAnalytics
import LoomCore
import LoomTelegramAPI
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
        return StoryVolumeLoomMenu.present(menu, event: event, for: anchor, media: loomMenuMedia)
            || StoryViewerLoomMenus.present(menu, event: event, for: anchor, media: loomMenuMedia)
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

    libraries.implementAction("app.exportTheme") { args, _ in
        let palette = theme.colors.withUpdatedWallpaper(theme.wallpaper.paletteWallpaper)
        guard let name = args.first?.asString else { return exportPalette(palette: palette.withUpdatedName(theme.cloudTheme?.title ?? palette.name)) }
        exportPalette(palette: palette.withUpdatedName(name)) { path in
            if let path { Platform.current.workspace.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        }
    }
    accountAction("app.pickQuickReaction") { context, args, call in
        guard let id = args.first?.text, let anchor = (call.origin as? LoomView)?.popoverAnchor(id: id) else { return }
        let picked: (TelegramMediaFile) -> Void = { file in
            SettingsNotices.show("reactionPicked", [file.stickerText.map(Value.string) ?? .null, .int(Int(file.fileId.id)), .bool(context.isPremium)], context: context)
        }
        LoomScreens.popover("premium.status", for: anchor, context: context, state: ["mode": .string("reaction")], native: ["reactionCallback": picked])
    }
    libraries.implementAction("app.shareImage") { args, call in
        guard args.count == 4, let context = account(call), let window = window(call), let text = args[3].asString, text.utf8.count <= 4096 else { return }
        _ = AppLibrary.renderImage(args, call) { image in
            guard let file = image.flatMap(AppLibrary.writePNG), let share = LoomScreens.modal("share.modal", context: context, native: ["share": LoomShareObject(context, path: file.path, link: text)]) else { return }
            LoomScreens.present(share, for: window)
        }
    }
    accountAction("navigate.faq") { context, _, _ in openFaq(context: context) }
    accountAction("navigate.forward") { context, args, call in
        let parts = args[0].text.split(separator: ":").map(String.init)
        guard parts.count >= 3, let peer = Int64(parts[1]).map(PeerId.init) else { return }
        let origin = (call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: peer)
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }
        if parts[0] == "message", parts.count == 4, let namespace = Int32(parts[2]), let id = Int32(parts[3]) {
            context.pushChat(peer, focus: .init(messageId: MessageId(peerId: peer, namespace: namespace, id: id)), analyticsContext: origin)
        } else if parts[0] == "story", parts.count == 3, let id = Int32(parts[2]) {
            StoryModalController.ShowSingleStory(context: context, storyId: .init(peerId: peer, id: id), initialId: nil, analyticsContext: origin, waiting: ambientInlineWait(context.window))
        }
    }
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
