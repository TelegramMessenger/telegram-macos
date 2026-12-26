import ChatCore
import ChatListUI
import ChatModeTypes
import FeatureScreensUI
import Foundation
import ImageDecodeXPC
import InputDataUI
import Localization
import LoomCore
import LoomPlugins
import LoomTelegramAPI
import LoomUI
import ModelPreviewCore
import PlatformServices
import Postbox
import SettingsUI
import StarsUI
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

public struct TelegramLoomPluginHost {
    let publisherKey, repositoryURL: String?
    let previousRunCrashed, loadsAtStart: Bool
    let dock: LoomPluginPanels.Dock
    let refreshHooks: () -> Void
    let refreshSurfaces: () -> Void
    let overlayColumns: () -> (left: PlatformHost, right: PlatformHost)?
    let selectTab: (LoomPluginContribution) -> Bool
    let telegramLinkAllowed: ((URL) -> Bool)?
    let prepare: (URL) throws -> (TelegramLoomPluginAccount) -> Void

    public init(publisherKey: String?, repositoryURL: String?, previousRunCrashed: Bool = true, loadsAtStart: Bool = false, dock: @escaping LoomPluginPanels.Dock = { _, _ in false },
                refreshSurfaces: @escaping () -> Void = {}, overlayColumns: @escaping () -> (left: PlatformHost, right: PlatformHost)? = { nil },
                selectTab: @escaping (LoomPluginContribution) -> Bool = { _ in false }, telegramLinkAllowed: ((URL) -> Bool)? = nil,
                prepare: @escaping (URL) throws -> (TelegramLoomPluginAccount) -> Void = { _ in { _ in } }) {
        (self.publisherKey, self.repositoryURL, self.previousRunCrashed, self.loadsAtStart) = (publisherKey, repositoryURL, previousRunCrashed, loadsAtStart)
        (self.dock, self.refreshHooks, self.refreshSurfaces) = (dock, TelegramLoomPlugins.refreshHooks, refreshSurfaces)
        (self.overlayColumns, self.selectTab, self.telegramLinkAllowed, self.prepare) = (overlayColumns, selectTab, telegramLinkAllowed, prepare)
    }
}

public enum TelegramLoomPlugins {
    private static weak var context: (any AppAccountContext)?
    private static var host: TelegramLoomPluginHost?
    public private(set) static var service: TelegramLoomPluginAccount?
    private static var installedHooks = false
    static let metadataQueue = DispatchQueue(label: "LoomPlugins.accountMetadata", qos: .userInitiated)
    private static var loadID: UUID?
    private static var loadCompletions: [(TelegramLoomPluginAccount?) -> Void] = []
    private static var surfacesPending = false
    private static var surfaceWaiters: [() -> Void] = []
    private static let arrowKeys: [KeyboardKey] = [.UpArrow, .DownArrow, .LeftArrow, .RightArrow]

    public static func activate(_ context: (any AppAccountContext)?, passcode: Signal<Bool, NoError>, host: TelegramLoomPluginHost) {
        self.context = nil
        passcodeSignal = nil
        resetService()
        self.context = context
        self.host = host
        installHooks()
        guard let context else { refreshHooks(); return }
        passcodeSignal = passcode
        refreshHooks()
        if host.loadsAtStart || LoomPluginRegistry.hasInstallations(at: storage(for: context)) {
            surfacesPending = LoomPlatform.supportsUntrustedContent
            load(for: context) { service in
                if service == nil { surfacesReady() }
            }
        }
    }

    public static func whenSurfacesReady(within limit: TimeInterval, _ completion: @escaping () -> Void) {
        guard surfacesPending else {
            DispatchQueue.main.async(execute: completion)
            return
        }
        surfaceWaiters.append(completion)
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { surfacesReady() }
    }

    static func serviceAvailable() {
        guard surfacesPending else { return }
        DispatchQueue.main.async {
            guard surfacesPending else { return }
            host?.refreshSurfaces()
            surfacesReady()
        }
    }

    private static func surfacesReady() {
        surfacesPending = false
        let waiters = surfaceWaiters
        surfaceWaiters.removeAll()
        for waiter in waiters { waiter() }
    }

    public static func shutdown() {
        context = nil
        passcodeSignal = nil
        resetService()
        refreshHooks()
    }

    private static func resetService() {
        surfacesReady()
        service?.shutdown()
        service = nil
        loadID = nil
        let completions = loadCompletions
        loadCompletions.removeAll()
        for completion in completions { completion(nil) }
    }

    private static var passcodeSignal: Signal<Bool, NoError>?

