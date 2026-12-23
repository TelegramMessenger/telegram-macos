import ApiCredentials
import Cocoa
import CoreLocation
import FeatureScreensUI
import Postbox
import TelegramUtils
import TelegramMedia
import SwiftSignalKit
import LoomAppKit; import PlatformLoom; import Colors; import FoundationUtils; import ImageDecodeXPC
import TelegramTheme
import ColorPalette
import TelegramIconsTheme
import LoomUI
import LoomCompilerXPC
#if DEBUG
import LoomTools
#endif
import LoomTelegram
import Loom2D
import Loom3D
import LoomAudio
import ModelPreviewCore
import AppAnalytics
import LockdownDialogs
import LoomCore
import LoomTelegramAPI
import TelegramCoreBackend
import SettingsUI
import FeatureNavigation
import InputDataUI
import TelegramCore
import LocalAnimations
import InlineStickerLayer
import ChatExportUI
import ChatUI
import ChatModeTypes
import InputTextView
import InputView
import AIAssistantUI
import CurrencyFormat
import TelegramCallsCore
import ChatListUI
import HiddenChats
import PasscodeCore
import TelegramContext
import BuildConfig
import BusinessUI
import WalletUI
import StarsUI
import StatisticsUI
import DataUsageUI
import StoriesUI
import NewsUI
import PremiumUI
import PeerModerationUI

private var loomScreenOverrides: URL? {
    #if DEBUG
    if let directory = ProcessInfo.processInfo.environment["TG_LOOM_OVERRIDES"], !directory.isEmpty {
        return URL(fileURLWithPath: directory, isDirectory: true)
    }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Telegram Loom Screens")
    #else
    var flavour = Bundle.main.infoDictionary?["TGLoomFlavour"] as? String ?? "app"
    if flavour.isEmpty || !flavour.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) { flavour = "app" }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Telegram Loom Customizations", isDirectory: true).appendingPathComponent(flavour, isDirectory: true)
    #endif
}

private var loomRequiresSignedOverrides: Bool {
    #if DEBUG
    return ProcessInfo.processInfo.environment["TG_LOOM_SIGNED_OVERRIDES"] == "1"
    #else
    return true
    #endif
}

private var loomOverrideTrust: LoomTrust {
    #if DEBUG
    if let directory = ProcessInfo.processInfo.environment["TG_LOOM_OVERRIDES"], !directory.isEmpty { return .app }
    #endif
    return .user
}

private let loomOverrideSigner = LoomOverrideSigner {
    guard #available(macOS 10.15, *), let group = try? PasscodeEnvironment.shared.sharedAccessGroup() else { return nil }
    let key = readDatabaseDeviceKey(service: PasscodeKeychainScope.service("org.telegram.loom.override-key.v1"), account: "overrides", accessGroup: group, create: true, keychain: .system())
    return key.status == .available ? key.key : nil
}

private let interfaceDirectionDisposable = MetaDisposable()

func installInterfaceDirection() {
    #if DEBUG
    let forced = ProcessInfo.processInfo.environment["TG_RTL_INTERFACE"].map { $0 == "1" }
    #else
    let forced: Bool? = nil
    #endif
    let signal = combineLatest(queue: .mainQueue(), languageSignal, FastSettings.rightToLeftInterfaceEnabledSignal)
    interfaceDirectionDisposable.set(signal.start(next: { language, enabled in
        let codes = [language.primaryLanguage.languageCode, language.baseLanguageCode, language.pluralizationCode]
        applyInterfaceDirection(forced ?? (enabled && FastSettings.isRightToLeftLanguage(codes)))
    }))
}

func applyInterfaceDirection(_ rightToLeft: Bool) {
    guard LoomView.interfaceRightToLeft != rightToLeft else { return }
    LoomView.setInterfaceRightToLeft(rightToLeft)
    Window.trafficLightsOnRight = rightToLeft
    NSApp?.windows.forEach { markNeedsLayout($0.contentView) }
}

private func markNeedsLayout(_ view: NSView?) {
    guard let view else { return }
    view.needsLayout = true
    view.subviews.forEach(markNeedsLayout)
}

func installLoomHostFonts() {
    func install(_ fonts: LoomFontFamily) {
        LoomTextMetrics.setHostFonts { size, weight in fonts.font(size, weight: weight) }
    }
    install(presentation.fonts)
    _ = presentationThemeSignal.start(next: { install($0.fonts) })
}

private func registerMenuIconNames() {
    for sticker in MenuIconFrames.stickers {
        let image = NSImage(size: MenuIconFrames.size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let transform = context.userSpaceToDeviceSpaceTransform
            let scale = max(1, min(3, Int(hypot(transform.a, transform.b).rounded())))
            guard let template = MenuIconFrames.template(sticker, scale: scale) else { return false }
            context.draw(template, in: rect)
            return true
        }
        image.setName(sticker.rawValue)
    }
}

func installLoomEngines() {
    installLoomHostFonts()
    registerMenuIconNames()
    LoomImageNames.named = TelegramVectorIcons.bundledNamed
    LoomSkinHost.bundledIcons = bundledIconsContext
    InlineStickerLayerHooks.install(InlineStickerLayerHooks(loomTheme: { telegramLoomUI.refreshTheme().theme }))
    TelegramPeerAvatars.resolver = { account, peerIds in
        combineLatest(TelegramEngine(account: account).data.subscribe(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) })), HiddenChatsContext.context(for: account).visibility)
        |> map { peers, visibility in peerIds.compactMap { id in id == account.peerId || visibility.allowsActivity(from: id) ? peers[id]??._asPeer() : nil } }
    }
    TelegramPeerAvatars.install()
    LoomPeerAvatars.inlineAvatarProvider = { TelegramInlinePeerAvatar(account: $0, peer: $1, side: $2) }
    LoomScreenController.defaultLayers = .init(claims: { $0.style.image.hasPrefix(LoomEmojiStatusLayer.prefix) }, make: { element, screen in
        guard let context = screen.account as? AccountContext else { return nil }
        return LoomEmojiStatusLayer.make(element, avatars: screen.images as? LoomPeerLookup, context: context)
    })
    LoomShaders.allowsDocumentPrograms = false
    installLoomAppMenu()
    installLoomSandboxNatives()
    LoomModalView.installWindowEscapeHandler = { window, handleEscape in
        guard let window = window as? Window else { return nil }
        let owner = NSObject()
        window.set(escape: { _ in handleEscape(); return .invoked }, with: owner, priority: .modal)
        return { [weak window] in window?.removeAllHandlers(for: owner) }
    }
    LoomModalView.isExternalOverlayRoot = LoomDocumentModal.isOverlayRoot
    LoomGlassWaves.enabled = { System.liquidGlass }
    LoomModalView.floatsAboveModals = { $0 is LoomFloatingAboveModals || $0.identifier?.rawValue == "floatingAboveModals" }
    LoomModalView.resolveWindowTarget = { window in
        guard let window = window as? Window else { return nil }
        let redirected = LoomModalView.windowRedirect?(window) as? Window ?? window
        let nativeOverlay = ModalOverlayPresentation.resolve(for: redirected)
        let target = nativeOverlay?.window ?? redirected
        let overlay = nativeOverlay.map {
            LoomModalOverlayPresentation.adopt(window: $0.window, main: $0.mainWindow, source: $0.hostWindow, retaining: $0, observeClosing: $0.observeClosing)
        }
        return .init(window: target, parent: LoomModalView.parentViewRedirect?(target), inset: target.modalInset, overlay: overlay)
    }
    Loom2D.install()
    Loom3D.install()
    LoomAudio.install()
    Loom3D.modelLoader = { name, completion in
        guard !name.contains("/"), !name.contains("\\"), !name.hasPrefix(".") else { completion(nil); return }
        let ext = (name as NSString).pathExtension.lowercased()
        let base = (name as NSString).deletingPathExtension
        func importFile(_ path: String) {
            ModelPreviewRemote.shared.importModel(path: path, fileExtension: ext) {
                if case let .success(data) = $0 { completion(data) } else { completion(nil) }
            }
        }
        if ModelPreviewFormat.importExtensions.contains(ext), let url = Bundle.main.url(forResource: base, withExtension: ext) {
            importFile(url.path)
            return
        }
        #if DEBUG
        if name == "hero.usdz" { completion(DemoCharacter3D.payload().encoded()); return }
        if name == DemoGLTF3D.name {
            let demo = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("loom-demo-" + DemoGLTF3D.name)
            if (try? DemoGLTF3D.glb().write(to: demo, options: .atomic)) != nil { importFile(demo.path); return }
        }
        #endif
        completion(nil)
    }
}

