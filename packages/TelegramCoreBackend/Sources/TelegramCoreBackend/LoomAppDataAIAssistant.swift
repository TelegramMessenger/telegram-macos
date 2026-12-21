import DocumentXPC
import Foundation
import LocalAgent
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

public enum LoomAppDataAIAssistant {
    public static func appendShortcut(_ script: String, _ step: String) -> Value {
        .string(AIShortcutEditing.append(step, to: script))
    }

    static func errorValue(_ error: LocalAgentError) -> Value {
        switch error {
        case .unavailable: return .record(["kind": .string("unavailable")])
        case .stopped: return .record(["kind": .string("stopped")])
        case let .transport(m): return .record(["kind": .string("transport"), "message": .string(m)])
        case let .agent(m): return .record(["kind": .string("agent"), "message": .string(m)])
        }
    }

    static func taskReply(revision: Value, detail: LocalAgentTaskDetail?, error: LocalAgentError? = nil, now: Int) -> Value {
        let ts: (Date) -> Value = { .int(Int($0.timeIntervalSince1970)) }
        let taskVal: (LocalAgentTask) -> Value = { .record(["id": .int($0.id), "title": .string($0.title), "status": .string($0.status.rawValue), "seconds": .int($0.seconds), "chat": .string($0.chat), "result": $0.result.map(Value.string) ?? .null]) }
        return .record([
            "revision": revision,
            "detail": detail.map { d in .record(["task": taskVal(d.task), "prompt": .string(d.prompt), "started": ts(d.started), "ended": d.ended.map(ts) ?? .null, "now": .int(now), "attempts": .int(d.attempts), "transcript": .list(d.transcript.map { .record(["kind": .string($0.kind.rawValue), "emoji": .string($0.emoji), "title": .string($0.title), "text": .string($0.text), "started": ts($0.started), "ended": $0.ended.map(ts) ?? .null, "seconds": $0.seconds.map(Value.int) ?? .null]) })]) } ?? .null,
            "error": error.map(errorValue) ?? .null,
        ])
    }

    static func literalMarkdown(_ text: String) -> Value { markdownValue(String(decoding: text.utf16.prefix(DocumentTextPolicy.maximumTextUnits), as: UTF16.self)) }
    static func parseMarkdown(_ text: String, completion: @escaping (Value?) -> Void) -> DocumentCancellation? {
        guard !text.isEmpty, text.utf8.count <= DocumentTextPolicy.maximumInputBytes else { return nil }
        return DocumentClient.fast.importInlineMarkdown(data: Data(text.utf8)) { completion($0.map { markdownValue(AIAssistantMarkdown.filteredDisplay($0)) }) }
    }
    private static func markdownValue(_ text: String, spans: Value = .null) -> Value { .record(["text": .string(text), "spans": spans]) }
    private static func markdownValue(_ markdown: DocumentInlineMarkdown) -> Value {
        guard !markdown.entities.isEmpty else { return markdownValue(markdown.text) }
        let text = markdown.text as NSString; var spans: [Value] = [], offset = 0
        for entity in markdown.entities {
            let start = entity.range.lowerBound
            if start > offset { spans.append(.string(text.substring(with: NSRange(location: offset, length: start - offset)))) }
            var span: [String: Value] = ["text": .string(text.substring(with: NSRange(location: start, length: entity.range.count)))]
            switch entity.type {
            case .Bold: span["weight"] = .string("bold"); case .Italic: span["italic"] = .bool(true)
            case .Code, .Pre: span["mono"] = .bool(true); case .Strikethrough: span["strike"] = .bool(true)
            case let .TextUrl(url): span["link"] = .string(url); case .Spoiler, .BlockQuote: break
            }
            spans.append(.record(span)); offset = entity.range.upperBound
            if spans.count > LoomSpans.maxSpans { return markdownValue(markdown.text) }
        }
        if offset < text.length { spans.append(.string(text.substring(from: offset))) }
        return markdownValue(markdown.text, spans: spans.count <= LoomSpans.maxSpans ? .list(spans) : .null)
    }

