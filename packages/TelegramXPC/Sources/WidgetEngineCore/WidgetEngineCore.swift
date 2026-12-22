import Foundation
import WidgetEngineContract

package protocol WidgetEngineRunner: AnyObject {
    associatedtype Config
    func apply(_ message: WidgetEngineMessage<Config>)
    func close()
}

package final class WidgetEngineCore<Engine: WidgetEngineRunner> {
    package enum Refusal {
        case invalid
        case notOpen
    }

    private let sandboxed: Bool
    private let requiredBackend: String?
    private let lock = NSLock()
    private var running: (engine: Engine, backend: String)?
    private var priorityHold: (() -> Void)?
    private var closed = false

    package init(sandboxed: Bool, requiredBackend: String?) {
        self.sandboxed = sandboxed
        self.requiredBackend = requiredBackend
    }

    private var current: Engine? {
        lock.lock()
        defer { lock.unlock() }
        return running?.engine
    }

    package var holdsPriority: Bool {
        lock.lock()
        defer { lock.unlock() }
        return priorityHold != nil
    }

    package func open<Backend: RawRepresentable>(features: String, backend: String, make: (Set<String>, Backend) -> Engine) -> String? where Backend.RawValue == String {
        guard features.utf8.count <= 4096, backend.utf8.count <= 64 else { return "invalid widget options" }
        guard sandboxed else { return "the widget engine service is not sandboxed" }
        guard let known = Backend(rawValue: backend) else { return "unknown widget engine backend" }
        if let requiredBackend, backend != requiredBackend { return "the widget engine service runs only \(requiredBackend)" }
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return "the widget engine session is closed" }
        if let running { return running.backend == backend ? nil : "the widget engine backend is already set" }
        running = (make(WidgetEngineXPCInterface.decode(features: features), known), backend)
        return nil
    }

    @discardableResult
    package func send(_ message: WidgetEngineMessage<Engine.Config>) -> Refusal? {
        guard message.isAdmitted else { return .invalid }
        guard let engine = current else { return .notOpen }
        engine.apply(message)
        return nil
    }

    package func engine(for call: WidgetEngineCall) -> Engine? {
        return call.isAdmitted ? current : nil
    }

    package func holdPriority(_ release: @escaping () -> Void) {
        lock.lock()
        let previous = closed ? release : priorityHold
        if !closed { priorityHold = release }
        lock.unlock()
        previous?()
    }

    package func releasePriority() {
        lock.lock()
        let hold = priorityHold
        priorityHold = nil
        lock.unlock()
        hold?()
    }

    package func close() {
        lock.lock()
        closed = true
        let engine = running?.engine
        running = nil
        lock.unlock()
        engine?.close()
        releasePriority()
    }
}
