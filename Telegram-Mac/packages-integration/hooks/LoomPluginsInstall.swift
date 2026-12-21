import AIAssistantUI
import AppKit
import AssistantStudio
import AudioDecodeXPC
import ChatHistoryModel
import ChatListUI
import ChatModeTypes
import ChatUI
import HiddenChats
import ImageDecodeXPC
import InputView
import InputDataUI
import Strings
import LockdownMode
import LocalAgent
import LoomCore
import LoomPlugins
import LoomTelegramAPI
import TelegramCoreBackend
import LoomUI
import ModelPreviewCore
import Postbox
import SettingsUI
import FeatureScreensUI
import StarsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import LoomAppKit; import FoundationUtils
import PlatformServices

enum TelegramLoomPlugins {
    private static weak var application: AuthorizedApplicationContext?
    private static var service: TelegramLoomPluginAccount?
    private static var installedHooks = false
    private static let metadataQueue = DispatchQueue(label: "LoomPlugins.accountMetadata", qos: .userInitiated)
    private static var loadID: UUID?
    private static var loadCompletions: [(TelegramLoomPluginAccount?) -> Void] = []
    private static var surfacesPending = false
    private static var surfaceWaiters: [() -> Void] = []

    static func activate(_ application: AuthorizedApplicationContext?, passcode: Signal<Bool, NoError>) {
        self.application = nil
        passcodeSignal = nil
        resetService()
        self.application = application
        guard let application else { refreshHooks(); return }
        installHooks()
        passcodeSignal = passcode
        refreshHooks()
        if watchesDevelopmentFolder || LoomPluginRegistry.hasInstallations(at: storage(for: application.context)) {
            surfacesPending = LoomPlatform.supportsUntrustedContent
            loadService(application, passcode: passcode) { service in
                if service == nil { surfacesReady() }
            }
        }
    }

    static func whenSurfacesReady(within limit: TimeInterval, _ completion: @escaping () -> Void) {
        guard surfacesPending else {
            DispatchQueue.main.async(execute: completion)
            return
        }
        surfaceWaiters.append(completion)
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { surfacesReady() }
    }

    fileprivate static func serviceAvailable() {
        guard surfacesPending else { return }
        DispatchQueue.main.async {
            guard surfacesPending else { return }
            application?.refreshLoomPluginSurfaces()
            surfacesReady()
        }
    }

    private static func surfacesReady() {
        surfacesPending = false
        let waiters = surfaceWaiters
        surfaceWaiters.removeAll()
        for waiter in waiters { waiter() }
    }

