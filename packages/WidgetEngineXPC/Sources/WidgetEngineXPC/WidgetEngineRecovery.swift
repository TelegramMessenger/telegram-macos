import Foundation
import CommonCrypto

final class WidgetEngineRecovery {
    enum Work { case engine, native }

    static let shared = WidgetEngineRecovery()
    private let lock = NSLock()
    private var poisoned: [(scope: String, bytes: Int, digest: Data, generations: [String])] = []
    private var failures: [(key: String, time: TimeInterval, suspect: UUID?)] = []
    private var work: [String: [UUID: Work]] = [:]
    private var live: [String: Set<UUID>] = [:]
    private let endpoints = NSMapTable<NSXPCListenerEndpoint, NSString>.weakToStrongObjects()

    func scope(for endpoint: NSXPCListenerEndpoint) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let scope = endpoints.object(forKey: endpoint) { return scope as String }
        let scope = UUID().uuidString
        endpoints.setObject(scope as NSString, forKey: endpoint)
        return scope
    }

    var recordedFailures: Int {
        lock.lock()
        defer { lock.unlock() }
        return failures.count
    }

    var allowsConnection: Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        return failures.filter { now - $0.time < 60 }.count < 8
    }

    func contains(_ html: String, scope: String) -> Bool {
        let bytes = html.utf8.count
        lock.lock()
        let candidates = poisoned.filter { $0.scope == scope && $0.bytes == bytes && $0.generations.count >= 2 }
        lock.unlock()
        guard !candidates.isEmpty else { return false }
        let digest = Self.digest(html)
        return candidates.contains { $0.digest == digest }
    }

    private func key(scope: String, processIdentifier: Int32, attempt: UUID) -> String {
        return scope + "|" + (processIdentifier > 0 ? String(processIdentifier) : attempt.uuidString)
    }

    func setWork(_ phase: Work?, scope: String, processIdentifier: Int32, attempt: UUID) {
        guard processIdentifier > 0 else { return }
        let key = key(scope: scope, processIdentifier: processIdentifier, attempt: attempt)
        lock.lock()
        defer { lock.unlock() }
        if let phase {
            work[key, default: [:]][attempt] = phase
        } else {
            work[key]?.removeValue(forKey: attempt)
            if work[key]?.isEmpty == true { work.removeValue(forKey: key) }
        }
    }

    func setPresent(_ present: Bool, scope: String, processIdentifier: Int32, attempt: UUID) {
        guard processIdentifier > 0 else { return }
        let key = key(scope: scope, processIdentifier: processIdentifier, attempt: attempt)
        lock.lock()
        defer { lock.unlock() }
        if present {
            live[key, default: []].insert(attempt)
        } else {
            live[key]?.remove(attempt)
            if live[key]?.isEmpty == true { live.removeValue(forKey: key) }
        }
    }

    func record(_ html: String?, scope: String, processIdentifier: Int32, attempt: UUID, onlyIfSoleOwner: Bool = false) {
        let digest = html.map(Self.digest)
        let now = ProcessInfo.processInfo.systemUptime
        let key = key(scope: scope, processIdentifier: processIdentifier, attempt: attempt)
        lock.lock()
        defer { lock.unlock() }
        failures = failures.filter { now - $0.time < 60 }
        let previous = failures.first { $0.key == key }
        let suspect: UUID?
        if let previous {
            suspect = previous.suspect
        } else {
            suspect = work[key]?.count == 1 && live[key]?.count == 1 ? work[key]?.keys.first : nil
        }
        work.removeValue(forKey: key)
        live.removeValue(forKey: key)
        if let html, let digest, !onlyIfSoleOwner || suspect == attempt {
            poison(html, digest: digest, scope: scope, generation: key)
        }
        if previous == nil { failures.append((key, now, suspect)) }
        failures = Array(failures.suffix(8))
    }

    func quarantine(_ html: String, scope: String, attempt: UUID) {
        let digest = Self.digest(html)
        lock.lock()
        defer { lock.unlock() }
        poison(html, digest: digest, scope: scope, generation: key(scope: scope, processIdentifier: 0, attempt: attempt))
    }

    private func poison(_ html: String, digest: Data, scope: String, generation: String) {
        var generations = poisoned.first { $0.scope == scope && $0.digest == digest }?.generations ?? []
        if !generations.contains(generation) { generations.append(generation) }
        poisoned.removeAll { $0.scope == scope && $0.digest == digest }
        poisoned.append((scope, html.utf8.count, digest, Array(generations.suffix(2))))
        poisoned = Array(poisoned.suffix(256))
    }

    private static func digest(_ html: String) -> Data {
        var result = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        Data(html.utf8).withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG($0.count), &result) }
        return Data(result)
    }
}

final class WidgetEngineRecoverySession {
    private let lock = NSLock()
    private var html: String?
    private let scope: String
    private let attempt = UUID()
    private var processIdentifier: Int32 = 0
    private var work: WidgetEngineRecovery.Work?
    private let recovery: WidgetEngineRecovery

    func opened(processIdentifier: Int32) {
        lock.lock()
        self.processIdentifier = processIdentifier
        if html != nil { recovery.setPresent(true, scope: scope, processIdentifier: processIdentifier, attempt: attempt) }
        recovery.setWork(work, scope: scope, processIdentifier: processIdentifier, attempt: attempt)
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
        recovery.setPresent(true, scope: scope, processIdentifier: processIdentifier, attempt: attempt)
        lock.unlock()
        return true
    }

    func taskStarted() {
        lock.lock()
        guard html != nil else { lock.unlock(); return }
        work = .engine
        recovery.setWork(work, scope: scope, processIdentifier: processIdentifier, attempt: attempt)
        lock.unlock()
    }

    func taskCompleted() {
        lock.lock()
        if work != nil { work = .native }
        recovery.setWork(work, scope: scope, processIdentifier: processIdentifier, attempt: attempt)
        lock.unlock()
    }

    func failed(attributed: Bool = false) {
        lock.lock()
        let started = self.html != nil
        let html = self.html
        let processIdentifier = self.processIdentifier
        self.html = nil
        work = nil
        lock.unlock()
        if attributed {
            recovery.setWork(nil, scope: scope, processIdentifier: processIdentifier, attempt: attempt)
            recovery.setPresent(false, scope: scope, processIdentifier: processIdentifier, attempt: attempt)
            if let html { recovery.quarantine(html, scope: scope, attempt: attempt) }
            return
        }
        if started { recovery.record(html, scope: scope, processIdentifier: processIdentifier, attempt: attempt, onlyIfSoleOwner: true) }
    }

    func closing() -> Int32? {
        lock.lock()
        let processIdentifier = html != nil ? self.processIdentifier : 0
        lock.unlock()
        guard processIdentifier > 0 else {
            closed()
            return nil
        }
        return processIdentifier
    }

    func closed() {
        lock.lock()
        html = nil
        work = nil
        recovery.setWork(nil, scope: scope, processIdentifier: processIdentifier, attempt: attempt)
        recovery.setPresent(false, scope: scope, processIdentifier: processIdentifier, attempt: attempt)
        lock.unlock()
    }

    deinit { closed() }
}
