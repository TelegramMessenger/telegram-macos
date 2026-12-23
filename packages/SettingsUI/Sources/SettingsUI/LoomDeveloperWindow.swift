import Foundation
import PlatformServices
import LoomAppKit; import FoundationUtils
import TelegramContext
import InputDataUI
import AssistantStudio
import Strings

public final class LoomDeveloperWindow: NSObject {
    private static var current: LoomDeveloperWindow?

    private let window: Window
    private let screen: LoomScreenController
    private let workspace: LoomDeveloperWorkspace
    private var closing: PlatformObservation?

    public static func open(context: any AccountContextProtocol) {
        present(context: context)
    }

    public static func openScreen(context: any AccountContextProtocol, id: String?) {
        guard let host = present(context: context) else { return }
        if let id, host.workspace.screens?.host.screen(id) != nil {
            host.workspace.open(LoomDeveloperScreenRunner.key(id))
        }
        _ = host.screen.handle("browse", [.string("screens")])
    }

    private static func onMain<T>(_ body: () -> T) -> T {
        Thread.isMainThread ? body() : DispatchQueue.main.sync(execute: body)
    }

    public static func openDemos(context: any AccountContextProtocol) {
        guard let host = present(context: context) else { return }
        _ = host.screen.handle("browse", [.string("demos")])
    }

    public static func draft(of id: String) -> String? {
        onMain { current?.workspace.draft(of: id) }
    }

    public static func writeDraft(id: String, source: String) -> Bool {
        onMain { current?.workspace.writeDraft(id: id, source: source) ?? false }
    }

    public static func isEditing(screen id: String) -> Bool {
        onMain {
            guard let workspace = current?.workspace, workspace.kind == .screen, let key = workspace.key else { return false }
            return LoomDeveloperKind.id(key) == id
        }
    }

    public static func screenApplied(_ id: String) {
        DispatchQueue.main.async { current?.workspace.screenApplied(id) }
    }

    static var keyWindow: Window? {
        guard let window = current?.window, window.isVisible, window.isKeyWindow else { return nil }
        return window
    }

    static func discardAndClose(_ workspace: LoomDeveloperWorkspace) {
        guard let current, current.workspace === workspace else { return }
        LoomModals.closeAll(in: current.window)
        current.window.closeInterceptor = nil
        current.window.close()
    }

    private static func workspace(for context: any AccountContextProtocol) -> LoomDeveloperWorkspace {
        #if !APP_STORE
        if let shared = LoomDeveloperTools.shared.workspace(for: context) as? LoomDeveloperWorkspace {
            return shared
        }
        #endif
        return LoomDeveloperWorkspace(context: context)
    }

    @discardableResult
    private static func present(context: any AccountContextProtocol) -> LoomDeveloperWindow? {
        if let current {
            current.window.makeKeyAndOrderFront(nil)
            return current
        }
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.title = L.loomDeveloper.title
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 900, height: 520)
        window.name = "Telegram.LoomDeveloper"
        let workspace = Self.workspace(for: context)
        guard let screen = LoomScreens.make(.bundled(id: "developer.workspace", bundle: .module), environment: environment, account: context, media: workspace.controls) as? LoomScreenController else { return nil }
        _ = screen.hostObject("developer.workspace") { workspace }
        workspace.attach(window)
        screen.barHeight = 0
        let host = LoomDeveloperWindow(window: window, screen: screen, workspace: workspace)
        current = host
        window.undoHistory = workspace.history.undoManager
        host.closing = Platform.current.application.observeWindow(window, [.close]) { [weak host] _ in host?.windowClosed() }
        window.closeInterceptor = { [weak host] in
            guard let host, host.workspace.dirty else { return false }
            _ = host.screen.handle("requestClose")
            return true
        }
        screen.onPublish = { [weak host] action in
            if let host, action.asString == "discardAndClose" { discardAndClose(host.workspace) }
        }
        screen._frameRect = window.contentView?.bounds ?? .zero
        window.contentView = screen.view
        window.initSaver()
        host.routeShortcuts()
        screen.viewWillAppear(false)
        screen.viewDidAppear(false)
        window.center()
        window.makeKeyAndOrderFront(nil)
        #if !APP_STORE
        LoomDeveloperTools.shared.windowOpened(workspace)
        #endif
        return host
    }

    static func openSkin(context: any AccountContextProtocol, project: SkinProject) {
        guard let host = present(context: context) else { return }
        host.workspace.open(LoomDeveloperKind.skin.key(project.id), skin: project)
        _ = host.screen.handle("browse", [.string("project")])
    }

    static func updateSkin(_ id: String, _ project: SkinProject?) {
        guard let workspace = current?.workspace, workspace.skin?.id == id else { return }
        workspace.skin = project
        if project == nil { workspace.key = nil }
        else if project?.files[workspace.path] == nil { workspace.path = project?.entry ?? "" }
        workspace.load()
        workspace.publish()
    }

    public static func openProject(context: any AccountContextProtocol, folder: URL) {
        guard let host = present(context: context) else { return }
        host.workspace.open(folder.standardizedFileURL.path)
    }

    public static func showChanges(context: any AccountContextProtocol, folder: URL, title: String, text: String) {
        guard let host = present(context: context) else { return }
        host.workspace.open(folder.standardizedFileURL.path)
        host.workspace.showReadOnly(text, changesOf: title)
    }

    public static func run(projectFolder: URL) {
        _ = current?.screen.handle("externalRun", [.string(projectFolder.standardizedFileURL.path)])
    }

    private init(window: Window, screen: LoomScreenController, workspace: LoomDeveloperWorkspace) {
        self.window = window
        self.screen = screen
        self.workspace = workspace
    }

    private func routeShortcuts() {
        let shortcuts: [(KeyboardKey, PlatformModifierFlags, HandlerPriority, String)] = [
            (.R, [.command], .high, "run"),
            (.Period, [.command], .high, "stop"),
            (.Zero, [.command, .option], .modal, "inspector"),
            (.Zero, [.command], .high, "navigator"),
            (.Y, [.command, .shift], .high, "debug"),
            (.N, [.command], .high, "new"),
            (.K, [.command], .modal, "assistant"),
            (.Escape, [], .low, "escape"),
            (.S, [.command], .medium, "save"),
            (.L, [.command, .shift], .high, "library"),
            (.Return, [.command, .option], .high, "preview"),
        ]
        shortcuts.forEach { key, modifiers, priority, name in
            window.set(handler: { [weak screen] _ in
                screen?.handle("shortcut", [.string(name)]) == true ? .invoked : .rejected
            }, with: self, for: key, priority: priority, modifierFlags: modifiers)
        }
    }

    private func windowClosed() {
        closing?.cancel()
        window.removeAllHandlers(for: self)
        screen.viewWillDisappear(false)
        screen.viewDidDisappear(false)
        window.contentView = nil
        workspace.detach()
        Self.current = nil
        #if !APP_STORE
        LoomDeveloperTools.shared.windowClosed(workspace)
        #endif
    }
}