    private static var watchesDevelopmentFolder: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["TG_PLUGIN_DEV_FOLDER"]?.isEmpty == false
        #else
        return false
        #endif
    }

    static func shutdown() {
        application = nil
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

    static func link(_ url: String, context: AccountContext) -> Bool {
        guard url.hasPrefix("tg://plugin"), let service = existing(context) else { return false }
        if url.hasPrefix("tg://plugins") { return service.interface.openCatalogLink(url) }
        guard url.hasPrefix("tg://plugin?"), let (item, input) = service.runtime.link(url) else { return false }
        service.interface.confirmLink(item, context: input)
        return true
    }

    static func addonTool(_ name: String, _ params: [String: Any], context: AccountContext, completion: @escaping ([String: Any]) -> Void) {
        guard LoomPlatform.supportsUntrustedContent else {
            completion(["ok": false, "error": "Add-ons need macOS 10.15 or later", "kind": "unavailable"])
            return
        }
        guard let application, application.context === context, let passcodeSignal else {
            completion(["ok": false, "error": "Telegram can't build add-ons without an active account", "kind": "unavailable"])
            return
        }
        loadService(application, passcode: passcodeSignal) { service in
            guard let service else {
                completion(["ok": false, "error": "Telegram can't build add-ons until an account is open and unlocked", "kind": "unavailable"])
                return
            }
            service.studio.call(name, params, completion: completion)
        }
    }

    static func projectBubble(_ project: String, context: AccountContext, completion: @escaping (Result<AIAssistantProjectBubble, AIAssistantProjectBubble.Failure>) -> Void) {
        guard LoomPlatform.supportsUntrustedContent else {
            completion(.failure(.init("Add-on messages need macOS 10.15 or later")))
            return
        }
        loadStudio(for: context) { studio in
            guard let studio else {
                completion(.failure(.init("Telegram can't show add-on projects until an account is open and unlocked")))
                return
            }
            do {
                let bubble = try studio.bubble(project)
                completion(.success(AIAssistantProjectBubble(name: bubble.name, entry: bubble.entry, files: bubble.files)))
            } catch {
                completion(.failure(.init((error as? LocalizedError)?.errorDescription ?? String(describing: error))))
            }
        }
    }

    static func installBubble(_ files: [String: String], context: AccountContext) {
        loadStudio(for: context) { [weak context] studio in
            guard let context else { return }
            guard let studio else {
                LoomAppUI.toast(L.plugins.studioInstallFailed(L.plugins.studioUnavailable), for: context.window)
                return
            }
            studio.installBubble(files, summary: L.plugins.studioInstalledFromChat) { [weak context] reply in
                guard let context, reply["ok"] as? Bool != true, reply["kind"] as? String != "declined" else { return }
                LoomAppUI.toast(L.plugins.studioInstallFailed(reply["error"] as? String ?? ""), for: context.window)
            }
        }
    }

    static func loadStudio(for context: AccountContext, completion: @escaping (AssistantStudio?) -> Void) {
        guard let application, application.context === context, let passcodeSignal else { completion(nil); return }
        loadService(application, passcode: passcodeSignal) { service in
            completion(service.flatMap { $0.runtime.available ? $0.studio : nil })
        }
    }

    private static var passcodeSignal: Signal<Bool, NoError>?

    private static func installHooks() {
        guard !installedHooks else { return }
        installedHooks = true
        LoomPluginArchive.installAssetService()
        LoomPluginPackage.isolatedModelImporter = { data, ext, _ in
            try Self.importModelViaXPC(data: data, fileExtension: ext)
        }
        LoomPluginPackage.isolatedAudioDecoder = { data, ext, _ in
            try Self.decodeAudioViaXPC(data: data, fileExtension: ext)
        }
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
        SettingsPluginHooks.open = { context in
            guard LoomPlatform.supportsUntrustedContent else {
                showUnsupportedSettings(context)
                return
            }
            guard let context = context as? AccountContext, let application, application.context === context, let passcodeSignal else { return }
            loadService(application, passcode: passcodeSignal) { $0?.showSettings() }
        }
    }

    private static func importModelViaXPC(data: Data, fileExtension: String) throws -> Data {
        guard ModelPreviewRemote.shared.isAvailable else {
            throw LoomPluginError.unavailable("3D model import service is unavailable")
        }
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("loom-model-" + UUID().uuidString, isDirectory: true)
        let tempURL = directory.appendingPathComponent("model").appendingPathExtension(fileExtension)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            throw LoomPluginError.unavailable("Could not prepare the 3D model for import")
        }
        defer { try? manager.removeItem(at: directory) }
        do {
            try data.write(to: tempURL, options: .withoutOverwriting)
        } catch {
            throw LoomPluginError.unavailable("Could not prepare the 3D model for import")
        }
        let semaphore = DispatchSemaphore(value: 0)
        var outcome: Result<Data, ModelPreviewRemoteError> = .failure(.timeout)
        let deadline = DispatchTime.now() + ModelPreviewServiceInterface.clientTimeout
        _ = ModelPreviewRemote.shared.importPluginModel(path: tempURL.path, fileExtension: fileExtension, deadline: deadline) { result, finish in
            outcome = result
            finish()
            semaphore.signal()
        }
        if semaphore.wait(timeout: deadline + 1) == .timedOut {
            throw LoomPluginError.unavailable("3D model import timed out")
        }
        switch outcome {
        case let .success(payloadData):
            return payloadData
        case .failure(.unavailable), .failure(.busy), .failure(.timeout), .failure(.connection):
            throw LoomPluginError.unavailable("3D model import service failed")
        case .failure:
            throw LoomPluginError.invalid("3D model asset could not be imported")
        }
    }

    private static func decodeAudioViaXPC(data: Data, fileExtension: String) throws -> Data {
        guard AudioDecodeClient.shared.isAvailable else {
            throw LoomPluginError.unavailable("Audio decode service is unavailable")
        }
        do {
            return try AudioDecodeClient.shared.decodeSync(data, fileExtension: fileExtension)
        } catch AudioDecodeClientError.rejected(let failure) where failure != .busy && failure != .notSandboxed {
            throw LoomPluginError.invalid("Sound could not be decoded")
        } catch {
            throw LoomPluginError.unavailable("Audio decode service failed")
        }
    }

    fileprivate static func refreshHooks() {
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
        ChatPluginHooks.toggleSidePanel = { context, peer, screen, id in
            existing(context)?.toggleSidePanel(pluginPeer(peer), anchor: screen.view.interactionView(id: id, capturesSnapshot: false) ?? screen.view)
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
            guard let service = existing(context), let context = service.context else { return [] }
            return service.runtime.contributions(LoomPluginPoint.widget).prefix(4).compactMap {
                PluginMount.make(context, item: $0, widgets: service)
            }
        } : nil
    }

    static func installDeveloperHooks() {
        LoomPluginArchive.installAssetService()
        #if !APP_STORE
        LoomDeveloperHooks.externalToolsEnabled = true
        #endif
        DeveloperLoomTools.showsDeveloper = true
        LoomDeveloperHooks.runHost = { developmentHost(for: $0) }
        LoomDeveloperHooks.linkStudioProject = { context, id, folder, changed in
            guard let context = context as? AccountContext, let id, let folder else { return }
            loadStudio(for: context) { studio in
                studio?.link(project: id, folder: folder, run: {
                    LoomDeveloperWindow.run(projectFolder: folder)
                }, changed: changed)
            }
        }
        LoomDeveloperHooks.makeAssistant = { context, window, request in
            let attachment = AIAssistantAttachment(
                key: request.key,
                title: request.title,
                chipLabel: request.chipLabel,
                symbol: "hammer",
                zone: .window,
                context: request.context,
                commands: [
                    AIAssistantAttachment.Command(text: "run", description: "Run the project in Telegram", run: request.run),
                    AIAssistantAttachment.Command(text: "stop", description: "Stop the running project", run: request.stop),
                ]
            )
            return AIAssistantEmbeddedChat.make(context: context, window: window, key: request.key, title: request.title, place: "Loom Developer", attachment: attachment, newChat: request.newChat, greeting: request.greeting)
        }
        LoomDeveloperHooks.dictatorState = {
            let service = AIAssistantService.shared
            return combineLatest(queue: .mainQueue(), DictatorInstaller.shared.state, service.enabled, service.assistantTabVisibility)
                |> map { state, enabled, ready in
                    let task: (String, Int)
                    switch state.task {
                    case .idle: task = ("", 0)
                    case .checking: task = ("checking", 0)
                    case let .downloading(percent): task = ("downloading", percent)
                    case .installing: task = ("installing", 0)
                    case .quitting: task = ("quitting", 0)
                    case .removing: task = ("removing", 0)
                    }
                    var error = ""
                    if case let .failed(text) = state.notice {
                        error = text
                    }
                    return LoomDeveloperDictatorState(supported: DictatorInstaller.runsOnThisMac, installed: state.app != nil, running: state.app?.running ?? false, enabled: enabled, ready: ready, task: task.0, progress: task.1, error: error)
                }
                |> distinctUntilChanged
        }
        LoomDeveloperHooks.dictatorAction = { context, window, action in
            switch action {
            case "install":
                DictatorInstaller.shared.install(account: context.account, openRelease: { link in
                    DictatorReleaseLink.open?(context, link)
                })
            case "open":
                DictatorInstaller.shared.open()
            case "settings":
                LoomScreens.present("ai.dictator", context: context, window: window)
            default:
                break
            }
        }
    }

    static func developmentHost(for context: any AccountContextProtocol) -> LoomDeveloperRunHost? {
        TelegramLoomDevelopmentHost(context: context)
    }

    fileprivate static func developmentAccount(_ context: any AccountContextProtocol) -> (registry: LoomPluginRegistry, interface: LoomPluginInterface)? {
        guard let service = existing(context), service.runtime.available else { return nil }
        return (service.runtime.registry, service.interface)
    }

    fileprivate static func loadDevelopmentAccount(_ context: any AccountContextProtocol, completion: @escaping (LoomPluginInterface?) -> Void) {
        guard let application, application.context === context, let passcodeSignal else { return completion(nil) }
        loadService(application, passcode: passcodeSignal) { service in
            completion(service.flatMap { $0.runtime.available ? $0.interface : nil })
        }
    }

    private static func existing(_ context: any AccountContextProtocol) -> TelegramLoomPluginAccount? {
        guard let service, service.context === context else { return nil }
        return service
    }

    private static func storage(for context: AccountContext) -> URL {
        URL(fileURLWithPath: context.account.basePath, isDirectory: true).appendingPathComponent("loom-plugins", isDirectory: true)
    }

    static func studioRoot(_ root: URL) -> URL {
        root.deletingLastPathComponent().appendingPathComponent("assistant-studio", isDirectory: true)
    }

    private static func showUnsupportedSettings(_ context: any AccountContextProtocol) {
        guard let context = context as? AccountContext,
              let screen = SettingsPluginHooks.controller(context: context, bundle: LoomPluginInterface.settingsBundle,
                                                          state: ["available": .bool(false), "requiresNewerOS": .bool(true)],
                                                          images: nil, onClose: {}) else { return }
        context.bindings.rootNavigation().push(screen)
    }

    private static func loadService(_ application: AuthorizedApplicationContext, passcode: Signal<Bool, NoError>,
                                    completion: @escaping (TelegramLoomPluginAccount?) -> Void) {
        guard LoomPlatform.supportsUntrustedContent, self.application === application else { completion(nil); return }
        if let current = existing(application.context) { completion(current); return }
        guard loadCompletions.count < 32 else { completion(nil); return }
        loadCompletions.append(completion)
        guard loadID == nil else { return }
        let id = UUID()
        loadID = id
        let root = storage(for: application.context)
        metadataQueue.async { [weak application] in
            let prepared = Result {
                let registry = try LoomPluginRegistry.prepare(root: root)
                let placements = try LoomPluginPanels.preparePlacements(at: root.appendingPathComponent("panels.json"))
                let studio = try AssistantStudio.prepare(root: studioRoot(root))
                return (registry, placements, studio)
            }
            DispatchQueue.main.async { [weak application] in
                guard loadID == id, let application, self.application === application else { return }
                loadID = nil
                do {
                    let (registry, placements, studio) = try prepared.get()
                    service = try TelegramLoomPluginAccount(application: application, root: root, passcode: passcode,
                                                            preparedRegistry: registry, placements: placements, preparedStudio: studio)
                    #if DEBUG
                    service?.watchDevelopmentFolder()
                    #endif
                } catch {
                    NSLog("Loom plugins could not be loaded: %@", error.localizedDescription)
                }
                refreshHooks()
                let completions = loadCompletions
                loadCompletions.removeAll()
                for completion in completions { completion(existing(application.context)) }
            }
        }
    }

    static func setCurrentScreen(_ context: AccountContext, peer: PeerId?, screen: String, view: NSView? = nil) {
        guard let service = existing(context) else { return }
        service.runtime.setCurrentScreen(peer.map(pluginPeer), screen: screen)
        service.showContextOverlay(screen: screen, peer: peer.map(pluginPeer), view: view)
    }

    fileprivate static func overlayScreenId(_ controller: LoomScreenController) -> String? {
        if controller.screenId == "audio.profileplayer", controller.loomView?.runtime.value(of: "chatQueue") == .bool(true) {
            return "audio.playerlist"
        }
        return controller.screenId
    }

    fileprivate static func observeOverlayContext(_ controller: LoomScreenController) {
        controller.observeOverlayContext { [weak controller] payload in
            guard let controller, controller.isLoaded() else { return }
            service?.interface.overlays.update(payload: payload, for: controller.view)
        }
    }

    fileprivate static func visibleOverlayTargets() -> [LoomPluginOverlayPlacement] {
        var placements: [LoomPluginOverlayPlacement] = LoomScreenController.visible.compactMap { controller in
            guard controller.isLoaded(), let id = overlayScreenId(controller) else { return nil }
            observeOverlayContext(controller)
            return LoomPluginOverlayPlacement(target: .screen(id), container: controller.view, payload: controller.overlayContext)
        }
        if let columns = application?.loomPluginOverlayColumns {
            placements.append(LoomPluginOverlayPlacement(target: .leftColumn, container: columns.left))
            placements.append(LoomPluginOverlayPlacement(target: .rightColumn, container: columns.right))
        }
        return placements
    }

    static func setChatListOverlay(_ context: AccountContext, view: NSView) {
        guard let overlays = existing(context)?.interface.overlays else { return }
        if overlays.wants(.chatList) {
            overlays.attach(.chatList, to: view)
        } else {
            overlays.detach(from: view)
        }
    }

    static func tabItems(_ context: AccountContext) -> [LoomPluginContribution] {
        Array((existing(context)?.runtime.contributions(LoomPluginContext.tab) ?? []).prefix(2))
    }

    static func makeTabPage(_ context: AccountContext, item: LoomPluginContribution, size: CGSize, leadingInset: CGFloat) -> LoomPluginPage? {
        existing(context)?.interface.makeTabPage(item, size: size, leadingInset: leadingInset)
    }

    static func emptyChatPane(_ context: AccountContext) -> (item: LoomPluginContribution, key: String)? {
        guard let runtime = existing(context)?.runtime, let item = runtime.emptyChat,
              let digest = runtime.registry.record(item.pluginID)?.digest else { return nil }
        return (item, item.pluginID + ":" + item.entryID + ":" + digest + ":" + appCurrentLanguage.primaryLanguage.languageCode)
    }

    static let arrowKeys: [KeyboardKey] = [.UpArrow, .DownArrow, .LeftArrow, .RightArrow]

    static func routeArrows(_ owner: NSObject, window: Window?, route: @escaping (NSEvent) -> Bool) {
        guard let window else { return }
        for key in arrowKeys {
            window.set(handler: { event in route(event) ? .invoked : .rejected }, with: owner, for: key, priority: .high)
        }
    }

    static func stopRoutingArrows(_ owner: NSObject, window: Window?) {
        guard let window else { return }
        for key in arrowKeys { window.remove(object: owner, for: key) }
    }

    static func keepsPluginPage(_ navigation: LoomNavigationHost) -> Bool {
        PluginMount.binding(navigation.controller)?.page?.keepsInNavigation == true
    }

    static func closeDock(_ context: AccountContext) {
        existing(context)?.interface.panels.closeDocked()
    }

    static func retargetDock(_ context: AccountContext, peer: PeerId) -> Bool {
        existing(context)?.interface.panels.retargetDocked(.sidePanel(pluginPeer(peer))) ?? false
    }

    static func pluginPeer(_ id: PeerId) -> LoomPluginPeer {
        LoomPluginPeer(namespace: id.namespace._internalGetInt32Value(), id: id.id._internalGetInt64Value())
    }

    static func pluginChatKind(_ peer: Peer?) -> LoomPluginChatKind? {
        switch peer {
        case let user as TelegramUser:
            return user.botInfo != nil ? .bots : .users
        case is TelegramGroup:
            return .groups
        case let channel as TelegramChannel:
            if case .group = channel.info {
                return .groups
            }
            return .channels
        default:
            return nil
        }
    }

    static func pluginMessage(_ id: MessageId) -> LoomPluginMessage {
        LoomPluginMessage(peer: pluginPeer(id.peerId), namespace: id.namespace, id: id.id)
    }
}

