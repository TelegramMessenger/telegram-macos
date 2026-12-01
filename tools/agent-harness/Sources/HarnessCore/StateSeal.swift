import Foundation

public protocol SealableState {
    static var sealName: String { get }
    static var sealDefaults: Self { get }
    var sealObject: [String: Any] { get }
    init?(sealObject: [String: Any])
    func meet(_ other: Self) -> Self
    func strictest() -> Self
}

public final class StateSeal {
    public static let account = "state-seal"
    public static let markerName = "sealed"

    private static let currentLock = NSLock()
    private static var currentValue: StateSeal?

    public static var current: StateSeal? {
        get {
            currentLock.lock()
            defer { currentLock.unlock() }
            return currentValue
        }
        set {
            currentLock.lock()
            currentValue = newValue
            currentLock.unlock()
        }
    }

    enum Snapshot {
        case unknown
        case unavailable
        case missing
        case known([String: [String: Any]])
    }

    let directory: URL
    let journal: Journal?
    public var onRejected: (_ file: String, _ aside: String?) -> Void = { _, _ in }
    private let load: (Bool) -> KeychainRead
    private let store: (String) -> Bool
    private let lock = NSRecursiveLock()
    private var files: [String: URL] = [:]
    private var raw: [String: () -> [String: Any]] = [:]
    private var sealed: [String: [String: Any]]?
    private var extras: [String: [String: Any]] = [:]
    private var pendingExtras = false
    private var trusted: [String: Data] = [:]
    private var pending: Set<String> = []
    private var lastRejected: [String: Data] = [:]
    private var launchStates: [String: [String: Any]] = [:]

    public init(directory: URL, journal: Journal?, load: @escaping (Bool) -> KeychainRead, store: @escaping (String) -> Bool) {
        self.directory = directory
        self.journal = journal
        self.load = load
        self.store = store
    }

    public convenience init(secrets: SecretStore, directory: URL, journal: Journal?) {
        self.init(directory: directory, journal: journal, load: { interactive in
            secrets.read(account: StateSeal.account, interactive: interactive, owned: true)
        }, store: { value in
            (try? secrets.setOwned(account: StateSeal.account, value: value)) != nil
        })
    }

    public func register<S: SealableState>(_ type: S.Type, url: URL, raw read: @escaping () -> S) {
        lock.lock()
        files[S.sealName] = url.standardizedFileURL
        raw[S.sealName] = { read().sealObject }
        lock.unlock()
    }

    static func canonical(_ object: [String: Any]) -> Data {
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    static func decode(_ data: Data) -> [String: Any]? {
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    var markerURL: URL {
        return directory.appendingPathComponent(StateSeal.markerName)
    }

    var wasSealedBefore: Bool {
        return FileManager.default.fileExists(atPath: markerURL.path)
    }

    private func readSnapshotLocked(interactive: Bool) -> Snapshot {
        if let sealed {
            return .known(sealed)
        }
        switch load(interactive) {
        case let .value(text):
            guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any], let states = object["files"] as? [String: [String: Any]] else {
                journal?.log("seal", "the sealed settings in the Keychain couldn't be read; the strictest settings apply")
                sealed = [:]
                return .known([:])
            }
            sealed = states
            extras = object["extras"] as? [String: [String: Any]] ?? extras
            return .known(states)
        case .missing:
            return .missing
        case .unavailable:
            return .unavailable
        }
    }

    private func writeSnapshotLocked(_ states: [String: [String: Any]]) -> Bool {
        let object: [String: Any] = ["version": 1, "files": states, "extras": extras]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), store(String(decoding: data, as: UTF8.self)) else {
            return false
        }
        sealed = states
        pendingExtras = false
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !wasSealedBefore {
            FileManager.default.createFile(atPath: markerURL.path, contents: Data("1".utf8))
        }
        return true
    }

    private func sealLocked(_ name: String, _ object: [String: Any]) -> Bool {
        guard case let .known(states) = readSnapshotLocked(interactive: false) else {
            pending.insert(name)
            return false
        }
        if let current = states[name], StateSeal.canonical(current) == StateSeal.canonical(object) {
            pending.remove(name)
            return true
        }
        var next = states
        next[name] = object
        guard writeSnapshotLocked(next) else {
            journal?.log("seal", "couldn't seal \(name) in the Keychain; it is sealed at the next chance")
            pending.insert(name)
            return false
        }
        pending.remove(name)
        return true
    }

