import CryptoKit
import Foundation

public struct GuardApproval: Equatable {
    public var kind: String
    public var key: String
    public var title: String
    public var text: String
    public var session: String?
    public var chat: String?
    public var detail = ""
    public var alone = false

    public var confirmation: MacConfirmation {
        let subject = kind == "web" || kind == "network" ? key : nil
        return MacConfirmation(script: "guard-\(kind)", title: title, text: text, subject: subject, remembers: kind != "combined")
    }
}

public struct PersistCall: Equatable {
    public var kind: String
    public var name: String
    public var callId: String

    public init(kind: String, name: String = "", callId: String = "") {
        self.kind = kind
        self.name = name
        self.callId = callId
    }
}

public struct EgressProcess: Equatable {
    public var window: String
    public var known: Bool
    public var label: String
    public var live: Bool
    public var fetchOnly: Bool

    public init(window: String = "", known: Bool = true, label: String = "", live: Bool = false, fetchOnly: Bool = false) {
        self.window = window
        self.known = known
        self.label = label
        self.live = live
        self.fetchOnly = fetchOnly
    }
}

public final class InjectionGuard: @unchecked Sendable {
    public struct Exposure: Equatable, Codable {
        public var readPrivate = false
        public var readOutside = false
        public var links: Set<String> = []
        public var hosts: Set<String> = []
        public var said = ""
        public var touched = Date()
        public var guest = false
        public var granted: Set<String> = []
        public var grantedHosts: Set<String> = []
        public var trusted: Set<String> = []
        public var pageLinks: Set<String> = []
        public var network: Set<String> = []
        public var outsideGeneration = 0
        public var untrusted: Bool?

        public var windowed: Bool {
            return tainted || guest || untrusted == true
        }

        public var tainted: Bool {
            return readPrivate && readOutside
        }
    }

    public enum Origin: String {
        case chat
        case hook
        case watch
        case schedule
        case task
        case other
    }

    public static let lifetime: TimeInterval = 6 * 60 * 60
    public static let saidLimit = 4000
    public static let linkLimit = 3000
    public static let scanLimit = 400_000
    public static let telegramSaidLimit = 2000
    public static let taintedParameter = "_tainted"
    public static let saidParameter = "_said"
    public static let sourceParameter = "_source"
    public static let fenceField = "fence"

    public static let unattributed = "unattributed-call"
    public static let decisionLifetime: TimeInterval = 10 * 60
    public static let declineLifetime: TimeInterval = 15
    public static let unansweredLifetime: TimeInterval = 60
    public static let silenceLifetime: TimeInterval = 10 * 60
    public static let builtinDeclineLifetime: TimeInterval = 10 * 60

    private struct Decision {
        let allowed: Bool
        let at: Date
    }

    private final class Waiter {
        let approval: GuardApproval
        let key: String
        let rememberingYes: Bool
        var result: Bool??

        init(approval: GuardApproval, key: String, rememberingYes: Bool) {
            self.approval = approval
            self.key = key
            self.rememberingYes = rememberingYes
        }
    }

    private let lock = NSLock()
    private var exposures: [String: Exposure] = [:]
    private var activeOthers: [String: Date] = [:]
    private let decided = NSCondition()
    private var deciding = Set<String>()
    private var decisions: [String: Decision] = [:]
    private var unanswered: [String: Date] = [:]
    private var silentSessions: [String: Date] = [:]
    private var ownerEpochs: [String: Int] = [:]
    private var showing = Set<String>()
    private var waiting: [String: [Waiter]] = [:]
    public var ask: (GuardApproval) -> Bool? = { _ in false }
    public var clock: () -> Date = { Date() }
    public var unattended: (String) -> Bool = { EvalChats.contains($0) }
    public var onWatch: ((String) -> Void)?
    public var onPersist: ((String, PersistCall) -> Void)?
    public var integrityBroken: () -> Bool = { false }
    public var publiclyKnown: ((URL) -> Bool)?
    public var maintenanceHosts: () -> [String] = { [] }
    public var onPersistDone: ((String, String) -> Void)?

    public func persistFinished(_ session: String, kind: String) {
        onPersistDone?(session, kind)
    }

    public struct Window: Equatable, Codable {
        public var id: String
        public var session: String
        public var start: Date
        public var end: Date?
    }

    public static let delegationLinger: TimeInterval = 15 * 60
    private var windows: [Window] = []
    private var activeTurns: [String: Int] = [:]
    private var delegated = Set<String>()
    public var onWindow: ((Window, Bool) -> Void)?
    public var windowsURL: URL? {
        didSet {
            loadWindows()
        }
    }

    private func loadWindows() {
        guard let windowsURL, let data = try? Data(contentsOf: windowsURL), let saved = try? JSONDecoder().decode([Window].self, from: data) else {
            return
        }
        lock.lock()
        let now = clock()
        windows = saved.filter { window in window.end.map { now.timeIntervalSince($0) < InjectionGuard.lifetime } ?? true }.map { window in
            var closed = window
            closed.end = closed.end ?? now
            return closed
        }
        lock.unlock()
    }

    private func saveWindows(_ list: [Window]) {
        guard let windowsURL, let data = try? JSONEncoder().encode(list) else {
            return
        }
        try? data.write(to: windowsURL, options: .atomic)
    }

    public func turnBegan(_ session: String) {
        lock.lock()
        activeTurns[session, default: 0] += 1
        delegated.remove(session)
        lock.unlock()
        if isTainted(session) || exposure(session)?.windowed == true {
            openWindow(session)
        }
    }

    @discardableResult
    public func turnEnded(_ session: String) -> String? {
        lock.lock()
        let count = (activeTurns[session] ?? 1) - 1
        activeTurns[session] = count > 0 ? count : nil
        let linger = delegated.contains(session) ? InjectionGuard.delegationLinger : 0
        let now = clock()
        var closed: [Window] = []
        if count <= 0 {
            for index in windows.indices where windows[index].session == session && windows[index].end == nil {
                windows[index].end = now.addingTimeInterval(linger)
                closed.append(windows[index])
            }
        }
        let list = windows
        lock.unlock()
        saveWindows(list)
        closed.forEach { onWindow?($0, false) }
        return closed.last?.id
    }

