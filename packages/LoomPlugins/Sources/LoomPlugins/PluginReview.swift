import Foundation
import LoomCompilerXPC
import LoomCore
import LoomTelegramAPI

struct LoomPluginReview {
    enum Severity: Int, Comparable {
        case low, moderate, high, critical

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
        var key: String { ["Low", "Moderate", "High", "Critical"][rawValue] }
    }

    struct Finding: Equatable {
        let severity: Severity
        let key: String
        let arguments: [String]

        init(_ severity: Severity, _ key: String, _ arguments: [String] = []) {
            self.severity = severity
            self.key = key
            self.arguments = arguments
        }
    }

    let referenced: Set<String>
    let observed: Set<String>
    let targets: Set<String>
    let extensionPoints: Set<LoomPluginPoint>
    let unused: Set<String>
    private let unusual: Bool
    private let simulationLimited: Bool
    private let bot: String?

    struct Assessment {
        let findings: [Finding]
        var severity: Severity { findings.first?.severity ?? .low }
    }

    static func analyze(_ package: LoomPluginPackage, complete: @escaping (LoomPluginReview) -> Void) {
        simulate(package) { trace in complete(Self(package, simulation: trace)) }
    }

    private init(_ package: LoomPluginPackage, simulation: Trace) {
        let manifest = package.manifest
        let requested = manifest.requestedGrants
        let points = Set(manifest.extensions.map(\.point))
        let documents = manifest.documents.keys.sorted().compactMap { package.document($0) }
        let functions = Set(documents.flatMap(\.functions).filter { name in
            ["telegram.", "plugin.", "store.", "network.", "bot.", "socket."].contains(where: name.hasPrefix)
        })
        let calls = documents.flatMap(Self.scopedCalls)
        let destinations = calls.filter { $0.operation != "plugin.request" }
        let usesModels = !package.importedModels.isEmpty || documents.contains(where: Self.usesModelAssets)
        referenced = usesModels ? functions.union(["Model"]) : functions
        observed = simulation.operations
        targets = Set(destinations.compactMap(\.scope)).union(simulation.targets)
        extensionPoints = points
        bot = manifest.bot?.mention
        unusual = Self.unusual(package)
        simulationLimited = simulation.limited
        var used = functions.union(simulation.operations).reduce(into: Set(points.compactMap(\.requiredEventPermission) + points.compactMap(\.surfacePermission))) {
            $0.formUnion(Self.grants(for: $1, requested: requested))
        }
        if usesModels { used.insert(LoomPluginManifest.modelAssetsPermission) }
        if !package.importedSounds.isEmpty || documents.contains(where: Self.usesAudio) { used.insert(LoomPluginManifest.audioPermission) }
        for call in destinations {
            used.formUnion(Self.grants(for: call, requested: requested))
        }
        if points.contains(where: { ![.settings, .timer, .link].contains($0) }) {
            let fixtureFields = manifest.extensions.compactMap { entry -> LoomRecord? in
                guard case let .record(fields) = Self.fixtureContext(entry).value({ _ in true }) else { return nil }
                return fields
            }
            let fields = Set(documents.flatMap(\.exprs).flatMap(\.code).compactMap { instruction -> String? in
                guard case let .field(site) = instruction else { return nil }
                return site.header
            })
            if fields.contains("peerId"), fixtureFields.contains(where: { $0["peerId"] != nil }) {
                used.formUnion(requested.intersection(["messages.read", "chats.read"]))
            }
            if fields.contains("messageId"), fixtureFields.contains(where: { $0["messageId"] != nil }) {
                used.insert("messages.read")
            }
        }
        unused = requested.subtracting(used)
    }

