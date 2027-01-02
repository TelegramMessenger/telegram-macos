import PlatformServices
import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramRust
import WidgetSandbox
import LoomApp

public final class HTMLWidgetStorage {
    public static let shared = HTMLWidgetStorage()

    private enum Operation: UInt8 {
        case local = 1, session, setLocal, setSession, flush, flushAll, remove, prune, messages
    }

    private let store = telegram_html_rules(.max, [0], 1).object
    private let queue: DispatchQueue
    private var observers: [NSObjectProtocol] = []

    private convenience init() {
        self.init(queue: DispatchQueue(label: "HTMLBubbles.widgetStorage", qos: .utility))
    }

    init(queue: DispatchQueue) {
        self.queue = queue
        observers.append(NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.willTerminate), object: nil, queue: nil) { [weak self] _ in
            self?.flushAll()
        })
        for name in [Platform.current.application.notification(.willResignActive), Platform.current.application.notification(.didHide)] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.queue.async {
                    self?.writePending()
                }
            })
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        if let store { _ = loom_bridge_free(store) }
    }

    func storage(for context: HTMLWidgetContext) -> WidgetStorage {
        return queue.sync {
            let key = self.key(context)
            return WidgetStorage(local: Self.strings(ask(.local, key)), session: Self.strings(ask(.session, key)))
        }
    }

    func commit(_ area: WidgetStorageArea, values: [String: String], context: HTMLWidgetContext) {
        queue.sync {
            let data = values.isEmpty ? Data() : (try? JSONSerialization.data(withJSONObject: values)) ?? Data()
            switch area {
            case .local:
                if ask(.setLocal, key(context) + data) == [1] {
                    queue.asyncAfter(deadline: .now() + 1) { [weak self] in
                        self?.writePending()
                    }
                }
            case .session:
                _ = ask(.setSession, key(context) + data)
            }
        }
    }

    func flush(_ context: HTMLWidgetContext) {
        queue.async {
            _ = self.ask(.flush, self.key(context))
        }
    }

    public func removeAll(basePath: String, peerId: EnginePeer.Id? = nil) {
        var removal: [UInt8] = [peerId == nil ? 0 : 1]
        if let peerId { removal.append(littleEndian: peerId.toInt64()) }
        remove(removal, basePath: basePath)
    }

    private func remove(_ removal: [UInt8], basePath: String) {
        queue.async {
            var input: [UInt8] = []
            input.append(counted: basePath.utf8)
            _ = self.ask(.remove, input + removal)
        }
    }

    public func pruneDeletedMessages(engine: TelegramEngine, basePath: String) -> Disposable {
        let disposables = DisposableSet()
        let prune = { [weak self, weak disposables] in
            guard let self = self, let disposables = disposables else { return }
            var input: [UInt8] = []
            input.append(littleEndian: CFAbsoluteTimeGetCurrent().bitPattern)
            input.append(counted: basePath.utf8)
            guard self.ask(.prune, input) == [1] else { return }
            disposables.add(self.deletedMessages(engine: engine, basePath: basePath).start(next: { [weak self] messages in
                guard !messages.isEmpty else {
                    return
                }
                var removal: [UInt8] = [2]
                for message in messages {
                    removal.append(littleEndian: message.peerId.toInt64())
                    removal.append(littleEndian: message.namespace)
                    removal.append(littleEndian: message.id)
                }
                self?.remove(removal, basePath: basePath)
            }))
        }
        prune()
        let observation = NotificationCenter.default.observe([Platform.current.application.notification(.didBecomeActive)], prune)
        disposables.add(ActionDisposable { observation.cancel() })
        return disposables
    }

    private func deletedMessages(engine: TelegramEngine, basePath: String) -> Signal<[EngineMessage.Id], NoError> {
        var input: [UInt8] = []
        input.append(counted: basePath.utf8)
        var reader = TelegramRustReader(ask(.messages, input))
        var ids: [EngineMessage.Id] = []
        while let peerId: Int64 = reader.word(), let namespace: Int32 = reader.word(), let id: Int32 = reader.word() {
            ids.append(EngineMessage.Id(peerId: EnginePeer.Id(peerId), namespace: namespace, id: id))
        }
        guard !ids.isEmpty else { return .complete() }
        return engine.messages.existingLocalMessageIds(Set(ids)) |> map { existing in
            ids.filter { !existing.contains($0) }
        }
    }

    private func flushAll() {
        queue.sync {
            writePending()
        }
    }

    private func writePending() {
        _ = ask(.flushAll)
    }

    private func ask(_ operation: Operation, _ payload: [UInt8] = []) -> [UInt8] {
        let input = [operation.rawValue] + payload
        return store.flatMap { telegram_html_rules($0, input, input.count).bytes } ?? []
    }

    private func key(_ context: HTMLWidgetContext) -> [UInt8] {
        var key: [UInt8] = []
        key.append(counted: context.basePath.utf8)
        key.append(littleEndian: context.accountPeerId.toInt64())
        key.append(littleEndian: context.messageId.peerId.toInt64())
        key.append(littleEndian: context.messageId.namespace)
        key.append(littleEndian: context.messageId.id)
        key.append(context.botProfilePeerId == nil ? 0 : 1)
        return key
    }

    private static func strings(_ bytes: [UInt8]) -> [String: String] {
        let limit = max(bytes.count, 256 * 1024)
        guard case let .record(values)? = LoomJSON.decodeUTF8(Data(bytes), maxBytes: limit, maxNodes: limit / 5 + 1, maxDepth: 1) else {
            return [:]
        }
        var strings: [String: String] = [:]
        for (key, value) in values {
            guard let string = value.asString else { return [:] }
            strings[key] = string
        }
        return strings
    }
}