let telegramLoomLibraries: LoomLibraries = {
    let libraries = LoomTelegramLibraries.registry()
    #if DEBUG
    libraries.stubs = { LoomLiveStubs.shared?.libraries }
    #endif
    LoomAppMenuHooks.customPresenter = { menu, options in
        guard let event = options.event as? NSEvent, let anchor = options.anchor else { return false }
        return StoryVolumeLoomMenu.present(menu, event: event, for: anchor, media: loomMenuMedia)
            || StoryViewerLoomMenus.present(menu, event: event, for: anchor, media: loomMenuMedia)
    }
    let account = LoomAppDataInstall.account
    func window(_ call: LoomCall) -> Window? {
        LoomAppDataInstall.window(call) ?? (NSApp.mainWindow as? Window)
    }
    func renderImage(_ args: [Value], _ call: LoomCall, _ receive: @escaping (CGImage?) -> Void) -> () -> Void {
        guard args.count >= 3, let images = account(call)?.loomImages, let name = args[0].asString, images.handles(name),
              let width = args[1].asDouble, let height = args[2].asDouble, (1...4096).contains(width), (1...4096).contains(height) else {
            receive(nil)
            return {}
        }
        var pending: (LoomImageSource, LoomImageRequest?)?
        var finished = false
        let request = images.loadImage(name, size: CGSize(width: width, height: height), scale: 1) { image, final in
            guard !finished, image != nil || final else { return }
            finished = true
            pending = nil
            receive(image)
        }
        if !finished { pending = (images, request) }
        return {
            pending?.1?.cancel()
            pending = nil
        }
    }
    func writePNG(_ image: CGImage) -> URL? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("loom-image-\(UUID().uuidString).png")
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              (try? data.write(to: file, options: .atomic)) != nil else { return nil }
        return file
    }
    func page(_ args: [Value], _ call: LoomCall) -> (LoomScreenController, String, [String: Value])? {
        guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view), let id = args.first?.text, !id.isEmpty else { return nil }
        if args.count > 1, case let .record(record) = args[1] { return (screen, id, record.dictionary) }
        return (screen, id, [:])
    }
    func runConfirm(_ call: LoomCall, _ window: Window, _ args: [Value], offset: Int, onSuccess: @escaping () -> Void, onCancel: (() -> Void)? = nil) {
        let destructive = args.count > offset + 3 && args[offset + 3].isTruthy
        let cancel = args.count > offset + 4 && !args[offset + 4].text.isEmpty ? args[offset + 4].text : L.alert.cancel
        let ok = args.count > offset + 2 && !args[offset + 2].text.isEmpty ? args[offset + 2].text : L.alert.ok
        LoomAppUI.ask(args[offset + 1].text, title: args[offset] == .null ? appName : args[offset].text, ok: ok, cancel: cancel, destructive: destructive, fullHeader: call.ownerScreen?.meta["confirmLayout"] == "fullHeader", for: window) { answer in
            if answer.ok { onSuccess() } else { onCancel?() }
        }
    }
    func runChoose(_ call: LoomCall, _ window: Window, _ args: [Value], offset: Int, onSuccess: @escaping (Int) -> Void, onCancel: (() -> Void)? = nil) {
        let option = args[offset + 1].text.isEmpty ? nil : args[offset + 1].text
        let header = args.count > offset + 2 && !args[offset + 2].text.isEmpty ? args[offset + 2].text : appName
        let button = args.count > offset + 3 && !args[offset + 3].text.isEmpty ? args[offset + 3].text : L.alert.ok
        LoomAppUI.ask(args[offset].text, title: header, ok: button, third: option, fullHeader: call.ownerScreen?.meta["confirmLayout"] == "fullHeader", for: window) { answer in
            if answer.ok { onSuccess(answer.third ? 1 : 0) } else { onCancel?() }
        }
    }
    func accountAction(_ name: String, _ body: @escaping (AccountContext, [Value], LoomCall) -> Void) {
        libraries.implementAction(name) { args, call in if let context = account(call) { body(context, args, call) } }
    }
    func windowAction(_ name: String, _ body: @escaping (Window, [Value], LoomCall) -> Void) {
        libraries.implementAction(name) { args, call in if let window = window(call) { body(window, args, call) } }
    }
    func accountSource(_ name: String, _ body: @escaping (AccountContext, [Value], LoomCall, @escaping (Value) -> Void) -> () -> Void) {
        libraries.implementSource(name) { args, call, update in account(call).map { body($0, args, call, update) } ?? {} }
    }

    windowAction("ui.confirm") { window, args, call in runConfirm(call, window, args, offset: 1, onSuccess: { call.send(args[0].text, []) }) }
    libraries.implementAsync("ui.confirm") { args, call in
        guard let window = window(call), args.count >= 2 else { call.reply(.bool(false)); return }
        runConfirm(call, window, args, offset: 0, onSuccess: { call.reply(.bool(true)) }, onCancel: { call.reply(.bool(false)) })
    }
    windowAction("ui.confirmTable") { window, args, call in
        guard args.count == 6 else { return }
        let rows = (args[5].asList ?? []).compactMap { row -> ModalAlertData.TableRow? in
            guard case let .record(fields) = row else { return nil }
            let icon: ModalAlertData.TableRow.Icon?
            switch fields["currency"]?.asString {
            case "TON": icon = .init(key: "TON", image: TelegramThemeHooks.shared.image(.iconTonCurrency).precomposed(), accessibilityLabel: "TON")
            case "XTR": icon = .init(key: "XTR", image: TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(), accessibilityLabel: L.voiceOver.commonStars)
            default: icon = nil
            }
            return .init(title: fields["label"]?.text ?? "", value: fields["value"]?.text ?? "", valueLineLimit: 1, icon: icon)
        }
        let data = ModalAlertData(title: args[1].text, info: args[2].text, description: nil, ok: args[3].text, options: [], mode: .confirm(text: args[4].text, isThird: false), footer: ModalAlertData.Footer.table(id: "footer", rows: rows))
        showModalAlert(for: window, data: data, completion: { _ in call.send(args[0].text, []) })
    }
    windowAction("ui.choose") { window, args, call in runChoose(call, window, args, offset: 1, onSuccess: { call.send(args[0].text, [.int($0)]) }) }
    libraries.implementAsync("ui.choose") { args, call in
        guard let window = window(call), args.count >= 2 else { call.reply(.null); return }
        runChoose(call, window, args, offset: 0, onSuccess: { call.reply(.int($0)) }, onCancel: { call.reply(.null) })
    }
    libraries.implementAsync("ui.confirmOption") { args, call in
        guard let window = window(call), args.count >= 3 else { call.reply(.null); return }
        let spec: [String: Value] = ["title": args.count > 3 ? args[3] : .null, "text": args[0], "ok": args[1], "option": args[2], "checked": .bool(args.count > 4 && args[4].isTruthy)]
        LoomAsk.present(for: window, spec: .record(LoomRecord(spec)), appName: appName, images: nil) { answer in
            guard case let .record(fields) = answer, fields["ok"]?.isTruthy == true else { call.reply(.null); return }
            call.reply(fields["checked"] ?? .bool(false))
        }
    }
    libraries.implementAsync("ui.ask") { args, call in
        guard let window = window(call), let spec = args.first else { call.reply(LoomAsk.answer(button: "cancel", checked: false)); return }
        call.waiveTimeout()
        let origin = call.origin as? LoomView
        let screen = origin.flatMap(LoomScreenController.owner(of:))
        let host = LoomAskHost(owner: screen ?? origin, images: screen?.images, layers: screen?.layers, account: screen?.account,
                               trust: screen?.trust ?? origin?.trust ?? .untrusted, send: { call.send($0, $1) })
        LoomAsk.present(for: window, spec: spec, appName: appName, images: screen?.images, host: host) { call.reply($0) }
    }
    libraries.implementAction("ui.askUpdate") { args, call in
        guard let spec = args.first, let origin = call.origin as? LoomView else { return }
        LoomAsk.update(owner: LoomScreenController.owner(of: origin) ?? origin, spec: spec)
    }
    libraries.implementAction("ui.tooltip") { args, call in
        guard args.count >= 2, let view = call.origin as? LoomView else { return }
        let options = args.count > 2 ? args[2] : .null
        if let anchor = view.popoverAnchor(id: args[0].text) {
            LoomTooltipCall.show(at: .init(view: anchor, rect: anchor.bounds), text: args[1].text, options: options, call: call)
        } else if let asked = LoomAsk.anchor(args[0].text, owner: LoomScreenController.owner(of: view) ?? view) {
            LoomTooltipCall.show(at: .init(view: asked.view, rect: asked.rect), text: args[1].text, options: options, call: call)
        }
    }
    libraries.implementAction("ui.confirmOption") { args, call in
        guard let window = window(call), args.count >= 4 else { return }
        let header = args.count > 4 && args[4] != .null ? args[4].text : appName
        LoomAppUI.ask(args[1].text, title: header, ok: args[2].text, option: args[3].text, checked: args.count > 5 && args[5].isTruthy, for: window) { answer in
            if answer.ok { call.send(args[0].text, [.bool(answer.checked)]) }
        }
    }
    libraries.implementAction("ui.modal") { args, call in
        guard args.count >= 3, let (screen, id, state) = page(args, call), let context = account(call), let window = window(call) else { return }
        guard let modal = LoomScreens.modal(id, context: context, state: state, trust: screen.trust, onResult: { result in
            DispatchQueue.main.async { call.send(args[2].text, [result]) }
        }) else { return }
        if modal.screen.images == nil { modal.screen.images = screen.images }
        var options: LoomRecord = [:]
        if args.count > 3, case let .record(record) = args[3] { options = record }
        if let names = options["stickers"]?.asList {
            for name in names.prefix(100) {
                if let file = screen.stickerFiles.file(name.text) { modal.screen.stickerFiles.register(file) }
            }
        }
        let origin = call.origin as? LoomView
        let source = options["source"]?.asString.flatMap { id in origin.map { LoomModalSource.element(id, in: $0) } } ?? .automatic
        LoomScreens.present(modal, for: window, style: options["style"]?.asString.flatMap(LoomModalStyle.init(name:)) ?? .sheet, source: source)
    }
    libraries.implementAction("ui.forward") { args, call in
        guard args.count == 3, let (screen, id, state) = page(args, call), let context = account(call), let window = window(call) else { return }
        let result = screen.onResult
        let tag = args[2]
        LoomScreens.present(id, context: context, state: state, window: window, trust: screen.trust, onResult: { result?(.list([tag, $0])) })
        screen.leave()
    }
    libraries.implementAction("ui.pickContact") { args, call in
        guard args.count == 3, let context = account(call), let ids = args[2].asList else { return }
        let excluded = ids.compactMap { Int64($0.text).map(PeerId.init) }
        guard excluded.count == ids.count else { return }
        let selection = LoomPeerPicker.present(window: context.window, context: context, title: args[1].text, source: .contacts(settings: [.contacts, .remote, .excludeBots], excludePeerIds: excluded), limit: 1)
        _ = (selection |> take(1) |> deliverOnMainQueue).startStandalone(next: { peers in
            if let peer = peers.first { call.send(args[0].text, [.string(String(peer.toInt64()))]) }
        })
    }
    libraries.implementAction("ui.pickPeer") { args, call in
        guard (4...5).contains(args.count), let context = account(call), let target = window(call), let kinds = args[2].asList, let ids = args[3].asList else { return }
        let excluded = ids.compactMap { Int64($0.text).map(PeerId.init) }
        guard excluded.count == ids.count else { return }
        let options: [String: PeerPickerSettings] = ["contacts": .contacts, "bots": .bots, "groups": .groups, "channels": .channels, "remote": .remote]
        let settings = kinds.reduce(into: PeerPickerSettings()) { $0.formUnion(options[$1.text] ?? []) }
        _ = (LoomPeerPicker.present(window: target, context: context, title: args[1].text, source: .chats(settings: settings, excludePeerIds: excluded), limit: 1) |> take(1) |> mapToSignal { peerIds -> Signal<EnginePeer?, NoError> in
            guard let peerId = peerIds.first else { return .single(nil) }
            return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        } |> deliverOnMainQueue).startStandalone(next: { peer in
            if let peer { call.send(args[0].text, [.string(String(peer.id.toInt64())), .record(LoomPeerRecord.name(peer))] + args.dropFirst(4)) }
        })
    }
    accountAction("ui.pickMember") { context, args, call in
        guard args.count >= 3, let id = Int64(args[1].text).map(PeerId.init) else { return }
        let participants = Atomic<[PeerId: RenderedChannelParticipant]>(value: [:])
        let source: PeerPickerSource = id.namespace == Namespaces.Peer.CloudGroup ? .groupMembers(peerId: id, participants: participants) : .channelMembers(peerId: id, manager: context.peerChannelMemberCategoriesContextsManager, participants: participants)
        let pick = LoomPeerPicker.present(window: context.window, context: context, title: args[2].text, source: source, limit: 1, confirmation: { ids in
            PeerModerationLoomScreens.validateDemotableParticipant(context: context, participant: ids.first.flatMap { id in participants.with { $0[id] } })
        })
        _ = (pick |> then(.single([])) |> take(1) |> deliverOnMainQueue).startStandalone(next: { ids in
            let visible: (PeerId) -> Bool = HiddenChatsContext.context(for: context.account).current.isVisible
            let member = ids.first(where: visible)
            var values: [Value] = [member.map { .string(String($0.toInt64())) } ?? .null]
            if args.count == 4, args[3].text == "restrict" { values.append(LoomAppDataAccountBackend.ban(member.flatMap { id in participants.with { $0[id]?.participant } }, visible: visible)) }
            call.send(args[0].text, values)
        })
    }
    libraries.implementAction("app.openSystemSettings") { args, _ in
        let panes: [String: SystemSettingsCategory] = ["notifications": .notifications, "microphone": .microphone, "camera": .camera, "speechRecognition": .speechRecognition, "sharing": .sharing, "accessibility": .accessibility, "storage": .storage]
        if let pane = args.first.flatMap({ panes[$0.text] }) { openSystemSettings(pane) }
    }
    libraries.implementAction("app.exportTheme") { args, _ in
        let palette = theme.colors.withUpdatedWallpaper(theme.wallpaper.paletteWallpaper)
        guard let name = args.first?.asString else { return exportPalette(palette: palette.withUpdatedName(theme.cloudTheme?.title ?? palette.name)) }
        exportPalette(palette: palette.withUpdatedName(name)) { path in
            if let path { Platform.current.workspace.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        }
    }
    accountAction("navigate.savedChat") { context, args, _ in
        guard let threadId = args.first.flatMap({ Int64($0.text) }) else { return }
        let origin = makeThreadIdMessageId(peerId: context.peerId, threadId: threadId)
        let thread = ChatReplyThreadMessage(peerId: context.peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: false, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
        if let controller = LoomScreens.controller("chat.screen", context: context, state: ["additional": .bool(true)], native: ["location": ChatLocation.thread(thread), "mode": ChatMode.thread(mode: .savedMessages(origin: origin))]) as? LoomScreenController {
            context.bindings.rootNavigation().push(controller)
        }
    }
    accountAction("navigate.savedPreview") { context, args, _ in
        guard !context.isFrozen, let id = args.first.flatMap({ Int64($0.text) }) else { return }
        ChatListRowItem.previewSavedChat(peerId: context.peerId, threadId: id, context: context)
    }
    accountAction("navigate.savedWindow") { context, _, _ in
        if !context.isFrozen { AppActions.perform(.chatListOpenPeerInNewWindow, context, context.peerId) }
    }
    libraries.implementAction("app.chatListMenu") { args, _ in
        guard let event = args.last?.asString, let screen = AnalyticsScreen(rawValue: args[0].text) else { return }
        if event == "open" {
            Analytics.shared.send(AnalyticsEvents.menuOpen(menu: .chatListItem, screen: screen, via: .rightClick))
        } else if let item = AnalyticsMenuItems.ChatListItem(rawValue: event) {
            Analytics.shared.send(AnalyticsEvents.menuSelect(chatListItem: item, screen: screen))
        }
    }
    libraries.implementAction("app.analyticsScreen") { args, call in
        guard let screen = call.ownerScreen, let id = args.first?.asString, let value = AnalyticsScreen(rawValue: id), screen.analyticsScreen != value else { return }
        screen.analyticsScreen = value
        Analytics.shared.screens.show(ObjectIdentifier(screen), screen: value)
    }
    accountAction("ui.pickFolder") { context, args, call in
        guard let event = args.first?.asString else { return }
        FeatureFilePanelsHooks.selectFolder(for: context.window) { path in
            guard !path.isEmpty else { return }
            call.send(event, [.record(["path": .string(path)])])
        }
    }
    libraries.implementAction("ui.dragPoint") { args, call in
        guard args.count == 2, let view = call.origin as? LoomView, let target = view.element(id: args[0].text), let event = Platform.current.input.nativeEvent, event.type == .leftMouseDragged, event.window === view.window else { return }
        let frame = view.rect(of: target), point = view.convert(event.locationInWindow, from: nil)
        if frame.contains(point), view.bounds.contains(point) { call.send(args[1].text, [.record(["x": .double(point.x - frame.minX), "y": .double(point.y - frame.minY)])]) }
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
    accountAction("ui.pickCalendarDay") { context, args, call in
        guard args.count == 3, let view = call.origin as? LoomView, let anchor = view.element(id: args[1].text) else { return }
        let frame = view.rect(of: anchor)
        let state = args[2].asDouble.map { ["initialDate": Value.int(Int($0))] } ?? [:]
        guard let controller = LoomScreens.controller("calendar.picker", context: context, state: state, onResult: { result in
            guard let seconds = result.asDouble else { return }
            let calendar = Calendar.current, start = calendar.startOfDay(for: Date(timeIntervalSince1970: seconds))
            let next = calendar.dateInterval(of: .day, for: start)?.end
            call.send(args[0].text, [.record(["start": .int(Int(start.timeIntervalSince1970)), "next": next.map { .int(Int($0.timeIntervalSince1970)) } ?? .null])])
        }) as? LoomScreenHost else { return }
        LoomPopovers.show(controller, in: view, element: args[1].text, edge: .maxY, inset: NSMakePoint(frame.width - controller.frame.width, -frame.height), isStatic: true)
    }
    libraries.implementAction("ui.publish") { args, call in
        guard let screen = call.ownerScreen else { return }
        if let publish = screen.onPublish { publish(args.first ?? .null) } else { screen.onResult?(args.first ?? .null) }
    }
    libraries.implementAction("ui.done") { args, call in (call.origin as? NSView).flatMap(LoomScreenController.owner(of:))?.finish(args.first ?? .null) }
    libraries.implementAction("ui.push") { args, call in
        guard let (screen, id, state) = page(args, call) else { return }
        screen.pushPage(id, state: state, event: args.count > 2 ? args[2].text : "")
    }
    libraries.implementSource("device.systemName") { _, _, update in
        update(.string(ApiEnvironment.systemDeviceModel ?? ""))
        return {}
    }
    accountAction("ui.pickNumber") { context, args, call in
        guard args.count == 5, let event = args[0].asString else { return }
        LoomScreens.present("input.number", context: context, state: ["promptTitle": .record(["text": .string(args[2].text)]), "button": .record(["title": .string(args[4].text)]), "placeholder": .string(args[3].text), "base": args[1].asInt.map(Value.int) ?? .null]) {
            call.send(event, [$0.asInt.map(Value.int) ?? .null])
        }
    }
    accountAction("ui.pickValue") { context, args, call in
        guard args.count == 4, let items = args[3].asList else { return }
        let values: [(String, String)] = items.compactMap {
            guard case let .record(row) = $0, let title = row["title"]?.asString, let id = row["id"]?.asString else { return nil }
            return (title, id)
        }
        LoomScreens.present("input.values", context: context, state: ["promptTitle": .record(["text": .string(args[1].text)]), "values": .list(values.map { .record(["title": .string($0.0)]) })], window: call.ownerScreen?.loomView?.window as? Window ?? context.window) {
            if let index = $0.asInt, values.indices.contains(index) { call.send(args[0].text, [.string(values[index].1)]) }
        }
    }
    libraries.implementAction("ui.balanceHaptic") { _, _ in Platform.current.haptics.perform(.levelChange, performanceTime: .default) }
    accountAction("ui.confirmGiftSale") { context, args, call in
        guard args.count == 3, let amount = args[1].asInt, amount > 0, args[2] == "stars" || args[2] == "ton",
              let sale: GiftSaleRequest = call.ownerScreen?.hostObject("giftSale"), let confirmation = sale.confirmation else { return }
        let price = CurrencyAmount(amount: .init(value: Int64(amount), nanos: 0), currency: args[2] == "ton" ? .ton : .stars)
        showModalAlert(for: window(call) ?? context.window, data: confirmation(price), completion: { _ in call.send(args[0].text, [args[1], args[2]]) })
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
    libraries.implementAction("ui.focusVisible") { args, call in
        guard let id = args.first?.asString else { return }
        DispatchQueue.main.async { [weak screen = call.ownerScreen] in
            guard let view = screen?.loomView, view.window != nil else { return }
            view.reveal(id: id, animated: false, flash: false)
            view.focusField(id: id)
        }
    }
    accountAction("ui.pickPeers") { context, args, call in
        guard args.count == 2, let event = args[0].asString, case let .record(options) = args[1] else { return }
        let strings: (String) -> [String] = { key in (options[key]?.asList ?? []).prefix(500).compactMap(\.asString) }
        if options["kind"] == .string("users") {
            let ids = (options["exclude"]?.asList ?? []).compactMap { Int64($0.text).map(PeerId.init) }
            let selection = LoomPeerPicker.present(window: context.window, context: context, title: options["title"]?.text ?? "", source: .contacts(settings: [.contacts, .remote], excludePeerIds: ids))
            _ = (selection |> take(1)).startStandalone(next: { peers in call.send(event, [.list(peers.map { .string(String($0.toInt64())) })]) })
            return
        }
        let limit = min(max(options["limit"]?.asInt ?? 100, 1), 500)
        BusinessChatPicker.pick(context: context, options: .init(categories: strings("categories"), selected: strings("selected"), limit: limit,
                                                                 categoriesTitle: options["categoriesTitle"]?.text ?? "", chatsTitle: options["chatsTitle"]?.text ?? "",
                                                                 limitText: options["limitText"]?.text ?? "")) { picked in
            call.send(event, [.list(picked.map(Value.string))])
        }
    }
    accountAction("navigate.businessMessage") { context, args, _ in
        guard let kind = args.first?.asString, kind == "away" || kind == "greetings" else { return }
        BusinessCustomChats.openMessage(context: context, away: kind == "away", shortcutId: args.count > 1 ? args[1].asInt.flatMap(Int32.init(exactly:)) : nil)
    }
    accountAction("widgetHiddenSpace.hideChats") { context, _, _ in HiddenChatsEntry.shared.addChats?(context.account) }
    accountAction("widgetHiddenSpace.leave") { context, _, _ in HiddenChatsEntry.shared.leave?(context.account) }
    accountAction("app.pickQuickReaction") { context, args, call in
        guard let id = args.first?.text, let anchor = (call.origin as? LoomView)?.popoverAnchor(id: id) else { return }
        let picked: (TelegramMediaFile) -> Void = { file in
            SettingsNotices.show("reactionPicked", [file.stickerText.map(Value.string) ?? .null, .int(Int(file.fileId.id)), .bool(context.isPremium)], context: context)
        }
        LoomScreens.popover("premium.status", for: anchor, context: context, state: ["mode": .string("reaction")], native: ["reactionCallback": picked])
    }
    libraries.implementAction("app.presentModal") { args, call in
        guard let (screen, id, state) = page(args, call), let context = account(call) else { return }
        let source: LoomModalSource = args.count > 2 && !args[2].text.isEmpty ? (call.origin as? LoomView).map { .element(args[2].text, in: $0) } ?? .automatic : .automatic
        var result = Value.null
        let closed: (() -> Void)? = args.count > 3 ? { call.send(args[3].text, [result]) } : nil
        if LoomScreens.present(id, context: context, state: state, source: source, window: window(call), trust: screen.trust, onResult: closed == nil ? nil : { result = $0 }, onClose: closed) == nil { closed?() }
    }
    libraries.implementAction("app.closeModal") { args, call in
        guard let screen = call.ownerScreen else { return }
        if args.first == .bool(true), let modal = screen.hostModal as? LoomScreenModal {
            modal.closeDirectly(animationType: .noMorph)
        } else { screen.finish(.null) }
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
    libraries.implementAction("ui.open") { args, call in
        guard let (screen, id, state) = page(args, call) else { return }
        let presentation = args.count > 2 ? LoomScreenPresentation(rawValue: args[2].text) ?? .automatic : .automatic
        let onResult: ((Value) -> Void)? = args.count > 3 ? args[3].asString.map { event in { call.send(event, [$0]) } } : nil
        if let context = account(call) {
            LoomScreens.open(id, context: context, state: state, presentation: presentation, trust: screen.trust, navigation: screen.navigationController, onResult: onResult)
        } else if let controller = LoomScreens.controller(id, environment: screen.environment, account: nil, state: state, trust: screen.trust, onResult: onResult) as? LoomScreenHost {
            _ = LoomScreens.present(controller, presentation: presentation, push: { screen.navigationController?.push($0) }, show: { if let win = window(call) { LoomScreens.present($0, for: win) } })
        }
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
    libraries.implementAsync("ui.confirmDestructive") { args, call in
        guard args.count == 3, let window = window(call) else { return call.reply(.bool(false)) }
        call.waiveTimeout()
        confirmLockdownDestructiveAction(for: window, title: args[0].text, information: args[1].text, action: args[2].text) { call.reply(.bool($0)) }
    }
    windowAction("ui.confetti") { window, args, _ in FeatureSceneEffectsHooks.playConfetti(for: window, stars: args.first == .bool(true)) }
    windowAction("ui.info") { window, args, _ in LoomAppUI.info(args[0].text, for: window) }
    windowAction("ui.success") { window, args, _ in LoomAppUI.success(for: window, seconds: args.first?.asDouble ?? 1.0) }
    libraries.implementAction("ui.beep") { _, _ in Platform.current.sounds.beep() }
    libraries.implementAction("ui.shake") { args, call in (call.origin as? LoomView)?.shake(id: args[0].text, silent: args.count > 1 && args[1].isTruthy) }
    libraries.implementAction("ui.shakeWhole") { args, call in (call.origin as? LoomView)?.shakeWhole(id: args[0].text) }
    libraries.implementAction("ui.structuralAnimation") { args, call in
        guard let seconds = args.first?.asDouble, seconds.isFinite else { return }
        (call.origin as? LoomView)?.structuralAnimation = min(max(seconds, 0), 2)
    }
    libraries.implementAction("ui.focus") { args, call in
        guard let view = call.origin as? LoomView, view.focusField(id: args[0].text), args.count > 1, args[1].isTruthy else { return }
        Platform.current.application.sendAction(named: NSStringFromSelector(#selector(NSText.selectAll(_:))), from: nil)
    }
    libraries.implementAction("ui.unfocus") { _, call in
        guard let view = call.origin as? LoomView else { return }
        DispatchQueue.main.async { [weak view] in if let view, view.focusedFieldId != nil { _ = view.window?.makeFirstResponder(nil) } }
    }
    libraries.implementSource("ui.recordKeys") { args, _, update in
        guard args.first?.isTruthy == true else { return {} }
        let monitor = Platform.current.input.monitorLocal(matching: .keyDown) { event in
            if !event.isARepeat {
                LoomRecordedKeys.presses += 1
                update(.record(["key": .string(KeyboardShortcut(event: event)?.text ?? ""), "press": .int(LoomRecordedKeys.presses)]))
            }
            return nil
        }
        return { monitor?.cancel() }
    }
    libraries.implementSource("ui.after") { args, _, update in
        update(.bool(false))
        let item = DispatchWorkItem { update(.bool(true)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, args.first?.asDouble ?? 0), execute: item)
        return { item.cancel() }
    }
    libraries.bindAction("ui.scrollTop") { (animated: Bool, call: LoomCall) in
        guard let view = call.origin as? LoomView, let scroll = view.firstScroll(), scroll.scrollOffset.y != 0 else { return }
        view.scroll(scroll, toOffset: 0, animated: animated)
    }
    libraries.bindAction("ui.reveal") { (id: String, flash: Bool?, animated: Bool?, call: LoomCall) in
        guard let view = call.origin as? LoomView, !id.isEmpty else { return }
        if animated == false { _ = view.reveal(id: id, animated: false, flash: flash ?? true) }
        else { view.revealWhenReady(id: id, flash: flash ?? true) }
    }
    libraries.implementAction("ui.revealMinimal") { args, call in
        guard let view = call.origin as? LoomView, let id = args.first?.text, !id.isEmpty, args.count > 1 else { return }
        view.revealMinimalWhenReady(id: id, edge: args[1].text, previous: args.count > 2 ? args[2].text : nil)
    }
    windowAction("ui.toast") { window, args, call in _ = LoomToast.present(LoomToastCall.request(args, call), for: window) }
    windowAction("ui.alert") { window, args, call in
        let event = args.count > 2 ? args[2].text : ""
        LoomAppUI.toast(args[0].text, button: args.count > 1 && !args[1].text.isEmpty ? args[1].text : nil, for: window, callback: { _ in if !event.isEmpty { call.send(event, []) } })
    }
    libraries.implementAction("ui.closeModals") { args, call in
        if args.first?.isTruthy == true { if let win = window(call) { LoomModals.closeAll(in: win) } } else { LoomModals.closeAll() }
    }
    libraries.implementAction("ui.menu") { args, call in
        guard args.count >= 2, let view = call.origin as? LoomView else { return }
        let hoverEvent = args.count > 2 ? args[2].text : ""
        let hover: ((Value) -> Void)? = hoverEvent.isEmpty ? nil : { call.send(hoverEvent, [$0]) }
        let events = LoomMenuEvents(args.count > 3 ? args[3] : .null)
        let context = account(call)
        let media = LoomMediaControl.menuFactory(context)
        loomShowMenu(view, LoomMenuItem.parse(args[1]), context: context?.loomUI.context ?? telegramLoomUI.context, media: media, placement: args.count > 3 ? args[3] : .null, hover: hover,
                     slide: events.slide.map { name in { item, value, final in call.send(name, [item.reply, .double(value), .bool(final)]) } } ?? loomMenuSlider(call),
                     open: events.open.map { name in { call.send(name, []) } },
                     close: events.close.map { name in { call.send(name, []) } },
                     more: events.more.map { name in { call.send(name, [$0]) } }) { call.send(args[0].text, [$0]) }
    }
    libraries.implementAction("ui.menuUpdate") { args, call in
        guard let items = args.first, let view = call.origin as? LoomView else { return }
        view.updateMenu(LoomMenuItem.parse(items), hasIcon: { LocalAnimatedSticker(rawValue: $0) != nil })
    }
    libraries.implementAsync("ui.menu") { args, call in
        guard let items = args.first, let view = call.origin as? LoomView else { call.reply(.null); return }
        let context = account(call)
        let media = LoomMediaControl.menuFactory(context)
        var replied = false
        let reply: (Value) -> Void = { value in
            guard !replied else { return }
            replied = true
            call.reply(value)
        }
        guard let presenter = loomShowMenu(view, LoomMenuItem.parse(items), context: context?.loomUI.context ?? telegramLoomUI.context, media: media, slide: loomMenuSlider(call), send: reply) else {
            reply(.null)
            return
        }
        let closed = presenter.onClose
        presenter.onClose = {
            closed?()
            reply(.null)
        }
    }
    libraries.implementAction("ui.popover") { args, call in
        guard args.count == 3, args[1].text == "sticker", let view = call.origin as? LoomView, let context = account(call), let screen = LoomScreenController.owner(of: view), view.element(id: args[0].text) != nil else { return }
        let key = "ui.popover.sticker"
        guard let picker = screen.hostObject(key) ?? (LoomScreens.controller("entertainment.stickers", context: context, state: ["mode": "intro"]) as? LoomScreenController) else { return }
        _ = screen.hostObject(key) { picker }
        picker.onResult = { [weak screen, weak picker] result in
            if let screen, case let .record(record) = result, let file = picker?.stickerFiles.file(record["file"]?.text ?? "") {
                call.send(args[2].text, [.string(screen.stickerFiles.register(file))])
            }
        }
        LoomPopovers.show(picker, in: view, element: args[0].text, edge: .maxY, isStatic: true)
    }
    libraries.implementAction("ui.pass") { _, call in (call.origin as? NSView).flatMap(LoomScreenController.owner(of:))?.passKey() }
    libraries.implementAction("ui.pickDate") { args, call in
        guard args.count >= 4, let context = account(call), let window = window(call) else { return }
        let start = LoomDatePick.start(current: args[1], ahead: args.count > 4 ? args[4] : nil, now: Date())
        let request: DateSelectorRequest
        if args.count > 5, !args[5].text.isEmpty {
            request = .dateAction(title: args[2].text, doneTitle: args[3].text, action: args[5].text) { call.send(args[0].text, [.null]) }
        } else { request = .date(title: args[2].text, doneTitle: args[3].text) }
        AppActions.perform(.featureSelectDate, context, (window, start, nil, request, nil, { date, _ in
            call.send(args[0].text, [.int(Int(date.timeIntervalSince1970))])
        }, nil, nil))
    }
    libraries.implementAction("ui.pickDay") { args, call in
        guard args.count >= 3, let context = account(call), let view = call.origin as? LoomView, let win = view.window as? Window, !LoomPopovers.has(in: win), view.element(id: args[1].text) != nil else { return }
        let now = Date().timeIntervalSince1970, limit = args.count > 3 ? args[3].asDouble.map { Value.int(Int(now + $0 * 86400)) } : nil
        guard let controller = LoomScreens.controller("calendar.picker", context: context, state: ["initialDate": .int(Int(args[2].asDouble ?? now)), "onlyFuture": true, "limitDate": limit ?? .null], onResult: { call.send(args[0].text, [$0]) }) as? LoomScreenHost else { return }
        controller.analyticsContext = LoomScreenController.owner(of: view)?.hostModal?.analyticsContext ?? Analytics.shared.unresolvedContext()
        LoomPopovers.show(controller, in: view, element: args[1].text, edge: .maxY, inset: NSMakePoint(-8, -60))
    }
    libraries.implementAction("ui.pickTimeRange") { args, call in
        guard args.count == 5, let context = account(call), args[1].asInt != nil, args[2].asInt != nil,
              let labels = args[4].asList, labels.count == 3 else { return }
        LoomScreens.open("app.time_range_picker", context: context, state: [
            "heading": ["text": args[3]], "saveButton": ["title": labels[0]],
            "from": args[1], "to": args[2], "fromLabel": labels[1], "toLabel": labels[2]
        ], presentation: .modal) { result in
            if let times = result.asList, times.count == 2 { call.send(args[0].text, times) }
        }
    }
    libraries.implementAction("ui.pickLocation") { args, call in
        guard args.count == 3, let context = account(call) else { return }
        let current = args[1].asDouble.flatMap { lat in args[2].asDouble.map { CLLocationCoordinate2D(latitude: lat, longitude: $0) } }
        LocationNavigation.showBusinessPicker(context: context, current: current) { call.send(args[0].text, [.double($0.latitude), .double($0.longitude)]) }
    }
    libraries.implementAsync("app.geocode") { args, call in
        guard args.count == 2, let lat = args[0].asDouble, let lon = args[1].asDouble else { return call.reply(.string("")) }
        let disposable = (LocationNavigation.reverseGeocodeAddress(latitude: lat, longitude: lon) |> deliverOnMainQueue).startStandalone(next: { call.reply(.string($0 ?? "")) })
        call.onCancel { disposable.dispose() }
    }
    libraries.implementAsync("app.copyImage") { args, call in
        let cancel = renderImage(args, call) { image in call.reply(.bool(image.map { Platform.current.pasteboard.write(fileURLs: [], images: [PlatformImage($0)]) } ?? false)) }
        call.onCancel { cancel() }
    }
    libraries.implementAction("app.saveImage") { args, call in
        guard args.count == 4, let window = window(call), let fileName = args[3].asString, !fileName.isEmpty, fileName.utf8.count <= 255 else { return }
        _ = renderImage(args, call) { image in
            guard let file = image.flatMap(writePNG) else { return }
            FeatureFilePanelsHooks.savePanel(file: file.path, ext: "png", for: window, defaultName: fileName, completion: { _ in try? FileManager.default.removeItem(at: file) })
        }
    }
    libraries.implementAction("app.shareImage") { args, call in
        guard args.count == 4, let context = account(call), let window = window(call), let text = args[3].asString, text.utf8.count <= 4096 else { return }
        _ = renderImage(args, call) { image in
            guard let file = image.flatMap(writePNG), let share = LoomScreens.modal("share.modal", context: context, native: ["share": LoomShareObject(context, path: file.path, link: text)]) else { return }
            LoomScreens.present(share, for: window)
        }
    }
    accountAction("account.add") { context, _, _ in context.sharedContext.beginNewAuth(testingEnvironment: Platform.current.input.currentEvent?.modifiers.contains(.command) == true) }
    accountAction("account.logout") { context, _, _ in
        _ = logoutFromAccount(id: context.account.id, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).start()
        FastSettings.clear_uuid(context.account.id.int64)
    }
    accountSource("account.canAdd") { context, _, _, update in
        let disposable = (context.sharedContext.activeAccountsWithInfo |> deliverOnMainQueue).start(next: { update(.bool($0.accounts.count < 3)) })
        return { disposable.dispose() }
    }
    libraries.implementAsync("account.logoutWarning") { _, call in
        guard let context = account(call) else { call.reply(.null); return }
        guard #available(macOS 10.15, *) else { call.reply(.record(["balance": .null])); return }
        let disposable = (WalletUI.walletLogoutWarningBalance(walletContext: context.walletContext, appConfiguration: context.appConfiguration) |> take(1) |> deliverOnMainQueue).start(next: { call.reply(.record(["balance": $0.map { .int(Int($0)) } ?? .null])) }, completed: { call.reply(.null) })
        call.onCancel { disposable.dispose() }
    }
    accountAction("navigate.passcode") { context, _, _ in
        LoomScreens.open("settings.passcode_settings", context: context, presentation: .push)
    }
    accountAction("navigate.storage") { context, _, _ in pushController(LoomScreens.controller("storage.usage", context: context) as? LoomScreenHost, on: context) }
    accountAction("navigate.changePhone") { context, _, _ in
        LoomScreens.open("settings.phone.intro", context: context, presentation: .modal)
    }
    accountAction("navigate.support") { context, _, _ in
        _ = pendingToast(context.engine.peers.supportPeerId() |> take(1), for: context.window).start(next: { peerId in
            if let peerId { openChatWithLockdown(context, peerId: peerId) }
        })
    }
    accountAction("navigate.faq") { context, _, _ in openFaq(context: context) }
    accountAction("navigate.editSavedTag") { context, args, call in
        guard args.count >= 2, let reaction = LoomAppDataAccountBackend.reaction(args[0]), let window = window(call) else { return }
        ChatNavigationHooks.shared.showEditTagLabelObserved(context, reaction, args[1].text, window, analyticsContext: call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext(), entry: args.count > 2 && args[2].text == "searchTagMenu" ? .searchTagMenu : nil)
    }
    accountAction("navigate.premium") { context, args, call in
        guard let window = window(call) else { return }
        let source = PremiumLogEventsSource(loomName: args.first?.text ?? "")
        let presentation = args.count > 2 && args[2].text == "dark" ? TelegramThemeHooks.shared.darkAppearance() : theme
        let anchor = args.count > 3 ? args[3].text : nil
        prem(with: LoomScreens.controller("premium.boarding", context: context, state: ["openFeatures": .bool(args.count > 1 && args[1].isTruthy)], native: ["source": source, "theme": presentation, "analytics": call.ownerScreen?.analyticsContext as Any]), for: window, morphSource: anchor.map { id in { [weak view = call.origin as? LoomView] in view?.interactionView(id: id) } })
    }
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
    libraries.implementAction("ui.showAdMenu") { _, call in (call.host() as SponsoredAdMenu?)?.show(call) }
    libraries.implementAction("navigate.topUpInvoice") { _, call in (call.ownerScreen?.hostObject("starInvoice") as StarInvoice?)?.topUp(call) }
    accountAction("navigate.buyStars") { context, args, call in
        guard let window = window(call) else { return }
        let amount = args.first.flatMap { LoomAppData.integer($0) }.flatMap { $0 > 0 ? Int64($0) : nil }
        if let amount, let target: PaidReactionTarget = call.ownerScreen?.hostObject("paidReaction"), let peer = target.peer {
            return showStarsTopup(context: context, source: .purchase(.init(peer), amount), for: window)
        }
        AppActions.perform(.featureShowStarsPurchase, context, (window, .stars, nil, amount, nil))
    }
    accountAction("navigate.addTon") { context, args, _ in
        guard let amount = args.first.flatMap({ LoomAppData.integer($0) }), amount > 0 else { return }
        LoomScreens.open("ton.add_funds", context: context, state: ["tonAmount": .int(amount)], presentation: .modal)
    }
    libraries.implementAsync("navigate.giftAuction") { args, call in
        guard let context = account(call), let giftId = args.first.flatMap({ LoomAppData.integer($0) }) else { return call.fail(.string("failed")) }
        let peerId = args.count > 1 ? Int64(args[1].text).map(PeerId.init) : nil
        let opened = context.giftAuctionsManager.auctionContext(for: .giftId(Int64(giftId))) |> take(1) |> deliverOnMainQueue |> castError(String.self)
            |> mapToSignal { auctionContext -> Signal<Void, String> in
                guard let auctionContext, auctionContext.gift.generic != nil else { return .fail("notExists") }
                let variants = args.count > 2 && args[2].text == "variants"
                LoomScreens.open(variants ? "stars.gift_model_builder" : "stars.auctionbid", context: context,
                    native: variants ? ["gift": auctionContext.gift] : ["request": GiftBidRequest(context: context, auction: auctionContext, peerId: peerId ?? context.peerId) as Any], window: window(call))
                return .single(Void())
            }
        call.complete(opened, error: { .string($0) })
    }
    accountAction("navigate.giveaway") { context, args, call in
        guard let peerId = Int64(args[0].text).map(PeerId.init) else { return }
        let prepaidId: String? = args.count > 1 && args[1] != .null ? args[1].text : nil
        let group = args.count > 2 && args[2].isTruthy
        let prepaid: Signal<PrepaidGiveaway?, NoError> = prepaidId.map { id in
            context.engine.peers.getChannelBoostStatus(peerId: peerId) |> take(1) |> map { $0?.prepaidGiveaways.first { String($0.id) == id } }
        } ?? .single(nil)
        _ = (prepaid |> deliverOnMainQueue).startStandalone(next: { prize in
            guard prepaidId == nil || prize != nil else { return }
            LoomScreens.present("boost.giveaway", context: context, native: ["peerId": peerId, "prepaid": prize as Any, "isGroup": group], window: window(call) ?? context.window)
        })
    }
    accountAction("navigate.boost") { context, args, call in
        guard let peerId = Int64(args[0].text).map(PeerId.init) else { return }
        if args.count > 1, args[1].text == "reassign" { LoomScreens.present("boost.reassign", context: context, state: ["peer": .string(args[0].text)], window: window(call) ?? context.window); return }
        let boostSource: BoostChannelSource? = args.count > 1 ? (args[1].text == "reactions" ? .reactions : args[1].text.hasPrefix("noAds:") ? Int32(args[1].text.dropFirst("noAds:".count)).map(BoostChannelSource.noAds) : nil) : nil
        let features = boostSource == nil && args.count > 1 && args[1].isTruthy
        let peer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        _ = (combineLatest(peer, context.engine.peers.getChannelBoostStatus(peerId: peerId), context.engine.peers.getMyBoostStatus()) |> take(1) |> deliverOnMainQueue).startStandalone(next: { peer, status, myStatus in
            guard let peer, let status else { return }
            var native: [String: Any] = ["peer": peer._asPeer(), "boosts": status, "myStatus": myStatus as Any, "onlyFeatures": features]
            if let boostSource { native["infoOnly"] = true; native["source"] = boostSource }
            LoomScreens.present("boosts.overview", context: context, native: native, window: window(call) ?? context.window)
        })
    }
    accountAction("navigate.postStats") { context, args, call in
        let parts = args[0].text.split(separator: ":").map(String.init)
        guard parts.count >= 3, let peer = Int64(parts[1]).map(PeerId.init) else { return }
        let origin = (call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: peer)
        LoomScreens.open("statistics.message", context: context, state: ["peerId": .string(parts[1]), "postId": args[0], "isStory": .bool(parts[0] == "story")], native: ["analyticsContext": origin], presentation: .push)
    }
    accountAction("navigate.forward") { context, args, call in
        let parts = args[0].text.split(separator: ":").map(String.init)
        guard parts.count >= 3, let peer = Int64(parts[1]).map(PeerId.init) else { return }
        let origin = (call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: peer)
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }
        if parts[0] == "message", parts.count == 4, let namespace = Int32(parts[2]), let id = Int32(parts[3]) {
            openChatWithLockdown(context, peerId: peer, focusTarget: .init(messageId: MessageId(peerId: peer, namespace: namespace, id: id)), analyticsContext: origin)
        } else if parts[0] == "story", parts.count == 3, let id = Int32(parts[2]) {
            StoryModalController.ShowSingleStory(context: context, storyId: .init(peerId: peer, id: id), initialId: nil, analyticsContext: origin, waiting: ambientInlineWait(context.window))
        }
    }
    accountAction("navigate.invite") { context, args, call in
        guard let hash = args.first?.asString, !hash.isEmpty, hash.utf8.count <= 256 else { return }
        weak var target = window(call)
        execute(inapp: .joinchat(link: "", hash, context: context, callback: { peerId, _, _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                openChatWithLockdown(context, peerId: peerId)
                if let target { LoomModals.closeAll(in: target) }
            }
        }))
    }
    accountAction("navigate.giftCode") { context, args, _ in
        guard let slug = args.first?.asString, !slug.isEmpty, slug.utf8.count <= 256 else { return }
        execute(inapp: .gift(link: "", slug: slug, context: context))
    }
    accountAction("navigate.businessLink") { context, args, _ in
        guard let url = args.first?.asString, !url.isEmpty, url.utf8.count <= 256 else { return }
        BusinessLinkChats.open(context: context, url: url)
    }
    accountAction("navigate.quickReply") { context, args, _ in
        guard let shortcut = args.first?.asString, BusinessCustomChats.acceptsQuickReplyShortcut(shortcut) else { return }
        BusinessCustomChats.openQuickReply(context: context, shortcut: shortcut, id: args.count > 1 ? args[1].asInt.flatMap(Int32.init(exactly:)) : nil)
    }
    accountAction("navigate.craftModels") { _, _, call in (call.ownerScreen?.hostObject("giftCraft") as GiftCraftMedia?)?.models(call) }
    accountAction("navigate.craftPicker") { _, args, call in
        guard let slot = args[0].asInt, let ids = args[1].asList, ids.count <= 4, let media: GiftCraftMedia = call.ownerScreen?.hostObject("giftCraft") else { return }
        media.pick(slot, ids.map(\.text), args[2].isTruthy, call)
    }
    accountAction("navigate.giftItem") { _, args, call in
        if args[0] == "marketplace", args[1] == "", let order: GiftOrder = call.ownerScreen?.hostObject("giftOrder") { return order.marketplace(call) }
        (call.ownerScreen?.hostObject("giftCatalog") as GiftCatalogAssets?)?.open(args[0].text, id: args[1].text, call: call)
    }
    accountAction("navigate.giftStore") { context, args, call in
        guard let giftId = args.first.flatMap({ LoomAppData.integer($0) }), let window = window(call) else { return }
        _ = (context.engine.payments.cachedStarGifts() |> take(1) |> deliverOnMainQueue).startStandalone(next: { [weak window] gifts in
            guard let window, let gift = gifts?.lazy.compactMap(\.generic).first(where: { $0.id == Int64(giftId) }) else { return }
            if let modal = LoomScreens.modal("stars.marketplace", context: context, native: ["gift": gift]) { LoomScreens.present(modal, for: window) }
        })
    }
    windowAction("navigate.link") { window, args, _ in
        guard let url = URL(string: args[0].text), loomOpenableLinkSchemes.contains(url.scheme?.lowercased() ?? "") else { return }
        confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: args[0].text, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) {
            if $0 { Platform.current.workspace.open(url) }
        }
    }
    accountAction("navigate.aiChat") { context, _, _ in openAIAssistantChat(context) }
    accountAction("navigate.openChat") { context, args, call in
        guard args.count == 2, let raw = Int64(args[0].text), (0..<(1 << 59)).contains(raw) else { return }
        let peer = PeerId(raw), switcher = call.ownerScreen?.screenId == "quick.switcher", animated = !switcher || context.layout == .single
        let link = AppActions.perform(.chatListInApp, context, (args[1].text, peer)) ?? nil
        let message = link?.postId.map { MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: $0) }
        navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peer), focusTarget: .init(messageId: message), additional: !switcher, animated: animated, navigationStyle: animated ? nil : ViewControllerStyle.none)
    }
    accountAction("navigate.openTopic") { context, args, _ in
        guard args.count == 2, let raw = Int64(args[0].text), (0..<(1 << 59)).contains(raw), let thread = Int64(args[1].text) else { return }
        _ = ForumUI.openTopic(thread, peerId: PeerId(raw), context: context, animated: true)
    }
    accountAction("navigate.switchAccount") { context, args, _ in
        guard let id = args.first.flatMap({ Int64($0.text) }) else { return }
        context.sharedContext.switchToAccount(id: AccountRecordId(rawValue: id), action: nil)
    }
    accountAction("navigate.addAccount") { context, _, _ in context.sharedContext.beginNewAuth(testingEnvironment: false) }
    accountAction("navigate.mediaLimit") { context, args, _ in showPremiumLimit(context: context, type: args.first == "savedGifs" ? .savedGifs : .faveStickers) }
    accountAction("navigate.accountsLimit") { context, args, _ in showPremiumLimit(context: context, type: .accounts(args.first?.asInt ?? normalAccountsLimit)) }
    accountAction("navigate.quickSwitcher") { context, _, _ in LoomScreens.open("quick.switcher", context: context) }
    accountAction("navigate.plugins") { context, _, _ in SettingsPluginHooks.open?(context) }
    accountAction("navigate.loomDeveloper") { context, _, _ in if DeveloperLoomTools.showsInGeneralSettings { LoomDeveloperWindow.open(context: context) } }
    accountAction("navigate.export") { context, _, _ in showFullExportModal(context: context) }
    accountAction("navigate.upgradedChat") { context, args, call in
        guard args.count == 2, let screen = call.ownerScreen, let navigation = screen.navigationController, let id = Int64(args[0].text),
              let page = LoomScreens.controller(args[1].text, context: context, state: ["peerId": args[0]], trust: screen.trust) as? LoomScreenHost else { return }
        let chat = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(PeerId(id).toInt64()))]) as! LoomScreenController
        for item in [chat, page] {
            item.navigationController = navigation
            item.loadViewIfNeeded(navigation.bounds)
        }
        _ = (combineLatest(queue: .mainQueue(), chat.ready.get(), page.ready.get()) |> filter { $0 && $1 } |> take(1)).startStandalone(next: { [weak navigation] _ in
            navigation?.removeAll()
            navigation?.push(chat, false)
            navigation?.push(page, false)
        })
    }
    accountAction("navigate.chat") { context, args, _ in
        guard let id = Int64(args[0].text) else { return }
        confirmLockdownChatNavigation(context: context, peerId: PeerId(id)) { ChatUIHooks.shared.navigateToChat(context, .peer(PeerId(id))) }
    }
    libraries.implementAction("navigate.external") { args, _ in execute(inapp: .external(link: args[0].text, false)) }
    libraries.implementAsync("navigate.lockdownMessage") { args, call in
        guard let context = account(call), let peer = Int64(args[0].text), let id = args[1].asInt else { return call.reply(.bool(false)) }
        let messageId = MessageId(peerId: PeerId(peer), namespace: Namespaces.Message.Cloud, id: Int32(clamping: id))
        openChatWithLockdown(context, peerId: messageId.peerId, focusTarget: .init(messageId: messageId), beforePush: { call.reply(.bool(true)) })
    }
    accountAction("navigate.username") { context, args, _ in
        guard !args[0].text.isEmpty else { return }
        _ = (namedPeer(args[0].text, context: context) |> deliverOnMainQueue).start(next: { peer in
            if let peer { openChatWithLockdown(context, peerId: peer.id) }
        })
    }
    accountSource("media.audio") { context, args, _, update in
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
    accountSource("peers.get") { context, args, call, update in
        let ids = (args.first?.asList ?? []).compactMap { $0.asInt.map { PeerId(Int64($0)) } ?? Int64($0.text).map(PeerId.init) }
        guard !ids.isEmpty else { update(.list([])); return {} }
        let avatars = LoomPeerRecords.avatars(call, context)
        let disposable = (combineLatest(ids.map { context.account.viewTracker.peerView($0) }) |> deliverOnMainQueue).start(next: { views in
            avatars?.update(views.compactMap(peerViewMainPeer) + views.compactMap { view in (peerViewMainPeer(view) as? TelegramChannel)?.linkedMonoforumId.flatMap { view.peers[$0] } })
            update(.list(views.compactMap { LoomPeerRecords.record($0, context) }))
        })
        return { disposable.dispose() }
    }
    accountSource("account.personalChannels") { context, _, call, update in
        let avatars = LoomPeerRecords.avatars(call, context)
        let channels = combineLatest(context.engine.peers.adminedPublicChannels(scope: .forPersonalProfile), HiddenChatsContext.context(for: context.account).visibility)
            |> map { peers, visibility in peers.filter { visibility.isVisible($0.peer.id) } }
            |> mapToSignal { peers -> Signal<[(TelegramAdminedPublicChannel, PeerView)], NoError> in
                guard !peers.isEmpty else { return .single([]) }
                return combineLatest(peers.map { context.account.viewTracker.peerView($0.peer.id) }) |> map { Array(zip(peers, $0)) }
            }
        let selected = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.PersonalChannel(id: context.peerId))
        var current = ""
        let disposable = (combineLatest(channels, selected) |> deliverOnMainQueue).start(next: { channels, selected in
            if case let .known(value) = selected { current = value.map { String($0.peerId.toInt64()) } ?? "" }
            avatars?.update(channels.map { peerViewMainPeer($0.1) ?? $0.0.peer._asPeer() })
            let records: [Value] = channels.map { channel, view in
                let peer = channel.peer._asPeer()
                return .record([
                    "id": .string(String(peer.id.toInt64())),
                    "avatar": .string(LoomPeerAvatars.name(peer.id)),
                    "title": .string(peerViewMainPeer(view)?.displayTitle ?? ""),
                    "sourceTitle": .string(peer.displayTitle),
                    "subscribers": channel.subscriberCount.map { .int($0) } ?? .null
                ])
            }
            update(.record(["ready": .bool(true), "selected": .string(current), "channels": .list(records)]))
        })
        return { disposable.dispose() }
    }
    accountAction("account.setPersonalChannel") { context, args, _ in
        let channel = args.first.flatMap { Int64($0.text) }.map { TelegramPersonalChannel(peerId: PeerId($0), subscriberCount: nil, topMessageId: nil) }
        _ = context.engine.accountData.updatePersonalChannel(personalChannel: channel).startStandalone()
    }
    libraries.implementAction("navigate.createChannel") { _, call in account(call)?.composeCreateChannel() }
    libraries.implementAction("navigate.back") { _, call in
        guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return }
        if let modal = screen.modal, screen.popFromStack == nil { modal.close() } else { screen.leave() }
    }
    libraries.implementAsync("ui.checkSecret") { args, call in call.ownerScreen?.checkSecret(args.first?.text ?? "", call: call) ?? call.fail(.string("unsupported")) }
    libraries.implement("app.grams") { args in
        guard let amount = args.first?.asInt else { return .null }
        return .string(formatTonAmountText(Int64(amount), maxDecimalPositions: nil))
    }
    libraries.implement("app.fiat") { args in
        guard args.count == 3, let value = args[0].asDouble, value.isFinite, let precision = args[2].asInt, (0...9).contains(precision) else { return .null }
        return .string(formatFiatValue(value, currencySymbol: args[1].text, maxDecimalPositions: precision))
    }
    libraries.implementAction("app.levelHaptic") { _, _ in Platform.current.haptics.perform(.levelChange, performanceTime: .default) }
    libraries.implement("format.currency") { args in
        guard args.count == 2, let amount = args[0].asInt else { return .null }
        return .string(formatCurrencyAmount(Int64(amount), currency: args[1].text))
    }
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