    private static func installHooks() {
        SettingsPluginHooks.open = openSettings
        guard !installedHooks else { return }
        installedHooks = true
        LoomPluginArchive.installAssetService()
        LoomPluginPackage.isolatedModelImporter = { data, ext, _ in try importModelViaXPC(data: data, fileExtension: ext) }
        LoomPluginImageDecoding.isolatedDecode = { data, format, completion in
            let options = ImageDecodeOptions(maxPixelSize: ImageDecodeLimits.maximumPluginImageSide, thumbnail: false,
                                             transform: false, format: format == .png ? .pluginPNG : .pluginJPEG)
            let active = Atomic(value: true)
            let task = ImageDecodeClient.shared.decodeWithRetry(data, options: options) { result in
                ImageDecodeMainDelivery.shared.deliver {
                    if active.swap(false) { completion(result?.image) }
                }
            }
            return LoomImageRequest {
                _ = active.swap(false)
                task.cancel()
            }
        }
    }

    public static func openSettings(_ context: any AccountContextProtocol) {
        guard LoomPlatform.supportsUntrustedContent else {
            showUnsupportedSettings(context)
            return
        }
        load(for: context) { $0?.showSettings() }
    }

    public static func link(_ url: String, context: any AccountContextProtocol) -> Bool {
        guard url.hasPrefix("tg://plugin"), let service = existing(context) else { return false }
        if url.hasPrefix("tg://plugins") { return service.interface.openCatalogLink(url) }
        guard url.hasPrefix("tg://plugin?"), let (item, input) = service.runtime.link(url) else { return false }
        service.interface.confirmLink(item, context: input)
        return true
    }

    public static func existing(_ context: any AccountContextProtocol) -> TelegramLoomPluginAccount? {
        guard let service, service.context === context else { return nil }
        return service
    }

    public static func isActive(_ context: any AccountContextProtocol) -> Bool { self.context === context && passcodeSignal != nil }

    private static func storage(for context: any AppAccountContext) -> URL {
        URL(fileURLWithPath: context.account.basePath, isDirectory: true).appendingPathComponent("loom-plugins", isDirectory: true)
    }

    private static func showUnsupportedSettings(_ context: any AccountContextProtocol) {
        guard let screen = LoomScreens.controller("plugin.settings", context: context,
                  state: ["available": false, "requiresNewerOS": true]) as? LoomScreenController else { return }
        context.bindings.rootNavigation().push(screen)
    }

    public static func load(for account: any AccountContextProtocol, completion: @escaping (TelegramLoomPluginAccount?) -> Void) {
        guard LoomPlatform.supportsUntrustedContent, let context, context === account, let passcodeSignal, let host else { completion(nil); return }
        if let current = existing(context) { completion(current); return }
        guard loadCompletions.count < 32 else { completion(nil); return }
        loadCompletions.append(completion)
        guard loadID == nil else { return }
        let id = UUID()
        loadID = id
        let root = storage(for: context)
        metadataQueue.async { [weak context] in
            let prepared = Result {
                let registry = try LoomPluginRegistry.prepare(root: root)
                let placements = try LoomPluginPanels.preparePlacements(at: root.appendingPathComponent("panels.json"))
                return (registry, placements, try host.prepare(root))
            }
            DispatchQueue.main.async { [weak context] in
                guard loadID == id, let context, self.context === context else { return }
                loadID = nil
                do {
                    let (registry, placements, extra) = try prepared.get()
                    service = try TelegramLoomPluginAccount(context: context, root: root, passcode: passcodeSignal, host: host,
                                                            preparedRegistry: registry, placements: placements) { account in
                        connect(account, context: context, host: host)
                        extra(account)
                    }
                } catch {
                    Logger.shared.log("LoomPlugins", "Loom plugins could not be loaded: \(error.localizedDescription)")
                }
                refreshHooks()
                let completions = loadCompletions
                loadCompletions.removeAll()
                for completion in completions { completion(existing(context)) }
            }
        }
    }

