import Foundation
import PlatformServices
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomTelegramAPI
import LoomUI

public struct LoomPluginModalRequest {
    public let id: String
    public let state: [String: Value]
    public let media: LoomNativeControlFactory?
    public let source: (() -> AnyObject?)?
}

public final class LoomPluginModalPresentation {
    public let view: LoomView
    fileprivate let dismiss: () -> Void
    fileprivate var retheme: ((LoomUIContext) -> Void)?
    fileprivate var detach: (() -> Void)?

    public init(view: LoomView, close: @escaping () -> Void) {
        self.view = view
        dismiss = close
    }
}

public final class LoomPluginInterface {
    private let runtime: LoomPluginRuntime
    private weak var parent: PlatformWindow?
    private let compile: LoomPluginPackage.Compile
    private let importModel: LoomPluginPackage.ImportModel?
    private let theme: () -> LoomTheme
    private let localize: (String) -> String
    private let locale: () -> Locale
    private let trust: LoomPluginInstallTrust?
    private let repository: LoomPluginRepository?
    public private(set) var updater: LoomPluginUpdater?
    public var confirmAppUpdate: ((_ heading: String, _ detail: String) -> Void)?
    public var openAppUpdate: (() -> Void)?
    public var settingsChanged: (([String: Value]) -> Void)?
    public static var settingsBundle: Bundle { .module }
    public lazy var settingsImages: LoomImageSource = LoomPluginSettingsImages(registry: runtime.registry)
    public var settingsMedia: LoomNativeControlFactory?
    public let panels: LoomPluginPanels
    public let overlays: LoomPluginOverlays
    public typealias PushPage = (LoomPluginPage) -> Bool
    public var pushPage: PushPage?
    public var showDetails: ((String) -> Void)?
    public typealias PresentModal = (_ request: LoomPluginModalRequest, _ event: @escaping (String, [Value]) -> Void,
                                     _ closed: @escaping () -> Void) -> LoomPluginModalPresentation?
    public var presentModal: PresentModal?
    public var showToast: ((String) -> Void)?
    public var selectTab: ((LoomPluginContribution) -> Bool)?
    var currentEvent: () -> PlatformInputEvent? = { Platform.current.input.currentEvent }
    private(set) var modal: LoomPluginModal?
    private(set) var pages: [LoomPluginPage] = []
    private var managerWindow: PlatformAuxiliaryWindow?
    private var managerView: LoomView?
    private(set) var interaction: LoomPluginModalPresentation?
    private var cancelInteraction: (() -> Void)?
    private var writeProposalId: UUID?
    private var pendingDownload: (() -> Void)?
    private var working = false { didSet { if working != oldValue { workingChanged() } } }
    private var progress: LoomPluginModalPresentation?
    private var progressDownloads = false
    private var loadGeneration = 0
    private var selectedJournal = ""
    private lazy var journalDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = SystemLanguage.formats
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        return formatter
    }()
    private let queue = DispatchQueue(label: "LoomPlugins.package", qos: .userInitiated)

    public var didChange: (() -> Void)?
    public var origin: ((String) -> String?)?
    public var undo: ((String) -> Void)?
    public var copyingPlugins: Set<String> = [] {
        didSet { if oldValue != copyingPlugins { reload() } }
    }
    public var editInDeveloper: ((String) -> Void)?
    public var showChanges: ((String) -> Void)?
    public var editedCopyRemoved: ((URL) -> Void)?
    public var peerTitle: ((LoomPluginPeer) -> String?)?

    public init(runtime: LoomPluginRuntime, parent: PlatformWindow, placementFile: URL, theme: @escaping () -> LoomTheme,
                compile: @escaping LoomPluginPackage.Compile = LoomPluginPackage.compileIsolated,
                importModel: LoomPluginPackage.ImportModel? = nil,
                trust: LoomPluginInstallTrust? = nil, repository: LoomPluginRepository? = nil,
                localize: @escaping (String) -> String = { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) },
                locale: @escaping () -> Locale = { .current }, placements: [String: LoomPluginPanelPlacement]? = nil,
                dock: @escaping LoomPluginPanels.Dock) {
        self.runtime = runtime; self.parent = parent; self.theme = theme; self.compile = compile
        self.importModel = importModel; self.trust = trust; self.repository = repository
        self.localize = localize; self.locale = locale
        runtime.appLocale = locale
        panels = LoomPluginPanels(parent: parent, persistence: placementFile, theme: theme, localize: localize, placements: placements, dock: dock)
        overlays = LoomPluginOverlays(runtime: runtime, theme: theme, locale: locale)
        runtime.inputCaptureHint = localize("Plugins.PressEscToExit")
        runtime.showPanel = { [weak self] item, context in self?.present(item, context: context) }
        runtime.panelWindowAction = { [weak self] session, action, args in
            self?.panels.windowAction(for: session, action: action, arguments: args)
        }
        runtime.panelWindowState = { [weak self] session in
            self?.panels.windowState(for: session) ?? .null
        }
        runtime.showSurface = { [weak self] item, context, gesture in self?.presentSurface(item, context: context, gesture: gesture) }
        runtime.requestPermission = { [weak self] plugin, grant, completion in
            guard let self, let permission = plugin.manifest.permissions.first(where: { $0.id == grant }) else { completion(false); return }
            let reason = self.runtime.registry.permissionReasons(plugin.manifest.id, locale: self.locale())[grant] ?? permission.reason
            self.confirm(heading: self.format("AllowPermission", plugin.manifest.name), detail: self.localize("Plugins.PermissionRequested"),
                         grant: (grant, self.format("PublisherReason", plugin.manifest.author, reason)),
                         primary: self.localize("Plugins.Save"), requiresDirectInput: true, bot: plugin.manifest.bot, complete: completion)
        }
        runtime.confirmWrite = { [weak self] proposal, authority, done in
            guard let self else { done(nil); return }
            self.presentWriteConfirmation(proposal, authority: authority, done: done)
        }
        runtime.cancelWriteConfirmation = { [weak self] id in
            if let self, self.writeProposalId == id { self.cancelInteraction?() }
        }
        runtime.confirmAction = { [weak self] plugin, title, message, button, _, completion in
            guard let self else { completion(false); return }
            self.confirm(heading: "\(plugin.manifest.name): \(title)", detail: message,
                         primary: button, requiresDirectInput: true, complete: completion)
        }
        runtime.confirmLocalWrite = { [weak self] plugin, fields, completion in
            guard let self else { completion(false); return }
            self.presentMutationConfirmation(plugin: plugin.manifest.name, title: self.localize("Plugins.ReviewChanges"), primary: self.localize("Plugins.ApplyChanges"), fields: fields, done: completion)
        }
        runtime.confirmLocalWriteWithReview = { [weak self] plugin, fields, review, completion in
            guard let self else { completion(false); return }
            self.presentMutationConfirmation(
                plugin: plugin.manifest.name,
                title: review?.title ?? self.localize("Plugins.ReviewChanges"),
                primary: review?.action ?? self.localize("Plugins.ApplyChanges"),
                fields: fields,
                preview: review?.preview,
                done: completion
            )
        }
        runtime.openURLAction = { [weak self] plugin, url, completion in
            guard let self else { completion(false); return }
            let fields = [TelegramWritePreviewField(label: self.localize("Plugins.Field.Host"), value: url.host ?? url.scheme ?? ""),
                          TelegramWritePreviewField(label: self.localize("Plugins.Field.URL"), value: url.absoluteString)]
            self.presentMutationConfirmation(plugin: plugin.manifest.name, title: self.localize("Plugins.OpenLink"), primary: self.localize("Plugins.OpenLink"), fields: fields, done: completion)
        }
        runtime.authorizeMuteScheduleAction = { [weak self] plugin, peers, startMinute, endMinute, completion in
            guard let self else { completion(false); return }
            let names = peers.map { peer in self.peerTitle?(peer).map { "\($0) (\(peer.id))" } ?? peer.id }.joined(separator: "\n")
            let fmt: (Int) -> String = { String(format: "%02d:%02d", $0 / 60, $0 % 60) }
            let fields = [
                TelegramWritePreviewField(label: self.localize("Plugins.Field.QuietHours"), value: "\(fmt(startMinute))–\(fmt(endMinute))"),
                TelegramWritePreviewField(label: self.localize("Plugins.Field.Chats"), value: names)
            ]
            self.presentMutationConfirmation(plugin: plugin.manifest.name, title: self.localize("Plugins.SaveQuietHoursTitle"), primary: self.localize("Plugins.SavePolicy"), fields: fields, done: completion)
        }
        runtime.didChange = { [weak self] in
            guard let self else { return }
            if !self.runtime.available { self.cancelInteraction?() }
            self.reload(); self.refreshOverlays(); self.refreshWaitingUpdates(); self.didChange?()
        }
        runtime.didInvalidate = { [weak self] id in
            if let self, self.runtime.registry.record(id) == nil { self.panels.removePlacements(plugin: id) }
        }
        if let trust {
            let catalog = repository.flatMap { LoomPluginUpdateCatalog(repository: $0, compile: compile, importModel: importModel) }
            let updater = LoomPluginUpdater(runtime: runtime, verifier: trust.verifier, compile: compile, importModel: importModel, catalog: catalog)
            updater.apply = { [weak self] plan in try self?.applyUpdate(plan) }
            updater.didChange = { [weak self] in self?.reload() }
            updater.automaticResults = { [weak self] outcomes in self?.announceUpdates(outcomes, manual: false) }
            self.updater = updater
        }
    }

    public func startUpdates() { updater?.start() }

    private func applyUpdate(_ plan: LoomPluginInstall) throws {
        let reopened = panels.openEntries(for: plan.package.manifest.id)
        try runtime.registry.install(plan, consent: [])
        reopen(reopened)
    }

    private func reopen(_ entries: [(LoomPluginContribution, LoomPluginContext)]) {
        for (item, context) in entries {
            if let updated = runtime.contributions(context).first(where: { $0.pluginID == item.pluginID && $0.entryID == item.entryID }) {
                present(updated, context: context)
            }
        }
    }

    private func announceUpdates(_ outcomes: [String: LoomPluginUpdater.Outcome], manual: Bool) {
        for (id, outcome) in outcomes.sorted(by: { $0.key < $1.key }) {
            let name = runtime.registry.record(id)?.manifest.name ?? id
            switch outcome {
            case let .updated(version): showToast?(format("UpdatedToast", name, version.description))
            case let .needsReview(version) where manual: showToast?(format("UpdateNeedsReview", version.description))
            case let .needsNewerApp(version, engine) where manual:
                askToUpdateApp(LoomPluginEngineTooOld(required: engine, engine: .current, plugin: name + " " + version.description))
            case .upToDate where manual: showToast?(format("UpToDate", name))
            case let .failed(reason) where manual: showToast?(format("UpdateCheckFailed", String(reason.prefix(400))))
            case .unavailable where manual: showToast?(localize("Plugins.Unavailable"))
            default: break
            }
        }
    }

    func appUpdateRequest(_ error: LoomPluginEngineTooOld) -> (heading: String, detail: String) {
        (error.plugin.map { format("UpdateTelegramTitle", $0) } ?? localize("Plugins.UpdateTelegramTitleAny"),
         format("UpdateTelegramDetail", error.required.description, error.engine.description))
    }

    private func askToUpdateApp(_ error: LoomPluginEngineTooOld) {
        let request = appUpdateRequest(error)
        if let confirmAppUpdate { confirmAppUpdate(request.heading, request.detail) }
        else { showToast?(request.heading + ". " + request.detail) }
    }

    private func reviewUpdate(_ id: String, updater: LoomPluginUpdater) {
        working = true
        if let manifest = runtime.registry.record(id)?.manifest {
            showProgress(name: manifest.name, publisher: format("PublisherVersion", manifest.author, manifest.version.description),
                         downloads: true, stage: "download")
        }
        let generation = loadGeneration
        reload()
        updater.reviewPackage(id) { [weak self] result in
            guard let self, self.loadGeneration == generation else { return }
            self.working = false
            if self.runtime.available { self.reviewLoadedPackage(result) } else { self.reload() }
        }
    }

    deinit {
        pendingDownload?()
        cancelInteraction?()
        managerWindow?.close()
        panels.closeAll()
        overlays.detachAll()
        closeSurfaces()
    }

    public func refreshOverlays() {
        overlays.refresh()
        if let content = parent?.contentHost { overlays.attach(.window, to: content) }
    }

    public func show() {
        guard runtime.available, let parent else { return }
        if let managerWindow {
            managerWindow.show(makingKey: true)
            reload()
            return
        }
        guard let window = panels.makeWindow(.window, CGRect(x: 0, y: 0, width: 660, height: 580), localize("Plugins.Title")) else { return }
        window.minimumContentSize = CGSize(width: 530, height: 360)
        let view = Self.view("plugin.settings", theme: theme(), state: settingsState().merging(["showHeading": .bool(true)]) { _, value in value },
                             localize: localize, images: settingsImages, media: settingsMedia)
        view.autoresizingMask = [.width, .height]
        view.onEmit = { [weak self] action, args in self?.handleSettingsAction(action, args: args) }
        window.content = view.platformHost
        window.setFrame(LoomPluginModal.centered(window.frame.size, in: parent.frame))
        managerWindow = window
        managerView = view
        reload()
        window.show(makingKey: true)
    }

    public func closeDockedPanel(of items: [LoomPluginContribution]) -> Bool {
        let keys = Set(items.map { $0.pluginID + ":" + $0.entryID })
        return panels.closeDocked { keys.contains($0.pluginID + ":" + $0.entryID) }
    }

    public func present(_ item: LoomPluginContribution, context: LoomPluginContext) {
        if item.point.requiresGesture {
            presentSurface(item, context: context, gesture: runtime.userGesture(plugin: item.pluginID))
            return
        }
        if panels.reinvokeIfOpen(item, context: context) { return }
        do {
            let session = try runtime.open(item, context: context)
            _ = try panels.open(item, session: session, docked: item.point == .sidePanel)
        } catch { report(error) }
    }

    private func waitingUpdate(_ id: String) -> Value {
        .string(runtime.available ? runtime.registry.record(id)?.availableUpdate?.version.description ?? "" : "")
    }

    private func refreshWaitingUpdates() {
        for page in pages {
            let update = waitingUpdate(page.surface.session.id)
            page.surface.floatingChrome?.setUpdate(update)
            if let badge = page.badge {
                badge.publish("update", update)
                badge.updateNow()
            }
        }
    }

    private func iconName(_ record: LoomPluginRecord) -> String {
        runtime.registry.icon(record.manifest.id, digest: record.digest) == nil ? "" : "plugin-icon:" + record.manifest.id + ":" + record.digest
    }

    private func pageBadge(_ record: LoomPluginRecord) -> LoomView {
        let id = record.manifest.id
        let badge = Self.view("plugin.pageBadge", theme: theme(), state: [
            "name": .string(record.manifest.name),
            "icon": .string(iconName(record)),
            "modified": .bool(record.origin != nil),
            "update": waitingUpdate(id)
        ], size: LoomPluginPage.badgeSize, localize: localize, images: settingsImages)
        badge.onEmit = { [weak self] action, _ in
            guard action == "details", let self, self.runtime.available, self.runtime.registry.record(id) != nil else { return }
            self.showDetails?(id)
        }
        return badge
    }

    private func surfaceRoot(_ record: LoomPluginRecord, title: String, size: CGSize, hasChrome: Bool, isModal: Bool, inset: CGFloat) -> LoomView {
        Self.view("plugin.surface", theme: theme(), state: [
            "surfaceHeight": .double(size.height),
            "hasChrome": .bool(hasChrome),
            "name": .string(record.manifest.name),
            "modified": .bool(record.origin != nil),
            "icon": .string(iconName(record)),
            "title": .string(title),
            "isModal": .bool(isModal),
            "inset": .double(Double(inset))
        ], size: size, localize: localize, images: settingsImages)
    }

    private func buildSurface(_ item: LoomPluginContribution, session: LoomPluginSession, record: LoomPluginRecord,
                              size: CGSize, chromeInset: CGFloat,
                              leading: [LoomPluginChromeControl]) -> LoomPluginSurfaceView? {
        let ownsHeader = record.manifest.extensions.first(where: { $0.id == item.entryID })?.drawsOwnHeader == true
        let hasChrome = !item.point.opensAsPage && !ownsHeader
        let root = surfaceRoot(record, title: item.title, size: size, hasChrome: hasChrome, isModal: item.point == .modal, inset: chromeInset)
        root.updateNow()
        guard let content = root.element(id: "surfaceContent"),
              let view = session.makeView(theme: theme(), locale: locale(), frame: CGRect(origin: .zero, size: root.rect(of: content).size)) else {
            session.cancel()
            return nil
        }
        let surface = LoomPluginSurfaceView(session: session, pluginView: view, root: root)
        if ownsHeader { attachFloatingChrome(to: surface, record: record, leading: leading) }
        return surface
    }

    private func trackPage(_ item: LoomPluginContribution, surface: LoomPluginSurfaceView, record: LoomPluginRecord,
                           badge: LoomView? = nil, keepsInNavigation: Bool = false) -> LoomPluginPage {
        attachComposer(to: surface, record: record)
        surface.root.autoresizingMask = [.width, .height]
        let page = LoomPluginPage(title: item.title, surface: surface, badge: badge, keepsInNavigation: keepsInNavigation)
        pages.append(page)
        surface.session.onCancel = { [weak self, weak page] in self?.closePage(page) }
        return page
    }

    public func makeTabPage(_ item: LoomPluginContribution, size: CGSize, leadingInset: CGFloat) -> LoomPluginPage? {
        guard item.point == .tab || item.point == .emptyChat, runtime.available, let record = runtime.registry.record(item.pluginID),
              let session = try? runtime.open(item, context: item.point == .tab ? .tab : .emptyChat),
              let surface = buildSurface(item, session: session, record: record, size: size,
                                         chromeInset: leadingInset, leading: []) else { return nil }
        if item.point == .tab && item.ownsHeader {
            surface.chromeBottomInset = LoomPluginChromeInsets.tabBarBottom
        }
        return trackPage(item, surface: surface, record: record)
    }

    @discardableResult
    func presentSurface(_ item: LoomPluginContribution, context: LoomPluginContext, gesture: LoomPluginGesture) -> Bool {
        guard let parent, let record = runtime.registry.record(item.pluginID),
              item.point == .modal || pushPage != nil,
              let session = try? runtime.open(item, context: context, gesture: gesture) else { return false }
        let isModal = item.point == .modal
        let size = isModal ? LoomPluginModal.size(within: parent.frame) : (parent.contentHost?.bounds.size ?? parent.frame.size)
        let control = isModal ? LoomPluginChromeControl(id: "close", symbol: "xmark", label: localize("Plugins.Close"))
            : LoomPluginChromeControl(id: "back", symbol: "chevron.left", label: localize("Plugins.Back"))
        guard let surface = buildSurface(item, session: session, record: record, size: size,
                                         chromeInset: 0, leading: [control]) else { return false }
        if isModal {
            guard let window = panels.makeWindow(.dialog, CGRect(origin: .zero, size: size), record.manifest.name) else { session.cancel(); return false }
            let modal = LoomPluginModal(surface: surface, window: window, parent: parent)
            self.modal = modal
            session.onCancel = { [weak self, weak modal] in self?.closeModal(modal) }
            modal.show()
            return true
        }
        let keeps = record.manifest.extensions.first(where: { $0.id == item.entryID })?.keepsInNavigation == true
        let page = trackPage(item, surface: surface, record: record,
                             badge: surface.floatingChrome == nil ? pageBadge(record) : nil, keepsInNavigation: keeps)
        guard pushPage?(page) == true else { session.cancel(); return false }
        return true
    }

    private func attachFloatingChrome(to surface: LoomPluginSurfaceView, record: LoomPluginRecord, leading: [LoomPluginChromeControl]) {
        let id = record.manifest.id
        let chrome = LoomPluginFloatingChrome(name: record.manifest.name, icon: iconName(record), theme: theme(), leading: leading,
                                              trailing: [], localize: localize, images: settingsImages)
        chrome.setUpdate(waitingUpdate(id))
        chrome.onAction = { [weak self, weak surface] action in
            switch action {
            case "details": if let self, self.runtime.available, self.runtime.registry.record(id) != nil { self.showDetails?(id) }
            case "back": surface?.onBack?()
            case "close": surface?.session.cancel()
            default: break
            }
        }
        surface.attachFloatingChrome(chrome)
    }

    private func attachComposer(to surface: LoomPluginSurfaceView, record: LoomPluginRecord) {
        guard record.manifest.requestedGrants.contains(LoomPluginManifest.composePermission),
              let backend = runtime.composerBackend?() else { return }
        let session = surface.session
        let images = LoomPluginImages(files: [:], hostProvider: runtime.hostImageProvider,
                                      canSeePeer: { [weak session] in session?.canSeePeer($0) ?? false }, allows: { _ in true })
        let composer = LoomPluginComposer(session: session, registry: runtime.registry, backend: backend, journal: runtime.writeJournal,
                                          theme: theme(), images: images, localize: localize,
                                          format: { [weak self] key, arguments in self?.format(key, arguments: arguments) ?? key })
        composer.uptime = { [weak runtime] in runtime?.uptime() ?? ProcessInfo.processInfo.systemUptime }
        session.composer = composer
        surface.attachComposer(composer)
        if let peer = session.context.peer, session.allows(LoomPluginManifest.composePermission), session.canSeePeer(peer.id) {
            composer.setTarget(peer, focus: false)
        }
    }

    private func closeModal(_ modal: LoomPluginModal?) {
        guard let modal else { return }
        if self.modal === modal { self.modal = nil }
        modal.finish()
    }

    private func closePage(_ page: LoomPluginPage?) {
        guard let page else { return }
        pages.removeAll { $0 === page }
        page.finish()
    }

    private func closeSurfaces() {
        modal?.surface.session.cancel()
        for page in pages { page.close() }
    }

    public struct MenuGroup {
        public let pluginName: String
        public let items: [LoomPluginContribution]
        public let more: [LoomPluginContribution]
    }

    public static let chatListMenuItemsPerPlugin = 3

    public func chatListMenuGroups() -> [MenuGroup] {
        guard runtime.available else { return [] }
        var order: [String] = []
        var grouped: [String: [LoomPluginContribution]] = [:]
        for item in runtime.contributions(LoomPluginPoint.chatListMenu) {
            guard let record = runtime.registry.record(item.pluginID), record.enabled else { continue }
            if grouped[item.pluginID] == nil { order.append(item.pluginID) }
            grouped[item.pluginID, default: []].append(item)
        }
        return order.compactMap { id in
            guard let items = grouped[id], let record = runtime.registry.record(id) else { return nil }
            return MenuGroup(pluginName: record.manifest.name,
                             items: Array(items.prefix(Self.chatListMenuItemsPerPlugin)),
                             more: Array(items.dropFirst(Self.chatListMenuItemsPerPlugin)))
        }
    }

    public func openChatListMenu(_ item: LoomPluginContribution) {
        guard item.point == .chatListMenu, let record = runtime.registry.record(item.pluginID) else { return }
        let grant = LoomPluginManifest.pagePermission
        guard runtime.registry.allows(grant, plugin: item.pluginID, digest: record.digest) else {
            runtime.requestGrant(item.pluginID, grant: grant) { [weak self] allowed in
                if allowed { self?.present(item, context: .chatListMenu) }
            }
            return
        }
        present(item, context: .chatListMenu)
    }

    public func inputAccessory(for peer: LoomPluginPeer, prefix: String)
        -> (view: LoomView, updatePrefix: (String) -> Void, isActive: () -> Bool, close: () -> Void)? {
        let context = LoomPluginContext.chatInputAccessory(peer: peer, prefix: prefix)
        guard let item = runtime.contributions(context).first,
              let session = try? runtime.open(item, context: context),
              let view = session.makeView(theme: theme(), locale: locale(), frame: CGRect(x: 0, y: 0, width: 390, height: 44)) else {
            return nil
        }
        return (view, { session.reinvoke(.chatInputAccessory(peer: peer, prefix: $0)) }, { session.active }, { session.cancel() })
    }

    private func accessorySessions() -> [LoomPluginSession] {
        runtime.registry.records.flatMap { runtime.sessions(plugin: $0.manifest.id) }
            .filter { $0.context.point == .chatInputAccessory }
    }

    public func header(for peer: LoomPluginPeer, kind: LoomPluginChatKind?) -> LoomView? {
        let buttons = Array(runtime.chatHeaderContributions(peer, kind: kind).prefix(2))
        guard !buttons.isEmpty else { return nil }
        let ids = buttons.map { $0.pluginID + ":" + $0.entryID }
        let records = zip(ids, buttons).map { Value.record(["id": .string($0.0), "title": .string($0.1.title)]) }
        let width = buttons.reduce(CGFloat(10)) { $0 + min(105, max(49, CGFloat($1.title.count * 7 + 16))) }
        let view = Self.view("plugin.header", theme: theme(), state: ["buttons": .list(records)], size: CGSize(width: width, height: 36))
        view.backgroundToken = "clear"
        view.onEmit = { [weak self] _, args in
            guard let id = args.first?.asString, let index = ids.firstIndex(of: id) else { return }
            self?.present(buttons[index], context: .chatHeader(peer))
        }
        return view
    }

    public func badge(for peer: LoomPluginPeer) -> LoomView? {
        guard let label = runtime.badgeTitle(for: peer) else { return nil }
        return Self.view("plugin.badge", theme: theme(), state: ["title": .string(label)], size: CGSize(width: 70, height: 16))
    }

    public func confirmLink(_ item: LoomPluginContribution, context: LoomPluginContext) {
        guard let plugin = runtime.registry.record(item.pluginID) else { return }
        confirm(heading: format("OpenTitle", plugin.manifest.name), detail: item.title, primary: localize("Plugins.Open")) { [weak self] answer in
            if answer { self?.present(item, context: context) }
        }
    }

    public func dismiss() {
        closeProgress()
        discardPendingLoad()
        for session in accessorySessions() { session.cancel() }
        cancelInteraction?()
        managerWindow?.hide()
        panels.closeAll()
        closeSurfaces()
        reload()
    }

    public func updateTheme() {
        let context = LoomUIContext(theme: theme(), localize: localize)
        managerView?.update(theme: context)
        interaction?.retheme?(context)
        panels.updateTheme()
        overlays.updateTheme()
        modal?.surface.retheme(context)
        for page in pages { page.retheme(context) }
        for session in accessorySessions() {
            session.liveView?.update(theme: session.uiContext(theme: context.theme))
        }
    }

    public func install(_ url: URL) {
        guard runtime.available, !working else { return }
        guard url.isFileURL else { report(LoomPluginInstallFailure.repositoryLink); return }
        guard let trust else { report(LoomPluginInstallFailure.localSignature); return }
        showProgress(name: url.deletingPathExtension().lastPathComponent, publisher: "", downloads: false, stage: "verify")
        startLoad { [compile, importModel] in try trust.local(Self.readArchive(url), compile: compile, importModel: importModel) }
    }

    private var unavailableError: Error { LoomPluginError.unavailable(localize("Plugins.Unavailable")) }

    public func installReviewed(_ plan: LoomPluginInstall, attribution: String, completion: @escaping (Result<Set<String>, Error>) -> Void) {
        guard plan.studioRegistry === runtime.registry, runtime.available, !working, interaction == nil else {
            completion(.failure(unavailableError)); return
        }
        reviewForInstall(plan, attribution: attribution, unavailable: { [localize] in localize("Plugins.Unavailable") }, completion: completion)
    }

    public func installReviewedInChat(_ plan: LoomPluginInstall, attribution: String,
                                      ask: @escaping (_ title: String, _ text: String, _ action: String, _ answer: @escaping (Bool?) -> Void) -> Void,
                                      completion: @escaping (Result<Set<String>, Error>) -> Void) {
        guard plan.studioRegistry === runtime.registry, runtime.available, !working, interaction == nil else {
            completion(.failure(unavailableError)); return
        }
        let generation = loadGeneration
        LoomPluginReview.analyze(plan.package) { [weak self] review in
            guard let self, self.loadGeneration == generation, self.runtime.available else {
                completion(.failure(LoomPluginError.unavailable("Plugins are unavailable right now"))); return
            }
            let manifest = plan.package.manifest
            let consent = LoomPluginReviewConsent(offered: plan.added, required: manifest.requiredGrants)
            let assessment = review.assessment(for: consent.grants)
            guard assessment.severity < .high else { self.installReviewed(plan, attribution: attribution, completion: completion); return }
            let title = self.format(plan.previous != nil ? "UpdateTitle" : "InstallTitle", manifest.name)
            let action = self.localize(plan.previous != nil ? "Plugins.Update" : "Plugins.Install")
            ask(title, self.chatReviewText(manifest, attribution: attribution, grants: consent.grants, severity: assessment.severity), action) { [weak self] approved in
                guard let self else { return }
                guard let approved else { self.installReviewed(plan, attribution: attribution, completion: completion); return }
                guard approved, self.runtime.available else { completion(.failure(LoomPluginError.denied("The user declined"))); return }
                self.finishReviewedInstall(plan, consent: consent.grants, reopened: self.panels.openEntries(for: manifest.id),
                                           toastOnUpdate: false, completion: completion)
            }
        }
    }

    public func installDevelopment(_ plan: LoomPluginInstall, completion: @escaping (Result<Set<String>, Error>) -> Void) {
        guard runtime.available else { completion(.failure(unavailableError)); return }
        let reopened = panels.openEntries(for: plan.package.manifest.id)
        completion(Result {
            let grants = try runtime.registry.installDevelopment(plan, trust: plan.package.trust)
            reopen(reopened); refreshOverlays()
            return grants
        })
    }

    public func reviewDevelopment(_ plan: LoomPluginInstall, attribution: String, completion: @escaping (Result<Set<String>, Error>) -> Void) {
        guard plan.developmentFolder != nil, runtime.available, !working, interaction == nil else {
            completion(.failure(unavailableError)); return
        }
        guard !plan.added.isEmpty else {
            completion(Result { try runtime.registry.install(plan, consent: []); return [] })
            return
        }
        reviewForInstall(plan, attribution: attribution, unavailable: { "Plugins are unavailable right now" }, completion: completion)
    }

    private func reviewForInstall(_ plan: LoomPluginInstall, attribution: String, unavailable: @escaping () -> String,
                                  completion: @escaping (Result<Set<String>, Error>) -> Void) {
        prepareReview(plan, attribution: attribution) { result in
            completion(result.mapError { error in
                switch error as? InstallCancelled {
                case .declined: return LoomPluginError.denied("The user declined")
                case .unavailable: return LoomPluginError.unavailable(unavailable())
                case nil: return error
                }
            })
        }
    }

    public func openDevelopmentEntries(of pluginID: String) -> [String] {
        guard runtime.available, let record = runtime.registry.record(pluginID), record.enabled else { return [] }
        var opened: [String] = []
        for entry in record.manifest.extensions {
            let context: LoomPluginContext
            switch entry.point {
            case .floatingPanel: context = .floatingPanel(nil)
            case .page: context = .page(nil)
            case .modal: context = .modal(nil)
            case .overlay:
                refreshOverlays()
                opened.append(entry.id)
                continue
            default: continue
            }
            guard opened.isEmpty || entry.point == .overlay,
                  let item = runtime.contributions(context).first(where: { $0.pluginID == pluginID && $0.entryID == entry.id }) else { continue }
            present(item, context: context)
            opened.append(entry.id)
        }
        return opened
    }

    public func closeDevelopmentEntries(of pluginID: String) {
        panels.closeAll(of: pluginID)
        refreshOverlays()
    }

    private func chatReviewText(_ manifest: LoomPluginManifest, attribution: String, grants: Set<String>, severity: LoomPluginReview.Severity) -> String {
        var lines = [format("PublisherVersion", manifest.author, manifest.version.description), attribution]
        let places = installationPlaces(manifest)
        if !places.isEmpty {
            lines.append(places)
        }
        for entry in manifest.permissions.sorted(by: { $0.id < $1.id }) where grants.contains(entry.id) {
            lines.append("• " + permission(entry.id, bot: manifest.bot).title)
        }
        lines.append(format("Risk.Title", severityText(severity)))
        return lines.joined(separator: "\n")
    }

    public func confirmAction(heading: String, detail: String, primary: String, completion: @escaping (Bool) -> Void) {
        guard runtime.available else { completion(false); return }
        confirm(heading: heading, detail: detail, primary: primary, requiresDirectInput: true, complete: completion)
    }

    private func confirmSettingsAction(heading: String, detail: String, primary: String, destructive: Bool = false,
                                       source: (() -> AnyObject?)?, verify: @escaping (LoomPluginInterface) -> Bool,
                                       perform: @escaping (LoomPluginInterface) -> Void) {
        confirm(heading: heading, detail: detail, primary: primary, destructive: destructive,
                source: source, requiresDirectInput: true) { [weak self] accepted in
            guard let self, accepted, verify(self) else { return }
            perform(self)
        }
    }

    public func handleSettingsAction(_ action: String, args: [Value], source: (() -> AnyObject?)? = nil) {
        guard runtime.available else { return }
        let id = args.first?.asString ?? "", registry = runtime.registry, record = registry.record(id)
        do {
            switch action {
            case "add": if !working { browseRepository(source: source) }
            case "open": openPlugin(id)
            case "enable": if let record { try registry.setEnabled(!record.enabled, plugin: id) }
            case "emptyChat": if let record { try registry.setShowsWhenNoChat(record.showsWhenNoChat != true, plugin: id) }
            case "toggleGrant":
                guard let record, let grant = args.dropFirst().first?.asString, record.manifest.requestedGrants.contains(grant) else { return }
                if record.grants.contains(grant) { try registry.revoke(grant, plugin: id) }
                else { try runtime.grantFromSettings(grant, record: record) }
            case "remove":
                guard let record else { return }
                confirmSettingsAction(heading: format("UninstallTitle", record.manifest.name), detail: localize("Plugins.UninstallBody"),
                                      primary: localize("Plugins.Uninstall"), destructive: true, source: source,
                                      verify: { $0.runtime.registry.record(id) == record }) { owner in
                    do { try owner.runtime.registry.remove(id) } catch { owner.report(error) }
                }
            case "details":
                selectedJournal = id; registry.loadPackage(id, includingDisabled: true); reload()
            case "page":
                if let entryID = args.dropFirst().first?.asString,
                   let item = runtime.contributions(LoomPluginPoint.settings).first(where: { $0.pluginID == id && $0.entryID == entryID }) {
                    present(item, context: .settings)
                }
            case "undo": if record != nil, origin?(id) != nil { undo?(id) }
            case "edit":
                guard let record, let editInDeveloper else { return }
                guard record.origin == nil, record.developmentFolder == nil else { editInDeveloper(id); return }
                confirmSettingsAction(heading: format("EditTitle", record.manifest.name), detail: localize("Plugins.EditBody"),
                                      primary: localize("Plugins.EditInDeveloper"), source: source,
                                      verify: { $0.runtime.registry.record(id)?.sameIdentity(as: record) == true }) { _ in editInDeveloper(id) }
            case "restore", "useUpdate":
                guard let record, let origin = record.origin else { return }
                let useUpdate = action == "useUpdate"
                let heading: String
                if useUpdate {
                    guard let update = origin.update else { return }
                    heading = format("UseUpdateTitle", record.manifest.name, update.version.description)
                } else {
                    heading = format("RestoreTitle", record.manifest.name)
                }
                confirmSettingsAction(heading: heading, detail: localize(useUpdate ? "Plugins.UseUpdateBody" : "Plugins.RestoreBody"),
                                      primary: localize(useUpdate ? "Plugins.UseUpdate" : "Plugins.Restore"), source: source,
                                      verify: { $0.runtime.registry.record(id)?.sameIdentity(as: record) == true }) { $0.restoreOriginal(id, useUpdate: useUpdate) }
            case "showChanges": if record?.origin?.update != nil { showChanges?(id) }
            case "keepEditing":
                guard record?.origin != nil else { return }
                try registry.dismissUpdate(id); editInDeveloper?(id)
            case "checkUpdates":
                if let updater, record != nil { updater.check(id, manual: true) { [weak self] in self?.announceUpdates($0, manual: true) } }
            case "reviewUpdate":
                if !working, let updater, let update = record?.availableUpdate, !update.needsNewerApp { reviewUpdate(id, updater: updater) }
            case "autoUpdate": if let record { try registry.setAutoUpdate(record.autoUpdate == false, plugin: id) }
            case "storeAutosave": if let record { try registry.setStoreAutosave(record.storeAutosave != true, plugin: id) }
            case "autoUpdates":
                try registry.setAutomaticUpdates(!registry.automaticUpdates); updater?.automaticUpdatesChanged()
            case "updateApp": openAppUpdate?()
            default: break
            }
        } catch { report(error) }
    }

    public func refresh() { reload() }

    private func openable(_ id: String) -> (item: LoomPluginContribution, context: LoomPluginContext)? {
        guard runtime.available, runtime.registry.record(id)?.enabled == true else { return nil }
        let surfaces: [LoomPluginContext] = [.page(nil), .chatListMenu, .tab, .floatingPanel(nil), .modal(nil)]
        for context in surfaces {
            switch context.point {
            case .tab where selectTab == nil: continue
            case .page where pushPage == nil, .chatListMenu where pushPage == nil: continue
            default: break
            }
            if let item = runtime.contributions(context).first(where: { $0.pluginID == id }) { return (item, context) }
        }
        return nil
    }

    private func openPlugin(_ id: String) {
        guard let (item, context) = openable(id) else { return }
        if item.point == .tab {
            _ = selectTab?(item)
            return
        }
        guard let grant = item.point.surfacePermission, let record = runtime.registry.record(id),
              !runtime.registry.allows(grant, plugin: id, digest: record.digest) else {
            present(item, context: context)
            return
        }
        runtime.requestGrant(id, grant: grant) { [weak self] allowed in
            if allowed { self?.present(item, context: context) }
        }
    }

    private func restoreOriginal(_ id: String, useUpdate: Bool) {
        panels.closeAll(of: id)
        runtime.registry.restoreOriginal(id, useUpdate: useUpdate) { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success(folder):
                self.refreshOverlays()
                self.reload()
                if let folder { self.editedCopyRemoved?(folder) }
            case let .failure(error):
                self.report(error)
            }
        }
    }

    func announceKeptEdits(_ id: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.runtime.available, let record = self.runtime.registry.record(id), let update = record.origin?.update else { return }
            self.presentDocument("plugin.copyUpdate", state: [
                "heading": .string(self.format("CopyUpdateTitle", record.manifest.name)),
                "detail": .string(self.format("CopyUpdateBody", update.version.description))
            ], size: CGSize(width: 400, height: 300), requiresDirectInput: true) { [weak self] action, _ in
                guard let self, self.runtime.registry.record(id)?.origin?.update?.digest == update.digest else { return }
                DispatchQueue.main.async { [weak self] in
                    switch action {
                    case "changes": self?.showChanges?(id)
                    case "switch": self?.handleSettingsAction("useUpdate", args: [.string(id)])
                    case "keep": self?.handleSettingsAction("keepEditing", args: [.string(id)])
                    default: break
                    }
                }
            }
        }
    }

    public func closeSettings() {
        settingsChanged = nil
        selectedJournal = ""
        if working { discardPendingLoad() }
    }

    public func settingsState() -> [String: Value] {
        let records = runtime.available ? runtime.registry.records : []
        let pages = Dictionary(grouping: runtime.contributions(LoomPluginPoint.settings), by: \.pluginID)
        let plugins = records.map { plugin in
            let id = plugin.manifest.id
            let reasons = id == selectedJournal ? runtime.registry.permissionReasons(id, locale: locale()) : [:]
            return Value.record([
                "id": .string(id), "name": .string(plugin.manifest.name),
                "icon": .string(iconName(plugin)),
                "author": .string(plugin.manifest.author), "version": .string(plugin.manifest.version.description),
                "signature": plugin.signer.map(Value.string) ?? .null,
                "points": .list(id == selectedJournal ? plugin.manifest.places(localize: localize).map(Value.string) : []),
                "enabled": .bool(plugin.enabled), "notice": .string(plugin.notice ?? ""),
                "hasEmptyChat": .bool(plugin.manifest.emptyChatEntry != nil), "emptyChat": .bool(plugin.showsWhenNoChat == true),
                "origin": .string(origin?(id) ?? ""), "undoable": .bool(undo != nil && origin?(id) != nil),
                "editable": .bool(editInDeveloper != nil && origin?(id) == nil), "modified": .bool(plugin.origin != nil),
                "originalVersion": plugin.origin.map { .string($0.version.description) } ?? .null,
                "originalSigner": plugin.origin?.signer.map(Value.string) ?? .null,
                "pendingVersion": plugin.origin?.update.map { .string($0.version.description) } ?? .null,
                "updateDismissed": .bool(plugin.origin?.update?.dismissed == true),
                "grants": permissionValues(plugin.manifest, allowed: plugin.grants, reasons: reasons),
                "pages": .list((pages[id] ?? []).map { .record(["id": .string($0.entryID), "title": .string($0.title)]) }),
                "opens": .string(openable(id)?.item.point.rawValue ?? ""),
                "updates": .string(updater?.sourceName(plugin) ?? ""),
                "updatesCatalog": .bool(updater?.updatesFromCatalog(plugin) == true),
                "autoUpdate": .bool(plugin.autoUpdate != false),
                "storeAutosave": .bool(plugin.storeAutosave == true),
                "availableUpdate": .string(plugin.availableUpdate?.version.description ?? ""),
                "updateNeedsApp": .bool(plugin.availableUpdate?.needsNewerApp == true),
                "updateEngine": .string(plugin.availableUpdate?.minimumEngineVersion?.description ?? ""),
                "engine": .string(LoomPluginVersion.current.description),
                "checkingUpdate": .bool(updater?.checking.contains(id) == true)
            ])
        }
        let journal = runtime.available ? runtime.registry.journal(selectedJournal) : []
        return [
            "copyingPlugins": .list(copyingPlugins.map(Value.string)),
            "plugins": .list(plugins), "selectedID": .string(selectedJournal),
            "journal": .list(journal.map { event in
                .record(["time": .string(journalDate.string(from: event.time)), "operation": .string(event.operation), "allowed": .bool(event.allowed)])
            }),
            "busy": .bool(working), "available": .bool(runtime.available),
            "autoUpdates": .bool(runtime.registry.automaticUpdates),
            "updatable": .bool(records.contains { updater?.isUpdatable($0) == true })
        ]
    }

    private func reload() {
        guard managerView != nil || settingsChanged != nil else { return }
        let state = settingsState()
        managerView?.publish(state)
        settingsChanged?(state)
    }

    private func report(_ error: Error) {
        working = false
        closeProgress()
        reload()
        if let tooOld = error as? LoomPluginEngineTooOld { askToUpdateApp(tooOld); return }
        showToast?(errorText(error))
    }

    private func browseRepository(source: (() -> AnyObject?)?) {
        var entries: [LoomPluginRepository.Entry]?
        var visible: [LoomPluginRepository.Entry] = []
        var request: (() -> Void)?
        var failed = false
        var query = ""
        var shownError = ""
        weak var shown: LoomPluginModalPresentation?
        let toast = { [weak self] (message: String) in
            guard message != shownError else { return }
            shownError = message
            self?.showToast?(message)
        }
        let publish = { [weak self] in
            guard let self, let view = shown?.view, let repository = self.repository, let entries else { return }
            do {
                visible = Array(try repository.query(query, in: entries).prefix(100))
                shownError = ""
                view.publish("results", .list(visible.map { entry in
                    .record(["id": .string(entry.id), "name": .string(entry.name),
                             "publisher": .string(self.format("PublisherVersion", entry.author, entry.version.description))])
                }))
            } catch {
                visible = []
                view.publish("results", .list([]))
                toast(self.errorText(error))
            }
        }
        shown = presentDocument("plugin.url", state: [:], size: CGSize(width: 420, height: 520), source: source, update: { action, args in
            switch action {
            case "search":
                query = args.first?.asString ?? ""
                if !failed { publish() }
                return true
            case "choose":
                return !visible.contains { $0.id == args.first?.asString }
            case "file":
                DispatchQueue.main.async { [weak self] in self?.chooseSignedFile(chosen: { shown?.dismiss() }) }
                return true
            default:
                return false
            }
        }) { [weak self] action, args in
            request?()
            guard let self else { return }
            if action == "choose", let repository = self.repository,
               let entry = visible.first(where: { $0.id == args.first?.asString }) {
                self.download(entry, from: repository)
            }
        }
        guard let presentation = shown else { return }
        guard let repository else {
            failed = true
            presentation.view.publish(["offline": .bool(true), "loading": .bool(false)])
            return
        }
        request = repository.index { [weak self, weak presentation] result in
            guard let self, let presentation, self.interaction === presentation else { return }
            presentation.view.publish("loading", .bool(false))
            switch result {
            case let .success(values):
                entries = values
                if values.isEmpty { presentation.view.publish("offline", .bool(true)) } else { publish() }
            case let .failure(error):
                failed = true
                toast(self.errorText((error as? LoomPluginInstallFailure) ?? .repositoryUnavailable))
            }
        }
        _ = presentation.view.focusField(id: "query")
    }

    private func chooseSignedFile(chosen: (() -> Void)? = nil) {
        let window: PlatformWindow? = managerWindow?.isVisible == true ? managerWindow : parent
        guard let host = window, !host.hasSheet else { return }
        let request = PlatformOpenPanelRequest(allowedFileExtensions: ["loomplugin"], message: localize("Plugins.SignedFileHelp"))
        Platform.current.filePanels.open(request, host: .sheet(window: host)) { [weak self] result in
            guard let url = result.value?.first else { return }
            chosen?(); self?.install(url)
        }
    }

    package func download(_ entry: LoomPluginRepository.Entry, from repository: LoomPluginRepository) {
        guard runtime.available, !working else { return }
        working = true
        showProgress(name: entry.name, publisher: format("PublisherVersion", entry.author, entry.version.description),
                     downloads: true, stage: "download")
        let generation = loadGeneration
        reload()
        requestCatalog({ repository.archive(entry, complete: $0) }, generation: generation) { owner, result in
            switch result {
            case let .success(bytes):
                owner.startLoad { [compile = owner.compile, importModel = owner.importModel] in
                    try repository.package(bytes, entry: entry, compile: compile, importModel: importModel)
                }
            case let .failure(error): owner.report(error)
            }
        }
    }

    public static let officialPrefix = "org.telegram.loom."

    public static func catalogID(fromLink text: String) -> String? {
        guard text.utf8.count <= 512, let parts = URLComponents(string: text), parts.scheme == "tg", parts.host == "plugins",
              parts.path.isEmpty || parts.path == "/", parts.fragment == nil, parts.user == nil, parts.password == nil, parts.port == nil,
              let query = parts.queryItems, query.count == 1, let item = query.first else { return nil }
        let id: String
        switch (item.name, item.value) {
        case let ("id", value?): id = value
        case let ("name", value?), let ("", value?):
            guard LoomPluginManifest.identifier(value) else { return nil }
            id = officialPrefix + value
        case let (name, nil) where LoomPluginManifest.identifier(name): id = officialPrefix + name
        default: return nil
        }
        return LoomPluginRepository.validID(id) ? id : nil
    }

    public func openCatalogLink(_ text: String) -> Bool {
        guard runtime.available, let id = Self.catalogID(fromLink: text) else { return false }
        if runtime.registry.record(id) != nil {
            if openable(id) != nil { openPlugin(id) } else { showDetails?(id) }
            return true
        }
        guard let repository else { showToast?(localize("Plugins.CatalogSoon")); return true }
        guard !working else { return true }
        working = true
        showProgress(name: String(id.dropFirst(id.hasPrefix(Self.officialPrefix) ? Self.officialPrefix.count : 0)), publisher: "",
                     downloads: true, stage: "download")
        let generation = loadGeneration
        requestCatalog(repository.index, generation: generation) { owner, result in
            owner.working = false
            switch result {
            case let .success(entries):
                if let entry = entries.first(where: { $0.id == id }) { owner.download(entry, from: repository) }
                else { owner.showToast?(owner.localize("Plugins.LinkNotFound")) }
            case let .failure(error): owner.report(error)
            }
        }
        return true
    }

    private func requestCatalog<Response>(_ start: (@escaping (Result<Response, Error>) -> Void) -> () -> Void,
                                          generation: Int, completion: @escaping (LoomPluginInterface, Result<Response, Error>) -> Void) {
        pendingDownload = start { [weak self] result in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                self.pendingDownload = nil
                completion(self, result)
            }
        }
    }

    private func workingChanged() {
        guard !working else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, !self.working else { return }
            self.closeProgress()
        }
    }

    private func showProgress(name: String, publisher: String, downloads: Bool, stage: String) {
        progressDownloads = downloads
        let state: [String: Value] = ["name": .string(name), "publisher": .string(publisher),
                                      "downloads": .bool(downloads), "stage": .string(stage)]
        if let progress { progress.view.publish(state); return }
        guard runtime.available, interaction == nil else { return }
        let cancel: (Bool) -> Void = { [weak self] dismiss in
            guard let self, self.progress != nil else { return }
            let shown = dismiss ? self.progress : nil
            self.progress = nil
            self.discardPendingLoad()
            self.reload()
            shown?.dismiss()
        }
        let request = LoomPluginModalRequest(id: "plugin.progress", state: state, media: nil, source: nil)
        progress = launchModal(request, size: CGSize(width: 360, height: 330),
                               event: { action, _ in if action == "cancel" { cancel(true) } }, closed: { cancel(false) })
    }

    private func showProgress(_ package: LoomPluginPackage, stage: String) {
        let manifest = package.manifest
        showProgress(name: manifest.name, publisher: format("PublisherVersion", manifest.author, manifest.version.description),
                     downloads: progress != nil && progressDownloads, stage: stage)
    }

    private func closeProgress() {
        guard let shown = progress else { return }
        progress = nil
        shown.detach?()
        shown.dismiss()
    }

    private func discardPendingLoad() {
        loadGeneration += 1
        working = false
        pendingDownload?()
        pendingDownload = nil
    }

    private func startLoad(_ load: @escaping () throws -> LoomPluginPackage) {
        working = true
        progress?.view.publish("stage", .string("verify"))
        let generation = loadGeneration
        reload()
        queue.async { [weak self] in
            let result = Result { try load() }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.loadGeneration == generation, self.runtime.available else { return }
                self.working = false
                self.reviewLoadedPackage(result, reloadAfterFailure: true)
            }
        }
    }

    private func reviewLoadedPackage(_ result: Result<LoomPluginPackage, Error>, reloadAfterFailure: Bool = false) {
        do {
            let plan = try runtime.registry.prepare(result.get(), replaceGrants: true)
            prepareReview(plan) { [weak self] outcome in
                if case let .failure(error) = outcome, !(error is InstallCancelled) { self?.report(error) }
            }
        } catch {
            if !reloadAfterFailure || !(error is InstallCancelled) { report(error) }
            if reloadAfterFailure { reload() }
        }
    }

    private enum InstallCancelled: Error { case declined, unavailable }

    private func prepareReview(_ plan: LoomPluginInstall, attribution: String? = nil,
                               completion: @escaping (Result<Set<String>, Error>) -> Void) {
        let generation = loadGeneration
        working = true
        showProgress(plan.package, stage: "review")
        reload()
        LoomPluginReview.analyze(plan.package) { [weak self] review in
            guard let self, self.loadGeneration == generation, self.runtime.available else {
                completion(.failure(InstallCancelled.unavailable))
                return
            }
            self.working = false
            self.reload()
            self.presentReview(plan, review: review, attribution: attribution, completion: completion)
        }
    }

    struct ReviewSheet {
        let state: [String: Value]
        let media: LoomNativeControlFactory
        let attach: (LoomView) -> Void
        let update: (String, [Value]) -> Bool
        let acceptedGrants: () -> Set<String>?
    }

    func makeReviewSheet(_ plan: LoomPluginInstall, review: LoomPluginReview, attribution: String?) -> ReviewSheet {
        let package = plan.package
        let manifest = package.manifest
        let isUpdate = plan.previous != nil
        let reasons = package.permissionReasons(locale: locale())
        var consent = LoomPluginReviewConsent(offered: plan.added, required: manifest.requiredGrants)
        var assessment = review.assessment(for: consent.grants)
        let phrase = localize("Plugins.ConfirmationPhrase")
        let officiallySigned = package.signer != nil
        func confirmationPhrase() -> String? {
            assessment.severity >= .high && !officiallySigned ? phrase : nil
        }
        let selectionState: () -> [String: Value] = { [weak self] in
            guard let self else { return [:] }
            return [
                "severity": .string(self.format("Risk.Title", self.severityText(assessment.severity))),
                "severe": .bool(assessment.severity >= .high),
                "phrase": .string(confirmationPhrase() ?? ""),
                "accepted": .bool(consent.canInstall(phrase: confirmationPhrase())),
                "requiredExplanation": .string(self.requiredExplanation(consent.missingRequired, bot: manifest.bot)),
                "warnUnused": .bool(!review.unused.isEmpty && review.unused.isDisjoint(with: consent.grants)),
                "grants": self.permissionValues(manifest, allowed: consent.grants, reasons: reasons, unused: review.unused),
                "findings": .list(assessment.findings.map { finding in
                    .record(["id": .string(finding.key), "severity": .string(self.severityText(finding.severity)),
                             "severe": .bool(finding.severity >= .high), "text": .string(self.format("Risk." + finding.key, arguments: finding.arguments))])
                })
            ]
        }
        var state = selectionState()
        state.merge([
            "heading": .string(format(isUpdate ? "UpdateTitle" : "InstallTitle", manifest.name)),
            "identity": .string(format("PublisherVersion", manifest.author, manifest.version.description)),
            "signer": .string(attribution ?? signerText(package.signer)),
            "update": .bool(isUpdate),
            "points": .string(installationPlaces(manifest)),
            "targets": .string(review.targets.isEmpty ? "" : format("Destinations", review.targets.sorted().joined(separator: ", "))),
            "referenced": .list(review.referenced.sorted().map(Value.string)),
            "observed": .list(review.observed.sorted().map(Value.string))
        ]) { _, value in value }
        weak var view: LoomView?
        let label = localize("Plugins.TypePhrase")
        lazy var confirmation = LoomPluginConfirmationControl(label: label) { input in
            consent.type(input)
            view?.publish("accepted", .bool(consent.canInstall(phrase: confirmationPhrase())))
        }
        let update: (String, [Value]) -> Bool = { action, args in
            if action == "grant", let grant = args.first?.asString, consent.offered.contains(grant) {
                consent.toggle(grant)
                if confirmationPhrase() != nil { confirmation?.field.text = "" }
                assessment = review.assessment(for: consent.grants)
                view?.publish(selectionState())
                return true
            }
            return action == "accept" && !consent.canInstall(phrase: confirmationPhrase())
        }
        return ReviewSheet(state: state, media: { element, _ in element.style.image == "plugin:confirmation" ? confirmation : nil },
                           attach: { sheet in
                               view = sheet
                               guard confirmationPhrase() != nil else { return }
                               DispatchQueue.main.async { [weak field = confirmation?.field] in field?.focus() }
                           }, update: update,
                           acceptedGrants: { consent.canInstall(phrase: confirmationPhrase()) ? consent.grants : nil })
    }

    private func presentReview(_ plan: LoomPluginInstall, review: LoomPluginReview, attribution: String?,
                               completion: @escaping (Result<Set<String>, Error>) -> Void) {
        let presentation = makeReviewSheet(plan, review: review, attribution: attribution)
        let reopened = panels.openEntries(for: plan.package.manifest.id)
        var state = presentation.state
        state["icon"] = .string(runtime.registry.showReviewIcon(plan.package))
        let shown = presentDocument("plugin.install", state: state, size: CGSize(width: 480, height: 600), media: presentation.media,
                                    requiresDirectInput: true, update: presentation.update) { [weak self] action, _ in
            self?.runtime.registry.hideReviewIcon(plan.package)
            guard action == "accept", let grants = presentation.acceptedGrants(), let self, self.runtime.available else {
                completion(.failure(action == "cancel" && self?.runtime.available == true ? InstallCancelled.declined : .unavailable))
                return
            }
            self.finishReviewedInstall(plan, consent: grants, reopened: reopened, toastOnUpdate: true, completion: completion)
        }
        guard let shown else {
            runtime.registry.hideReviewIcon(plan.package)
            return
        }
        presentation.attach(shown.view)
    }

    private func finishReviewedInstall(_ plan: LoomPluginInstall, consent: Set<String>,
                                       reopened: [(LoomPluginContribution, LoomPluginContext)], toastOnUpdate: Bool,
                                       completion: (Result<Set<String>, Error>) -> Void) {
        completion(Result {
            try runtime.registry.install(plan, consent: consent)
            let manifest = plan.package.manifest
            if plan.keepsEdits { announceKeptEdits(manifest.id) }
            if toastOnUpdate, plan.previous != nil {
                showToast?(format("UpdatedToast", manifest.name, manifest.version.description))
            }
            reopen(reopened)
            return consent
        })
    }

    private func presentMutationConfirmation(plugin: String, title: String, primary: String, fields: [TelegramWritePreviewField],
                                             preview: String? = nil, done: @escaping (Bool) -> Void) {
        var state: [String: Value] = ["primary": .string(primary)]
        if let preview { state["preview"] = .string(preview) }
        presentWriteSheet(plugin: plugin, title: title, fields: fields, height: 420, state: state, done: done)
    }

    private func presentWriteSheet(plugin: String, title: String, fields: [TelegramWritePreviewField], height: CGFloat,
                                   state: [String: Value], done: @escaping (Bool) -> Void) {
        var state = state
        state["heading"] = .string(title)
        state["pluginName"] = .string(plugin)
        state["fields"] = .list(fields.enumerated().map { index, field in
            .record(["id": .string("f-\(index)"), "label": .string(field.label), "value": .string(field.value)])
        })
        presentDocument("plugin.writeConfirm", state: state, size: CGSize(width: 400, height: height),
                        requiresDirectInput: true) { action, _ in done(action == "confirm") }
    }

    private func presentWriteConfirmation(
        _ proposal: TelegramWriteProposal,
        authority: TelegramWriteHostAuthority,
        done: @escaping (TelegramWriteConfirmationReceipt?) -> Void
    ) {
        guard interaction == nil else { done(nil); return }
        writeProposalId = proposal.id
        presentWriteSheet(plugin: proposal.pluginName, title: proposal.title, fields: proposal.fields, height: 480, state: [
            "permission": .string(proposal.permission.rawValue),
            "target": .string(proposal.targetTitle),
            "preview": .string(proposal.exactPreviewText ?? ""),
            "operation": .string(proposal.operation.rawValue),
            "undoable": .bool(proposal.isUndoable),
            "destructive": .bool(proposal.isDestructive),
        ]) { [weak self] accepted in
            self?.writeProposalId = nil
            done(accepted ? proposal.approve(hostAuthority: authority) : nil)
        }
    }

    private func confirm(heading: String, detail: String, grant: (id: String, reason: String)? = nil, primary: String, destructive: Bool = false,
                         source: (() -> AnyObject?)? = nil, requiresDirectInput: Bool = false, bot: LoomPluginManifest.Bot? = nil,
                         complete: @escaping (Bool) -> Void) {
        func lines(_ text: String) -> CGFloat { CGFloat(max(1, (text.count + 51) / 52)) }
        let labels = grant.map { permission($0.id, bot: bot) }
        var height: CGFloat = 130 + lines(detail) * 17
        if let grant, let labels { height += 51 + lines(labels.explanation) * 15 + lines(grant.reason) * 15 }
        var allowed = false
        func grants() -> Value {
            guard let grant, let labels else { return .list([]) }
            return .list([.record(["id": .string(grant.id), "title": .string(labels.title), "explanation": .string(labels.explanation),
                                   "reason": .string(grant.reason), "allowed": .bool(allowed)])])
        }
        weak var shown: LoomPluginModalPresentation?
        shown = presentDocument("plugin.consent", state: [
            "heading": .string(heading), "detail": .string(detail), "primary": .string(primary),
            "destructive": .bool(destructive), "grants": grants()
        ], size: CGSize(width: 400, height: min(640, height)), source: source,
           requiresDirectInput: requiresDirectInput, update: { action, args in
            guard action == "toggle", let grant, args.first?.asString == grant.id else { return false }
            allowed.toggle()
            shown?.view.publish("grants", grants())
            return true
        }) { action, _ in complete(action == "accept" && (grant == nil || allowed)) }
    }

    @discardableResult
    private func presentDocument(_ id: String, state: [String: Value], size: CGSize, media: LoomNativeControlFactory? = nil,
                                 source: (() -> AnyObject?)? = nil, requiresDirectInput: Bool = false,
                                 update: ((String, [Value]) -> Bool)? = nil,
                                 done: @escaping (String, [Value]) -> Void) -> LoomPluginModalPresentation? {
        guard runtime.available, interaction == nil else { done("unavailable", []); return nil }
        closeProgress()
        var presentation: LoomPluginModalPresentation?
        var finished = false
        let finish: (String, [Value], Bool) -> Void = { [weak self] action, args, dismiss in
            guard !finished else { return }
            finished = true
            let shown = presentation
            presentation = nil
            if let self, let shown, self.interaction === shown {
                self.interaction = nil
                self.cancelInteraction = nil
            }
            shown?.detach?()
            if dismiss { shown?.dismiss() }
            let available = self?.runtime.available == true
            done(available ? action : "cancel", available ? args : [])
        }
        let event: (String, [Value]) -> Void = { [weak self] action, args in
            guard let self, !finished, let view = presentation?.view else { return }
            if requiresDirectInput && Self.directInputActions.contains(action) && !self.isDirectInput(view) { return }
            guard update?(action, args) != true else { return }
            finish(action, args, true)
        }
        let request = LoomPluginModalRequest(id: id, state: state, media: media, source: source)
        guard let shown = launchModal(request, size: size, event: event, closed: { finish("cancel", [], false) }) else {
            finished = true
            done("unavailable", [])
            return nil
        }
        presentation = shown
        interaction = shown
        cancelInteraction = { finish("cancel", [], true) }
        return shown
    }

    private func launchModal(_ request: LoomPluginModalRequest, size: CGSize, event: @escaping (String, [Value]) -> Void,
                             closed: @escaping () -> Void) -> LoomPluginModalPresentation? {
        if let presentModal { return presentModal(request, event, closed) }
        #if canImport(AppKit) && !LOOM_PORTABLE
        return fallbackModal(request, size: size, event: event, closed: closed)
        #else
        return nil
        #endif
    }

    #if canImport(AppKit) && !LOOM_PORTABLE
    private func fallbackModal(_ request: LoomPluginModalRequest, size: CGSize, event: @escaping (String, [Value]) -> Void,
                               closed: @escaping () -> Void) -> LoomPluginModalPresentation? {
        let host = managerWindow?.isVisible == true ? managerWindow?.contentHost : parent?.contentHost
        guard let content = (host as? LoomHost)?.appKitView else { return nil }
        let view = Self.view(request.id, theme: theme(), state: request.state, size: size, localize: localize,
                             images: settingsImages, media: request.media ?? settingsMedia)
        view.onEmit = event
        view.handle("appear")
        let present = { LoomModalView.present(view, size: size, in: content) }
        let modal = request.source.map { LoomModalMorphContext.withSource($0, perform: present) } ?? present()
        modal.onDisappear = closed
        let presentation = LoomPluginModalPresentation(view: view) { [weak modal] in modal?.close() }
        presentation.retheme = { [weak view] context in view?.update(theme: context) }
        presentation.detach = { [weak view] in view?.onEmit = nil }
        return presentation
    }
    #endif

    public static func morphSource(of view: LoomView?) -> (() -> AnyObject?)? {
        guard let view, view.runtime.isHandlingDirectInput, let id = view.activeElement?.style.id, !id.isEmpty else { return nil }
        return { [weak view] in view?.interactionView(id: id) }
    }

    func isDirectInput(_ view: LoomView) -> Bool {
        guard view.runtime.isHandlingDirectInput, let event = currentEvent(),
              event.kind == .mouseUp || event.kind == .keyDown else { return false }
        return event.isFromHardware
    }

    private static let directInputActions: Set<String> = ["accept", "confirm", "changes", "switch", "keep"]

    private static let documentBundle = Bundle.main.resourceURL
        .flatMap { Bundle(url: $0.appendingPathComponent("LoomPlugins_LoomPlugins.bundle")) } ?? Bundle.module

    static func view(_ id: String, theme: LoomTheme, state: [String: Value],
                     size: CGSize = CGSize(width: 660, height: 580), localize: @escaping (String) -> String = { $0 },
                     images: LoomImageSource? = nil, media: LoomNativeControlFactory? = nil, natives: Bool = false) -> LoomView {
        let folder = documentBundle.url(forResource: "Loom", withExtension: nil)!
        let url = folder.appendingPathComponent(id + ".loomb")
        let doc: Document
        if let data = try? Data(contentsOf: url), let compiled = try? Document(data: data, limits: .bundled) {
            doc = compiled
        } else {
            let source = try! String(contentsOf: folder.appendingPathComponent(id + ".loom"), encoding: .utf8)
            doc = try! LoomCompiler.compile(source, trust: .app)
        }
        var context = LoomUIContext(theme: theme, localize: localize)
        if natives { LoomSandboxNatives.installed.apply(to: &context) }
        return LoomView(document: doc, context: context, initialState: state,
                        frame: CGRect(origin: .zero, size: size), images: images, media: media, trust: .app)
    }

    private static func readArchive(_ url: URL) throws -> Data {
        guard url.pathExtension.lowercased() == "loomplugin" else { throw LoomPluginError.invalid("Choose a .loomplugin file") }
        #if canImport(Darwin)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #endif
        return try LoomPluginPackage.readRegularFile(at: url, size: 0...LoomPluginPackage.maxArchive,
                                                     openingError: "Cannot open plugin file", sizeError: "Plugin file is not a bounded archive")
    }

    private func format(_ key: String, _ arguments: String...) -> String { format(key, arguments: arguments) }

    private func format(_ key: String, arguments: [String]) -> String {
        let template = localize("Plugins." + key)
        guard !arguments.isEmpty else { return template }
        return template.components(separatedBy: "%").enumerated().map { index, piece in
            guard index > 0 else { return piece }
            if piece.hasPrefix("@") { return arguments[0] + piece.dropFirst() }
            guard let marker = piece.range(of: "$@"), let position = Int(piece[..<marker.lowerBound]),
                  arguments.indices.contains(position - 1) else { return "%" + piece }
            return arguments[position - 1] + piece[marker.upperBound...]
        }.joined()
    }

    private func installationPlaces(_ manifest: LoomPluginManifest) -> String {
        format("ExtensionPoints", manifest.places(localize: localize).joined(separator: "\n"))
    }

    private func signerText(_ signer: String?) -> String {
        guard let signer else { return localize("Plugins.LegacySigner") }
        return signer.hasPrefix("developer:")
            ? format("SignedBy", String(signer.dropFirst("developer:".count)))
            : format("OfficialSigner", String(signer.prefix(16)))
    }

    private func severityText(_ severity: LoomPluginReview.Severity) -> String { localize("Plugins.Severity." + severity.key) }

    private static let failureKeys: [LoomPluginInstallFailure: String] = [
        .repositoryUnavailable: "Plugins.RepositoryUnavailable", .repositoryLink: "Plugins.RepositoryLink",
        .repositorySignature: "Plugins.RepositorySignature", .repositoryPackage: "Plugins.RepositoryPackage",
        .localSignature: "Plugins.LocalSignature"
    ]

    private func errorText(_ error: Error) -> String {
        if error is LoomPluginEngineTooOld { return localize("Plugins.UpdateTelegram") }
        if let failure = error as? LoomPluginInstallFailure, let key = Self.failureKeys[failure] { return localize(key) }
        return format("PreparationFailed", String(error.localizedDescription.prefix(400)))
    }

    private func permission(_ grant: String, bot: LoomPluginManifest.Bot? = nil) -> (title: String, explanation: String) {
        func labels(_ key: String, _ argument: String? = nil) -> (String, String) {
            let arguments = argument.map { [$0] } ?? []
            return (format(key, arguments: arguments), format(key + ".Explain", arguments: arguments))
        }
        if let bot, let key = [LoomPluginManifest.botPermission: "Permission.Bot", LoomPluginManifest.paymentsPermission: "Permission.PayBot"][grant] {
            return labels(key, bot.mention)
        }
        let parts = grant.split(separator: ":", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            let dest = parts[1]
            let scoped: [String: String] = ["network": "Permission.Network", LoomPluginManifest.socketPermission: "Permission.Socket"]
            if let key = scoped[parts[0]] { return labels(key, dest) }
            return dest == "*" ? labels("Permission.BroadLinks") : (dest == "telegram" ? labels("Permission.TelegramLinks") : labels("Permission.Links", dest))
        }
        let key = "Plugins.Permission." + grant, title = localize(key), explanation = localize(key + ".Explain")
        if title != key, explanation != key + ".Explain" { return (title, explanation) }
        let category = grant.split(separator: ".").first.map(String.init) ?? grant, categoryKey = "Plugins.Category." + category
        let name = localize(categoryKey)
        return labels("Permission.Read", name == categoryKey ? grant : name)
    }

    private func requiredExplanation(_ missing: Set<String>, bot: LoomPluginManifest.Bot? = nil) -> String {
        guard let grant = missing.min() else { return "" }
        return format("RequiresPermission", permission(grant, bot: bot).title)
    }

    private func permissionValues(_ manifest: LoomPluginManifest, allowed: Set<String>, reasons: [String: String], unused: Set<String> = []) -> Value {
        .list(manifest.permissions.sorted { $0.id < $1.id }.map { entry in
            let text = permission(entry.id, bot: manifest.bot)
            return .record(["id": .string(entry.id), "title": .string(text.title), "explanation": .string(text.explanation),
                            "reason": .string(format("PublisherReason", manifest.author, reasons[entry.id] ?? entry.reason)),
                            "required": .bool(entry.required), "allowed": .bool(allowed.contains(entry.id)),
                            "unused": .bool(unused.contains(entry.id))])
        })
    }
}