let loomMenuMedia: LoomNativeControlFactory = { element, _ in LoomMediaControl.menu(element.style.image) }

func installLoomAppMenu() {
    LoomAppMenuHooks.media = loomMenuMedia
    LoomAppMenuHooks.hasIcon = { LocalAnimatedSticker(rawValue: $0) != nil }
    LoomAppMenuHooks.images = { view in
        guard let context = (LoomScreenController.account(of: view) as? AccountContext) ?? appDelegate?.currentContext else { return nil }
        let images = LoomImagePipeline()
        images.inlineMediaFactory = { [weak context] id, size, tint in
            context.flatMap { LoomAnimatedEmoji.make(id, size: size, tint: tint, context: $0, animated: true) }
        }
        return images
    }
}

private func loomMenuSlider(_ call: LoomCall) -> (LoomMenuItem, Double, Bool) -> Void {
    { item, value, final in
        guard let event = item.sliderEvent else { return }
        call.send(event, [.double(value), .bool(final)])
    }
}

@discardableResult
func loomShowMenu(_ view: LoomView, _ items: [LoomMenuItem], context: LoomUIContext, media: LoomNativeControlFactory? = nil, event: NSEvent? = nil, placement: Value = .null, hover: ((Value) -> Void)? = nil, slide: ((LoomMenuItem, Double, Bool) -> Void)? = nil, open: (() -> Void)? = nil, close: (() -> Void)? = nil, more: ((Value) -> Void)? = nil, send: @escaping (Value) -> Void) -> LoomMenuPresenter? {
    view.showMenu(items, context: context, media: media ?? loomMenuMedia, hasIcon: { LocalAnimatedSticker(rawValue: $0) != nil }, event: event, placement: placement, hover: hover.map { hover in { hover($0.reply) } }, slide: slide, open: open, close: close, more: more) { send($0.reply) }
}