    public static func refreshHooks() {
        let points = service?.runtime.activePoints ?? []
        ChatPluginHooks.messageMenu = points.contains(.messageMenu) ? { context, message in
            existing(context)?.menu(.messageMenu(pluginMessage(message))) ?? []
        } : nil
        let chatMenu: ((any AccountContextProtocol, PeerId) -> [ContextMenuItem])? =
            points.isDisjoint(with: [.chatMenu, .sidePanel, .floatingPanel, .chatListBadge, .page, .modal]) ? nil : { context, peer in
                guard let service = existing(context) else { return [] }
                let peer = pluginPeer(peer)
                return service.menu(.chatMenu(peer)) + service.menu(.sidePanel(peer)) + service.menu(.floatingPanel(peer)) +
                    service.menu(.chatListBadge(peer)) + service.menu(.page(peer)) + service.menu(.modal(peer))
            }
        ChatPluginHooks.chatMenu = chatMenu
        ChatListPluginHooks.menu = chatMenu
        ChatPluginHooks.header = points.contains(.chatHeader) ? { context, peerId, peer in
            existing(context)?.interface.header(for: pluginPeer(peerId), kind: pluginChatKind(peer)).map { LoomViewSlot($0) }
        } : nil
        ChatPluginHooks.hasSidePanel = points.contains(.sidePanel) ? { context, peer in
            existing(context)?.hasSidePanel(pluginPeer(peer)) ?? false
        } : nil
        ChatPluginHooks.toggleSidePanel = { context, peer, view, id in
            existing(context)?.toggleSidePanel(pluginPeer(peer), anchor: view.interactionView(id: id, capturesSnapshot: false) ?? view)
        }
        ChatPluginHooks.inputAccessory = points.contains(.chatInputAccessory) ? { context, peer, prefix in
            existing(context)?.interface.inputAccessory(for: pluginPeer(peer), prefix: prefix).map { (LoomViewSlot($0.view), $0.updatePrefix, $0.isActive, $0.close) }
        } : nil
        ChatPluginHooks.command = points.contains(.command) ? { context, peer, text in
            guard let service = existing(context), let (item, input) = service.runtime.command(text, peer: pluginPeer(peer)) else { return false }
            service.interface.present(item, context: input)
            return true
        } : nil
        ChatListPluginHooks.headerMenu = { context in
            ChatListPluginHooks.headerMenuItems(existing(context)?.chatListMenuGroups() ?? [])
        }
        ChatListPluginHooks.hasBadges = points.contains(.chatListBadge) ? { existing($0) != nil } : nil
        ChatListPluginHooks.badge = points.contains(.chatListBadge) ? { context, peer in
            existing(context)?.interface.badge(for: pluginPeer(peer))
        } : nil
        let hasOverlays = points.contains(.overlay)
        LoomScreenOverlayHooks.didAppear = hasOverlays ? { controller in
            guard controller.isLoaded(), let id = overlayScreenId(controller), let overlays = service?.interface.overlays,
                  overlays.wants(.screen(id)) else { return }
            overlays.attach(.screen(id), payload: controller.overlayContext, to: controller.view)
            observeOverlayContext(controller)
        } : nil
        LoomScreenOverlayHooks.didDisappear = hasOverlays ? { controller in
            guard controller.isLoaded() else { return }
            service?.interface.overlays.detach(from: controller.view)
        } : nil
        WidgetPluginHooks.cards = points.contains(.widget) ? { context in
            guard let service = existing(context) else { return [] }
            return service.runtime.contributions(LoomPluginPoint.widget).prefix(4).compactMap {
                let mount = PluginMount(context, item: $0)
                mount.widgets = service
                return LoomScreens.controller("plugin.mount", context: context, native: ["mount": mount]) as? LoomScreenController
            }
        } : nil
    }

    public static func setCurrentScreen(_ context: any AccountContextProtocol, peer: PeerId?, screen: String, view: PlatformHost? = nil) {
        guard let service = existing(context) else { return }
        service.runtime.setCurrentScreen(peer.map(pluginPeer), screen: screen)
        service.showContextOverlay(screen: screen, peer: peer.map(pluginPeer), view: view)
    }

    public static func setChatListOverlay(_ context: any AccountContextProtocol, view: PlatformHost) {
        guard let overlays = existing(context)?.interface.overlays else { return }
        if overlays.wants(.chatList) { overlays.attach(.chatList, to: view) } else { overlays.detach(from: view) }
    }

    public static func tabItems(_ context: any AccountContextProtocol) -> [LoomPluginContribution] {
        Array((existing(context)?.runtime.contributions(LoomPluginContext.tab) ?? []).prefix(2))
    }

    public static func makeTabPage(_ context: any AccountContextProtocol, item: LoomPluginContribution, size: CGSize, leadingInset: CGFloat) -> LoomPluginPage? {
        existing(context)?.interface.makeTabPage(item, size: size, leadingInset: leadingInset)
    }

    public static func emptyChatPane(_ context: any AccountContextProtocol) -> (item: LoomPluginContribution, key: String)? {
        guard let runtime = existing(context)?.runtime, let item = runtime.emptyChat,
              let digest = runtime.registry.record(item.pluginID)?.digest else { return nil }
        return (item, item.pluginID + ":" + item.entryID + ":" + digest + ":" + appCurrentLanguage.primaryLanguage.languageCode)
    }

    public static func routeArrows(_ owner: AnyObject, window: HandlerWindow?, route: @escaping (PlatformInputEvent) -> Bool) {
        for key in arrowKeys { window?.set(key, nil, with: owner, priority: .high) { route($0) ? .invoked : .rejected } }
    }

