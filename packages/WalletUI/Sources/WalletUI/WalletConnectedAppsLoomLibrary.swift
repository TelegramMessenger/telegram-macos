import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramTheme
import TelegramCore
import TelegramContext
import InputDataUI
import Localization
import WalletContext
import LoomCore
import LoomUI
import LoomTelegram

let walletConnectedAppImagePrefix = "walletApp:"

@available(macOS 10.15, *)
func walletConnectedAppSessions(_ sessions: [WalletContext.TonConnectSession]) -> [WalletContext.TonConnectSession] {
    return sessions.filter { $0.manifest != nil && $0.status == .connected }
}

public func walletConnectedAppsLoomEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
    var created = false
    return base.derived {
        var context = created ? base.refresh() : base.context
        created = true
        context.theme.colors["accent"] = walletClassicAccent.cgColor
        let fallback = context.theme.images
        let red = theme.colors.redUI
        var disconnectAll: CGImage?
        context.theme.images = { name in
            guard name == "icon.walletDisconnectAll" else { return fallback?(name) }
            if disconnectAll == nil {
                disconnectAll = NSImage(named: "Wallet_DisconnectAll")?.precomposed(red)
            }
            return disconnectAll
        }
        return context
    }
}

public final class WalletConnectedAppsLoomModalController: WalletLoomModalController {
    public override var headerContentInset: CGFloat { 56 }
}

@available(macOS 10.15, *)
final class WalletConnectedAppsLoomFlow {
    private let context: any AccountContextProtocol
    private let environment: WalletUIEnvironment
    private let walletContext: WalletContext
    private let loomEnvironment: LoomUIEnvironment
    private let disposables = DisposableSet()
    private let operationDisposable = MetaDisposable()
    private let iconDisposables = DisposableDict<String>()

    let images = LoomImagePipeline()
    weak var modal: ModalViewController?
    private weak var screen: LoomScreenController?
    private weak var info: ModalViewController?
    private var infoSessionId: Int64?

    private var sessions: [WalletContext.TonConnectSession] = []
    private var icons: [String: WalletDecodedAppIcon] = [:]
    private var requestedIcons = Set<String>()
    private var iconWaiters: [String: [(id: Int, size: CGFloat, deliver: LoomImagePipeline.Deliver)]] = [:]
    private var nextWaiter = 0
    private var hasReceivedSessions = false
    private var isDisconnecting = false {
        didSet { if oldValue != isDisconnecting { publishIdle() } }
    }
    private var isFinishing = false
    private var pendingToast: String?
    private var operationSessionIds = Set<Int64>()
    private var operationToast: String?
    private var operationCompletion: ((Bool) -> Void)?

