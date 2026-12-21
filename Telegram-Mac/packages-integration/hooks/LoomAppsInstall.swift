#if !APP_STORE
import AppKit
import HiddenChats
import InputDataUI
import LoomAppsBridge
import LoomAppsCore
import LoomCore
import LoomTelegramAPI
import TelegramCoreBackend
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import LoomAppKit

enum TelegramLoomApps {
    private static var manager: LoomAppsManager?
    private static weak var context: AccountContext?
    private static var locked = false
    private static var consentPending = false
    private static let passcodeDisposable = MetaDisposable()
    private static let themeDisposable = MetaDisposable()
    private static let menu = TelegramLoomAppsMenu()
    private static var menuItem: NSMenuItem?

    private static var visible: Bool {
        guard let manager else { return false }
        #if DEBUG
        return true
        #else
        return UserDefaults.standard.bool(forKey: "LoomAppsEnabled") || !manager.store.list().isEmpty
        #endif
    }

    static func activate(_ application: AuthorizedApplicationContext?, passcode: Signal<Bool, NoError>) {
        shutdown()
        guard let application else { return }
        let context = application.context
        self.context = context
        let visibility = HiddenChatsContext.context(for: context.account)
        let root = URL(fileURLWithPath: context.account.basePath).appendingPathComponent("loom-apps", isDirectory: true)
        let hooks = LoomAppsHooks(readBackend: { [weak context] in
            guard let context, !locked else { return nil }
            return context.loomTelegramReadBackend(visibility: visibility.visibility)
        }, writeBackend: { [weak context] in
            guard let context, !locked else { return nil }
            return LoomTelegramEngineWriteBackend(engine: context.engine)
        }, confirmer: { manifest in
            TelegramLoomAppWriteConfirmer(title: manifest.title)
        }, isPeerVisible: { peer in
            isVisible(peer, visibility)
        }, openChat: { peer, message in
            openChat(peer, message, visibility: visibility)
        }, isDark: {
            theme.colors.isDark
        }, consent: { manifest, missing, done in
            askConsent(manifest, missing, done)
        })
        let manager = LoomAppsManager(store: LoomAppStore(root: root), hooks: hooks)
        manager.onChange = { updateMenu() }
        self.manager = manager
        LoomDeveloperHooks.appTool = { name, params, completion in
            guard let manager = TelegramLoomApps.manager else {
                return completion(["ok": false, "error": "Open a Telegram account first."])
            }
            guard !locked else { return completion(["ok": false, "error": "Telegram is locked with a passcode."]) }
            LoomAppsTool.perform(name, params, manager: manager) { output in
                updateMenu()
                completion(output)
            }
        }
        passcodeDisposable.set((passcode |> deliverOnMainQueue).start(next: { value in
            locked = value
            if value { TelegramLoomApps.manager?.stopAll() }
        }))
        themeDisposable.set((themeSignal |> deliverOnMainQueue).start(next: { _ in
            TelegramLoomApps.manager?.setDark(theme.colors.isDark)
        }))
        updateMenu()
    }

    static func shutdown() {
        passcodeDisposable.set(nil)
        themeDisposable.set(nil)
        manager?.stopAll()
        manager = nil
        context = nil
        locked = false
        LoomDeveloperHooks.appTool = nil
        updateMenu()
    }

    private static func isVisible(_ peer: TelegramReadPeerID, _ visibility: HiddenChatsContext) -> Bool {
        guard visibility.isLoaded, !visibility.current.isPrivate,
              peer.namespace != Namespaces.Peer.SecretChat._internalGetInt32Value() else { return false }
        let peerId = PeerId(namespace: ._internalFromInt32Value(peer.namespace), id: ._internalFromInt64Value(peer.id))
        return visibility.current.isVisible(peerId)
    }