    public static func stopRoutingArrows(_ owner: AnyObject, window: HandlerWindow?) {
        for key in arrowKeys { window?.remove(key, of: owner) }
    }

    public static func keepsPluginPage(_ navigation: LoomNavigationHost) -> Bool {
        PluginMount.binding(navigation.controller)?.page?.keepsInNavigation == true
    }

    public static func closeDock(_ context: any AccountContextProtocol) {
        existing(context)?.interface.panels.closeDocked()
    }

    public static func retargetDock(_ context: any AccountContextProtocol, peer: PeerId) -> Bool {
        existing(context)?.interface.panels.retargetDocked(.sidePanel(pluginPeer(peer))) ?? false
    }

    public static func pluginChatKind(_ peer: Peer?) -> LoomPluginChatKind? {
        switch peer {
        case let user as TelegramUser: user.botInfo != nil ? .bots : .users
        case is TelegramGroup: .groups
        case let channel as TelegramChannel: if case .group = channel.info { .groups } else { .channels }
        default: nil
        }
    }

    public static func pluginPeer(_ id: PeerId) -> LoomPluginPeer {
        LoomPluginPeer(namespace: id.namespace._internalGetInt32Value(), id: id.id._internalGetInt64Value())
    }

    public static func pluginMessage(_ id: MessageId) -> LoomPluginMessage {
        LoomPluginMessage(peer: pluginPeer(id.peerId), namespace: id.namespace, id: id.id)
    }

    private static func overlayScreenId(_ controller: LoomScreenController) -> String? {
        if controller.screenId == "audio.profileplayer", controller.loomView?.runtime.value(of: "chatQueue") == .bool(true) {
            return "audio.playerlist"
        }
        return controller.screenId
    }

    private static func observeOverlayContext(_ controller: LoomScreenController) {
        controller.observeOverlayContext { [weak controller] payload in
            guard let controller, controller.isLoaded() else { return }
            service?.interface.overlays.update(payload: payload, for: controller.view)
        }
    }

    private static func visibleOverlayTargets() -> [LoomPluginOverlayPlacement] {
        var placements: [LoomPluginOverlayPlacement] = LoomScreenController.visible.compactMap { controller in
            guard controller.isLoaded(), let id = overlayScreenId(controller) else { return nil }
            observeOverlayContext(controller)
            return LoomPluginOverlayPlacement(target: .screen(id), container: controller.view, payload: controller.overlayContext)
        }
        if let columns = host?.overlayColumns() {
            placements.append(LoomPluginOverlayPlacement(target: .leftColumn, container: columns.left))
            placements.append(LoomPluginOverlayPlacement(target: .rightColumn, container: columns.right))
        }
        return placements
    }

    private static func importModelViaXPC(data: Data, fileExtension: String) throws -> Data {
        guard ModelPreviewRemote.shared.isAvailable else { throw LoomPluginError.unavailable("3D model import service is unavailable") }
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("loom-model-" + UUID().uuidString, isDirectory: true)
        let tempURL = directory.appendingPathComponent("model").appendingPathExtension(fileExtension)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { throw LoomPluginError.unavailable("Could not prepare the 3D model for import") }
        defer { try? manager.removeItem(at: directory) }
        do {
            try data.write(to: tempURL, options: .withoutOverwriting)
        } catch { throw LoomPluginError.unavailable("Could not prepare the 3D model for import") }
        let semaphore = DispatchSemaphore(value: 0)
        var outcome: Result<Data, ModelPreviewRemoteError> = .failure(.timeout)
        let deadline = DispatchTime.now() + ModelPreviewRemote.clientTimeout
        _ = ModelPreviewRemote.shared.importModel(path: tempURL.path, fileExtension: fileExtension, trust: .plugin, deadline: deadline) { result, finish in
            outcome = result
            finish()
            semaphore.signal()
        }
        if semaphore.wait(timeout: deadline + 1) == .timedOut { throw LoomPluginError.unavailable("3D model import timed out") }
        switch outcome {
        case let .success(payloadData): return payloadData
        case .failure(.unavailable), .failure(.busy), .failure(.timeout), .failure(.connection): throw LoomPluginError.unavailable("3D model import service failed")
        case .failure: throw LoomPluginError.invalid("3D model asset could not be imported")
        }
    }