    private var appSubscribers: [Int: (Value) -> Void] = [:]
    private var idleSubscribers: [Int: (Value) -> Void] = [:]
    private var nextSubscriber = 0

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, loomEnvironment: LoomUIEnvironment) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.loomEnvironment = loomEnvironment
        disposables.add(operationDisposable)
        disposables.add(iconDisposables)
        images.register(walletConnectedAppImagePrefix) { [weak self] name, _, _, deliver in
            self?.loadIcon(name, deliver: deliver)
        }
        disposables.add((walletContext.tonConnectState |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.sessionsChanged(state.sessions)
        }))
    }

    deinit {
        disposables.dispose()
    }

    private var apps: [WalletContext.TonConnectSession] {
        walletConnectedAppSessions(sessions)
    }

    private var window: Window {
        walletUIWindow(context, screen ?? modal)
    }

    func attach(_ call: LoomCall) {
        if screen == nil, let view = call.origin as? NSView {
            screen = LoomScreenController.owner(of: view)
        }
    }

    private func appsRecord() -> Value {
        let items: [Value] = apps.compactMap { session in
            guard let manifest = session.manifest else { return nil }
            return .record(["id": .string(String(session.id)), "name": .string(manifest.name), "domain": .string(manifest.domain), "url": .string(manifest.url), "icon": .string(walletConnectedAppImagePrefix + String(session.id))])
        }
        return .record(["ready": .bool(hasReceivedSessions), "items": .list(items)])
    }

    func subscribeApps(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextSubscriber
        nextSubscriber += 1
        appSubscribers[id] = update
        update(appsRecord())
        return { [weak self] in self?.appSubscribers[id] = nil }
    }

    func subscribeIdle(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextSubscriber
        nextSubscriber += 1
        idleSubscribers[id] = update
        update(.bool(!isDisconnecting))
        return { [weak self] in self?.idleSubscribers[id] = nil }
    }

    private func publishApps() {
        let value = appsRecord()
        for update in appSubscribers.values { update(value) }
    }

    private func publishIdle() {
        for update in idleSubscribers.values { update(.bool(!isDisconnecting)) }
    }

    private func session(_ id: Int64) -> WalletContext.TonConnectSession? {
        apps.first(where: { $0.id == id })
    }

    private func loadIcon(_ name: String, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
        let parts = name.dropFirst(walletConnectedAppImagePrefix.count).split(separator: ":")
        guard parts.count == 2, let id = Int64(parts[0]), let size = Double(parts[1]), let manifest = session(id)?.manifest else {
            deliver(nil, true)
            return nil
        }
        let points = CGFloat(size)
        let image = { [weak self] () -> CGImage? in
            let data = manifest.icon.flatMap { self?.icons[$0.url] }
            return walletAppIconImage(data: data, applicationName: manifest.name, size: points, cornerRadius: points > 44 ? points / 2 : 9)
        }
        guard let icon = manifest.icon, icons[icon.url] == nil else {
            deliver(image(), true)
            return nil
        }
        deliver(image(), false)
        let waiter = nextWaiter
        nextWaiter += 1
        iconWaiters[icon.url, default: []].append((waiter, points, { result, final in deliver(result, final) }))
        requestIcon(icon)
        return { [weak self] in
            self?.iconWaiters[icon.url]?.removeAll(where: { $0.id == waiter })
        }
    }

    private func requestIcon(_ icon: WalletTonConnectIcon) {
        guard icons[icon.url] == nil, !requestedIcons.contains(icon.url) else { return }
        requestedIcons.insert(icon.url)
        iconDisposables.set((walletFetchAppIcon(context: context, icon: icon) |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            self.requestedIcons.remove(icon.url)
            let waiters = self.iconWaiters.removeValue(forKey: icon.url) ?? []
            if let data {
                self.icons[icon.url] = data
            }
            for waiter in waiters {
                let name = self.apps.first(where: { $0.manifest?.icon?.url == icon.url })?.manifest?.name ?? ""
                waiter.deliver(walletAppIconImage(data: data, applicationName: name, size: waiter.size, cornerRadius: waiter.size > 44 ? waiter.size / 2 : 9), true)
            }
        }), forKey: icon.url)
    }

    private func sessionsChanged(_ sessions: [WalletContext.TonConnectSession]) {
        hasReceivedSessions = true
        setSessions(sessions)
        _ = completeAcceptedDisconnect(sessions)
        Queue.mainQueue().justDispatch { [weak self] in
            self?.reconcile()
        }
    }

    private func setSessions(_ sessions: [WalletContext.TonConnectSession]) {
        self.sessions = sessions
        let active = Set(apps.compactMap { $0.manifest?.icon?.url })
        icons = icons.filter { active.contains($0.key) }
        publishApps()
    }

    private func finish(_ toast: String?) {
        guard !isFinishing else { return }
        isFinishing = true
        let targetWindow = context.window
        info?.close()
        modal?.close()
        if let toast {
            let environment = self.environment
            delay(0.3, closure: {
                environment.showModalText(for: targetWindow, text: toast)
            })
        }
    }

    private func reconcile() {
        guard !isDisconnecting, hasReceivedSessions, !isFinishing else { return }
        if let infoSessionId, info != nil {
            if !apps.contains(where: { $0.id == infoSessionId }) {
                info?.close()
            }
            return
        }
        if apps.isEmpty {
            let toast = pendingToast
            pendingToast = nil
            finish(toast)
        } else if let toast = pendingToast {
            pendingToast = nil
            environment.showModalText(for: window, text: toast)
        }
    }

    private func completeDisconnect(_ succeeded: Bool) {
        let completion = operationCompletion
        operationCompletion = nil
        operationSessionIds.removeAll()
        if succeeded {
            pendingToast = operationToast
        }
        operationToast = nil
        isDisconnecting = false
        completion?(succeeded)
        Queue.mainQueue().justDispatch { [weak self] in
            self?.reconcile()
        }
    }

    private func completeAcceptedDisconnect(_ sessions: [WalletContext.TonConnectSession]) -> Bool {
        guard isDisconnecting else { return false }
        let accepted = operationSessionIds.allSatisfy { id in !sessions.contains(where: { $0.id == id }) }
        if accepted {
            completeDisconnect(true)
        }
        return accepted
    }

    private func disconnect(_ ids: Set<Int64>, all: Bool, toast: String, completion: @escaping (Bool) -> Void) {
        guard !isDisconnecting, !ids.isEmpty, !isFinishing else {
            completion(false)
            return
        }
        operationSessionIds = ids
        operationToast = toast
        operationCompletion = completion
        isDisconnecting = true
        let operation: Signal<Void, NoError>
        if all {
            operation = walletContext.disconnectAllTonConnectSessions()
        } else if let id = ids.first {
            operation = walletContext.disconnectTonConnectSession(id: id)
        } else {
            completeDisconnect(false)
            return
        }
        let walletContext = self.walletContext
        operationDisposable.set((operation
        |> mapToSignal { walletContext.tonConnectState |> take(1) }
        |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self, self.isDisconnecting else { return }
            self.setSessions(state.sessions)
            guard self.isDisconnecting else { return }
            if !self.completeAcceptedDisconnect(state.sessions) {
                self.completeDisconnect(false)
                let text = all ? L.wallet.connectedAppsControllerDisconnectAllFailed : L.wallet.connectedAppsControllerDisconnectFailed
                self.environment.alert(for: self.window, info: text)
            }
        }))
    }

    func disconnectApp(_ id: Int64, reply: @escaping (Bool) -> Void) {
        guard let manifest = session(id)?.manifest else {
            reply(false)
            return
        }
        disconnect([id], all: false, toast: L.wallet.connectedAppsControllerAppDisconnected(manifest.name), completion: reply)
    }

    func disconnectAll() {
        guard !isDisconnecting, info == nil, !isFinishing else { return }
        disconnect(Set(apps.map(\.id)), all: true, toast: L.wallet.connectedAppsControllerAllAppsDisconnected, completion: { _ in })
    }

    func confirm(_ call: LoomCall, title: String, text: String, ok: String, cancel: String, event: String) {
        guard !isDisconnecting, info == nil, !isFinishing, apps.count > 1 else { return }
        environment.verifyAlert(for: window, header: title, information: text, ok: ok, cancel: cancel, successHandler: { _ in
            call.send(event, [])
        })
    }

    func openApp(_ id: Int64) {
        guard !isDisconnecting, info == nil, !isFinishing, let manifest = session(id)?.manifest else { return }
        let state: [String: Value] = ["app": .record(["id": .string(String(id)), "name": .string(manifest.name), "domain": .string(manifest.domain), "url": .string(manifest.url), "icon": .string(walletConnectedAppImagePrefix + String(id))])]
        let controller = LoomScreens.make(.bundled(id: "wallet.connectedApp", bundle: .module), environment: loomEnvironment, account: context, state: state,
                                          libraries: libraries(), images: images,
                                          modal: { WalletConnectedAppsLoomModalController($0, modalInteractions: $1, size: $2) },
                                          buttonTheme: { walletModalTheme },
                                          onClose: { [weak self] in
                                              self?.infoClosed()
                                          }) as? ModalViewController
        guard let controller else { return }
        info = controller
        infoSessionId = id
        showModal(with: controller, for: window)
    }

    private func infoClosed() {
        info = nil
        infoSessionId = nil
        Queue.mainQueue().justDispatch { [weak self] in
            self?.reconcile()
        }
    }

    func libraries() -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("wallet.connectedApps") { [weak self] _, call, update in
            guard let self else { return {} }
            self.attach(call)
            return self.subscribeApps(update)
        }
        libraries.implementSource("wallet.connectedAppsIdle") { [weak self] _, _, update in
            self?.subscribeIdle(update) ?? {}
        }
        libraries.implementAction("wallet.openConnectedApp") { [weak self] args, call in
            self?.attach(call)
            self?.openApp(Int64(args.first?.text ?? "") ?? 0)
        }
        libraries.implementAction("wallet.disconnectApp") { [weak self] args, call in
            guard args.count == 2 else { return }
            let event = args[1].text
            guard let self else {
                call.send(event, [.bool(false)])
                return
            }
            self.disconnectApp(Int64(args[0].text) ?? 0, reply: { ok in
                call.send(event, [.bool(ok)])
            })
        }
        libraries.implementAction("wallet.disconnectAllApps") { [weak self] _, call in
            self?.attach(call)
            self?.disconnectAll()
        }
        libraries.implementAction("wallet.confirm") { [weak self] args, call in
            guard args.count == 5 else { return }
            self?.attach(call)
            self?.confirm(call, title: args[1].text, text: args[2].text, ok: args[3].text, cancel: args[4].text, event: args[0].text)
        }
        libraries.implementAction("wallet.openUrl") { [weak self] args, _ in
            self?.environment.openExternalURL(args.first?.text ?? "")
        }
        return libraries
    }
}

@available(macOS 10.15, *)
func walletConnectedAppsLoomModal(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, loomEnvironment: LoomUIEnvironment) -> ModalViewController? {
    let wallet = walletConnectedAppsLoomEnvironment(loomEnvironment)
    let flow = WalletConnectedAppsLoomFlow(context: context, environment: environment, walletContext: walletContext, loomEnvironment: wallet)
    let modal = LoomScreens.make(.bundled(id: "wallet.connectedApps", bundle: .module), environment: wallet, account: context,
                                 libraries: flow.libraries(), images: flow.images,
                                 modal: { WalletConnectedAppsLoomModalController($0, modalInteractions: $1, size: $2) },
                                 onClose: { _ = flow }) as? ModalViewController
    flow.modal = modal
    return modal
}
