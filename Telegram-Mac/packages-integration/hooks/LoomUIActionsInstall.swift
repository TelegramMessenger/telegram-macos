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
import AppWiring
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
import TelegramContext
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
    AppLibrary.install(libraries)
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
    accountAction("navigate.savedPreview") { context, args, _ in
        guard !context.isFrozen, let id = args.first.flatMap({ Int64($0.text) }) else { return }
        ChatListRowItem.previewSavedChat(peerId: context.peerId, threadId: id, context: context)
    }
    accountAction("navigate.savedWindow") { context, _, _ in
        if !context.isFrozen { AppActions.perform(.chatListOpenPeerInNewWindow, context, context.peerId) }
    }
    accountAction("ui.pickStatusEmoji") { context, args, call in
        guard args.count == 2, let view = call.origin as? LoomView, let anchor = view.popoverAnchor(id: args[1].text) else { return }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: LoomScreenController.owner(of: view)?.analyticsContext ?? Analytics.shared.unresolvedContext())
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        guard let picker = AppEmojiPicker(context, mode: .status, ignorePremium: true, glassSurface: true, analyticsScreen: .appEmojiPicker, analyticsContext: origin, sendAnimatedEmoji: { sticker, _, _, _, _ in
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let presentation = current.beginPresentation()
            defer { presentation.end() }
            call.send(args[0].text, [.string(String(sticker.file.fileId.id))])
            LoomPopovers.closeAll(in: context.window)
        }) else { return }
        LoomPopovers.show(picker.controller, for: anchor)
    }
    accountAction("ui.insertEmoji") { context, args, call in
        guard args.count >= 2, let view = call.origin as? LoomView, let anchor = view.popoverAnchor(id: args[1].text) else { return }
        let event = args.count > 2 ? args[2].asString : nil
        let input = LoomRichInputControl.find(in: view, id: args[0].text)
        guard input != nil || event != nil else { return }
        guard let picker = AppEmojiPicker(context, ignorePremium: true, analyticsScreen: .appEmojiPicker, sendEmoji: { [weak input] text, _ in
            if let event { call.send(event, [.string(text), .null]) } else { input?.insert(.init(string: text)) }
        }, sendAnimatedEmoji: { [weak input] sticker, _, _, _, _ in
            let file = sticker.file._parse()
            let text = file.customEmojiText ?? file.stickerText ?? clown
            if let event { call.send(event, [.string(text), .string(String(file.fileId.id))]) } else { input?.insert(.animated(file, text: text)) }
        }) else { return }
        LoomPopovers.show(picker.controller, for: anchor)
    }
    accountAction("app.pickQuickReaction") { context, args, call in
        guard let id = args.first?.text, let anchor = (call.origin as? LoomView)?.popoverAnchor(id: id) else { return }
        let picked: (TelegramMediaFile) -> Void = { file in
            SettingsNotices.show("reactionPicked", [file.stickerText.map(Value.string) ?? .null, .int(Int(file.fileId.id)), .bool(context.isPremium)], context: context)
        }
        LoomScreens.popover("premium.status", for: anchor, context: context, state: ["mode": .string("reaction")], native: ["reactionCallback": picked])
    }
    libraries.implementAsync("app.previewLocation") { args, call in
        guard let context = account(call), let address = args.first?.asString, !address.isEmpty, address.utf8.count <= 1024 else { return call.reply(.bool(false)) }
        let signal = LocationNavigation.preview(context, address: address)
        let disposable = (signal |> deliverOnMainQueue |> take(1)).start(next: { preview in
            guard let preview, let window = window(call) else { return call.reply(.bool(false)) }
            LoomScreens.present(preview, for: window)
            call.reply(.bool(true))
        }, completed: { call.reply(.bool(false)) })
        call.onCancel { disposable.dispose() }
    }
    libraries.implementAsync("ui.pickStorageExceptions") { args, call in
        let categories: [String: CacheStorageSettings.PeerStorageCategory] = ["privateChats": .privateChats, "groups": .groups, "channels": .channels, "stories": .stories]
        guard args.count == 2, let context = account(call), let category = categories[args[0].text] else { return call.reply(.null) }
        call.waiveTimeout()
        let excluded = Set((args[1].asList ?? []).compactMap { Int64($0.text).map(PeerId.init) })
        var picked = false
        guard let modal = LoomScreens.modal("share.modal", context: context, native: ["share": DataUsageAddExceptionCallbackObject(context, category: category, excluded: excluded, callback: { peerIds in
            picked = true
            call.reply(.list(peerIds.map { .string(String($0.toInt64())) }))
            return .complete()
        }), "completion": { (_: Bool) in
            if !picked { call.reply(.null) }
        }]) else { return call.reply(.null) }
        LoomScreens.present(modal, for: context.window)
    }
    libraries.implementAction("ui.pickLocation") { args, call in
        guard args.count == 3, let context = account(call) else { return }
        let current = args[1].asDouble.flatMap { lat in args[2].asDouble.flatMap { PlatformCoordinate(latitude: lat, longitude: $0) } }
        LocationNavigation.showBusinessPicker(context: context, current: current) { call.send(args[0].text, [.double($0.latitude), .double($0.longitude)]) }
    }
    libraries.implementAsync("app.geocode") { args, call in
        guard args.count == 2, let lat = args[0].asDouble, let lon = args[1].asDouble else { return call.reply(.string("")) }
        let disposable = (LocationNavigation.reverseGeocodeAddress(latitude: lat, longitude: lon) |> deliverOnMainQueue).startStandalone(next: { call.reply(.string($0 ?? "")) })
        call.onCancel { disposable.dispose() }
    }
    libraries.implementAction("app.shareImage") { args, call in
        guard args.count == 4, let context = account(call), let window = window(call), let text = args[3].asString, text.utf8.count <= 4096 else { return }
        _ = AppLibrary.renderImage(args, call) { image in
            guard let file = image.flatMap(AppLibrary.writePNG), let share = LoomScreens.modal("share.modal", context: context, native: ["share": LoomShareObject(context, path: file.path, link: text)]) else { return }
            LoomScreens.present(share, for: window)
        }
    }
    accountAction("account.add") { context, _, _ in context.sharedContext.beginNewAuth(testingEnvironment: Platform.current.input.currentEvent?.modifiers.contains(.command) == true) }
    accountAction("account.logout") { context, _, _ in
        _ = logoutFromAccount(id: context.account.id, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).start()
        FastSettings.clear_uuid(context.account.id.int64)
    }
    libraries.implementSource("account.canAdd") { _, call, update in
        guard let context = account(call) else { return {} }
        let disposable = (context.sharedContext.activeAccountsWithInfo |> deliverOnMainQueue).start(next: { update(.bool($0.accounts.count < 3)) })
        return { disposable.dispose() }
    }
    accountAction("navigate.changePhone") { context, _, _ in
        LoomScreens.open("settings.phone.intro", context: context, presentation: .modal)
    }
    libraries.implementAsync("account.logoutWarning") { _, call in
        guard let context = account(call) else { call.reply(.null); return }
        guard #available(macOS 10.15, *) else { call.reply(.record(["balance": .null])); return }
        let disposable = (WalletUI.walletLogoutWarningBalance(walletContext: context.walletContext, appConfiguration: context.appConfiguration) |> take(1) |> deliverOnMainQueue).start(next: { call.reply(.record(["balance": $0.map { .int(Int($0)) } ?? .null])) }, completed: { call.reply(.null) })
        call.onCancel { disposable.dispose() }
    }
    accountAction("navigate.faq") { context, _, _ in openFaq(context: context) }
    libraries.implementAction("navigate.communityRequests") { _, call in communityDialogs(call)?.openRequests() }
    libraries.implementAction("navigate.editCommunity") { _, call in communityDialogs(call)?.edit() }
    libraries.implementAction("ui.pickCommunityChat") { args, call in communityDialogs(call)?.pick(args[0].text, call) }
    libraries.implementAction("navigate.addCommunityChat") { args, call in if let peer = communityPeer(args) { communityDialogs(call)?.add(peer) } }
    accountAction("navigate.communityForum") { context, args, _ in
        if let peer = communityPeer(args) { ForumUI.open(peer, addition: false, context: context, fullWidth: true) }
    }
    libraries.implementAction("navigate.communityChat") { args, call in
        guard let peer = communityPeer(args) else { return }
        var message: MessageId?
        if args.count >= 3, let id = Int32(args[1].text), let namespace = Int32(args[2].text) {
            message = MessageId(peerId: peer, namespace: namespace, id: id)
        }
        communityDialogs(call)?.open(peer, message: message, thread: args.count == 4 ? Int64(args[3].text) : nil)
    }
    libraries.implementAction("navigate.taggedMessages") { args, call in communityDialogs(call)?.showTagged(args[0].text, mine: args[1].isTruthy) }
    libraries.implementAction("ui.communityChatMenu") { args, call in
        if let peer = communityPeer(args) { communityDialogs(call)?.menu(peer, search: false, call: call) }
    }
    libraries.implementAction("ui.communitySearchMenu") { args, call in
        if let peer = communityPeer(args) { communityDialogs(call)?.menu(peer, search: true, call: call) }
    }
    libraries.implementAction("ui.rowMenuPick") { args, call in communityDialogs(call)?.select(args[0], hover: false) }
    libraries.implementAction("ui.rowMenuHover") { args, call in communityDialogs(call)?.select(args[0], hover: true) }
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
    accountAction("navigate.invite") { context, args, call in
        guard let hash = args.first?.asString, !hash.isEmpty, hash.utf8.count <= 256 else { return }
        weak var target = window(call)
        execute(inapp: .joinchat(link: "", hash, context: context, callback: { peerId, _, _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                context.pushChat(peerId)
                if let target { LoomModals.closeAll(in: target) }
            }
        }))
    }
    accountAction("navigate.giftCode") { context, args, _ in
        guard let slug = args.first?.asString, !slug.isEmpty, slug.utf8.count <= 256 else { return }
        execute(inapp: .gift(link: "", slug: slug, context: context))
    }
    accountAction("navigate.aiChat") { context, _, _ in openAIAssistantChat(context) }
    accountAction("navigate.pushChat") { context, args, call in
        guard args.count == 2, let raw = Int64(args[0].text), (0..<(1 << 59)).contains(raw) else { return }
        let peer = PeerId(raw), switcher = call.ownerScreen?.screenId == "quick.switcher", animated = !switcher || context.layout == .single
        let link = context.username(inLink: args[1].text, peerId: peer)
        let message = link?.postId.map { MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: $0) }
        context.openChat(.peer(peer), focus: .init(messageId: message), additional: !switcher, animated: animated, style: animated ? nil : ViewControllerStyle.none)
    }
    accountAction("navigate.openTopic") { context, args, _ in
        guard args.count == 2, let raw = Int64(args[0].text), (0..<(1 << 59)).contains(raw), let thread = Int64(args[1].text) else { return }
        _ = ForumUI.openTopic(thread, peerId: PeerId(raw), context: context, animated: true)
    }
    accountAction("navigate.plugins") { context, _, _ in SettingsPluginHooks.open?(context) }
    accountAction("navigate.loomDeveloper") { context, _, _ in if DeveloperLoomTools.showsInGeneralSettings { LoomDeveloperWindow.open(context: context) } }
    libraries.implementAction("navigate.external") { args, _ in execute(inapp: .external(link: args[0].text, false)) }
    accountAction("navigate.username") { context, args, _ in
        guard !args[0].text.isEmpty else { return }
        _ = (namedPeer(args[0].text, context: context) |> deliverOnMainQueue).start(next: { peer in
            if let peer { context.pushChat(peer.id) }
        })
    }
    libraries.implementSource("media.audio") { args, call, update in
        guard let context = account(call) else { return {} }
        guard args.first?.isTruthy != false else { update(.record(LoomAudioObserver.record(nil))); return {} }
        let observer = LoomAudioObserver(update)
        let disposable = (context.sharedContext.inlineAudioController |> deliverOnMainQueue).start(next: { observer.attach($0) })
        return { disposable.dispose(); observer.attach(nil) }
    }
    accountAction("media.playOrPause") { context, args, call in
        guard let key = args.first?.text else { return }
        if let id = LoomAudioObserver.messageId(key), let controller = context.sharedContext.getAudioPlayer(), controller.playOrPause(id) { return }
        call.send("audioNotQueued", [.string(key)])
    }
    libraries.implementAction("navigate.createChannel") { _, call in account(call)?.composeCreateChannel() }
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

private func communityDialogs(_ call: LoomCall) -> CommunityDialogs? {
    call.host()
}

private func communityPeer(_ args: [Value]) -> PeerId? {
    guard let id = args.first.flatMap({ Int64($0.text) }), (0..<(1 << 59)).contains(id) else { return nil }
    return PeerId(id)
}
