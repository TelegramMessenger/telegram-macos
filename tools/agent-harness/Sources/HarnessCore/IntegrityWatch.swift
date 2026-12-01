import Foundation

public final class IntegrityWatch: @unchecked Sendable {
    public struct Entry: Equatable {
        public var kind: String
        public var mode: Int
        public var hash: String
        public var size: Int
        public var link: String
        public var stored: Bool

        public init(kind: String, mode: Int = 0, hash: String = "", size: Int = 0, link: String = "", stored: Bool = false) {
            self.kind = kind
            self.mode = mode
            self.hash = hash
            self.size = size
            self.link = link
            self.stored = stored
        }

        init?(_ object: Any?) {
            guard let object = object as? [String: Any], let kind = object["t"] as? String else {
                return nil
            }
            self.init(kind: kind, mode: (object["m"] as? NSNumber)?.intValue ?? 0, hash: object["h"] as? String ?? "", size: (object["s"] as? NSNumber)?.intValue ?? 0, link: object["k"] as? String ?? "", stored: object["o"] as? Bool ?? false)
        }

        var json: [String: Any] {
            return ["t": kind, "m": mode, "h": hash, "s": size, "k": link, "o": stored]
        }

        func same(as other: Entry) -> Bool {
            return kind == other.kind && mode == other.mode && hash == other.hash && link == other.link
        }
    }

    public typealias Manifest = [String: Entry]

    public struct Change: Equatable {
        public var path: String
        public var before: Entry?
        public var after: Entry?
    }

    public struct Notice: Equatable {
        public var session: String
        public var undone: [String]
        public var failed: [String]
        public var keepable: Bool
        public var unchecked = false
        public var install = false
    }

    public struct Program: Equatable {
        public var pid: Int
        public var label: String
    }

    public struct Programs: Equatable {
        public var session: String
        public var programs: [Program]
    }

    public struct Snapshot: Equatable {
        public var entries: Manifest
        public var truncated: [String]
    }

    struct Turn {
        var session: String
        var watched: Bool
        var snapshot: Snapshot?
        var since: Date?
        var started = Date()
        var overlappedMaintenance = false
    }

    struct Exemption {
        var session: String
        var paths: [String]
        var at: Date
        var callId: String
        var hashes: [String: Entry]?
    }

    public static let crontab = "@crontab"
    public static let atq = "@atq"
    public static let units = "@units"
    public static let install = "@hermes-agent"
    public static let bytecode = "@hermes-bytecode"
    public static let toolchainPrefix = "@toolchain:"
    public static let killAfter: TimeInterval = 30 * 60

    static func selfManaged(_ path: String) -> Bool {
        return path == bytecode || path.hasPrefix(toolchainPrefix)
    }

    static let vectorFiles: Set<String> = [".hermes/config.yaml", ".hermes/.env", ".hermes/SOUL.md", ".hermes/auth.json", ".hermes/cron/jobs.json"]
    static let vectorTrees = [".hermes/plugins", ".hermes/hooks", ".hermes/skills", ".hermes/memories", ".hermes/pairing", ".hermes/platforms", ".hermes/plugin-data", ".hermes/profiles", ".hermes/backups"]
    static let codeSuffixes = [".py", ".sh", ".js", ".mjs", ".cjs", ".so", ".bash", ".zsh"]
    static let manifests: Set<String> = ["plugin.yaml", "HOOK.yaml", "SKILL.md"]

    public static func reverts(_ change: Change) -> Bool {
        let path = change.path
        guard path.hasPrefix(".hermes/") else {
            return true
        }
        if vectorFiles.contains(path) {
            return true
        }
        let parts = path.split(separator: "/").map(String.init)
        if let tree = vectorTrees.first(where: { path == $0 || path.hasPrefix($0 + "/") }) {
            if tree == ".hermes/skills", parts.dropFirst(2).contains(where: { $0.hasPrefix(".") }) {
                return false
            }
            return true
        }
        let name = parts.last ?? ""
        if manifests.contains(name) || codeSuffixes.contains(where: name.hasSuffix) {
            return true
        }
        return [change.before, change.after].contains { entry in
            guard let entry, entry.kind == "f" else { return false }
            return entry.mode & 0o111 != 0
        }
    }
    public static let objectLimit = 512 * 1024
    public static let storeLimit = 48 * 1024 * 1024
    public static let timeout = 20