    static func connectionKind(_ c: AIAssistantConnection) -> String { switch c { case .notRunning: return "notRunning"; case .unreachable: return "unreachable"; case .connected: return "connected" } }
    static func connectionFields(_ s: LocalAgentStatus) -> [String: Value] { ["phase": .string(s.phase.rawValue), "ready": .bool(s.ready), "paired": .bool(s.paired), "hasKey": .bool(s.hasKey), "signInEnded": .bool(s.signInEnded)] }
    static func avatarFrom(_ v: Value) -> LocalAgentAvatar? { guard case let .record(f) = v, let e = f["emoji"]?.asString, !e.isEmpty else { return nil }; return LocalAgentAvatar(emoji: e, palette: f["palette"]?.asInt ?? 0, shape: f["shape"]?.asInt ?? 0) }
    static func avatarValue(_ a: LocalAgentAvatar) -> Value { .record(["emoji": .string(a.emoji), "palette": .int(a.palette), "shape": .int(a.shape)]) }
    static func agentValue(_ a: LocalAgentCustomAgent) -> Value {
        var f: [String: Value] = ["id": .int(a.id), "name": .string(a.name), "instructions": .string(a.instructions), "speed": .string(a.speed), "avatar": avatarValue(a.avatar), "role": .string(a.role), "routines": .int(a.routines)]
        if let created = a.created { f["created"] = .double(created.timeIntervalSince1970) }
        return .record(f)
    }
    static func agentFrom(_ v: Value) -> LocalAgentCustomAgent? {
        guard case let .record(f) = v, let id = f["id"]?.asInt, let name = f["name"]?.asString else { return nil }
        return LocalAgentCustomAgent(id: id, name: name, instructions: f["instructions"]?.asString ?? "", speed: f["speed"]?.asString ?? "auto", created: f["created"]?.asDouble.map { Date(timeIntervalSince1970: $0) }, avatar: f["avatar"].flatMap(avatarFrom), role: f["role"]?.asString ?? "", routines: f["routines"]?.asInt ?? 0)
    }
    static func chatIds(_ v: Value) -> [Int64]? { v.asList?.compactMap { if case let .record(f) = $0 { return f["id"]?.asInt.map(Int64.init) }; return $0.asInt.map(Int64.init) } }
    static func routineValue(_ r: LocalAgentRoutine) -> Value {
        switch r {
        case let .automation(a): return .record(["kind": .string(a.kind.rawValue), "id": .int(a.id), "title": .string(a.title), "instructions": .string(a.instructions), "everyMinutes": .int(a.everyMinutes), "paused": .bool(a.paused), "nextRun": a.nextRun.map { .double($0.timeIntervalSince1970) } ?? .null, "lastResult": a.lastResult.map(Value.string) ?? .null, "chatKey": .string(a.chatKey), "agent": a.agent.map(Value.int) ?? .null])
        case let .hook(h): return .record(["kind": .string("hook"), "id": .int(h.id), "event": .string(h.event), "title": .string(h.title), "instructions": .string(h.instructions), "chats": h.chats.map { .list($0.map { .int(Int($0)) }) } ?? .null, "paused": .bool(h.paused), "runs": .int(h.runs), "agent": h.agent.map(Value.int) ?? .null, "lastRun": h.lastRun.map { .double($0.timeIntervalSince1970) } ?? .null])
        }
    }
    static func routineFrom(_ v: Value) -> LocalAgentRoutine? {
        guard case let .record(f) = v, let id = f["id"]?.asInt, let kind = f["kind"]?.asString else { return nil }
        let agent = f["agent"]?.asInt, date: (String) -> Date? = { f[$0]?.asDouble.map { Date(timeIntervalSince1970: $0) } }
        if kind == "hook" { return .hook(LocalAgentHook(id: id, event: f["event"]?.asString ?? "", title: f["title"]?.asString ?? "", instructions: f["instructions"]?.asString ?? "", chats: chatIds(f["chats"] ?? .null), paused: f["paused"]?.isTruthy ?? false, runs: f["runs"]?.asInt ?? 0, agent: agent, lastRun: date("lastRun"))) }
        if let k = LocalAgentAutomation.Kind(rawValue: kind) { return .automation(LocalAgentAutomation(id: id, kind: k, title: f["title"]?.asString ?? "", instructions: f["instructions"]?.asString ?? "", everyMinutes: f["everyMinutes"]?.asInt ?? 0, paused: f["paused"]?.isTruthy ?? false, nextRun: date("nextRun"), lastResult: f["lastResult"]?.asString, chatKey: f["chatKey"]?.asString ?? "", agent: agent)) }
        return nil
    }
}

private let aiAccessChangedNotification = Notification.Name("AIAgentAccessLoomChanged")
private final class LoomAIRequestBox { let disposable = MetaDisposable(); deinit { disposable.dispose() } }
private final class LoomAIDictatorState { var prepared = false }
private final class LoomAITaskState { let stopRequest = MetaDisposable(); var completed: [String: Value] = [:]; var subscription = UUID(); deinit { stopRequest.dispose() } }

