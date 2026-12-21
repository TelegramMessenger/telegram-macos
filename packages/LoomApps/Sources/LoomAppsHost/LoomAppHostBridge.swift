import Foundation
import LoomAppsCore
import LoomCompilerXPC
import LoomCore
import LoomTelegramAPI

final class LoomAppHostBridge {
    private struct Subscription {
        let emit: (Value) -> Void
        let complete: () -> Void
    }

    private let channel: LoomAppChannel
    private let lock = NSLock()
    private var nextID = 0
    private var subscriptions: [Int: Subscription] = [:]
    private var calls: [Int: LoomCall] = [:]

    init(channel: LoomAppChannel) {
        self.channel = channel
    }

    var activeSubscriptions: Int {
        lock.lock()
        defer { lock.unlock() }
        return subscriptions.count
    }

    func subscribe(_ name: String, _ arguments: [Value], emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        lock.lock()
        nextID += 1
        let id = nextID
        subscriptions[id] = Subscription(emit: emit, complete: complete)
        lock.unlock()
        channel.send(LoomAppFrame(.subscribe, ["sub": .int(id), "name": .string(name), "args": .list(arguments)]))
        return { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let removed = self.subscriptions.removeValue(forKey: id) != nil
            self.lock.unlock()
            if removed { self.channel.send(LoomAppFrame(.unsubscribe, ["sub": .int(id)])) }
        }
    }

    func call(_ name: String, _ arguments: [Value], _ call: LoomCall) {
        lock.lock()
        nextID += 1
        let id = nextID
        calls[id] = call
        lock.unlock()
        call.onCancel { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let removed = self.calls.removeValue(forKey: id) != nil
            self.lock.unlock()
            if removed { self.channel.send(LoomAppFrame(.cancel, ["call": .int(id)])) }
        }
        guard channel.send(LoomAppFrame(.call, ["call": .int(id), "name": .string(name), "args": .list(arguments)])) else {
            lock.lock()
            calls.removeValue(forKey: id)
            lock.unlock()
            call.fail(TelegramAPIError(.featureUnavailable, operation: name).value)
            return
        }
    }

    func handle(_ frame: LoomAppFrame) {
        switch frame.message {
        case .emit:
            guard let id = frame.int("sub") else { return }
            lock.lock()
            let subscription = subscriptions[id]
            lock.unlock()
            subscription?.emit(frame.fields["value"] ?? .null)
        case .complete:
            guard let id = frame.int("sub") else { return }
            lock.lock()
            let subscription = subscriptions.removeValue(forKey: id)
            lock.unlock()
            subscription?.complete()
        case .reply:
            guard let id = frame.int("call") else { return }
            lock.lock()
            let call = calls.removeValue(forKey: id)
            lock.unlock()
            if frame.bool("ok") == true {
                call?.reply(frame.fields["value"] ?? .null)
            } else {
                call?.fail(frame.fields["value"] ?? .string("failed"))
            }
        default:
            break
        }
    }

    func libraries(appID: String, title: String, grants: Set<String>) -> LoomLibraries {
        let permissions = Set(grants.map(TelegramReadPermission.init(rawValue:)))
        let reads = TelegramReadLibrary.make(
            backend: LoomAppBridgeReadBackend(self),
            pluginId: "app." + appID,
            pluginName: title,
            grants: permissions,
            limits: TelegramReadLimits(concurrent: 8, burst: 16, startsPerSecond: 6, maxPayloadBytes: LoomAppPolicy.maximumEmitBytes)
        )
        let writes = LoomLibraries([TelegramReadLibrary.declaration])
        for operation in TelegramWriteOperation.allCases {
            writes.implementAsync(operation.rawValue) { [weak self] values, call in
                guard let self else { return call.fail(TelegramAPIError(.featureUnavailable, operation: operation.rawValue).value) }
                self.call(operation.rawValue, values, call)
            }
        }
        let plugin = LoomLibraries([LoomPluginLibraries.plugin])
        plugin.implementAsync(LoomAppPolicy.openChatFunction) { [weak self] values, call in
            guard let self else { return call.reply(.bool(false)) }
            self.call(LoomAppPolicy.openChatFunction, values, call)
        }
        plugin.implementSource("plugin.grants") { _, _, emit in
            emit(.list(grants.sorted().map(Value.string)))
            return {}
        }
        plugin.implementAsync("plugin.request") { values, call in
            call.reply(.bool(values.first?.asString.map(grants.contains) ?? false))
        }
        return LoomLibraries.standard
            .merged(with: LoomPluginLibraries.declarations())
            .merged(with: reads)
            .merged(with: writes)
            .merged(with: plugin)
    }
}

private final class LoomAppBridgeReadBackend: TelegramReadBackend {
    private weak var bridge: LoomAppHostBridge?

    init(_ bridge: LoomAppHostBridge) {
        self.bridge = bridge
    }

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments, emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        guard let bridge else {
            complete()
            return {}
        }
        return bridge.subscribe(source.rawValue, arguments.rawValues, emit: emit, complete: complete)
    }
}