private final class TelegramLoomDevelopmentHost: LoomDeveloperRunHost {
    private weak var context: (any AccountContextProtocol)?

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    private var account: (registry: LoomPluginRegistry, interface: LoomPluginInterface)? {
        context.flatMap(TelegramLoomPlugins.developmentAccount)
    }

    var registry: LoomPluginRegistry? { account?.registry }

    func install(_ plan: LoomPluginInstall, access: LoomDeveloperAccess, attribution: String, completion: @escaping (Result<Set<String>, Error>) -> Void) {
        func installWith(_ interface: LoomPluginInterface?) {
            guard let interface else { return completion(.failure(LoomPluginError.unavailable("Plugins are unavailable right now"))) }
            if plan.previous?.origin != nil || access == .user {
                interface.reviewDevelopment(plan, attribution: attribution, completion: completion)
            } else {
                interface.installDevelopment(plan, completion: completion)
            }
        }
        if let interface = account?.interface {
            installWith(interface)
        } else if let context {
            TelegramLoomPlugins.loadDevelopmentAccount(context) { [weak self] in installWith(self == nil ? nil : $0) }
        } else {
            installWith(nil)
        }
    }

    func open(_ pluginID: String) -> [String] {
        account?.interface.openDevelopmentEntries(of: pluginID) ?? []
    }

    func close(_ pluginID: String) {
        account?.interface.closeDevelopmentEntries(of: pluginID)
    }
}

private final class TelegramLoomPluginAccount: LoomPluginHostImageProvider {
    weak var context: AccountContext?
    let runtime: LoomPluginRuntime
    let interface: LoomPluginInterface
    let themeProvider: () -> LoomTheme
    let studio: AssistantStudio
    private let presenter: TelegramStudioPresenter
    private let visibility: HiddenChatsContext
    private let privacyDisposable = MetaDisposable()
    private let passcodeDisposable = MetaDisposable()
    private let themeDisposable = MetaDisposable()
    private let languageDisposable = MetaDisposable()
    private let messagesDisposable = MetaDisposable()
    private let callsDisposable = MetaDisposable()
    private var observingMessages = false
    private var observingCalls = false
    private var passcodeLocked: Bool?
    private weak var settingsScreen: LoomScreenController?
    private var settingsRequested = false
    private var observers: [NSObjectProtocol] = []
    private var recentMessages: [MessageId] = []

