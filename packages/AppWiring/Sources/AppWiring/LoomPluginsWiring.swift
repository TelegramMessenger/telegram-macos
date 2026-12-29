import ChatCore
import ChatListUI
import Foundation
import ImageDecodeXPC
import InputDataUI
import LoomCore
import LoomPlugins
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public struct TelegramLoomPluginHost {
    let publisherKey, repositoryURL: String?
    let previousRunCrashed, loadsAtStart: Bool
    let dock: LoomPluginPanels.Dock
    let refreshHooks, refreshSurfaces: () -> Void
    let prepare: (URL) throws -> (TelegramLoomPluginAccount) -> Void

    public init(publisherKey: String?, repositoryURL: String?, previousRunCrashed: Bool = true, loadsAtStart: Bool = false, dock: @escaping LoomPluginPanels.Dock = { _, _ in false },
                refreshHooks: @escaping () -> Void = {}, refreshSurfaces: @escaping () -> Void = {}, prepare: @escaping (URL) throws -> (TelegramLoomPluginAccount) -> Void = { _ in { _ in } }) {
        (self.publisherKey, self.repositoryURL, self.previousRunCrashed, self.loadsAtStart) = (publisherKey, repositoryURL, previousRunCrashed, loadsAtStart)
        (self.dock, self.refreshHooks, self.refreshSurfaces, self.prepare) = (dock, refreshHooks, refreshSurfaces, prepare)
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

    public static func activate(_ context: (any AppAccountContext)?, passcode: Signal<Bool, NoError>, host: TelegramLoomPluginHost) {
        self.context = nil
        passcodeSignal = nil
        resetService()
        self.context = context
        self.host = host
        guard let context else { host.refreshHooks(); return }
        installHooks()
        passcodeSignal = passcode
        host.refreshHooks()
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
        host?.refreshHooks()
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
        guard !installedHooks else { return }
        installedHooks = true
        LoomPluginArchive.installAssetService()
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
                    let (registry, placements, connect) = try prepared.get()
                    service = try TelegramLoomPluginAccount(context: context, root: root, passcode: passcodeSignal, host: host,
                                                            preparedRegistry: registry, placements: placements, connect: connect)
                } catch {
                    Logger.shared.log("LoomPlugins", "Loom plugins could not be loaded: \(error.localizedDescription)")
                }
                host.refreshHooks()
                let completions = loadCompletions
                loadCompletions.removeAll()
                for completion in completions { completion(existing(context)) }
            }
        }
    }

    public static func refreshChatHooks(_ points: Set<LoomPluginPoint>) {
        ChatPluginHooks.messageMenu = points.contains(.messageMenu) ? { context, message in
            existing(context)?.menu(.messageMenu(pluginMessage(message))) ?? []
        } : nil
        let chatMenu: ((any AccountContextProtocol, PeerId) -> [ContextMenuItem])? =
            points.isDisjoint(with: [.chatMenu, .sidePanel, .floatingPanel, .chatListBadge, .page, .modal]) ? nil : { context, peer in
                guard let service = existing(context) else { return [] }
                let peer = pluginPeer(peer)
                let menus: [LoomPluginContext] = [.chatMenu(peer), .sidePanel(peer), .floatingPanel(peer), .chatListBadge(peer), .page(peer), .modal(peer)]
                return menus.flatMap(service.menu)
            }
        ChatPluginHooks.chatMenu = chatMenu
        ChatListPluginHooks.menu = chatMenu
        ChatPluginHooks.header = points.contains(.chatHeader) ? { context, peerId, peer in
            existing(context)?.interface.header(for: pluginPeer(peerId), kind: pluginChatKind(peer)).map { LoomViewSlot($0) }
        } : nil
        ChatPluginHooks.hasSidePanel = points.contains(.sidePanel) ? { context, peer in
            existing(context)?.runtime.contributions(.sidePanel(pluginPeer(peer))).isEmpty == false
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
    }

    private static func pluginChatKind(_ peer: Peer?) -> LoomPluginChatKind? {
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

    public static func pluginPeer(_ id: PeerId) -> LoomPluginPeer {
        LoomPluginPeer(namespace: id.namespace._internalGetInt32Value(), id: id.id._internalGetInt64Value())
    }

    public static func pluginMessage(_ id: MessageId) -> LoomPluginMessage {
        LoomPluginMessage(peer: pluginPeer(id.peerId), namespace: id.namespace, id: id.id)
    }
}

private extension TelegramLoomPluginAccount {
    func toggleSidePanel(_ peer: LoomPluginPeer, anchor: PlatformHost) {
        let context = LoomPluginContext.sidePanel(peer)
        let contributions = runtime.contributions(context)
        let rows = menuRows(contributions)
        let items = (rows.asList ?? []).compactMap { row -> LoomPluginContribution? in
            guard case let .record(fields) = row, let index = fields["id"]?.asInt, contributions.indices.contains(index) else { return nil }
            return contributions[index]
        }
        if interface.closeDockedPanel(of: items) { return }
        if items.count == 1, let item = items.first {
            interface.present(item, context: context)
            return
        }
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