let telegramLoomUI: LoomUIEnvironment = LoomUIEnvironment(overrides: loomScreenOverrides, signer: loomOverrideSigner, requireSignatures: loomRequiresSignedOverrides, overrideTrust: loomOverrideTrust, themeKey: { ObjectIdentifier(theme) }, retheme: { telegramLoomRetheme(&$0, theme) }) {
    telegramLoomContext(theme)
}

func telegramLoomEnvironment(_ presentation: TelegramPresentationTheme) -> LoomUIEnvironment {
    presentation === theme ? telegramLoomUI : LoomUIEnvironment(overrides: loomScreenOverrides, signer: loomOverrideSigner, requireSignatures: loomRequiresSignedOverrides, overrideTrust: loomOverrideTrust) { telegramLoomContext(presentation, tracksTheme: false) }
}

private let loomOpenableLinkSchemes: Set<String> = ["http", "https", "mailto", "tg", "ton"]

private let loomSymbolImages = NSCache<NSString, CGImage>()

func loomSymbolImage(_ name: String, colors: ColorPalette) -> CGImage? {
    guard name.hasPrefix("symbol:") else { return nil }
    let parts = name.split(separator: ":").map(String.init)
    guard parts.count == 4 || (parts.count == 5 && parts[4] == "row"), name.utf8.count <= 128, let size = Double(parts[2]), (1...128).contains(size) else { return nil }
    let color: PlatformColor
    switch parts[3] {
    case "accent": color = colors.accent
    case "gray": color = colors.grayText
    case "red": color = colors.redUI
    default: color = colors.text
    }
    let skin = TelegramVectorIcons.activeSkin.flatMap { $0.contains(parts[1]) ? $0 : nil }
    let key = "\(name)|\(String(describing: color))|\(skin?.identity ?? 0)" as NSString
    if let cached = loomSymbolImages.object(forKey: key) { return cached }
    if let drawing = skin?.image(named: parts[1]), drawing.size.width > 0, drawing.size.height > 0 {
        let image = drawing.precomposed(color, flipVertical: parts.count == 5, zoom: CGFloat(size) / max(drawing.size.width, drawing.size.height))
        loomSymbolImages.setObject(image, forKey: key)
        return image
    }
    guard #available(macOS 11.0, *), let base = LoomImage(symbol: parts[1], size: size, weight: .regular) else { return nil }
    let image = base.precomposed(color, flipVertical: parts.count == 5)
    loomSymbolImages.setObject(image, forKey: key)
    return image
}

func telegramLoomRetheme(_ context: inout LoomUIContext, _ presentation: TelegramPresentationTheme) {
    let loomTheme = telegramLoomTheme(presentation)
    context.theme = loomTheme
    context.previewNativeControl = { element, size, scale in
        element.kind == .textField && !LoomRichInputControl.isRich(element) ? LoomInputControl.preview(element, size: size, scale: scale, theme: loomTheme) : nil
    }
}

private enum LoomImageTint {
    case none, fixed(PlatformColor), palette(KeyPath<ColorPalette, PlatformColor>), alpha(KeyPath<ColorPalette, PlatformColor>, CGFloat), derived((ColorPalette) -> PlatformColor)

    func resolve(_ colors: ColorPalette) -> PlatformColor? {
        switch self {
        case .none: return nil
        case let .fixed(color): return color
        case let .derived(color): return color(colors)
        case let .palette(path): return colors[keyPath: path]
        case let .alpha(path, alpha): return colors[keyPath: path].withAlphaComponent(alpha)
        }
    }
}

private let loomThemeImagePrefix = "theme:"
private let loomGrayImagePrefix = "gray:"

private func loomTintedThemeImage(_ name: String, colors: ColorPalette) -> CGImage? {
    let parts = name.dropFirst(loomThemeImagePrefix.count).split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
    guard let asset = parts.first, !asset.isEmpty else { return nil }
    guard let image = TelegramThemeImage(rawValue: asset).map(TelegramThemeHooks.shared.image) ?? TelegramVectorIcons.named(asset) else { return nil }
    guard parts.count > 1 else { return image.precomposed() }
    guard var tint = LoomTheme.telegramColors(colors)[parts[1]] ?? (parts[1].hasPrefix("#") ? PlatformColor(hexString: parts[1]) : nil) else { return nil }
    if parts.count == 3 {
        guard let alpha = Double(parts[2]), alpha >= 0, alpha <= 1 else { return nil }
        tint = tint.withAlphaComponent(CGFloat(alpha))
    }
    return image.precomposed(tint)
}

private enum LoomImageSpec {
    case icon(TelegramIconsTheme.Key), uprightIcon(TelegramIconsTheme.Key), rowsFlippedIcon(TelegramIconsTheme.Key)
    case highlightIcon(TelegramIconsTheme.Key, KeyPath<ColorPalette, PlatformColor>), dimIcon(TelegramIconsTheme.Key), darkOrTextIcon(TelegramIconsTheme.Key)
    case themeImage(TelegramThemeImage, LoomImageTint), namedAsset(String, LoomImageTint), file(URL?, LoomImageTint)
    case systemSymbol(String, CGFloat, LoomFontWeight, KeyPath<ColorPalette, PlatformColor>)
    case notifySettings(TelegramThemeImage), aiSymbol(String)
}

private func loomUprightImage(_ image: CGImage) -> CGImage? {
    guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return image }
    ctx.translateBy(x: 0, y: CGFloat(image.height))
    ctx.scaleBy(x: 1, y: -1)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return ctx.makeImage()
}