    init(application: AuthorizedApplicationContext, root: URL, passcode: Signal<Bool, NoError>,
         preparedRegistry: LoomPluginRegistry.Prepared, placements: [String: LoomPluginPanelPlacement],
         preparedStudio: AssistantStudio.Prepared) throws {
        let context = application.context
        self.context = context
        let visibility = HiddenChatsContext.context(for: context.account)
        self.visibility = visibility
        let postbox = context.account.postbox
        let publisherKey = (Bundle.main.object(forInfoDictionaryKey: "LoomPluginPublisherKey") as? String)
            .flatMap { Data(base64Encoded: $0) }
        let trust: LoomPluginInstallTrust?
        if #available(macOS 10.15, *) { trust = LoomPluginInstallTrust(publisherKey: publisherKey) }
        else { trust = nil }
        let repository = (Bundle.main.object(forInfoDictionaryKey: "LoomPluginRepositoryURL") as? String)
            .flatMap { URL(string: $0) }
            .flatMap { url in trust.flatMap { LoomPluginRepository(baseURL: url, trust: $0) } }
        let registry = try LoomPluginRegistry(root: root, store: { [weak context] in
            context?.loomStore ?? LoomStorePostbox.makeStore(postbox: postbox)
        }, verifier: trust?.verifier, requireTrustedInstall: true, prepared: preparedRegistry,
           previousRunCrashed: AppDelegate.previousRunCrashed)
        let themeProvider = { [weak context] in context?.loomUI.refreshTheme().theme ?? .light }
        self.themeProvider = themeProvider
        runtime = LoomPluginRuntime(registry: registry, backend: { [weak context] in
            guard let context else { return nil }
            return context.loomTelegramReadBackend(visibility: visibility.visibility)
        }, writeBackend: { [weak context] in
            guard let context else { return nil }
            return LoomTelegramEngineWriteBackend(engine: context.engine)
        }, isPeerVisible: { peer in
            guard let id = TelegramReadPeerID(peer.id), visibility.isLoaded, !visibility.current.isPrivate,
                  id.namespace != Namespaces.Peer.SecretChat._internalGetInt32Value() else { return false }
            let peerId = PeerId(namespace: ._internalFromInt32Value(id.namespace), id: ._internalFromInt64Value(id.id))
            return visibility.current.isVisible(peerId)
        })
        runtime.appLibraries = { telegramLoomLibraries }
        runtime.composerBackend = { [weak context] in
            context.map { LoomTelegramComposerBackend(engine: $0.engine) }
        }
        runtime.botTransport = LoomPluginBotHTTP(initData: { [weak context] bot, complete in
            guard let context else {
                complete(nil)
                return {}
            }
            let engine = context.engine
            let signal = pluginBotID(bot.username, context: context)
                |> mapToSignalPromotingError { id -> Signal<RequestWebViewResult, RequestWebViewError> in
                    guard let id else { return .fail(.generic) }
                    return engine.messages.requestWebView(peerId: id, botId: id, url: bot.origin + "/", payload: nil, themeParams: nil, fromMenu: true, replyToMessageId: nil, threadId: nil)
                }
                |> deliverOnMainQueue
            let disposable = signal.start(next: { result in
                complete(LoomPluginBot.initData(fromWebAppURL: result.url))
            }, error: { _ in
                complete(nil)
            }, completed: {
                complete(nil)
            })
            return { disposable.dispose() }
        })
        interface = LoomPluginInterface(runtime: runtime, parent: context.window, placementFile: root.appendingPathComponent("panels.json"),
                                        theme: themeProvider, trust: trust, repository: repository, localize: _NSLocalizedString,
                                        locale: { Locale(identifier: appCurrentLanguage.primaryLanguage.languageCode) }, placements: placements, dock: { [weak application] content, peer in
            application?.setLoomPluginDock(content, peer: peer) ?? false
        })
        interface.settingsMedia = context.loomMedia
        interface.overlays.visibleTargets = { TelegramLoomPlugins.visibleOverlayTargets() }
        let pluginRuntime = runtime
        let pluginInterface = interface
        let presenter = TelegramStudioPresenter(runtime: pluginRuntime, interface: pluginInterface)
        presenter.askInChat = { [weak context] title, text, action, answer in
            guard let context, AppActions.isRegistered(.localAgentConfirm) else {
                answer(nil)
                return
            }
            let confirmation = LocalAgentConfirmation(title: title, text: text, actionTitle: action)
            AppActions.perform(.localAgentConfirm, context, (confirmation, { outcome in
                answer(outcome == .approved)
            }))
        }
        self.presenter = presenter
        var studioEnvironment = AssistantStudioEnvironment(
            root: TelegramLoomPlugins.studioRoot(root),
            renderDirectory: TelegramLoomPlugins.studioRoot(root).appendingPathComponent("renders", isDirectory: true),
            registry: { [weak registry] in registry }, runtime: { [weak pluginRuntime] in pluginRuntime },
            presenter: presenter)
        studioEnvironment.attribution = L.plugins.studioOrigin
        studioEnvironment.localize = _NSLocalizedString
        studioEnvironment.isDraftAvailable = { [weak pluginRuntime] in pluginRuntime?.available == true }
        studioEnvironment.screenChangesAvailable = { LoomAgentScreens.tools != nil }
        studioEnvironment.compileReportingWarnings = LoomPluginPackage.compileIsolatedReportingWarnings
        let studio = AssistantStudio(environment: studioEnvironment, prepared: preparedStudio)
        self.studio = studio
        pluginInterface.origin = { [weak studio] in studio?.origin(of: $0) }
        presenter.didInstall = { [weak self] manifest in
            guard let self, let context = self.context, self.runtime.available else { return }
            LoomAppUI.toast(L.plugins.studioInstalled(manifest.name), button: L.plugins.showInSettings, for: context.window, callback: { [weak self] _ in
                guard let self, self.runtime.available, self.runtime.registry.record(manifest.id) != nil else { return }
                self.interface.handleSettingsAction("details", args: [.string(manifest.id)])
                self.showSettings()
            })
        }
        pluginInterface.undo = { [weak studio] in studio?.undo($0) }
        pluginInterface.editInDeveloper = { [weak self] id in self?.editInDeveloper(id, completion: nil) }
        pluginInterface.showChanges = { [weak self] id in self?.showEditedCopyChanges(id) }
        pluginInterface.editedCopyRemoved = { folder in
            _ = try? LoomDeveloperProjects(root: LoomDeveloperHooks.root()).delete(folder.standardizedFileURL.path)
        }
        studio.environment.editInstalled = { [weak self] id, completion in
            guard let self else {
                completion(.failure(LoomPluginError.unavailable("Plugins are unavailable right now")))
                return
            }
            self.editInDeveloper(id, completion: completion)
        }
        runtime.showNotification = { [weak context] title, text in
            guard let context else { return }
            guard Platform.current.notifications.isSupported, !Platform.current.application.isActive else {
                LoomAppUI.toast(text, title: title, for: context.window)
                return
            }
            Platform.current.notifications.post(PlatformNotificationRequest(identifier: "loom.plugin." + UUID().uuidString, title: title, body: text), completion: nil)
        }
        runtime.hostImageProvider = self
        runtime.openChatAction = { [weak context, weak pluginRuntime] peer, message in
            guard let context, let pluginRuntime, pluginRuntime.available, pluginRuntime.isPeerVisible(peer),
                  let parsed = TelegramReadPeerID(peer.id) else { return false }
            let peerId = PeerId(namespace: ._internalFromInt32Value(parsed.namespace), id: ._internalFromInt64Value(parsed.id))
            let navigation = context.bindings.rootNavigation()
            let above = TelegramLoomPlugins.keepsPluginPage(navigation)
            if let message, let parsedMsg = TelegramReadMessageID(message.id) {
                let messageId = MessageId(peerId: peerId, namespace: parsedMsg.namespace, id: parsedMsg.id)
                if let chat = ChatController.binding(navigation.controller), chat.chatLocation.peerId == peerId, chat.mode == .history {
                    chat.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterEmpty)
                } else {
                    navigateToChat(navigation: navigation, context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId, string: nil), additional: above)
                }
            } else {
                navigateToChat(navigation: navigation, context: context, chatLocation: .peer(peerId), additional: above)
            }
            Platform.current.application.activate(ignoringOtherApps: true)
            context.window.makeKeyAndOrderFront(nil)
            return true
        }
        runtime.telegramLinkAllowed = { url in
            let link = url.absoluteString
            return LocalAgentActionDispatcher.appLinkProblem(link) == nil && LocalAgentActionDispatcher.chatAppLinkProblem(link) == nil
        }
        runtime.openApprovedURL = { [weak context, weak pluginRuntime] url, call in
            guard LoomPluginRuntime.isTelegramLink(url) else {
                call.reply(.bool(Platform.current.workspace.open(url)))
                return
            }
            guard let context, pluginRuntime?.available == true, pluginRuntime?.telegramLinkAllowed?(url) == true else {
                call.reply(.bool(false))
                return
            }
            let inapp = inApp(for: url.absoluteString as NSString, context: context, openInfo: { [weak context, weak pluginRuntime] peerId, _, postId, action in
                guard let context, let pluginRuntime, pluginRuntime.available,
                      let peer = LoomPluginPeer(telegramReadPeerKey(peerId)), pluginRuntime.isPeerVisible(peer) else { return }
                openChatWithLockdown(context, peerId: peerId, focusTarget: .init(messageId: postId), initialAction: action)
            })
            switch inapp {
            case .nothing:
                call.reply(.bool(false))
            case .external:
                call.reply(.bool(url.scheme?.lowercased() != "tg" && Platform.current.workspace.open(url)))
            default:
                execute(inapp: inapp)
                Platform.current.application.activate(ignoringOtherApps: true)
                context.window.makeKeyAndOrderFront(nil)
                call.reply(.bool(true))
            }
        }
        runtime.paymentBackend = TelegramLoomPluginPayments(context: context, runtime: pluginRuntime)
        runtime.shareAction = { [weak context, weak pluginRuntime] _, request, completion in
            guard let context, pluginRuntime?.available == true else {
                completion(false)
                return
            }
            LoomShareObject.preselection(context, request: request) { [weak context, weak pluginRuntime] selected in
                guard let context, pluginRuntime?.available == true,
                      let modal = LoomScreens.modal("share.modal", context: context, native: ["share": LoomShareObject(context, request: request, selected: selected), "completion": completion]) else {
                    completion(false)
                    return
                }
                Platform.current.application.activate(ignoringOtherApps: true)
                LoomScreens.present(modal, for: context.window)
            }
        }
        interface.pushPage = { [weak context] page in
            guard let context, let screen = PluginMount.make(context, page: page) else { return false }
            context.bindings.rootNavigation().push(screen)
            return true
        }
        interface.showDetails = { [weak self] id in
            self?.showPluginDetailsModal(id, source: nil)
        }
        interface.presentModal = { [weak context, weak pluginInterface] request, event, closed in
            guard let context, let pluginInterface, let modal = LoomScreens.make(
                .bundled(id: request.id, bundle: LoomPluginInterface.settingsBundle), environment: context.loomUI, account: context,
                state: request.state, media: request.media, images: pluginInterface.settingsImages, onClose: closed
            ) as? LoomScreenModal else { return nil }
            modal.screen.onEvent = event
            _ = LoomModalMorphContext.withSource(request.source ?? LoomModalMorphContext.current) {
                LoomScreens.present(modal, for: context.window)
            }
            guard let view = modal.screen.loomView else {
                modal.close()
                return nil
            }
            return LoomPluginModalPresentation(view: view, close: { [weak modal] in modal?.close() })
        }
        interface.showToast = { [weak context] text in
            guard let context else { return }
            LoomAppUI.toast(text, for: context.window)
        }
        let openAppUpdate: () -> Void = {
            #if APP_STORE
            if let url = URL(string: "macappstore://apps.apple.com/app/id747648890") { _ = Platform.current.workspace.open(url) }
            #else
            (Platform.current.application.delegate as? AppDelegate)?.checkForUpdates("")
            #endif
        }
        interface.openAppUpdate = openAppUpdate
        interface.confirmAppUpdate = { [weak context] heading, detail in
            guard let context else { return }
            LoomAppUI.ask(detail, title: heading, ok: L.plugins.updateTelegramButton, for: context.window) { answer in
                if answer.ok { openAppUpdate() }
            }
        }
        interface.selectTab = { [weak application] item in
            application?.selectLoomPluginTab(item) ?? false
        }
        interface.didChange = { [weak self, weak application] in
            TelegramLoomPlugins.refreshHooks()
            self?.refreshMessages()
            application?.refreshLoomPluginSurfaces()
        }
        runtime.setAvailable(false)
        privacyDisposable.set((visibility.visibility |> deliverOnMainQueue).start(next: { [weak self, weak application] current in
            self?.updateAvailability()
            self?.runtime.privacyDidChange(visibility: TelegramReadVisibility(
                hiddenPeerIds: Set(current.hiddenPeerIds.map(telegramReadPeerKey)), isPrivate: current.isPrivate
            ))
            application?.refreshLoomPluginSurfaces()
        }))
        passcodeDisposable.set((passcode |> deliverOnMainQueue).start(next: { [weak self] locked in
            self?.passcodeLocked = locked
            self?.updateAvailability()
        }))
        themeDisposable.set(themeSignal.start(next: { [weak self, weak application] _ in
            self?.interface.updateTheme()
            application?.refreshLoomPluginSurfaces()
        }))
        languageDisposable.set(languageSignal.start(next: { [weak application] _ in
            application?.refreshLoomPluginSurfaces()
        }))
        let notifications = NotificationCenter.default
        observers = [LockdownMode.changed, Platform.current.application.notification(.didHide), Platform.current.application.notification(.didUnhide)].map { name in
            notifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.updateAvailability() }
        }
        updateAvailability()
        interface.startUpdates()
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        privacyDisposable.dispose()
        passcodeDisposable.dispose()
        themeDisposable.dispose()
        languageDisposable.dispose()
        messagesDisposable.dispose()
        callsDisposable.dispose()
    }

    func loadHostImage(_ handle: LoomPluginImageHandle, maxPixelSize: Int,
                       completion: @escaping (CGImage?) -> Void) -> LoomImageRequest? {
        guard let context else { completion(nil); return nil }
        let account = context.account
        let signal: Signal<CGImage?, NoError>
        switch handle {
        case let .avatar(peer):
            guard let pluginPeer = LoomPluginPeer(peer.string), runtime.isPeerVisible(pluginPeer) else {
                completion(nil)
                return nil
            }
            let peerId = PeerId(namespace: ._internalFromInt32Value(peer.namespace), id: ._internalFromInt64Value(peer.id))
            signal = account.postbox.transaction { $0.getPeer(peerId) }
                |> mapToSignal { peer -> Signal<CGImage?, NoError> in
                    guard let peer else { return .single(nil) }
                    let size = CGSize(width: maxPixelSize, height: maxPixelSize)
                    return peerAvatarImage(account: account,
                                           photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil),
                                           displayDimensions: size, scale: 1, font: .systemFont(ofSize: size.height / 3), genCap: false)
                        |> map { $0.0 }
                        |> filter { $0 != nil }
                        |> take(1)
                }
        case let .photo(message):
            guard let pluginPeer = LoomPluginPeer(message.peer.string), runtime.isPeerVisible(pluginPeer) else {
                completion(nil)
                return nil
            }
            let peerId = PeerId(namespace: ._internalFromInt32Value(message.peer.namespace), id: ._internalFromInt64Value(message.peer.id))
            let messageId = MessageId(peerId: peerId, namespace: message.namespace, id: message.id)
            signal = account.postbox.transaction { $0.getMessage(messageId) }
                |> mapToSignal { message -> Signal<CGImage?, NoError> in
                    guard let message, !message.containsSecretMedia, !message.isCopyProtected(),
                          let photo = message.media.first(where: { $0 is TelegramMediaImage }) as? TelegramMediaImage,
                          let representation = photo.representations.first else { return .single(nil) }
                    return Self.cachedThumbnail(account, resource: representation.resource, maxPixelSize: maxPixelSize)
                }
        case let .giftSticker(id):
            signal = context.engine.payments.cachedStarGifts()
                |> take(1)
                |> mapToSignal { gifts -> Signal<CGImage?, NoError> in
                    let representation = gifts?.lazy.compactMap { gift -> TelegramMediaImageRepresentation? in
                        guard case let .generic(gift) = gift, gift.id == id else { return nil }
                        return gift.file.previewRepresentations.first
                    }.first
                    guard let representation else { return .single(nil) }
                    return Self.cachedThumbnail(account, resource: representation.resource, maxPixelSize: maxPixelSize)
                }
        }
        let disposable = (signal |> deliverOnMainQueue).start(next: completion)
        return LoomImageRequest { disposable.dispose() }
    }

    private static func cachedThumbnail(_ account: Account, resource: MediaResource, maxPixelSize: Int) -> Signal<CGImage?, NoError> {
        account.postbox.mediaBox.resourceData(resource)
            |> take(1)
            |> mapToSignal { data -> Signal<CGImage?, NoError> in
                let limit: Int64 = 8 * 1024 * 1024
                guard data.complete, (1...limit).contains(data.size), let reader = data.reader(),
                      (1...limit).contains(reader.contentSize), let bytes = reader.readAll() else { return .single(nil) }
                return Signal { subscriber in
                    let options = ImageDecodeOptions(maxPixelSize: min(LoomPluginLimits.hostImagePixelDimension, maxPixelSize))
                    let task = ImageDecodeClient.shared.decodeWithRetry(bytes, options: options) { result in
                        subscriber.putNext(result?.image)
                        subscriber.putCompletion()
                    }
                    return ActionDisposable { task.cancel() }
                }
            }
    }

    func editInDeveloper(_ id: String, completion: ((Result<LoomDeveloperProject, Error>) -> Void)?) {
        guard let context, runtime.available else {
            completion?(.failure(LoomPluginError.unavailable("Plugins are unavailable right now")))
            return
        }
        let projects = LoomDeveloperProjects(root: LoomDeveloperHooks.root())
        guard interface.copyingPlugins.insert(id).inserted else {
            completion?(.failure(LoomPluginError.unavailable("Plugins are unavailable right now")))
            return
        }
        LoomDeveloperEditedCopy.open(id, registry: runtime.registry, projects: projects) { [weak self, weak context] result in
            guard let self else { return }
            self.interface.copyingPlugins.remove(id)
            guard let context else { return }
            switch result {
            case let .success(.created(project)), let .success(.existing(project)):
                LoomDeveloperWindow.openProject(context: context, folder: project.folder)
                completion?(.success(project))
            case let .failure(error):
                if let completion {
                    completion(.failure(error))
                } else {
                    LoomAppUI.toast(L.plugins.editFailed((error as? LocalizedError)?.errorDescription ?? "\(error)"), for: context.window)
                }
            }
        }
    }

    func showEditedCopyChanges(_ id: String) {
        guard runtime.available, let record = runtime.registry.record(id), let origin = record.origin,
              let update = origin.update, let folder = record.developmentFolder else { return }
        runtime.registry.keptSources(id) { [weak context] result in
            guard let context else { return }
            switch result {
            case let .success(sources):
                let publisherTitle = L.loomDeveloper.editedCopyPublisherChanges(origin.version.description, update.version.description)
                let editsTitle = L.loomDeveloper.editedCopyYourEdits(origin.version.description)
                DispatchQueue.global(qos: .userInitiated).async { [weak context] in
                    let copy = (try? LoomDeveloperProjects(root: LoomDeveloperHooks.root()).files(folder.standardizedFileURL.path)) ?? [:]
                    let text = [
                        publisherTitle,
                        LoomPluginSourceDiff.unified(from: sources.original, to: sources.update),
                        "",
                        editsTitle,
                        LoomPluginSourceDiff.unified(from: sources.original, to: copy),
                    ].joined(separator: "\n")
                    DispatchQueue.main.async { [weak context] in
                        guard let context else { return }
                        LoomDeveloperWindow.showChanges(context: context, folder: folder, title: record.manifest.name + " " + update.version.description, text: text)
                    }
                }
            case let .failure(error):
                LoomAppUI.toast(L.plugins.editFailed((error as? LocalizedError)?.errorDescription ?? "\(error)"), for: context.window)
            }
        }
    }

    func showSettings() {
        if runtime.available, let context {
            let navigation = context.bindings.rootNavigation()
            if let settingsScreen, let index = navigation.stack.firstIndex(of: settingsScreen) {
                if navigation.controller !== settingsScreen { navigation.to(index: index) }
                return
            }
            guard let screen = SettingsPluginHooks.controller(
                context: context, bundle: LoomPluginInterface.settingsBundle,
                state: interface.settingsState(), images: interface.settingsImages,
                onClose: { [weak interface] in interface?.closeSettings() }
            ) else { return }
            screen.onEvent = { [weak self, weak interface, weak screen] action, args in
                let source = LoomPluginInterface.morphSource(of: screen?.loomView)
                    ?? (action == "add" ? { [weak screen] in screen?.navigationBarSurface?.interactionView(id: "navigation.action.0") ?? screen?.navigationBarSurface } : nil)
                if action == "details", let id = args.first?.asString, !id.isEmpty {
                    self?.showPluginDetailsModal(id, source: source)
                } else {
                    interface?.handleSettingsAction(action, args: args, source: source)
                }
            }
            interface.settingsChanged = { [weak self, weak screen] state in
                for (name, value) in state { screen?.set(name, value) }
                screen?.handle("sync")
                self?.updateDetails(state)
            }
            settingsScreen = screen
            navigation.push(screen)
        } else if passcodeLocked != true, !LockdownMode.isEnabled, !visibility.current.isPrivate {
            settingsRequested = true
        }
    }

    private weak var detailsScreen: LoomScreenController?
    private var detailsID: String?

    private func updateDetails(_ state: [String: Value]) {
        guard let details = detailsScreen else { return }
        for (name, value) in state { details.set(name, value) }
        guard let id = detailsID, runtime.registry.record(id) == nil else { return }
        detailsID = nil
        details.hostModal?.close()
    }

    private func showPluginDetailsModal(_ id: String, source: (() -> NSView?)?) {
        guard runtime.available, let context else { return }
        if let detailsScreen, detailsScreen.hostModal != nil { return }
        interface.handleSettingsAction("details", args: [.string(id)])
        guard let modal = LoomScreens.make(
            .bundled(id: "plugin.details", bundle: LoomPluginInterface.settingsBundle), environment: context.loomUI, account: context,
            state: interface.settingsState(), images: interface.settingsImages,
            meta: ["presentation": .string("modal"), "width": .double(420), "height": .double(560), "closeButton": .bool(true)],
            onClose: { [weak self] in
                guard let self else { return }
                self.detailsID = nil
                self.interface.handleSettingsAction("details", args: [.string("")])
                if self.settingsScreen == nil { self.interface.settingsChanged = nil }
            }
        ) as? LoomScreenModal else { return }
        modal.screen.onEvent = { [weak interface, weak modal] action, args in
            interface?.handleSettingsAction(action, args: args, source: LoomPluginInterface.morphSource(of: modal?.screen.loomView))
        }
        if interface.settingsChanged == nil {
            interface.settingsChanged = { [weak self] state in self?.updateDetails(state) }
        }
        detailsScreen = modal.screen
        detailsID = id
        _ = LoomModalMorphContext.withSource(source ?? LoomModalMorphContext.current) {
            LoomScreens.present(modal, for: context.window)
        }
    }

    func shutdown() {
        #if DEBUG
        developmentFolderWatch?.stop()
        developmentFolderWatch = nil
        #endif
        runtime.setAvailable(false)
        interface.dismiss()
    }

    #if DEBUG
    private var developmentFolderWatch: LoomDeveloperFolderWatch?

    func watchDevelopmentFolder() {
        let environment = ProcessInfo.processInfo.environment
        guard developmentFolderWatch == nil, let context, let path = environment["TG_PLUGIN_DEV_FOLDER"], !path.isEmpty else { return }
        let watch = LoomDeveloperFolderWatch(folder: URL(fileURLWithPath: path, isDirectory: true),
                                             access: environment["TG_PLUGIN_DEV_ACCESS"] == "app" ? .app : .full,
                                             host: TelegramLoomDevelopmentHost(context: context),
                                             projects: LoomDeveloperProjects(root: LoomDeveloperHooks.root()))
        let folder = watch.folder.path
        watch.report = { text, error in
            let line = "TG_PLUGIN_DEV_FOLDER \(error ? "error" : "info") \(folder): \(text)"
            NSLog("%@", line)
            Logger.shared.log("LoomPluginDev", line)
        }
        developmentFolderWatch = watch
        watch.report("Watching with \(watch.access.rawValue) access", false)
        watch.startPolling()
    }
    #endif

    func showContextOverlay(screen: String, peer: LoomPluginPeer?, view: NSView?) {
        let target: LoomPluginOverlayTarget? = screen == "chat" ? .chat : (screen == "profile" ? .profile : nil)
        interface.overlays.showContext(target, peer: peer, in: view)
    }

    func hasSidePanel(_ peer: LoomPluginPeer) -> Bool {
        !runtime.contributions(.sidePanel(peer)).isEmpty
    }

    func toggleSidePanel(_ peer: LoomPluginPeer, anchor: NSView) {
        let context = LoomPluginContext.sidePanel(peer)
        let contributions = runtime.contributions(context)
        let rows = menuRows(contributions)
        let items = (rows.asList ?? []).compactMap { row -> LoomPluginContribution? in
            guard case let .record(fields) = row, let index = fields["id"]?.asInt, contributions.indices.contains(index) else { return nil }
            return contributions[index]
        }
        if interface.closeDockedPanel(of: items) {
            return
        }
        if items.count == 1, let item = items.first {
            interface.present(item, context: context)
            return
        }
        guard let event = Platform.current.input.nativeEvent, !items.isEmpty else { return }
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
        return menuItems(menuRows(items), items, context)
    }

    private func menuRows(_ items: [LoomPluginContribution]) -> Value {
        LoomMenuHost.rows("plugin.contributions.menu", bundle: LoomPluginInterface.settingsBundle, data: .list(items.map { .string($0.title) }), handler: "rows")
    }

    private func menuItems(_ rows: Value, _ items: [LoomPluginContribution], _ context: LoomPluginContext) -> [ContextMenuItem] {
        LoomMenuHost.items(rows) { [weak self] id in
            guard let index = id.asInt, items.indices.contains(index) else { return }
            self?.interface.present(items[index], context: context)
        }
    }

    private func updateAvailability() {
        let blocked = passcodeLocked == true || LockdownMode.isEnabled || visibility.current.isPrivate
        let available = !blocked && passcodeLocked == false && visibility.isLoaded
        runtime.setAvailable(available)
        if available { TelegramLoomPlugins.serviceAvailable() }
        runtime.setBackgroundSuspended(!available || Platform.current.application.isHidden)
        if !available { interface.dismiss() }
        if blocked { settingsRequested = false }
        if available, settingsRequested {
            settingsRequested = false
            showSettings()
        }
        refreshMessages()
    }

    private func refreshMessages() {
        refreshCalls()
        let observing = runtime.available && !Platform.current.application.isHidden &&
            runtime.registry.records.contains { $0.enabled && $0.grants.contains("messages.read") }
        guard observing != observingMessages else { return }
        observingMessages = observing
        guard observing, let context else { messagesDisposable.set(nil); return }
        let subscriptions = DisposableSet()
        subscriptions.add((context.account.stateManager.notificationMessages |> deliverOnMainQueue).start(next: { [weak self] batches in
            guard let self else { return }
            for (messages, _, _, _) in batches.prefix(16) {
                for message in messages.prefix(32) where message.flags.contains(.Incoming) && self.canDispatch(message) {
                    guard !self.recentMessages.contains(message.id) else { continue }
                    self.recentMessages.append(message.id)
                    if self.recentMessages.count > 128 { self.recentMessages.removeFirst() }
                    let peer = TelegramLoomPlugins.pluginPeer(message.id.peerId)
                    let id = TelegramLoomPlugins.pluginMessage(message.id).id
                    let mention = message.attributes.contains { $0 is ConsumablePersonalMentionMessageAttribute }
                    let reply = message.attributes.contains { $0 is ReplyMessageAttribute }
                    let hasMedia = !message.media.isEmpty
                    let timestamp = Int(message.timestamp)
                    let chatKind: String?
                    if let user = message.peers[message.id.peerId] as? TelegramUser {
                        chatKind = user.botInfo == nil ? "user" : "bot"
                    } else if let channel = message.peers[message.id.peerId] as? TelegramChannel {
                        if case .broadcast = channel.info { chatKind = "channel" } else { chatKind = "group" }
                    } else {
                        chatKind = message.peers[message.id.peerId] is TelegramGroup ? "group" : nil
                    }
                    let payload = TelegramEventRecords.newMessage(
                        timestamp: timestamp, peerId: peer.id, messageId: id, message: project(message),
                        threadId: message.threadId.map { .string(String($0)) } ?? .null,
                        isMention: mention, isReply: reply, hasMedia: hasMedia
                    )
                    self.runtime.dispatchEvent(TelegramEvent(
                        kind: .newMessage, timestamp: timestamp, peerId: TelegramReadPeerID(peer.id),
                        messageId: TelegramReadMessageID(id), payload: payload,
                        metadata: TelegramEventMetadata(isMention: mention, isReply: reply, hasMedia: hasMedia,
                                                        chatKind: chatKind, text: message.text)
                    ))
                }
            }
        }))
        subscriptions.add((context.account.stateManager.reactionNotifications |> deliverOnMainQueue).start(next: { [weak self] events in
            guard let self else { return }
            for (actor, reaction, message, time) in events.prefix(64) where self.canDispatch(message) {
                let peer = telegramReadPeerKey(message.id.peerId)
                let id = TelegramLoomPlugins.pluginMessage(message.id).id
                let timestamp = Int(time)
                guard self.runtime.isPeerVisible(TelegramLoomPlugins.pluginPeer(actor.id)) else { continue }
                let projected = project(message)
                let reactions: LoomCore.Value
                if case let .record(fields) = projected { reactions = fields["reactions"] ?? .list([]) }
                else { reactions = .list([]) }
                self.runtime.dispatchEvent(TelegramEvent(
                    kind: .reaction, timestamp: timestamp, peerId: TelegramReadPeerID(peer), messageId: TelegramReadMessageID(id),
                    payload: TelegramEventRecords.reaction(timestamp: timestamp, peerId: peer, messageId: id,
                        reactions: reactions, added: .list([project(reaction)]), actorPeerId: telegramReadPeerKey(actor.id))
                ))
            }
        }))
        subscriptions.add((context.account.stateManager.deletedMessages |> deliverOnMainQueue).start(next: { [weak self] events in
            guard let self else { return }
            let messages = events.prefix(200).compactMap { event -> MessageId? in
                guard case let .messageId(id) = event, id.namespace == Namespaces.Message.Cloud else { return nil }
                return id
            }
            let timestamp = Int(Date().timeIntervalSince1970)
            for (peerId, ids) in Dictionary(grouping: messages, by: \.peerId) {
                let peer = telegramReadPeerKey(peerId)
                self.runtime.dispatchEvent(TelegramEvent(
                    kind: .delete, timestamp: timestamp, peerId: TelegramReadPeerID(peer),
                    payload: TelegramEventRecords.delete(timestamp: timestamp, peerId: peer,
                        messageIds: ids.map { TelegramLoomPlugins.pluginMessage($0).id })
                ))
            }
        }))
        messagesDisposable.set(subscriptions)
    }

    private func refreshCalls() {
        let observing = runtime.available && !Platform.current.application.isHidden &&
            runtime.registry.records.contains { $0.enabled && $0.grants.contains("calls.read") }
        guard observing != observingCalls else { return }
        observingCalls = observing
        guard observing, let context else { callsDisposable.set(nil); return }
        var ringing = Set<UUID>()
        callsDisposable.set((context.account.callSessionManager.ringingStates() |> deliverOnMainQueue).start(next: { [weak self] states in
            guard let self else { return }
            let current = Set(states.map(\.id))
            let timestamp = Int(Date().timeIntervalSince1970)
            for call in states.prefix(16) where !ringing.contains(call.id) {
                let peer = telegramReadPeerKey(call.peerId)
                let isGroup = call.conferenceSource != nil
                self.runtime.dispatchEvent(TelegramEvent(
                    kind: .call, timestamp: timestamp, peerId: TelegramReadPeerID(peer),
                    payload: TelegramEventRecords.call(timestamp: timestamp, peerId: peer, callId: call.id.uuidString,
                        state: "ringing", isIncoming: true, isVideo: call.isVideo, isGroup: isGroup),
                    metadata: TelegramEventMetadata(callScope: isGroup ? "group" : "incoming")
                ))
            }
            ringing = current
        }))
    }

    private func canDispatch(_ message: Message) -> Bool {
        message.id.namespace == Namespaces.Message.Cloud &&
            runtime.isPeerVisible(TelegramLoomPlugins.pluginPeer(message.id.peerId)) &&
            !message.containsSecretMedia && !message.isCopyProtected()
    }
}