    private static func connect(_ account: TelegramLoomPluginAccount, context: any AppAccountContext, host: TelegramLoomPluginHost) {
        let runtime = account.runtime, interface = account.interface
        runtime.appLibraries = { [weak context] in context?.loomUI.context.libraries ?? .standard }
        runtime.composerBackend = { [weak context] in context.map { LoomTelegramComposerBackend(engine: $0.engine) } }
        runtime.botTransport = LoomPluginBotHTTP(initData: { [weak context] bot, complete in
            guard let context else { complete(nil); return {} }
            let engine = context.engine
            let signal = pluginBotID(bot.username, context: context)
                |> mapToSignalPromotingError { id -> Signal<RequestWebViewResult, RequestWebViewError> in
                    guard let id else { return .fail(.generic) }
                    return engine.messages.requestWebView(peerId: id, botId: id, url: bot.origin + "/", payload: nil, themeParams: nil, fromMenu: true, replyToMessageId: nil, threadId: nil)
                }
                |> deliverOnMainQueue
            let disposable = signal.start(next: { complete(LoomPluginBot.initData(fromWebAppURL: $0.url)) }, error: { _ in complete(nil) }, completed: { complete(nil) })
            return { disposable.dispose() }
        })
        interface.overlays.visibleTargets = { visibleOverlayTargets() }
        runtime.showNotification = { [weak context] title, text in
            guard let context else { return }
            guard Platform.current.notifications.isSupported, !Platform.current.application.isActive else {
                LoomAppUI.toast(text, title: title, for: context.window)
                return
            }
            Platform.current.notifications.post(PlatformNotificationRequest(identifier: "loom.plugin." + UUID().uuidString, title: title, body: text), completion: nil)
        }
        runtime.openChatAction = { [weak context, weak runtime] peer, message in
            guard let context, let runtime, runtime.available, runtime.isPeerVisible(peer),
                  let parsed = TelegramReadPeerID(peer.id) else { return false }
            let peerId = peerID(parsed)
            let navigation = context.bindings.rootNavigation()
            let above = keepsPluginPage(navigation)
            if let message, let parsedMsg = TelegramReadMessageID(message.id) {
                let messageId = MessageId(peerId: peerId, namespace: parsedMsg.namespace, id: parsedMsg.id)
                if let chat = chatSession(navigation.controller), chat.chatLocation.peerId == peerId, chat.mode == .history {
                    chat.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterEmpty)
                } else {
                    context.openChat(.peer(peerId), in: navigation, focus: .init(messageId: messageId, string: nil), additional: above)
                }
            } else {
                context.openChat(.peer(peerId), in: navigation, additional: above)
            }
            Platform.current.application.activate(ignoringOtherApps: true)
            context.window.makeKeyAndOrderFront(nil)
            return true
        }
        if let allow = host.telegramLinkAllowed { runtime.telegramLinkAllowed = allow }
        runtime.openApprovedURL = { [weak context, weak runtime] url, call in
            guard LoomPluginRuntime.isTelegramLink(url) else {
                call.reply(.bool(Platform.current.workspace.open(url)))
                return
            }
            guard let context, runtime?.available == true, runtime?.telegramLinkAllowed?(url) == true else {
                call.reply(.bool(false))
                return
            }
            let inapp = inApp(for: url.absoluteString as NSString, context: context, openInfo: { [weak context, weak runtime] peerId, _, postId, action in
                guard let context, let runtime, runtime.available,
                      let peer = LoomPluginPeer(telegramReadPeerKey(peerId)), runtime.isPeerVisible(peer) else { return }
                context.pushChat(peerId, focus: .init(messageId: postId), action: action)
            })
            switch inapp {
            case .nothing: call.reply(.bool(false))
            case .external: call.reply(.bool(url.scheme?.lowercased() != "tg" && Platform.current.workspace.open(url)))
            default:
                execute(inapp: inapp)
                Platform.current.application.activate(ignoringOtherApps: true)
                context.window.makeKeyAndOrderFront(nil)
                call.reply(.bool(true))
            }
        }
        runtime.paymentBackend = TelegramLoomPluginPayments(context: context, runtime: runtime)
        runtime.shareAction = { [weak context, weak runtime] _, request, completion in
            guard let context, runtime?.available == true else { completion(false); return }
            func share(_ selected: PeerId? = nil) -> ShareImageObject { ShareImageObject(context, png: request.image, caption: request.caption, preview: request.preview, selected: selected) }
            preselectedPeer(context, request.peer, for: share()) { [weak context, weak runtime] selected in
                guard let context, runtime?.available == true,
                      let modal = LoomScreens.modal("share.modal", context: context, native: ["share": share(selected), "completion": completion]) else {
                    completion(false)
                    return
                }
                Platform.current.application.activate(ignoringOtherApps: true)
                LoomScreens.present(modal, for: context.window)
            }
        }
        interface.pushPage = { [weak context] page in
            guard let context else { return false }
            return LoomScreens.open("plugin.mount", context: context, native: ["mount": PluginMount(context, page: page)], presentation: .push) != nil
        }
        let openAppUpdate: () -> Void = { AppLinks.shared?.update(true) }
        interface.openAppUpdate = openAppUpdate
        interface.confirmAppUpdate = { [weak context] heading, detail in
            guard let context else { return }
            LoomAppUI.ask(detail, title: heading, ok: L.plugins.updateTelegramButton, for: context.window) { if $0.ok { openAppUpdate() } }
        }
        interface.selectTab = host.selectTab
    }
}