    func assessment(for selected: Set<String>) -> Assessment {
        var findings: [Finding] = []
        let reads = selected.intersection(Self.privateReadGrants)
        let botDestination = selected.contains(LoomPluginManifest.botPermission) ? bot.map { [$0] } ?? [] : []
        let domains = (Self.destinations(selected) + botDestination).joined(separator: ", ")
        if !reads.isEmpty, !domains.isEmpty {
            let key: String
            switch (reads.contains("messages.read"), reads.contains("contacts.read")) {
            case (true, true): key = "MessagesContactsNetwork"
            case (true, false): key = "MessagesNetwork"
            case (false, true): key = "ContactsNetwork"
            case (false, false): key = "DataNetwork"
            }
            findings.append(.init(.critical, key, [domains]))
        }
        if !reads.isEmpty, selected.contains("clipboard") {
            findings.append(.init(.high, "ReadClipboard"))
        }
        let writes = !selected.isDisjoint(with: Self.writeGrants) || referenced.contains("plugin.setBadge") ||
            (selected.contains(LoomPluginManifest.composePermission) && referenced.contains("plugin.composeTo")) ||
            (selected.contains("store") && !referenced.isDisjoint(with: ["store.set", "store.remove", "store.clear"])) ||
            (selected.contains("notifications") && referenced.contains("plugin.scheduleNotification"))
        let background = extensionPoints.contains(.timer) || extensionPoints.contains { point in
            point.requiredEventPermission.map(selected.contains) == true
        }
        let streams = referenced.contains { name in
            guard let source = TelegramReadSource(rawValue: name), source.isEventStream else { return false }
            return selected.contains(source.permission.rawValue)
        }
        if writes, background || streams {
            findings.append(.init(.high, "WriteEvents"))
        } else if writes {
            findings.append(.init(.moderate, "Write"))
        }
        let links = selected.filter { $0.hasPrefix("links:") }
        if links.contains("links:*") || links.count >= 8 {
            findings.append(.init(.high, "BroadLinks"))
        }
        if !reads.isEmpty, !links.isEmpty {
            findings.append(.init(.high, "ReadLinks"))
        }
        if unusual {
            findings.append(.init(.high, "Unusual"))
        }
        if !unused.isDisjoint(with: selected) {
            findings.append(.init(.moderate, "Unused"))
        }
        if selected.contains(LoomPluginManifest.sharePermission) {
            findings.append(.init(reads.isEmpty ? .low : .moderate, reads.isEmpty ? "Share" : "ReadShare"))
        }
        if selected.contains(LoomPluginManifest.paymentsPermission) {
            findings.append(.init(.moderate, "Payments", [bot ?? ""]))
        }
        if !reads.isEmpty, domains.isEmpty, !selected.contains("clipboard"), !selected.contains(LoomPluginManifest.sharePermission), links.isEmpty {
            findings.append(.init(.moderate, "PrivateData"))
        }
        if !domains.isEmpty, reads.isEmpty {
            findings.append(.init(.moderate, "Network", [domains]))
        }
        if selected.contains(LoomPluginManifest.modelAssetsPermission) {
            findings.append(.init(.moderate, "ModelAssets"))
        }
        if selected.contains(LoomPluginManifest.audioPermission) {
            findings.append(.init(.low, "Audio"))
        }
        if simulationLimited {
            findings.append(.init(.moderate, "SimulationLimit"))
        }
        return Assessment(findings: findings.enumerated().sorted {
            $0.element.severity == $1.element.severity ? $0.offset < $1.offset : $0.element.severity > $1.element.severity
        }.map(\.element))
    }

    static func usesAudio(_ document: Document) -> Bool {
        document.functions.contains { $0.hasPrefix("audio.") } || document.nodes.contains { node in
            node.props.contains { $0.key == .sound || $0.key == .audio }
        }
    }

    static func usesModelAssets(_ document: Document) -> Bool {
        document.nodes.contains { node in
            node.props.contains { prop in
                guard prop.key == .node3d else { return false }
                switch prop.value {
                case let .constant(.record(fields)):
                    return fields["kind"]?.asString == "model"
                case let .expr(index):
                    guard document.exprs.indices.contains(Int(index)),
                          case let .makeRecord(record) = document.exprs[Int(index)].code.last else { return false }
                    return record.keys.contains("asset")
                default:
                    return false
                }
            }
        }
    }

    static func destinations(_ selected: Set<String>) -> [String] {
        let prefixes = ["network:", LoomPluginManifest.socketPermission + ":"]
        return Set(selected.compactMap { grant in
            prefixes.first(where: grant.hasPrefix).map { String(grant.dropFirst($0.count)) }
        }).sorted()
    }

    static let writeGrants = Set(TelegramWritePermission.all.map(\.rawValue))
    static let privateReadGrants = Set(TelegramReadLibrary.allPermissions.filter {
        !writeGrants.contains($0) && !["themes.read", "localization.read", "stickers.read", "reactions.read"].contains($0)
    })