final class PluginMount {
    weak var screen: LoomScreenController?
    private weak var context: AccountContext?
    private weak var widgets: TelegramLoomPluginAccount?
    private let item: LoomPluginContribution?
    private var session: LoomPluginSession?
    private var widgetView: LoomView?
    private let appearance = MetaDisposable()
    private(set) var page: LoomPluginPage?
    var onEnded: (() -> Void)?

    private init(_ context: AccountContext, item: LoomPluginContribution?, page: LoomPluginPage?) {
        self.context = context
        self.item = item
        self.page = page
    }

    deinit {
        appearance.dispose()
        close()
    }

    static func binding(_ controller: LoomScreenHost?) -> PluginMount? {
        (controller as? LoomScreenController)?.hostObject("plugin.mount")
    }

    static func emptyPane(_ controller: LoomScreenHost?) -> PluginMount? {
        guard let mount = binding(controller), mount.item?.point == .emptyChat else { return nil }
        return mount
    }

    static func make(_ context: AccountContext, item: LoomPluginContribution) -> LoomScreenController? {
        make(context, item: item, widgets: nil)
    }

    fileprivate static func make(_ context: AccountContext, item: LoomPluginContribution? = nil, page: LoomPluginPage? = nil,
                                 widgets: TelegramLoomPluginAccount? = nil) -> LoomScreenController? {
        let mount = PluginMount(context, item: item, page: page)
        mount.widgets = widgets
        guard let screen = LoomScreens.make(.bundled(id: "plugin.mount", bundle: LoomPluginInterface.settingsBundle),
            environment: context.loomUI, account: context, title: item?.title ?? page?.title, state: [
                "kind": .string(item?.point.rawValue ?? "page"),
                "transient": .bool(page?.keepsInNavigation == false),
                "controlsInset": LoomSkinHost.token("windowControlsInset", screen: "plugin.mount").map(Value.int) ?? .null
            ], media: { [weak mount] element, _ in mount?.content(element) }) as? LoomScreenController else { return nil }
        _ = screen.hostObject("plugin.mount") { mount }
        mount.screen = screen
        screen.onEvent = { [weak mount] event, _ in mount?.perform(event) }
        screen.isEmbeddedPage = page?.ownsHeader != false
        screen.isBarReal = page != nil
        if let page {
            screen._frameRect = page.view.frame
            screen.trailingBarFactory = { [weak page] screen in
                guard let badge = page?.badge else { return nil }
                badge.frame.size.height = screen.barHeight
                return LoomDocumentModalView.HostedControl(view: badge)
            }
            page.onDismiss = { [weak mount] in mount?.ended() }
            page.onBack = { [weak screen] in
                guard let screen, let navigation = screen.navigationController, navigation.controller === screen else { return }
                navigation.back()
            }
        }
        return screen
    }

