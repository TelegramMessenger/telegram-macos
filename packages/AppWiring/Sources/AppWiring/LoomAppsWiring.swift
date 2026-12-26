import ChatModeTypes
import Foundation
import HiddenChats
import InputDataUI
import LoomAppsBridge
import LoomAppsCore
import LoomCore
import LoomSignalBridge
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme

public enum TelegramLoomApps {
    public typealias Question = (_ window: HandlerWindow, _ title: String, _ text: String, _ done: @escaping (Bool) -> Void) -> Void

    static var manager: LoomAppsManager?
    private(set) static weak var context: (any AppAccountContext)?
    private static var locked = true
    private static var consentPending = false
    private static var question: Question = askInWindow
    private static var menuChanged: () -> Void = {}
    private static let passcodeDisposable = MetaDisposable()
    private static let themeDisposable = MetaDisposable()

    static var isEnabled: () -> Bool = {
        #if DEBUG
        return true
        #else
        return UserDefaults.settings.bool(forKey: "LoomAppsEnabled")
        #endif
    }

    public static func activate(_ context: (any AppAccountContext)?, passcode: Signal<Bool, NoError>, question: Question? = nil, menuChanged: @escaping () -> Void) {
        self.menuChanged = menuChanged
        self.question = question ?? askInWindow
        shutdown()
        guard let context else { return }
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
        manager.onChange = { self.menuChanged() }
        self.manager = manager
        passcodeDisposable.set((passcode |> deliverOnMainQueue).start(next: { value in
            locked = value
            if value { self.manager?.stopAll() }
        }))
        themeDisposable.set((themeSignal |> deliverOnMainQueue).start(next: { _ in
            self.manager?.setDark(theme.colors.isDark)
        }))
        menuChanged()
    }

    public static func shutdown() {
        passcodeDisposable.set(nil)
        themeDisposable.set(nil)
        manager?.stopAll()
        manager = nil
        context = nil
        locked = true
        menuChanged()
    }

    public static func perform(_ name: String, _ params: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        guard let manager else { return completion(["ok": false, "error": "Open a Telegram account first."]) }
        guard !locked else { return completion(["ok": false, "error": "Telegram is locked with a passcode."]) }
        LoomAppsTool.perform(name, params, manager: manager) { output in
            menuChanged()
            completion(output)
        }
    }

    public static var menu: PlatformStatusMenuRow? {
        guard let manager else { return nil }
        let apps = manager.store.list()
        guard isEnabled() || !apps.isEmpty else { return nil }
        let list = apps.isEmpty ? [PlatformStatusMenuRow(L.loomApps.empty)] : apps.map { app in
            PlatformStatusMenuRow(app.manifest.title, isChecked: manager.isRunning(app.manifest.id)) { toggle(app.manifest.id) }
        }
        return PlatformStatusMenuRow(L.loomApps.menu, children: list + [
            .separator,
            PlatformStatusMenuRow(L.loomApps.installDemo, action: installDemo),
            PlatformStatusMenuRow(L.loomApps.showFolder, action: showFolder),
            PlatformStatusMenuRow(L.loomApps.quitAll, action: manager.running.isEmpty ? nil : quitAll),
        ])
    }

    static func isVisible(_ peer: TelegramReadPeerID, _ visibility: HiddenChatsContext) -> Bool {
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
            context.openChat(.peer(peerId), in: navigation, focus: .init(messageId: messageId, string: nil))
        } else {
            context.openChat(.peer(peerId), in: navigation)
        }
        Platform.current.application.activate(ignoringOtherApps: true)
        context.window.makeKeyAndOrderFront(nil)
        return true
    }

    private static func askConsent(_ manifest: LoomAppManifest, _ missing: Set<String>, _ done: @escaping (Bool) -> Void) {
        guard !consentPending else { return done(false) }
        consentPending = true
        ask(L.loomApps.consentTitle(manifest.title), L.loomApps.consentText(missing.sorted().joined(separator: ", "))) { accepted in
            consentPending = false
            done(accepted)
        }
    }

    fileprivate static func ask(_ title: String, _ text: String, done: @escaping (Bool) -> Void) {
        guard let context, !locked else { return done(false) }
        Platform.current.application.activate(ignoringOtherApps: true)
        question(context.window, title, text) { [weak context] accepted in
            done(accepted && !locked && context != nil && context === self.context)
        }
    }

    private static func askInWindow(_ window: HandlerWindow, _ title: String, _ text: String, _ done: @escaping (Bool) -> Void) {
        window.makeKeyAndOrderFront(nil)
        LoomAppUI.ask(text, title: title, ok: L.loomApps.allow, cancel: L.modal.cancel, plain: true, for: window) { done($0.ok) }
    }

    private static func toggle(_ id: String) {
        guard let manager else { return }
        if manager.isRunning(id) {
            manager.stop(id)
            return
        }
        run(id)
    }

    private static func run(_ id: String) {
        guard let manager, !locked else { return }
        manager.run(id) { result in
            menuChanged()
            guard let notice = LoomAppsFailureNotice.forLaunch(id: id, result: result, manifestTitle: { try? manager.store.manifest($0).title }) else { return }
            presentFailure(notice)
        }
    }

    private static func installDemo() {
        guard let manager else { return }
        do {
            let manifest = try LoomAppsDemo.installChatsGlance(in: manager.store)
            menuChanged()
            run(manifest.id)
        } catch {
            presentFailure(LoomAppsFailureNotice.forDemoInstall(error))
        }
    }

    private static func presentFailure(_ notice: LoomAppsFailureNotice) {
        guard let context else { return }
        Platform.current.application.activate(ignoringOtherApps: true)
        context.window.makeKeyAndOrderFront(nil)
        _ = LoomScreens.present(
            "alerts.loom_app_error",
            context: context,
            state: ["app": .string(notice.app), "error": .string(notice.error)],
            style: .alert
        )
    }

    private static func showFolder() {
        guard let manager else { return }
        try? FileManager.default.createDirectory(at: manager.store.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        Platform.current.workspace.activateFileViewerSelecting([manager.store.root])
    }

    private static func quitAll() {
        manager?.stopAll()
        menuChanged()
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
            var lines = [proposal.targetTitle]
            if let preview = proposal.exactPreviewText { lines.append(preview) }
            lines += proposal.fields.map { "\($0.label): \($0.value)" }
            TelegramLoomApps.ask(L.loomApps.writeTitle(title, proposal.title), lines.filter { !$0.isEmpty }.joined(separator: "\n")) { [self] accepted in
                pending = false
                completion(accepted ? proposal.approve(hostAuthority: authority) : nil)
            }
        }
    }
}