    private static func grants(for function: String, requested: Set<String>) -> Set<String> {
        if function == "telegram.write.undo" { return requested.intersection(writeGrants) }
        if let grant = TelegramReadLibrary.requiredPermission(forFunction: function) {
            if let operation = TelegramWriteOperation(rawValue: function) {
                return Set(requested.filter { operation.isAuthorized(by: [.init(rawValue: $0)]) })
            }
            return [grant]
        }
        if function.hasPrefix("store.") { return ["store"] }
        if function == "plugin.copyText" { return ["clipboard"] }
        if function == "plugin.snapshot" || function == "plugin.share" { return [LoomPluginManifest.sharePermission] }
        if function == "plugin.pay" { return [LoomPluginManifest.paymentsPermission] }
        if function == "plugin.openPage" { return [LoomPluginManifest.pagePermission] }
        if function == "plugin.composeTo" { return [LoomPluginManifest.composePermission] }
        if function == "plugin.openModal" { return [LoomPluginManifest.modalPermission] }
        if ["plugin.notify", "plugin.scheduleNotification", "plugin.cancelNotification", "plugin.scheduledNotifications"].contains(function) { return ["notifications"] }
        if function == "plugin.openChat" { return requested.intersection(["messages.read", "chats.read"]) }
        if function == "plugin.authorizeMuteSchedule" { return ["chats.mute.scheduled"] }
        if function == "bot.call" { return [LoomPluginManifest.botPermission] }
        return []
    }

    private static func destination(_ raw: String, operation: String) -> String? {
        if operation == "network.get" { return LoomPluginNetwork.url(raw)?.host }
        if operation == "socket.connect" { return LoomPluginSocketURL.url(raw)?.host }
        guard let url = LoomPluginRuntime.validatedExternalURL(raw) else { return nil }
        return url.scheme?.lowercased() == "tg" ? "telegram" : url.host?.lowercased()
    }

    private struct ScopedCall {
        let operation: String
        let scope: String?
        let dynamic: Bool
    }

    static func validateScopes(_ document: Document, grants requested: Set<String>) throws {
        for call in scopedCalls(document) {
            if let scope = call.scope, grants(for: call, requested: requested).isEmpty {
                throw LoomPluginError.denied("Undeclared permission for \(call.operation): \(scope)")
            }
        }
    }

    private static func grants(for call: ScopedCall, requested: Set<String>) -> Set<String> {
        switch call.operation {
        case "plugin.request":
            guard let scope = call.scope, requested.contains(scope) else { return [] }
            return [scope]
        case "network.get", "socket.connect":
            let prefix = call.operation == "network.get" ? "network:" : LoomPluginManifest.socketPermission + ":"
            if call.dynamic { return requested.filter { $0.hasPrefix(prefix) } }
            guard let scope = call.scope, requested.contains(prefix + scope) else { return [] }
            return [prefix + scope]
        default:
            if call.dynamic { return requested.filter { $0.hasPrefix("links:") } }
            guard let scope = call.scope else { return [] }
            if requested.contains("links:" + scope) { return ["links:" + scope] }
            if LoomPluginRuntime.telegramWebHost(scope), requested.contains("links:telegram") { return ["links:telegram"] }
            return scope != "telegram" && requested.contains("links:*") ? ["links:*"] : []
        }
    }

    private static func scopedCalls(_ document: Document) -> [ScopedCall] {
        var calls: [ScopedCall] = []
        func record(_ function: Int32, _ arguments: [Int32]) {
            guard document.functions.indices.contains(Int(function)) else { return }
            let name = document.functions[Int(function)]
            guard ["network.get", "plugin.openURL", "plugin.request"].contains(name) else { return }
            let raw = arguments.first.flatMap { constantString($0, in: document) }
            let scope = raw.flatMap { name == "plugin.request" ? $0 : destination($0, operation: name) }
            calls.append(ScopedCall(operation: name, scope: scope, dynamic: raw == nil))
        }
        func visit(_ operations: [ActionOp]) {
            for action in operations {
                switch action {
                case let .awaitHost(function, args, _, _, _, _, _), let .host(function, args):
                    record(function, args)
                case let .awaitGroup(_, branches, _, _, _, _, _):
                    for branch in branches { record(branch.function, branch.args) }
                case let .animate(_, inner), let .timer(_, _, _, _, inner):
                    visit(inner)
                case let .ifElse(_, yes, no):
                    visit(yes)
                    visit(no)
                default:
                    break
                }
            }
        }
        for action in document.actions { visit(action.ops) }
        for source in document.sources where document.functions.indices.contains(Int(source.function)) && document.functions[Int(source.function)] == "socket.connect" {
            let raw = source.args.count > 1 ? constantString(source.args[1], in: document) : nil
            guard raw != "" else { continue }
            calls.append(ScopedCall(operation: "socket.connect", scope: raw.flatMap { destination($0, operation: "socket.connect") }, dynamic: raw == nil))
        }
        return calls
    }