    func close() {
        session?.cancel()
        page?.close()
    }

    private func content(_ element: Element) -> LoomNativeControl? {
        guard element.style.image == "plugin:content" else { return nil }
        if let widgets, let item {
            if let view = widgetView { return LoomDocumentModalView.HostedControl(view: view) }
            guard let session = try? widgets.runtime.open(item, context: .widget(nil, size: item.widgetSize ?? .medium)) else { return nil }
            guard let view = session.makeView(theme: widgets.themeProvider(), frame: element.frame) else {
                session.cancel()
                return nil
            }
            self.session = session
            widgetView = view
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
        page = nil
        session = nil
        widgetView = nil
        appearance.set(nil)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.page == nil, self.session == nil else { return }
            self.screen?.handle("ended")
        }
    }

    private func perform(_ event: String) {
        guard let screen else { return }
        switch event {
        case "route":
            TelegramLoomPlugins.routeArrows(screen, window: screen.window) { [weak self] event in self?.page?.routeArrow(event) ?? false }
        case "stopRouting": TelegramLoomPlugins.stopRoutingArrows(screen, window: screen.window)
        case "clearPeer": context?.globalPeerHandler.set(.single(nil))
        case "close": close()
        case "checkStack": if screen.navigationController?.stack.firstIndex(of: screen) == nil { close() }
        case "removed": if screen.view.window == nil { close() }
        case "fallback": onEnded?()
        case "dismiss":
            guard let navigation = screen.navigationController, navigation.stack.firstIndex(of: screen) != nil else { return }
            if navigation.controller === screen { navigation.back() } else { navigation.removeImmediately(screen) }
        default: break
        }
    }
}