    public func migrate() {
        lock.lock()
        defer { lock.unlock() }
        for (name, read) in raw where launchStates[name] == nil {
            launchStates[name] = read()
        }
        switch readSnapshotLocked(interactive: true) {
        case .known:
            for name in pending {
                if let data = trusted[name], let object = StateSeal.decode(data) {
                    _ = sealLocked(name, object)
                }
            }
        case .missing:
            firstSealLocked()
        case .unavailable, .unknown:
            journal?.log("seal", "the Keychain can't be read yet; the strictest settings apply until it can")
        }
    }

    private func firstSealLocked() {
        guard !wasSealedBefore else {
            journal?.log("seal", "the sealed settings are gone from the Keychain; the strictest settings apply until the user changes them in Dictator")
            onRejected("Keychain: \(StateSeal.account)", nil)
            if writeSnapshotLocked([:]) {
                return
            }
            sealed = [:]
            return
        }
        guard writeSnapshotLocked(launchStates) else {
            journal?.log("seal", "couldn't seal the settings in the Keychain yet")
            return
        }
        for (name, object) in launchStates {
            trusted[name] = StateSeal.canonical(object)
        }
        journal?.log("seal", "sealed \(launchStates.keys.sorted().joined(separator: ", ")) as they were")
    }

    public func extra(_ key: String) -> [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        _ = readSnapshotLocked(interactive: false)
        return extras[key]
    }

    public func setExtra(_ key: String, _ value: [String: Any]?) {
        lock.lock()
        defer { lock.unlock() }
        extras[key] = value
        guard case let .known(states) = readSnapshotLocked(interactive: false), writeSnapshotLocked(states) else {
            pendingExtras = true
            return
        }
    }

    public static var lockedFailure: HarnessFailure {
        return HarnessFailure(CoreL10n.message("seal.unlock.the.keychain.first"))
    }

    public func guards(_ url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return files.values.contains(url.standardizedFileURL)
    }

    public static func refuseWhileLocked(_ url: URL) throws {
        guard let seal = current, seal.guards(url), !seal.canVerify else {
            return
        }
        throw lockedFailure
    }

    public func didWrite<S: SealableState>(_ state: S, at url: URL) {
        let name = S.sealName
        let object = state.sealObject
        lock.lock()
        defer { lock.unlock() }
        guard files[name] == url.standardizedFileURL else { return }
        trusted[name] = StateSeal.canonical(object)
        lastRejected[name] = nil
        _ = sealLocked(name, object)
    }

    public var canVerify: Bool {
        lock.lock()
        defer { lock.unlock() }
        if case .known = readSnapshotLocked(interactive: false) {
            return true
        }
        return false
    }

    public func resolve<S: SealableState>(_ edited: S, at url: URL, rewrite: ((S) -> Void)?) -> S {
        return resolveVerified(edited, at: url, rewrite: rewrite).state
    }

    public func resolveVerified<S: SealableState>(_ edited: S, at url: URL, rewrite: ((S) -> Void)?) -> (state: S, verified: Bool) {
        let name = S.sealName
        let data = StateSeal.canonical(edited.sealObject)
        lock.lock()
        defer { lock.unlock() }
        guard files[name] == url.standardizedFileURL else {
            return (edited, true)
        }
        var snapshot = readSnapshotLocked(interactive: false)
        if case .missing = snapshot {
            if launchStates.isEmpty {
                for (key, read) in raw {
                    launchStates[key] = read()
                }
            }
            firstSealLocked()
            snapshot = readSnapshotLocked(interactive: false)
        }
        let memory = trusted[name].flatMap(StateSeal.decode).flatMap(S.init(sealObject:))
        guard case let .known(states) = snapshot else {
            if trusted[name] == data {
                return (edited, false)
            }
            return (edited.meet(memory ?? edited.strictest()), false)
        }
        if pendingExtras {
            _ = writeSnapshotLocked(states)
        }
        if trusted[name] == data {
            if pending.contains(name), let object = StateSeal.decode(data) {
                _ = sealLocked(name, object)
            }
            return (edited, true)
        }
        let last = states[name].flatMap(S.init(sealObject:))
        if memory == nil, let last, StateSeal.canonical(last.sealObject) == data {
            trusted[name] = data
            return (edited, true)
        }
        let base = memory ?? last ?? edited.strictest()
        let resolved = edited.meet(base)
        let resolvedObject = resolved.sealObject
        if StateSeal.canonical(resolvedObject) == data {
            trusted[name] = data
            _ = sealLocked(name, resolvedObject)
            journal?.log("seal", "\(url.lastPathComponent) was changed outside Dictator; the change only tightens, so it is kept")
            return (edited, true)
        }
        if lastRejected[name] == data, let memory {
            return (memory, true)
        }
        let aside = keepAside(url)
        rewrite?(resolved)
        trusted[name] = StateSeal.canonical(resolvedObject)
        _ = sealLocked(name, resolvedObject)
        lastRejected[name] = data
        let reason = last == nil && memory == nil ? "it has no sealed state, so the strictest settings apply" : "the part that gives the agent more is ignored"
        journal?.log("seal", "\(url.lastPathComponent) was changed outside Dictator; \(reason)\(aside.map { " (the edited file is kept as \($0))" } ?? "")")
        onRejected(url.lastPathComponent, aside)
        return (resolved, true)
    }