private final class LoomAIConnectSession {
    private let service = AIAssistantService.shared, request = MetaDisposable()
    private var accepted = false, ended = false
    func observe(isPresented: @escaping () -> Bool, update: @escaping (Value) -> Void) -> () -> Void {
        let s = (service.connection |> map { $0.status?.paired == true } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] paired in
            DispatchQueue.main.async { [weak self] in guard let self, !self.ended, isPresented() else { return }; self.accepted = self.accepted || paired; update(.bool(paired)) }
        })
        return { [weak self] in s.dispose(); self?.end() }
    }
    func accept(_ call: LoomCall, isPresented: Bool) {
        guard !ended, isPresented else { call.fail(.string("cancelled")); return }
        call.waiveTimeout()
        let p = (service.pair() |> deliverOnMainQueue).start(next: { [weak self] _ in self?.accepted = true; call.reply(.string("paired")) }, error: { call.fail(LoomAppDataAIAssistant.errorValue($0)) })
        call.onCancel { p.dispose() }; request.set(ActionDisposable { p.dispose(); call.fail(.string("cancelled")) })
    }
    func end() {
        guard !ended else { return }; ended = true; request.dispose()
        if !accepted && service.currentConnection.status?.paired != true { _ = service.declinePairing().start() }
    }
}

private final class LoomAISettingsState {
    private static let finishSoundKey = "ai_assistant_finish_sound"
    private static var lastSoundPlayed: Date?
    private let service = AIAssistantService.shared, disposables = DisposableSet()
    private var connection: AIAssistantConnection, enabled: Bool, providers = AIAssistantService.fallbackProviders
    private var learnUsageOverride: Bool?, deepMemoryOverride: Bool?, savedProvider: String?
    private var subscribers: [Int: (Value) -> Void] = [:], nextId = 0, started = false

    init() { connection = service.currentConnection; enabled = service.isEnabled }
    deinit { disposables.dispose() }
    private static var finishSoundEnabled: Bool {
        get { UserDefaults.standard.object(forKey: finishSoundKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: finishSoundKey) }
    }
    private static func playFinishSound() {
        guard finishSoundEnabled else { return }; let now = Date()
        if let last = lastSoundPlayed, now.timeIntervalSince(last) < 1.5 { return }
        lastSoundPlayed = now; if let sound = Platform.current.sounds.sound(named: "Glass") { sound.volume = 0.35; sound.play() }
    }
    func observe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextId; nextId += 1; subscribers[id] = update; update(value); start()
        return { [weak self] in self?.subscribers[id] = nil }
    }
    private func start() {
        guard !started else { return }; started = true
        disposables.add(combineLatest(queue: .mainQueue(), service.connection, service.enabled).start(next: { [weak self] c, e in
            guard let self else { return }
            self.connection = c; self.enabled = e; self.savedProvider = nil
            if let s = c.status { if self.learnUsageOverride == s.learnUsage { self.learnUsageOverride = nil }; if self.deepMemoryOverride == s.deepMemory { self.deepMemoryOverride = nil } }
            self.publish()
        }))
        disposables.add((service.providers() |> deliverOnMainQueue).start(next: { [weak self] p in guard let self, !p.isEmpty else { return }; self.providers = p; self.publish() }))
    }
    private var value: Value {
        let status = connection.status.map { s -> Value in
            let upd = s.appUpdate.map { Value.record(["version": .string($0.version), "build": .int($0.build), "state": .string($0.state)]) }
            return .record(LoomAppDataAIAssistant.connectionFields(s).merging(["detail": .string(s.detail), "pairingRequested": .bool(s.pairingRequested), "provider": .string(s.provider), "providerTitle": .string(s.providerTitle), "model": .string(s.model), "voice": .bool(s.voice), "learnUsage": .bool(s.learnUsage), "deepMemory": s.deepMemory.map(Value.bool) ?? .null, "appUpdate": upd ?? .null], uniquingKeysWith: { _, v in v }))
        }
        return .record([
            "connection": .string(LoomAppDataAIAssistant.connectionKind(connection)), "status": status ?? .null, "enabled": .bool(enabled),
            "deepMemoryOverride": deepMemoryOverride.map(Value.bool) ?? .null, "learnUsageOverride": learnUsageOverride.map(Value.bool) ?? .null,
            "savedProvider": savedProvider.map(Value.string) ?? .null, "finishSound": .bool(Self.finishSoundEnabled), "lockWithMac": .bool(LocalAgentLockPolicy.locksWithScreen),
            "providers": .list(providers.map { .record(["id": .string($0.id), "title": .string($0.title), "keyPage": .string($0.keyPage), "local": .bool($0.isLocal), "signIn": .bool($0.isSignIn)]) }),
        ])
    }
    private func publish() { let v = value; subscribers.values.forEach { $0(v) } }
    func set(_ key: String, _ on: Bool, event: String, call: LoomCall) {
        switch key {
        case "lockWithMac": LocalAgentLockPolicy.locksWithScreen = on
        case "finishSound": Self.finishSoundEnabled = on; if on { Self.playFinishSound() }
        case "learnUsage": learnUsageOverride = on; updateMemory(learnUsage: on, deep: nil, event: event, call: call)
        case "deepMemory": guard connection.status?.deepMemory != nil else { return }; deepMemoryOverride = on; updateMemory(learnUsage: nil, deep: on, event: event, call: call)
        default: return
        }
        publish()
    }
    private func updateMemory(learnUsage: Bool?, deep: Bool?, event: String, call: LoomCall) {
        disposables.add((service.setMemorySettings(learnUsage: learnUsage, deep: deep) |> deliverOnMainQueue).start(next: { [weak self] r in
            guard let self else { return }
            if learnUsage != nil { self.learnUsageOverride = self.connection.status?.learnUsage == r.learnUsage ? nil : r.learnUsage }
            if deep != nil { self.deepMemoryOverride = self.connection.status?.deepMemory == r.deep ? nil : r.deep }
            self.publish()
        }, error: { [weak self] e in
            guard let self else { return }; self.learnUsageOverride = nil; self.deepMemoryOverride = nil; self.publish()
            if !event.isEmpty { call.send(event, [LoomAppDataAIAssistant.errorValue(e)]) }
        }))
    }
    func saveCredentials(provider: String, key: String, event: String, call: LoomCall) {
        disposables.add((service.updateCredentials(provider: provider, apiKey: key) |> deliverOnMainQueue).start(error: { call.send(event, [LoomAppDataAIAssistant.errorValue($0)]) }, completed: { [weak self] in self?.savedProvider = provider; self?.publish(); call.send(event, [.null]) }))
    }
    func disconnect() { disposables.add(service.disconnect().start()) }
}