private let loomBaseDirectIcons: [(String, TelegramIconsTheme.Key)] = [
    ("icon.tabContacts", .tab_contacts), ("icon.tabContactsActive", .tab_contacts_active),
    ("icon.installedStickersReactions", .installed_stickers_reactions), ("icon.emojiPredictionDisable", .disableEmojiPrediction),
    ("icon.ivAudioPlay", .ivAudioPlay), ("icon.ivAudioPause", .ivAudioPause), ("icon.chatMapPin", .chatMapPin), ("icon.chatNavigation.scroller", .chatScrollUp), ("icon.chatNavigation.mentions", .chatMention), ("icon.chatNavigation.reactions", .chat_reactions_badge), ("icon.chatNavigation.pollVotes", .chat_poll_votes_badge),
    ("icon.reactionsShowMore", .reactions_show_more),
    ("icon.premiumLockGray", .premium_lock_gray), ("icon.premiumLock", .premium_lock), ("icon.settingsQrCode", .wallet_qr), ("icon.generalSelect", .generalSelect),
    ("icon.widgetPeers.favorite", .widget_peers_favorite), ("icon.widgetPeers.favorite.active", .widget_peers_favorite_active), ("icon.widgetPeers.recent", .widget_peers_recent), ("icon.widgetPeers.recent.active", .widget_peers_recent_active),
    ("icon.widgetPeers.both", .widget_peers_both), ("icon.widgetPeers.both.active", .widget_peers_both_active), ("icon.fastCopyLink", .fast_copy_link),
    ("icon.widgetAppearance.system", .empty_chat_system), ("icon.widgetAppearance.system.active", .empty_chat_system_active), ("icon.widgetAppearance.dark", .empty_chat_dark), ("icon.widgetAppearance.dark.active", .empty_chat_dark_active),
    ("icon.widgetAppearance.light", .empty_chat_light), ("icon.widgetAppearance.light.active", .empty_chat_light_active), ("icon.widgetStickers.none", .empty_chat_stickers_none), ("icon.widgetStickers.none.active", .empty_chat_stickers_none_active),
    ("icon.widgetStickers.mysets", .empty_chat_stickers_mysets), ("icon.widgetStickers.mysets.active", .empty_chat_stickers_mysets_active), ("icon.widgetStickers.allsets", .empty_chat_stickers_allsets), ("icon.widgetStickers.allsets.active", .empty_chat_stickers_allsets_active),
    ("icon.boostPerk.story", .channel_feature_stories), ("icon.boostPerk.reaction", .channel_feature_reaction), ("icon.boostPerk.nameColor", .channel_feature_name_color), ("icon.boostPerk.profileColor", .channel_feature_cover_color),
    ("icon.boostPerk.profileIcon", .channel_feature_cover_icon), ("icon.boostPerk.linkColor", .channel_feature_link_color), ("icon.boostPerk.linkIcon", .channel_feature_link_icon), ("icon.boostPerk.emojiStatus", .channel_feature_status),
    ("icon.boostPerk.wallpaper", .channel_feature_background), ("icon.boostPerk.customWallpaper", .channel_feature_background_photo), ("icon.boostPerk.audioTranscription", .channel_feature_voice_to_text), ("icon.boostPerk.emojiPack", .channel_feature_emoji_pack),
    ("icon.boostPerk.noAds", .channel_feature_no_ads), ("icon.boostPerk.autoTranslation", .channel_feature_autotranslate), ("icon.scam", .scam), ("icon.fake", .fake),
    ("icon.verifyDialog", .verifyDialog), ("icon.chatAttachLocation", .chatAttachLocation), ("icon.locationPin", .locationPin), ("icon.locationMapLocated", .locationMapLocated),
    ("icon.locationMapPin", .locationMapPin), ("icon.locationMapLocate", .locationMapLocate), ("icon.emptySearch", .emptySearch), ("icon.groupStickerNotFound", .groupStickerNotFound),
    ("icon.stickerPackDelete", .stickerPackDelete), ("icon.chatSearch", .chatSearch), ("icon.emojiSmileTab", .emojiSmileTab), ("icon.chatActions", .chatActions),
    ("icon.chatActionInfo", .chatActionInfo), ("icon.chatActionsActive", .chatActionsActive), ("icon.composeNewChat", .composeNewChat), ("icon.chatListContactsAdd", .contactsNewContact),
    ("icon.chatListBack", .chatNavigationBack), ("icon.chatListProxyOff", .proxyEnable), ("icon.chatListProxyOnline", .proxyEnabled), ("icon.chatListProxyConnecting", .proxyState),
    ("icon.instantViewActions", .instantViewActions), ("icon.instantViewActionsActive", .instantViewActionsActive), ("icon.instantViewBack", .instantViewBack), ("icon.instantViewSafari", .instantViewSafari),
    ("icon.instantViewShare", .instantViewShare), ("icon.channelStatsLikes", .channel_stats_likes), ("icon.channelStatsShares", .channel_stats_shares), ("icon.storageMusicPlay", .storage_music_play),
    ("icon.storageMusicPause", .storage_music_pause), ("icon.storageMediaPlay", .storage_media_play), ("icon.chatToggleSelected", .chatToggleSelected), ("icon.chatToggleUnselected", .chatToggleUnselected),
    ("icon.peerMediaDownloadFileStart", .peerMediaDownloadFileStart), ("icon.peerMediaDownloadFilePause", .peerMediaDownloadFilePause), ("icon.chatInstantView", .chatInstantView), ("icon.deleteItem", .deleteItem), ("icon.newChatCamera", .newChatCamera),
    ("icon.deleteItemDisabled", .deleteItemDisabled), ("icon.resort", .resort), ("icon.recentDismiss", .recentDismiss), ("icon.statisticsReactions", .channel_stats_likes),
    ("icon.chatGroupToggleSelected", .chatGroupToggleSelected), ("icon.chatGroupToggleUnselected", .chatGroupToggleUnselected), ("icon.generalCheck", .generalCheck), ("icon.profileEditPhoto", .profile_edit_photo),
    ("icon.proxyConnectedListItem", .proxyConnectedListItem), ("icon.proxyNextWaitingListItem", .proxyNextWaitingListItem), ("icon.proxyInfoListItem", .proxyInfoListItem), ("icon.proxyDeleteListItem", .proxyDeleteListItem),
    ("icon.pollAddOption", .pollAddOption), ("icon.pollSelected", .poll_selected), ("icon.sendMessageLarge", .send_message_large),
    ("icon.chatOverlayVoiceRecording", .chatOverlayVoiceRecording), ("icon.chatOverlayVideoRecording", .chatOverlayVideoRecording), ("icon.chatInputRecordVoice", .chat_input_record_voice), ("icon.chatInputRecordVideo", .chat_input_record_video),
    ("icon.chatEntertainment", .chatEntertainment), ("icon.chatInlineDismiss", .chatInlineDismiss), ("icon.chatInputStar", .chat_input_star), ("icon.twoStepVerificationCreateIntro", .twoStepVerificationCreateIntro),
    ("icon.chatEntertainmentSticker", .chatEntertainmentSticker), ("icon.chatActiveReplyMarkup", .chatActiveReplyMarkup), ("icon.chatDisabledReplyMarkup", .chatDisabledReplyMarkup), ("icon.inputChannelMute", .inputChannelMute),
    ("icon.inputChannelUnmute", .inputChannelUnmute), ("icon.chatInputSendGift", .chat_input_send_gift), ("icon.chatInputSuggestPost", .chat_input_suggest_post), ("icon.chatInputScheduled", .chatInputScheduled), ("icon.chatSecretTimer", .chatSecretTimer),
    ("icon.chatInputAttach", .chat_input_attach), ("icon.chatInputAi", .chat_input_ai), ("icon.disableEmojiPrediction", .disableEmojiPrediction),
    ("icon.chatHeaderDone", .chat_header_done),
    ("icon.profile_message", .profile_message), ("icon.profile_call", .profile_call), ("icon.profile_video_call", .profile_video_call), ("icon.profile_mute", .profile_mute), ("icon.profile_unmute", .profile_unmute),
    ("icon.profile_report", .profile_report), ("icon.profile_secret_chat", .profile_secret_chat), ("icon.profile_share", .profile_share), ("icon.profile_unblock", .profile_unblock), ("icon.profile_block", .profile_block),
    ("icon.profile_more", .profile_more), ("icon.profile_add_member", .profile_add_member), ("icon.profile_boost", .profile_boost), ("icon.profile_archive", .profile_archive), ("icon.profile_voice_chat", .profile_voice_chat),
    ("icon.profile_stats", .profile_stats), ("icon.profile_leave", .profile_leave), ("icon.profile_join_channel", .profile_join_channel), ("icon.profile_translate", .profile_translate), ("icon.profile_search", .profile_search),
]

private let loomBaseUprightIcons: [(String, TelegramIconsTheme.Key)] = [
    ("icon.contactSetPhoto", .contact_set_photo), ("icon.settingsNotifications", .settingsNotifications), ("icon.create_new_message_general", .create_new_message_general), ("icon.chat_filter_add", .chat_filter_add),
    ("icon.notificationSoundAdd", .notification_sound_add), ("icon.settingsPrivacy", .settingsSecurity), ("icon.settingsStorage", .settingsStorage), ("icon.settingsLanguage", .settingsLanguage),
    ("icon.settingsAppearance", .settingsAppearance), ("icon.settingsStickers", .settingsStickers), ("icon.settingsProfile", .settingsProfile), ("icon.settingsProxy", .settingsProxy),
    ("icon.settingsAskQuestion", .settingsAskQuestion), ("icon.settingsFaq", .settingsFaq), ("icon.logoutOptionAddAccount", .logoutOptionAddAccount), ("icon.logoutOptionSetPasscode", .logoutOptionSetPasscode),
    ("icon.logoutOptionClearCache", .logoutOptionClearCache), ("icon.logoutOptionChangePhoneNumber", .logoutOptionChangePhoneNumber), ("icon.logoutOptionContactSupport", .logoutOptionContactSupport), ("icon.chatListPinned", .pinnedImage),
    ("icon.chatListMuted", .dialogMuteImage), ("icon.stickersAddFeatured", .stickersAddFeatured), ("icon.stickersAddedFeatured", .stickersAddedFeatured), ("icon.installedStickersSuggest", .installed_stickers_suggest),
    ("icon.installedStickersLoop", .installed_stickers_loop), ("icon.installedStickersTrending", .installed_stickers_trending), ("icon.installedStickersArchive", .installed_stickers_archive), ("icon.installedStickersCustomEmoji", .installed_stickers_custom_emoji),
    ("icon.installedStickersDynamicOrder", .installed_stickers_dynamic_order), ("icon.statisticsShares", .channel_stats_shares), ("icon.clearChatHistory", .destruct_clear_history),
    ("icon.proxyAddProxy", .proxyAddProxy), ("icon.generalDelete", .general_delete), ("icon.peerInfoAddMember", .peerInfoAddMember), ("icon.profile_removed", .profile_removed),
    ("icon.chatSearchUp", .chatSearchUp), ("icon.chatSearchUpDisabled", .chatSearchUpDisabled), ("icon.chatSearchDown", .chatSearchDown), ("icon.chatFilterAdd", .chat_filter_add),
    ("icon.settingsGeneral", .settingsGeneral), ("icon.settingsStories", .settingsStories), ("icon.settingsSessions", .settingsSessions), ("icon.settingsPassport", .settingsPassport),
    ("icon.settingsBusiness", .settingsBusiness), ("icon.settingsWallet", .settingsWallet), ("icon.settingsFilters", .settingsFilters), ("icon.settingsUpdate", .settingsUpdate),
    ("icon.settingsGeneralActive", .settingsGeneralActive), ("icon.settingsStoriesActive", .settingsStoriesActive), ("icon.settingsProxyActive", .settingsProxyActive), ("icon.settingsStickersActive", .settingsStickersActive),
    ("icon.settingsNotificationsActive", .settingsNotificationsActive), ("icon.settingsLanguageActive", .settingsLanguageActive), ("icon.settingsAppearanceActive", .settingsAppearanceActive), ("icon.settingsPrivacyActive", .settingsSecurityActive),
    ("icon.settingsStorageActive", .settingsStorageActive), ("icon.settingsSessionsActive", .settingsSessionsActive), ("icon.settingsPassportActive", .settingsPassportActive), ("icon.settingsBusinessActive", .settingsBusinessActive),
    ("icon.settingsWalletActive", .settingsWalletActive), ("icon.settingsFaqActive", .settingsFaqActive), ("icon.settingsAskQuestionActive", .settingsAskQuestionActive), ("icon.settingsFiltersActive", .settingsFiltersActive),
    ("icon.settingsUpdateActive", .settingsUpdateActive), ("icon.settingsPremium", .settingsPremium), ("icon.settingsGiftPremium", .settingsGiftPremium), ("icon.settingsStars", .settingsStars),
    ("icon.account_set_status", .account_set_status), ("icon.account_change_status", .account_change_status), ("icon.account_settings_set_password", .account_settings_set_password), ("icon.account_add_account", .account_add_account),
    ("icon.headerNext", .generalNext),
]

private let loomBaseAssets: [(String, TelegramThemeImage)] = [
    ("icon.starCurrency", .iconStarCurrency), ("icon.chatAdmins", .iconChatAdmins), ("icon.liteMode.video", .iconLiteModeVideos), ("icon.liteMode.gif", .iconLiteModeGifs),
    ("icon.liteMode.stickers", .iconLiteModeStickers), ("icon.liteMode.emoji", .iconLiteModeEmoji), ("icon.liteMode.emoji_effects", .iconLiteModeEmojiEffects), ("icon.liteMode.animations", .iconLiteModeEffects),
    ("icon.liteMode.blur", .iconLiteModeBlur), ("icon.liteMode.menu_animations", .iconLiteModeMenu),
]