    private func keepAside(_ url: URL) -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        let stem = url.deletingPathExtension().lastPathComponent
        let aside = url.deletingLastPathComponent().appendingPathComponent("\(stem).rejected-\(Int(Date().timeIntervalSince1970 * 1000)).json")
        guard (try? FileManager.default.copyItem(at: url, to: aside)) != nil else {
            return nil
        }
        return aside.lastPathComponent
    }
}

extension HarnessToolHandler {
    static func stricter(_ left: String, _ right: String) -> String {
        let leftRank = strictness[left] ?? 0
        let rightRank = strictness[right] ?? 0
        let chosen = leftRank <= rightRank ? left : right
        return strictness[chosen] == nil ? "deny" : chosen
    }
}

extension TelegramPermissions: SealableState {
    public static let sealName = "telegram-permissions"
    public static var sealDefaults: TelegramPermissions { TelegramPermissions() }

    public var sealObject: [String: Any] {
        return json
    }

    public init?(sealObject object: [String: Any]) {
        self.init()
        enabled = object["enabled"] as? Bool ?? true
        fullAccess = object["fullAccess"] as? Bool == true
        for (action, rule) in object["actions"] as? [String: String] ?? [:] {
            actions[action] = rule
        }
        blockedChats = object["blockedChats"] as? [String] ?? []
        maxMessages = object["maxMessages"] as? Int ?? 30
    }

    public func meet(_ other: TelegramPermissions) -> TelegramPermissions {
        var result = self
        result.enabled = enabled && other.enabled
        result.fullAccess = fullAccess && other.fullAccess
        for action in Set(actions.keys).union(other.actions.keys) {
            result.actions[action] = HarnessToolHandler.stricter(actions[action] ?? "deny", other.actions[action] ?? "deny")
        }
        let blocked = Set(blockedChats.map { $0.lowercased() })
        result.blockedChats = blockedChats + other.blockedChats.filter { !blocked.contains($0.lowercased()) }
        result.maxMessages = min(maxMessages, other.maxMessages)
        return result
    }

    public func strictest() -> TelegramPermissions {
        var result = self
        result.fullAccess = false
        for (action, rule) in actions {
            result.actions[action] = HarnessToolHandler.stricter(rule, "confirm")
        }
        result.maxMessages = min(maxMessages, TelegramPermissions().maxMessages)
        return result
    }
}

extension MacPermissions: SealableState {
    public static let sealName = "mac-permissions"
    public static var sealDefaults: MacPermissions { MacPermissions() }

    public var sealObject: [String: Any] {
        return ["enabled": enabled, "scripts": scripts]
    }

    public init?(sealObject object: [String: Any]) {
        self.init()
        enabled = object["enabled"] as? Bool ?? true
        for (name, rule) in object["scripts"] as? [String: String] ?? [:] where scripts[name] != nil {
            scripts[name] = rule
        }
    }

    public func meet(_ other: MacPermissions) -> MacPermissions {
        var result = self
        result.enabled = enabled && other.enabled
        for script in Set(scripts.keys).union(other.scripts.keys) {
            result.scripts[script] = HarnessToolHandler.stricter(scripts[script] ?? "deny", other.scripts[script] ?? "deny")
        }
        return result
    }