private extension TelegramLoomPluginAccount {
    func showContextOverlay(screen: String, peer: LoomPluginPeer?, view: PlatformHost?) {
        let target: LoomPluginOverlayTarget? = screen == "chat" ? .chat : (screen == "profile" ? .profile : nil)
        interface.overlays.showContext(target, peer: peer, in: view)
    }

    func hasSidePanel(_ peer: LoomPluginPeer) -> Bool { !runtime.contributions(.sidePanel(peer)).isEmpty }

    func toggleSidePanel(_ peer: LoomPluginPeer, anchor: PlatformHost) {
        let context = LoomPluginContext.sidePanel(peer)
        let contributions = runtime.contributions(context)
        let items = (menuRows(contributions).asList ?? []).compactMap { row -> LoomPluginContribution? in
            guard case let .record(fields) = row, let index = fields["id"]?.asInt, contributions.indices.contains(index) else { return nil }
            return contributions[index]
        }
        if interface.closeDockedPanel(of: items) { return }
        if items.count == 1, let item = items.first { interface.present(item, context: context); return }
        guard let event = Platform.current.input.currentEvent, !items.isEmpty else { return }
        LoomMenuHost.show("plugin.contributions.menu", bundle: LoomPluginInterface.settingsBundle, data: .list(contributions.map { .string($0.title) }), event: event, for: anchor) { [weak self] _, args in
            guard let index = args.first?.asInt, contributions.indices.contains(index) else { return }
            self?.interface.present(contributions[index], context: context)
        }
    }

    func chatListMenuGroups() -> [ChatListPluginMenuGroup] {
        interface.chatListMenuGroups().map { group in
            let entry = { (item: LoomPluginContribution) in
                ChatListPluginMenuEntry(title: item.title, open: { [weak self] in self?.interface.openChatListMenu(item) })
            }
            return ChatListPluginMenuGroup(items: group.items.map(entry), more: group.more.map(entry), moreTitle: L.plugins.chatListMenuMore(group.pluginName))
        }
    }

    func menu(_ context: LoomPluginContext) -> [ContextMenuItem] {
        let items = runtime.contributions(context)
        return LoomMenuHost.items(menuRows(items)) { [weak self] id in
            guard let index = id.asInt, items.indices.contains(index) else { return }
            self?.interface.present(items[index], context: context)
        }
    }

    private func menuRows(_ items: [LoomPluginContribution]) -> Value {
        LoomMenuHost.rows("plugin.contributions.menu", bundle: LoomPluginInterface.settingsBundle, data: .list(items.map { .string($0.title) }), handler: "rows")
    }
}

public final class PluginMount: LoomScreenLibrary {
    public weak var screen: LoomScreenController?
    private weak var context: (any AccountContextProtocol)?
    fileprivate weak var widgets: TelegramLoomPluginAccount?
    private let item: LoomPluginContribution?
    private var session: LoomPluginSession?
    private var widgetView: LoomView?
    private let appearance = MetaDisposable()
    public private(set) var page: LoomPluginPage?
    public var onEnded: (() -> Void)?

    public init(_ context: any AccountContextProtocol, item: LoomPluginContribution? = nil, page: LoomPluginPage? = nil) {
        (self.context, self.item, self.page) = (context, item, page)
    }

    deinit {
        appearance.dispose()
        release()
    }

    public static func binding(_ controller: LoomScreenHost?) -> PluginMount? { (controller as? LoomScreenController)?.host() }

    public static func emptyPane(_ controller: LoomScreenHost?) -> PluginMount? {
        guard let mount = binding(controller), mount.item?.point == .emptyChat else { return nil }
        return mount
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.title = item?.title ?? page?.title
        screen.state = [
            "kind": .string(item?.point.rawValue ?? "page"),
            "keepsInNavigation": page.map { .bool($0.keepsInNavigation) } ?? .null,
            "controlsInset": LoomSkinHost.token("windowControlsInset", screen: "plugin.mount").map(Value.int) ?? .null
        ]
        screen.media = { [weak self] element, _ in self?.content(element) }
    }