    public var exec: (_ mode: String, _ input: Data?) -> Result<String, HarnessFailure> = { _, _ in .failure(HarnessFailure("the agent isn't running")) }
    public var watched: (String) -> Bool = { _ in false }
    public var sessionFor: (String) -> String = { $0 }
    public var linger: (String) -> TimeInterval = { _ in 0 }
    public var notify: (Notice) -> Bool? = { _ in nil }
    public var notifyPrograms: (Programs) -> Bool? = { _ in nil }
    public var helpers: () -> [[String]] = { [] }
    public var onClean: ((Int) -> Void)?
    public var onGatewayBlocked: (() -> Void)?
    public var log: (String) -> Void = { _ in }
    public var clock: () -> Date = { Date() }
    public var deliver: (@escaping () -> Void) -> Void = { work in DispatchQueue.global(qos: .utility).async(execute: work) }
    public var later: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work) }

    private let lock = NSLock()
    private let serial = DispatchQueue(label: "harness.integrity")
    private var turns: [String: Turn] = [:]
    private var exemptions: [Exemption] = []
    private var brokenSince: Date?
    private var lastGood: Snapshot?
    private var lastGoodAt: Date?
    private var cleanCount = 0
    private var maintenanceDepth = 0

    public var inMaintenance: Bool {
        lock.lock()
        defer { lock.unlock() }
        return maintenanceDepth > 0
    }

    public func pauseForMaintenance() {
        lock.lock()
        maintenanceDepth += 1
        for key in turns.keys {
            turns[key]?.overlappedMaintenance = true
        }
        lock.unlock()
        log("a Dictator update started; the agent's startup files aren't checked or undone until it ends")
    }

    public func forgetBaseline() {
        lock.lock()
        lastGood = nil
        lastGoodAt = nil
        lock.unlock()
    }

    public func resumeAfterMaintenance() {
        lock.lock()
        maintenanceDepth = max(0, maintenanceDepth - 1)
        let done = maintenanceDepth == 0
        if done {
            lastGood = nil
            lastGoodAt = nil
        }
        lock.unlock()
        guard done else {
            return
        }
        serial.async { [weak self] in
            guard let self, case let .success(snapshot) = self.fingerprint(), snapshot.truncated.isEmpty else {
                return
            }
            self.lock.lock()
            self.lastGood = snapshot
            self.lastGoodAt = self.clock()
            self.lock.unlock()
            self.log("the Dictator update ended; the agent's startup files are fingerprinted again from the updated install")
        }
    }

    public func markBroken(_ session: String, because reason: String) {
        fail(session, because: reason)
    }

    private func cleanChanged() {
        lock.lock()
        let count = turns.values.filter { !$0.watched }.count
        let changed = count != cleanCount
        cleanCount = count
        lock.unlock()
        if changed {
            onClean?(count)
        }
    }

    public init() {}

    public var isBroken: Bool {
        lock.lock()
        defer { lock.unlock() }
        return brokenSince != nil
    }

    public func began(_ key: String) {
        let session = sessionFor(key)
        let watching = watched(session)
        lock.lock()
        turns[key] = Turn(session: session, watched: watching, snapshot: nil, since: nil, started: clock(), overlappedMaintenance: maintenanceDepth > 0)
        lock.unlock()
        cleanChanged()
        if watching {
            capture(key)
        }
    }

    public func becameWatched(_ session: String) {
        lock.lock()
        let keys = turns.filter { $0.value.session == session && $0.value.snapshot == nil }.map(\.key)
        for key in keys {
            turns[key]?.watched = true
        }
        lock.unlock()
        cleanChanged()
        keys.forEach(capture)
    }

    public func notePersist(_ session: String, call: PersistCall) {
        let paths = IntegrityWatch.exemptPaths(call)
        guard !paths.isEmpty else {
            return
        }
        lock.lock()
        let now = clock()
        exemptions = exemptions.filter { now.timeIntervalSince($0.at) < InjectionGuard.lifetime } + [Exemption(session: session, paths: paths, at: now, callId: call.callId, hashes: nil)]
        lock.unlock()
    }

    public func persistDone(session: String, kind: String) {
        let paths = IntegrityWatch.exemptPaths(PersistCall(kind: kind))
        lock.lock()
        let index = exemptions.lastIndex { $0.session == session && $0.hashes == nil && $0.callId.isEmpty && !$0.paths.isEmpty && (paths.isEmpty || $0.paths.contains(where: paths.contains)) }
        let callId = UUID().uuidString
        if let index {
            exemptions[index].callId = callId
        }
        lock.unlock()
        if index != nil {
            persistDone(callId: callId, waiting: true)
        }
    }

    public func persistDone(callId: String, waiting: Bool = false) {
        lock.lock()
        let pending = !callId.isEmpty && exemptions.contains { $0.callId == callId && $0.hashes == nil }
        lock.unlock()
        guard pending else {
            return
        }
        let work: () -> Void = { [weak self] in
            guard let self, case let .success(snapshot) = self.fingerprint() else { return }
            self.lock.lock()
            for index in self.exemptions.indices where self.exemptions[index].callId == callId {
                let paths = self.exemptions[index].paths
                self.exemptions[index].hashes = snapshot.entries.filter { IntegrityWatch.covered($0.key, by: paths) }
            }
            self.lock.unlock()
        }
        if waiting {
            serial.sync(execute: work)
        } else {
            serial.async(execute: work)
        }
    }

    public func ended(_ key: String, window: String? = nil, waiting: Bool = false) {
        lock.lock()
        let turn = turns.removeValue(forKey: key)
        lock.unlock()
        cleanChanged()
        guard let turn else {
            return
        }
        if turn.overlappedMaintenance {
            log("\(key): a Dictator update ran during the turn, so its startup file changes are the update's and aren't undone")
            return
        }
        guard turn.watched else {
            refreshAfterCleanTurn(session: turn.session, since: turn.started, waiting: waiting)
            return
        }
        guard let snapshot = turn.snapshot, let since = turn.since else {
            log("\(key): the turn read others' text, but its startup files couldn't be fingerprinted before, so they weren't checked")
            serial.async { [weak self] in
                self?.sweep(session: turn.session, window: window)
            }
            return
        }
        let work: () -> Void = { [weak self] in
            self?.verify(key, session: turn.session, before: snapshot, since: since, window: window)
        }
        let delay = linger(turn.session)
        if waiting {
            serial.sync(execute: work)
        } else if delay > 0 {
            log("\(key): the conversation handed work to helpers that may still run, so the check waits \(Int(delay / 60)) minutes")
            later(delay) { [weak self] in
                self?.serial.async(execute: work)
            }
        } else {
            serial.async(execute: work)
        }
    }

    public func hostCommand<T>(_ run: () -> T) -> T {
        lock.lock()
        let busy = turns.values.contains { $0.snapshot != nil }
        lock.unlock()
        guard busy else {
            return run()
        }
        let before = serial.sync { fingerprint() }
        let result = run()
        let after = serial.sync { fingerprint() }
        guard case let .success(old) = before, case let .success(new) = after else {
            log("couldn't fingerprint around Dictator's own command, so its changes may be undone after the turn")
            return result
        }
        let changes = IntegrityWatch.changes(from: old.entries, to: new.entries)
        lock.lock()
        for key in turns.keys where turns[key]?.snapshot != nil {
            for change in changes {
                turns[key]?.snapshot?.entries[change.path] = change.after
            }
        }
        for change in changes {
            lastGood?.entries[change.path] = change.after
        }
        lock.unlock()
        return result
    }

    func liveTaintedPrograms() -> Int {
        guard case let .success(output) = exec("live", nil), let object = IntegrityWatch.json(output), let live = (object["live"] as? NSNumber)?.intValue else {
            return Int.max
        }
        return live
    }

    private func refreshAfterCleanTurn(session: String, since: Date, waiting: Bool) {
        lock.lock()
        let busy = lastGood == nil || turns.values.contains { $0.snapshot != nil || $0.watched } || brokenSince != nil
        lock.unlock()
        guard !busy else {
            return
        }
        let work: () -> Void = { [weak self] in
            guard let self, case let .success(snapshot) = self.fingerprint(), snapshot.truncated.isEmpty else { return }
            let live = self.liveTaintedPrograms()
            self.lock.lock()
            defer { self.lock.unlock() }
            guard !self.turns.values.contains(where: { $0.snapshot != nil || $0.watched }), let reference = self.lastGood else {
                return
            }
            if live == 0 {
                self.lastGood = snapshot
                self.lastGoodAt = self.clock()
                return
            }
            var adopted = reference
            for change in IntegrityWatch.changes(from: reference.entries, to: snapshot.entries) where self.exemptedLocked(change, session: session, since: since) {
                adopted.entries[change.path] = change.after
            }
            self.lastGood = adopted
            self.log("\(session): tainted programs are still running, so only the clean turn's own approved changes join the last good check")
        }
        if waiting {
            serial.sync(execute: work)
        } else {
            serial.async(execute: work)
        }
    }

    private func reconcile(_ key: String, session: String, _ snapshot: Snapshot) -> Snapshot {
        lock.lock()
        guard maintenanceDepth == 0 else {
            lock.unlock()
            return snapshot
        }
        let reference = lastGood
        let at = lastGoodAt ?? .distantPast
        let alone = !turns.contains { $0.key != key && $0.value.snapshot != nil }
        lock.unlock()
        guard let reference, alone else {
            return snapshot
        }
        let unexplained = IntegrityWatch.changes(from: reference.entries, to: snapshot.entries).filter { !IntegrityWatch.selfManaged($0.path) && IntegrityWatch.reverts($0) && !exemptedAnywhere($0, since: at) }
        guard !unexplained.isEmpty else {
            return snapshot
        }
        log("\(key): \(unexplained.count) startup file(s) changed since the last check with nothing to explain it; undoing them")
        let done = undo(key, session: session, unexplained)
        var patched = snapshot
        for change in unexplained where done.contains(change.path) {
            patched.entries[change.path] = change.before
        }
        return patched
    }

    public func flush() {
        serial.sync {}
    }

    private func capture(_ key: String) {
        let taken = clock()
        let result = serial.sync { fingerprint() }
        switch result {
        case let .success(fresh) where fresh.truncated.isEmpty:
            let snapshot = serial.sync { reconcile(key, session: turns(key), fresh) }
            lock.lock()
            if turns[key] != nil, turns[key]?.snapshot == nil {
                turns[key]?.snapshot = snapshot
                turns[key]?.since = taken
            }
            lastGood = snapshot
            lastGoodAt = taken
            log("\(turns[key]?.session ?? key): fingerprinted \(snapshot.entries.count) startup entries, none capped")
            let session = turns[key]?.session ?? key
            let wasBroken = brokenSince != nil
            brokenSince = nil
            lock.unlock()
            if wasBroken {
                log("\(session): the integrity check works again")
            }
        case let .success(snapshot):
            fail(turns(key), because: "too many files to check in \(snapshot.truncated.joined(separator: ", "))")
        case let .failure(error):
            fail(turns(key), because: error.message)
        }
    }

    private func turns(_ key: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return turns[key]?.session ?? key
    }

    private func fail(_ session: String, because reason: String) {
        lock.lock()
        let first = brokenSince == nil
        if first {
            brokenSince = clock()
        }
        lock.unlock()
        log("\(session): couldn't check the agent's startup files (\(reason)); programs and persistence stay off in conversations that read others' text until a check works")
        guard first else {
            return
        }
        let notice = Notice(session: session, undone: [], failed: [], keepable: false, unchecked: true)
        deliver { [weak self] in
            _ = self?.notify(notice)
        }
    }

    func fingerprint() -> Result<Snapshot, HarnessFailure> {
        return exec("snapshot", nil).flatMap { output in
            guard let object = IntegrityWatch.json(output), let raw = object["entries"] as? [String: Any] else {
                return .failure(HarnessFailure("the VM sent an unreadable result"))
            }
            var entries: Manifest = [:]
            for (path, value) in raw {
                if let entry = Entry(value) {
                    entries[path] = entry
                }
            }
            return .success(Snapshot(entries: entries, truncated: object["truncated"] as? [String] ?? []))
        }
    }

    static func json(_ output: String) -> [String: Any]? {
        let line = output.split(separator: "\n").last { $0.hasPrefix("{") }
        return line.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
    }

    public static func changes(from before: Manifest, to after: Manifest) -> [Change] {
        let paths = Set(before.keys).union(after.keys).sorted()
        return paths.compactMap { path in
            let old = before[path]
            let new = after[path]
            if let old, let new, old.same(as: new) {
                return nil
            }
            return Change(path: path, before: old, after: new)
        }
    }

    static func safeName(_ name: String) -> String {
        let hidden: Set<Unicode.GeneralCategory> = [.control, .format, .lineSeparator, .paragraphSeparator]
        var scalars = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            scalars.append(hidden.contains(scalar.properties.generalCategory) ? "?" : scalar)
        }
        let cleaned = String(scalars)
        return cleaned.count > 120 ? String(cleaned.prefix(120)) + "…" : cleaned
    }

    public static func exemptPaths(_ call: PersistCall) -> [String] {
        let name = call.name.split(separator: "/").last.map(String.init) ?? ""
        let safe = !name.isEmpty && name != "." && name != ".." ? name : ""
        switch call.kind {
        case "hermes/cronjob_manage":
            return [".hermes/cron/jobs.json"]
        case "hermes/skill_manage":
            return safe.isEmpty ? [] : ["skill:" + safe]
        case "hermes/memory":
            return [".hermes/memories"]
        case "hermes/manage_connections":
            return [".hermes/config.yaml"]
        case "plugins/install_plugin", "plugins/connect", "plugins/create_plugin":
            return safe.isEmpty ? [".hermes/config.yaml"] : [".hermes/plugins/" + safe, ".hermes/config.yaml"]
        case "harness/install_packages":
            return [".local/bin", ".local/lib"]
        case let other where other.hasPrefix("harness/"):
            return [".hermes/config.yaml"]
        default:
            return []
        }
    }

    static func covered(_ path: String, by prefixes: [String]) -> Bool {
        return prefixes.contains { prefix in
            if prefix.hasPrefix("skill:") {
                let name = String(prefix.dropFirst("skill:".count))
                let parts = path.split(separator: "/").map(String.init)
                return parts.count >= 3 && parts[0] == ".hermes" && parts[1] == "skills" && parts.dropFirst(2).prefix(2).contains(name)
            }
            return path == prefix || path.hasPrefix(prefix + "/")
        }
    }

    func exempted(_ change: Change, session: String, since: Date) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return exemptedLocked(change, session: session, since: since)
    }

    private func exemptedLocked(_ change: Change, session: String, since: Date) -> Bool {
        return exemptions.contains { exemption in
            guard exemption.session == session, exemption.at >= since, IntegrityWatch.covered(change.path, by: exemption.paths) else {
                return false
            }
            guard let hashes = exemption.hashes else {
                return true
            }
            return hashes[change.path] == change.after
        }
    }

    func exemptedAnywhere(_ change: Change, since: Date) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return exemptions.contains { exemption in
            guard exemption.at >= since, IntegrityWatch.covered(change.path, by: exemption.paths) else {
                return false
            }
            return exemption.hashes.map { $0[change.path] == change.after } ?? true
        }
    }

    func verify(_ key: String, session: String, before: Snapshot, since: Date, window: String? = nil) {
        switch fingerprint() {
        case let .success(after):
            let truncated = after.truncated
            let all = IntegrityWatch.changes(from: before.entries, to: after.entries)
            if let compiled = all.first(where: { $0.path == IntegrityWatch.bytecode }) {
                let purge = apply([(compiled.path, compiled.before)])
                log("\(key): compiled Python in the Hermes install changed during the turn; \(purge.done.isEmpty ? "couldn't clear it" : "cleared it, Python compiles it again from source")")
            }
            let fresh = all.filter { $0.path.hasPrefix(IntegrityWatch.toolchainPrefix) && $0.before == nil }
            if !fresh.isEmpty {
                let removed = apply(fresh.map { ($0.path, nil) })
                log("\(key): Hermes downloaded \(fresh.map { String($0.path.dropFirst(IntegrityWatch.toolchainPrefix.count)) }.joined(separator: ", ")) during a turn that read others' text; removed \(removed.done.count) so Hermes downloads it again when it next needs it")
            }
            var logged: [String] = []
            let found = all.filter { change in
                guard change.path != IntegrityWatch.bytecode, !(change.path.hasPrefix(IntegrityWatch.toolchainPrefix) && change.before == nil) else {
                    return false
                }
                guard !exempted(change, session: session, since: since), !truncated.contains(where: { change.path == $0 || change.path.hasPrefix($0 + "/") }) else {
                    return false
                }
                guard IntegrityWatch.reverts(change) else {
                    logged.append(change.path)
                    return false
                }
                return true
            }
            if !logged.isEmpty {
                log("\(key) changed \(logged.prefix(12).joined(separator: ", "))\(logged.count > 12 ? " and \(logged.count - 12) more" : ""); Hermes state, logged and kept")
            }
            let done = found.isEmpty ? [] : undo(key, session: session, found)
            if truncated.isEmpty {
                var good = after
                for change in found where done.contains(change.path) {
                    good.entries[change.path] = change.before
                }
                lock.lock()
                lastGood = good
                lastGoodAt = clock()
                lock.unlock()
            } else {
                fail(session, because: "too many files to check in \(truncated.joined(separator: ", "))")
            }
        case let .failure(error):
            fail(session, because: error.message)
        }
        sweep(session: session, window: window)
    }

    @discardableResult
    private func undo(_ key: String, session: String, _ found: [Change]) -> Set<String> {
        log("\(key) read others' text and then changed \(found.map(\.path).joined(separator: ", ")); undoing it")
        let outcome = apply(found.map { ($0.path, $0.before) })
        lock.lock()
        for (other, turn) in turns where turn.snapshot != nil {
            for change in found where outcome.done.contains(change.path) {
                turns[other]?.snapshot?.entries[change.path] = change.before
            }
        }
        lock.unlock()
        let install = found.contains { $0.path == IntegrityWatch.install }
        if install {
            _ = exec("block_gateway", nil)
            onGatewayBlocked?()
        }
        let undone = found.filter { outcome.done.contains($0.path) }
        let keepable = !undone.isEmpty && outcome.failed.isEmpty && undone.allSatisfy { change in
            guard let after = change.after else { return true }
            return change.path != IntegrityWatch.install && change.path != IntegrityWatch.units && change.path != IntegrityWatch.atq && (after.kind == "d" || after.kind == "l" || after.stored)
        }
        let notice = Notice(session: session, undone: IntegrityWatch.names(undone.map(\.path)), failed: IntegrityWatch.names(outcome.failed), keepable: keepable, install: install)
        deliver { [weak self] in
            guard let self else { return }
            let keep = self.notify(notice)
            guard keep == true, keepable else {
                self.log("\(key): the undone changes stay undone")
                return
            }
            self.serial.async {
                let again = self.apply(undone.map { ($0.path, $0.after) })
                self.lock.lock()
                for (other, turn) in self.turns where turn.snapshot != nil {
                    for change in undone where again.done.contains(change.path) {
                        self.turns[other]?.snapshot?.entries[change.path] = change.after
                    }
                }
                for change in undone where again.done.contains(change.path) {
                    self.lastGood?.entries[change.path] = change.after
                }
                self.lock.unlock()
                self.log("the user kept \(key)'s changes to \(again.done.sorted().joined(separator: ", "))\(again.failed.isEmpty ? "" : "; couldn't put back \(again.failed.joined(separator: ", "))")")
            }
        }
        return outcome.done
    }

    private func sweep(session: String, window: String?) {
        guard let window else {
            return
        }
        let input = try? JSONSerialization.data(withJSONObject: ["id": window, "helpers": helpers()])
        guard case let .success(output) = exec("sweep", input), let object = IntegrityWatch.json(output), let rows = object["programs"] as? [[String: Any]] else {
            return
        }
        let left = rows.compactMap { row -> Program? in
            guard let pid = (row["pid"] as? NSNumber)?.intValue else {
                return nil
            }
            return Program(pid: pid, label: IntegrityWatch.safeName(row["label"] as? String ?? "?"))
        }
        guard !left.isEmpty else {
            return
        }
        log("\(session) left \(left.count) program(s) running after reading others' text: \(left.map(\.label).joined(separator: "; ")); they are paused until the owner answers")
        let notice = Programs(session: session, programs: left)
        let control = try? JSONSerialization.data(withJSONObject: ["id": window])
        deliver { [weak self] in
            guard let self else { return }
            let answer = self.notifyPrograms(notice)
            self.serial.async {
                switch answer {
                case false:
                    _ = self.exec("kill", control)
                    self.log("stopped the \(left.count) program(s) \(session) left running")
                case true:
                    _ = self.exec("thaw", control)
                    self.log("the user kept the programs \(session) left running; their connections still ask")
                case nil:
                    self.log("no answer about the programs \(session) left running; they stay paused and are stopped in \(Int(IntegrityWatch.killAfter / 60)) minutes")
                    self.later(IntegrityWatch.killAfter) { [weak self] in
                        self?.serial.async {
                            _ = self?.exec("kill", control)
                            self?.log("stopped the \(left.count) paused program(s) \(session) left running: nobody kept them")
                        }
                    }
                }
            }
        }
    }

    func apply(_ items: [(path: String, entry: Entry?)]) -> (done: Set<String>, failed: [String]) {
        let plan: [[String: Any]] = items.map { item in
            ["p": item.path, "e": item.entry.map { $0.json as Any } ?? NSNull()]
        }
        guard let input = try? JSONSerialization.data(withJSONObject: ["items": plan]) else {
            return ([], items.map(\.path))
        }
        switch exec("restore", input) {
        case let .success(output):
            guard let object = IntegrityWatch.json(output) else {
                return ([], items.map(\.path))
            }
            let done = Set(object["done"] as? [String] ?? [])
            let failed = (object["failed"] as? [String: Any] ?? [:]).keys.sorted()
            return (done, failed)
        case let .failure(error):
            log("couldn't undo changes in the VM: \(error.message)")
            return ([], items.map(\.path))
        }
    }

    static func names(_ paths: [String]) -> [String] {
        var shown: [String] = []
        for path in paths.sorted() {
            let name: String
            switch path {
            case crontab: name = "crontab"
            case atq: name = "at jobs"
            case units: name = "systemd user services"
            case install: name = "the Hermes install"
            case let other where other.hasPrefix(toolchainPrefix): name = "~/" + safeName(String(other.dropFirst(toolchainPrefix.count)))
            default: name = "~/" + safeName(path)
            }
            if shown.contains(where: { name.hasPrefix($0 + "/") }) {
                continue
            }
            shown.append(name)
        }
        return shown
    }

    public static let surfaceFiles = [".bashrc", ".bash_profile", ".bash_login", ".bash_logout", ".profile", ".zshrc", ".zprofile", ".zshenv", ".zlogin", ".xprofile", ".xinitrc", ".pam_environment", ".gitconfig", ".config/git/config"]
    public static let surfaceGlobs = [".harness/*.py", "widgets/*/handler", ".local/lib/python3*/site-packages/*.pth", ".local/lib/python3*/site-packages/*customize.py", ".hermes/hermes-agent/venv/lib/python3*/site-packages/*.pth", ".hermes/hermes-agent/venv/lib/python3*/site-packages/*customize.py", ".hermes/hermes-agent/.venv/lib/python3*/site-packages/*.pth", ".hermes/hermes-agent/.venv/lib/python3*/site-packages/*customize.py"]
    public static let surfaceTrees: [(path: String, cap: Int)] = [(".local/bin", 3000), (".config/systemd/user", 500), (".config/autostart", 300), (".hermes", 9000)]
    public static let skipped = [".hermes/hermes-agent", ".hermes/installs", ".hermes/tools", ".hermes/sessions", ".hermes/runtime", ".hermes/state", ".hermes/gateway", ".hermes/gateway_state.json", ".hermes/cron/ticker_heartbeat", ".hermes/cron/ticker_last_success", ".hermes/cron/dispatch_held.json", ".hermes/skills/.usage.json", ".hermes/skills/.curator_state", ".hermes/skills/.bundled_manifest", ".hermes/source-checks", ".hermes/plugin-update-checks", ".hermes/channel_directory.json", ".hermes/logs", ".hermes/cron/output", ".hermes/skills/.hub", ".hermes/image_cache", ".hermes/audio_cache", ".hermes/document_cache", ".hermes/cache", ".hermes/checkpoints", ".hermes/sandboxes", ".hermes/browser_recordings", ".hermes/pastes", ".hermes/node_modules"]
    public static let skippedSuffixes = [".db", ".db-wal", ".db-shm", ".db-journal", ".log", ".lock", ".pid", ".sock"]

    static func pythonList(_ items: [String]) -> String {
        return "[" + items.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
    }

    public static var script: String {
        return template
            .replacingOccurrences(of: "{{FILES}}", with: pythonList(surfaceFiles))
            .replacingOccurrences(of: "{{TREES}}", with: "[" + surfaceTrees.map { "(\"\($0.path)\", \($0.cap))" }.joined(separator: ", ") + "]")
            .replacingOccurrences(of: "{{GLOBS}}", with: pythonList(surfaceGlobs))
            .replacingOccurrences(of: "{{SKIPPED}}", with: pythonList(skipped))
            .replacingOccurrences(of: "{{SUFFIXES}}", with: pythonList(skippedSuffixes))
            .replacingOccurrences(of: "{{OBJECT_LIMIT}}", with: String(objectLimit))
            .replacingOccurrences(of: "{{STORE_LIMIT}}", with: String(storeLimit))
    }

    public static func argv(_ mode: String) -> [String] {
        return ["/usr/bin/python3", "-I", "-S", "-c", script, mode]
    }

    static let template = #"""
import base64
import glob
import hashlib
import json
import os
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time

HOME = os.environ.get("HARNESS_HOME") or os.path.expanduser("~")
STORE = os.environ.get("HARNESS_STORE") or os.path.join(HOME, ".harness", "integrity", "objects")
FILES = {{FILES}}
TREES = {{TREES}}
GLOBS = {{GLOBS}}
SKIPPED = {{SKIPPED}}
SUFFIXES = {{SUFFIXES}}
OBJECT_LIMIT = {{OBJECT_LIMIT}}
STORE_LIMIT = {{STORE_LIMIT}}
INSTALL = ".hermes/hermes-agent"
INSTALL_EXTRAS = [".hermes/installs", ".hermes/tools"]
CHUNK = 65536
ROOT = os.geteuid() == 0
OWNER = os.stat(HOME)
USER = None
try:
    import pwd
    USER = pwd.getpwuid(OWNER.st_uid).pw_name
except Exception:
    USER = None


def run(command, data=None):
    try:
        done = subprocess.run(command, input=data, capture_output=True, timeout=15, stdin=None if data is not None else subprocess.DEVNULL)
        return done.returncode, done.stdout
    except (OSError, subprocess.SubprocessError):
        return None, b""


def user_command(command):
    if ROOT and USER:
        if command[0] == "crontab":
            return ["crontab", "-u", USER] + command[1:]
        if command[0] == "systemctl":
            return ["systemctl", "--machine=%s@" % USER] + command[1:]
    return command


class Store:
    def __init__(self):
        os.makedirs(STORE, mode=0o700, exist_ok=True)
        self.used = 0
        cutoff = time.time() - 3 * 86400
        for name in os.listdir(STORE):
            path = os.path.join(STORE, name)
            try:
                info = os.lstat(path)
                if info.st_mtime < cutoff:
                    os.unlink(path)
                else:
                    self.used += info.st_size
            except OSError:
                pass

    def keep(self, digest, data):
        path = os.path.join(STORE, digest)
        if os.path.isfile(path) and not os.path.islink(path):
            try:
                os.utime(path)
                return True
            except OSError:
                return False
        if data is None or len(data) > OBJECT_LIMIT or self.used + len(data) > STORE_LIMIT:
            return False
        handle, temporary = tempfile.mkstemp(dir=STORE)
        with os.fdopen(handle, "wb") as out:
            out.write(data)
        os.replace(temporary, path)
        self.used += len(data)
        return True


def read(digest):
    path = os.path.join(STORE, digest)
    if os.path.islink(path):
        return None
    try:
        with open(path, "rb") as source:
            data = source.read(OBJECT_LIMIT + 1)
    except OSError:
        return None
    return data if hashlib.sha256(data).hexdigest() == digest else None


def describe(path, keep):
    info = os.lstat(path)
    mode = stat.S_IMODE(info.st_mode)
    if stat.S_ISLNK(info.st_mode):
        target = os.readlink(path)
        return {"t": "l", "m": mode, "h": hashlib.sha256(target.encode(errors="surrogateescape")).hexdigest(), "s": 0, "k": target, "o": False}
    if stat.S_ISDIR(info.st_mode):
        return {"t": "d", "m": mode, "h": "", "s": 0, "k": "", "o": False}
    if not stat.S_ISREG(info.st_mode):
        return {"t": "x", "m": mode, "h": "", "s": info.st_size, "k": "", "o": False}
    handle = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(handle, "rb") as source:
        if info.st_size <= OBJECT_LIMIT:
            data = source.read(OBJECT_LIMIT + 1)
            value = hashlib.sha256(data).hexdigest()
            return {"t": "f", "m": mode, "h": value, "s": len(data), "k": "", "o": keep(value, data)}
        digest = hashlib.sha256(("%d:%d:%d:%d:" % (info.st_size, info.st_mtime_ns, info.st_ctime_ns, info.st_ino)).encode())
        digest.update(source.read(CHUNK))
        source.seek(max(0, info.st_size - CHUNK))
        digest.update(source.read(CHUNK))
        return {"t": "f", "m": mode, "h": digest.hexdigest(), "s": info.st_size, "k": "", "o": False}


def skipped(relative):
    if any(relative == prefix or relative.startswith(prefix + "/") for prefix in SKIPPED):
        return True
    if relative.startswith(".hermes/"):
        name = relative.rsplit("/", 1)[-1]
        if any(name.endswith(suffix) for suffix in SUFFIXES):
            return True
        if relative.count("/") == 1 and name.endswith(".json") and name not in ("auth.json", "processes.json", "spawn-ledger.json"):
            return True
    return False


def pseudo(entries, store, name, command):
    code, output = run(user_command(command))
    if code is None:
        return
    if name == "@atq":
        lines = sorted(line for line in output.decode(errors="replace").splitlines() if line.strip() and (not USER or line.split()[-1] == USER))
        output = ("\n".join(lines) + "\n").encode() if lines else b""
    elif name == "@units":
        lines = sorted(" ".join(line.split()[:4]) for line in output.decode(errors="replace").splitlines() if line.strip())
        output = ("\n".join(lines) + "\n").encode() if lines else b""
    elif code != 0:
        output = b""
    value = hashlib.sha256(output).hexdigest()
    entries[name] = {"t": "c", "m": 0, "h": value, "s": len(output), "k": "", "o": store.keep(value, output)}


def is_bytecode(name):
    return name == "__pycache__" or name.endswith(".pyc")


def tree_digest(tops, keep):
    digest = hashlib.sha256()
    count = 0
    for install in tops:
        top = os.path.join(HOME, install)
        if not os.path.isdir(top) or os.path.islink(top):
            continue
        digest.update(("@%s\n" % install).encode())
        for folder, folders, files in os.walk(top, followlinks=False):
            folders.sort()
            inside_cache = "__pycache__" in os.path.relpath(folder, top).split(os.sep)
            for name in folders:
                if not keep(inside_cache or is_bytecode(name)):
                    continue
                path = os.path.join(folder, name)
                target = os.readlink(path) if os.path.islink(path) else ""
                digest.update(("%s/\0%s\n" % (os.path.relpath(path, top), target)).encode(errors="surrogateescape"))
                count += 1
            for name in sorted(files):
                bytecode = inside_cache or is_bytecode(name)
                if not keep(bytecode):
                    continue
                try:
                    info = os.lstat(os.path.join(folder, name))
                except OSError:
                    continue
                digest.update(("%s\0%o\0%d\0%d\0%d\0%d\n" % (os.path.relpath(os.path.join(folder, name), top), info.st_mode, info.st_size, info.st_mtime_ns, info.st_ctime_ns, info.st_ino)).encode(errors="surrogateescape"))
                count += 1
    return digest.hexdigest(), count


def install_digest(entries):
    if not os.path.isdir(os.path.join(HOME, INSTALL)):
        return
    value, count = tree_digest([INSTALL], lambda bytecode: not bytecode)
    entries["@hermes-agent"] = {"t": "c", "m": 0, "h": value, "s": count, "k": "", "o": False}
    value, count = tree_digest([INSTALL], lambda bytecode: bytecode)
    entries["@hermes-bytecode"] = {"t": "c", "m": 0, "h": value, "s": count, "k": "", "o": False}
    for extra in INSTALL_EXTRAS:
        top = os.path.join(HOME, extra)
        if not os.path.isdir(top) or os.path.islink(top):
            continue
        for name in sorted(os.listdir(top)):
            relative = extra + "/" + name
            full = os.path.join(HOME, relative)
            if os.path.islink(full) or not os.path.isdir(full):
                info = os.lstat(full)
                value = hashlib.sha256(("%s\0%o\0%d\0%d\0%d" % (name, info.st_mode, info.st_size, info.st_mtime_ns, info.st_ctime_ns)).encode(errors="surrogateescape")).hexdigest()
                entries["@toolchain:" + relative] = {"t": "c", "m": 0, "h": value, "s": 1, "k": "", "o": False}
                continue
            value, count = tree_digest([relative], lambda bytecode: True)
            entries["@toolchain:" + relative] = {"t": "c", "m": 0, "h": value, "s": count, "k": "", "o": False}


def purge_bytecode():
    removed = 0
    top = os.path.join(HOME, INSTALL)
    for folder, folders, files in os.walk(top, followlinks=False):
        if "__pycache__" in folders:
            shutil.rmtree(os.path.join(folder, "__pycache__"), ignore_errors=True)
            folders.remove("__pycache__")
            removed += 1
        for name in files:
            if name.endswith(".pyc"):
                try:
                    os.unlink(os.path.join(folder, name))
                    removed += 1
                except OSError:
                    pass
    return removed


def as_owner(work, failed):
    if not ROOT:
        return work()
    reader, writer = os.pipe()
    child = os.fork()
    if child == 0:
        os.close(reader)
        try:
            os.setgroups([])
            os.setgid(OWNER.st_gid)
            os.setuid(OWNER.st_uid)
            result = work()
        except Exception:
            result = failed
        data = json.dumps(result).encode()
        view = memoryview(data)
        while view:
            view = view[os.write(writer, view):]
        os._exit(0)
    os.close(writer)
    chunks = []
    while True:
        chunk = os.read(reader, 1 << 16)
        if not chunk:
            break
        chunks.append(chunk)
    os.close(reader)
    os.waitpid(child, 0)
    try:
        return json.loads(b"".join(chunks).decode() or "null") or failed
    except ValueError:
        return failed


def walk(known):
    entries = {}
    truncated = []
    blobs = {}

    def keep(digest, data):
        if digest in known:
            return True
        if data is None or len(data) > OBJECT_LIMIT:
            return False
        blobs[digest] = base64.b64encode(data).decode()
        return True

    def add(relative):
        try:
            entries[relative] = describe(os.path.join(HOME, relative), keep)
        except FileNotFoundError:
            pass
        except OSError:
            entries[relative] = {"t": "x", "m": 0, "h": "unreadable", "s": 0, "k": "", "o": False}

    for relative in FILES:
        add(relative)
    for pattern in GLOBS:
        found = sorted(glob.glob(os.path.join(HOME, pattern)))
        if len(found) > 200:
            truncated.append(pattern)
        for path in found[:200]:
            add(os.path.relpath(path, HOME))
    for tree, cap in TREES:
        root = os.path.join(HOME, tree)
        if not os.path.lexists(root):
            continue
        add(tree)
        if os.path.islink(root) or not os.path.isdir(root):
            continue
        count = 0
        full = False
        for folder, folders, files in os.walk(root, followlinks=False):
            base = os.path.relpath(folder, HOME)
            folders[:] = [name for name in sorted(folders) if not skipped(os.path.join(base, name))]
            for name in folders + sorted(files):
                relative = os.path.join(base, name)
                if skipped(relative) or relative in entries:
                    continue
                if count >= cap:
                    full = True
                    break
                add(relative)
                count += 1
            if full:
                truncated.append(tree)
                break
    install_digest(entries)
    return {"entries": entries, "truncated": truncated, "blobs": blobs}


def snapshot():
    store = Store()
    known = set(os.listdir(STORE))
    result = as_owner(lambda: walk(known), {"entries": {}, "truncated": ["the home folder"], "blobs": {}})
    entries = result["entries"]
    blobs = result.get("blobs") or {}
    for entry in entries.values():
        if entry.get("t") == "f" and entry.get("o"):
            data = blobs.get(entry["h"])
            entry["o"] = store.keep(entry["h"], base64.b64decode(data) if data is not None else None)
    pseudo(entries, store, "@crontab", ["crontab", "-l"])
    pseudo(entries, store, "@atq", ["atq"])
    pseudo(entries, store, "@units", ["systemctl", "--user", "list-units", "--all", "--plain", "--no-legend", "--no-pager"])
    print(json.dumps({"entries": entries, "truncated": result.get("truncated") or []}))


def inside(relative):
    if relative.startswith("@toolchain:"):
        tail = relative[len("@toolchain:"):]
        return any(tail.startswith(extra + "/") and "/" not in tail[len(extra) + 1:] and tail[len(extra) + 1:] not in ("", ".", "..") for extra in INSTALL_EXTRAS)
    if relative.startswith("@"):
        return relative in ("@crontab", "@atq", "@units", "@hermes-bytecode")
    full = os.path.normpath(os.path.join(HOME, relative))
    return not os.path.isabs(relative) and ".." not in relative.split("/") and full.startswith(HOME + "/")


def remove(full):
    if os.path.isdir(full) and not os.path.islink(full):
        shutil.rmtree(full)
    elif os.path.lexists(full):
        os.unlink(full)


def put(relative, entry, data):
    full = os.path.join(HOME, relative)
    if entry is None:
        remove(full)
        return None
    kind = entry["t"]
    if kind == "d":
        if os.path.lexists(full) and (os.path.islink(full) or not os.path.isdir(full)):
            os.unlink(full)
        os.makedirs(full, exist_ok=True)
        os.chmod(full, entry["m"])
        return None
    if kind == "l":
        remove(full)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        os.symlink(entry["k"], full)
        return None
    if kind == "f":
        if data is None:
            return "its earlier copy is gone"
        folder = os.path.dirname(full)
        if os.path.islink(folder) or (os.path.lexists(folder) and not os.path.isdir(folder)):
            os.unlink(folder)
        os.makedirs(folder, exist_ok=True)
        if os.path.isdir(full) and not os.path.islink(full):
            shutil.rmtree(full)
        handle, temporary = tempfile.mkstemp(dir=folder)
        with os.fdopen(handle, "wb") as out:
            out.write(data)
        os.chmod(temporary, entry["m"])
        os.replace(temporary, full)
        handle = os.open(full, os.O_RDONLY | os.O_NOFOLLOW)
        with os.fdopen(handle, "rb") as source:
            if hashlib.sha256(source.read(OBJECT_LIMIT + 1)).hexdigest() != entry["h"]:
                return "it changed again right after it was put back"
        return None
    return "it isn't a regular file"


def files_as_owner(items):
    done = []
    failed = {}
    for relative, entry, data in items:
        try:
            problem = put(relative, entry, data)
        except OSError as error:
            problem = str(error)
        if problem:
            failed[relative] = problem
        else:
            done.append(relative)
    return done, failed


def dropped(items):
    result = as_owner(lambda: list(files_as_owner(items)), [[], {relative: "the restore helper failed" for relative, _, _ in items}])
    return result[0], result[1]


def units_from(text):
    found = {}
    for line in text.splitlines():
        parts = line.split()
        if len(parts) >= 3:
            found[parts[0]] = parts[2]
    return found


def stop_units(names):
    for name in sorted(names):
        run(user_command(["systemctl", "--user", "stop", "--", name]))
        run(user_command(["systemctl", "--user", "disable", "--", name]))


def remove_toolchain(relative):
    full = os.path.join(HOME, relative)
    if os.path.islink(full) or (os.path.lexists(full) and not os.path.isdir(full)):
        os.unlink(full)
    elif os.path.isdir(full):
        shutil.rmtree(full)
    return True


def special(relative, entry):
    if relative == "@hermes-bytecode":
        as_owner(purge_bytecode, 0)
        return None
    if relative.startswith("@toolchain:"):
        target = relative[len("@toolchain:"):]
        return None if as_owner(lambda: remove_toolchain(target), False) else "couldn't remove it"
    data = read(entry["h"]) if entry is not None else b""
    if entry is not None and data is None:
        return "its earlier copy is gone"
    if relative == "@crontab":
        code, _ = run(user_command(["crontab", "-r"])) if not data else run(user_command(["crontab", "-"]), data)
        return None if code is not None else "crontab isn't available"
    if relative == "@atq":
        keep = set(line.split()[0] for line in data.decode(errors="replace").splitlines() if line.strip())
        _, current = run(user_command(["atq"]))
        for line in current.decode(errors="replace").splitlines():
            parts = line.split()
            if parts and parts[0] not in keep and (not USER or parts[-1] == USER):
                run(["atrm", parts[0]])
        return None
    if relative == "@units":
        before = units_from(data.decode(errors="replace"))
        _, current = run(user_command(["systemctl", "--user", "list-units", "--all", "--plain", "--no-legend", "--no-pager"]))
        now = units_from(current.decode(errors="replace"))
        stop_units(name for name, active in now.items() if active in ("active", "activating", "reloading") and before.get(name) not in ("active", "activating", "reloading"))
        return None
    return "unknown entry"


def restore():
    plan = json.loads(sys.stdin.buffer.read().decode() or "{}").get("items") or []
    removals = sorted([item for item in plan if item.get("e") is None], key=lambda item: -item["p"].count("/"))
    puts = sorted([item for item in plan if item.get("e") is not None], key=lambda item: item["p"].count("/"))
    done = []
    failed = {}
    files = []
    specials = []
    for item in removals + puts:
        relative = item.get("p") or ""
        if not inside(relative):
            failed[relative] = "outside the home folder"
        elif relative.startswith("@"):
            specials.append(item)
        else:
            entry = item.get("e")
            data = read(entry["h"]) if entry is not None and entry.get("t") == "f" else None
            files.append((relative, entry, data))
    if files:
        moved, problems = dropped(files)
        done.extend(moved)
        failed.update(problems)
    unit_files = [relative for relative, _, _ in files if relative.startswith(".config/systemd/user/")]
    if unit_files:
        run(user_command(["systemctl", "--user", "daemon-reload"]))
        stop_units(os.path.basename(relative) for relative in unit_files if not relative.endswith(".wants") and "." in os.path.basename(relative))
    for item in specials:
        relative = item["p"]
        try:
            problem = special(relative, item.get("e"))
        except (OSError, subprocess.SubprocessError, ValueError) as error:
            problem = str(error)
        if problem:
            failed[relative] = problem
        else:
            done.append(relative)
    print(json.dumps({"done": done, "failed": failed}))


if __name__ == "__main__":
    mode = sys.argv[-1]
    {"restore": restore}.get(mode, snapshot)()
"""#
}