    public func strictest() -> MacPermissions {
        var result = self
        for (script, rule) in scripts {
            result.scripts[script] = HarnessToolHandler.stricter(rule, "confirm")
        }
        return result
    }
}

public struct ConfigGuards: SealableState, Equatable {
    public static let sealName = "config"
    public static var sealDefaults: ConfigGuards { ConfigGuards(HarnessConfig.default) }

    public var lockdown: Bool
    public var lockdownRestore: HarnessConfig.LockdownRestore?
    public var internet: Bool
    public var autoApprove: Bool
    public var dailyRequestLimit: Int
    public var providerConfigured: Bool

    public init(_ config: HarnessConfig) {
        lockdown = config.lockdown
        lockdownRestore = config.lockdownRestore
        internet = config.internet
        autoApprove = config.autoApprove
        dailyRequestLimit = config.dailyRequestLimit
        providerConfigured = config.providerConfigured
    }

    public var sealObject: [String: Any] {
        var object: [String: Any] = ["lockdown": lockdown, "internet": internet, "autoApprove": autoApprove, "dailyRequestLimit": dailyRequestLimit, "providerConfigured": providerConfigured]
        if let lockdownRestore {
            object["lockdownRestore"] = ["internet": lockdownRestore.internet, "autoApprove": lockdownRestore.autoApprove]
        }
        return object
    }

    public init?(sealObject object: [String: Any]) {
        guard let lockdown = object["lockdown"] as? Bool, let internet = object["internet"] as? Bool, let autoApprove = object["autoApprove"] as? Bool, let limit = (object["dailyRequestLimit"] as? NSNumber)?.intValue else {
            return nil
        }
        self.lockdown = lockdown
        self.internet = internet
        self.autoApprove = autoApprove
        dailyRequestLimit = limit
        providerConfigured = object["providerConfigured"] as? Bool ?? false
        lockdownRestore = (object["lockdownRestore"] as? [String: Any]).map { HarnessConfig.LockdownRestore(internet: $0["internet"] as? Bool ?? false, autoApprove: $0["autoApprove"] as? Bool ?? false) }
    }

    var restoreValues: HarnessConfig.LockdownRestore {
        return lockdown ? (lockdownRestore ?? HarnessConfig.LockdownRestore(internet: false, autoApprove: false)) : HarnessConfig.LockdownRestore(internet: internet, autoApprove: autoApprove)
    }

    public static let strictestDailyLimit = 100

    static func tighterLimit(_ left: Int, _ right: Int) -> Int {
        return UsageCounter.isLooser(left, than: right) ? right : left
    }

    public func meet(_ other: ConfigGuards) -> ConfigGuards {
        var result = self
        result.lockdown = lockdown || other.lockdown
        result.internet = internet && other.internet && !result.lockdown
        result.autoApprove = autoApprove && other.autoApprove && !result.lockdown
        result.dailyRequestLimit = ConfigGuards.tighterLimit(dailyRequestLimit, other.dailyRequestLimit)
        result.providerConfigured = providerConfigured || other.providerConfigured
        if result.lockdown {
            let mine = restoreValues
            let theirs = other.restoreValues
            result.lockdownRestore = HarnessConfig.LockdownRestore(internet: mine.internet && theirs.internet, autoApprove: mine.autoApprove && theirs.autoApprove)
        } else {
            result.lockdownRestore = nil
        }
        return result
    }

    public func strictest() -> ConfigGuards {
        var result = self
        result.lockdown = true
        result.internet = false
        result.autoApprove = false
        result.lockdownRestore = HarnessConfig.LockdownRestore(internet: false, autoApprove: false)
        result.dailyRequestLimit = ConfigGuards.tighterLimit(dailyRequestLimit, ConfigGuards.strictestDailyLimit)
        result.providerConfigured = true
        return result
    }

    public func apply(to config: inout HarnessConfig) {
        config.lockdown = lockdown
        config.lockdownRestore = lockdownRestore
        config.internet = internet
        config.autoApprove = autoApprove
        config.dailyRequestLimit = dailyRequestLimit
        config.providerConfigured = providerConfigured
    }
}