    public func attach(_ screen: LoomScreenController) {
        self.screen = screen
        screen.onEvent = { [weak self] event, _ in self?.perform(event) }
        screen.isEmbeddedPage = page?.ownsHeader != false
        screen.isBarReal = page != nil
        guard let page else { return }
        screen._frameRect = page.view.frame
        screen.trailingBarFactory = { [weak page] screen in
            guard let badge = page?.badge else { return nil }
            badge.frame.size.height = screen.barHeight
            return LoomDocumentModalView.HostedControl(view: badge)
        }
        page.onDismiss = { [weak self] in self?.ended() }
        page.onBack = { [weak screen] in
            guard let screen, let navigation = screen.navigationController, navigation.controller === screen else { return }
            navigation.back()
        }
    }

    public func release() {
        session?.cancel()
        page?.close()
    }

    private func content(_ element: Element) -> LoomNativeControl? {
        guard element.style.image == "plugin:content" else { return nil }
        if let widgets, let item {
            if let view = widgetView { return LoomDocumentModalView.HostedControl(view: view) }
            guard let session = try? widgets.runtime.open(item, context: .widget(nil, size: item.widgetSize ?? .medium)) else { return nil }
            guard let view = session.makeView(theme: widgets.themeProvider(), frame: element.frame) else { session.cancel(); return nil }
            (self.session, widgetView) = (session, view)
            appearance.set((themeSignal |> deliverOnMainQueue).start(next: { [weak widgets, weak view] _ in
                if let widgets { view?.theme = LoomPluginRuntime.sandboxedTheme(widgets.themeProvider()) }
            }))
            session.onCancel = { [weak self] in self?.ended() }
            return LoomDocumentModalView.HostedControl(view: view)
        }
        if page == nil, let item, let context, case let .record(insets) = element.style.playback {
            page = TelegramLoomPlugins.makeTabPage(context, item: item, size: element.frame.size, leadingInset: insets["leading"]?.asDouble ?? 0)
            page?.onDismiss = { [weak self] in self?.ended() }
            if page == nil { ended() }
        }
        return page.map { LoomDocumentModalView.HostedControl(view: $0.view) }
    }

    private func ended() {
        (page, session, widgetView) = (nil, nil, nil)
        appearance.set(nil)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.page == nil, self.session == nil else { return }
            self.screen?.handle("ended")
        }
    }

    private func perform(_ event: String) {
        guard let screen else { return }
        switch event {
        case "route": TelegramLoomPlugins.routeArrows(screen, window: screen.window) { [weak self] in self?.page?.routeArrow($0) ?? false }
        case "stopRouting": TelegramLoomPlugins.stopRoutingArrows(screen, window: screen.window)
        case "clearPeer": context?.globalPeerHandler.set(.single(nil))
        case "close": release()
        case "checkStack": if screen.navigationController?.stack.firstIndex(of: screen) == nil { release() }
        case "removed": if screen.view.window == nil { release() }
        case "fallback": onEnded?()
        case "dismiss":
            guard let navigation = screen.navigationController, navigation.stack.firstIndex(of: screen) != nil else { return }
            if navigation.controller === screen { navigation.back() } else { navigation.removeImmediately(screen) }
        default: break
        }
    }
}

private final class LoomTelegramComposerBackend: LoomPluginComposerBackend {
    let engine: TelegramEngine

    init(engine: TelegramEngine) { self.engine = engine }

    func observeComposerPeer(_ peer: LoomPluginPeer, _ update: @escaping (LoomPluginComposerPeer?) -> Void) -> () -> Void {
        guard let id = TelegramReadPeerID(peer.id), id.namespace != Namespaces.Peer.SecretChat._internalGetInt32Value() else { update(nil); return {} }
        let peerId = peerID(id)
        let disposable = (engine.data.subscribe(
            TelegramEngine.EngineData.Item.Peer.Peer(id: peerId),
            TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: peerId),
            TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId),
            TelegramEngine.EngineData.Item.Peer.IsPremiumRequiredForMessaging(id: peerId)
        ) |> deliverOnMainQueue).startStandalone(next: { peer, unread, cachedData, isPremiumRequired in
            guard let peer else { update(nil); return }
            let rights = peer._asPeer().textSendingRights(cachedData: cachedData, isPremiumRequired: isPremiumRequired)
            update(LoomPluginComposerPeer(title: peer._asPeer().displayTitle, canSend: rights.canSend, unreadCount: unread, restriction: rights.reason))
        })
        return { disposable.dispose() }
    }

    func sendComposedText(_ text: String, to peer: LoomPluginPeer, completion: @escaping (Bool) -> Void) {
        guard let id = TelegramReadPeerID(peer.id), id.namespace != Namespaces.Peer.SecretChat._internalGetInt32Value() else { completion(false); return }
        _ = (engine.messages.enqueueOutgoingMessage(to: peerID(id), replyTo: nil, threadId: nil, storyId: nil, content: .text(text, []), silentPosting: false, scheduleTime: nil) |> deliverOnMainQueue).startStandalone(next: { ids in
            completion(ids.contains { $0 != nil })
        })
    }

    func markComposerPeerRead(_ peer: LoomPluginPeer) {
        guard let id = TelegramReadPeerID(peer.id) else { return }
        _ = engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerID(id)], setToValue: false).startStandalone()
    }
}

