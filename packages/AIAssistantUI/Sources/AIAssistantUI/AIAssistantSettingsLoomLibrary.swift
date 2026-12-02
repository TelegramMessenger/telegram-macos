import Cocoa
import SwiftSignalKit
import TGUIKit
import TelegramContext
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import LocalAgent

enum AIAssistantSettingsLoomLibrary {
    private static func typedKey(_ call: LoomCall) -> String {
        ((call.origin as? LoomView)?.secretField("ai.settings.key").text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = AIAssistantSettingsStore()
        libraries.implementSource("ai.settings") { _, _, update in
            store.subscribe(update)
        }
        libraries.implementAction("ai.set") { args, call in
            guard args.count >= 2 else { return }
            store.set(args[0].text, args[1].isTruthy, event: args.count > 2 ? args[2].text : "", call: call)
        }
        libraries.implementAction("ai.checkKey") { args, call in
            guard let event = args.first?.text else { return }
            call.send(event, [.bool(typedKey(call).isEmpty)])
        }
        libraries.implementAction("ai.saveCredentials") { args, call in
            guard args.count == 2 else { return }
            store.saveCredentials(provider: args[1].text, key: typedKey(call), event: args[0].text, call: call)
        }
        libraries.implementAction("ai.openHarness") { args, _ in
            AIAssistantService.openHarness(connect: args.first?.isTruthy ?? false)
        }
        libraries.implementAction("ai.clearHistory") { _, _ in
            AIAssistantChatContents.shared(context: context).clearHistory()
        }
        libraries.implementAction("ai.disconnect") { _, _ in
            store.disconnect()
        }
        libraries.implementAction("navigate.aiAgentAccess") { _, call in
            guard let screen = (call.origin as? NSView).flatMap({ LoomScreenController.owner(of: $0) }),
                  let access = LoomScreens.controller("ai.access", context: context) as? LoomScreenController else { return }
            access.doneTitleKey = "Navigation.Done"
            screen.navigationController?.push(access)
        }
        return libraries
    }
}

private final class AIAssistantSettingsStore {
    private let service = AIAssistantService.shared
    private let disposables = DisposableSet()
    private var connection: AIAssistantConnection
    private var enabled: Bool
    private var providers = AIAssistantService.fallbackProviders
    private var learnUsageOverride: Bool?
    private var deepMemoryOverride: Bool?
    private var savedProvider: String?
    private var subscribers: [Int: (Value) -> Void] = [:]
    private var nextId = 0
    private var started = false

    init() {
        connection = service.currentConnection
        enabled = service.isEnabled
    }

    deinit {
        disposables.dispose()
    }

    private func start() {
        guard !started else { return }
        started = true
        disposables.add(combineLatest(queue: .mainQueue(), service.connection, service.enabled).start(next: { [weak self] connection, enabled in
            guard let self else { return }
            self.connection = connection
            self.enabled = enabled
            self.savedProvider = nil
            if let status = connection.status {
                if self.learnUsageOverride == status.learnUsage { self.learnUsageOverride = nil }
                if self.deepMemoryOverride == status.deepMemory { self.deepMemoryOverride = nil }
            }
            self.publish()
        }))
        disposables.add((service.providers() |> deliverOnMainQueue).start(next: { [weak self] providers in
            guard let self, !providers.isEmpty else { return }
            self.providers = providers
            self.publish()
        }))
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextId
        nextId += 1
        subscribers[id] = update
        update(value)
        start()
        return { [weak self] in self?.subscribers[id] = nil }
    }

    private var value: Value {
        let status = connection.status
        let kind: String
        switch connection {
        case .notRunning: kind = "notRunning"
        case .unreachable: kind = "unreachable"
        case .connected: kind = "connected"
        }
        let statusText = connection.statusText
        let capitalizedStatus: String = statusText.prefix(1).uppercased() + statusText.dropFirst()
        let deepMemory: Bool = status?.deepMemory.map { value -> Bool in deepMemoryOverride ?? value } ?? false
        let learnUsage: Bool = learnUsageOverride ?? status?.learnUsage ?? false
        let provider: String = savedProvider ?? status?.provider ?? ""
        let providerRecords: [Value] = providers.map { provider -> Value in
            .record(["id": .string(provider.id), "title": .string(provider.title), "keyPage": .string(provider.keyPage), "local": .bool(provider.isLocal), "signIn": .bool(provider.isSignIn)])
        }
        return .record([
            "connection": .string(kind),
            "paired": .bool(status?.paired ?? false),
            "online": .bool(connection.isOnline),
            "detail": .string(status?.detail ?? ""),
            "statusText": .string(capitalizedStatus),
            "providerTitle": .string(status?.providerTitle ?? ""),
            "model": .string(status?.model ?? ""),
            "voice": .bool(status?.voice ?? false),
            "appUpdate": .string(status?.appUpdate?.detail ?? ""),
            "hasUpdate": .bool(status?.appUpdate?.hasUpdate ?? false),
            "enabled": .bool(enabled),
            "hasDeepMemory": .bool(status?.deepMemory != nil),
            "deepMemory": .bool(deepMemory),
            "learnUsage": .bool(learnUsage),
            "finishSound": .bool(AIAssistantFinishSound.isEnabled),
            "lockWithMac": .bool(LocalAgentLockPolicy.locksWithScreen),
            "provider": .string(provider),
            "hasKey": .bool(status?.hasKey ?? false),
            "providers": .list(providerRecords),
        ])
    }

    private func publish() {
        let current = value
        subscribers.values.forEach { $0(current) }
    }

    func set(_ key: String, _ on: Bool, event: String, call: LoomCall) {
        switch key {
        case "lockWithMac":
            LocalAgentLockPolicy.locksWithScreen = on
        case "finishSound":
            AIAssistantFinishSound.isEnabled = on
            if on {
                AIAssistantFinishSound.play()
            }
        case "learnUsage":
            learnUsageOverride = on
            updateMemory(learnUsage: on, deep: nil, event: event, call: call)
        case "deepMemory":
            guard connection.status?.deepMemory != nil else { return }
            deepMemoryOverride = on
            updateMemory(learnUsage: nil, deep: on, event: event, call: call)
        default:
            return
        }
        publish()
    }

    private func updateMemory(learnUsage: Bool?, deep: Bool?, event: String, call: LoomCall) {
        disposables.add((service.setMemorySettings(learnUsage: learnUsage, deep: deep) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            if learnUsage != nil {
                self.learnUsageOverride = self.connection.status?.learnUsage == result.learnUsage ? nil : result.learnUsage
            }
            if deep != nil {
                self.deepMemoryOverride = self.connection.status?.deepMemory == result.deep ? nil : result.deep
            }
            self.publish()
        }, error: { [weak self] error in
            guard let self else { return }
            self.learnUsageOverride = nil
            self.deepMemoryOverride = nil
            self.publish()
            if !event.isEmpty {
                call.send(event, [.string(AIAssistantChatContents.describe(error))])
            }
        }))
    }

    func saveCredentials(provider: String, key: String, event: String, call: LoomCall) {
        disposables.add((service.updateCredentials(provider: provider, apiKey: key) |> deliverOnMainQueue).start(error: { error in
            call.send(event, [.string(AIAssistantChatContents.describe(error))])
        }, completed: { [weak self] in
            self?.savedProvider = provider
            self?.publish()
            call.send(event, [.string("")])
        }))
    }

    func disconnect() {
        disposables.add(service.disconnect().start())
    }
}