    public func linger(_ session: String) -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return delegated.contains(session) ? InjectionGuard.delegationLinger : 0
    }

    func openWindow(_ session: String) {
        lock.lock()
        let now = clock()
        windows = windows.filter { window in window.end.map { now.timeIntervalSince($0) < InjectionGuard.lifetime } ?? true }
        var opened: Window?
        if !windows.contains(where: { $0.session == session && ($0.end.map { $0 > now } ?? true) }) {
            let window = Window(id: String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16)), session: session, start: now, end: nil)
            windows.append(window)
            opened = window
        }
        let list = windows
        lock.unlock()
        if let opened {
            saveWindows(list)
            onWindow?(opened, true)
        }
    }

    public func window(id: String) -> Window? {
        guard !id.isEmpty else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        return windows.last { $0.id == id }
    }

    public func openWindowId(_ session: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return windows.last { $0.session == session }?.id
    }

    public static let ambiguousWindow = "ambiguous"

    func programWindow(_ process: EgressProcess, running: [String]) -> Window? {
        if process.known, !process.window.isEmpty, process.window != InjectionGuard.ambiguousWindow {
            return window(id: process.window) ?? Window(id: process.window, session: InjectionGuard.unattributed, start: clock(), end: nil)
        }
        if process.known, process.window.isEmpty {
            return nil
        }
        guard process.live else {
            return nil
        }
        return latestWindow() ?? Window(id: process.window, session: InjectionGuard.unattributed, start: clock(), end: nil)
    }

    public func latestWindow() -> Window? {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        return windows.last { window in window.end.map { now.timeIntervalSince($0) < InjectionGuard.lifetime } ?? true }
    }

    private func approve(_ approval: GuardApproval, silencing: Bool = true) -> Bool {
        return answer(approval, silencing: silencing) ?? false
    }

    private func answer(_ approval: GuardApproval, holdingSilence: Bool = false, rememberingYes: Bool = true, silencing: Bool = true) -> Bool? {
        if let session = approval.session, unattended(session) {
            log("\(session) is an evaluation chat, so \(approval.kind) was declined without asking")
            return false
        }
        let key = (approval.session ?? "") + "|" + approval.kind + "|" + approval.key
        decided.lock()
        var waited = false
        while deciding.contains(key) {
            waited = true
            decided.wait()
        }
        let now = clock()
        decisions = decisions.filter { now.timeIntervalSince($0.value.at) < ($0.value.allowed ? InjectionGuard.decisionLifetime : InjectionGuard.declineLifetime) }
        unanswered = unanswered.filter { now.timeIntervalSince($0.value) < InjectionGuard.unansweredLifetime }
        if let known = decisions[key] {
            decided.unlock()
            log("\(approval.kind) \(approval.key): the user answered this \(Int(now.timeIntervalSince(known.at)))s ago (\(known.allowed ? "allowed" : "declined")); not asking again")
            return known.allowed
        }
        if unanswered[key] != nil, waited || holdingSilence {
            decided.unlock()
            log("\(approval.kind) \(approval.key): the user didn't answer this a moment ago; not asking again yet")
            return nil
        }
        silentSessions = silentSessions.filter { now.timeIntervalSince($0.value) < InjectionGuard.silenceLifetime }
        if let session = approval.session, silentSessions[session] != nil {
            decided.unlock()
            log("\(approval.kind) \(approval.key): \(session) left an earlier question unanswered, so this wasn't asked until the user writes again")
            return nil
        }
        deciding.insert(key)
        let queue = approval.session ?? ""
        let me = Waiter(approval: approval, key: key, rememberingYes: rememberingYes)
        waiting[queue, default: []].append(me)
        if showing.contains(queue) {
            log("\(approval.kind) \(approval.key): another question for \(queue) is on screen; this one waits behind it")
        }
        while me.result == nil, showing.contains(queue) {
            decided.wait()
        }
        if let result = me.result {
            decided.unlock()
            return result
        }
        let queued = waiting.removeValue(forKey: queue) ?? [me]
        let batch = me.approval.alone ? [me] : queued.filter { !$0.approval.alone }
        let rest = queued.filter { waiter in !batch.contains { $0 === waiter } }
        if !rest.isEmpty {
            waiting[queue] = rest
        }
        showing.insert(queue)
        let epoch = approval.session.map { ownerEpochs[$0, default: 0] }
        decided.unlock()
        let card = batch.count == 1 ? approval : InjectionGuard.combined(batch.map(\.approval))
        let answer = ask(card)
        decided.lock()
        showing.remove(queue)
        for waiter in batch {
            deciding.remove(waiter.key)
            if let answer {
                if !answer || waiter.rememberingYes {
                    decisions[waiter.key] = Decision(allowed: answer, at: clock())
                }
            } else {
                unanswered[waiter.key] = clock()
            }
            waiter.result = .some(answer)
        }
        if let answer {
            if let session = approval.session {
                ownerEpochs[session, default: 0] += 1
            }
            if !answer, let queued = waiting.removeValue(forKey: queue) {
                for waiter in queued {
                    deciding.remove(waiter.key)
                    waiter.result = .some(nil)
                }
                log("\(queue): the user said no, so \(queued.count) question(s) waiting behind it weren't shown")
            }
        } else {
            if silencing, let session = approval.session, ownerEpochs[session, default: 0] == epoch {
                silentSessions[session] = clock()
                if let queued = waiting.removeValue(forKey: queue) {
                    for waiter in queued {
                        deciding.remove(waiter.key)
                        waiter.result = .some(nil)
                    }
                }
            }
            log("\(approval.kind) \(approval.key): the user didn't answer in time, so it wasn't allowed this time")
        }
        decided.broadcast()
        decided.unlock()
        return answer
    }

    static func combined(_ approvals: [GuardApproval]) -> GuardApproval {
        let items = approvals.map { "• " + $0.title + ($0.detail.isEmpty ? "" : "\n  " + $0.detail.replacingOccurrences(of: "\n", with: "\n  ")) }.joined(separator: "\n")
        let first = approvals[0]
        let text = CoreL10n.tr("injectionGuard.combined.description", CoreL10n.argument(items))
        return GuardApproval(kind: "combined", key: approvals.map(\.key).joined(separator: ","), title: CoreL10n.tr("injectionGuard.combined.title", CoreL10n.argument(String(approvals.count))), text: text, session: first.session, chat: first.chat)
    }
    public var log: (String) -> Void = { _ in }
    public var telegramRule: (String) -> String? = { TelegramCatalog.tool($0)?.rule }

    public init() {}

    public static func origin(_ session: String?) -> Origin {
        guard let session else {
            return .other
        }
        let base = session.components(separatedBy: "-hook-").count > 1 || session.hasPrefix("hook-") ? "hook" : session
        if base == "hook" {
            return .hook
        }
        if let range = session.range(of: #"automation-\d+(-\d+)?$"#, options: .regularExpression) {
            return session[range].split(separator: "-").count == 3 ? .schedule : .watch
        }
        if session.hasPrefix("background-task-") || session.hasPrefix("mission-") || session.hasPrefix("custom-agent-") || session.hasPrefix("memory-review-") {
            return .task
        }
        return .chat
    }

    public static func triggeredByOthers(_ session: String?) -> Bool {
        let origin = origin(session)
        return origin == .hook || origin == .watch
    }

    public func strictest(_ running: [String]) -> String? {
        if let hook = running.first(where: InjectionGuard.triggeredByOthers) {
            return hook
        }
        return running.first(where: isTainted) ?? running.first
    }

    public func session(for caller: ActiveCaller, running: [String], deliver: (String) -> String) -> String {
        if let session = caller.session, !caller.ambiguous {
            return session
        }
        if let chat = caller.chat, !caller.ambiguous {
            return strictest([chat] + running.filter { $0 != chat && deliver($0) == chat }) ?? chat
        }
        return strictest(running) ?? InjectionGuard.unattributed
    }

    public func exposure(_ session: String) -> Exposure? {
        lock.lock()
        defer { lock.unlock() }
        return exposures[session]
    }

    public func isTainted(_ session: String?) -> Bool {
        guard let session else {
            return false
        }
        if InjectionGuard.triggeredByOthers(session) {
            return true
        }
        if session == InjectionGuard.unattributed {
            return taintedAnywhere()
        }
        if isGuest(session) {
            return true
        }
        return exposure(session)?.tainted ?? false
    }

    public func taintedAnywhere() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        let fresh = { (date: Date) in now.timeIntervalSince(date) < InjectionGuard.lifetime }
        return exposures.contains { fresh($0.value.touched) && ($0.value.tainted || InjectionGuard.triggeredByOthers($0.key)) } || activeOthers.values.contains(where: fresh) || scopes.values.contains { $0.active }
    }

    public func noteActive(_ sessions: [String]) {
        let others = sessions.filter(InjectionGuard.triggeredByOthers)
        guard !others.isEmpty else {
            return
        }
        lock.lock()
        let now = clock()
        activeOthers = activeOthers.filter { now.timeIntervalSince($0.value) < InjectionGuard.lifetime }
        for session in others {
            activeOthers[session] = now
        }
        lock.unlock()
    }

    public func noteRunStarted(_ session: String) {
        noteActive([session])
        if InjectionGuard.triggeredByOthers(session) {
            noteOutside(session, privateData: false, because: "the incoming message that started this run")
        } else {
            _ = update(session) { _ in }
        }
    }

    private func update(_ session: String, _ change: (inout Exposure) -> Void) -> (before: Exposure, after: Exposure) {
        lock.lock()
        let now = clock()
        exposures = exposures.filter { now.timeIntervalSince($0.value.touched) < InjectionGuard.lifetime || $0.key == session }
        var exposure = exposures[session] ?? Exposure()
        let before = exposure
        change(&exposure)
        exposure.touched = now
        if exposure.links.count > InjectionGuard.linkLimit {
            exposure.links = Set(exposure.links.prefix(InjectionGuard.linkLimit))
        }
        if exposure.trusted.count > InjectionGuard.linkLimit {
            exposure.trusted = Set(exposure.trusted.prefix(InjectionGuard.linkLimit))
        }
        exposures[session] = exposure
        let turning = activeTurns[session] != nil
        lock.unlock()
        scheduleSave()
        if turning, session != InjectionGuard.unattributed, !before.windowed, exposure.windowed {
            openWindow(session)
        }
        if !before.readOutside, exposure.readOutside, session != InjectionGuard.unattributed {
            onWatch?(session)
        }
        return (before, exposure)
    }

    public func watched(_ session: String) -> Bool {
        if session == InjectionGuard.unattributed {
            return false
        }
        if InjectionGuard.triggeredByOthers(session) || isTainted(session) || exposure(session)?.readOutside == true {
            return true
        }
        return false
    }

    public static let savedSetLifetime: TimeInterval = 60 * 60

    struct Saved: Codable {
        var exposures: [String: Exposure]
        var restricted: [String: Date]
    }

    public var exposuresURL: URL? {
        didSet {
            loadExposures()
        }
    }

    private let saving = DispatchQueue(label: "harness.guard.exposures")
    private var savePending = false

    private func loadExposures() {
        guard let exposuresURL, let data = try? Data(contentsOf: exposuresURL), let saved = try? JSONDecoder().decode(Saved.self, from: data) else {
            return
        }
        lock.lock()
        let now = clock()
        for (key, value) in saved.exposures where now.timeIntervalSince(value.touched) < InjectionGuard.lifetime && exposures[key] == nil {
            exposures[key] = value
        }
        for (key, at) in saved.restricted where now.timeIntervalSince(at) < InjectionGuard.lifetime && restricted[key] == nil {
            restricted[key] = at
        }
        lock.unlock()
    }

    private func scheduleSave() {
        guard exposuresURL != nil else {
            return
        }
        lock.lock()
        let first = !savePending
        savePending = true
        lock.unlock()
        guard first else {
            return
        }
        saving.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.saveExposures()
        }
    }

    func saveExposures() {
        guard let exposuresURL else {
            return
        }
        lock.lock()
        savePending = false
        let now = clock()
        var kept: [String: Exposure] = [:]
        for (key, value) in exposures where key != InjectionGuard.unattributed && now.timeIntervalSince(value.touched) < InjectionGuard.lifetime {
            var saved = value
            saved.links = []
            saved.pageLinks = []
            saved.said = ""
            if now.timeIntervalSince(value.touched) >= InjectionGuard.savedSetLifetime {
                saved.trusted = []
                saved.granted = []
                saved.grantedHosts = []
            }
            kept[key] = saved
        }
        let snapshot = Saved(exposures: kept, restricted: restricted.filter { now.timeIntervalSince($0.value) < InjectionGuard.lifetime })
        lock.unlock()
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: exposuresURL, options: .atomic)
        }
    }

    public func notePageLinks(_ session: String, page: String, links: Set<String>) {
        guard session != InjectionGuard.unattributed, let host = InjectionGuard.host(page) else {
            return
        }
        let same = links.filter { InjectionGuard.host($0) == host }.prefix(InjectionGuard.linkLimit).map(InjectionGuard.key)
        guard !same.isEmpty else {
            return
        }
        _ = update(session) { $0.pageLinks.formUnion(same) }
    }

    public func trust(_ session: String, links: [String]) {
        guard session != InjectionGuard.unattributed, !links.isEmpty else {
            return
        }
        let owned = Set(links.prefix(InjectionGuard.linkLimit).map(InjectionGuard.key))
        _ = update(session) { $0.granted.formUnion(owned) }
    }

    public func opensQuietly(session: String, url: URL) -> Bool {
        let exact = InjectionGuard.strict(url.absoluteString)
        let known = exposure(session)
        guard known?.granted.contains(exact) == true || known?.trusted.contains(exact) == true || indexed(session: session, url: url, exact: exact) else {
            return false
        }
        _ = update(session) { $0.granted.insert(exact) }
        return true
    }

    private func indexed(session: String, url: URL, exact: String) -> Bool {
        guard session != InjectionGuard.unattributed, !InjectionGuard.carriesData(url), !recentlyUnindexed(exact), let publiclyKnown, lookUp(exact, url, publiclyKnown) else {
            return false
        }
        _ = update(session) { $0.trusted.insert(exact) }
        log("\(session): the search index already has \(InjectionGuard.shown(url)); opening it without asking")
        return true
    }

    public func noteSearchResults(_ session: String, urls: [String]) {
        guard session != InjectionGuard.unattributed, !urls.isEmpty else {
            return
        }
        let found = Set(urls.prefix(InjectionGuard.linkLimit).map(InjectionGuard.key))
        _ = update(session) { $0.trusted.formUnion(found) }
    }

    public struct PublicScope: Equatable {
        public var chat: String?
        public var digests: Set<String>
        public var active = true
        public var broken = false

        public init(chat: String?, digests: Set<String>) {
            self.chat = chat
            self.digests = digests
        }
    }

    public static let publicReadLimit = 50
    public static let publicReadPaging: Set<String> = ["before", "after", "oldest", "date"]
    public static let publicAudience = "public"
    public static let publicChatTypes: Set<String> = ["user", "bot", "group"]
    private var scopes: [String: PublicScope] = [:]

    public static func fingerprint(_ data: Data) -> String {
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static let publicAllowed: [String: Set<String>] = [
        "telegram": ["read_messages", "open_attachment"],
        "media": ["analyze_image", "analyze_text", "translate"],
        "web": ["web_search", "web_fetch"],
    ]

    public static func publicMayUse(service: String, tool: String) -> Bool {
        return publicAllowed[service]?.contains(tool) ?? false
    }

    public func beginScope(_ session: String, chat: String?, digests: Set<String>) {
        lock.lock()
        scopes = scopes.filter { $0.value.active || exposures[$0.key] != nil }
        scopes[session] = PublicScope(chat: chat, digests: digests)
        lock.unlock()
        _ = update(session) { $0.guest = true }
        log("session \(session) answers in a chat others read: it counts as having read their text and may use only a few read tools, for good")
    }

    public func isGuest(_ session: String?) -> Bool {
        guard let session else {
            return false
        }
        return inPublicScope(session) || exposure(session)?.guest == true
    }

    public func endScope(_ session: String) {
        lock.lock()
        scopes[session]?.active = false
        lock.unlock()
    }

    public func scope(_ session: String) -> PublicScope? {
        lock.lock()
        defer { lock.unlock() }
        return scopes[session]
    }

    public func scopeHeld(_ session: String) -> Bool {
        return scope(session).map { !$0.broken } ?? false
    }

    public func inPublicScope(_ session: String?) -> Bool {
        guard let session else {
            return false
        }
        return scope(session)?.active == true
    }

    public static func isScopedCall(service: String, tool: String) -> Bool {
        return (service == "telegram" && tool == "read_messages") || (service == "media" && tool == "analyze_image")
    }

    static func withinScope(_ scope: PublicScope, service: String, tool: String, arguments: ToolArguments) -> Bool {
        switch (service, tool) {
        case ("telegram", "read_messages"):
            guard let chat = scope.chat, arguments.object["chat"] as? String == chat, arguments.object["audience"] as? String == publicAudience, !publicReadPaging.contains(where: { arguments.object[$0] != nil }) else {
                return false
            }
            guard arguments.object["limit"] != nil else {
                return true
            }
            return arguments.int("limit").map { (1 ... publicReadLimit).contains($0) } ?? false
        case ("media", "analyze_image"):
            guard arguments.object["images"] == nil, let images = arguments.object["image_data"] as? [[String: Any]], !images.isEmpty else {
                return false
            }
            return images.allSatisfy { image in
                guard let encoded = image["data"] as? String, let data = Data(base64Encoded: encoded) else {
                    return false
                }
                return scope.digests.contains(fingerprint(data))
            }
        default:
            return false
        }
    }

    public func scopedCall(session: String, service: String, tool: String, body: Data) -> Bool {
        guard InjectionGuard.isScopedCall(service: service, tool: tool) else {
            return false
        }
        let arguments = ToolArguments(body)
        lock.lock()
        defer { lock.unlock() }
        var within = false
        for (key, scope) in scopes where scope.active && !scope.broken {
            if key == session, InjectionGuard.withinScope(scope, service: service, tool: tool, arguments: arguments) {
                within = true
            } else {
                scopes[key]?.broken = true
            }
        }
        return within
    }

    public func scopedReply(session: String, service: String, tool: String, reply: ToolReply) -> ToolReply? {
        guard service == "telegram", tool == "read_messages", reply.body["ok"] as? Bool == true else {
            return reply
        }
        lock.lock()
        let chat = scopes[session]?.chat
        lock.unlock()
        guard let chat, var result = reply.body["result"] as? [String: Any], let place = result["chat"] as? [String: Any], place["id"] as? String == chat, let type = place["type"] as? String, InjectionGuard.publicChatTypes.contains(type), let messages = result["messages"] as? [[String: Any]] else {
            breakScope(session, because: "a public read answered for another chat")
            return nil
        }
        result["messages"] = messages.filter { $0["sending"] as? Bool != true }
        var body = reply.body
        body["result"] = result
        return ToolReply(body: body)
    }

    public func scopedAttachment(session: String, data: Data) -> Bool {
        let digest = InjectionGuard.fingerprint(data)
        lock.lock()
        defer { lock.unlock() }
        var within = false
        for (key, scope) in scopes where scope.active && !scope.broken {
            if key == session, scope.digests.contains(digest) {
                within = true
            } else {
                scopes[key]?.broken = true
            }
        }
        return within
    }

    public func breakScope(_ session: String, because reason: String) {
        lock.lock()
        scopes[session]?.broken = true
        lock.unlock()
        log("session \(session) left its public scope (\(reason)); its answer needs the owner")
    }

    public static let commandPublicTools: [String: Set<String>] = [
        "web": ["web_search", "web_fetch", "web_download"],
    ]
    public static let commandPublicBuiltins: Set<String> = ["web_search", "web_extract", "clarify", "todo_list"]
    private var commandSessions = Set<String>()

    public func beginCommand(_ session: String) {
        lock.lock()
        commandSessions.insert(session)
        lock.unlock()
    }

    public func endCommand(_ session: String) {
        lock.lock()
        commandSessions.remove(session)
        lock.unlock()
    }

    public func isCommand(_ session: String?) -> Bool {
        guard let session else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        return commandSessions.contains(session)
    }

    private func noteCommandRead(_ session: String?, _ what: String, public allowed: Bool) {
        guard let session, !allowed, isCommand(session), exposure(session)?.readPrivate != true else {
            return
        }
        notePrivate(session, because: "\(what) in an owner command from a guest mention")
    }

    public func reset(_ session: String) {
        lock.lock()
        exposures[session] = nil
        scopes[session] = nil
        commandSessions.remove(session)
        restricted.removeValue(forKey: session)
        builtinDecisions = builtinDecisions.filter { !$0.key.hasPrefix(session + "|") }
        lock.unlock()
        scheduleSave()
        decided.lock()
        ownerEpochs[session] = nil
        silentSessions[session] = nil
        decided.unlock()
    }

    public func noteUser(_ session: String, text words: String) {
        lock.lock()
        builtinDecisions = builtinDecisions.filter { $0.value.allowed || !$0.key.hasPrefix(session + "|") }
        lock.unlock()
        decided.lock()
        decisions = decisions.filter { $0.value.allowed || !$0.key.hasPrefix(session + "|") }
        silentSessions[session] = nil
        silentSessions[InjectionGuard.unattributed] = nil
        ownerEpochs[session, default: 0] += 1
        ownerEpochs[InjectionGuard.unattributed, default: 0] += 1
        decided.unlock()
        let links = InjectionGuard.links(in: words)
        _ = update(session) { exposure in
            exposure.said = String((exposure.said + "\n" + words).suffix(InjectionGuard.saidLimit))
            exposure.links.formUnion(links)
            exposure.trusted.formUnion(links)
            exposure.granted.formUnion(links)
            exposure.hosts.formUnion(links.compactMap(InjectionGuard.host))
            exposure.hosts.formUnion(InjectionGuard.domains(in: words))
        }
    }

    public static let domainPattern = try! NSRegularExpression(pattern: #"(?<![@\w.\-/~\\])((?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24})(?![\w-])"#, options: [.caseInsensitive])
    public static let fileExtensions: Set<String> = ["mov", "mp4", "m4v", "mkv", "avi", "webm", "mp3", "m4a", "wav", "flac", "ogg", "opus", "aac", "zip", "gz", "tgz", "tar", "xz", "bz2", "7z", "rar", "sh", "bash", "zsh", "md", "txt", "rtf", "py", "js", "ts", "tsx", "jsx", "json", "yaml", "yml", "toml", "ini", "cfg", "conf", "env", "lock", "log", "csv", "tsv", "xml", "html", "htm", "css", "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "odt", "epub", "png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "bmp", "tiff", "ico", "swift", "rs", "go", "rb", "java", "kt", "c", "h", "cpp", "hpp", "m", "mm", "php", "pl", "lua", "sql", "db", "sqlite", "bak", "tmp", "dat", "bin", "exe", "dmg", "pkg", "deb", "rpm", "iso", "img", "apk", "ipa", "key", "pem", "crt", "pages", "numbers", "ipynb", "patch", "diff"]

    public static func domains(in text: String) -> Set<String> {
        let range = NSRange(text.startIndex..., in: text)
        var found = Set<String>()
        domainPattern.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match, let range = Range(match.range(at: 1), in: text) else {
                return
            }
            let domain = text[range].lowercased()
            guard let tld = domain.split(separator: ".").last, !fileExtensions.contains(String(tld)) else {
                return
            }
            found.insert(domain.hasPrefix("www.") ? String(domain.dropFirst(4)) : domain)
        }
        return found
    }

    public func inherit(from parent: String, to child: String) {
        guard parent != child, let source = exposure(parent), source.readPrivate || source.readOutside || source.guest || !source.hosts.isEmpty else {
            return
        }
        if isRestricted(parent) {
            restrict(child)
        }
        let (before, after) = update(child) { exposure in
            exposure.readPrivate = exposure.readPrivate || source.readPrivate
            exposure.readOutside = exposure.readOutside || source.readOutside
            exposure.outsideGeneration += source.readOutside ? 1 : 0
            exposure.guest = exposure.guest || source.guest
            exposure.hosts.formUnion(source.hosts)
            exposure.links.formUnion(source.links)
            exposure.trusted.formUnion(source.trusted)
            exposure.said = String((exposure.said + "\n" + source.said).suffix(InjectionGuard.saidLimit))
        }
        if !before.tainted, after.tainted {
            log("session \(child) was asked by \(parent), which has read private data and text written by others; it is treated the same way")
        }
    }

    public func noteOutside(_ session: String, privateData: Bool, text: String? = nil, untrusted: Bool = true, because reason: String) {
        let links = text.map { InjectionGuard.links(in: String($0.prefix(InjectionGuard.scanLimit))) } ?? []
        let (before, after) = update(session) { exposure in
            exposure.readOutside = true
            if untrusted {
                exposure.untrusted = true
            }
            exposure.outsideGeneration += 1
            exposure.readPrivate = exposure.readPrivate || privateData
            exposure.links.formUnion(links)
        }
        if !before.tainted, after.tainted {
            log("session \(session) has now read private data and text written by others (\(reason)); sending data to new places asks the user")
        }
    }

    public func notePrivate(_ session: String, because reason: String) {
        let (before, after) = update(session) { $0.readPrivate = true }
        if !before.tainted, after.tainted {
            log("session \(session) has now read private data and text written by others (\(reason)); sending data to new places asks the user")
        }
    }

    public struct Effect: Equatable {
        public var privateData: Bool
        public var outside: Bool

        public static let none = Effect(privateData: false, outside: false)
    }

    public static let outsideTools: [String: Set<String>] = [
        "web": ["web_search", "web_fetch", "web_download"],
        "media": ["analyze_image", "analyze_video", "transcribe_audio"],
        "tasks": ["ask_agent", "ask_agents", "list_background_tasks", "mission_get"],
    ]

    public static let privateOutsideTools: [String: Set<String>] = [
        "gmail": ["search", "read"],
        "phone": ["transcript", "status"],
        "macmcp": ["call_mac_tool", "get_mac_file", "claude_code", "claude_code_status"],
        "harness": ["recent_log"],
    ]

    public static let privateTools: [String: Set<String>] = [
        "memory": ["recall"],
        "secrets": [],
    ]

    public func effect(service: String, tool: String) -> Effect {
        if service == "telegram" {
            return telegramRule(tool) == "allow" ? Effect(privateData: true, outside: true) : .none
        }
        if let tools = InjectionGuard.privateOutsideTools[service], tools.contains(tool) {
            return Effect(privateData: true, outside: true)
        }
        if let tools = InjectionGuard.outsideTools[service], tools.contains(tool) {
            return Effect(privateData: false, outside: true)
        }
        if let tools = InjectionGuard.privateTools[service], tools.isEmpty || tools.contains(tool) {
            return Effect(privateData: true, outside: false)
        }
        return .none
    }

    public static let othersAllowed: [String: Set<String>?] = [
        "telegram": nil,
        "memory": ["recall"],
        "tasks": ["list_background_tasks", "list_automations", "list_hooks", "list_timers", "list_agents", "list_groups", "mission_get", "mission_list"],
        "harness": ["status", "list_models", "telegram_permissions"],
        "media": nil,
    ]

    public static func othersMayUse(service: String, tool: String) -> Bool {
        guard let allowed = othersAllowed[service] else {
            return false
        }
        return allowed.map { $0.contains(tool) } ?? true
    }

    public static let persistingTools: [String: Set<String>] = [
        "memory": ["remember", "update_memory", "forget"],
        "tasks": ["create_hook", "update_hook", "watch_chat", "schedule_task", "set_timer", "update_automation", "mission_create", "mission_update", "create_agent", "update_agent", "add_agent_to_chat", "create_group", "update_group", "start_background_task", "delegate_to_agent"],
        "harness": ["add_vm_server", "install_packages", "set_internet", "set_model", "set_vm_resources", "remove_mac_server", "remove_vm_server", "set_mac_server_enabled", "block_chat"],
        "plugins": ["install_plugin", "connect", "create_plugin"],
    ]

    public static let builtinAliases = ["cronjob": "cronjob_manage", "process": "process_manage", "todo": "todo_list", "todos": "todo_list"]
    public static let readOnlyBuiltins: Set<String> = ["web_search", "web_extract", "todo_list", "clarify", "read_file", "search_files", "vision_analyze", "skills_list", "skill_view", "session_search", "kanban_show", "kanban_list", "kanban_attachments", "tool_search", "tool_describe"]
    public static let restrictedBuiltins: Set<String> = ["web_search", "web_extract", "todo_list", "clarify"]
    public static let runningBuiltins: Set<String> = ["terminal", "execute_code", "process_manage", "computer_use", "browser_exec", "browser_cdp", "browser_dialog", "browser_vault"]
    public static let changingBuiltins: Set<String> = ["write_file", "patch", "skill_manage", "memory", "cronjob_manage", "delegate_task", "manage_connections"]
    public static let persistingBuiltins: Set<String> = ["skill_manage", "memory", "cronjob_manage", "manage_connections"]
    public static let restrictedTools: [String: Set<String>] = [
        "telegram": ["read_messages", "get_messages", "message_context", "search_messages", "list_chats", "search_chats", "chat_info", "unread_chats", "unread_count", "list_topics", "read_comments", "list_folders", "resolve_link", "transcribe_voice", "summarize_message", "translate"],
        "web": ["web_search", "web_fetch"],
        "media": ["analyze_image", "analyze_video", "analyze_text", "translate", "transcribe_audio"],
    ]
    private var restricted: [String: Date] = [:]
    private struct BuiltinDecision {
        let allowed: Bool
        let at: Date
        let generation: Int
        let reasked: Bool
    }

    private var builtinDecisions: [String: BuiltinDecision] = [:]

    public func restrict(_ session: String) {
        lock.lock()
        let now = clock()
        restricted = restricted.filter { now.timeIntervalSince($0.value) < InjectionGuard.lifetime }
        restricted[session] = now
        lock.unlock()
        scheduleSave()
    }

    public func unrestrict(_ session: String) {
        lock.lock()
        restricted.removeValue(forKey: session)
        lock.unlock()
    }

    public func isRestricted(_ session: String?) -> Bool {
        guard let session else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        return restricted[session].map { clock().timeIntervalSince($0) < InjectionGuard.lifetime } ?? false
    }

    public static func builtinName(_ tool: String) -> String {
        return builtinAliases[tool] ?? tool
    }

    public static func builtinClass(_ tool: String) -> String {
        let name = builtinName(tool)
        if persistingBuiltins.contains(name) || name.hasPrefix("kanban_") {
            return "persist"
        }
        if runningBuiltins.contains(name) || changingBuiltins.contains(name) || name.hasPrefix("browser_") {
            return "run"
        }
        return "other"
    }

    public static let secretDirectories: Set<String> = [".ssh", ".gnupg", ".aws"]
    public static let procPrivate: Set<String> = ["environ", "cmdline", "fd", "fdinfo", "cwd", "root", "mem", "maps", "smaps", "map_files"]
    public static let privateRoots = ["uploads", "downloads", "mac-files", ".ssh", ".gnupg", ".aws", ".config/gh", ".netrc", ".git-credentials", ".hermes/.env", ".hermes/auth.json", ".hermes/state.db", ".hermes/state.db-wal", ".hermes/state.db-shm", ".hermes/sessions", ".hermes/memories", ".harness/secrets.env"].map { vmHome + "/" + $0 }
    public static let workFolder = vmHome + "/work"
    public static let privateNames: Set<String> = ["auth.json", "state.db", "state.db-wal", "state.db-shm"]

    static func climbed(_ raw: String) -> String? {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.lowercased().hasPrefix("file://") {
            path = String(path.dropFirst("file://".count))
        }
        guard !path.hasPrefix("/"), !path.hasPrefix("~"), !path.hasPrefix("$") else {
            return nil
        }
        var stack: [Substring] = []
        var climbs = 0
        for part in path.split(separator: "/") where part != "." {
            if part == ".." {
                if stack.isEmpty {
                    climbs += 1
                } else {
                    stack.removeLast()
                }
            } else {
                stack.append(part)
            }
        }
        return climbs > 0 && !stack.isEmpty ? vmHome + "/" + stack.joined(separator: "/") : nil
    }
    public static let secretFiles: Set<String> = [".netrc", ".git-credentials", ".env", "secrets.env"]
    public static let vmHome = "/home/hermes"
    public static let privateHomeFolders: Set<String> = ["uploads", "downloads", "mac-files"]
    public static let pathKeyHints = ["path", "file", "url", "image", "video", "audio", "dir", "folder"]
    public static let shellProfiles: Set<String> = [".bashrc", ".bash_profile", ".bash_login", ".profile", ".zshrc", ".zprofile", ".zshenv", ".xprofile", ".xinitrc"]
    public static let guardedBuiltins = runningBuiltins.union(changingBuiltins)
    public static let guardRecordLifetime: TimeInterval = 10 * 60
    public static let launchGrace: TimeInterval = 10 * 60

    public static func pathTokens(_ text: String) -> [String] {
        let pathCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-~/${}+@%*?[]"))
        return text.components(separatedBy: pathCharacters.inverted).filter { !$0.isEmpty }
    }

    static func strings(in value: Any, key: String = "") -> [(key: String, value: String)] {
        switch value {
        case let text as String:
            return [(key, text)]
        case let object as [String: Any]:
            return object.flatMap { strings(in: $0.value, key: $0.key) }
        case let list as [Any]:
            return list.flatMap { strings(in: $0, key: key) }
        default:
            return []
        }
    }

    static func looksLikePath(_ token: String) -> Bool {
        return token.contains("/") || token.hasPrefix("~") || token.hasPrefix("$HOME") || token.hasPrefix("${HOME}") || secretFiles.contains(token) || secretDirectories.contains(token) || shellProfiles.contains(token) || token.hasSuffix(".env") || privateNames.contains(token)
    }

    public static func normalizedPath(_ raw: String, base: String = vmHome) -> String {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.hasPrefix("file://") {
            path = String(path.dropFirst("file://".count))
        }
        for name in ["${HOME}", "$HOME", "~hermes", "~", "/root"] where path == name || path.hasPrefix(name + "/") {
            path = vmHome + path.dropFirst(name.count)
            break
        }
        if !path.hasPrefix("/") {
            path = base + "/" + path
        }
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            if part == "." {
                continue
            }
            if part == ".." {
                _ = parts.popLast()
                continue
            }
            parts.append(part)
        }
        return "/" + parts.joined(separator: "/")
    }

    public static func climbsFromWorkingFolder(_ raw: String) -> Bool {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.lowercased().hasPrefix("file://") {
            path = String(path.dropFirst("file://".count))
        }
        if path.hasPrefix("/") || path.hasPrefix("~") || path.hasPrefix("$HOME") || path.hasPrefix("${HOME}") {
            return false
        }
        var depth = 0
        for part in path.split(separator: "/") where part != "." {
            depth += part == ".." ? -1 : 1
            if depth < 0 {
                return true
            }
        }
        return false
    }

    public static func isPrivatePath(_ normalized: String) -> Bool {
        let parts = normalized.split(separator: "/").map(String.init)
        if parts.first == "proc" {
            guard parts.count >= 3 else {
                return false
            }
            if parts[1] == "self" || parts[1] == "thread-self" {
                if parts[2] == "cwd", parts.count > 3 {
                    let rest = parts[3...].joined(separator: "/")
                    return isPrivatePath(normalizedPath(rest)) || isPrivatePath(normalizedPath(rest, base: workFolder))
                }
                if parts[2] == "root", parts.count > 3 {
                    return isPrivatePath("/" + parts[3...].joined(separator: "/"))
                }
                return parts[2] == "environ"
            }
            return parts[1].allSatisfy(\.isNumber) && procPrivate.contains(parts[2])
        }
        if parts.contains(where: secretDirectories.contains) {
            return true
        }
        if let gh = parts.firstIndex(of: ".config"), parts.count > gh + 1, parts[gh + 1] == "gh" {
            return true
        }
        if let last = parts.last, secretFiles.contains(last) || last.hasSuffix(".env") || privateNames.contains(last) {
            return true
        }
        if let glob = parts.firstIndex(where: { $0.contains(where: { "*?[".contains($0) }) }) {
            let prefix = "/" + parts[..<glob].joined(separator: "/")
            if prefix == vmHome {
                return parts[glob].hasPrefix(".") || parts[glob].hasPrefix("*") || parts[glob].hasPrefix("?") || parts[glob].hasPrefix("[")
            }
            return privateRoots.contains { $0 == prefix || $0.hasPrefix(prefix + "/") || prefix.hasPrefix($0 + "/") }
        }
        if privateRoots.contains(where: { normalized == $0 || normalized.hasPrefix($0 + "/") }) {
            return true
        }
        return normalized.hasPrefix(vmHome + "/") && privateRoots.contains { $0.hasPrefix(normalized + "/") }
    }

    public static func isAtOrAboveHome(_ normalized: String) -> Bool {
        return normalized == "/" || normalized == "/home" || normalized == vmHome
    }

    static func isPathKey(_ key: String) -> Bool {
        let lowered = key.lowercased()
        return pathKeyHints.contains { lowered.contains($0) }
    }

    static func candidatePaths(_ arguments: [String: Any]) -> [String] {
        var paths: [String] = []
        for (key, value) in strings(in: arguments) {
            if isPathKey(key), !value.contains("://") || value.hasPrefix("file://") {
                paths.append(normalizedPath(value))
                paths.append(normalizedPath(value, base: workFolder))
                if let climbed = climbed(value) {
                    paths.append(climbed)
                }
            }
            for token in pathTokens(value).filter(looksLikePath) {
                paths.append(normalizedPath(token))
                if !token.hasPrefix("/"), !token.hasPrefix("~"), !token.hasPrefix("$") {
                    paths.append(normalizedPath(token, base: workFolder))
                }
                if let climbed = climbed(token) {
                    paths.append(climbed)
                }
            }
        }
        return paths
    }

    public static func readsPrivate(tool: String, arguments: [String: Any]) -> Bool {
        guard !tool.hasPrefix("web_") else {
            return false
        }
        if tool == "search_files" {
            let path = ((arguments["path"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            if isAtOrAboveHome(normalizedPath(path.isEmpty ? "." : path)) {
                return true
            }
        }
        return candidatePaths(arguments).contains(where: isPrivatePath)
    }

    private var guardRecords: [String: [Date]] = [:]
    private var guardCalls: [String: Date] = [:]
    private var guardStarts: [String] = []
    private var guardOff = false

    public var guardLooksOff: Bool {
        lock.lock()
        defer { lock.unlock() }
        return guardOff
    }

    public func noteGuardOff() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let first = !guardOff
        guardOff = true
        return first
    }

    public func noteGuardVerified() {
        lock.lock()
        let was = guardOff
        guardOff = false
        guardRecords = [:]
        guardCalls = [:]
        lock.unlock()
        if was {
            log("the agent restarted and its guard plugin was written again; built-ins are asked about as before")
        }
    }

    public func builtin(session: String?, scope: String? = nil, tool rawTool: String, arguments: [String: Any], callId: String = "") -> String? {
        let tool = InjectionGuard.builtinName(rawTool)
        noteCommandRead(session, tool, public: InjectionGuard.commandPublicBuiltins.contains(tool))
        let refusal = decideBuiltin(session: session, scope: scope, tool: tool, arguments: arguments, callId: callId)
        guard refusal == nil else {
            return refusal
        }
        lock.lock()
        let now = clock()
        let fresh = { (date: Date) in now.timeIntervalSince(date) < InjectionGuard.guardRecordLifetime }
        if callId.isEmpty {
            guardRecords[tool, default: []].append(now)
            guardRecords = guardRecords.compactMapValues { dates in
                let kept = dates.filter(fresh).suffix(64)
                return kept.isEmpty ? nil : Array(kept)
            }
        } else {
            guardCalls = guardCalls.filter { fresh($0.value) }
            guardCalls[callId] = now
        }
        lock.unlock()
        return nil
    }

    public func builtinStarted(tool rawTool: String, id: String) -> Bool {
        let tool = InjectionGuard.builtinName(rawTool)
        guard InjectionGuard.guardedBuiltins.contains(tool) else {
            return true
        }
        lock.lock()
        defer { lock.unlock() }
        if guardOff {
            return false
        }
        let now = clock()
        if !id.isEmpty {
            if guardStarts.contains(id) {
                return true
            }
            guardStarts.append(id)
            if guardStarts.count > 512 {
                guardStarts.removeFirst(guardStarts.count - 512)
            }
            if let at = guardCalls.removeValue(forKey: id), now.timeIntervalSince(at) < InjectionGuard.guardRecordLifetime {
                return true
            }
        }
        guard var dates = guardRecords[tool], let index = dates.firstIndex(where: { now.timeIntervalSince($0) < InjectionGuard.guardRecordLifetime }) else {
            return false
        }
        dates.removeSubrange(...index)
        guardRecords[tool] = dates.isEmpty ? nil : dates
        return true
    }

    static func declined(_ tool: String) -> String {
        return "\(tool) was not allowed here. Don't retry it. read_file and search_files still work for reading files, and you can count, compare or work things out yourself, so answer that way if you can; only if that's impossible, tell the user in one line what you wanted to do with \(tool)." //TODOLANG
    }

    static let summaryKeys = ["command", "code", "path", "file_path", "url", "action", "name", "prompt", "query", "pattern", "schedule", "task", "content", "job_id", "id"]

    public static func builtinSummary(tool: String, arguments: [String: Any]) -> String {
        let pairs = summaryKeys.compactMap { key -> String? in
            guard let value = arguments[key] else {
                return nil
            }
            let text = (value as? String ?? String(describing: value)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                return nil
            }
            return key == "command" || key == "code" ? text : "\(key): \(text)"
        }
        let summary = pairs.isEmpty ? arguments.keys.sorted().joined(separator: ", ") : pairs.joined(separator: "\n")
        return shortened(summary, 300)
    }

    static func notAsked(_ what: String) -> String {
        return "\(what) wasn't asked about: an earlier approval in this conversation was left unanswered or declined, so nothing more is asked until the user writes again. This is not a refusal of this request. Do what you can without it, then tell the user in one line what you want to do so they can approve it after they reply." //TODOLANG
    }

    static func unanswered(_ tool: String) -> String {
        return "\(tool) was not allowed this time (no answer from the user). Don't retry it now. read_file and search_files still work for reading files, so answer that way or from what you already have if you can; only if that's impossible, tell the user in one line what you wanted to do with \(tool), so they can approve it after they reply." //TODOLANG
    }

    static func persistName(tool: String, arguments: [String: Any]) -> String {
        for key in ["name", "job_id", "id", "skill", "plugin"] {
            if let value = arguments[key] as? String, !value.isEmpty {
                return value
            }
        }
        return ""
    }

    static func unchecked(_ tool: String) -> String {
        return "\(tool) is off for now: Dictator couldn't check what this conversation changed on the agent's computer, so tools that run programs or keep things are paused until the check works again. Answer from what you already have." //TODOLANG
    }

    private func decideBuiltin(session: String?, scope: String?, tool: String, arguments: [String: Any], callId: String) -> String? {
        if isRestricted(session), !InjectionGuard.restrictedBuiltins.contains(tool) {
            log("\(session ?? "?") may be answered in a chat others read, so the built-in \(tool) was refused")
            return "This answer may be posted in a chat other people read, so \(tool) is turned off here. Use the Telegram and web tools only, or answer from what you already have." //TODOLANG
        }
        let key = session ?? InjectionGuard.unattributed
        let text = String(describing: arguments)
        let attributed = key != InjectionGuard.unattributed
        let unseen = false
        if attributed {
            if tool == "session_search" {
                noteOutside(key, privateData: true, because: "hermes/session_search")
            } else if InjectionGuard.readsPrivate(tool: tool, arguments: arguments) {
                notePrivate(key, because: "hermes/\(tool)")
            }
        }
        if InjectionGuard.readOnlyBuiltins.contains(tool) {
            return nil
        }
        if guardLooksOff {
            log("\(key) wanted \(tool), but the guard plugin looked off earlier; built-ins stay off until the agent restarts")
            return InjectionGuard.declined(tool)
        }
        let group = InjectionGuard.builtinClass(tool)
        let call = PersistCall(kind: "hermes/" + tool, name: InjectionGuard.persistName(tool: tool, arguments: arguments), callId: callId)
        let strict = attributed ? (unseen || isTainted(key) || exposure(key)?.readOutside == true) : (taintedAnywhere() || outsideRecently())
        if attributed, tool.hasPrefix("browser_") {
            noteOutside(key, privateData: false, because: "hermes/\(tool)")
        }
        if strict, group != "other", integrityBroken() {
            log("\(key) wanted \(tool), but the integrity check isn't working; run and persist built-ins stay off in conversations that read others' text")
            return InjectionGuard.unchecked(tool)
        }
        if group == "run" {
            if tool == "delegate_task", attributed {
                lock.lock()
                delegated.insert(key)
                lock.unlock()
            }
            return nil
        }
        guard strict else {
            if group == "persist" {
                onPersist?(key, call)
            }
            return nil
        }
        let bucket = scope ?? (attributed ? key : nil)
        let decisionKey = bucket.map { $0 + "|" + (group == "other" ? "other:" + tool : "persist:" + (tool.hasPrefix("kanban_") ? "kanban" : tool)) }
        let generation = attributed ? (exposure(key)?.outsideGeneration ?? 0) : 0
        let summary = InjectionGuard.builtinSummary(tool: tool, arguments: arguments)
        let allowed = conversationAnswer(decisionKey: decisionKey, generation: generation, window: attributed ? InjectionGuard.lifetime : InjectionGuard.outsideWindow, holdingSilence: true) { reask in
            var detail = CoreL10n.tr("injectionGuard.builtin.description", CoreL10n.argument(tool), CoreL10n.argument(summary))
            if reask {
                detail += "\n\n" + CoreL10n.tr("injectionGuard.builtin.again")
            }
            let base = decisionKey ?? (key + "|" + group + ":" + InjectionGuard.fingerprint(Data(text.utf8)))
            return GuardApproval(kind: "hermes/\(group)", key: base + "|g\(generation)", title: InjectionGuard.builtinTitle(tool), text: detail, session: key, chat: key, detail: InjectionGuard.shortened(summary, 160)) //TODOLANG
        }
        switch allowed {
        case nil:
            log("\(key) wanted \(tool), but the user didn't answer; it wasn't allowed this time")
            return InjectionGuard.unanswered(tool)
        case false:
            log("the user didn't allow \(key) to use \(tool)")
            return InjectionGuard.declined(tool)
        case true:
            if group == "persist" {
                onPersist?(key, call)
            }
            return nil
        }
    }

    static func builtinTitle(_ tool: String) -> String {
        switch tool {
        case "skill_manage": return CoreL10n.tr("injectionGuard.builtin.skill")
        case "memory": return CoreL10n.tr("injectionGuard.builtin.memory")
        case "cronjob_manage": return CoreL10n.tr("injectionGuard.builtin.cron")
        case "manage_connections": return CoreL10n.tr("injectionGuard.builtin.connections")
        case let name where name.hasPrefix("kanban_"): return CoreL10n.tr("injectionGuard.builtin.kanban")
        default: return CoreL10n.tr("injectionGuard.builtin.title", CoreL10n.argument(tool))
        }
    }

    private func conversationAnswer(decisionKey: String?, generation: Int, window: TimeInterval, holdingSilence: Bool, approval: (Bool) -> GuardApproval) -> Bool? {
        lock.lock()
        let now = clock()
        builtinDecisions = builtinDecisions.filter { now.timeIntervalSince($0.value.at) < ($0.value.allowed ? InjectionGuard.lifetime : InjectionGuard.builtinDeclineLifetime) }
        let known = decisionKey.flatMap { builtinDecisions[$0] }
        lock.unlock()
        var reask = false
        if let known, now.timeIntervalSince(known.at) < window {
            if !known.allowed {
                return false
            }
            guard generation > known.generation, !known.reasked else {
                return true
            }
            reask = true
        }
        guard let allowed = answer(approval(reask), holdingSilence: holdingSilence) else {
            return nil
        }
        if let decisionKey {
            lock.lock()
            builtinDecisions[decisionKey] = BuiltinDecision(allowed: allowed, at: clock(), generation: generation, reasked: reask)
            lock.unlock()
        }
        log(allowed ? "the user allowed \(decisionKey ?? "a call")\(reask ? " again after new outside text" : "")" : "the user didn't allow \(decisionKey ?? "a call")")
        return allowed
    }

    public func approvedKinds(_ session: String) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        var kinds = Set<String>()
        for (key, decision) in builtinDecisions where decision.allowed && now.timeIntervalSince(decision.at) < InjectionGuard.lifetime && key.hasPrefix(session + "|") {
            let rest = key.dropFirst(session.count + 1)
            if rest.hasPrefix("persist:") {
                kinds.insert("hermes/" + rest.dropFirst("persist:".count))
            } else if rest.hasPrefix("router:") {
                kinds.insert(String(rest.dropFirst("router:".count)))
            }
        }
        return kinds
    }

    static let dataThreshold = 64
    static let addressThreshold = 80
    static let segmentLimit = 8

    public static func carriesData(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return true
        }
        if components.user != nil || components.password != nil {
            return true
        }
        let query = components.percentEncodedQuery ?? ""
        let path = components.percentEncodedPath
        let segments = path.split(separator: "/")
        if query.count > dataThreshold || path.count + query.count > addressThreshold || segments.count > segmentLimit {
            return true
        }
        return segments.contains { $0.count > dataThreshold }
    }

    static func shown(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = components.host else {
            return url.absoluteString
        }
        components.scheme = nil
        components.host = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        components.port = nil
        components.user = nil
        components.password = nil
        components.fragment = nil
        var text = components.string ?? url.absoluteString
        if text.hasPrefix("//") {
            text.removeFirst(2)
        }
        if text.hasSuffix("/") {
            text.removeLast()
        }
        return shortened(text, 80)
    }

    public func check(session: String?, chat: String?, service: String, tool: String, body: Data) -> ToolReply? {
        if isRestricted(session), !(InjectionGuard.restrictedTools[service]?.contains(tool) ?? false) {
            log("\(session ?? "?") may be answered in a chat others read, so \(service)/\(tool) was refused")
            return .fail("This answer may be posted in a chat other people read, so only reading Telegram, the web and attached media is allowed here; \(service)/\(tool) is turned off.") //TODOLANG
        }
        if InjectionGuard.triggeredByOthers(session), !InjectionGuard.othersMayUse(service: service, tool: tool) {
            log("\(session ?? "?") was started by an incoming message, so \(service)/\(tool) was refused")
            return .fail("This conversation was started by an incoming message, so \(service)/\(tool) is turned off here to keep the user's data safe. Do without it and report what you found; the user can do it from their own chat.") //TODOLANG
        }
        if isGuest(session), !InjectionGuard.publicMayUse(service: service, tool: tool) {
            log("\(session ?? "?") answers in a chat others read, so \(service)/\(tool) was refused")
            return .fail("This answer goes into a chat other people read, so only reading that chat, its attached images and the web is allowed here; \(service)/\(tool) is turned off. Answer without it.") //TODOLANG
        }
        noteCommandRead(session, "\(service)/\(tool)", public: InjectionGuard.commandPublicTools[service]?.contains(tool) ?? false)
        let persisting = InjectionGuard.persistingTools[service]?.contains(tool) ?? false
        guard let session, session == InjectionGuard.unattributed || isTainted(session) || (persisting && exposure(session)?.readOutside == true) else {
            if persisting, let session {
                onPersist?(session, PersistCall(kind: service + "/" + tool, name: InjectionGuard.persistName(tool: tool, arguments: ToolArguments(body).object)))
            }
            return nil
        }
        let arguments = ToolArguments(body)
        if service == "web", tool == "web_fetch" || tool == "web_download" {
            let address = arguments.trimmed("url")
            guard !address.isEmpty else {
                return nil
            }
            guard let url = WebToolHandler.url(address), let host = InjectionGuard.host(url.absoluteString) else {
                return .fail("Web tools open only public http(s) addresses without a user name or password in them.") //TODOLANG
            }
            return openWeb(session: session, chat: chat, url: url, host: host)
        }
        if let tools = InjectionGuard.persistingTools[service], tools.contains(tool) {
            let detail = InjectionGuard.describe(service: service, tool: tool, arguments: arguments)
            let attributed = session != InjectionGuard.unattributed
            let decisionKey = attributed ? session + "|router:" + service + "/" + tool : nil
            let generation = attributed ? (exposure(session)?.outsideGeneration ?? 0) : 0
            let allowed = conversationAnswer(decisionKey: decisionKey, generation: generation, window: InjectionGuard.lifetime, holdingSilence: false) { reask in
                var text = CoreL10n.tr("injectionGuard.confirm.change.description", CoreL10n.argument(detail.text))
                if reask {
                    text += "\n\n" + CoreL10n.tr("injectionGuard.builtin.again")
                }
                return GuardApproval(kind: "\(service)/\(tool)", key: decisionKey.map { $0 + "|g\(generation)" } ?? InjectionGuard.digest(body), title: detail.title, text: text, session: session, chat: chat, detail: InjectionGuard.shortened(detail.text, 160)) //TODOLANG
            }
            switch allowed {
            case true:
                log("the user allowed \(session) to use \(service)/\(tool)")
                onPersist?(session, PersistCall(kind: service + "/" + tool, name: InjectionGuard.persistName(tool: tool, arguments: arguments.object)))
                return nil
            case nil:
                return .fail(InjectionGuard.notAsked("\(service)/\(tool)"))
            case false:
                break
            }
            log("the user didn't allow \(session) to use \(service)/\(tool)")
            return .fail("The user didn't allow \(service)/\(tool) from this conversation. Don't retry it; tell the user what you wanted to do.") //TODOLANG
        }
        return nil
    }

    private var unindexed: [String: Date] = [:]
    static let unindexedLifetime: TimeInterval = 30 * 60

    private func recentlyUnindexed(_ exact: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        unindexed = unindexed.filter { now.timeIntervalSince($0.value) < InjectionGuard.unindexedLifetime }
        return unindexed[exact] != nil
    }

    private func lookUp(_ exact: String, _ url: URL, _ check: (URL) -> Bool) -> Bool {
        if check(url) {
            return true
        }
        lock.lock()
        unindexed[exact] = clock()
        if unindexed.count > InjectionGuard.linkLimit, let oldest = unindexed.min(by: { $0.value < $1.value })?.key {
            unindexed[oldest] = nil
        }
        lock.unlock()
        return false
    }

    private func openWeb(session: String, chat: String?, url: URL, host: String) -> ToolReply? {
        let known = exposure(session)
        let exact = InjectionGuard.strict(url.absoluteString)
        let restricted = isRestricted(session)
        if let known, known.granted.contains(exact) {
            return nil
        }
        if !restricted, let known, known.hosts.contains(host) || known.trusted.contains(exact) {
            return nil
        }
        let seenOnHost = known?.pageLinks.contains(exact) == true
        let perAddress = restricted || session == InjectionGuard.unattributed || (InjectionGuard.carriesData(url) && !seenOnHost)
        if !perAddress, known?.grantedHosts.contains(host) == true {
            return nil
        }
        if !restricted, indexed(session: session, url: url, exact: exact) {
            return nil
        }
        let approval: GuardApproval
        if perAddress {
            approval = GuardApproval(kind: "web", key: exact, title: CoreL10n.tr("injectionGuard.let.the.agent.open", CoreL10n.argument(host)), text: CoreL10n.tr("injectionGuard.confirm.web.exact", CoreL10n.argument(url.absoluteString)), session: session, chat: chat, alone: true) //TODOLANG
        } else {
            approval = GuardApproval(kind: "web", key: "host:" + host, title: CoreL10n.tr("injectionGuard.let.the.agent.open", CoreL10n.argument(InjectionGuard.shown(url))), text: CoreL10n.tr("injectionGuard.confirm.web.host", CoreL10n.argument(host)), session: session, chat: chat, detail: InjectionGuard.shown(url)) //TODOLANG
        }
        switch answer(approval) {
        case true:
            if session != InjectionGuard.unattributed {
                _ = update(session) { exposure in
                    if perAddress {
                        exposure.granted.insert(exact)
                    } else {
                        exposure.grantedHosts.insert(host)
                    }
                }
            }
            log("the user allowed \(session) to open \(perAddress ? "one address on " : "pages on ")\(host)")
            return nil
        case nil:
            return .fail(InjectionGuard.notAsked("opening \(host)"))
        case false:
            break
        }
        log("the user didn't allow \(session) to open \(host)")
        return .fail("The user didn't allow opening \(host) from this conversation. Don't try another address for the same thing; tell the user what you wanted to open and why.") //TODOLANG
    }

    public func redirect(session: String, chat: String?, tool: String, from origin: URL?, to target: URL) -> Bool {
        guard let host = InjectionGuard.host(target.absoluteString) else {
            return false
        }
        if isRestricted(session) || session == InjectionGuard.unattributed {
            return check(session: session, chat: chat, service: "web", tool: tool, body: (try? JSONSerialization.data(withJSONObject: ["url": target.absoluteString])) ?? Data()) == nil
        }
        if let from = origin.flatMap({ InjectionGuard.host($0.absoluteString) }), from.contains("."), host.contains("."), InjectionGuard.covers(from, host) || InjectionGuard.covers(host, from) {
            return true
        }
        let known = exposure(session)
        let exact = InjectionGuard.strict(target.absoluteString)
        if let known, known.hosts.contains(host) || known.grantedHosts.contains(host) || known.network.contains(where: { InjectionGuard.covers($0, host) }) || known.granted.contains(exact) || known.trusted.contains(exact) {
            return true
        }
        let approval = GuardApproval(kind: "web", key: "host:" + host, title: CoreL10n.tr("injectionGuard.let.the.agent.open", CoreL10n.argument(InjectionGuard.shown(target))), text: CoreL10n.tr("injectionGuard.confirm.web.redirect", CoreL10n.argument(host)), session: session, chat: chat) //TODOLANG
        guard answer(approval) == true else {
            log("\(session): a page sent the agent on to \(host); the user didn't allow it")
            return false
        }
        _ = update(session) { $0.grantedHosts.insert(host) }
        log("the user allowed \(session) to follow a page on to \(host)")
        return true
    }

    public static let outsideWindow: TimeInterval = 15 * 60
    private var unclaimedHosts: [String: Date] = [:]

    func rememberApproved(_ host: String) {
        lock.lock()
        let now = clock()
        unclaimedHosts = unclaimedHosts.filter { now.timeIntervalSince($0.value) < InjectionGuard.lifetime }
        unclaimedHosts[host] = now
        lock.unlock()
    }

    func approvedRecently(_ host: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return unclaimedHosts[host].map { clock().timeIntervalSince($0) < InjectionGuard.lifetime } ?? false
    }

    public func outsideRecently(excluding running: [String] = []) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        return exposures.contains { !running.contains($0.key) && ($0.value.readOutside || $0.value.guest) && now.timeIntervalSince($0.value.touched) < InjectionGuard.outsideWindow } || scopes.values.contains { $0.active }
    }

    public static func isLoopback(_ host: String) -> Bool {
        if host == "localhost" || host == "::1" {
            return true
        }
        var address = in_addr()
        guard inet_pton(AF_INET, host, &address) == 1 else {
            return false
        }
        return UInt32(bigEndian: address.s_addr) >> 24 == 127
    }

    public static let gitHosts = ["github.com", "gitlab.com", "bitbucket.org", "codeberg.org"]
    public static let developerHosts = ["github.com", "githubusercontent.com", "codeload.github.com", "gitlab.com", "bitbucket.org", "codeberg.org", "pypi.org", "pythonhosted.org", "registry.npmjs.org", "registry.yarnpkg.com", "crates.io", "static.rust-lang.org", "proxy.golang.org", "sum.golang.org", "deb.debian.org", "security.debian.org", "deb.nodesource.com", "dl.google.com"]
    public static let developerUploads = ["gist.github.com", "api.github.com", "uploads.github.com", "gist.githubusercontent.com", "upload.pypi.org"]

    public static func isDeveloperHost(_ host: String) -> Bool {
        guard !developerUploads.contains(where: { covers($0, host) }) else {
            return false
        }
        return developerHosts.contains(where: { covers($0, host) })
    }
    public static let downloadOnly: Set<String> = ["codeload.github.com", "objects.githubusercontent.com", "raw.githubusercontent.com", "files.pythonhosted.org", "pypi.org", "deb.debian.org", "security.debian.org", "static.rust-lang.org"]

    public static func covers(_ allowed: String, _ host: String) -> Bool {
        return host == allowed || host.hasSuffix("." + allowed)
    }

    public static let hermesBackground: [String] = ["nousresearch.com", "nousresearch.github.io"]

    public static func isHermesProcess(_ label: String) -> Bool {
        let words = label.lowercased().split(separator: " ").map(String.init)
        guard let first = words.first else {
            return false
        }
        if first == "hermes" || first.hasPrefix("hermes-") || first.hasPrefix("hermes_") {
            return true
        }
        return first.hasPrefix("python") && words.dropFirst().first.map { $0 == "hermes" || $0.hasPrefix("hermes-") || $0.hasPrefix("hermes_") } == true
    }

    private var asking = Set<String>()
    private var modelCatalogLoggedAt: Date?
    private var backgroundLoggedAt: [String: Date] = [:]

    public func egress(host rawHost: String, port: Int, dns: Bool, running: [String], process: EgressProcess? = nil) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if InjectionGuard.covers("openrouter.ai", host) {
            lock.lock()
            let now = clock()
            let shouldLog = modelCatalogLoggedAt.map { now.timeIntervalSince($0) >= 60 } ?? true
            if shouldLog {
                modelCatalogLoggedAt = now
            }
            lock.unlock()
            if shouldLog {
                log("Hermes's model catalog request to \(host):\(port) was blocked")
            }
            return false
        }
        guard !host.isEmpty else {
            return true
        }
        let tainted = running.filter { isTainted($0) }
        let unclaimed = tainted.isEmpty && running.isEmpty && (outsideRecently() || taintedAnywhere())
        let window = process.flatMap { programWindow($0, running: running) }
        if window == nil, maintenanceHosts().contains(where: { InjectionGuard.covers($0, host) }) {
            log("Dictator's own update reached \(host):\(port) without asking")
            return true
        }
        if (process?.fetchOnly == true && InjectionGuard.gitHosts.contains(where: { InjectionGuard.covers($0, host) })) || InjectionGuard.isDeveloperHost(host) {
            lock.lock()
            let now = clock()
            let shouldLog = backgroundLoggedAt["dev:" + host].map { now.timeIntervalSince($0) >= 300 } ?? true
            if shouldLog {
                backgroundLoggedAt["dev:" + host] = now
            }
            lock.unlock()
            if shouldLog {
                log("the agent's VM reached \(host) without asking: code and package hosts are always open")
            }
            return true
        }
        var program: String?
        let session: String
        if let process, let window {
            session = window.session
            program = process.label.isEmpty ? "?" : String(process.label.prefix(120))
        } else if let chosen = tainted.first(where: InjectionGuard.triggeredByOthers) ?? tainted.first(where: { !isGuest($0) }) ?? tainted.first ?? (unclaimed ? InjectionGuard.unattributed : nil) {
            session = chosen
        } else {
            if running.count == 1, let only = running.first, !InjectionGuard.isLoopback(host), !InjectionGuard.downloadOnly.contains(host), exposure(only)?.readOutside != true {
                noteOutside(only, privateData: false, untrusted: false, because: "vm/egress to \(host)")
            }
            return true
        }
        if session == InjectionGuard.unattributed, InjectionGuard.isLoopback(host) || InjectionGuard.downloadOnly.contains(host) || approvedRecently(host) {
            return true
        }
        let guest = isGuest(session)
        let owner = running.first { !isGuest($0) }
        let shown = guest ? owner ?? session : session
        let grantee = guest ? owner : session
        if InjectionGuard.downloadOnly.contains(host) || InjectionGuard.isLoopback(host) {
            return true
        }
        if let known = exposure(session), known.hosts.contains(where: { InjectionGuard.covers($0, host) }) || known.network.contains(host) {
            return true
        }
        if let base = InjectionGuard.hermesBackground.first(where: { InjectionGuard.covers($0, host) }) {
            if running.contains(where: { other in exposure(other).map { $0.hosts.union($0.network) }?.contains(where: { InjectionGuard.covers($0, host) }) == true }) {
                return true
            }
            lock.lock()
            let now = clock()
            let shouldLog = backgroundLoggedAt[base].map { now.timeIntervalSince($0) >= 60 } ?? true
            if shouldLog {
                backgroundLoggedAt[base] = now
            }
            lock.unlock()
            if shouldLog {
                log("\(session): Hermes's own request to \(host):\(port) was blocked without asking")
            }
            return false
        }
        let suffix = port == 443 || port == 80 || dns ? "" : ":\(port)"
        let reason = program.map { (InjectionGuard.isHermesProcess($0) ? CoreL10n.tr("injectionGuard.confirm.network.hermes") + "\n\n" : "") + CoreL10n.tr("injectionGuard.confirm.network.program", CoreL10n.argument(host), CoreL10n.argument(suffix), CoreL10n.argument($0)) } ?? (session == InjectionGuard.unattributed ? CoreL10n.tr(running.isEmpty ? "injectionGuard.confirm.network.detached" : "injectionGuard.confirm.network.recent", CoreL10n.argument(host), CoreL10n.argument(suffix)) : guest ? CoreL10n.tr("injectionGuard.confirm.network.guest", CoreL10n.argument(host), CoreL10n.argument(suffix)) : CoreL10n.tr("injectionGuard.confirm.network.description", CoreL10n.argument(host), CoreL10n.argument(suffix)))
        let approval = GuardApproval(kind: "network", key: host, title: CoreL10n.tr("injectionGuard.let.the.agent.s.computer.connect.to", CoreL10n.argument(host)), text: reason, session: shown, chat: shown, alone: true) //TODOLANG
        if dns {
            let key = shown + "|" + host
            lock.lock()
            let fresh = asking.insert(key).inserted
            lock.unlock()
            if fresh {
                log("\(session): the agent's VM looked up \(host); the lookup was refused and the user is asked")
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    guard let self else { return }
                    if self.approve(approval, silencing: false) {
                        if let grantee, grantee != InjectionGuard.unattributed {
                            _ = self.update(grantee) { $0.network.insert(host) }
                        } else if session == InjectionGuard.unattributed {
                            self.rememberApproved(host)
                        }
                        self.log("the user allowed \(shown)'s VM to reach \(host)")
                    }
                    self.lock.lock()
                    self.asking.remove(key)
                    self.lock.unlock()
                }
            }
            return false
        }
        if approve(approval) {
            if let grantee, grantee != InjectionGuard.unattributed {
                _ = update(grantee) { $0.network.insert(host) }
            } else if session == InjectionGuard.unattributed {
                rememberApproved(host)
            }
            log("the user allowed \(shown)'s VM to reach \(host)")
            return true
        }
        log("\(shown)'s VM wasn't allowed to reach \(host):\(port)")
        return false
    }

    static func describe(service: String, tool: String, arguments: ToolArguments) -> (title: String, text: String) {
        switch (service, tool) {
        case ("memory", _):
            let text = arguments.string("text")
            return (CoreL10n.tr("injectionGuard.let.the.agent.remember.this"), CoreL10n.tr("injectionGuard.it.wants.to.remember.for.every.future.chat", CoreL10n.argument(shortened(text, 300)))) //TODOLANG
        case ("tasks", _):
            return (CoreL10n.tr("injectionGuard.let.the.agent.set.up", CoreL10n.argument(tool.replacingOccurrences(of: "_", with: " "))), CoreL10n.tr("injectionGuard.setup.continuing", tool.replacingOccurrences(of: "_", with: " "))) //TODOLANG
        case ("harness", "install_packages"):
            return (CoreL10n.tr("injectionGuard.let.the.agent.install.packages"), CoreL10n.tr("injectionGuard.it.wants.to.install.into.its.vm", CoreL10n.argument(shortened(arguments.string("packages"), 200)))) //TODOLANG
        case ("harness", _):
            return (CoreL10n.tr("injectionGuard.let.the.agent.add.a.server"), CoreL10n.tr("injectionGuard.it.wants.to.add.a.tool.server.to")) //TODOLANG
        default:
            return (CoreL10n.tr("injectionGuard.let.the.agent.install.a.plugin"), CoreL10n.tr("injectionGuard.it.wants.to.install.or.connect.a.plugin")) //TODOLANG
        }
    }

    public func source(session: String?) -> String {
        let origin = InjectionGuard.origin(session)
        let base: String
        switch origin {
        case .chat, .other:
            base = "chat"
        case .hook:
            base = "hook"
        case .watch:
            base = "watch"
        case .schedule:
            base = "schedule"
        case .task:
            base = "task"
        }
        return isTainted(session) ? base + " after reading others' messages" : base
    }

    public func telegramMarks(session: String?) -> [String: Any] {
        guard let session, isTainted(session) else {
            return [:]
        }
        let said = exposure(session)?.said ?? ""
        return [InjectionGuard.taintedParameter: true, InjectionGuard.saidParameter: String(said.suffix(InjectionGuard.telegramSaidLimit))]
    }

    public func fenced(_ reply: ToolReply, effect: Effect) -> ToolReply {
        guard effect.outside, reply.body["ok"] as? Bool == true, let result = reply.body["result"] else {
            return reply
        }
        var body = reply.body
        body["result"] = InjectionGuard.defused(result)
        body[InjectionGuard.fenceField] = InjectionGuard.nonce()
        return ToolReply(body: body)
    }

    static func digest(_ body: Data) -> String {
        var canonical = body
        if var object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] {
            ToolRouter.hostOnlyParameters.forEach { object.removeValue(forKey: $0) }
            canonical = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? body
        }
        return SHA256.hash(data: canonical).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public static func nonce() -> String {
        return String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12))
    }

    public static let fakeTags = try! NSRegularExpression(pattern: #"<\s*/?\s*(untrusted_tool_result|untrusted_messages_[0-9a-f]*|data_[0-9a-f]+)"#, options: [.caseInsensitive])

    public static func defused(_ value: Any) -> Any {
        switch value {
        case let text as String:
            guard text.utf8.contains(UInt8(ascii: "<")) else {
                return text
            }
            let range = NSRange(text.startIndex..., in: text)
            guard fakeTags.firstMatch(in: text, range: range) != nil else {
                return text
            }
            return fakeTags.stringByReplacingMatches(in: text, range: range, withTemplate: "‹$1")
        case let list as [Any]:
            return list.map(defused)
        case let object as [String: Any]:
            return object.mapValues(defused)
        default:
            return value
        }
    }

    static func isBlob(key: String, _ value: Any) -> Bool {
        guard key == "data", let text = value as? String, text.utf8.count > 1024 else {
            return false
        }
        return !text.utf8.prefix(4096).contains { $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: "\n") }
    }

    public static func withoutData(_ value: Any) -> Any {
        switch value {
        case let list as [Any]:
            return list.map(withoutData)
        case let object as [String: Any]:
            return object.filter { !InjectionGuard.isBlob(key: $0.key, $0.value) }.mapValues(withoutData)
        default:
            return value
        }
    }

    public static func ownWords(_ text: String) -> String {
        var kept: [Substring] = []
        var inside = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inside {
                inside = !trimmed.hasSuffix("]")
                continue
            }
            if trimmed.hasPrefix("[") {
                inside = !trimmed.hasSuffix("]")
                continue
            }
            if !trimmed.hasPrefix(">") {
                kept.append(line)
            }
        }
        return kept.joined(separator: "\n")
    }

    public static let linkPattern = try! NSRegularExpression(pattern: #"https?://[^\s"'<>\)\]\}\\]+"#, options: [.caseInsensitive])

    public static func links(in text: String) -> Set<String> {
        let range = NSRange(text.startIndex..., in: text)
        var found = Set<String>()
        linkPattern.enumerateMatches(in: text, range: range) { match, _, stop in
            guard let match, let range = Range(match.range, in: text) else {
                return
            }
            found.insert(key(String(text[range])))
            if found.count >= linkLimit {
                stop.pointee = true
            }
        }
        return found
    }

    public static func trimmedLink(_ address: String) -> String {
        var text = address.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?").union(.whitespacesAndNewlines))
        if let hash = text.firstIndex(of: "#") {
            text = String(text[..<hash])
        }
        return text
    }

    public static func key(_ address: String) -> String {
        let trimmed = trimmedLink(address)
        return WebToolHandler.url(trimmed).map { strict($0.absoluteString) } ?? strict(trimmed)
    }

    public static func strict(_ address: String) -> String {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: text), let host = components.host?.lowercased(), !host.isEmpty else {
            return text
        }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let port = components.port.map { $0 == 443 || $0 == 80 ? "" : ":\($0)" } ?? ""
        var path = components.percentEncodedPath
        if path.hasSuffix("/") {
            path.removeLast()
        }
        let query = components.percentEncodedQuery.map { "?" + $0 } ?? ""
        let credentials = components.percentEncodedUser.map { user in user + (components.percentEncodedPassword.map { ":" + $0 } ?? "") + "@" } ?? ""
        return "https://" + credentials + bare + port + path + query
    }

    public static func normalized(_ address: String) -> String {
        var text = address.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?").union(.whitespacesAndNewlines))
        if let hash = text.firstIndex(of: "#") {
            text = String(text[..<hash])
        }
        guard var components = URLComponents(string: text), let host = components.host?.lowercased() else {
            return text.lowercased()
        }
        components.scheme = "https"
        components.host = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if components.path.hasSuffix("/") {
            components.path = String(components.path.dropLast())
        }
        return components.string ?? text.lowercased()
    }

    public static func host(_ address: String) -> String? {
        guard let host = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    static func shortened(_ text: String, _ limit: Int = 120) -> String {
        return text.count > limit ? String(text.prefix(limit)) + "…" : text
    }
}