extension LoomAppDataAccountBackend {
    private func aiScreenObject<T: AnyObject>(_ key: String, call: LoomCall, make: () -> T) -> T { (hooks.screenHostObject(key, call, make) as? T) ?? make() }
    private static func aiChangeAccess(_ key: String, _ f: (inout AIAgentAccess) -> Void) {
        var access = AIAgentAccessStore.shared.access(for: key); f(&access); AIAgentAccessStore.shared.set(access, for: key)
        NotificationCenter.default.post(name: aiAccessChangedNotification, object: nil)
    }
    private static func aiAccessFields(for key: String) -> [String: Value] {
        let a = AIAgentAccessStore.shared.access(for: key); return ["level": .string(a.level.rawValue), "folders": .list(a.folders.map { .int(Int($0)) })]
    }
    private static func aiAccessListValue(_ agents: [LocalAgentCustomAgent]) -> Value {
        let gk = AIAgentAccess.key(agent: nil); var g = aiAccessFields(for: gk); g["key"] = .string(gk)
        return .record(["general": .record(g), "agents": .list(agents.map { a in let k = AIAgentAccess.key(agent: a.id), ac = AIAgentAccessStore.shared.access(for: k); return .record(["id": .int(a.id), "key": .string(k), "name": .string(a.name), "level": .string(ac.level.rawValue), "folderCount": .int(ac.folders.count)]) })])
    }
    private static func aiSaveRoutine(_ r: LocalAgentRoutine, title: String, instructions: String, everyMinutes: Int, nextRun: Double, chats: Value) -> Signal<LocalAgentRoutine, LocalAgentError> {
        switch r {
        case let .automation(a):
            let every = everyMinutes != a.everyMinutes ? everyMinutes : nil
            let at = nextRun > 0 && abs(nextRun - (a.nextRun?.timeIntervalSince1970 ?? 0)) >= 0.001 ? Date(timeIntervalSince1970: nextRun) : nil
            return AIAssistantService.shared.perform { $0.updateAutomation(id: a.id, title: title != a.title ? title : nil, instructions: instructions != a.instructions ? instructions : nil, everyMinutes: every, at: at).map { .automation($0) } }
        case let .hook(h):
            let ids = LoomAppDataAIAssistant.chatIds(chats)
            return AIAssistantService.shared.perform { $0.updateHook(id: h.id, title: title != h.title ? title : nil, instructions: instructions != h.instructions ? instructions : nil, chats: ids != h.chats ? .some(ids) : nil).map { .hook($0) } }
        }
    }
    private static func aiShortcutLibraryValue(saved: [AIShortcut], starters: [AIShortcut], pinned: Set<String>, hasContents: Bool, hasChat: Bool) -> Value {
        func row(_ s: AIShortcut) -> Value {
            let steps = try? AIShortcutScript.parse(s.script).get()
            return .record(["id": .string(s.id), "title": .string(s.title), "icon": .string(s.icon), "steps": steps.map { .list($0.map { .string($0.step.keyword) }) } ?? .null, "needsChat": .bool(AIShortcutScript.needsChat(s.script))])
        }
        return .record(["saved": .list(saved.map(row)), "starters": .list(starters.map(row)), "pinned": .record(Dictionary(uniqueKeysWithValues: pinned.map { ($0, .bool(true)) })), "hasContents": .bool(hasContents), "hasChat": .bool(hasChat)])
    }
    private static func dictatorTaskValue(_ t: DictatorTask) -> Value {
        switch t {
        case .idle: return .record(["kind": .string("idle")]); case .checking: return .record(["kind": .string("checking")])
        case let .downloading(p): return .record(["kind": .string("downloading"), "progress": .int(p)])
        case .installing: return .record(["kind": .string("installing")]); case .quitting: return .record(["kind": .string("quitting")]); case .removing: return .record(["kind": .string("removing")])
        }
    }
    private static func dictatorNoticeValue(_ n: DictatorNotice?) -> Value {
        switch n {
        case .none: return .null; case .upToDate: return .record(["kind": .string("upToDate")]); case .local: return .record(["kind": .string("local")]); case .uninstalled: return .record(["kind": .string("uninstalled")])
        case let .installed(t): return .record(["kind": .string("installed"), "title": .string(t)]); case let .updated(t): return .record(["kind": .string("updated"), "title": .string(t)])
        case let .failed(t): return .record(["kind": .string("failed"), "title": .string(t)])
        case let .available(r): return .record(["kind": .string("available"), "version": .string(r.version), "build": .int(r.build), "sizeText": r.length > 0 ? .string(ByteCountFormatter.string(fromByteCount: r.length, countStyle: .file)) : .null])
        }
    }