    private static func openChat(_ peer: String, _ message: String?, visibility: HiddenChatsContext) -> Bool {
        guard let context, !locked, let parsed = TelegramReadPeerID(peer), isVisible(parsed, visibility) else { return false }
        let peerId = PeerId(namespace: ._internalFromInt32Value(parsed.namespace), id: ._internalFromInt64Value(parsed.id))
        let navigation = context.bindings.rootNavigation()
        if let message, let target = TelegramReadMessageID(message), target.peer == parsed {
            let messageId = MessageId(peerId: peerId, namespace: target.namespace, id: target.id)
            navigateToChat(navigation: navigation, context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId, string: nil))
        } else {
            navigateToChat(navigation: navigation, context: context, chatLocation: .peer(peerId))
        }
        Platform.current.application.activate(ignoringOtherApps: true)
        context.window.makeKeyAndOrderFront(nil)
        return true
    }

    private static func askConsent(_ manifest: LoomAppManifest, _ missing: Set<String>, _ done: @escaping (Bool) -> Void) {
        guard !consentPending, !locked else { return done(false) }
        consentPending = true
        let alert = NSAlert()
        alert.messageText = L.loomApps.consentTitle(manifest.title)
        alert.informativeText = L.loomApps.consentText(missing.sorted().joined(separator: ", "))
        alert.addButton(withTitle: L.loomApps.allow)
        alert.addButton(withTitle: L.modal.cancel)
        present(alert) { accepted in
            consentPending = false
            done(accepted && !locked)
        }
    }

    fileprivate static func present(_ alert: NSAlert, done: @escaping (Bool) -> Void) {
        Platform.current.application.activate(ignoringOtherApps: true)
        if let window = context?.window, window.attachedSheet == nil {
            window.makeKeyAndOrderFront(nil)
            alert.beginSheetModal(for: window) { done($0 == .alertFirstButtonReturn) }
        } else {
            done(alert.runModal() == .alertFirstButtonReturn)
        }
    }

    private static func updateMenu() {
        guard let main = Platform.current.application.nativeMainMenu?.item(at: 0)?.submenu else { return }
        if menuItem == nil {
            let item = NSMenuItem(title: L.loomApps.menu, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: L.loomApps.menu)
            submenu.delegate = menu
            item.submenu = submenu
            let anchor = main.items.firstIndex { $0.keyEquivalent == "," }.map { $0 + 1 } ?? min(1, main.numberOfItems)
            main.insertItem(item, at: anchor)
            menuItem = item
        }
        menuItem?.isHidden = !visible
    }

    fileprivate static func fill(_ submenu: NSMenu) {
        submenu.removeAllItems()
        guard let manager else { return }
        let apps = manager.store.list()
        if apps.isEmpty {
            let empty = NSMenuItem(title: L.loomApps.empty, action: nil, keyEquivalent: "")
            empty.isEnabled = false
            submenu.addItem(empty)
        }
        for app in apps {
            let item = NSMenuItem(title: app.manifest.title, action: #selector(TelegramLoomAppsMenu.toggle(_:)), keyEquivalent: "")
            item.target = menu
            item.representedObject = app.manifest.id
            item.state = manager.isRunning(app.manifest.id) ? .on : .off
            submenu.addItem(item)
        }
        submenu.addItem(.separator())
        let demo = NSMenuItem(title: L.loomApps.installDemo, action: #selector(TelegramLoomAppsMenu.installDemo(_:)), keyEquivalent: "")
        demo.target = menu
        submenu.addItem(demo)
        let folder = NSMenuItem(title: L.loomApps.showFolder, action: #selector(TelegramLoomAppsMenu.showFolder(_:)), keyEquivalent: "")
        folder.target = menu
        submenu.addItem(folder)
        let quit = NSMenuItem(title: L.loomApps.quitAll, action: manager.running.isEmpty ? nil : #selector(TelegramLoomAppsMenu.quitAll(_:)), keyEquivalent: "")
        quit.target = menu
        submenu.addItem(quit)
    }

    fileprivate static func toggle(_ id: String) {
        guard let manager else { return }
        if manager.isRunning(id) {
            manager.stop(id)
            return
        }
        run(id)
    }

    private static func run(_ id: String) {
        guard let manager else { return }
        manager.run(id) { result in
            updateMenu()
            guard let notice = LoomAppsFailureNotice.forLaunch(id: id, result: result, manifestTitle: { try? manager.store.manifest($0).title }) else { return }
            presentFailure(notice)
        }
    }

    fileprivate static func installDemo() {
        guard let manager else { return }
        do {
            let manifest = try LoomAppsDemo.installChatsGlance(in: manager.store)
            updateMenu()
            run(manifest.id)
        } catch {
            presentFailure(LoomAppsFailureNotice.forDemoInstall(error))
        }
    }

    private static func presentFailure(_ notice: LoomAppsFailureNotice) {
        guard let context else { return }
        if LoomScreenRegistry.entry("alerts.loom_app_error") == nil { InputDataLoomScreens.register() }
        Platform.current.application.activate(ignoringOtherApps: true)
        context.window.makeKeyAndOrderFront(nil)
        _ = LoomScreens.present(
            "alerts.loom_app_error",
            context: context,
            state: ["app": .string(notice.app), "error": .string(notice.error)],
            style: .alert
        )
    }

    fileprivate static func showFolder() {
        guard let manager else { return }
        try? FileManager.default.createDirectory(at: manager.store.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        Platform.current.workspace.activateFileViewerSelecting([manager.store.root])
    }

    fileprivate static func quitAll() {
        manager?.stopAll()
        updateMenu()
    }
}

private final class TelegramLoomAppsMenu: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        TelegramLoomApps.fill(menu)
    }

    @objc func toggle(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        TelegramLoomApps.toggle(id)
    }

    @objc func installDemo(_ _: NSMenuItem) {
        TelegramLoomApps.installDemo()
    }

    @objc func showFolder(_ _: NSMenuItem) {
        TelegramLoomApps.showFolder()
    }

    @objc func quitAll(_ _: NSMenuItem) {
        TelegramLoomApps.quitAll()
    }
}

private final class TelegramLoomAppWriteConfirmer: TelegramWriteConfirmer {
    private let title: String
    private var pending = false

    init(title: String) {
        self.title = title
    }

    func confirmWrite(_ proposal: TelegramWriteProposal, authority: TelegramWriteHostAuthority,
                      completion: @escaping (TelegramWriteConfirmationReceipt?) -> Void) {
        DispatchQueue.main.async { [self] in
            guard !pending else { return completion(nil) }
            pending = true
            let alert = NSAlert()
            alert.messageText = L.loomApps.writeTitle(title, proposal.title)
            var lines = [proposal.targetTitle]
            if let preview = proposal.exactPreviewText { lines.append(preview) }
            lines += proposal.fields.map { "\($0.label): \($0.value)" }
            alert.informativeText = lines.filter { !$0.isEmpty }.joined(separator: "\n")
            alert.addButton(withTitle: L.loomApps.allow)
            alert.addButton(withTitle: L.modal.cancel)
            TelegramLoomApps.present(alert) { [self] accepted in
                pending = false
                completion(accepted ? proposal.approve(hostAuthority: authority) : nil)
            }
        }
    }
}
#endif