private let loomThemeImageSpecs: [String: LoomImageSpec] = {
    var table: [String: LoomImageSpec] = [:]
    let directIcons: [(String, TelegramIconsTheme.Key)] = [
        ("icon.emptyChat", .chatEmpty), ("icon.newsFeedbackDislike", .msg_emoji_dislike), ("icon.newsThumbPlay", .chat_list_thumb_play), ("icon.chatHeaderDismiss", .chat_header_dismiss),
        ("icon.chatAttachCamera", .chatAttachCamera), ("icon.chatHeaderTranslate", .chat_header_translate), ("icon.chatHeaderTranslateActions", .chat_header_translate_actions), ("icon.chatHeaderBotSettings", .chat_header_bot_settings),
        ("icon.affiliateNext", .generalNext), ("icon.calendarBack", .calendarBack), ("icon.calendarBackDisabled", .calendarBackDisabled), ("icon.calendarNext", .calendarNext),
        ("icon.calendarNextDisabled", .calendarNextDisabled), ("icon.storySearchLivePhoto", .livePhotoBadge), ("icon.peerMediaEmpty", .mediaEmptyShared), ("icon.storySearchPin", .locationPin),
        ("icon.premiumGiftingPerkNext", .premium_boarding_feature_next), ("icon.stickersRemove", .stickersRemove), ("icon.glassClose", .glass_close), ("icon.passcodeLogin", .passcodeLogin),
        ("icon.starReactionAnonymous", .chat_hidden_author), ("icon.starsPurchaseSubscription", .avatar_star_badge_large_gray), ("icon.videoPlayerPlay", .videoPlayerPlay), ("icon.videoPlayerPause", .videoPlayerPause),
        ("icon.videoPlayerRewind15Forward", .videoPlayerRewind15Forward), ("icon.videoPlayerRewind15Backward", .videoPlayerRewind15Backward), ("icon.videoPlayerVolume", .videoPlayerVolume), ("icon.videoPlayerVolumeOff", .videoPlayerVolumeOff),
        ("icon.videoPlayerPIPIn", .videoPlayerPIPIn), ("icon.videoPlayerPIPOut", .videoPlayerPIPOut), ("icon.videoPlayerEnterFullScreen", .videoPlayerEnterFullScreen), ("icon.videoPlayerExitFullScreen", .videoPlayerExitFullScreen),
        ("icon.videoPlayerClose", .videoPlayerClose), ("icon.galleryPipPlay", .gallery_pip_play), ("icon.galleryPipPause", .gallery_pip_pause), ("icon.galleryPipMuted", .gallery_pip_muted),
        ("icon.galleryPipUnmuted", .gallery_pip_unmuted), ("icon.galleryPipOut", .gallery_pip_out), ("icon.galleryPipClose", .gallery_pip_close), ("icon.storyMediaPin", .chatSwiping_pin),
        ("icon.avatarStarBadgeLarge", .avatar_star_badge_large_gray), ("icon.peerVerified", .verifyDialog), ("icon.premiumRequiredForward", .premium_required_forward), ("icon.peerVerifiedActive", .verifyDialogActive),
        ("icon.peerScam", .scam), ("icon.peerScamActive", .scamActive), ("icon.peerFake", .fake), ("icon.peerFakeActive", .fakeActive),
        ("icon.sentFailed", .sentFailed), ("icon.storyViewers.view", .story_view_read), ("icon.audioPlaceholder", .playerMusicPlaceholder), ("icon.playlist.previous", .playlist_prev),
        ("icon.playlist.previousLocked", .playlist_prev_locked), ("icon.playlist.next", .playlist_next), ("icon.playlist.nextLocked", .playlist_next_locked), ("icon.playlist.order.normal", .playlist_order_normal),
        ("icon.playlist.order.reversed", .playlist_order_reversed), ("icon.playlist.order.random", .playlist_order_random), ("icon.playlist.repeat.none", .playlist_repeat_none), ("icon.playlist.repeat.one", .playlist_repeat_one),
        ("icon.playlist.repeat.circle", .playlist_repeat_circle), ("icon.audioPlay", .chatMusicPlay), ("icon.audioPause", .chatMusicPause), ("icon.stickerPanelClear", .wallpaper_color_close), ("icon.wallpaperColorAdd", .wallpaper_color_add),
        ("icon.shareModalClose", .modalClose), ("icon.chatNavigationBack", .chatNavigationBack), ("icon.modalShare", .modalShare), ("icon.chatSendMessage", .chatSendMessage),
        ("icon.callBarMuted", .callInlineMuted), ("icon.callBarUnmuted", .callInlineUnmuted), ("icon.callBarEnd", .callInlineDecline),
    ]
    for (name, key) in directIcons { table[name] = .icon(key) }
    for (name, key) in [("icon.joinGroupCallClose", TelegramIconsTheme.Key.glass_close), ("icon.quickSwitcherAddAccount", TelegramIconsTheme.Key.account_add_account), ("icon.callOutgoing", TelegramIconsTheme.Key.callOutgoing)] { table[name] = .uprightIcon(key) }
    for (name, key) in [("icon.folderShareCreate", TelegramIconsTheme.Key.group_invite_via_link), ("icon.folderShareLink", TelegramIconsTheme.Key.folder_invite_link), ("icon.folderShareRevokedLink", TelegramIconsTheme.Key.folder_invite_link_revoked),
                        ("icon.privacy.twoStep", TelegramIconsTheme.Key.privacySettings_twoStep), ("icon.privacy.passcode", TelegramIconsTheme.Key.privacySettings_passcode),
                        ("icon.privacy.blocked", TelegramIconsTheme.Key.privacySettings_blocked), ("icon.privacy.autoDelete", TelegramIconsTheme.Key.privacy_settings_autodelete)] { table[name] = .rowsFlippedIcon(key) }
    for (name, key, path) in [("icon.chatListComposeOptions", TelegramIconsTheme.Key.chatActions, \ColorPalette.accent), ("icon.authProxyEnable", TelegramIconsTheme.Key.proxyEnable, \ColorPalette.text), ("icon.authProxyEnabled", TelegramIconsTheme.Key.proxyEnabled, \ColorPalette.text), ("icon.authProxyState", TelegramIconsTheme.Key.proxyState, \ColorPalette.text), ("icon.chatEntertainment.hover", TelegramIconsTheme.Key.chatEntertainment, \ColorPalette.accent), ("icon.chatEntertainmentSticker.hover", TelegramIconsTheme.Key.chatEntertainmentSticker, \ColorPalette.accent)] { table[name] = .highlightIcon(key, path) }
    for (name, key) in [("icon.galleryShare", TelegramIconsTheme.Key.galleryShare), ("icon.galleryMore", TelegramIconsTheme.Key.galleryMore), ("icon.galleryZoomIn", TelegramIconsTheme.Key.galleryZoomIn), ("icon.galleryZoomOut", TelegramIconsTheme.Key.galleryZoomOut), ("icon.galleryRotate", TelegramIconsTheme.Key.galleryRotate), ("icon.galleryFastSave", TelegramIconsTheme.Key.galleryFastSave)] { table[name] = .icon(key); table[name + "Dim"] = .dimIcon(key) }
    let darkOrText: [(String, TelegramIconsTheme.Key)] = [
        ("icon.gifPanelRecent", .gif_recent), ("icon.gifPanelRecentActive", .gif_recent_active), ("icon.gifPanelTrending", .gif_trending), ("icon.gifPanelTrendingActive", .gif_trending_active),
        ("icon.stickerPanelFavorite", .stickers_favorite), ("icon.stickerPanelFavoriteActive", .stickers_favorite_active), ("icon.stickerPanelRecent", .emojiRecentTab), ("icon.stickerPanelRecentActive", .emojiRecentTabActive),
        ("icon.stickerPanelFeatured", .stickers_add_featured), ("icon.stickerPanelFeaturedUnread", .stickers_add_featured_unread),
    ]
    for (name, key) in darkOrText { table[name] = .darkOrTextIcon(key) }
    let themeGroups: [(LoomImageTint, [(String, TelegramThemeImage)])] = [
        (.none, [
            ("icon.statusPremium", .iconPeerPremium), ("icon.statusPremiumLarge", .iconPremiumStickerPack),
        ]),
        (.palette(\.darkGrayText), [("icon.instantViewFavicon", .iconInstantViewFavicon)]),
        (.palette(\.accent), [
            ("icon.chatSearchToken", .iconSearchInputTag), ("icon.auctionTopBidders", .iconAuctionInfoOption1), ("icon.auctionBidCarryover", .iconAuctionInfoOption2),
            ("icon.auctionMissedBidders", .iconAuctionInfoOption3),
        ]),
        (.fixed(.white), [
            ("icon.monoforumAll", .iconSidebarAllChats), ("icon.monoforumNew", .iconNewThreadSmall), ("icon.monoforumToggle", .iconMonoforumToggle),
            ("icon.monoforumPin", .iconMonoforumPin), ("icon.monoforumLock", .iconMonoforumLock),
            ("icon.mediaSensitive", .iconMediaSensitiveContent),
        ]),
        (.palette(\.grayIcon), [
            ("icon.searchField", .iconSearchField), ("icon.searchClear", .iconSearchClear),
        ]),
        (.palette(\.underSelectedColor), [
            ("icon.premiumLock", .iconPremiumLock),
        ]),
        (.palette(\.greenUI), [
            ("icon.storyViewers.repost", .iconStoryRepostFrom), ("icon.storyViewers.forward", .iconStoryForwarded),
        ]),
        (.alpha(\.grayText, 0.75), [
            ("icon.menuLock", .iconEmojiLock),
        ]),
        (.alpha(\.accent, 0.2), [("icon.chatSearchTagPremium", .iconSavedMessagesPremiumTag)]),
        (.alpha(\.accent, 0.6), [("icon.chatSearchTagSelected", .iconSavedMessagesPremiumTag)]),
        (.alpha(\.listBackground, 0.25), [("icon.chatSearchTag", .iconSavedMessagesPremiumTag)]),
    ]
    for (tint, entries) in themeGroups { for (name, image) in entries { table[name] = .themeImage(image, tint) } }
    table["icon.optionLock"] = .themeImage(.iconOptionLock, .none)
    let namedGroups: [(LoomImageTint, [(String, String)])] = [
        (.none, [
            ("icon.walletQrGram", "Wallet_QrGram"), ("icon.walletTopGram", "Wallet_TopGram"), ("icon.walletSwap", "Wallet_Swap"), ("icon.walletTon", "Wallet_Ton"),
            ("icon.quote", "Icon_Quote"), ("icon.copyCode", "Icon_CopyCode"), ("icon.walletTransactionGram", "Wallet_TransactionGram"), ("icon.walletPathGram", "Wallet_PathGram"),
            ("icon.statusStarParticle", "particle"),
        ]),
        (.palette(\.text), [
            ("icon.modalClose", "Icon_Pip_Close"),
            ("icon.navigationBack", "Icon_NavigationBack"), ("icon.menuMore", "Icon_Menu_More"),
            ("icon.menuSelected", "Icon_Menu_Selected"),
            ("icon.videoCaptions", "menu_captions"),
        ]),
        (.fixed(.white), [
            ("icon.videoSettings", "Icon_VideoSettings"), ("icon.secretTimer", "Icon_SecretTimer"),
        ]),
        (.palette(\.revealAction_accent_foreground), [
            ("icon.newsInteresting", "NewsInteresting"), ("icon.newsExpanded", "NewsExpanded"), ("icon.newsCompact", "NewsCompact"),
        ]),
        (.derived(walletDefaultAccent(for:)), [
            ("icon.Wallet_InfoFast", "Wallet_InfoFast"), ("icon.Wallet_InfoCheap", "Wallet_InfoCheap"), ("icon.Wallet_InfoVerified", "Wallet_InfoVerified"), ("icon.Wallet_InfoSend", "Wallet_InfoSend"),
            ("icon.Wallet_InfoTrade", "Wallet_InfoTrade"), ("icon.Wallet_InfoStore", "Wallet_InfoStore"), ("icon.Wallet_InfoUseful", "Wallet_InfoUseful"), ("icon.Wallet_InfoHidden", "Wallet_InfoHidden"),
            ("icon.Wallet_InfoWarning", "Wallet_InfoWarning"), ("icon.Wallet_InfoShield", "Wallet_InfoShield"),
        ]),
        (.alpha(\.text, 0.5), [
            ("icon.walletPathUser", "Wallet_PathUser"), ("icon.walletPathGift", "Wallet_PathGift"), ("icon.walletPathSettings", "Wallet_PathSettings"),
        ]),
        (.fixed(PlatformColor(rgb: 0x087cff)), [
            ("icon.walletReceiveCopy", "Wallet_ReceiveCopy"), ("icon.walletReceiveBuy", "Wallet_ButtonBuy"),
        ]),
    ]
    for (tint, entries) in namedGroups { for (name, asset) in entries { table[name] = .namedAsset(asset, tint) } }
    let namedAssets: [(String, String, LoomImageTint)] = [
        ("icon.chatListSearchAddPeer", "Icon_SearchFilter_AddPeer", .palette(\.grayIcon)), ("icon.chatListSearchAddPeerActive", "Icon_SearchFilter_AddPeer", .palette(\.underSelectedColor)), ("icon.fragmentAds", "Icon_Fragment_Ads", .palette(\.accent)),
        ("icon.fragmentTonPayment", "Icon_Fragment_TonPayment", .palette(\.accent)), ("icon.starsWithdrawLock", "Icon_Fragment_Lock", .palette(\.underSelectedColor)),
        ("icon.fragmentAdsLock", "Icon_Fragment_Lock", .palette(\.accent)), ("icon.fragmentWithdrawLock", "Icon_Fragment_Lock", .palette(\.underSelectedColor)),
        ("icon.fragmentSplitRevenue", "Icon_Fragment_SplitRevenue", .palette(\.accent)), ("icon.fragmentAdsRevenue", "Icon_Fragment_SplitRevenue", .palette(\.accent)),
        ("icon.fragmentMonetization", "Icon_Fragment_Monetization", .palette(\.underSelectedColor)),
        ("icon.appUpdate.white", "Icon_AppUpdate", .fixed(PlatformColor(0xffffff))), ("icon.appUpdate.black", "Icon_AppUpdate", .fixed(PlatformColor(0x000000))),
    ]
    for (name, asset, tint) in namedAssets { table[name] = .namedAsset(asset, tint) }
    table["icon.walletStakingWithdrawal"] = .file(walletResourceURL("WalletStakingWithdrawal", withExtension: "pdf"), .derived(walletDefaultAccent(for:)))
    table["icon.walletKeyUpdate"] = .file(walletResourceURL("WalletTransactionKeyLarge", withExtension: "pdf"), .fixed(.white))
    let walletAssets: [(String, LoomImageTint)] = [
        ("Wallet_TransactionArrow", .none), ("Wallet_TransactionGram", .none), ("Wallet_TransactionGramHighlight", .none), ("Wallet_AccountProtection", .none),
        ("Wallet_MoveToGifts", .none), ("Wallet_Ton", .none), ("Wallet_TransactionUsdt", .none), ("Wallet_TransactionCollectible", .none),
        ("Wallet_TransactionGram.gray", .palette(\.grayText)), ("Wallet_TransactionUsdt.gray", .palette(\.grayText)), ("Wallet_TransactionCollectible.gray", .palette(\.grayText)),
        ("Wallet_TransactionGram.red", .palette(\.redUI)), ("Wallet_TransactionUsdt.red", .palette(\.redUI)), ("Wallet_TransactionCollectible.red", .palette(\.redUI)),
        ("Wallet_TransactionCollectible.green", .palette(\.greenUI)), ("Wallet_TransactionCollectible.text", .palette(\.text)), ("Wallet_TransactionCollectibleLarge.gray", .palette(\.grayText)),
        ("Wallet_TransactionGram.accent", .derived(walletDefaultAccent(for:))),
        ("Wallet_TransactionContract.white", .fixed(.white)), ("Wallet_TransactionCard.white", .fixed(.white)), ("Wallet_TransactionWalt.white", .fixed(.white)), ("Icon_SecretTimer.white", .fixed(.white)),
    ]
    for (name, tint) in walletAssets { table["icon." + name] = .namedAsset(String(name.prefix { $0 != "." }), tint) }
    table["icon.walletAddressInfo"] = .file(walletResourceURL("WalletAddressInfo", withExtension: "pdf"), .derived(walletDefaultAccent(for:)))
    table["icon.walletStakingEarnings"] = .file(walletResourceURL("WalletStakingEarnings", withExtension: "pdf"), .fixed(.white))
    table["icon.walletTransactionKey"] = .file(walletResourceURL("WalletTransactionKey", withExtension: "pdf"), .fixed(.white))
    let symbols: [(String, String, CGFloat, LoomFontWeight, KeyPath<ColorPalette, PlatformColor>)] = [
        ("shortcutLibraryPinned", "checkmark.circle.fill", 15, .regular, \.accent), ("shortcutLibraryMore", "ellipsis", 14, .semibold, \.grayIcon),
        ("automationSchedule", "clock.fill", 15, .bold, \.underSelectedColor), ("automationWatch", "bell.fill", 15, .bold, \.underSelectedColor),
        ("automationPaused", "pause.fill", 15, .bold, \.underSelectedColor), ("taskFinished", "checkmark", 15, .bold, \.underSelectedColor),
        ("taskFailed", "xmark", 15, .bold, \.underSelectedColor), ("taskStopped", "stop.fill", 15, .bold, \.underSelectedColor),
        ("richEditorClose", "xmark", 16, .medium, \.text),
    ]
    for (name, sym, size, weight, path) in symbols { table["icon." + name] = .systemSymbol(sym, size, weight, path) }
    for sym in ["bubble.left.and.text.bubble.right", "checkmark.shield", "macwindow", "waveform"] {
        let name = "symbol:\(sym):18:accent"
        table[name] = .aiSymbol(name)
    }
    for side in 1...6 { table["diceStake:side:\(side)"] = .namedAsset("dice_\(side)", .none) }
    for brand in ["unknown", "visa", "mastercard", "amex", "diners", "discover", "jcb"] {
        table["icon.paymentCard." + brand] = .namedAsset("stp_card_" + brand, .none)
    }
    for (key, img) in [("privateChats", TelegramThemeImage.iconSettingsNotifyPrivateChats), ("groupChats", .iconSettingsNotifyGroupChats), ("channels", .iconSettingsNotifyChannels), ("stories", .iconSettingsNotifyStories), ("reactions", .iconSettingsNotifyReactions)] {
        table["icon.notify." + key] = .notifySettings(img)
    }
    for index in 2 ... 4 { table["icon.groupCallRecordAvatar\(index)"] = .namedAsset("Icon_GroupCall_Record_Avatar\(index)", .none) }
    table["icon.settingsMoney"] = .namedAsset("Icon_SettingsMoney", .none)
    return table
}()

private func loomStakingButtonSymbol(_ symbol: String, fallback: NSImage.Name) -> LoomImage? {
    if #available(macOS 11.0, *), let image = LoomImage(symbol: symbol, size: 17, weight: .regular) {
        return image
    }
    return TelegramVectorIcons.named(fallback)
}

private func renderLoomCustomImage(_ name: String, presentation: TelegramPresentationTheme) -> CGImage? {
    let colors = presentation.colors, icons = presentation.icons
    switch name {
    case "icon.chatSelectionUnselected": return presentation.chat_toggle_unselected
    case "icon.editAccountCamera": return LoomImageTransform.tinted(icons[.chatAttachCamera], color: .white, space: deviceColorSpace)
    case "icon.widgetCarouselPrevious": return TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(colors.text, flipHorizontal: true)
    case "icon.quickSwitcherAddAccountActive": return loomUprightImage(TelegramThemeHooks.shared.image(.iconAccountAddAccount).precomposed(colors.underSelectedColor, flipVertical: true))
    case "icon.affiliateLinkBadge": return TelegramThemeHooks.shared.image(.iconAffiliateLinkSmallBadge).cgImage(scale: System.backingScale)
    case "icon.dictator", "icon.dictator:installed": return DictatorArtwork.icon(size: 20)
    case "ai.logo": return AIAssistantArtwork.dictatorLogo(size: 84) ?? AIAssistantArtwork.badge(size: 84)
    case "icon.inviteLinkAccentGlyph": return TelegramThemeHooks.shared.image(.iconExportedInvitationLink).precomposed(colors.underSelectedColor.sRGB.lightness < 0.5 ? .black : .white)
    case "icon.passcodeTouchId": return LoomImage(icons[.passcodeTouchId], size: CGSize(width: 16, height: 16)).precomposed()
    case "icon.starReactionCount": return TelegramThemeHooks.shared.image(.iconPeerPremium).precomposed(.white, zoom: 0.875)
    case "icon.videoPlayerScrubber": return generateShapeImage(NSMakeSize(8, 8), fill: .circle(.white))
    case "icon.affiliateBadge":
        let image = TelegramThemeHooks.shared.image(.iconAffiliateBadge).precomposed()
        return generateShapeImage(NSMakeSize(35, 35), fill: .roundedRect(colors.background, radius: 17.5), icon: image, placement: .focused(image.systemSize))
    case "icon.createPhoneCall": return loomUprightImage(TelegramThemeHooks.shared.image(.iconCreatePhoneCall).precomposed(colors.accent, flipVertical: true))
    case "icon.peerPremium": return generatePremium(false, color: colors.accent, small: true)
    case "icon.peerPremiumActive": return generatePremium(false, color: colors.listSelectionText, small: true)
    case "icon.newBadge": return generateTextIcon_NewBadge(bgColor: colors.accent, textColor: colors.underSelectedColor)
    case "icon.roundVideoMute": return TelegramThemeHooks.shared.image(.iconVideoMessageMutedIcon).cgImage
    case "icon.communityHidden": return TelegramThemeHooks.shared.image(.iconCommunityHidden).cgImage
    case "icon.walletStakingMinus": return loomStakingButtonSymbol("minus.circle.fill", fallback: NSImage.removeTemplateName)?.precomposed(.white)
    case "icon.walletStakingPlus": return loomStakingButtonSymbol("plus.circle.fill", fallback: NSImage.addTemplateName)?.precomposed(colors.underSelectedColor)
    default: return nil
    }
}

private var bundledIconsTheme: (presentation: TelegramPresentationTheme, skin: Int, theme: LoomTheme)?

private func bundledIconsContext(_ context: LoomUIContext) -> LoomUIContext {
    guard let skin = TelegramVectorIcons.skin else { return context }
    let current = theme
    let bundled: LoomTheme
    if let cached = bundledIconsTheme, cached.presentation === current, cached.skin == skin.identity {
        bundled = cached.theme
    } else {
        bundled = telegramBundledIconsLoomTheme(current)
        bundledIconsTheme = (current, skin.identity, bundled)
    }
    var context = context
    context.theme.images = bundled.images
    context.theme.prefetchImages = bundled.prefetchImages
    context.theme.icons = nil
    return context
}

func telegramBundledIconsLoomTheme(_ presentation: TelegramPresentationTheme) -> LoomTheme {
    TelegramVectorIcons.bundled {
        telegramLoomTheme(presentation.withIcons(generateBundledIcons(from: presentation.colors, bubbled: presentation.bubbled)), bundledIcons: true)
    }
}

func telegramLoomTheme(_ presentation: TelegramPresentationTheme, bundledIcons: Bool = false) -> LoomTheme {
    let colors = presentation.colors
    let icons = presentation.icons
    let next = TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(colors.grayText.withAlphaComponent(0.5))
    let check = generateCheckSelected(foregroundColor: colors.accent, backgroundColor: colors.underSelectedColor)
    let peerCheck = TelegramThemeHooks.shared.image(.iconUsernameAvailability).precomposed(colors.accent)
    var fallbacks = loomNamedImages(check: check, icons: icons, upright: loomUprightImage)
    for source in [
        ChatListRowItem.namedImages(icons: icons, upright: loomUprightImage),
        NetworkUsageLoomImages.named(presentation, flipRows: loomRowsFlipped),
        StorageUsageLoomImages.named(flipRows: loomRowsFlipped),
    ] { for (name, image) in source { fallbacks[name] = image } }
    if #unavailable(macOS 11.0) {
        fallbacks["symbol:pin.fill:12:gray"] = fallbacks["icon.chatListPinned"]
        fallbacks["symbol:bell.slash.fill:11:gray"] = fallbacks["icon.chatListMuted"]
    }
    var cache: [String: CGImage] = [
        "icon.peerCheck": peerCheck,
    ]
    let monochrome = colors.parent.isMonochrome
    func resolve(_ name: String) -> CGImage? {
        if let hit = cache[name] { return hit }
        let resolved: CGImage?
        if let spec = loomThemeImageSpecs[name] {
            switch spec {
            case let .icon(key): resolved = icons[key]
            case let .uprightIcon(key): resolved = loomUprightImage(icons[key])
            case let .rowsFlippedIcon(key): resolved = loomRowsFlipped(icons[key])
            case let .highlightIcon(key, path): resolved = LoomImageTransform.tinted(icons[key], color: colors[keyPath: path].cgColor, space: deviceColorSpace)
            case let .dimIcon(key):
                resolved = LoomImage(icons[key]).precomposed(PlatformColor.white.withAlphaComponent(0.7))
            case let .darkOrTextIcon(key): resolved = colors.isDark ? icons[key] : LoomImage(icons[key]).precomposed(colors.text)
            case let .themeImage(image, tint): resolved = TelegramThemeHooks.shared.image(image).precomposed(tint.resolve(colors))
            case let .namedAsset(asset, tint): resolved = TelegramVectorIcons.named(asset)?.precomposed(tint.resolve(colors))
            case let .file(url, tint): resolved = url.flatMap { try? Data(contentsOf: $0) }.flatMap { LoomImage(data: $0) }?.precomposed(tint.resolve(colors))
            case let .systemSymbol(symbol, size, weight, path):
                if #available(macOS 11.0, *) {
                    resolved = LoomImage(symbol: symbol, size: size, weight: weight)?.precomposed(colors[keyPath: path])
                } else { resolved = nil }
            case let .notifySettings(image):
                let generated = generateSettingsIcon(TelegramThemeHooks.shared.image(image).precomposed(flipVertical: true))
                resolved = loomRowsFlipped(monochrome ? monochromeIcon(generated) : generated)
            case let .aiSymbol(symName):
                if #available(macOS 11.0, *), let image = loomSymbolImage(symName, colors: colors) {
                    resolved = image
                } else {
                    resolved = cache["ai.optionBadge"] ?? {
                        let badge = AIAssistantArtwork.badge(size: 18)
                        if let badge { cache["ai.optionBadge"] = badge }
                        return badge
                    }()
                }
            }
        } else if name.hasPrefix(loomThemeImagePrefix) {
            resolved = loomTintedThemeImage(name, colors: colors)
        } else if name.hasPrefix(loomGrayImagePrefix) {
            resolved = resolve(String(name.dropFirst(loomGrayImagePrefix.count))).map(monochromeIcon)
        } else if let custom = renderLoomCustomImage(name, presentation: presentation) {
            resolved = custom
        } else { return fallbacks[name]?() ?? loomSymbolImage(name, colors: colors) }
        if let resolved { cache[name] = resolved }
        return resolved
    }
    let images = LoomThemeImages { name in bundledIcons ? TelegramVectorIcons.bundled { resolve(name) } : resolve(name) }
    var loomTheme = LoomTheme.telegram(colors, nextIcon: next, images: images.image)
    loomTheme.icons = bundledIcons ? nil : TelegramVectorIcons.skin
    let nativeFonts: [(String, LoomFont)] = [
        ("chatListSearchTitle", presentation.fonts.medium(.title)), ("chatListSearchDate", presentation.fonts.normal(.short)),
        ("chatListMiniApp", presentation.fonts.medium(.text)), ("chatListMonoForum", presentation.fonts.normal(.small)),
        ("chatListSearchText", presentation.fonts.normal(.text)), ("chatListSearchApprovalTitle", presentation.fonts.medium(.header)),
        ("chatListSearchApprovalQuery", presentation.fonts.normal(.header)), ("tokenTitle", presentation.fonts.normal(.title)),
        ("chatListTopicPreview", presentation.fonts.normal(.text)), ("chatListTopicMain", presentation.fonts.normal(.text)),
        ("walletRecipientName", presentation.fonts.medium(.title)), ("walletRecipientUsername", presentation.fonts.normal(.text)),
        ("walletAddress", LoomFont.named("Menlo-Regular", size: 11.5) ?? .systemFont(ofSize: 11.5)),
        ("chatInputStateAction", presentation.fonts.normal(.title)), ("chatInputStateAction.medium", presentation.fonts.medium(.title)),
        ("chatInputSetupTitle", presentation.fonts.medium(.text)), ("chatInputSetupText", presentation.fonts.normal(.small)),
        ("appText", presentation.fonts.normal(.text)), ("appText.medium", presentation.fonts.medium(.text)),
    ]
    for (name, font) in nativeFonts { loomTheme.nativeFonts[name] = font }
    if presentation.fonts != .system { loomTheme.fontFamily = presentation.fonts }
    loomTheme.setNativeRichTruncationInk(presentation.colors.grayText.cgColor, for: "chatListTopicMain")
    loomTheme.imageScale = System.backingScale
    let filter = presentation.contentFilter
    if !filter.isIdentity { loomTheme.hostTextContentFilter = .init(id: filter, applyBGRA: filter.applyBGRA) }
    loomTheme.colors["emptyChatBackground"] = presentation.chatBackground.cgColor
    loomTheme.colors["emptyChatService"] = presentation.chatServiceItemColor.cgColor
    loomTheme.colors["emptyChatServiceText"] = presentation.chatServiceItemTextColor.cgColor
    LoomSkinThemeKeys.cascade(&loomTheme.colors)
    loomTheme.prefetchImages = images.prefetch
    loomTheme.wallpaperProvider = { (loomWallpaperMode(presentation.backgroundMode), 0) }
    return loomTheme
}