    private static func constantString(_ index: Int32, in document: Document) -> String? {
        guard document.exprs.indices.contains(Int(index)) else { return nil }
        let expression = document.exprs[Int(index)]
        guard expression.code.allSatisfy({ instruction in
            switch instruction {
            case .push, .concat, .binary(.add): return true
            default: return false
            }
        }) else { return nil }
        return VM.eval(expression, slots: [], locals: [], env: nil).asString
    }

    private static func unusual(_ package: LoomPluginPackage) -> Bool {
        let controls: Set<UInt32> = [0x200B, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069]
        return package.files.contains { name, data in
            guard name.hasSuffix(".loom"), let source = String(data: data, encoding: .utf8) else { return false }
            if source.unicodeScalars.contains(where: { controls.contains($0.value) }) { return true }
            return source.utf8.split(whereSeparator: {
                !(48...57).contains($0) && !(65...90).contains($0) && !(97...122).contains($0) && $0 != 43 && $0 != 47
            }).contains { token in
                token.count >= 192 && token.contains(where: { (48...57).contains($0) }) && Set(token).count >= 12
            }
        }
    }

    private final class Trace {
        var operations = Set<String>()
        var targets = Set<String>()
        var limited = false

        func record(_ operation: String, _ values: [Value]) {
            operations.insert(operation)
            if operation == "network.get" || operation == "plugin.openURL",
               let raw = values.first?.asString, let target = LoomPluginReview.destination(raw, operation: operation), targets.count < 128 {
                targets.insert(target)
            }
        }
    }