private func preselectedPeer(_ context: any AccountContextProtocol, _ peer: LoomPluginPeer?, for share: ShareImageObject, completion: @escaping (PeerId?) -> Void) {
    guard let peer, let parsed = TelegramReadPeerID(peer.id) else { completion(nil); return }
    let peerId = peerID(parsed)
    _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { found in
        completion(found.flatMap { share.possibilityPerformTo($0._asPeer()) ? peerId : nil })
    })
}

private func pluginBotID(_ username: String, context: any AccountContextProtocol) -> Signal<PeerId?, NoError> {
    namedPeer(username, context: context) |> take(1) |> map { peer in
        guard case let .user(user)? = peer, user.botInfo != nil else { return nil }
        return user.id
    }
}

private final class TelegramLoomPluginPayments: LoomPluginPaymentBackend {
    private weak var context: (any AccountContextProtocol)?
    private weak var runtime: LoomPluginRuntime?
    private var prepared: (slug: String, invoice: TelegramMediaInvoice)?

    init(context: any AccountContextProtocol, runtime: LoomPluginRuntime) {
        (self.context, self.runtime) = (context, runtime)
    }

    func invoice(slug: String, complete: @escaping (LoomPluginInvoice?) -> Void) -> () -> Void {
        prepared = nil
        guard let context else { complete(nil); return {} }
        let payments = context.engine.payments
        let lookup = combineLatest(payments.fetchBotPaymentForm(source: .slug(slug), themeParams: nil), payments.fetchBotPaymentInvoice(source: .slug(slug))) |> take(1) |> deliverOnMainQueue
        var answered = false
        let answer: (LoomPluginInvoice?) -> Void = { value in
            guard !answered else { return }
            answered = true
            complete(value)
        }
        let disposable = withLoomSpinner(lookup, progress: LoomSpinnerBinding.current, window: context.window, delay: LoomSpinnerBinding.control, cancellable: false).start(next: { [weak self] form, media in
            guard let bot = form.paymentBotId, bot.namespace == Namespaces.Peer.CloudUser, media.currency == form.invoice.currency else { answer(nil); return }
            self?.prepared = (slug, media)
            let terms = form.invoice
            answer(LoomPluginInvoice(botID: bot.id._internalGetInt64Value(), currency: terms.currency, amount: terms.prices.reduce(0) { $0 + $1.amount },
                                     recurring: terms.subscriptionPeriod != nil || media.subscriptionPeriod != nil || terms.termsInfo?.isRecurrent == true))
        }, error: { _ in answer(nil) }, completed: { answer(nil) })
        return { disposable.dispose() }
    }

    func botID(username: String, complete: @escaping (Int64?) -> Void) -> () -> Void {
        guard let context else { complete(nil); return {} }
        let disposable = (pluginBotID(username, context: context) |> then(.single(nil)) |> take(1) |> deliverOnMainQueue).start(next: { complete($0?.id._internalGetInt64Value()) })
        return { disposable.dispose() }
    }

    func present(_ request: LoomPluginPaymentRequest, complete: @escaping (LoomPluginPaymentStatus) -> Void) {
        let ready = prepared
        prepared = nil
        guard let context, runtime?.available == true, let ready, ready.slug == request.slug,
              ready.invoice.currency == XTR, ready.invoice.subscriptionPeriod == nil else { complete(.failed); return }
        var delivered = false
        let deliver: (LoomPluginPaymentStatus) -> Void = { status in
            guard !delivered else { return }
            delivered = true
            complete(status)
        }
        let sheet = LoomScreens.modal("stars.purchase", context: context, native: ["invoice": ready.invoice, "source": BotPaymentInvoiceSource.slug(request.slug), "type": StarPurchaseType.bot, "completion": { (status: StarPurchaseCompletionStatus) in
            switch status {
            case .paid: deliver(.paid)
            case .cancelled: deliver(.cancelled)
            case .failed: deliver(.failed)
            }
        }])
        guard let sheet else { deliver(.failed); return }
        let onDeinit = sheet.onDeinit
        sheet.onDeinit = { onDeinit?(); DispatchQueue.main.async { deliver(.failed) } }
        Platform.current.application.activate(ignoringOtherApps: true)
        LoomScreens.present(sheet, for: context.window)
    }
}
