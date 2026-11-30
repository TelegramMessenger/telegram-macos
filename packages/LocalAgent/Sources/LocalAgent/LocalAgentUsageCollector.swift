import AppKit
import SwiftSignalKit

public struct LocalAgentUsageEvent: Equatable {
    public enum Kind: String {
        case chat
        case feature
    }

    public enum ChatType: String {
        case `private`
        case group
        case channel
        case bot
        case saved
    }

    public let kind: Kind
    public let name: String
    public let type: ChatType?
    public let at: TimeInterval

    public init(kind: Kind, name: String, type: ChatType? = nil, at: TimeInterval = Date().timeIntervalSince1970) {
        self.kind = kind
        self.name = name
        self.type = kind == .chat ? type : nil
        self.at = at
    }

    var json: [String: Any] {
        var json: [String: Any] = ["kind": kind.rawValue, "name": name, "at": Int(at)]
        if let type {
            json["type"] = type.rawValue
        }
        return json
    }

    func repeats(_ other: LocalAgentUsageEvent) -> Bool {
        return kind == other.kind && name == other.name && type == other.type && abs(at - other.at) < LocalAgentUsageCollector.repeatWindow
    }
}

public final class LocalAgentUsageCollector {
    public static let shared = LocalAgentUsageCollector()

    public static let capacity = 1000
    public static let batchSize = 500
    public static let flushInterval: Double = 300
    public static let repeatWindow: TimeInterval = 120

    private let queue = Queue(name: "LocalAgentUsageCollector")
    private let isLearning: () -> Bool
    private let makeClient: () -> LocalAgentClient
    private let passcodeGate: LocalAgentPasscodeGate
    private var buffer: [LocalAgentUsageEvent] = []
    private var timer: SwiftSignalKit.Timer?
    private var observers: [NSObjectProtocol] = []
    private var flushing = false

    public init(isLearning: @escaping () -> Bool = { AIAssistantService.shared.isAvailable && AIAssistantService.shared.currentConnection.status?.learnUsage == true }, makeClient: @escaping () -> LocalAgentClient = { LocalAgentClient() }, passcodeGate: LocalAgentPasscodeGate = .shared) {
        self.isLearning = isLearning
        self.makeClient = makeClient
        self.passcodeGate = passcodeGate
    }

    public func start() {
        queue.async { [weak self] in
            guard let self, self.timer == nil else {
                return
            }
            let timer = SwiftSignalKit.Timer(timeout: LocalAgentUsageCollector.flushInterval, repeat: true, completion: { [weak self] in
                self?.flushOnQueue(timeout: 10)
            }, queue: self.queue)
            self.timer = timer
            timer.start()
        }
        Queue.mainQueue().async { [weak self] in
            guard let self, self.observers.isEmpty else {
                return
            }
            let center = NotificationCenter.default
            self.observers = [
                center.addObserver(forName: NSApplication.willResignActiveNotification, object: nil, queue: nil, using: { [weak self] _ in
                    self?.flush()
                }),
                center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil, using: { [weak self] _ in
                    self?.flushNow()
                }),
            ]
        }
    }

    public func record(_ event: LocalAgentUsageEvent) {
        let name = event.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            return
        }
        let event = LocalAgentUsageEvent(kind: event.kind, name: name, type: event.type, at: event.at)
        queue.async { [weak self] in
            self?.append(event)
        }
    }

    public func recordChat(name: String, type: LocalAgentUsageEvent.ChatType) {
        record(LocalAgentUsageEvent(kind: .chat, name: name, type: type))
    }

    public func recordFeature(_ name: String) {
        record(LocalAgentUsageEvent(kind: .feature, name: name))
    }

    public func flush() {
        queue.async { [weak self] in
            self?.flushOnQueue(timeout: 10)
        }
    }

    public func flushNow(timeout: Int = 2) {
        queue.sync {
            self.flushOnQueue(timeout: timeout)
        }
    }

    private func append(_ event: LocalAgentUsageEvent) {
        guard isLearning() else {
            buffer.removeAll()
            return
        }
        if let last = buffer.last, last.repeats(event) {
            return
        }
        buffer.append(event)
        if buffer.count > LocalAgentUsageCollector.capacity {
            buffer.removeFirst(buffer.count - LocalAgentUsageCollector.capacity)
        }
    }

    private func flushOnQueue(timeout: Int) {
        guard !flushing, !buffer.isEmpty, !passcodeGate.isLocked else {
            return
        }
        guard isLearning() else {
            buffer.removeAll()
            return
        }
        flushing = true
        defer {
            flushing = false
        }
        let client = makeClient()
        guard client.isAvailable else {
            return
        }
        let access = LocalAgentOperationAccess(gates: [passcodeGate])
        while !buffer.isEmpty {
            let batch = Array(buffer.prefix(LocalAgentUsageCollector.batchSize))
            switch access.perform({ client.recordUsage(batch.map { $0.json }, timeout: timeout) }) {
            case let .success(learnUsage):
                buffer.removeFirst(batch.count)
                if !learnUsage {
                    buffer.removeAll()
                    AIAssistantService.shared.refresh()
                }
            case .failure:
                return
            }
        }
    }
}

extension AIAssistantService {
    public func setMemorySettings(learnUsage: Bool? = nil, deep: Bool? = nil) -> Signal<(learnUsage: Bool, deep: Bool), LocalAgentError> {
        return perform { $0.setMemorySettings(learnUsage: learnUsage, deep: deep) } |> afterNext { [weak self] _ in
            self?.refresh()
        }
    }
}
