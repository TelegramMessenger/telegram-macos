import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import AssistantStudio
import KeyboardKey
import LoomCore
import LoomUI

public final class LoomDeveloperWindow: NSObject, NSWindowDelegate {
    private static var current: LoomDeveloperWindow?

    private let window: Window
    private let screen: LoomScreenController
    private let undo: UndoManager
    private let workspace: LoomDeveloperWorkspace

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
        let (libraries, media, workspace) = LoomDeveloperLoomLibrary.make(context: context, window: window)
        guard let screen = LoomScreens.make(.bundled(id: "developer.workspace", bundle: .module), environment: environment, account: context, libraries: libraries, media: media) as? LoomScreenController else { return nil }
        screen.bar = NavigationBarStyle(height: 0)
        let host = LoomDeveloperWindow(window: window, screen: screen, undo: workspace.history.undoManager, workspace: workspace)
        current = host
        window.delegate = host
        screen._frameRect = window.contentView?.bounds ?? .zero
        window.contentView = screen.view
        window.initSaver()
        host.routeShortcuts()
        screen.viewWillAppear(false)
        screen.viewDidAppear(false)
        window.center()
        window.makeKeyAndOrderFront(nil)
        #if !APP_STORE
        workspace.startBridge()
        #endif
        return host
    }

    public static func openProject(context: any AccountContextProtocol, folder: URL) {
        guard let host = present(context: context) else { return }
        host.workspace.open(folder.standardizedFileURL.path)
    }

    public static func showChanges(context: any AccountContextProtocol, folder: URL, title: String, text: String) {
        guard let host = present(context: context) else { return }
        host.workspace.open(folder.standardizedFileURL.path)
        host.workspace.showReadOnly(text, notice: L.loomDeveloper.editedCopyChanges(title))
    }

    public static func run(projectFolder: URL) {
        _ = current?.screen.handle("externalRun", [.string(projectFolder.standardizedFileURL.path)])
    }

    private init(window: Window, screen: LoomScreenController, undo: UndoManager, workspace: LoomDeveloperWorkspace) {
        self.undo = undo
        self.window = window
        self.screen = screen
        self.workspace = workspace
    }

    private func routeShortcuts() {
        let shortcuts: [(KeyboardKey, NSEvent.ModifierFlags, HandlerPriority, String)] = [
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

    public func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        undo
    }

    public func windowWillClose(_ notification: Notification) {
        #if !APP_STORE
        workspace.bridge?.stop()
        workspace.bridge = nil
        #endif
        window.removeAllHandlers(for: self)
        screen.viewWillDisappear(false)
        screen.viewDidDisappear(false)
        window.contentView = nil
        Self.current = nil
    }
}
