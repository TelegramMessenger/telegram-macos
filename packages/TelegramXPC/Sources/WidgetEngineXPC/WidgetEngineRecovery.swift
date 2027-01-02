import ContentDigest
import Foundation
import TelegramRust

final class WidgetEngineRecovery {
    static let shared = WidgetEngineRecovery()
    private let rules = telegram_helper_rules(0, [58], 1).object ?? 0

    deinit { _ = loom_bridge_free(rules) }

    enum Event: UInt8 { case failures, allows, contains, work, present, record, quarantine }

    @discardableResult
    func send(_ event: Event, flag: Bool = false, scope: String = "", generation: UInt64 = 0, attempt: UUID? = nil, html: String = "", digest: Bool = false) -> [UInt8]? {
        var input: [UInt8] = [59, event.rawValue, flag ? 1 : 0]
        input.append(littleEndian: ProcessInfo.processInfo.systemUptime.bitPattern)
        input.append(littleEndian: generation)
        input.append(littleEndian: UInt64(html.utf8.count))
        input.append(counted: scope.utf8)
        input.append(counted: (attempt?.uuidString ?? "").utf8)
        input.append(counted: digest ? SHA256Digest.hash(Array(html.utf8)) : [])
        return telegram_helper_rules(rules, input, input.count).bytes
    }

    var recordedFailures: Int { Int(send(.failures)?.first ?? .max) }

    var allowsConnection: Bool { send(.allows) == [1] }

    func contains(_ html: String, scope: String) -> Bool {
        let answer = send(.contains, scope: scope, html: html)
        return (answer == [2] ? send(.contains, scope: scope, html: html, digest: true) : answer) != [0]
    }

    func record(_ html: String?, scope: String, generation: UInt64, attempt: UUID, onlyIfSoleOwner: Bool = false) {
        send(.record, flag: onlyIfSoleOwner, scope: scope, generation: generation, attempt: attempt, html: html ?? "", digest: html != nil)
    }

    func quarantine(_ html: String, scope: String, attempt: UUID) {
        send(.quarantine, scope: scope, attempt: attempt, html: html, digest: true)
    }
}

final class WidgetEngineRecoverySession {
    private let lock = NSLock()
    private var html: String?
    private let scope: String
    private let attempt = UUID()
    private var generation: UInt64 = 0
    private var working = false
    private let recovery: WidgetEngineRecovery

    func opened(generation: UInt64) {
        lock.lock()
        self.generation = generation
        if html != nil { recovery.send(.present, flag: true, scope: scope, generation: generation, attempt: attempt) }
        recovery.send(.work, flag: working, scope: scope, generation: generation, attempt: attempt)
        lock.unlock()
    }

    init(scope: String, recovery: WidgetEngineRecovery = .shared) {
        self.scope = scope
        self.recovery = recovery
    }

    func start(_ html: String) -> Bool {
        guard recovery.allowsConnection, !recovery.contains(html, scope: scope) else { return false }
        lock.lock()
        self.html = html
        recovery.send(.present, flag: true, scope: scope, generation: generation, attempt: attempt)
        lock.unlock()
        return true
    }

    func taskStarted() {
        lock.lock()
        guard html != nil else { lock.unlock(); return }
        working = true
        recovery.send(.work, flag: working, scope: scope, generation: generation, attempt: attempt)
        lock.unlock()
    }

    func taskCompleted() {
        lock.lock()
        recovery.send(.work, flag: working, scope: scope, generation: generation, attempt: attempt)
        lock.unlock()
    }

    func failed(attributed: Bool = false) {
        lock.lock()
        let started = self.html != nil
        let html = self.html
        let generation = self.generation
        self.html = nil
        working = false
        lock.unlock()
        if attributed {
            recovery.send(.work, scope: scope, generation: generation, attempt: attempt)
            recovery.send(.present, scope: scope, generation: generation, attempt: attempt)
            if let html { recovery.quarantine(html, scope: scope, attempt: attempt) }
            return
        }
        if started { recovery.record(html, scope: scope, generation: generation, attempt: attempt, onlyIfSoleOwner: true) }
    }

    func closing() -> Bool {
        lock.lock()
        let isRunning = html != nil && generation > 0
        lock.unlock()
        if !isRunning { closed() }
        return isRunning
    }

    func closed() {
        lock.lock()
        html = nil
        working = false
        recovery.send(.work, scope: scope, generation: generation, attempt: attempt)
        recovery.send(.present, scope: scope, generation: generation, attempt: attempt)
        lock.unlock()
    }

    deinit { closed() }
}