    func aiAssistantObserve(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> (() -> Void)? {
        switch requestRead.fields {
        case .aiAutomationMarkdown(let inputText):
            let text = inputText ?? ""; emit(LoomAppDataAIAssistant.literalMarkdown(text))
            guard let req = LoomAppDataAIAssistant.parseMarkdown(text, completion: { if let v = $0 { emit(v) } }) else { return {} }
            return { req.cancel() }
        case .aiAccessList:
            var agents: [LocalAgentCustomAgent] = []; let publish = { emit(Self.aiAccessListValue(agents)) }; publish()
            let obs = NotificationCenter.default.addObserver(forName: aiAccessChangedNotification, object: nil, queue: .main) { _ in publish() }
            let d = (AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: { agents = $0; publish() })
            return { d.dispose(); NotificationCenter.default.removeObserver(obs) }
        case .aiAccessGet(let inputKey):
            let key = inputKey, publish = { emit(.record(Self.aiAccessFields(for: key))) }; publish()
            let obs = NotificationCenter.default.addObserver(forName: aiAccessChangedNotification, object: nil, queue: .main) { _ in publish() }
            return { NotificationCenter.default.removeObserver(obs) }
        case .aiGroupAgents(let inputRevision):
            guard let rev = inputRevision else { return {} }
            return (AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: {
                emit(.record(["revision": .int(rev), "items": .list($0.map { .record(["id": .int($0.id), "name": .string($0.name)]) }), "error": .null]))
            }, error: { emit(.record(["revision": .int(rev), "items": .null, "error": LoomAppDataAIAssistant.errorValue($0)])) }).dispose
        case .aiPairingStatus:
            let isPresented = hooks.isModalPresented
            return aiScreenObject("ai.connect", call: call) { LoomAIConnectSession() }.observe(isPresented: { isPresented(call) }, update: emit)
        case .shortcutLibraryItems:
            guard let sc = hooks.aiUI?.shortcuts(call) else { return {} }
            let store = sc.store
            return (sc.changes |> deliverOnMainQueue).start(next: { _ in emit(Self.aiShortcutLibraryValue(saved: store.shortcuts, starters: store.starters, pinned: Set(store.pinned.map(\.id)), hasContents: sc.hasContents(), hasChat: sc.hasChat())) }).dispose
        case .dictatorStatus:
            let st = aiScreenObject("ai.dictator", call: call) { LoomAIDictatorState() }, installer = DictatorInstaller.shared, service = AIAssistantService.shared, dataFolder = LocalAgentPermissions.defaultURL.deletingLastPathComponent()
            if !st.prepared { st.prepared = true; installer.refresh(); if case .available = installer.value.notice {} else if installer.value.task == .idle { installer.clearNotice() } }
            return (combineLatest(installer.state, service.enabled, service.connection) |> deliverOnMainQueue).start(next: { s, enabled, c in
                var conn = c.status.map(LoomAppDataAIAssistant.connectionFields) ?? [:]; conn["kind"] = .string(LoomAppDataAIAssistant.connectionKind(c))
                emit(.record(["app": s.app.map { .record(["path": .string($0.url.path), "version": .string($0.version), "build": .int($0.build), "running": .bool($0.running)]) } ?? .null, "task": Self.dictatorTaskValue(s.task), "notice": Self.dictatorNoticeValue(s.notice), "connection": .record(conn), "enabled": .bool(enabled), "managesApp": .bool(DictatorInstaller.managesApp), "dataPath": .string(dataFolder.path), "homePath": .string(FileManager.default.homeDirectoryForCurrentUser.path)]))
            }).dispose
        case .aiTaskDetail(let inputRevision):
            guard case let .record(initial)? = hooks.screenState("initialTask", call), let id = initial["id"]?.asInt else { return {} }
            let rev = inputRevision, account = engine.account.peerId.toInt64()
            return (AIAssistantService.shared.perform(account: account) { $0.taskDetail(id: id) } |> deliverOnMainQueue).start(next: { emit(LoomAppDataAIAssistant.taskReply(revision: rev, detail: $0, now: Int(Date().timeIntervalSince1970))) }, error: { emit(LoomAppDataAIAssistant.taskReply(revision: rev, detail: nil, error: $0, now: 0)) }).dispose
        case .aiTaskMarkdown(let inputTexts):
            let state = aiScreenObject("ai.task", call: call) { LoomAITaskState() }, inputs = inputTexts
            let positions = Dictionary(grouping: inputs.indices.filter { !inputs[$0].isEmpty }) { inputs[$0] }
            state.completed = state.completed.filter { positions[$0.key] != nil }
            var values = inputs.map { state.completed[$0] ?? LoomAppDataAIAssistant.literalMarkdown($0) }, requests: [DocumentCancellation] = []
            let sub = UUID(); state.subscription = sub
            for (text, indices) in positions where state.completed[text] == nil {
                let placeholder = values[indices[0]]
                if let req = LoomAppDataAIAssistant.parseMarkdown(text, completion: { [weak state] r in
                    DispatchQueue.main.async { [weak state] in
                        guard let state, state.subscription == sub else { return }
                        let value = r ?? placeholder; state.completed[text] = value
                        if value != placeholder { for i in indices { values[i] = value }; emit(.list(values)) }
                    }
                }) { requests.append(req) }
            }
            emit(.list(values))
            return { [weak state] in state?.subscription = UUID(); requests.forEach { $0.cancel() } }
        case .aiSettings: return aiScreenObject("ai.settings", call: call) { LoomAISettingsState() }.observe(emit)
        default: return aiProfileObserve(requestRead, call, emit) ?? aiSidebarObserve(requestRead, call, emit)
        }
    }

    func aiAssistantPerform(_ requestAction: LoomActionRequest, _ call: LoomCall) -> Bool {
        switch requestAction.fields {
        case .aiAccessSetLevel(let inputKey, let inputLevel): if let l = AIAgentAccess.Level(rawValue: inputLevel) { Self.aiChangeAccess(inputKey) { $0.level = l } }
        case .aiAccessSetFolders(let inputKey, let inputFolders): Self.aiChangeAccess(inputKey) { $0.folders = (inputFolders ?? []).compactMap { if case let .record(f) = $0, case let .int(id)? = f["folderId"] { return Int32(id) }; return nil } }
        case .aiSaveAgent(let inputEvent, let id, let inputName, let inputInstructions, let inputAvatar):
            let ev = inputEvent, name = inputName, instr = inputInstructions, av = LoomAppDataAIAssistant.avatarFrom(inputAvatar)
            _ = (AIAssistantService.shared.perform { $0.saveAgent(id: id, name: name, instructions: instr, avatar: av, speed: nil) } |> deliverOnMainQueue).start(next: { call.send(ev, [.string(""), LoomAppDataAIAssistant.agentValue($0)]) }, error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0), .null]) })
        case .aiOpenAgentCreator(let inputEvent): hooks.aiUI?.openAgentCreator(call, (inputEvent ?? ""))
        case .aiCreateGroup(let inputEvent, let inputName, let inputMembers): hooks.aiUI?.createGroup(call, (inputEvent ?? ""), (inputName ?? ""), (inputMembers ?? []).compactMap(\.asInt))
        case .aiPickChat(let inputEvent):
            let ev = inputEvent, engine = self.engine
            hooks.aiUI?.pickChat(call) { pid in
                _ = (engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: pid)) |> deliverOnMainQueue).start(next: { p in call.send(ev, [.record(["id": .int(Int(pid.toInt64())), "title": .string(p.map { LoomTelegramReadHooks.current.peerDisplayTitle($0._asPeer()) } ?? "")])]) })
            }
        case .aiSaveRoutine(let inputEvent, let inputRoutine, let inputTitle, let inputInstructions, let inputEveryMinutes, let inputNextRun, let inputChats):
            guard let r = LoomAppDataAIAssistant.routineFrom(inputRoutine) else { return true }; let ev = inputEvent
            _ = (Self.aiSaveRoutine(r, title: inputTitle, instructions: inputInstructions, everyMinutes: inputEveryMinutes, nextRun: inputNextRun, chats: inputChats) |> deliverOnMainQueue).start(next: { call.send(ev, [.string(""), LoomAppDataAIAssistant.routineValue($0)]) }, error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0), .null]) })
        case .aiOpenHarness(let inputConnect): hooks.aiUI?.openHarness(inputConnect)
        case .aiDeclinePairing: (hooks.hostObject("ai.connect", call) as? LoomAIConnectSession)?.end()
        case .aiSetAutomationPaused(let inputEvent, let inputId, let inputPaused):
            let id = inputId; let ev = inputEvent, paused = Value.bool(inputPaused), acc = engine.account.peerId.toInt64()
            aiScreenObject("ai.automation.req", call: call) { LoomAIRequestBox() }.disposable.set((AIAssistantService.shared.perform(account: acc) { $0.pauseAutomation(id: id, paused: paused.isTruthy) } |> deliverOnMainQueue).start(error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0), paused]) }, completed: { call.send(ev, [.string(""), paused]) }))
        case .aiDeleteAutomation(let inputEvent, let inputId):
            let id = inputId; let ev = inputEvent, acc = engine.account.peerId.toInt64()
            aiScreenObject("ai.automation.req", call: call) { LoomAIRequestBox() }.disposable.set((AIAssistantService.shared.perform(account: acc) { $0.removeAutomation(id: id) } |> deliverOnMainQueue).start(error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0)]) }, completed: { call.send(ev, [.string("")]) }))
        case .aiWriteShortcut(let inputEvent, let inputDescription, let inputScript):
            let ev = inputEvent, desc = inputDescription, script = inputScript.isEmpty ? nil : inputScript, sigs = LocalAgentActionService.actionSignatures
            let written: Signal<AIShortcut, LocalAgentError> = AIAssistantService.shared.perform { c in AIShortcutEditing.write(desc, current: script, tools: LocalAgentCatalog.tools) { c.shortcut(description: $0, current: $1, actions: sigs) } }
            aiScreenObject("ai.shortcut.write", call: call) { LoomAIRequestBox() }.disposable.set((written |> deliverOnMainQueue).start(next: { g in
                let p = AIShortcutScript.check(g.script, tools: LocalAgentCatalog.tools).map { Value.record(["line": .int($0.line), "message": .string($0.message)]) } ?? .string("")
                call.send(ev, [.string(""), .record(["title": .string(g.title), "icon": .string(g.icon), "script": .string(g.script), "problem": p])])
            }, error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0), .null]) }))
        case .aiSaveShortcut(let inputEvent, let inputOriginal, let inputTitle, let inputIcon, let inputIconFileId, let inputScript, let inputShowInChats):
            guard let sc = hooks.aiUI?.shortcuts(call) else { return true }
            let orig = inputOriginal.data(using: .utf8).flatMap { try? JSONDecoder().decode(AIShortcut.self, from: $0) }
            switch AIShortcutEditing.save(orig, title: inputTitle, icon: inputIcon, iconFileId: (inputIconFileId.map { Value.int(Int($0)) } ?? .null).asInt.map(Int64.init), script: inputScript, in: sc.store, showInChats: inputShowInChats, tools: LocalAgentCatalog.tools) {
            case let .failure(p): call.send(inputEvent, [.record(["line": .int(p.line), "message": .string(p.message)])])
            case .success: sc.changed(); call.send(inputEvent, [.string("")])
            }
        case .aiDeleteShortcut(let inputId): if let sc = hooks.aiUI?.shortcuts(call) { sc.store.delete(inputId); sc.changed() }
        case .aiPickEmoji(let inputEvent, let inputId): let ev = inputEvent; hooks.aiUI?.pickEmoji(call, inputId) { call.send(ev, [.string($0), $1.map { .int(Int($0)) } ?? .null]) }
        case .shortcutLibraryEdit(let inputId, let inputRow):
            guard let sc = hooks.aiUI?.shortcuts(call) else { return true }; let id = inputId, s = id.flatMap { sc.store.shortcut($0) }
            if id == nil || s != nil { sc.edit(s, inputRow, call) }
        case .shortcutLibraryRun(let inputId):
            if let sc = hooks.aiUI?.shortcuts(call), sc.hasContents(), let s = sc.store.shortcut(inputId), !AIShortcutScript.needsChat(s.script) || sc.hasChat() { sc.run(s) }
        case .shortcutLibrarySetPinned(let inputId, let inputPinned):
            if let sc = hooks.aiUI?.shortcuts(call), let s = sc.store.shortcut(inputId) { if inputPinned { sc.store.pin(sc.store.save(s).id) } else { sc.store.unpin(s.id) }; sc.changed() }
        case .shortcutLibraryDuplicate(let inputId, let inputTitle):
            if let sc = hooks.aiUI?.shortcuts(call), let s = sc.store.shortcut(inputId) { var c = AIShortcut(title: inputTitle, icon: s.icon, script: s.script); c.iconFileId = s.iconFileId; c.needsReview = s.needsReview; sc.store.save(c); sc.changed() }
        case .shortcutLibraryDelete(let inputId):
            if let sc = hooks.aiUI?.shortcuts(call), sc.store.shortcuts.contains(where: { $0.id == inputId }) { sc.store.delete(inputId); sc.changed() }
        case .shortcutLibraryMove(let inputId, let to):
            if let sc = hooks.aiUI?.shortcuts(call), sc.store.shortcuts.indices.contains(to), sc.store.shortcuts[to].id != inputId, sc.store.shortcuts.contains(where: { $0.id == inputId }) { sc.store.move(inputId, to: to); sc.changed() }
        case .dictatorInstall(let inputEvent):
            let ev = inputEvent, open = hooks.aiUI?.openDictatorRelease
            DictatorInstaller.shared.install(account: engine.account, openRelease: { l in call.send(ev, []); DispatchQueue.main.async { open?(l) } })
        case .dictatorOpen: DictatorInstaller.shared.open()
        case .dictatorCheck: DictatorInstaller.shared.checkForUpdates(account: engine.account)
        case .dictatorUpdate(let inputEvent, let inputBuild):
            let inst = DictatorInstaller.shared
            if case let .available(r) = inst.value.notice, r.build == inputBuild {
                let ev = inputEvent, open = hooks.aiUI?.openDictatorRelease
                inst.update(to: r, account: engine.account, openRelease: { l in call.send(ev, []); DispatchQueue.main.async { open?(l) } })
            }
        case .dictatorShowInFinder(let inputShowData):
            if let url = inputShowData ? LocalAgentPermissions.defaultURL.deletingLastPathComponent() : DictatorInstaller.shared.value.app?.url, FileManager.default.fileExists(atPath: url.path) { Platform.current.workspace.activateFileViewerSelecting([url]) }
        case .dictatorUninstall: DictatorInstaller.shared.uninstall()
        case .aiStopTask(let inputEvent):
            guard case let .record(initial)? = hooks.screenState("initialTask", call), let id = initial["id"]?.asInt else { return true }
            let ev = inputEvent, acc = engine.account.peerId.toInt64()
            aiScreenObject("ai.task", call: call) { LoomAITaskState() }.stopRequest.set((AIAssistantService.shared.perform(account: acc) { $0.stopTask(id: id) } |> deliverOnMainQueue).start(error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0)]) }, completed: { call.send(ev, [.null]) }))
        case .aiSet(let inputKey, let inputOn, let inputEvent): aiScreenObject("ai.settings", call: call) { LoomAISettingsState() }.set(inputKey, inputOn, event: (inputEvent ?? ""), call: call)
        case .aiCheckKey(let inputEvent): call.send(inputEvent, [.bool(hooks.secretText("ai.settings.key", call).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)])
        case .aiSaveCredentials(let inputEvent, let inputProvider): aiScreenObject("ai.settings", call: call) { LoomAISettingsState() }.saveCredentials(provider: inputProvider, key: hooks.secretText("ai.settings.key", call).trimmingCharacters(in: .whitespacesAndNewlines), event: inputEvent, call: call)
        case .aiClearHistory: hooks.aiUI?.clearHistory()
        case .aiDisconnect: aiScreenObject("ai.settings", call: call) { LoomAISettingsState() }.disconnect()
        case .aiAgentEditorSave(let inputName, let inputInstructions, let inputCallNotes): hooks.aiUI?.saveAgentEditor(call, inputName, inputInstructions, inputCallNotes) { call.send("saved", [$0.map(LoomAppDataAIAssistant.errorValue) ?? .null]) }
        default: return aiProfilePerform(requestAction, call) || aiSidebarPerform(requestAction, call)
        }
        return true
    }

    func aiAssistantWrite(_ requestWrite: LoomWriteRequest, _ call: LoomCall) -> Bool {
        if requestWrite.operation == .aiAcceptPairing { aiScreenObject("ai.connect", call: call) { LoomAIConnectSession() }.accept(call, isPresented: hooks.isModalPresented(call)); return true }
        return aiProfileWrite(requestWrite, call)
    }
}