final class TelegramLoomPluginDockPane: LoomSplitPane {
    let splitPaneSlot: LoomSplitSlot
    private let dismiss: () -> Void

    init(_ view: NSView, dismiss: @escaping () -> Void) {
        let holder = NSView(frame: view.frame)
        view.frame = holder.bounds
        view.autoresizingMask = [.width, .height]
        holder.addSubview(view)
        splitPaneSlot = LoomSplitSlot(holder)
        self.dismiss = dismiss
    }

    func splitPaneDismissOverlay() { dismiss() }
}

private final class TelegramStudioPresenter: AssistantStudioPresenter {
    var didInstall: ((LoomPluginManifest) -> Void)?
    var askInChat: ((String, String, String, @escaping (Bool?) -> Void) -> Void)?
    private weak var runtime: LoomPluginRuntime?
    private weak var interface: LoomPluginInterface?

    init(runtime: LoomPluginRuntime, interface: LoomPluginInterface) {
        self.runtime = runtime
        self.interface = interface
    }

    func install(_ plan: LoomPluginInstall, attribution: String, completion: @escaping (Result<Set<String>, Error>) -> Void) {
        guard let interface else { completion(.failure(LoomPluginError.unavailable("Plugins are unavailable right now"))); return }
        let finished: (Result<Set<String>, Error>) -> Void = { [weak self] result in
            completion(result)
            if case .success = result { self?.didInstall?(plan.package.manifest) }
        }
        if let askInChat {
            interface.installReviewedInChat(plan, attribution: attribution, ask: askInChat, completion: finished)
        } else {
            Platform.current.application.activate(ignoringOtherApps: true)
            interface.installReviewed(plan, attribution: attribution, completion: finished)
        }
    }