func loomNativeLink(_ value: Any) -> Any {
    if let markdown = value as? LoomMarkdownLink { return inAppLink.callback(markdown.target, { _ in }) }
    guard let target = value as? String else { return value }
    if LoomText.isValidEmail(target) || URL(string: target)?.scheme?.isEmpty == false { return inAppLink.external(link: target, false) }
    return inAppLink.callback(target, { _ in })
}

func telegramLoomContext(_ selected: TelegramPresentationTheme, tracksTheme: Bool = true) -> LoomUIContext {
    var context = LoomUIContext(theme: telegramLoomTheme(selected), localize: loomLocalized)
    #if DEBUG
    context.liveAppearance = LoomLiveRegistry.shared?.liveAppearance
    context.localize = { LoomDebugEditor.checkoutLocalization($0) ?? loomLocalized($0) }
    #endif
    context.theme.colors["themePreviewService"] = selected.chatServiceItemColor.cgColor
    context.theme.colors["themePreviewServiceSelected"] = selected.chatServiceItemColor.darker().cgColor
    context.libraries = telegramLoomLibraries
    context.textMenu = { view, menu in view.showTextMenu(menu, nativeLink: loomNativeLink) }
    context.copyText = { LoomView.copyTextToPasteboard($0) }
    context.copyAttributedText = { text in
        let (copy, rtf) = ChatAttributedTextValue.legacy(text) { LinkHooks.shared.copiedLinkURL(loomNativeLink($0)) }
        return copyToClipboard(copy.state, rtf: rtf)
    }
    context.nativeControls = [.textField]
    context.makeGlass = { Platform.current.glass.loomSurface($0, palette: tracksTheme ? { presentation.colors } : { selected.colors }) }
    context.makeGlassGroup = { Platform.current.glass.loomGroup(spacing: $0) }
    LoomSegmentsLens.enabled = { System.liquidGlass && !Platform.current.accessibility.reduceTransparency }
    LoomControlLens.enabled = LoomSegmentsLens.enabled
    context.format = { key, args in
        #if DEBUG
        if LoomLiveRegistry.shared != nil,
           let edited = formatLoomCheckoutString(key, args.map { $0.localizedArgument }, localized: LoomDebugEditor.checkoutLocalization) { return edited }
        #endif
        if loomDownloadedString(key) != nil { return nil }
        let text = translate(key: key, args.map { $0.localizedArgument })
        return text == "UndefinedKey" ? nil : text
    }
    context.makeNativeControl = { element, changed in
        switch element.kind {
        case .textField: return LoomRichInputControl.isRich(element) ? LoomRichInputControl(element, changed: changed) : LoomInputControl(element, changed: changed)
        default: return nil
        }
    }
    context.measureNativeControl = { element, width in
        element.kind == .textField ? (LoomRichInputControl.isRich(element) ? LoomRichInputControl.measure(element, maxWidth: width) : LoomInputControl.measure(element, maxWidth: width)) : nil
    }
    telegramLoomRetheme(&context, selected)
    return context
}
private var navigationChromeSubscription: LoomOverrideWatcher.Subscription?
func installModalChrome() {
    LoomModalMorph.reduceMotion = { Platform.current.accessibility.reduceMotion }; LoomModalMorph.primaryScreenHeight = { Platform.current.screens.primary?.frame.height }; LoomImagePipeline.deliverOnMain = ImageDecodeMainDelivery.shared.deliver; LoomImagePipeline.redrawScope = { ImageDecodeRedraw.perform($0) }
    LoomModalMorph.roundedCornerRadius = { ($0 as? PlatformRoundedSurface)?.cornerRadius }; LoomModalMorph.beep = { Platform.current.sounds.beep() }
    LoomView.accessibilityTreeEnabled = { Platform.accessibilityTreeEnabled }; LoomView.readingOrder = { Platform.current.accessibility.readingOrder($0, header: $1) }
    Window.installLoomBridge()
    LoomModals.makeContext = { let context = telegramLoomContext(theme); return LoomSkinHost.style?("modal.chrome", context, .bundled) ?? context }; LoomModals.skinned = { LoomSkinHost.chromeDocument($0, screen: $1, resolver: telegramLoomUI.resolver) }
    NavigationBarStyle.makeContext = { let context = telegramLoomContext(theme); return LoomSkinHost.style?("navigation.bar", context, .bundled) ?? context }
    NavigationBarStyle.skinned = { bundled, controller in
        if navigationChromeSubscription == nil, let directory = telegramLoomUI.resolver.directory { navigationChromeSubscription = LoomOverrideWatcher.shared(directory).observe(id: "navigation.bar", prepare: {}) { _ in NavigationBarStyle.refresh() } }
        let screen = controller as? LoomScreenController; guard screen?.meta["sensitive"]?.isTruthy != true else { return bundled }
        return LoomSkinHost.navigationDocument(bundled, screen: screen?.screenId, resolver: telegramLoomUI.resolver)
    }
}
func installLoomSandboxNatives() { LoomSandboxNatives.installed = LoomSandboxNatives(makeGlass: { Platform.current.glass.loomSurface($0, palette: { presentation.colors }) }, makeGlassGroup: { Platform.current.glass.loomGroup(spacing: $0) }) }
func loomWallpaperMode(_ mode: TableBackgroundMode) -> LoomWallpaperMode? {
    switch mode {
    case let .color(color): return .color(color)
    case let .gradient(colors, rotation): return .gradient(colors, rotation: CGFloat(rotation ?? 0))
    case let .background(image, intensity, colors, rotation):
        guard let cg = image.cgImage else { return nil }
        return .pattern(cg, size: image.size, colors: colors ?? [], intensity: CGFloat(intensity ?? 50), rotation: CGFloat(rotation ?? 0))
    case .plain, .tiled: return nil
    }
}

func loomRowsFlipped(_ image: CGImage) -> CGImage? {
    guard let data = image.dataProvider?.data as Data?, let space = image.colorSpace else { return nil }
    let row = image.bytesPerRow
    let height = image.height
    guard row > 0, height > 0, height <= data.count / row else { return nil }
    var flipped = Data(capacity: data.count)
    for y in 0..<height {
        let from = data.startIndex + (height - 1 - y) * row
        flipped.append(data[from ..< from + row])
    }
    flipped.append(Data(count: data.count - height * row))
    guard let provider = CGDataProvider(data: flipped as CFData) else { return nil }
    return CGImage(width: image.width, height: image.height, bitsPerComponent: image.bitsPerComponent, bitsPerPixel: image.bitsPerPixel, bytesPerRow: row, space: space, bitmapInfo: image.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: image.shouldInterpolate, intent: image.renderingIntent)
}

func loomNamedImages(check: CGImage?, icons: TelegramIconsTheme, upright: @escaping (CGImage) -> CGImage?) -> [String: () -> CGImage?] {
    var result: [String: () -> CGImage?] = [
        "check": { check },
        "icon.messagePriceStar": { TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(zoom: 0.75) },
        "icon.boostLightning": { (TelegramVectorIcons.named("Icon_Boost_Lighting") ?? LoomImage(size: .zero)).precomposed() },
        "icon.dataStorageUsage": { upright(TelegramThemeHooks.shared.image(.iconStorageUsage).precomposed(flipVertical: true)) },
        "icon.dataNetworkUsage": { upright(TelegramThemeHooks.shared.image(.iconNetworkUsage).precomposed(flipVertical: true)) },
        "icon.communityAvatarStack": { TelegramVectorIcons.named("Icon_Community_AvatarStack")?.precomposed() },
    ]
    for (name, key) in loomBaseDirectIcons { result[name] = { icons[key] } }
    for (name, key) in loomBaseUprightIcons { result[name] = { upright(icons[key]) } }
    for (name, image) in loomBaseAssets { result[name] = { TelegramThemeHooks.shared.image(image).precomposed() } }
    return result
}

final class LoomMediaControl: LoomMediaPlaybackControl, LoomNativePlaybackControl {
    func setPlayable(_ playable: Bool) { content.playable = playable }
    private let content: LoomMediaContent
    var view: NSView { content.slot.view }
    private var hasOpacityKeyframes = false

    let followsAncestorMotion: Bool
    var followsAncestorOpacity: Bool { followsAncestorMotion || hasOpacityKeyframes }
    var onPlaybackEvent: ((Value) -> Void)? {
        didSet { (content as? LoomInlineLottieMedia)?.onPlaybackEvent = onPlaybackEvent }
    }

    fileprivate init(_ content: LoomMediaContent, followsAncestorMotion: Bool = false) {
        self.content = content
        self.followsAncestorMotion = followsAncestorMotion
    }

    static func menuFactory(_ context: AccountContext?) -> LoomNativeControlFactory {
        { element, _ in menu(element.style.image) ?? context.flatMap { make(element, context: $0) } }
    }

    static func menu(_ source: String) -> LoomMediaControl? {
        let parts = source.split(separator: ":")
        guard parts.count > 2, parts[0] == "lottie", parts[2] == "menu", let sticker = LocalAnimatedSticker(rawValue: String(parts[1])) else { return nil }
        return LoomMediaControl(LoomMenuLottieMedia(sticker), followsAncestorMotion: parts.dropFirst(3).contains("receipt"))
    }

    static func make(_ element: Element, context: AccountContext) -> LoomNativeControl? {
        let control = make(element.style.image, context: context)
        (control as? LoomMediaControl)?.hasOpacityKeyframes = hasOpacityKeyframes(element)
        return control
    }

    private static func hasOpacityKeyframes(_ element: Element) -> Bool { (element.style.keyframes?.values["opacity"]?.count ?? 0) > 1 }

    private static let bundledAnimations: [String: () -> URL?] = [
        "walletNoResults": { walletResourceURL("ChatListNoResults", withExtension: "tgs") },
    ]

    private static func make(_ source: String, context: AccountContext) -> LoomNativeControl? {
        guard let colon = source.firstIndex(of: ":") else { return nil }
        let kind = source[..<colon]
        let value = String(source[source.index(after: colon)...])
        switch kind {
        case "premiumVideo", "premiumScene": return PremiumDemoPhone.giftMedia(source, context: context)
        case "lottie":
            let parts = value.split(separator: ":")
            let media = LoomMediaSource(source).flatMap { $0.isData ? $0 : nil }
            if let media, media.payload == nil, let url = bundledAnimations[media.name]?(), let bytes = try? Data(contentsOf: url) {
                LoomMediaData.register(bytes, id: media.name)
            }
            let sticker = parts.first.flatMap { LocalAnimatedSticker(rawValue: String($0)) }
            guard media != nil || sticker != nil else { return nil }
            let flags = parts.dropFirst()
            let mode: LoomInlineLottieMedia.Mode
            if let media {
                mode = .data(media)
            } else if flags.contains("once") {
                mode = .once
            } else if flags.contains("still") {
                mode = .still(tinted: flags.contains("tint"))
            } else {
                var recolor: (color: PlatformColor, keyPaths: [String])?
                if let index = parts.firstIndex(of: "recolor"), index + 1 < parts.count, let rgb = UInt32(parts[index + 1]) {
                    recolor = (PlatformColor(rgb: rgb), parts[(index + 2)...].map(String.init))
                }
                mode = .animated(tinted: flags.contains("tint"), loops: flags.contains("loop"), recolor: recolor)
            }
            return LoomMediaControl(LoomInlineLottieMedia(sticker, mode: mode, context: context))
        case "menuEmoji":
            guard let id = value.split(separator: ":").first.flatMap({ Int64($0) }) else { return nil }
            return LoomMediaControl(LoomMenuEmojiMedia(id, context: context))
        case "emoji": return Int64(value).map { LoomMediaControl(LoomEmojiMedia($0, context: context)) }
        case "sticker":
            guard let source = LoomStickerSource(source) else { return nil }
            return LoomMediaControl(LoomStickerFileMedia(source, context: context))
        case "peerStatus":
            let parts = value.split(separator: ":")
            guard let raw = parts.first.flatMap({ Int64($0) }) else { return nil }
            return LoomPeerStatusMedia(PeerId(raw), left: parts.contains("left"), selected: parts.contains("selected"), context: context)
        default: return nil
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let tint = element.style.foreground.flatMap { PlatformColor(theme.color($0, default: "text")) }
        if let emoji = content as? LoomMenuEmojiMedia { emoji.update(hot: element.style.image.hasSuffix(":hot")) }
        if let sticker = content as? LoomStickerFileMedia, let source = LoomStickerSource(element.style.image) { sticker.set(source) }
        if let lottie = content as? LoomInlineLottieMedia, let source = LoomMediaSource(element.style.image) { lottie.updateData(source) }
        content.update(size: element.frame.size, tint: tint)
        if let menu = content as? LoomMenuLottieMedia { menu.update(hot: element.style.image.hasSuffix(":hot")) }
        hasOpacityKeyframes = Self.hasOpacityKeyframes(element)
        if view.alphaValue != element.style.opacity { view.alphaValue = element.style.opacity }
    }
}

private final class LoomMenuEmojiMedia: LoomMediaContent {
    private let sticker: InlineStickerItemLayer
    private var hot = false

    init(_ id: Int64, context: AccountContext) {
        let size = NSMakeSize(18, 18)
        sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: id, file: nil, emoji: ""), size: size, playPolicy: .framesCount(1))
        super.init(context: context)
        sticker.frame = size.bounds
        slot.view.layer?.addSublayer(sticker)
        sticker.isPlayable = true
    }

    func update(hot: Bool) {
        if hot && !self.hot { sticker.playAgain() }
        self.hot = hot
    }
}

private final class LoomMenuLottieMedia: LoomMediaContent {
    private let sticker: LocalAnimatedSticker
    private let player = LottieLayerPlayer(frame: NSMakeRect(0, 0, 18, 18))
    private var hot = false

    init(_ sticker: LocalAnimatedSticker) {
        self.sticker = sticker
        super.init(context: nil)
        slot.view.layer?.addSublayer(player.layer)
    }

    override func load(_ size: NSSize) {
        let color = tint ?? theme.colors.text
        let scale = Int(System.backingScale)
        player.set(nil)
        player.layer.contents = sticker.menuIcon(color, scale: scale)
        guard player.layer.contents == nil else { return }
        MenuIconFrames.load(sticker, color: color, scale: scale) { [weak self] image in
            guard let self, self.player.animation == nil, (self.tint ?? theme.colors.text) == color else { return }
            self.player.layer.contents = image
        }
    }

    func update(hot: Bool) {
        defer { self.hot = hot }
        guard hot, !self.hot, !TelegramUtilsHooks.shared.isLite(.menu_animations),
              sticker.skinMenuIcon == nil else { return }
        if player.animation != nil {
            if player.currentState != .playing { player.playAgain() }
        } else if let data = sticker.data {
            let animation = MenuIconFrames.animation(sticker, data: data, color: tint ?? theme.colors.text, scale: Int(System.backingScale))
            player.layer.contents = nil
            player.set(animation.withUpdatedPolicy(.once), saveContext: true)
        }
    }
}

private class LoomMediaContent {
    let slot = LoomLayerSlot()
    weak var context: AccountContext?
    private(set) var size: NSSize = .zero
    private(set) var tint: PlatformColor?

    init(context: AccountContext?) {
        self.context = context
        slot.onMove = { [weak self] windowChanged in
            if windowChanged { self?.viewDidMoveToWindow() }
            else { self?.playbackChanged() }
        }
    }

    func update(size: NSSize, tint: PlatformColor?) {
        guard size != self.size || tint != self.tint, size.width > 0, size.height > 0 else { return }
        self.size = size
        self.tint = tint
        load(size)
    }

    func load(_ size: NSSize) {}
    func playbackChanged() {}

    var playable = false {
        didSet { if playable != oldValue { playbackChanged() } }
    }

    func viewDidMoveToWindow() { playbackChanged() }
}

private final class LoomInlineLottieMedia: LoomMediaContent {
    enum Mode {
        case once, still(tinted: Bool), data(LoomMediaSource)
        case animated(tinted: Bool, loops: Bool, recolor: (color: PlatformColor, keyPaths: [String])?)
    }

    private struct DataPlayback: Equatable {
        let id: String
        let revision: Int
        let policy: LottiePlayPolicy
        let replay: String?
        let size: NSSize
    }

    private var sticker: LocalAnimatedSticker?
    private var mode: Mode = .once
    private var playerLayer: InlineStickerItemLayer?
    private var dataSource: LoomMediaSource?
    private var dataPlayer: LottieLayerPlayer?
    private var shownData: DataPlayback?
    var onPlaybackEvent: ((Value) -> Void)?

    convenience init(_ sticker: LocalAnimatedSticker?, mode: Mode, context: AccountContext) {
        self.init(context: context)
        self.sticker = sticker
        self.mode = mode
        if case let .data(source) = mode { dataSource = source }
    }

    func updateData(_ source: LoomMediaSource) {
        guard case .data = mode, source.isData else { return }
        dataSource = source
        reloadData()
    }

