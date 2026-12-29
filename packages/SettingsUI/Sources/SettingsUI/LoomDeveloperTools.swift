#if !APP_STORE
import Foundation
import InputDataUI
import LoomCore
import LoomDeveloperBridge
import SwiftSignalKit
import TelegramContext
import PlatformServices

protocol LoomDeveloperToolsHost: AnyObject {
    var context: AnyObject? { get }
    func makeWorkspace() -> LoomDeveloperBridgeWorkspace?
    func presentPairing(_ request: LoomDeveloperPairingRequest, decide: @escaping (LoomDeveloperPairingDecision) -> Void) -> LoomDeveloperPairingPrompt?
}

protocol LoomDeveloperPairingPrompt: AnyObject {
    func update(_ request: LoomDeveloperPairingRequest)
    func dismiss()
}

public final class LoomDeveloperTools {
    public static func install(in libraries: LoomLibraries) {
        libraries.implementSource("aiTools.state") { _, _, update in
            let tools = Self.shared
            update(tools.state)
            return tools.observe { update(tools.state) }
        }
        libraries.implementAction("aiTools.setEnabled") { args, _ in Self.shared.setEnabled(args.first?.isTruthy ?? false) }
        libraries.implementAsync("aiTools.remove") { args, call in
            guard let name = args.first?.asString else { return call.reply() }
            do {
                try Self.shared.remove(name)
                call.reply()
            } catch {
                call.fail(.string(error.localizedDescription))
            }
        }
        libraries.implementAction("aiTools.copySetup") { args, _ in if let client = args.first?.asString { _ = LoomDeveloperMCPLaunch.copy(client) } }
        libraries.implementAsync("aiTools.addToClaude") { _, call in
            call.reply(.string(LoomDeveloperMCPLaunch.addToClaudeDesktop().feedback.code))
        }
    }

    public static let shared = LoomDeveloperTools()

    struct BridgeFactory {
        var endpoint: () throws -> URL = { try DeveloperEndpoint.server() }
        var make: (_ endpoint: URL, _ pairings: DeveloperPairings, _ workspace: @escaping (Bool) -> LoomDeveloperBridgeWorkspace?) throws -> LoomDeveloperBridgeLibrary = { endpoint, pairings, workspace in
            try LoomDeveloperBridgeLibrary(workspace: workspace, pairings: pairings, endpoint: endpoint)
        }
    }

    private let defaults: UserDefaults
    private let settingKey: String
    private let factory: BridgeFactory
    private let isAvailable: () -> Bool
    private var host: LoomDeveloperToolsHost?
    private var loadedPairings: DeveloperPairings?
    private var sharedWorkspace: LoomDeveloperBridgeWorkspace?
    private var prompt: LoomDeveloperPairingPrompt?
    private var promptTicket: String?
    private var observers: [UUID: () -> Void] = [:]
    private(set) var bridge: LoomDeveloperBridgeLibrary?
    private(set) var windowOpen = false
    private(set) var startFailed = false
    let lockDisposable = MetaDisposable()

    var locked = false {
        didSet {
            guard locked != oldValue, locked else { return }
            bridge?.cancelPairing()
        }
    }

    init(defaults: UserDefaults = .settings, settingKey: String = LoomDeveloperTools.defaultSettingKey,
         factory: BridgeFactory = BridgeFactory(), available: @escaping () -> Bool = { LoomDeveloperHooks.externalToolsEnabled }) {
        self.defaults = defaults
        self.settingKey = settingKey
        self.factory = factory
        isAvailable = available
    }

    static var defaultSettingKey: String {
        let profile = ProcessInfo.processInfo.environment["TG_ISOLATED_PROFILE"].map { "." + $0 } ?? ""
        return "LoomDeveloper.AIToolsEnabled" + profile
    }

    var available: Bool { isAvailable() }

    var enabled: Bool { defaults.bool(forKey: settingKey) }

    var listening: Bool { bridge != nil }

    var tools: [DeveloperPairings.Tool] { pairings?.tools ?? [] }

    public var state: Value {
        .record([
            "available": .bool(available),
            "enabled": .bool(enabled),
            "listening": .bool(listening),
            "startFailed": .bool(startFailed),
            "claudeAdded": .bool(LoomDeveloperMCPLaunch.claudeAdded),
            "tools": .list(tools.map { tool in
                .record(["name": .string(tool.name), "time": .int(Int(tool.date.timeIntervalSince1970)), "remembered": .bool(tool.remembered)])
            }),
        ])
    }

    private var pairings: DeveloperPairings? {
        if let loadedPairings { return loadedPairings }
        guard available, let endpoint = try? factory.endpoint(),
              let folder = try? DeveloperDirectory.privateFolder(endpoint.deletingLastPathComponent()),
              let loaded = try? DeveloperPairings(folder: folder) else { return nil }
        loadedPairings = loaded
        return loaded
    }

    public func observe(_ observer: @escaping () -> Void) -> () -> Void {
        let id = UUID()
        observers[id] = observer
        return { [weak self] in self?.observers[id] = nil }
    }

    private func changed() {
        syncPrompt()
        for observer in Array(observers.values) { observer() }
    }

    func activate(_ host: LoomDeveloperToolsHost?) {
        if let current = self.host, let host, current.context === host.context {
            self.host = host
            return update()
        }
        stopBridge()
        if let sharedWorkspace, windowOpen, !sharedWorkspace.dirty { sharedWorkspace.closeWindow() }
        sharedWorkspace = nil
        windowOpen = false
        self.host = host
        update()
    }

