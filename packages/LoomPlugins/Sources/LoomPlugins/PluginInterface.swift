import AppKit
import Darwin
import Foundation
import LoomCompiler
import LoomCore
import LoomTelegramAPI
import LoomUI
import UniformTypeIdentifiers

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
    public var settingsChanged: (([String: Value]) -> Void)?
    public static var settingsBundle: Bundle { .module }
    public lazy var settingsImages: LoomImageSource = LoomPluginSettingsImages(registry: runtime.registry)
    public var settingsMedia: LoomNativeControlFactory?
    public let panels: LoomPluginPanels
    public let overlays: LoomPluginOverlays
    public typealias PushPage = (LoomPluginPage) -> Bool
    public var pushPage: PushPage?
    private(set) var modal: LoomPluginModal?
    private(set) var pages: [LoomPluginPage] = []
    private var managerWindow: NSPanel?
    private var managerView: LoomView?
    private(set) var interaction: NSPanel?
    private var writeProposalId: UUID?
    private var pendingDownload: (() -> Void)?
    private var working = false
    private var loadGeneration = 0
    private var error = ""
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
                         primary: self.localize("Plugins.Save"), requiresDirectInput: true) { completion($0?.contains(grant) == true) }
        }
        runtime.confirmWrite = { [weak self] proposal, authority, done in
            guard let self else { done(nil); return }
            self.presentWriteConfirmation(proposal, authority: authority, done: done)
        }
        runtime.cancelWriteConfirmation = { [weak self] id in
            guard let self, self.writeProposalId == id, let sheet = self.interaction else { return }
            sheet.sheetParent?.endSheet(sheet, returnCode: .cancel)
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
            if let self, !self.runtime.available, let sheet = self.interaction {
                sheet.sheetParent?.endSheet(sheet, returnCode: .cancel)
            }
            self?.reload()
            self?.refreshOverlays()
            self?.didChange?()
        }
        runtime.didInvalidate = { [weak self] id in
            guard let self, self.runtime.registry.record(id) == nil else { return }
            self.panels.removePlacements(plugin: id)
        }
    }

    deinit {
        pendingDownload?()
        if let interaction { interaction.sheetParent?.endSheet(interaction, returnCode: .cancel) }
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
        } catch { self.error = error.localizedDescription; show() }
    }

    private func surfaceChrome(_ record: LoomPluginRecord, title: String, width: CGFloat, closeTitle: String, inset: CGFloat) -> LoomView {
        let icon = runtime.registry.icon(record.manifest.id, digest: record.digest) == nil ? "" : "plugin-icon:" + record.manifest.id + ":" + record.digest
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
        guard item.point == .tab, runtime.available, let record = runtime.registry.record(item.pluginID),
              let session = try? runtime.open(item, context: .tab) else { return nil }
        let frame = CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - LoomPluginSurfaceView.chromeHeight))
        guard let view = session.makeView(theme: theme(), locale: locale(), frame: frame) else {
            session.cancel()
            return nil
        }
        let chrome = surfaceChrome(record, title: item.title, width: size.width, closeTitle: "", inset: leadingInset)
        let surface = LoomPluginSurfaceView(session: session, pluginView: view, chrome: chrome)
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
        let size = item.point == .modal ? LoomPluginModal.size(within: parent.frame)
            : (parent.contentView?.bounds.size ?? parent.frame.size)
        guard let view = session.makeView(theme: theme(), locale: locale(),
                                          frame: CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - LoomPluginSurfaceView.chromeHeight))) else {
            session.cancel()
            return false
        }
        let chrome = surfaceChrome(record, title: item.title, width: size.width, closeTitle: localize("Plugins.Close"), inset: 0)
        let surface = LoomPluginSurfaceView(session: session, pluginView: view, chrome: chrome)
        surface.onClose = { [weak session] in session?.cancel() }
        if item.point == .modal {
            let modal = LoomPluginModal(surface: surface, title: record.manifest.name, parent: parent)
            modal.onClose = { [weak session] in session?.cancel() }
            self.modal = modal
            session.onCancel = { [weak self, weak modal] in self?.closeModal(modal) }
            modal.show()
            return true
        }
        surface.autoresizingMask = [.width, .height]
        let page = LoomPluginPage(title: item.title, view: surface)
        pages.append(page)
        session.onCancel = { [weak self, weak page] in self?.closePage(page) }
        guard pushPage?(page) == true else {
            session.cancel()
            return false
        }
        return true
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

    public func inputAccessory(for peer: LoomPluginPeer, prefix: String)
        -> (view: NSView, updatePrefix: (String) -> Void, isActive: () -> Bool, close: () -> Void)? {
        let context = LoomPluginContext.chatInputAccessory(peer: peer, prefix: prefix)
        guard let item = runtime.contributions(context).first,
              let session = try? runtime.open(item, context: context),
              let view = session.makeView(theme: theme(), frame: CGRect(x: 0, y: 0, width: 390, height: 44)) else {
            return nil
        }
        return (view, { session.reinvoke(.chatInputAccessory(peer: peer, prefix: $0)) }, { session.active }, { session.cancel() })
    }

    private func accessorySessions() -> [LoomPluginSession] {
        runtime.registry.records.flatMap { runtime.sessions(plugin: $0.manifest.id) }
            .filter { $0.context.point == .chatInputAccessory }
    }

    public func header(for peer: LoomPluginPeer) -> NSView? {
        let buttons = Array(runtime.contributions(.chatHeader(peer)).prefix(2))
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
        if let interaction { interaction.sheetParent?.endSheet(interaction, returnCode: .cancel) }
        managerWindow?.orderOut(nil)
        panels.closeAll()
        closeSurfaces()
        reload()
    }

    public func updateTheme() {
        let context = LoomUIContext(theme: theme(), localize: localize)
        managerView?.update(theme: context)
        (interaction?.contentView as? LoomView)?.update(theme: context)
        panels.updateTheme()
        overlays.updateTheme()
        modal?.surface.retheme(context.theme)
        for page in pages { page.view.retheme(context.theme) }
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
            lines.append("• " + permission(entry.id).title)
        }
        lines.append(format("Risk.Title", severityText(severity)))
        return lines.joined(separator: "\n")
    }

    public func confirmAction(heading: String, detail: String, primary: String, completion: @escaping (Bool) -> Void) {
        guard runtime.available else { completion(false); return }
        confirm(heading: heading, detail: detail, reasons: [], primary: primary, requiresDirectInput: true) { completion($0 != nil) }
    }

    public func handleSettingsAction(_ action: String, args: [Value]) {
        guard runtime.available else { return }
        let id = args.first?.asString ?? ""
        do {
            switch action {
            case "add":
                guard !working else { return }
                browseRepository()
            case "enable":
                guard let record = runtime.registry.record(id) else { return }
                try runtime.registry.setEnabled(!record.enabled, plugin: id)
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
                        reasons: [], primary: localize("Plugins.Uninstall"), requiresDirectInput: true) { [weak self] grants in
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
                        reasons: [], primary: localize("Plugins.EditInDeveloper"), requiresDirectInput: true) { [weak self] grants in
                    guard let self, grants != nil, self.runtime.registry.record(id)?.sameIdentity(as: record) == true else { return }
                    editInDeveloper(id)
                }
            case "restore":
                guard let record = runtime.registry.record(id), record.origin != nil else { return }
                confirm(heading: format("RestoreTitle", record.manifest.name), detail: localize("Plugins.RestoreBody"),
                        reasons: [], primary: localize("Plugins.Restore"), requiresDirectInput: true) { [weak self] grants in
                    guard let self, grants != nil, self.runtime.registry.record(id)?.sameIdentity(as: record) == true else { return }
                    self.restoreOriginal(id, useUpdate: false)
                }
            case "useUpdate":
                guard let record = runtime.registry.record(id), let update = record.origin?.update else { return }
                confirm(heading: format("UseUpdateTitle", record.manifest.name, update.version.description), detail: localize("Plugins.UseUpdateBody"),
                        reasons: [], primary: localize("Plugins.UseUpdate"), requiresDirectInput: true) { [weak self] grants in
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
            default: break
            }
        } catch { report(error) }
    }

    public func refresh() { reload() }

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
            let view = Self.view("plugin.copyUpdate", theme: self.theme(), state: [
                "heading": .string(self.format("CopyUpdateTitle", record.manifest.name)),
                "detail": .string(self.format("CopyUpdateBody", update.version.description)),
                "changesTitle": .string(self.localize("Plugins.ShowChanges")),
                "switchTitle": .string(self.localize("Plugins.UseUpdate")),
                "keepTitle": .string(self.localize("Plugins.KeepEditing"))
            ], size: NSSize(width: 480, height: 190), localize: self.localize)
            self.sheet(view, requiresDirectInput: true) { [weak self] action, _ in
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
        error = ""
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
            let titles = plugin.grants.sorted().map { permission($0).title }
            let reasons = id == selectedJournal ? runtime.registry.permissionReasons(id, locale: locale()) : [:]
            return Value.record([
                "id": .string(id), "name": .string(plugin.manifest.name),
                "initial": .string(String(plugin.manifest.name.prefix(1)).uppercased()),
                "icon": .string(runtime.registry.icon(id, digest: plugin.digest) == nil ? "" : "plugin-icon:" + id + ":" + plugin.digest),
                "publisher": .string(format("PublisherVersion", plugin.manifest.author, plugin.manifest.version.description)),
                "signer": .string(signerText(plugin.signer)),
                "places": .string(id == selectedJournal ? installationPlaces(plugin.manifest) : ""),
                "enabled": .bool(plugin.enabled), "notice": .string(plugin.notice ?? ""),
                "origin": .string(origin?(id) ?? ""), "undoable": .bool(undo != nil && origin?(id) != nil),
                "editable": .bool(editInDeveloper != nil && origin?(id) == nil), "modified": .bool(plugin.origin != nil),
                "editedFrom": .string(plugin.origin.map { format("EditedFrom", $0.version.description, signerText($0.signer)) } ?? ""),
                "pendingUpdate": .string(plugin.origin?.update.map { format("CopyUpdateNotice", plugin.manifest.name, $0.version.description) } ?? ""),
                "updateDismissed": .bool(plugin.origin?.update?.dismissed == true),
                "granted": .string(titles.isEmpty ? localize("Plugins.NoGranted") : format("Granted", titles.joined(separator: ", "))),
                "grants": permissionValues(plugin.manifest, allowed: plugin.grants, reasons: reasons),
                "requiredExplanation": .string(requiredExplanation(plugin.manifest.requiredGrants.subtracting(plugin.grants))),
                "pages": .list((pages[id] ?? []).map { .record(["id": .string($0.entryID), "title": .string($0.title)]) })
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
            "error": .string(error), "busy": .bool(working), "available": .bool(runtime.available)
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
        self.error = errorText(error)
        reload()
    }

    private func browseRepository() {
        let view = Self.view("plugin.url", theme: theme(), state: [:], size: NSSize(width: 420, height: 520), localize: localize, media: settingsMedia)
        var entries: [LoomPluginRepository.Entry]?
        var visible: [LoomPluginRepository.Entry] = []
        var request: (() -> Void)?
        var loadError: String?
        var query = ""
        let publish = { [weak self, weak view] in
            guard let self, let view, let repository = self.repository, let entries else { return }
            do {
                visible = Array(try repository.query(query, in: entries).prefix(100))
                view.publish("results", .list(visible.map { entry in
                    .record(["id": .string(entry.id), "name": .string(entry.name),
                             "publisher": .string(self.format("PublisherVersion", entry.author, entry.version.description))])
                }))
                view.publish("error", .string(""))
            } catch {
                visible = []
                view.publish("results", .list([]))
                view.publish("error", .string(self.errorText(error)))
            }
        }
        sheet(view, update: { [weak view] action, args in
            switch action {
            case "search":
                query = args.first?.asString ?? ""
                if let loadError { view?.publish("error", .string(loadError)) }
                else { publish() }
                return true
            case "choose":
                return !visible.contains { $0.id == args.first?.asString }
            default:
                return false
            }
        }) { [weak self] action, args in
            request?()
            guard let self else { return }
            if action == "file" { self.chooseSignedFile() }
            if action == "choose", let repository = self.repository,
               let entry = visible.first(where: { $0.id == args.first?.asString }) {
                self.download(entry, from: repository)
            }
        }
        guard interaction?.contentView === view else { return }
        guard let repository else {
            loadError = errorText(LoomPluginInstallFailure.repositoryUnavailable)
            view.publish("error", .string(loadError ?? ""))
            view.publish("loading", .bool(false))
            return
        }
        request = repository.index { [weak self, weak view] result in
            guard let self, let view, self.interaction?.contentView === view else { return }
            view.publish("loading", .bool(false))
            switch result {
            case let .success(values):
                entries = values
                publish()
            case let .failure(error):
                let message = self.errorText((error as? LoomPluginInstallFailure) ?? .repositoryUnavailable)
                loadError = message
                view.publish("error", .string(message))
            }
        }
        _ = view.focusField(id: "query")
    }

    private func chooseSignedFile() {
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
            self?.install(url)
        }
    }

    package func download(_ entry: LoomPluginRepository.Entry, from repository: LoomPluginRepository) {
        guard runtime.available, !working else { return }
        error = ""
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

    private func startLoad(_ load: @escaping () throws -> LoomPluginPackage) {
        error = ""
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
        let view: LoomView
        let firstResponder: NSView?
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
        func confirmationPhrase() -> String? {
            assessment.severity >= .high ? phrase : nil
        }
        let selectionState: () -> [String: Value] = { [weak self] in
            guard let self else { return [:] }
            return [
                "severity": .string(self.format("Risk.Title", self.severityText(assessment.severity))),
                "severe": .bool(assessment.severity >= .high),
                "phrase": .string(confirmationPhrase() ?? ""),
                "accepted": .bool(consent.canInstall(phrase: confirmationPhrase())),
                "requiredExplanation": .string(self.requiredExplanation(consent.missingRequired)),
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
            "primary": .string(localize(isUpdate ? "Plugins.Update" : "Plugins.Install")),
            "points": .string(installationPlaces(manifest)),
            "targets": .string(review.targets.isEmpty ? "" : format("Destinations", review.targets.sorted().joined(separator: ", "))),
            "referenced": .list(review.referenced.sorted().map(Value.string)),
            "observed": .list(review.observed.sorted().map(Value.string))
        ]) { _, value in value }
        var updateButton: ((Bool) -> Void)?
        let confirmation = LoomPluginConfirmationControl(label: localize("Plugins.TypePhrase")) { input in
            consent.type(input)
            updateButton?(consent.canInstall(phrase: confirmationPhrase()))
        }
        let view = Self.view("plugin.install", theme: theme(), state: state, size: NSSize(width: 560, height: 630), localize: localize,
                             media: { element, _ in element.style.image == "plugin:confirmation" ? confirmation : nil })
        updateButton = { [weak view] allowed in view?.publish("accepted", .bool(allowed)) }
        let update: (String, [Value]) -> Bool = { [weak view] action, args in
            if action == "toggle", let grant = args.first?.asString, consent.offered.contains(grant) {
                consent.toggle(grant)
                confirmation.field.string = ""
                assessment = review.assessment(for: consent.grants)
                for (name, value) in selectionState() { view?.publish(name, value) }
                return true
            }
            return action == "accept" && !consent.canInstall(phrase: confirmationPhrase())
        }
        return ReviewSheet(view: view, firstResponder: confirmationPhrase() == nil ? nil : confirmation.field, update: update,
                           acceptedGrants: { consent.canInstall(phrase: confirmationPhrase()) ? consent.grants : nil })
    }

    private func presentReview(_ plan: LoomPluginInstall, review: LoomPluginReview, attribution: String?,
                               completion: @escaping (Result<Set<String>, Error>) -> Void) {
        let presentation = makeReviewSheet(plan, review: review, attribution: attribution)
        let reopened = panels.openEntries(for: plan.package.manifest.id)
        sheet(presentation.view, requiresDirectInput: true, firstResponder: presentation.firstResponder,
              update: presentation.update) { [weak self] action, _ in
            guard action == "accept", let grants = presentation.acceptedGrants(), let self, self.runtime.available else {
                completion(.failure(action == "cancel" && self?.runtime.available == true ? InstallCancelled.declined : .unavailable))
                return
            }
            do {
                try self.runtime.registry.install(plan, consent: grants)
                if plan.keepsEdits { self.announceKeptEdits(plan.package.manifest.id) }
                for (item, context) in reopened {
                    if let updated = self.runtime.contributions(context).first(where: { $0.pluginID == item.pluginID && $0.entryID == item.entryID }) {
                        self.present(updated, context: context)
                    }
                }
                completion(.success(grants))
            } catch { completion(.failure(error)) }
        }
    }

    private func presentMutationConfirmation(plugin: String, title: String, primary: String, fields: [TelegramWritePreviewField],
                                             done: @escaping (Bool) -> Void) {
        guard interaction == nil, let parent else { done(false); return }
        let view = Self.view("plugin.writeConfirm", theme: theme(), state: [
            "heading": .string(title),
            "pluginName": .string(plugin),
            "primary": .string(primary),
            "fields": Self.previewRecords(fields)
        ], size: NSSize(width: 500, height: 420))
        sheet(view, preferredHost: parent, requiresDirectInput: true) { action, _ in done(action == "confirm") }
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
        guard interaction == nil, let parent else { done(nil); return }
        let undoNote: String
        if proposal.operation == .undo {
            undoNote = "Reverting a previous action cannot itself be undone."
        } else if proposal.isUndoable {
            undoNote = "This action is recorded in the journal and can be undone within 5 minutes."
        } else {
            undoNote = "This action is recorded in the journal and cannot be undone."
        }
        let previewHeight: CGFloat = (proposal.exactPreviewText?.isEmpty == false) ? 180 : 0
        let height = min(560, 220 + previewHeight + CGFloat(proposal.fields.count) * 44)
        let view = Self.view(
            "plugin.writeConfirm",
            theme: theme(),
            state: [
                "heading": .string(proposal.title),
                "pluginName": .string(proposal.pluginName),
                "permission": .string(proposal.permission.rawValue),
                "target": .string(proposal.targetTitle),
                "preview": .string(proposal.exactPreviewText ?? ""),
                "fields": Self.previewRecords(proposal.fields),
                "undoNote": .string(undoNote),
                "destructive": .bool(proposal.isDestructive),
            ],
            size: NSSize(width: 500, height: height)
        )
        writeProposalId = proposal.id
        sheet(view, preferredHost: parent, requiresDirectInput: true) { [weak self] action, _ in
            self?.writeProposalId = nil
            if action == "confirm" {
                done(proposal.approve(hostAuthority: authority))
            } else {
                done(nil)
            }
        }
    }

    private func confirm(heading: String, detail: String, reasons: [(String, String)],
                         primary: String, requiresDirectInput: Bool = false, complete: @escaping (Set<String>?) -> Void) {
        let offered = Set(reasons.map(\.0))
        var grants: Set<String> = []
        let view = Self.view("plugin.consent", theme: theme(),
                             state: ["heading": .string(heading), "detail": .string(detail), "primary": .string(primary),
                                     "grants": grantValues(reasons, allowed: grants), "cancelTitle": .string(localize("Plugins.Cancel"))],
                             size: NSSize(width: 500, height: consentHeight(detail: detail, reasons: reasons)), localize: localize)
        sheet(view, requiresDirectInput: requiresDirectInput, update: { [weak view] action, args in
            guard action == "toggle", let id = args.first?.asString, offered.contains(id) else { return false }
            if !grants.insert(id).inserted { grants.remove(id) }
            view?.publish("grants", self.grantValues(reasons, allowed: grants))
            return true
        }) { action, _ in complete(action == "accept" ? grants : nil) }
    }

    private func sheet(_ view: LoomView, preferredHost: NSWindow? = nil, requiresDirectInput: Bool = false,
                       firstResponder: NSView? = nil, update: ((String, [Value]) -> Bool)? = nil, done: @escaping (String, [Value]) -> Void) {
        let fallbackWindow = requiresDirectInput ? parent : NSApp.keyWindow ?? parent
        guard runtime.available, interaction == nil,
              let host = preferredHost ?? (managerWindow?.isVisible == true ? managerWindow : fallbackWindow),
              host.attachedSheet == nil else { done("unavailable", []); return }
        let sheet = LoomPluginWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.verifiesDirectInput = requiresDirectInput
        sheet.contentView = view
        sheet.initialFirstResponder = firstResponder
        interaction = sheet
        var result = ("cancel", [Value]())
        view.onEmit = { [weak host, weak sheet] action, args in
            guard let host, let sheet else { return }
            if requiresDirectInput && Self.directInputActions.contains(action) && !sheet.handlingDirectInput { return }
            guard update?(action, args) != true else { return }
            result = (action, args)
            host.endSheet(sheet, returnCode: .OK)
        }
        host.beginSheet(sheet) { [weak self, weak view] response in
            view?.onEmit = nil
            self?.interaction = nil
            if response == .cancel || self?.runtime.available != true { done("cancel", []) }
            else { done(result.0, result.1) }
        }
    }

    private static let directInputActions: Set<String> = ["accept", "confirm", "toggle", "changes", "switch", "keep"]

    static func view(_ id: String, theme: LoomTheme, state: [String: Value],
                     size: NSSize = NSSize(width: 660, height: 580), localize: @escaping (String) -> String = { $0 },
                     images: LoomImageSource? = nil, media: LoomNativeControlFactory? = nil) -> LoomView {
        let folder = LoomPluginsResources.bundle.url(forResource: "Loom", withExtension: nil)!
        let url = folder.appendingPathComponent(id + ".loomb")
        let doc: Document
        if let data = try? Data(contentsOf: url), let compiled = try? Document(data: data, limits: .bundled) {
            doc = compiled
        } else {
            let source = try! String(contentsOf: folder.appendingPathComponent(id + ".loom"), encoding: .utf8)
            doc = try! LoomCompiler.compile(source, trust: .app)
        }
        return LoomView(document: doc, context: LoomUIContext(theme: theme, localize: localize), initialState: state,
                        frame: CGRect(origin: .zero, size: size), images: images, media: media, trust: .app)
    }

    private func grantValues(_ reasons: [(String, String)], allowed: Set<String>) -> Value {
        .list(reasons.map { entry in
            let text = permission(entry.0)
            return .record(["id": .string(entry.0), "title": .string(text.title), "explanation": .string(text.explanation),
                            "reason": .string(entry.1), "allowed": .bool(allowed.contains(entry.0))])
        })
    }

    private func consentHeight(detail: String, reasons: [(String, String)]) -> CGFloat {
        func lines(_ text: String) -> CGFloat {
            CGFloat(max(1, (text.count + 51) / 52))
        }
        var height: CGFloat = 130 + lines(detail) * 17
        for entry in reasons {
            let text = permission(entry.0)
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
        switch error as? LoomPluginInstallFailure {
        case .repositoryUnavailable: return localize("Plugins.RepositoryUnavailable")
        case .repositoryLink: return localize("Plugins.RepositoryLink")
        case .repositorySignature: return localize("Plugins.RepositorySignature")
        case .repositoryPackage: return localize("Plugins.RepositoryPackage")
        case .localSignature: return localize("Plugins.LocalSignature")
        case nil: return format("PreparationFailed", String(error.localizedDescription.prefix(400)))
        }
    }

    private func permission(_ grant: String) -> (title: String, explanation: String) {
        let parts = grant.split(separator: ":", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            let destination = parts[1]
            if parts[0] == "network" {
                return (format("Permission.Network", destination), format("Permission.Network.Explain", destination))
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

    private func requiredExplanation(_ missing: Set<String>) -> String {
        guard let grant = missing.min() else { return "" }
        return format("RequiresPermission", permission(grant).title)
    }

    private func permissionValues(_ manifest: LoomPluginManifest, allowed: Set<String>, reasons: [String: String], unused: Set<String> = []) -> Value {
        .list(manifest.permissions.sorted { $0.id < $1.id }.map { entry in
            let text = permission(entry.id)
            return .record(["id": .string(entry.id), "title": .string(text.title), "explanation": .string(text.explanation),
                            "reason": .string(format("PublisherReason", manifest.author, reasons[entry.id] ?? entry.reason)),
                            "required": .bool(entry.required), "allowed": .bool(allowed.contains(entry.id)),
                            "unused": .bool(unused.contains(entry.id))])
        })
    }
}