    private func loadData(_ size: NSSize) {
        dataPlayer?.layer.removeFromSuperlayer()
        let player = LottieLayerPlayer(frame: size.bounds)
        slot.view.layer?.addSublayer(player.layer)
        dataPlayer = player
        shownData = nil
        reloadData()
    }

    private func reloadData() {
        guard let player = dataPlayer, let source = dataSource else { return }
        guard let payload = source.payload else {
            shownData = nil
            player.set(nil)
            return
        }
        let current = player.currentFrame.map(Int.init) ?? source.from ?? 0
        let held = !source.playing || (source.loop && !playable) ? current : nil
        let waiting = !source.autoplay && source.replay == nil
        let still = source.still || waiting
        let policy = LottiePlayPolicy.media(loop: source.loop, still: still, held: held, from: source.from, to: source.to)
        let next = DataPlayback(id: source.name, revision: payload.revision, policy: policy, replay: source.replay, size: size)
        guard next != shownData else { return }
        shownData = next
        let animation = LottieAnimation(compressed: payload.data, key: LottieAnimationEntryKey(key: .bundle("loom.data.\(source.name).\(payload.revision)"), size: size),
                                        cachePurpose: .none, playPolicy: policy, maximumFps: 60)
        if held == nil, !still {
            let report: (@escaping (Int) -> Value) -> () -> Void = { [weak self, weak player] event in
                return {
                    guard let self, let player, self.dataPlayer === player else { return }
                    self.onPlaybackEvent?(event(Int(player.currentFrame ?? 0)))
                }
            }
            if source.loop {
                animation.triggerOn = (.last, report(LoomMediaPlaybackEvent.looped(frame:)), {})
            } else { animation.onFinish = report(LoomMediaPlaybackEvent.ended(frame:)) }
        }
        player.set(animation, reset: true)
    }

    override func load(_ size: NSSize) {
        if case .data = mode {
            loadData(size)
            return
        }
        guard let sticker, let context else { return }
        let tintColors: [LottieColor] = tint.map { [.init(keyPath: "", color: $0)] } ?? []
        let colors: [LottieColor]
        let policy: LottiePlayPolicy
        switch mode {
        case let .still(tinted):
            let current = InlineStickerItemLayer(account: context.account, file: sticker.file, size: size, playPolicy: .framesCount(1),
                                                getColors: tinted ? { _ in tintColors } : nil, synchronyous: tinted)
            current.superview = slot.view
            current.isPlayable = tinted || playable
            playerLayer?.removeFromSuperlayer()
            slot.view.layer?.addSublayer(current)
            playerLayer = current
            return
        case .data:
            return
        case .once:
            policy = .onceEnd
            colors = tintColors
        case let .animated(tinted, loops, recolor):
            policy = loops ? .loop : sticker.parameters.playPolicy ?? .loop
            if tinted, tint != nil {
                colors = tintColors
            } else { colors = recolor.map { r in r.keyPaths.map { .init(keyPath: $0, color: r.color) } } ?? [] }
        }
        let current = InlineStickerItemLayer(account: context.account, file: sticker.file, size: size, playPolicy: policy, getColors: { _ in colors })
        if case .once = mode { current.isPlayable = true }
        if case .animated = mode { current.superview = slot.view }
        current.frame = size.bounds
        playerLayer?.removeFromSuperlayer()
        slot.view.layer?.addSublayer(current)
        playerLayer = current
        playbackChanged()
    }

    override func viewDidMoveToWindow() {
        if case .animated = mode, playerLayer == nil, size != .zero { load(size) }
        super.viewDidMoveToWindow()
    }

    override func playbackChanged() {
        if case .data = mode { reloadData() }
        if case .animated = mode { playerLayer?.isPlayable = playable }
        if case .still(tinted: false) = mode { playerLayer?.isPlayable = playable }
    }
}

private final class LoomEmojiMedia: LoomMediaContent {
    private var fileId: Int64 = 0
    private var sticker: InlineStickerItemLayer?

    convenience init(_ fileId: Int64, context: AccountContext) {
        self.init(context: context)
        self.fileId = fileId
    }

    override func load(_ size: NSSize) {
        guard let context else { return }
        sticker?.removeFromSuperlayer()
        let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                          emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size)
        layer.superview = slot.view
        sticker = layer
        slot.view.layer?.addSublayer(layer)
        playbackChanged()
    }

    override func playbackChanged() { sticker?.isPlayable = playable }
}

private struct LoomStickerSource: Equatable {
    let fileId: Int64
    let inline: Bool
    let tinted: Bool
    let play: Bool?
    let once: Bool

    init?(_ name: String) {
        guard let fileId = LoomStickerFiles.fileId(name) else { return nil }
        let flags = name.dropFirst(LoomStickerFiles.prefix.count).split(separator: ":").dropFirst()
        self.fileId = fileId
        self.inline = flags.contains("inline")
        self.tinted = flags.contains("tint")
        self.play = flags.contains("play") ? true : flags.contains("still") ? false : nil
        self.once = flags.contains("once")
    }
}

private final class LoomStickerFileMedia: LoomMediaContent {
    private var source: LoomStickerSource?
    private var player: InlineStickerItemLayer?
    private var shown: (file: TelegramMediaFile, size: NSSize, tint: PlatformColor?, inline: Bool)?
    private let stillWatch = MetaDisposable()
    private var stillFallback: NSTextField?
    private var retriedStills = Set<MediaId>()

    convenience init(_ source: LoomStickerSource, context: AccountContext) {
        self.init(context: context)
        self.source = source
    }

    deinit { stillWatch.dispose() }

    func set(_ source: LoomStickerSource) {
        let previous = self.source
        self.source = source
        if size != .zero, previous?.fileId != source.fileId || previous?.inline != source.inline || previous?.tinted != source.tinted { load(size) }
        else if previous?.play != source.play { playbackChanged() }
    }

    override func load(_ size: NSSize) {
        guard let context, let source, let file = LoomStickerFiles.owner(of: slot.view)?.file(id: source.fileId) else { return }
        let color = source.tinted && !source.inline ? tint : nil
        guard shown?.file.fileId != file.fileId || shown?.size != size || shown?.tint != color || shown?.inline != source.inline else { return }
        if source.inline || shown?.file.fileId != file.fileId { removeStillFallback() }
        let colors: [LottieColor] = color.map { [.init(keyPath: "", color: $0)] } ?? []
        let fitted = source.inline ? size : file.dimensions?.size.aspectFitted(size) ?? size
        let current = InlineStickerItemLayer(account: context.account, file: file, size: fitted, playPolicy: source.once ? .onceEnd : .loop, getColors: color == nil ? nil : { _ in colors })
        current.superview = slot.view
        current.frame = CGRect(origin: CGPoint(x: floor((size.width - fitted.width) / 2), y: floor((size.height - fitted.height) / 2)), size: fitted)
        current.isHidden = stillFallback != nil
        player?.removeFromSuperlayer()
        slot.view.layer?.addSublayer(current)
        player = current
        shown = (file, size, color, source.inline)
        playbackChanged()
        if stillFallback != nil { showStillFallback(file, size: size) } else { watchStill(file, tinted: color != nil, context: context) }
    }

    override func viewDidMoveToWindow() {
        if slot.view.window != nil, stillFallback != nil, let file = shown?.file, retriedStills.insert(file.fileId).inserted {
            stillWatch.set(nil)
            removeStillFallback()
            player?.removeFromSuperlayer()
            player = nil
            shown = nil
        }
        if shown == nil, size != .zero { load(size) }
        super.viewDidMoveToWindow()
    }

    override func playbackChanged() { player?.isPlayable = source?.play ?? playable }

    private func watchStill(_ file: TelegramMediaFile, tinted: Bool, context: AccountContext) {
        guard source?.inline == false, source?.play == false, !tinted, file.isCustomEmoji else { stillWatch.set(nil); return }
        let fileId = file.fileId
        let completed = context.account.postbox.mediaBox.resourceData(file.resource) |> filter(\.complete) |> take(1) |> delay(2.0, queue: .mainQueue()) |> deliverOnMainQueue
        stillWatch.set(completed.start(next: { [weak self] in self?.checkStill(fileId, data: $0) }))
    }

    private func checkStill(_ fileId: MediaId, data: MediaResourceData) {
        guard source?.play == false, let shown, shown.tint == nil, shown.file.fileId == fileId, let player, player.contents == nil else { return }
        traceMissingStill(shown.file, data: data)
        showStillFallback(shown.file, size: shown.size)
        let poll = Signal<Void, NoError>.single(()) |> delay(1.0, queue: .mainQueue()) |> restart |> take(30) |> deliverOnMainQueue
        stillWatch.set(poll.start(next: { [weak self] in self?.resolveStillFallback(fileId) }))
    }

    private func resolveStillFallback(_ fileId: MediaId) {
        guard let shown, shown.file.fileId == fileId, stillFallback != nil, player?.contents != nil else { return }
        removeStillFallback()
        stillWatch.set(nil)
    }

    private func showStillFallback(_ file: TelegramMediaFile, size: NSSize) {
        guard let text = file.customEmojiText ?? file.stickerText, !text.isEmpty else { return }
        let label = stillFallback ?? {
            let field = NSTextField(labelWithString: text)
            slot.view.addSubview(field)
            stillFallback = field
            return field
        }()
        label.font = .systemFont(ofSize: floor(size.height * 0.875))
        label.stringValue = text
        label.sizeToFit()
        label.frame = NSRect(x: floor((size.width - label.frame.width) / 2), y: floor((size.height - label.frame.height) / 2), width: label.frame.width, height: label.frame.height)
        player?.isHidden = true
    }

    private func removeStillFallback() {
        stillFallback?.removeFromSuperview()
        stillFallback = nil
        player?.isHidden = false
    }

    private func traceMissingStill(_ file: TelegramMediaFile, data: MediaResourceData) {
        #if DEBUG
        let head = MediaBoxContent.read(path: data.storagePath, offset: 0, count: 16).map { $0.map { String(format: "%02x", $0) }.joined() } ?? "unreadable"
        let route: String
        if file.mimeType == "image/webp" {
            route = "inline-layer(webp)"
        } else if file.isVideoSticker || file.fileName == "webm-preview" {
            route = "inline-layer(video)"
        } else { route = "inline-layer(lottie)" }
        let dimensions = file.dimensions.map { "\($0.width)x\($0.height)" } ?? "none"
        let line = "sticker still missing: resource=\(file.resource.id.stringRepresentation) mime=\(file.mimeType) fileName=\(file.fileName ?? "none") size=\(file.size.map { String($0) } ?? "none") stored=\(data.size) dimensions=\(dimensions) animated=\(file.isAnimatedSticker) video=\(file.isVideoSticker) route=\(route) head=\(head) attempt=\(retriedStills.contains(file.fileId) ? 2 : 1)"
        if !NewsTraceMonitor.log(line) { NSLog("%@", line) }
        #endif
    }
}

private final class LoomPeerStatusMedia: LoomNativeControl {
    private let peerId: PeerId
    private let left: Bool
    private let selected: Bool
    private weak var context: AccountContext?
    private let badge: LoomPeerStatusBadge
    private var resolved = false
    private let disposable = MetaDisposable()

    var view: NSView { badge.view }

    init?(_ peerId: PeerId, left: Bool, selected: Bool, context: AccountContext) {
        guard let badge = LoomPeerStatusBadge(context: context.loomUI.context) else { return nil }
        self.peerId = peerId
        self.left = left
        self.selected = selected
        self.context = context
        self.badge = badge
    }

    deinit { disposable.dispose() }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if view.alphaValue != element.style.opacity { view.alphaValue = element.style.opacity }
        guard !resolved, view.superview != nil, let context else { return }
        resolved = true
        if let peer = screenPeer() {
            badge.set(peer, left: left, selected: selected, context: context)
        } else {
            disposable.set((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self, weak context] peer in
                guard let self, let context, let peer else { return }
                self.badge.set(peer._asPeer(), left: self.left, selected: self.selected, context: context)
            }))
        }
    }

    private func screenPeer() -> Peer? {
        var parent = view.superview
        while let current = parent {
            if current is LoomView { return (LoomScreenController.owner(of: current)?.images as? any LoomPeerAvatarSource)?.peer(peerId) }
            parent = current.superview
        }
        return nil
    }
}

private extension Value {
    var localizedArgument: CVarArg {
        switch self {
        case let .int(value): return value
        case let .double(value): return value
        case let .bool(value): return value ? 1 : 0
        default: return text
        }
    }
}

final class LoomAudioObserver: NSObject, APDelegate {
    private let update: (Value) -> Void
    private weak var controller: APController?
    private var last: LoomRecord?

    init(_ update: @escaping (Value) -> Void) { self.update = update }

    static func messageId(_ key: String) -> MessageId? {
        let parts = key.split(separator: "_")
        guard parts.count == 3, let peer = Int64(parts[0]), let namespace = Int32(parts[1]), let id = Int32(parts[2]) else { return nil }
        return MessageId(peerId: PeerId(peer), namespace: namespace, id: id)
    }

    static func record(_ controller: APController?) -> LoomRecord {
        guard let song = controller?.currentSong else { return ["id": .string(""), "inlineId": .string(""), "playing": .bool(false)] }
        let id: MessageId?
        let inlineId: Int64?
        switch song.stableId {
        case let .message(message):
            id = message.id
            inlineId = nil
        case let .id(value):
            id = value.base as? MessageId
            inlineId = value.base as? Int64
        }
        let phase: String = switch song.state {
        case .waiting: "waiting"
        case .playing: "playing"
        case .paused: "paused"
        case .stoped: "stopped"
        case .fetching: "fetching"
        }
        return ["id": .string(id.map(LoomMediaImages.key) ?? ""), "inlineId": .string(inlineId.map { String($0) } ?? ""),
                "playing": .bool(phase == "playing"), "resource": .string(song.resource.id.stringRepresentation), "phase": .string(phase)]
    }

    func attach(_ controller: APController?) {
        if self.controller !== controller {
            self.controller?.remove(listener: self)
            self.controller = controller
            controller?.add(listener: self)
        }
        publish()
    }

    private func publish() {
        let value = LoomAudioObserver.record(controller)
        guard value != last else { return }
        last = value
        var timestamped = value
        timestamped["changedAt"] = .double(ProcessInfo.processInfo.systemUptime)
        update(.record(timestamped))
    }

    func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) {}
    func audioDidCompleteQueue(for controller: APController, animated: Bool) { publish() }
}

enum LoomPeerRecords {
    static func marks(_ peer: Peer) -> (badge: Value, mark: Value, markWidth: Value, leftMark: Value, trust: Value) {
        let id = String(peer.id.toInt64())
        var badge = "", mark = "", width = 16, left = ""
        if PremiumStatusControl.hasControl(peer, left: false) {
            if peer.emojiStatus != nil, !peer.isScam, !peer.isFake {
                mark = "peerStatus:\(id)"
                width = Int(PremiumStatusControl.controlSize(peer, false, left: false)?.width ?? 16)
            } else if peer.isVerified {
                badge = "icon.peerVerified"
            } else if peer.isScam {
                badge = "icon.peerScam"
            } else if peer.isFake {
                badge = "icon.peerFake"
            } else if peer.isPremium { badge = "icon.peerPremium" }
        }
        if PremiumStatusControl.hasControl(peer, left: true) {
            left = "peerStatus:\(id):left"
        }
        return (.string(badge), .string(mark), .int(width), .string(left), .string(PremiumStatusControl.accessibilityTrustLabel(peer) ?? ""))
    }
    static func avatars(_ call: LoomCall, _ context: AccountContext) -> (any LoomPeerAvatarSource)? {
        guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return nil }
        if screen.media == nil { screen.media = context.loomMedia }
        if let avatars = screen.images as? any LoomPeerAvatarSource { return avatars }
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: screen.images)
        screen.images = avatars
        return avatars
    }

    static func record(_ view: PeerView, _ context: AccountContext) -> Value? {
        guard let peer = peerViewMainPeer(view) else { return nil }
        var online = false
        if let user = peer as? TelegramUser, user.botInfo == nil, let presence = view.peerPresences[peer.id] as? TelegramUserPresence {
            online = userPresenceText(presence, timeDifference: context.timeDifference, relativeTo: Int32(Date().timeIntervalSince1970)).1
        }
        let m = marks(peer)
        let monoforumMain = (peer as? TelegramChannel)?.linkedMonoforumId.flatMap { view.peers[$0] }
        return shape.make([
            .string(LoomPeerAvatars.name(peer.id)),
            m.badge,
            .bool(peer.isBot),
            .bool(peer.isChannel),
            .bool(peer.isCommunity),
            .bool(peer.isFake),
            .bool(peer.isGroup || peer.isSupergroup),
            .string(String(peer.id.toInt64())),
            m.leftMark,
            m.mark,
            m.markWidth,
            .bool(peer.isMonoForum),
            .int(Int(peer.sendPaidMessageStars?.value ?? 0)),
            .bool(peer.isPremium),
            .bool(peer.isScam),
            .string(stringStatus(for: view, context: context).status),
            .string(online ? "accent" : "secondary"),
            .string(peer.isMonoForum ? (monoforumMain?.displayTitle ?? peer.displayTitle) : peer.displayTitle),
            m.trust,
            .bool(peer is TelegramUser),
            .string(peer.addressName ?? ""),
            .bool(peer.isVerified),
        ])
    }

    private static let shape = LoomShape.builder(["avatar", "badge", "bot", "channel", "community", "fake", "group", "id", "leftMark", "mark", "markWidth", "monoforum", "paidStars", "premium", "scam", "status", "statusColor", "title", "trust", "user", "username", "verified"])
}

private enum LoomRecordedKeys {
    static var presses = 0
}

private func communityDialogs(_ call: LoomCall) -> CommunityDialogs? {
    call.host()
}

private func communityPeer(_ args: [Value]) -> PeerId? {
    guard let id = args.first.flatMap({ Int64($0.text) }), (0..<(1 << 59)).contains(id) else { return nil }
    return PeerId(id)
}

final class TelegramInlinePeerAvatar: LoomInlineMedia {
    private final class Placement: NSObject, CALayerDelegate {
        let avatar = CALayer(), side: CGFloat
        init(side: CGFloat) { self.side = side }
        func layoutSublayers(of layer: CALayer) {
            withoutLayerActions { avatar.frame = CGRect(x: 0, y: layer.contentsAreFlipped() ? 3 : layer.bounds.height - 3 - side, width: side, height: side) }
        }
    }
    private let holder = CALayer(), placement: Placement, disposable: Disposable
    var layer: CALayer { holder }
    init(account: Account, peer: Peer, side: CGFloat) {
        placement = Placement(side: side); holder.delegate = placement; holder.addSublayer(placement.avatar)
        placement.avatar.contentsGravity = .resize
        let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil)
        let avatar = placement.avatar
        disposable = (peerAvatarImage(account: account, photo: photo, displayDimensions: NSMakeSize(side, side), scale: System.backingScale, font: .avatar(side / 3 + 3), genCap: true, synchronousLoad: false) |> deliverOnMainQueue).start(next: { img, _ in avatar.contents = img })
        holder.setNeedsLayout()
    }
    deinit { disposable.dispose() }
    func setPlayable(_ playable: Bool) {}
}