    public func setEnabled(_ on: Bool) {
        guard available, on != enabled else { return }
        defaults.set(on, forKey: settingKey)
        update()
    }

    public func remove(_ name: String) throws {
        defer { changed() }
        if let bridge { return try bridge.remove(name) }
        try pairings?.remove(name)
    }

    func workspace(create: Bool) -> LoomDeveloperBridgeWorkspace? {
        if let sharedWorkspace { return sharedWorkspace }
        guard create, let host else { return nil }
        sharedWorkspace = host.makeWorkspace()
        return sharedWorkspace
    }

    func workspace(for context: AnyObject) -> LoomDeveloperBridgeWorkspace? {
        guard let host, host.context === context else { return nil }
        return workspace(create: true)
    }

    func windowOpened(_ workspace: LoomDeveloperBridgeWorkspace) {
        windowOpen = sharedWorkspace === workspace
        bridge?.resetDenials()
    }

    func windowClosed(_ workspace: LoomDeveloperBridgeWorkspace) {
        guard sharedWorkspace === workspace else { return }
        windowOpen = false
        if bridge == nil { sharedWorkspace = nil }
    }

    private func update() {
        if available, enabled, host != nil {
            startBridge()
        } else {
            stopBridge()
        }
        changed()
    }

    private func startBridge() {
        guard bridge == nil else { return }
        guard let pairings else {
            startFailed = true
            return
        }
        do {
            let bridge = try factory.make(try factory.endpoint(), pairings) { [weak self] create in self?.workspace(create: create) }
            bridge.onChange = { [weak self] in self?.changed() }
            bridge.isLocked = { [weak self] in self?.locked ?? true }
            self.bridge = bridge
            startFailed = false
        } catch {
            startFailed = true
        }
    }

    private func stopBridge() {
        guard let bridge else { return }
        self.bridge = nil
        bridge.onChange = nil
        bridge.stop()
        loadedPairings?.endSession()
        if !windowOpen { sharedWorkspace = nil }
        startFailed = false
    }

    private func syncPrompt() {
        guard let request = bridge?.pairingRequest else {
            promptTicket = nil
            let shown = prompt
            prompt = nil
            shown?.dismiss()
            return
        }
        if promptTicket == request.ticket, let prompt {
            prompt.update(request)
            return
        }
        prompt?.dismiss()
        promptTicket = request.ticket
        prompt = host?.presentPairing(request) { [weak self] decision in
            self?.bridge?.decidePairing(ticket: request.ticket, decision: decision)
        }
    }
}

final class LoomDeveloperAccountHost: LoomDeveloperToolsHost {
    private weak var account: (any AccountContextProtocol)?

    init(context: any AccountContextProtocol) {
        account = context
    }

    var context: AnyObject? { account }

    func makeWorkspace() -> LoomDeveloperBridgeWorkspace? {
        account.map { LoomDeveloperWorkspace(context: $0) }
    }

    func presentPairing(_ request: LoomDeveloperPairingRequest, decide: @escaping (LoomDeveloperPairingDecision) -> Void) -> LoomDeveloperPairingPrompt? {
        guard let account else { return nil }
        return LoomDeveloperPairingModal(context: account, request: request, decide: decide)
    }
}

final class LoomDeveloperPairingModal: LoomDeveloperPairingPrompt {
    private weak var modal: LoomScreenModal?
    private var decided = false

    init?(context: any AccountContextProtocol, request: LoomDeveloperPairingRequest, decide: @escaping (LoomDeveloperPairingDecision) -> Void) {
        let state: [String: Value] = ["name": .string(request.name), "replacing": .bool(request.replacing), "ready": .bool(request.allowReady)]
        let finish: (LoomDeveloperPairingDecision) -> Void = { [weak self] decision in
            guard let self, !self.decided else { return }
            self.decided = true
            decide(decision)
        }
        guard let modal = LoomScreens.modal("settings.aitools.pair", context: context, state: state, onClose: { finish(.deny) }) else { return nil }
        modal.screen.onEvent = { name, args in
            guard name == "decide" else { return }
            switch args.first?.asString {
            case "allow": finish(.allow)
            case "always": finish(.always)
            case "deny": finish(.deny)
            default: break
            }
        }
        self.modal = modal
        let window = LoomDeveloperWindow.keyWindow ?? context.window
        Platform.current.application.requestUserAttention(.informational)
        LoomScreens.present(modal, for: window)
    }

    func update(_ request: LoomDeveloperPairingRequest) {
        modal?.screen.set("replacing", .bool(request.replacing))
        modal?.screen.set("ready", .bool(request.allowReady))
    }

    func dismiss() {
        decided = true
        modal?.closeDirectly()
    }
}

public extension LoomDeveloperHooks {
    static func activateTools(context: (any AccountContextProtocol)?, locked: Signal<Bool, NoError>) {
        let tools = LoomDeveloperTools.shared
        tools.lockDisposable.set(nil)
        tools.locked = true
        tools.activate(context.map(LoomDeveloperAccountHost.init(context:)))
        guard context != nil else { return }
        tools.lockDisposable.set((locked |> deliverOnMainQueue).start(next: { value in
            tools.locked = value
        }))
    }

    static func shutdownTools() {
        let tools = LoomDeveloperTools.shared
        tools.lockDisposable.set(nil)
        tools.activate(nil)
    }
}
#endif
