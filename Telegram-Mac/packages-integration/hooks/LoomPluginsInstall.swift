import Foundation
import AIAssistantUI
import TelegramUtils
import AppWiring
import AssistantStudio
import AudioDecodeXPC
import InputDataUI
import LocalAgent
import LoomCore
import LoomPlugins
import PlatformServices
import SettingsUI
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore

extension TelegramLoomPlugins {
    static func activate(_ application: AuthorizedApplicationContext?, passcode: Signal<Bool, NoError>) {
        LoomPluginPackage.isolatedAudioDecoder = { data, ext, _ in
            try decodeAudioViaXPC(data: data, fileExtension: ext)
        }
        activate(application?.context, passcode: passcode, host: TelegramLoomPluginHost(
            publisherKey: Bundle.main.object(forInfoDictionaryKey: "LoomPluginPublisherKey") as? String,
            repositoryURL: Bundle.main.object(forInfoDictionaryKey: "LoomPluginRepositoryURL") as? String,
            previousRunCrashed: AppDelegate.previousRunCrashed, loadsAtStart: watchesDevelopmentFolder,
            dock: { [weak application] content, peer in application?.setLoomPluginDock(content, peer: peer) ?? false },
            refreshSurfaces: { [weak application] in application?.refreshLoomPluginSurfaces() },
            overlayColumns: { [weak application] in application?.loomPluginOverlayColumns },
            selectTab: { [weak application] item in application?.selectLoomPluginTab(item) ?? false },
            telegramLinkAllowed: { url in
                let link = url.absoluteString
                return LocalAgentActionDispatcher.appLinkProblem(link) == nil && LocalAgentActionDispatcher.chatAppLinkProblem(link) == nil
            },
            checkForUpdates: {
                #if APP_STORE
                if let url = URL(string: "macappstore://apps.apple.com/app/id747648890") { _ = Platform.current.workspace.open(url) }
                #else
                (Platform.current.application.delegate as? AppDelegate)?.checkForUpdates("")
                #endif
            },
            prepare: { root in
                let studio = try AssistantStudio.prepare(root: studioRoot(root))
                return { [weak application] account in
                    if let application { account.companion = TelegramLoomPluginStudio(account, context: application.context, root: root, prepared: studio) }
                }
            }))
    }

    private static var watchesDevelopmentFolder: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["TG_PLUGIN_DEV_FOLDER"]?.isEmpty == false
        #else
        return false
        #endif
    }

    static func addonTool(_ name: String, _ params: [String: Any], context: AccountContext, completion: @escaping ([String: Any]) -> Void) {
        guard LoomPlatform.supportsUntrustedContent else {
            completion(["ok": false, "error": "Add-ons need macOS 10.15 or later", "kind": "unavailable"])
            return
        }
        guard isActive(context) else {
            completion(["ok": false, "error": "Telegram can't build add-ons without an active account", "kind": "unavailable"])
            return
        }
        load(for: context) { service in
            guard let studio = service?.studio else {
                completion(["ok": false, "error": "Telegram can't build add-ons until an account is open and unlocked", "kind": "unavailable"])
                return
            }
            studio.call(name, params, completion: completion)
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
        load(for: context) { service in
            completion(service.flatMap { $0.runtime.available ? $0.studio : nil })
        }
    }

    private static func decodeAudioViaXPC(data: Data, fileExtension: String) throws -> Data {
        do {
            return try AudioDecodeClient.shared.decodeSync(data, fileExtension: fileExtension)
        } catch IsolatedServiceError.rejected, IsolatedServiceError.invalidRequest {
            throw LoomPluginError.invalid("Sound could not be decoded")
        } catch {
            throw LoomPluginError.unavailable("Audio decode service failed")
        }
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
        LoomDeveloperHooks.assistantContents = { context, window, request in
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
            return AIAssistantEmbeddedChat.contents(context: context, window: window as? AssistantWindow ?? context.window.native(), key: request.key, title: request.title, place: "Loom Developer", attachment: attachment, newChat: request.newChat, greeting: request.greeting)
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
        load(for: context) { service in
            completion(service.flatMap { $0.runtime.available ? $0.interface : nil })
        }
    }

    static func studioRoot(_ root: URL) -> URL {
        root.deletingLastPathComponent().appendingPathComponent("assistant-studio", isDirectory: true)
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

private final class TelegramLoomPluginStudio {
    let studio: AssistantStudio
    private let presenter: TelegramStudioPresenter
    private weak var account: TelegramLoomPluginAccount?
    private weak var context: AccountContext?
    #if DEBUG
    private var developmentFolderWatch: LoomDeveloperFolderWatch?
    #endif

    init(_ account: TelegramLoomPluginAccount, context: AccountContext, root: URL, prepared: AssistantStudio.Prepared) {
        let registry = account.runtime.registry, pluginRuntime = account.runtime, pluginInterface = account.interface
        self.account = account
        self.context = context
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
        let studio = AssistantStudio(environment: studioEnvironment, prepared: prepared)
        self.studio = studio
        pluginInterface.origin = { [weak studio] in studio?.origin(of: $0) }
        presenter.didInstall = { [weak account, weak context] manifest in
            guard let account, let context, account.runtime.available else { return }
            LoomAppUI.toast(L.plugins.studioInstalled(manifest.name), button: L.plugins.showInSettings, for: context.window, callback: { [weak account] _ in
                guard let account, account.runtime.available, account.runtime.registry.record(manifest.id) != nil else { return }
                account.interface.handleSettingsAction("details", args: [.string(manifest.id)])
                account.showSettings()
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
        #if DEBUG
        watchDevelopmentFolder()
        #endif
    }

    #if DEBUG
    deinit { developmentFolderWatch?.stop() }
    #endif

    func editInDeveloper(_ id: String, completion: ((Result<LoomDeveloperProject, Error>) -> Void)?) {
        guard let context, let account, account.runtime.available else {
            completion?(.failure(LoomPluginError.unavailable("Plugins are unavailable right now")))
            return
        }
        let projects = LoomDeveloperProjects(root: LoomDeveloperHooks.root())
        guard account.interface.copyingPlugins.insert(id).inserted else {
            completion?(.failure(LoomPluginError.unavailable("Plugins are unavailable right now")))
            return
        }
        LoomDeveloperEditedCopy.open(id, registry: account.runtime.registry, projects: projects) { [weak account, weak context] result in
            guard let account else { return }
            account.interface.copyingPlugins.remove(id)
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
        guard let runtime = account?.runtime, runtime.available, let record = runtime.registry.record(id), let origin = record.origin,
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

    #if DEBUG
    private func watchDevelopmentFolder() {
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
}

private extension TelegramLoomPluginAccount {
    var studio: AssistantStudio? { (companion as? TelegramLoomPluginStudio)?.studio }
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
