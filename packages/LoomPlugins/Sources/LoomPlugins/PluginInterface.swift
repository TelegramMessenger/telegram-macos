import AppKit
import Darwin
import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomTelegramAPI
import LoomUI
import UniformTypeIdentifiers

public struct LoomPluginModalRequest {
    public let id: String
    public let state: [String: Value]
    public let media: LoomNativeControlFactory?
    public let source: (() -> NSView?)?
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
    private weak var parent: NSWindow?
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
    var currentEvent: () -> NSEvent? = { NSApp.currentEvent }
    private(set) var modal: LoomPluginModal?
    private(set) var pages: [LoomPluginPage] = []
    private var managerWindow: NSPanel?
    private var managerView: LoomView?
    private(set) var interaction: LoomPluginModalPresentation?
    private var cancelInteraction: (() -> Void)?
    private var writeProposalId: UUID?
    private var pendingDownload: (() -> Void)?
    private var working = false {
        didSet {
            if working != oldValue { workingChanged() }
        }
    }
    public var showProgress: ((Bool) -> Void)?
    private var progressShown = false
    private var loadGeneration = 0
    private var selectedJournal = ""
    private lazy var journalDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        return formatter
    }()
    private let queue = DispatchQueue(label: "LoomPlugins.package", qos: .userInitiated)

    public var didChange: (() -> Void)?
    public var origin: ((String) -> String?)?
    public var undo: ((String) -> Void)?
    public var editInDeveloper: ((String) -> Void)?
    public var showChanges: ((String) -> Void)?
    public var editedCopyRemoved: ((URL) -> Void)?
    public var peerTitle: ((LoomPluginPeer) -> String?)?

    public init(runtime: LoomPluginRuntime, parent: NSWindow, placementFile: URL, theme: @escaping () -> LoomTheme,
                compile: @escaping LoomPluginPackage.Compile = LoomPluginPackage.compileIsolated,
                 importModel: LoomPluginPackage.ImportModel? = nil,
                trust: LoomPluginInstallTrust? = nil, repository: LoomPluginRepository? = nil,
                localize: @escaping (String) -> String = { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) },
                locale: @escaping () -> Locale = { .current }, placements: [String: LoomPluginPanelPlacement]? = nil,
                dock: @escaping LoomPluginPanels.Dock) {
        self.runtime = runtime
        self.parent = parent
        self.theme = theme
        self.compile = compile
        self.importModel = importModel
        self.trust = trust
        self.repository = repository
        self.localize = localize
        self.locale = locale
        runtime.appLocale = locale
        panels = LoomPluginPanels(parent: parent, persistence: placementFile, theme: theme, localize: localize, placements: placements, dock: dock)
        overlays = LoomPluginOverlays(runtime: runtime, theme: theme, locale: locale)
        runtime.inputCaptureHint = localize("Plugins.PressEscToExit")
        runtime.showPanel = { [weak self] item, context in self?.present(item, context: context) }
        runtime.showSurface = { [weak self] item, context, gesture in self?.presentSurface(item, context: context, gesture: gesture) }
        runtime.requestPermission = { [weak self] plugin, grant, completion in
            guard let self, let permission = plugin.manifest.permissions.first(where: { $0.id == grant }) else { completion(false); return }
            let reason = self.runtime.registry.permissionReasons(plugin.manifest.id, locale: self.locale())[grant] ?? permission.reason
            self.confirm(heading: self.format("AllowPermission", plugin.manifest.name), detail: self.localize("Plugins.PermissionRequested"),
                         reasons: [(grant, self.format("PublisherReason", plugin.manifest.author, reason))],
                         primary: self.localize("Plugins.Save"), requiresDirectInput: true, bot: plugin.manifest.bot) { completion($0?.contains(grant) == true) }
        }
        runtime.confirmWrite = { [weak self] proposal, authority, done in
            guard let self else { done(nil); return }
            self.presentWriteConfirmation(proposal, authority: authority, done: done)
        }
        runtime.cancelWriteConfirmation = { [weak self] id in
            guard let self, self.writeProposalId == id else { return }
            self.cancelInteraction?()
        }
        runtime.confirmAction = { [weak self] plugin, title, message, button, _, completion in
            guard let self else { completion(false); return }
            self.confirm(heading: "\(plugin.manifest.name): \(title)", detail: message,
                         reasons: [], primary: button, requiresDirectInput: true) { completion($0 != nil) }
        }
        runtime.confirmLocalWrite = { [weak self] plugin, fields, completion in
            guard let self else { completion(false); return }
            self.presentMutationConfirmation(plugin: plugin.manifest.name, title: self.localize("Plugins.ReviewChanges"), primary: self.localize("Plugins.ApplyChanges"), fields: fields, done: completion)
        }
        runtime.openURLAction = { [weak self] plugin, url, completion in
            guard let self else { completion(false); return }
            let host = url.host ?? url.scheme ?? ""
            let fields = [TelegramWritePreviewField(label: self.localize("Plugins.Field.Host"), value: host),
                          TelegramWritePreviewField(label: self.localize("Plugins.Field.URL"), value: url.absoluteString)]
            self.presentMutationConfirmation(plugin: plugin.manifest.name, title: self.localize("Plugins.OpenLink"), primary: self.localize("Plugins.OpenLink"), fields: fields, done: completion)
        }
        runtime.authorizeMuteScheduleAction = { [weak self] plugin, peers, startMinute, endMinute, completion in
            guard let self else { completion(false); return }
            let names = peers.map { peer in
                self.peerTitle?(peer).map { "\($0) (\(peer.id))" } ?? peer.id
            }.joined(separator: "\n")
            let fmt: (Int) -> String = { String(format: "%02d:%02d", $0 / 60, $0 % 60) }
            let fields = [
                TelegramWritePreviewField(label: self.localize("Plugins.Field.QuietHours"), value: "\(fmt(startMinute))–\(fmt(endMinute))"),
                TelegramWritePreviewField(label: self.localize("Plugins.Field.Chats"), value: names)
            ]
            self.presentMutationConfirmation(plugin: plugin.manifest.name, title: self.localize("Plugins.SaveQuietHoursTitle"), primary: self.localize("Plugins.SavePolicy"), fields: fields, done: completion)
        }
        runtime.didChange = { [weak self] in
            if let self, !self.runtime.available { self.cancelInteraction?() }
            self?.reload()
            self?.refreshOverlays()
            self?.refreshWaitingUpdates()
            self?.didChange?()
        }
        runtime.didInvalidate = { [weak self] id in
            guard let self, self.runtime.registry.record(id) == nil else { return }
            self.panels.removePlacements(plugin: id)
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

    public func startUpdates() {
        updater?.start()
    }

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
            case let .updated(version):
                showToast?(format("UpdatedToast", name, version.description))
            case let .needsReview(version) where manual:
                showToast?(format("UpdateNeedsReview", version.description))
            case let .needsNewerApp(version, engine) where manual:
                askToUpdateApp(LoomPluginEngineTooOld(required: engine, engine: .current, plugin: name + " " + version.description))
            case .upToDate where manual:
                showToast?(format("UpToDate", name))
            case let .failed(reason) where manual:
                showToast?(format("UpdateCheckFailed", String(reason.prefix(400))))
            case .unavailable where manual:
                showToast?(localize("Plugins.Unavailable"))
            default:
                break
            }
        }
    }

    func appUpdateRequest(_ error: LoomPluginEngineTooOld) -> (heading: String, detail: String) {
        let heading = error.plugin.map { format("UpdateTelegramTitle", $0) } ?? localize("Plugins.UpdateTelegramTitleAny")
        return (heading, format("UpdateTelegramDetail", error.required.description, error.engine.description))
    }

    private func askToUpdateApp(_ error: LoomPluginEngineTooOld) {
        let request = appUpdateRequest(error)
        guard let confirmAppUpdate else {
            showToast?(request.heading + ". " + request.detail)
            return
        }
        confirmAppUpdate(request.heading, request.detail)
    }

    private func reviewUpdate(_ id: String, updater: LoomPluginUpdater) {
        working = true
        let generation = loadGeneration
        reload()
        updater.reviewPackage(id) { [weak self] result in
            guard let self, self.loadGeneration == generation else { return }
            self.working = false
            guard self.runtime.available else {
                self.reload()
                return
            }
            do {
                let plan = try self.runtime.registry.prepare(result.get(), replaceGrants: true)
                self.prepareReview(plan) { [weak self] outcome in
                    if case let .failure(error) = outcome, !(error is InstallCancelled) { self?.report(error) }
                }
            } catch {
                self.report(error)
            }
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
        if let content = parent?.contentView { overlays.attach(.window, to: content) }
    }

    public func show() {
        guard runtime.available, let parent else { return }
        if let managerWindow {
            managerWindow.makeKeyAndOrderFront(nil)
            reload()
            return
        }
        let window = LoomPluginWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 580),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = localize("Plugins.Title")
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.contentMinSize = NSSize(width: 530, height: 360)
        let view = Self.view("plugin.settings", theme: theme(), state: settingsState().merging(["showHeading": .bool(true)]) { _, value in value },
                             localize: localize, images: settingsImages, media: settingsMedia)
        view.autoresizingMask = [.width, .height]
        view.onEmit = { [weak self] action, args in self?.handleSettingsAction(action, args: args) }
        window.contentView = view
        window.setFrameOrigin(NSPoint(x: parent.frame.midX - window.frame.width / 2, y: parent.frame.midY - window.frame.height / 2))
        managerWindow = window
        managerView = view
        reload()
        window.makeKeyAndOrderFront(nil)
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
            let update = waitingUpdate(page.view.session.id)
            page.view.floatingChrome?.setUpdate(update)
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

    private func surfaceChrome(_ record: LoomPluginRecord, title: String, width: CGFloat, closeTitle: String, inset: CGFloat) -> LoomView {
        let icon = iconName(record)
        return Self.view("plugin.surface", theme: theme(), state: [
            "badge": .string(localize("Plugins.Provenance") + " · " + record.manifest.name + (record.origin == nil ? "" : " · " + localize("Plugins.Modified"))),
            "icon": .string(icon),
            "initial": .string(String(record.manifest.name.prefix(1)).uppercased()),
            "title": .string(title),
            "closeTitle": .string(closeTitle),
            "inset": .double(Double(inset))
        ], size: NSSize(width: width, height: LoomPluginSurfaceView.chromeHeight), localize: localize, images: settingsImages)
    }

    public func makeTabPage(_ item: LoomPluginContribution, size: CGSize, leadingInset: CGFloat) -> LoomPluginPage? {
        guard item.point == .tab || item.point == .emptyChat, runtime.available, let record = runtime.registry.record(item.pluginID),
              let session = try? runtime.open(item, context: item.point == .tab ? .tab : .emptyChat) else { return nil }
        let ownsHeader = record.manifest.extensions.first { $0.id == item.entryID }?.drawsOwnHeader == true
        let frame = CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - (ownsHeader ? 0 : LoomPluginSurfaceView.chromeHeight)))
        guard let view = session.makeView(theme: theme(), locale: locale(), frame: frame) else {
            session.cancel()
            return nil
        }
        let chrome = ownsHeader ? nil : surfaceChrome(record, title: item.title, width: size.width, closeTitle: "", inset: leadingInset)
        let surface = LoomPluginSurfaceView(session: session, pluginView: view, chrome: chrome)
        surface.onClose = { [weak session] in session?.cancel() }
        if ownsHeader { attachFloatingChrome(to: surface, record: record, leading: []) }
        attachComposer(to: surface, record: record)
        surface.autoresizingMask = [.width, .height]
        let page = LoomPluginPage(title: item.title, view: surface)
        pages.append(page)
        session.onCancel = { [weak self, weak page] in self?.closePage(page) }
        return page
    }

    @discardableResult
    func presentSurface(_ item: LoomPluginContribution, context: LoomPluginContext, gesture: LoomPluginGesture) -> Bool {
        guard let parent, let record = runtime.registry.record(item.pluginID),
              item.point == .modal || pushPage != nil,
              let session = try? runtime.open(item, context: context, gesture: gesture) else { return false }
        let isModal = item.point == .modal
        let size = isModal ? LoomPluginModal.size(within: parent.frame)
            : (parent.contentView?.bounds.size ?? parent.frame.size)
        let ownsHeader = record.manifest.extensions.first(where: { $0.id == item.entryID })?.drawsOwnHeader == true
        let chromeHeight = isModal && !ownsHeader ? LoomPluginSurfaceView.chromeHeight : 0
        guard let view = session.makeView(theme: theme(), locale: locale(),
                                          frame: CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - chromeHeight))) else {
            session.cancel()
            return false
        }
        let chrome = isModal && !ownsHeader ? surfaceChrome(record, title: item.title, width: size.width, closeTitle: localize("Plugins.Close"), inset: 0) : nil
        let surface = LoomPluginSurfaceView(session: session, pluginView: view, chrome: chrome)
        surface.onClose = { [weak session] in session?.cancel() }
        if ownsHeader {
            attachFloatingChrome(to: surface, record: record, leading: [isModal
                ? LoomPluginChromeControl(id: "close", symbol: "xmark", label: localize("Plugins.Close"))
                : LoomPluginChromeControl(id: "back", symbol: "chevron.left", label: localize("Plugins.Back"))])
        }
        if isModal {
            let modal = LoomPluginModal(surface: surface, title: record.manifest.name, parent: parent)
            modal.onClose = { [weak session] in session?.cancel() }
            self.modal = modal
            session.onCancel = { [weak self, weak modal] in self?.closeModal(modal) }
            modal.show()
            return true
        }
        attachComposer(to: surface, record: record)
        surface.autoresizingMask = [.width, .height]
        let page = LoomPluginPage(title: item.title, view: surface, badge: surface.floatingChrome == nil ? pageBadge(record) : nil,
                                  keepsInNavigation: record.manifest.extensions.first(where: { $0.id == item.entryID })?.keepsInNavigation == true)
        pages.append(page)
        session.onCancel = { [weak self, weak page] in self?.closePage(page) }
        guard pushPage?(page) == true else {
            session.cancel()
            return false
        }
        return true
    }

    private func attachFloatingChrome(to surface: LoomPluginSurfaceView, record: LoomPluginRecord, leading: [LoomPluginChromeControl]) {
        let id = record.manifest.id
        let chrome = LoomPluginFloatingChrome(name: record.manifest.name, icon: iconName(record), theme: theme(), leading: leading,
                                              trailing: [], localize: localize, images: settingsImages)
        chrome.setUpdate(waitingUpdate(id))
        chrome.onAction = { [weak self, weak surface] action in
            switch action {
            case "details":
                guard let self, self.runtime.available, self.runtime.registry.record(id) != nil else { return }
                self.showDetails?(id)
            case "back":
                surface?.onBack?()
            case "close":
                surface?.onClose?()
            default:
                break
            }
        }
        surface.floatingChrome = chrome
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
        surface.composer = composer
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
        modal?.close()
        for page in pages { page.close() }
    }

    public struct MenuGroup {
        public let pluginID: String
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
            return MenuGroup(pluginID: id, pluginName: record.manifest.name,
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
        -> (view: NSView, updatePrefix: (String) -> Void, isActive: () -> Bool, close: () -> Void)? {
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

    public func header(for peer: LoomPluginPeer, kind: LoomPluginChatKind?) -> NSView? {
        let buttons = Array(runtime.chatHeaderContributions(peer, kind: kind).prefix(2))
        guard !buttons.isEmpty else { return nil }
        let ids = buttons.map { $0.pluginID + ":" + $0.entryID }
        let records = zip(ids, buttons).map { Value.record(["id": .string($0.0), "title": .string($0.1.title)]) }
        let width = buttons.reduce(CGFloat(10)) { $0 + min(105, max(49, CGFloat($1.title.count * 7 + 16))) }
        let view = Self.view("plugin.header", theme: theme(), state: ["buttons": .list(records)], size: NSSize(width: width, height: 36))
        view.onEmit = { [weak self] _, args in
            guard let id = args.first?.asString, let index = ids.firstIndex(of: id) else { return }
            self?.present(buttons[index], context: .chatHeader(peer))
        }
        return view
    }

    public func badge(for peer: LoomPluginPeer) -> NSView? {
        guard let label = runtime.badgeTitle(for: peer) else { return nil }
        return Self.view("plugin.badge", theme: theme(), state: ["title": .string(label)], size: NSSize(width: 70, height: 16))
    }

    public func confirmLink(_ item: LoomPluginContribution, context: LoomPluginContext) {
        guard let plugin = runtime.registry.record(item.pluginID) else { return }
        confirm(heading: format("OpenTitle", plugin.manifest.name), detail: item.title, reasons: [], primary: localize("Plugins.Open")) { [weak self] answer in
            if answer != nil { self?.present(item, context: context) }
        }
    }

    public func dismiss() {
        loadGeneration += 1
        working = false
        pendingDownload?()
        pendingDownload = nil
        for session in accessorySessions() { session.cancel() }
        cancelInteraction?()
        managerWindow?.orderOut(nil)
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
        modal?.surface.retheme(context.theme)
        for page in pages { page.retheme(context.theme, localize: localize) }
        for session in accessorySessions() {
            session.liveView?.update(theme: session.uiContext(theme: context.theme))
        }
    }

    public func install(_ url: URL) {
        guard runtime.available, !working else { return }
        guard url.isFileURL else { report(LoomPluginInstallFailure.repositoryLink); return }
        guard let trust else { report(LoomPluginInstallFailure.localSignature); return }
        startLoad { [compile, importModel] in try trust.local(Self.readArchive(url), compile: compile, importModel: importModel) }
    }

    public func installReviewed(_ plan: LoomPluginInstall, attribution: String, completion: @escaping (Result<Set<String>, Error>) -> Void) {
        guard plan.studioRegistry === runtime.registry, runtime.available, !working, interaction == nil else {
            completion(.failure(LoomPluginError.unavailable(localize("Plugins.Unavailable"))))
            return
        }
        prepareReview(plan, attribution: attribution) { [localize] result in
            completion(result.mapError { error in
                switch error as? InstallCancelled {
                case .declined: return LoomPluginError.denied("The user declined")
                case .unavailable: return LoomPluginError.unavailable(localize("Plugins.Unavailable"))
                case nil: return error
                }
            })
        }
    }

    public func installReviewedInChat(_ plan: LoomPluginInstall, attribution: String,
                                      ask: @escaping (_ title: String, _ text: String, _ action: String, _ answer: @escaping (Bool?) -> Void) -> Void,
                                      completion: @escaping (Result<Set<String>, Error>) -> Void) {
        guard plan.studioRegistry === runtime.registry, runtime.available, !working, interaction == nil else {
            completion(.failure(LoomPluginError.unavailable(localize("Plugins.Unavailable"))))
            return
        }
        let generation = loadGeneration
        LoomPluginReview.analyze(plan.package) { [weak self] review in
            guard let self, self.loadGeneration == generation, self.runtime.available else {
                completion(.failure(LoomPluginError.unavailable("Plugins are unavailable right now")))
                return
            }
            let manifest = plan.package.manifest
            let consent = LoomPluginReviewConsent(offered: plan.added, required: manifest.requiredGrants)
            let assessment = review.assessment(for: consent.grants)
            guard assessment.severity < .high else {
                self.installReviewed(plan, attribution: attribution, completion: completion)
                return
            }
            let title = self.format(plan.previous != nil ? "UpdateTitle" : "InstallTitle", manifest.name)
            let action = self.localize(plan.previous != nil ? "Plugins.Update" : "Plugins.Install")
            ask(title, self.chatReviewText(manifest, attribution: attribution, grants: consent.grants, severity: assessment.severity), action) { [weak self] approved in
                guard let self else { return }
                guard let approved else {
                    self.installReviewed(plan, attribution: attribution, completion: completion)
                    return
                }
                guard approved, self.runtime.available else {
                    completion(.failure(LoomPluginError.denied("The user declined")))
                    return
                }
                do {
                    let reopened = self.panels.openEntries(for: manifest.id)
                    try self.runtime.registry.install(plan, consent: consent.grants)
                    if plan.keepsEdits { self.announceKeptEdits(manifest.id) }
                    for (item, context) in reopened {
                        if let updated = self.runtime.contributions(context).first(where: { $0.pluginID == item.pluginID && $0.entryID == item.entryID }) {
                            self.present(updated, context: context)
                        }
                    }
                    completion(.success(consent.grants))
                } catch {
                    completion(.failure(error))
                }
            }
        }
    }

    public func installDevelopment(_ plan: LoomPluginInstall, completion: @escaping (Result<Set<String>, Error>) -> Void) {
        guard runtime.available else {
            completion(.failure(LoomPluginError.unavailable(localize("Plugins.Unavailable"))))
            return
        }
        let reopened = panels.openEntries(for: plan.package.manifest.id)
        do {
            let grants = try runtime.registry.installDevelopment(plan, trust: plan.package.trust)
            for (item, context) in reopened {
                if let updated = runtime.contributions(context).first(where: { $0.pluginID == item.pluginID && $0.entryID == item.entryID }) {
                    present(updated, context: context)
                }
            }
            refreshOverlays()
            completion(.success(grants))
        } catch {
            completion(.failure(error))
        }
    }

    public func reviewDevelopment(_ plan: LoomPluginInstall, attribution: String, completion: @escaping (Result<Set<String>, Error>) -> Void) {
        guard plan.developmentFolder != nil, runtime.available, !working, interaction == nil else {
            completion(.failure(LoomPluginError.unavailable(localize("Plugins.Unavailable"))))
            return
        }
        guard !plan.added.isEmpty else {
            do {
                try runtime.registry.install(plan, consent: [])
                completion(.success([]))
            } catch {
                completion(.failure(error))
            }
            return
        }
        prepareReview(plan, attribution: attribution) { result in
            completion(result.mapError { error in
                switch error as? InstallCancelled {
                case .declined: return LoomPluginError.denied("The user declined")
                case .unavailable: return LoomPluginError.unavailable("Plugins are unavailable right now")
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
        confirm(heading: heading, detail: detail, reasons: [], primary: primary, requiresDirectInput: true) { completion($0 != nil) }
    }

    public func handleSettingsAction(_ action: String, args: [Value], source: (() -> NSView?)? = nil) {
        guard runtime.available else { return }
        let id = args.first?.asString ?? ""
        do {
            switch action {
            case "add":
                guard !working else { return }
                browseRepository(source: source)
            case "open":
                openPlugin(id)
            case "enable":
                guard let record = runtime.registry.record(id) else { return }
                try runtime.registry.setEnabled(!record.enabled, plugin: id)
            case "emptyChat":
                guard let record = runtime.registry.record(id) else { return }
                try runtime.registry.setShowsWhenNoChat(record.showsWhenNoChat != true, plugin: id)
            case "toggleGrant":
                guard let record = runtime.registry.record(id), let grant = args.dropFirst().first?.asString,
                      record.manifest.requestedGrants.contains(grant) else { return }
                if record.grants.contains(grant) {
                    try runtime.registry.revoke(grant, plugin: id)
                } else {
                    try runtime.grantFromSettings(grant, record: record)
                }
            case "remove":
                guard let record = runtime.registry.record(id) else { return }
                confirm(heading: format("UninstallTitle", record.manifest.name), detail: localize("Plugins.UninstallBody"),
                        reasons: [], primary: localize("Plugins.Uninstall"), destructive: true, source: source, requiresDirectInput: true) { [weak self] grants in
                    guard let self, grants != nil, self.runtime.registry.record(id) == record else { return }
                    do { try self.runtime.registry.remove(id) } catch { self.report(error) }
                }
            case "details":
                selectedJournal = id
                runtime.registry.loadPackage(id, includingDisabled: true)
                reload()
            case "page":
                guard let entryID = args.dropFirst().first?.asString,
                      let item = runtime.contributions(LoomPluginPoint.settings).first(where: { $0.pluginID == id && $0.entryID == entryID }) else { return }
                present(item, context: .settings)
            case "undo":
                guard runtime.registry.record(id) != nil, origin?(id) != nil else { return }
                undo?(id)
            case "edit":
                guard let record = runtime.registry.record(id), let editInDeveloper else { return }
                guard record.origin == nil, record.developmentFolder == nil else {
                    editInDeveloper(id)
                    return
                }
                confirm(heading: format("EditTitle", record.manifest.name), detail: localize("Plugins.EditBody"),
                        reasons: [], primary: localize("Plugins.EditInDeveloper"), source: source, requiresDirectInput: true) { [weak self] grants in
                    guard let self, grants != nil, self.runtime.registry.record(id)?.sameIdentity(as: record) == true else { return }
                    editInDeveloper(id)
                }
            case "restore":
                guard let record = runtime.registry.record(id), record.origin != nil else { return }
                confirm(heading: format("RestoreTitle", record.manifest.name), detail: localize("Plugins.RestoreBody"),
                        reasons: [], primary: localize("Plugins.Restore"), source: source, requiresDirectInput: true) { [weak self] grants in
                    guard let self, grants != nil, self.runtime.registry.record(id)?.sameIdentity(as: record) == true else { return }
                    self.restoreOriginal(id, useUpdate: false)
                }
            case "useUpdate":
                guard let record = runtime.registry.record(id), let update = record.origin?.update else { return }
                confirm(heading: format("UseUpdateTitle", record.manifest.name, update.version.description), detail: localize("Plugins.UseUpdateBody"),
                        reasons: [], primary: localize("Plugins.UseUpdate"), source: source, requiresDirectInput: true) { [weak self] grants in
                    guard let self, grants != nil, self.runtime.registry.record(id)?.sameIdentity(as: record) == true else { return }
                    self.restoreOriginal(id, useUpdate: true)
                }
            case "showChanges":
                guard runtime.registry.record(id)?.origin?.update != nil else { return }
                showChanges?(id)
            case "keepEditing":
                guard runtime.registry.record(id)?.origin != nil else { return }
                try runtime.registry.dismissUpdate(id)
                editInDeveloper?(id)
            case "checkUpdates":
                guard let updater, runtime.registry.record(id) != nil else { return }
                updater.check(id, manual: true) { [weak self] outcomes in self?.announceUpdates(outcomes, manual: true) }
            case "reviewUpdate":
                guard !working, let updater, let update = runtime.registry.record(id)?.availableUpdate, !update.needsNewerApp else { return }
                reviewUpdate(id, updater: updater)
            case "autoUpdate":
                guard let record = runtime.registry.record(id) else { return }
                try runtime.registry.setAutoUpdate(record.autoUpdate == false, plugin: id)
            case "autoUpdates":
                try runtime.registry.setAutomaticUpdates(!runtime.registry.automaticUpdates)
                updater?.automaticUpdatesChanged()
            case "updateApp":
                openAppUpdate?()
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
            ], size: NSSize(width: 400, height: 300), requiresDirectInput: true) { [weak self] action, _ in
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
        if working {
            loadGeneration += 1
            working = false
            pendingDownload?()
            pendingDownload = nil
        }
    }

    public func settingsState() -> [String: Value] {
        let records = runtime.available ? runtime.registry.records : []
        let pages = Dictionary(grouping: runtime.contributions(LoomPluginPoint.settings), by: \.pluginID)
        let plugins = records.map { plugin in
            let id = plugin.manifest.id
            let titles = plugin.grants.sorted().map { permission($0, bot: plugin.manifest.bot).title }
            let reasons = id == selectedJournal ? runtime.registry.permissionReasons(id, locale: locale()) : [:]
            return Value.record([
                "id": .string(id), "name": .string(plugin.manifest.name),
                "initial": .string(String(plugin.manifest.name.prefix(1)).uppercased()),
                "icon": .string(runtime.registry.icon(id, digest: plugin.digest) == nil ? "" : "plugin-icon:" + id + ":" + plugin.digest),
                "publisher": .string(format("PublisherVersion", plugin.manifest.author, plugin.manifest.version.description)),
                "signer": .string(signerText(plugin.signer)),
                "places": .string(id == selectedJournal ? installationPlaces(plugin.manifest) : ""),
                "enabled": .bool(plugin.enabled), "notice": .string(plugin.notice ?? ""),
                "hasEmptyChat": .bool(plugin.manifest.emptyChatEntry != nil), "emptyChat": .bool(plugin.showsWhenNoChat == true),
                "origin": .string(origin?(id) ?? ""), "undoable": .bool(undo != nil && origin?(id) != nil),
                "editable": .bool(editInDeveloper != nil && origin?(id) == nil), "modified": .bool(plugin.origin != nil),
                "editedFrom": .string(plugin.origin.map { format("EditedFrom", $0.version.description, signerText($0.signer)) } ?? ""),
                "pendingUpdate": .string(plugin.origin?.update.map { format("CopyUpdateNotice", plugin.manifest.name, $0.version.description) } ?? ""),
                "updateDismissed": .bool(plugin.origin?.update?.dismissed == true),
                "granted": .string(titles.isEmpty ? localize("Plugins.NoGranted") : format("Granted", titles.joined(separator: ", "))),
                "grants": permissionValues(plugin.manifest, allowed: plugin.grants, reasons: reasons),
                "requiredExplanation": .string(requiredExplanation(plugin.manifest.requiredGrants.subtracting(plugin.grants), bot: plugin.manifest.bot)),
                "pages": .list((pages[id] ?? []).map { .record(["id": .string($0.entryID), "title": .string($0.title)]) }),
                "opens": .string(openable(id)?.item.point.rawValue ?? ""),
                "updates": .string(updater?.sourceName(plugin) ?? ""),
                "updatesCatalog": .bool(updater?.updatesFromCatalog(plugin) == true),
                "autoUpdate": .bool(plugin.autoUpdate != false),
                "availableUpdate": .string(plugin.availableUpdate?.version.description ?? ""),
                "updateNeedsApp": .bool(plugin.availableUpdate?.needsNewerApp == true),
                "updateEngine": .string(plugin.availableUpdate?.minimumEngineVersion?.description ?? ""),
                "engine": .string(LoomPluginVersion.current.description),
                "checkingUpdate": .bool(updater?.checking.contains(id) == true)
            ])
        }
        let selected = plugins.first { value in
            guard case let .record(record) = value else { return false }
            return record["id"]?.asString == selectedJournal
        }
        let journal = selected == nil ? [] : runtime.registry.journal(selectedJournal)
        return [
            "plugins": .list(plugins), "selected": selected ?? .null,
            "journal": .list(journal.reversed().enumerated().map { index, event in
                .record(["id": .int(index), "time": .string(journalDate.string(from: event.time)),
                         "operation": .string(event.operation), "result": .string(localize(event.allowed ? "Plugins.On" : "Plugins.Off"))])
            }),
            "busy": .bool(working), "available": .bool(runtime.available),
            "autoUpdates": .bool(runtime.registry.automaticUpdates),
            "updatable": .bool(records.contains { updater?.isUpdatable($0) == true })
        ]
    }

    private func reload() {
        guard managerView != nil || settingsChanged != nil else { return }
        let state = settingsState()
        for (name, value) in state { managerView?.publish(name, value) }
        settingsChanged?(state)
    }

    private func report(_ error: Error) {
        working = false
        reload()
        if let tooOld = error as? LoomPluginEngineTooOld {
            askToUpdateApp(tooOld)
            return
        }
        showToast?(errorText(error))
    }

    private func browseRepository(source: (() -> NSView?)?) {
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
        shown = presentDocument("plugin.url", state: [:], size: NSSize(width: 420, height: 520), source: source, update: { action, args in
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
            presentation.view.publish("offline", .bool(true))
            presentation.view.publish("loading", .bool(false))
            return
        }
        request = repository.index { [weak self, weak presentation] result in
            guard let self, let presentation, self.interaction === presentation else { return }
            presentation.view.publish("loading", .bool(false))
            switch result {
            case let .success(values):
                entries = values
                if values.isEmpty {
                    presentation.view.publish("offline", .bool(true))
                } else {
                    publish()
                }
            case let .failure(error):
                failed = true
                toast(self.errorText((error as? LoomPluginInstallFailure) ?? .repositoryUnavailable))
            }
        }
        _ = presentation.view.focusField(id: "query")
    }

    private func chooseSignedFile(chosen: (() -> Void)? = nil) {
        guard let host = managerWindow?.isVisible == true ? managerWindow : parent, host.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.message = localize("Plugins.SignedFileHelp")
        if #available(macOS 11.0, *), let type = UTType(filenameExtension: "loomplugin") {
            panel.allowedContentTypes = [type]
        } else {
            panel.allowedFileTypes = ["loomplugin"]
        }
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: host) { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            chosen?()
            self?.install(url)
        }
    }

    package func download(_ entry: LoomPluginRepository.Entry, from repository: LoomPluginRepository) {
        guard runtime.available, !working else { return }
        working = true
        let generation = loadGeneration
        reload()
        pendingDownload = repository.archive(entry) { [weak self] result in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                self.pendingDownload = nil
                switch result {
                case let .success(bytes):
                    self.startLoad { [compile = self.compile, importModel = self.importModel] in
                        try repository.package(bytes, entry: entry, compile: compile, importModel: importModel)
                    }
                case let .failure(error):
                    self.report(error)
                }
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
        case let ("id", value?):
            id = value
        case let ("name", value?), let ("", value?):
            guard LoomPluginManifest.identifier(value) else { return nil }
            id = officialPrefix + value
        case let (name, nil) where LoomPluginManifest.identifier(name):
            id = officialPrefix + name
        default:
            return nil
        }
        return LoomPluginRepository.validID(id) ? id : nil
    }

    public func openCatalogLink(_ text: String) -> Bool {
        guard runtime.available, let id = Self.catalogID(fromLink: text) else { return false }
        if runtime.registry.record(id) != nil {
            if openable(id) != nil { openPlugin(id) } else { showDetails?(id) }
            return true
        }
        guard let repository else {
            showToast?(localize("Plugins.CatalogSoon"))
            return true
        }
        guard !working else { return true }
        working = true
        let generation = loadGeneration
        pendingDownload = repository.index { [weak self] result in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                self.pendingDownload = nil
                self.working = false
                switch result {
                case let .success(entries):
                    if let entry = entries.first(where: { $0.id == id }) {
                        self.download(entry, from: repository)
                    } else {
                        self.showToast?(self.localize("Plugins.LinkNotFound"))
                    }
                case let .failure(error):
                    self.report(error)
                }
            }
        }
        return true
    }

    private func workingChanged() {
        if working {
            guard !progressShown else { return }
            progressShown = true
            showProgress?(true)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, !self.working, self.progressShown else { return }
            self.progressShown = false
            self.showProgress?(false)
        }
    }

    private func startLoad(_ load: @escaping () throws -> LoomPluginPackage) {
        working = true
        let generation = loadGeneration
        let done: (Result<Set<String>, Error>) -> Void = { [weak self] outcome in
            if case let .failure(error) = outcome, !(error is InstallCancelled) { self?.report(error) }
        }
        reload()
        queue.async { [weak self] in
            let result = Result { try load() }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.loadGeneration == generation, self.runtime.available else {
                    done(.failure(InstallCancelled.unavailable))
                    return
                }
                self.working = false
                do {
                    let plan = try self.runtime.registry.prepare(result.get(), replaceGrants: true)
                    self.prepareReview(plan, completion: done)
                } catch {
                    done(.failure(error))
                    self.reload()
                }
            }
        }
    }

    private enum InstallCancelled: Error { case declined, unavailable }

    private func prepareReview(_ plan: LoomPluginInstall, attribution: String? = nil,
                               completion: @escaping (Result<Set<String>, Error>) -> Void) {
        let generation = loadGeneration
        working = true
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
        let firstResponder: NSView?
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
        let confirmation = LoomPluginConfirmationControl(label: localize("Plugins.TypePhrase")) { input in
            consent.type(input)
            view?.publish("accepted", .bool(consent.canInstall(phrase: confirmationPhrase())))
        }
        let update: (String, [Value]) -> Bool = { action, args in
            if action == "grant", let grant = args.first?.asString, consent.offered.contains(grant) {
                consent.toggle(grant)
                confirmation.field.string = ""
                assessment = review.assessment(for: consent.grants)
                for (name, value) in selectionState() { view?.publish(name, value) }
                return true
            }
            return action == "accept" && !consent.canInstall(phrase: confirmationPhrase())
        }
        return ReviewSheet(state: state, media: { element, _ in element.style.image == "plugin:confirmation" ? confirmation : nil },
                           firstResponder: confirmationPhrase() == nil ? nil : confirmation.field,
                           attach: { view = $0 }, update: update,
                           acceptedGrants: { consent.canInstall(phrase: confirmationPhrase()) ? consent.grants : nil })
    }

    private func presentReview(_ plan: LoomPluginInstall, review: LoomPluginReview, attribution: String?,
                               completion: @escaping (Result<Set<String>, Error>) -> Void) {
        let presentation = makeReviewSheet(plan, review: review, attribution: attribution)
        let reopened = panels.openEntries(for: plan.package.manifest.id)
        var state = presentation.state
        state["icon"] = .string(runtime.registry.showReviewIcon(plan.package))
        let shown = presentDocument("plugin.install", state: state, size: NSSize(width: 480, height: 600), media: presentation.media,
                                    requiresDirectInput: true, update: presentation.update) { [weak self] action, _ in
            self?.runtime.registry.hideReviewIcon(plan.package)
            guard action == "accept", let grants = presentation.acceptedGrants(), let self, self.runtime.available else {
                completion(.failure(action == "cancel" && self?.runtime.available == true ? InstallCancelled.declined : .unavailable))
                return
            }
            do {
                try self.runtime.registry.install(plan, consent: grants)
                if plan.keepsEdits { self.announceKeptEdits(plan.package.manifest.id) }
                if plan.previous != nil {
                    self.showToast?(self.format("UpdatedToast", plan.package.manifest.name, plan.package.manifest.version.description))
                }
                self.reopen(reopened)
                completion(.success(grants))
            } catch { completion(.failure(error)) }
        }
        guard let shown else {
            runtime.registry.hideReviewIcon(plan.package)
            return
        }
        presentation.attach(shown.view)
        if let field = presentation.firstResponder {
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window else { return }
                window.makeFirstResponder(field)
            }
        }
    }

    private func presentMutationConfirmation(plugin: String, title: String, primary: String, fields: [TelegramWritePreviewField],
                                             done: @escaping (Bool) -> Void) {
        presentDocument("plugin.writeConfirm", state: [
            "heading": .string(title),
            "pluginName": .string(plugin),
            "primary": .string(primary),
            "fields": Self.previewRecords(fields)
        ], size: NSSize(width: 400, height: 420), requiresDirectInput: true) { action, _ in done(action == "confirm") }
    }

    private static func previewRecords(_ fields: [TelegramWritePreviewField]) -> Value {
        .list(fields.enumerated().map { index, field in
            .record(["id": .string("f-\(index)"), "label": .string(field.label), "value": .string(field.value)])
        })
    }

    private func presentWriteConfirmation(
        _ proposal: TelegramWriteProposal,
        authority: TelegramWriteHostAuthority,
        done: @escaping (TelegramWriteConfirmationReceipt?) -> Void
    ) {
        guard interaction == nil else { done(nil); return }
        let undoNote: String
        if proposal.operation == .undo {
            undoNote = "Reverting a previous action cannot itself be undone."
        } else if proposal.isUndoable {
            undoNote = "This action is recorded in the journal and can be undone within 5 minutes."
        } else {
            undoNote = "This action is recorded in the journal and cannot be undone."
        }
        writeProposalId = proposal.id
        presentDocument("plugin.writeConfirm", state: [
            "heading": .string(proposal.title),
            "pluginName": .string(proposal.pluginName),
            "permission": .string(proposal.permission.rawValue),
            "target": .string(proposal.targetTitle),
            "preview": .string(proposal.exactPreviewText ?? ""),
            "fields": Self.previewRecords(proposal.fields),
            "undoNote": .string(undoNote),
            "destructive": .bool(proposal.isDestructive),
        ], size: NSSize(width: 400, height: 480), requiresDirectInput: true) { [weak self] action, _ in
            self?.writeProposalId = nil
            if action == "confirm" {
                done(proposal.approve(hostAuthority: authority))
            } else {
                done(nil)
            }
        }
    }

    private func confirm(heading: String, detail: String, reasons: [(String, String)], primary: String, destructive: Bool = false,
                         source: (() -> NSView?)? = nil, requiresDirectInput: Bool = false, bot: LoomPluginManifest.Bot? = nil,
                         complete: @escaping (Set<String>?) -> Void) {
        let offered = Set(reasons.map(\.0))
        var grants: Set<String> = []
        weak var shown: LoomPluginModalPresentation?
        shown = presentDocument("plugin.consent", state: [
            "heading": .string(heading), "detail": .string(detail), "primary": .string(primary),
            "destructive": .bool(destructive), "grants": grantValues(reasons, allowed: grants, bot: bot)
        ], size: NSSize(width: 400, height: consentHeight(detail: detail, reasons: reasons, bot: bot)), source: source,
           requiresDirectInput: requiresDirectInput, update: { [weak self] action, args in
            guard let self, action == "toggle", let id = args.first?.asString, offered.contains(id) else { return false }
            if !grants.insert(id).inserted { grants.remove(id) }
            shown?.view.publish("grants", self.grantValues(reasons, allowed: grants, bot: bot))
            return true
        }) { action, _ in complete(action == "accept" ? grants : nil) }
    }

    @discardableResult
    private func presentDocument(_ id: String, state: [String: Value], size: NSSize, media: LoomNativeControlFactory? = nil,
                                 source: (() -> NSView?)? = nil, requiresDirectInput: Bool = false,
                                 update: ((String, [Value]) -> Bool)? = nil,
                                 done: @escaping (String, [Value]) -> Void) -> LoomPluginModalPresentation? {
        guard runtime.available, interaction == nil else { done("unavailable", []); return nil }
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
        let closed = { finish("cancel", [], false) }
        let request = LoomPluginModalRequest(id: id, state: state, media: media, source: source)
        guard let shown = presentModal.map({ $0(request, event, closed) }) ?? fallbackModal(request, size: size, event: event, closed: closed) else {
            finished = true
            done("unavailable", [])
            return nil
        }
        presentation = shown
        interaction = shown
        cancelInteraction = { finish("cancel", [], true) }
        return shown
    }

    private func fallbackModal(_ request: LoomPluginModalRequest, size: NSSize, event: @escaping (String, [Value]) -> Void,
                               closed: @escaping () -> Void) -> LoomPluginModalPresentation? {
        guard let host = managerWindow?.isVisible == true ? managerWindow : parent, let content = host.contentView else { return nil }
        let view = Self.view(request.id, theme: theme(), state: request.state, size: size, localize: localize,
                             images: settingsImages, media: request.media ?? settingsMedia)
        view.onEmit = event
        view.handle("appear")
        let modal = LoomModalView.present(view, size: size, in: content, morphFrom: request.source)
        modal.onDisappear = closed
        let presentation = LoomPluginModalPresentation(view: view) { [weak modal] in modal?.close() }
        presentation.retheme = { [weak view] context in view?.update(theme: context) }
        presentation.detach = { [weak view] in view?.onEmit = nil }
        return presentation
    }

    public static func morphSource(of view: LoomView?) -> (() -> NSView?)? {
        guard let view, view.runtime.isHandlingDirectInput, let id = view.activeElement?.style.id, !id.isEmpty else { return nil }
        return { [weak view] in view?.interactionView(id: id) }
    }

    func isDirectInput(_ view: LoomView) -> Bool {
        guard view.runtime.isHandlingDirectInput, let event = currentEvent(),
              event.type == .leftMouseUp || event.type == .keyDown else { return false }
        return event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == 0
    }

    private static let directInputActions: Set<String> = ["accept", "confirm", "changes", "switch", "keep"]

    static func view(_ id: String, theme: LoomTheme, state: [String: Value],
                     size: NSSize = NSSize(width: 660, height: 580), localize: @escaping (String) -> String = { $0 },
                     images: LoomImageSource? = nil, media: LoomNativeControlFactory? = nil, natives: Bool = false) -> LoomView {
        let folder = LoomPluginsResources.bundle.url(forResource: "Loom", withExtension: nil)!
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

    private func grantValues(_ reasons: [(String, String)], allowed: Set<String>, bot: LoomPluginManifest.Bot? = nil) -> Value {
        .list(reasons.map { entry in
            let text = permission(entry.0, bot: bot)
            return .record(["id": .string(entry.0), "title": .string(text.title), "explanation": .string(text.explanation),
                            "reason": .string(entry.1), "allowed": .bool(allowed.contains(entry.0))])
        })
    }

    private func consentHeight(detail: String, reasons: [(String, String)], bot: LoomPluginManifest.Bot? = nil) -> CGFloat {
        func lines(_ text: String) -> CGFloat {
            CGFloat(max(1, (text.count + 51) / 52))
        }
        var height: CGFloat = 130 + lines(detail) * 17
        for entry in reasons {
            let text = permission(entry.0, bot: bot)
            height += 34 + 17 + lines(text.explanation) * 15 + lines(entry.1) * 15
        }
        return min(640, height)
    }

    private static func readArchive(_ url: URL) throws -> Data {
        guard url.pathExtension.lowercased() == "loomplugin" else { throw LoomPluginError.invalid("Choose a .loomplugin file") }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw LoomPluginError.invalid("Cannot open plugin file") }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, (0...LoomPluginPackage.maxArchive).contains(Int(info.st_size)) else {
            throw LoomPluginError.invalid("Plugin file is not a bounded archive")
        }
        return try LoomPluginPackage.readFile(fd, size: Int(info.st_size))
    }

    private func format(_ key: String, _ arguments: String...) -> String {
        format(key, arguments: arguments)
    }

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
        if signer.hasPrefix("developer:") { return format("SignedBy", String(signer.dropFirst("developer:".count))) }
        return format("OfficialSigner", String(signer.prefix(16)))
    }

    private func severityText(_ severity: LoomPluginReview.Severity) -> String {
        localize("Plugins.Severity." + severity.key)
    }

    private func errorText(_ error: Error) -> String {
        if error is LoomPluginEngineTooOld { return localize("Plugins.UpdateTelegram") }
        switch error as? LoomPluginInstallFailure {
        case .repositoryUnavailable: return localize("Plugins.RepositoryUnavailable")
        case .repositoryLink: return localize("Plugins.RepositoryLink")
        case .repositorySignature: return localize("Plugins.RepositorySignature")
        case .repositoryPackage: return localize("Plugins.RepositoryPackage")
        case .localSignature: return localize("Plugins.LocalSignature")
        case nil: return format("PreparationFailed", String(error.localizedDescription.prefix(400)))
        }
    }

    private func permission(_ grant: String, bot: LoomPluginManifest.Bot? = nil) -> (title: String, explanation: String) {
        if grant == LoomPluginManifest.botPermission, let bot {
            return (format("Permission.Bot", bot.mention), format("Permission.Bot.Explain", bot.mention))
        }
        if grant == LoomPluginManifest.paymentsPermission, let bot {
            return (format("Permission.PayBot", bot.mention), format("Permission.PayBot.Explain", bot.mention))
        }
        let parts = grant.split(separator: ":", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            let destination = parts[1]
            if parts[0] == "network" {
                return (format("Permission.Network", destination), format("Permission.Network.Explain", destination))
            }
            if parts[0] == LoomPluginManifest.socketPermission {
                return (format("Permission.Socket", destination), format("Permission.Socket.Explain", destination))
            }
            if destination == "*" {
                return (localize("Plugins.Permission.BroadLinks"), localize("Plugins.Permission.BroadLinks.Explain"))
            }
            if destination == "telegram" {
                return (localize("Plugins.Permission.TelegramLinks"), localize("Plugins.Permission.TelegramLinks.Explain"))
            }
            return (format("Permission.Links", destination), format("Permission.Links.Explain", destination))
        }
        let key = "Plugins.Permission." + grant
        let title = localize(key)
        let explanation = localize(key + ".Explain")
        if title != key, explanation != key + ".Explain" { return (title, explanation) }
        let category = grant.split(separator: ".").first.map(String.init) ?? grant
        let categoryKey = "Plugins.Category." + category
        let name = localize(categoryKey)
        let item = name == categoryKey ? grant : name
        return (format("Permission.Read", item), format("Permission.Read.Explain", item))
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
