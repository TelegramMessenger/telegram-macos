import PlatformServices
import Foundation
import HTMLBubblePolicy
import SwiftSignalKit
import TelegramCore
import WidgetSandbox
import LoomCore

private extension HTMLWidgetKey {
    init(_ context: HTMLWidgetContext) {
        let messageId = context.messageId
        self.init(basePath: context.basePath, accountPeerId: context.accountPeerId.toInt64(), message: HTMLWidgetMessage(peerId: messageId.peerId.toInt64(), namespace: messageId.namespace, id: messageId.id), isProfile: context.botProfilePeerId != nil)
    }
}

public final class HTMLWidgetStorage {
    public static let shared = HTMLWidgetStorage()

    private var values = HTMLWidgetValues()
    private var pruning = HTMLWidgetPruning()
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
    }

    func storage(for context: HTMLWidgetContext) -> WidgetStorage {
        return queue.sync {
            let key = HTMLWidgetKey(context)
            return WidgetStorage(local: values.local(key, read: HTMLWidgetStorage.read), session: values.session(key))
        }
    }

    func commit(_ area: WidgetStorageArea, values: [String: String], context: HTMLWidgetContext) {
        queue.sync {
            let key = HTMLWidgetKey(context)
            switch area {
            case .local:
                if self.values.setLocal(values, for: key) {
                    queue.asyncAfter(deadline: .now() + HTMLWidgetValues.writeDelay) { [weak self] in
                        self?.writePending()
                    }
                }
            case .session:
                self.values.setSession(values, for: key)
            }
        }
    }

    func flush(_ context: HTMLWidgetContext) {
        queue.async {
            let key = HTMLWidgetKey(context)
            if let values = self.values.takePending(key) {
                HTMLWidgetFiles.write(values, key: key)
            }
        }
    }

    public func removeAll(basePath: String, peerId: EnginePeer.Id? = nil) {
        remove(peerId.map { .peer($0.toInt64()) } ?? .all, basePath: basePath)
    }

    private func remove(_ removal: HTMLWidgetRemoval, basePath: String) {
        queue.async {
            self.values.forget(removal, basePath: basePath)
            HTMLWidgetFiles.remove(removal, basePath: basePath)
        }
    }

    public func pruneDeletedMessages(engine: TelegramEngine, basePath: String) -> Disposable {
        let disposables = DisposableSet()
        let prune = { [weak self, weak disposables] in
            guard let self = self, let disposables = disposables, self.pruning.start(basePath: basePath, now: CFAbsoluteTimeGetCurrent()) else {
                return
            }
            disposables.add(self.deletedMessages(engine: engine, basePath: basePath).start(next: { [weak self] messages in
                guard !messages.isEmpty else {
                    return
                }
                self?.remove(.messages(Set(messages)), basePath: basePath)
            }))
        }
        prune()
        let observation = NotificationCenter.default.observe([Platform.current.application.notification(.didBecomeActive)], prune)
        disposables.add(ActionDisposable { observation.cancel() })
        return disposables
    }

    private func deletedMessages(engine: TelegramEngine, basePath: String) -> Signal<[HTMLWidgetMessage], NoError> {
        let messages = HTMLWidgetFiles.messages(basePath: basePath)
        guard !messages.isEmpty else { return .complete() }
        let ids = Set(messages.map { EngineMessage.Id(peerId: EnginePeer.Id($0.peerId), namespace: $0.namespace, id: $0.id) })
        return engine.messages.existingLocalMessageIds(ids) |> map { existing in
            messages.filter { !existing.contains(EngineMessage.Id(peerId: EnginePeer.Id($0.peerId), namespace: $0.namespace, id: $0.id)) }
        }
    }

    private func flushAll() {
        queue.sync {
            writePending()
        }
    }

    private func writePending() {
        for (key, values) in values.takePending() {
            HTMLWidgetFiles.write(values, key: key)
        }
    }

    private static func read(_ path: String) -> [String: String] {
        guard let data = HTMLWidgetFiles.data(atPath: path),
              case let .record(values)? = LoomJSON.decodeUTF8(data, maxBytes: HTMLWidgetFiles.maximumSize, maxNodes: HTMLWidgetFiles.maximumSize / 5 + 1, maxDepth: 1) else {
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