    private static func simulate(_ package: LoomPluginPackage, complete: @escaping (Trace) -> Void) {
        let trace = Trace()
        let grants = package.manifest.requestedGrants
        let definitions = LoomPluginLibraries.declarations()
        let deadline = ProcessInfo.processInfo.systemUptime + 0.75
        let entries = package.manifest.extensions

        func run(_ index: Int) {
            guard entries.indices.contains(index) else { complete(trace); return }
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                trace.limited = true
                complete(trace)
                return
            }
            let entry = entries[index]
            guard let document = package.document(entry.document) else { run(index + 1); return }
            let mock = TelegramReadMockBackend()
            let reads = TelegramReadLibrary.make(backend: mock, grants: Set(grants.map(TelegramReadPermission.init(rawValue:))))
            let libraries = definitions.merged(with: .standard).merged(with: reads)
            for name in document.functions {
                if let read = TelegramReadSource(rawValue: name), !read.isEventStream { continue }
                for function in definitions.functions(named: name) {
                    switch function.kind {
                    case .source:
                        libraries.implementSource(name) { args, _, emit in
                            trace.record(name, args)
                            emit(name == "plugin.grants" ? .list(grants.sorted().map(Value.string)) : .list([]))
                            return {}
                        }
                    case .action:
                        libraries.implementAction(name) { args, _ in trace.record(name, args) }
                    case .async:
                        libraries.implementAsync(name) { args, call in
                            trace.record(name, args)
                            if function.returnType == "bool" {
                                call.reply(.bool(true))
                            } else if function.returnType == "string" {
                                call.reply(.string(""))
                            } else {
                                call.reply(.null)
                            }
                        }
                    case .pure:
                        break
                    }
                }
            }
            let context = fixtureContext(entry).value(grants.contains)
            let engine = LoomRuntime(document: document, initialState: ["context": context], lazy: false, libraries: libraries, trust: .user)
            if let kind = entry.point.eventKind { trace.operations.insert(kind.sourceName) }
            engine.activateSources()
            _ = engine.handle("invoke", [context])
            settle(engine, deadline: deadline) {
                _ = engine.flush()
                if !entry.point.background, ProcessInfo.processInfo.systemUptime < deadline {
                    trace.limited = sampleControls(in: engine, deadline: deadline) || trace.limited
                }
                settle(engine, deadline: deadline) {
                    trace.limited = trace.limited || engine.exceeded != nil || engine.pendingAwaitCount > 0
                    trace.operations.formUnion(mock.requests.map { $0.source.rawValue })
                    engine.cancelPendingAwaits()
                    engine.stopSources()
                    engine.cancelScheduledActions()
                    run(index + 1)
                }
            }
        }
        run(0)
    }

    private static func settle(_ engine: LoomRuntime, deadline: TimeInterval, turns: Int = 0, complete: @escaping () -> Void) {
        if engine.pendingAwaitCount > 0, turns < 8, ProcessInfo.processInfo.systemUptime < deadline {
            DispatchQueue.main.async { settle(engine, deadline: deadline, turns: turns + 1, complete: complete) }
        } else {
            complete()
        }
    }

    private static func sampleControls(in engine: LoomRuntime, deadline: TimeInterval) -> Bool {
        var visited = Set<Int32>()
        var stack = [engine.root!]
        while !stack.isEmpty, ProcessInfo.processInfo.systemUptime < deadline {
            let element = stack.removeLast()
            stack.append(contentsOf: element.children.reversed())
            let gestures: [(Int32?, [Value])] = [
                (element.style.onTap, []), (element.style.onDoubleTap, []),
                (element.style.onChange, [.string("Fixture")]), (element.style.onFocus, [.bool(true)])
            ]
            for (action, args) in gestures {
                if let action, visited.count < 64, visited.insert(action).inserted {
                    engine.perform(action: action, on: element, arguments: args, directInput: true)
                }
            }
        }
        return !stack.isEmpty || visited.count >= 64
    }

    private static func fixtureContext(_ entry: LoomPluginManifest.Entry) -> LoomPluginContext {
        let peer = LoomPluginPeer(namespace: 2, id: 42)
        let message = LoomPluginMessage(peer: peer, namespace: 0, id: 7)
        if let kind = entry.point.eventKind {
            let payload = Value.record(["peerId": .string(peer.id), "messageId": .string(message.id), "text": .string("Sample message")])
            return .event(entry.point, TelegramEvent(kind: kind, timestamp: 1_795_206_700, peerId: TelegramReadPeerID(peer.id),
                                                     messageId: TelegramReadMessageID(message.id), payload: payload))
        }
        switch entry.point {
        case .messageMenu: return .messageMenu(message)
        case .message: return .message
        case .chatMenu: return .chatMenu(peer)
        case .chatHeader: return .chatHeader(peer)
        case .chatInputAccessory: return .chatInputAccessory(peer: peer, prefix: "/")
        case .sidePanel: return .sidePanel(peer, message: message)
        case .floatingPanel: return .floatingPanel(peer, message: message)
        case .settings: return .settings
        case .tab: return .tab
        case .chatListMenu: return .chatListMenu
        case .emptyChat: return .emptyChat
        case .chatListBadge: return .chatListBadge(peer)
        case .link: return .link(route: entry.trigger ?? "", payload: "fixture")
        case .command: return .command(name: entry.trigger ?? "", arguments: "fixture", peer: peer)
        case .widget: return .widget(peer, size: entry.size ?? .medium)
        case .page: return .page(peer)
        case .modal: return .modal(peer)
        case .overlay: return .overlay(entry.overlayTarget ?? .window, peer: peer)
        default: return .timer
        }
    }
}

struct LoomPluginReviewConsent {
    let offered: Set<String>
    let required: Set<String>
    private(set) var grants: Set<String>
    private(set) var input = ""

    init(offered: Set<String>, required: Set<String>) {
        self.offered = offered
        self.required = required
        grants = required
    }

    var missingRequired: Set<String> { required.subtracting(grants) }

    func canInstall(phrase: String?) -> Bool {
        guard missingRequired.isEmpty else { return false }
        guard let phrase else { return true }
        return !phrase.isEmpty && input.compare(phrase, options: .caseInsensitive) == .orderedSame
    }

    mutating func type(_ value: String) { input = value }

    mutating func toggle(_ grant: String) {
        guard offered.contains(grant) else { return }
        if !grants.insert(grant).inserted { grants.remove(grant) }
        input = ""
    }
}
