import Foundation
import LoomCompilerXPC
import LoomCore
import LoomTelegramAPI

package struct LoomPluginReview {
    package enum Severity: Int, Comparable {
        case low, moderate, high, critical

        package static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
        package var key: String { ["Low", "Moderate", "High", "Critical"][rawValue] }
    }

    package struct Finding: Equatable {
        package let severity: Severity
        package let key: String
        package let arguments: [String]

        package init(_ severity: Severity, _ key: String, _ arguments: [String] = []) {
            self.severity = severity; self.key = key; self.arguments = arguments
        }
    }

    package let referenced: Set<String>
    package let observed: Set<String>
    package let targets: Set<String>
    let extensionPoints: Set<LoomPluginPoint>
    package let unused: Set<String>
    private let unusual: Bool
    private let simulationLimited: Bool
    private let bot: String?

    package struct Assessment {
        package let findings: [Finding]
        package var severity: Severity { findings.first?.severity ?? .low }
    }

    package static func analyze(_ package: LoomPluginPackage, complete: @escaping (LoomPluginReview) -> Void) {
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
                guard case let .field(name) = instruction else { return nil }
                return name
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

    package func assessment(for selected: Set<String>) -> Assessment {
        var findings: [Finding] = []
        func flag(_ condition: Bool, _ severity: Severity, _ key: String, _ arguments: [String] = []) {
            if condition { findings.append(.init(severity, key, arguments)) }
        }

        let reads = selected.intersection(Self.privateReadGrants)
        let readsPrivateData = !reads.isEmpty
        let shares = selected.contains(LoomPluginManifest.sharePermission)
        let botDestination = selected.contains(LoomPluginManifest.botPermission) ? bot.map { [$0] } ?? [] : []
        let domains = (Self.destinations(selected) + botDestination).joined(separator: ", ")
        if readsPrivateData, !domains.isEmpty {
            let key: String
            switch (reads.contains("messages.read"), reads.contains("contacts.read")) {
            case (true, true): key = "MessagesContactsNetwork"
            case (true, false): key = "MessagesNetwork"
            case (false, true): key = "ContactsNetwork"
            case (false, false): key = "DataNetwork"
            }
            findings.append(.init(.critical, key, [domains]))
        }
        flag(readsPrivateData && selected.contains("clipboard"), .high, "ReadClipboard")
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
        let writesFromEvents = background || streams
        flag(writes, writesFromEvents ? .high : .moderate, writesFromEvents ? "WriteEvents" : "Write")

        let links = selected.filter { $0.hasPrefix("links:") }
        flag(links.contains("links:*") || links.count >= 8, .high, "BroadLinks")
        flag(readsPrivateData && !links.isEmpty, .high, "ReadLinks")
        flag(unusual, .high, "Unusual")
        flag(!unused.isDisjoint(with: selected), .moderate, "Unused")
        flag(shares, readsPrivateData ? .moderate : .low, readsPrivateData ? "ReadShare" : "Share")
        flag(selected.contains(LoomPluginManifest.paymentsPermission), .moderate, "Payments", [bot ?? ""])
        flag(readsPrivateData && domains.isEmpty && !selected.contains("clipboard") && !shares && links.isEmpty, .moderate, "PrivateData")
        flag(!domains.isEmpty && !readsPrivateData, .moderate, "Network", [domains])
        flag(selected.contains(LoomPluginManifest.modelAssetsPermission), .moderate, "ModelAssets")
        flag(selected.contains(LoomPluginManifest.audioPermission), .low, "Audio")
        flag(simulationLimited, .moderate, "SimulationLimit")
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

    static let fixedPermissions = [
        "plugin.copyText": "clipboard",
        "plugin.snapshot": LoomPluginManifest.sharePermission, "plugin.share": LoomPluginManifest.sharePermission,
        "plugin.notify": "notifications", "plugin.scheduleNotification": "notifications",
        "plugin.cancelNotification": "notifications", "plugin.scheduledNotifications": "notifications",
        "plugin.authorizeMuteSchedule": "chats.mute.scheduled"
    ]

    private static let extraPermissions = [
        "plugin.pay": LoomPluginManifest.paymentsPermission, "plugin.openPage": LoomPluginManifest.pagePermission,
        "plugin.composeTo": LoomPluginManifest.composePermission, "plugin.openModal": LoomPluginManifest.modalPermission,
        "bot.call": LoomPluginManifest.botPermission
    ]

    private static func grants(for function: String, requested: Set<String>) -> Set<String> {
        if function == "telegram.write.undo" { return requested.intersection(writeGrants) }
        if let grant = TelegramReadLibrary.requiredPermission(forFunction: function) {
            if let operation = TelegramWriteOperation(rawValue: function) {
                return Set(requested.filter { operation.isAuthorized(by: [.init(rawValue: $0)]) })
            }
            return [grant]
        }
        if function.hasPrefix("store.") { return ["store"] }
        if let permission = fixedPermissions[function] ?? extraPermissions[function] { return [permission] }
        if function == "plugin.openChat" { return requested.intersection(["messages.read", "chats.read"]) }
        return []
    }

    private static func destination(_ raw: String, operation: String) -> String? {
        if operation == "network.get" { return LoomPluginNetwork.url(raw)?.host }
        if operation == "socket.connect" { return LoomPluginSocketURL.url(raw)?.host }
        guard let url = LoomPluginLinks.validatedExternalURL(raw) else { return nil }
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
            if LoomPluginLinks.telegramWebHost(scope), requested.contains("links:telegram") { return ["links:telegram"] }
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
                return complete(trace)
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
                            call.reply(function.returnType == "bool" ? .bool(true) : (function.returnType == "string" ? .string("") : .null))
                        }
                    case .pure: break
                    }
                }
            }
            let context = fixtureContext(entry).value(grants.contains)
            guard let engine = LoomHeadlessPage.open(document: document, initialState: ["context": context], lazy: false, libraries: libraries, trust: .user) else {
                trace.limited = true
                return run(index + 1)
            }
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
                    engine.cancelPendingAwaits(); engine.stopSources(); engine.cancelScheduledActions()
                    run(index + 1)
                }
            }
        }
        run(0)
    }

    private static func settle(_ engine: LoomRustSession, deadline: TimeInterval, turns: Int = 0, complete: @escaping () -> Void) {
        guard engine.pendingAwaitCount > 0, turns < 8, ProcessInfo.processInfo.systemUptime < deadline else { return complete() }
        DispatchQueue.main.async { settle(engine, deadline: deadline, turns: turns + 1, complete: complete) }
    }

    private static func sampleControls(in engine: LoomRustSession, deadline: TimeInterval) -> Bool {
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
        return LoomPluginContext.fixture(for: entry, message: message, inputPrefix: "/", panelMessage: true,
                                         linkPayload: "fixture", commandArguments: "fixture") { kind in
            let payload = Value.record(["peerId": .string(peer.id), "messageId": .string(message.id), "text": .string("Sample message")])
            return TelegramEvent(kind: kind, timestamp: 1_795_206_700, peerId: TelegramReadPeerID(peer.id),
                                 messageId: TelegramReadMessageID(message.id), payload: payload)
        }
    }
}

package struct LoomPluginReviewConsent {
    package let offered: Set<String>
    let required: Set<String>
    package private(set) var grants: Set<String>
    private(set) var input = ""

    package init(offered: Set<String>, required: Set<String>) { self.offered = offered; self.required = required; grants = required }

    package var missingRequired: Set<String> { required.subtracting(grants) }

    package func canInstall(phrase: String?) -> Bool {
        guard missingRequired.isEmpty else { return false }
        guard let phrase else { return true }
        return !phrase.isEmpty && input.compare(phrase, options: .caseInsensitive) == .orderedSame
    }

    package mutating func type(_ value: String) { input = value }

    package mutating func toggle(_ grant: String) {
        guard offered.contains(grant) else { return }
        if !grants.insert(grant).inserted { grants.remove(grant) }
        input = ""
    }
}