    func requestGrant(plugin id: String, grant: String, completion: @escaping (Bool) -> Void) {
        guard let runtime else { completion(false); return }
        Platform.current.application.activate(ignoringOtherApps: true)
        runtime.requestGrant(id, grant: grant, completion: completion)
    }

    func confirm(title: String, text: String, action: String, completion: @escaping (Bool) -> Void) {
        guard let interface else { completion(false); return }
        Platform.current.application.activate(ignoringOtherApps: true)
        interface.confirmAction(heading: title, detail: text, primary: action, completion: completion)
    }

    func studioDidChange() {
        interface?.refresh()
        TelegramLoomPlugins.refreshHooks()
    }
}

final class LoomShareObject: ShareObject, ShareObjectPrefill {
    private let qrPath: String?
    private let link: String
    private let plugin: LoomPluginShareRequest?
    private let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 0), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])

    init(_ context: AccountContext, path: String, link: String) {
        qrPath = path
        self.link = link
        plugin = nil
        super.init(context)
    }

    init(_ context: AccountContext, request: LoomPluginShareRequest, selected: PeerId? = nil) {
        qrPath = nil
        link = ""
        plugin = request
        super.init(context, defaultSelectedIds: selected.map { [$0] } ?? [])
    }

    static func preselection(_ context: AccountContext, request: LoomPluginShareRequest, completion: @escaping (PeerId?) -> Void) {
        guard let peer = request.peer, let parsed = TelegramReadPeerID(peer.id) else {
            completion(nil)
            return
        }
        let peerId = PeerId(namespace: ._internalFromInt32Value(parsed.namespace), id: ._internalFromInt64Value(parsed.id))
        let probe = LoomShareObject(context, request: request)
        _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { found in
            guard let found, probe.possibilityPerformTo(found._asPeer()) else {
                completion(nil)
                return
            }
            completion(peerId)
        })
    }

    var initialComment: String { plugin?.caption ?? "" }
    var previewImage: CGImage? { plugin?.preview }
    override var messagesCount: Int { 1 }
    override var hasLink: Bool { !link.isEmpty }
    override func shareLink() { if hasLink { Platform.current.pasteboard.copy(link) } }

    override func possibilityPerformTo(_ peer: Peer) -> Bool {
        guard !excludePeerIds.contains(peer.id), peer.id.namespace != Namespaces.Peer.SecretChat else { return false }
        if let plugin, plugin.image == nil { return peer.canSendMessage(false) }
        return peer.canSendMessage(false, media: photo)
    }

    override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        let context = self.context
        let threadIds = self.threadIds
        let silent = withoutSound
        let atDate = scheduleDate
        let caption = comment ?? ChatTextInputState()
        let media: Signal<Media?, NoError>
        let isQR = qrPath != nil
        var path = qrPath
        if let image = plugin?.image {
            let temporary = NSTemporaryDirectory() + "tg_plugin_share_\(UUID().uuidString).png"
            guard FileManager.default.createFile(atPath: temporary, contents: image) else { return .fail(L.unscoped.unknownError) }
            path = temporary
        }
        if let path {
            media = Sender.generateMedia(for: MediaSenderContainer(path: path, isFile: false), account: context.account, isSecretRelated: false)
                |> take(1) |> map { media, _ in
                    if !isQR, media is TelegramMediaImage { try? FileManager.default.removeItem(atPath: path) }
                    return media
                }
        } else {
            guard !caption.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .fail(L.unscoped.unknownError) }
            media = .single(nil)
        }
        return media
            |> mapToSignal { media -> Signal<Never, NoError> in
                let signals = peerIds.map { peerId -> Signal<[MessageId?], NoError> in
                    let threadId = threadIds[peerId] ?? threadId
                    let stars = sendPaidMessageStars[peerId]
                    return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> mapToSignal { peer -> Signal<[MessageId?], NoError> in
                        let replyId = makeThreadReplySubject(peerId: peerId, threadId: threadId, isMonoforum: peer?._asPeer().isMonoForum ?? false)
                        func sendText() -> Signal<[MessageId?], NoError> {
                            Sender.enqueue(input: caption, context: context, peerId: peerId, replyId: replyId, threadId: threadId, silent: silent, atDate: atDate, sendPaidMessageStars: stars)
                        }
                        guard let media else { return sendText() }
                        let send = Sender.enqueue(media: [media], caption: isQR ? ChatTextInputState() : caption, context: context, peerId: peerId, replyId: replyId, threadId: threadId, silent: silent, atDate: atDate, sendPaidMessageStars: stars)
                        return isQR && !caption.inputText.isEmpty ? (sendText() |> then(send)) : send
                    }
                }
                return combineLatest(signals) |> ignoreValues
            }
            |> castError(String.self)
    }
}

private func pluginBotID(_ username: String, context: AccountContext) -> Signal<PeerId?, NoError> {
    namedPeer(username, context: context) |> take(1) |> map { peer in
        guard case let .user(user)? = peer, user.botInfo != nil else { return nil }
        return user.id
    }
}

private final class TelegramLoomPluginPayments: LoomPluginPaymentBackend {
    private weak var context: AccountContext?
    private weak var runtime: LoomPluginRuntime?
    private var prepared: (slug: String, invoice: TelegramMediaInvoice)?

    init(context: AccountContext, runtime: LoomPluginRuntime) {
        self.context = context
        self.runtime = runtime
    }

    func invoice(slug: String, complete: @escaping (LoomPluginInvoice?) -> Void) -> () -> Void {
        prepared = nil
        guard let context else {
            complete(nil)
            return {}
        }
        let payments = context.engine.payments
        let lookup = combineLatest(payments.fetchBotPaymentForm(source: .slug(slug), themeParams: nil), payments.fetchBotPaymentInvoice(source: .slug(slug)))
            |> take(1)
            |> deliverOnMainQueue
        var answered = false
        let answer: (LoomPluginInvoice?) -> Void = { value in
            guard !answered else { return }
            answered = true
            complete(value)
        }
        let disposable = withLoomSpinner(lookup, progress: LoomSpinnerBinding.current, window: context.window, delay: LoomSpinnerBinding.control, cancellable: false).start(next: { [weak self] form, media in
            guard let bot = form.paymentBotId, bot.namespace == Namespaces.Peer.CloudUser, media.currency == form.invoice.currency else {
                answer(nil)
                return
            }
            self?.prepared = (slug, media)
            let terms = form.invoice
            answer(LoomPluginInvoice(botID: bot.id._internalGetInt64Value(), currency: terms.currency,
                                     amount: terms.prices.reduce(0) { $0 + $1.amount },
                                     recurring: terms.subscriptionPeriod != nil || media.subscriptionPeriod != nil || terms.termsInfo?.isRecurrent == true))
        }, error: { _ in
            answer(nil)
        }, completed: {
            answer(nil)
        })
        return { disposable.dispose() }
    }

    func botID(username: String, complete: @escaping (Int64?) -> Void) -> () -> Void {
        guard let context else {
            complete(nil)
            return {}
        }
        let signal = pluginBotID(username, context: context) |> then(.single(nil)) |> take(1) |> deliverOnMainQueue
        let disposable = signal.start(next: { complete($0?.id._internalGetInt64Value()) })
        return { disposable.dispose() }
    }

    func present(_ request: LoomPluginPaymentRequest, complete: @escaping (LoomPluginPaymentStatus) -> Void) {
        let ready = prepared
        prepared = nil
        guard let context, runtime?.available == true, let ready, ready.slug == request.slug,
              ready.invoice.currency == XTR, ready.invoice.subscriptionPeriod == nil else {
            complete(.failed)
            return
        }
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
        guard let sheet else {
            deliver(.failed)
            return
        }
        let onDeinit = sheet.onDeinit
        sheet.onDeinit = {
            onDeinit?()
            DispatchQueue.main.async { deliver(.failed) }
        }
        Platform.current.application.activate(ignoringOtherApps: true)
        LoomScreens.present(sheet, for: context.window)
    }
}
