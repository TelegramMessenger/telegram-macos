import Foundation
import LoomCore
import LoomUI

public final class LoomCompilerClient {
    public static let shared = LoomCompilerClient(makeConnection: { NSXPCConnection(serviceName: LoomCompilerXPCInterface.serviceName) })

    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private var cooldownUntil = Date.distantPast
    private var connectedAt = Date.distantPast
    var now: () -> Date = Date.init
    public static let cooldown: TimeInterval = 10
    private let makeConnection: () -> NSXPCConnection

    public init(makeConnection: @escaping () -> NSXPCConnection) { self.makeConnection = makeConnection }

    deinit { connection?.invalidate() }

    public static var isServiceBundled: Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/\(LoomCompilerXPCInterface.bundleName)").path)
    }

    public static func install() {
        guard isServiceBundled else { return }
        shared.installCompiler()
    }

    func installCompiler() {
        LoomCompilation.editSource = { text, edit in
            let result = try self.edit(Data(text.utf8), fields: edit, screen: true)
            guard let source = String(data: result, encoding: .utf8) else { throw LoomCompilation.Failure(message: "Invalid screen source") }
            return source
        }
        LoomCompilation.compile = { source, prelude, libraries, trust in
            try self.compile(source, prelude: prelude, trust: trust, includeTelegramReads: libraries?.libraries["telegram"] != nil)
        }
        LoomCompilation.compileWithModules = { source, prelude, libraries, trust, modules, sourceID in
            try self.compile(source, prelude: prelude, trust: trust, modules: modules, sourceID: sourceID, includeTelegramReads: libraries?.libraries["telegram"] != nil)
        }
        LoomCompilation.compileEncoded = { source, prelude, libraries, trust, modules, sourceID in
            try self.compileEncoded(source, prelude: prelude, trust: trust, modules: modules, sourceID: sourceID, includeTelegramReads: libraries?.libraries["telegram"] != nil)
        }
    }

    private func proxyWithConnection(_ failed: @escaping (Error) -> Void) -> (remote: LoomCompileServiceXPC, connection: NSXPCConnection)? {
        lock.lock()
        defer { lock.unlock() }
        if connection == nil {
            let c = makeConnection()
            c.remoteObjectInterface = LoomCompilerXPCInterface.service()
            c.invalidationHandler = { [weak self, weak c] in
                guard let c else { return }
                self?.reset(throttled: false, onlyIf: c)
            }
            c.interruptionHandler = c.invalidationHandler
            c.resume()
            connection = c
            connectedAt = now()
        }
        guard let active = connection,
              let remote = active.remoteObjectProxyWithErrorHandler(failed) as? LoomCompileServiceXPC else { return nil }
        return (remote, active)
    }

    private func proxy(_ failed: @escaping (Error) -> Void) -> LoomCompileServiceXPC? { return proxyWithConnection(failed)?.remote }

    #if !APP_STORE
    public func parseDeveloperRequest(_ data: Data, reply: @escaping (String?, String?, String?, [String: String]?) -> Void) {
        guard data.count <= 8 << 20, let remote = proxy({ _ in reply(nil, nil, nil, nil) }) else {
            reply(nil, nil, nil, nil)
            return
        }
        remote.parseDeveloperRequest(data, reply: reply)
    }
    public func diagnoseDeveloperPlugin(_ source: String, sourceID: String, modules: @escaping LoomModuleResolver) throws -> [[String: Any]] {
        guard LoomPlatform.allows(.user), source.utf8.count <= LoomCompilerXPCInterface.maximumSourceBytes,
              !coolingDown else { throw LoomCompilation.Failure(message: "The Loom compiler is unavailable for this source.") }
        let response = LoomCompilerReply<[[String: String]]?>()
        guard let (remote, activeConnection) = proxyWithConnection({ _ in response.resolve(nil) }) else { throw LoomCompilation.Failure(message: "The Loom compiler service is unavailable.") }
        let host = LoomCompileModuleHost(modules)
        remote.diagnoseDeveloperPlugin(Data(source.utf8), modules: host, sourceID: sourceID) { response.resolve($0) }
        defer { withExtendedLifetime(host) {} }
        guard let outcome = response.wait(timeout: LoomCompilerXPCInterface.clientTimeout) else {
            reset(throttled: true, onlyIf: activeConnection)
            throw LoomCompilation.Failure(message: "The Loom compiler service timed out.", transient: true)
        }
        guard let rows = outcome, rows.count <= LoomCompilerXPCInterface.maximumWarnings + 1 else { throw LoomCompilation.Failure(message: "Invalid compiler diagnostics.") }
        return try rows.map { row in
            guard row.count == 5, let severity = row["severity"], ["error", "warning"].contains(severity),
                  let file = row["file"], file.utf8.count <= 4096,
                  let message = row["message"], message.utf8.count <= LoomCompilerXPCInterface.maximumDiagnosticBytes,
                  let line = row["line"].flatMap(Int.init), (0...LoomCompilerXPCInterface.maximumModuleBytes).contains(line),
                  let column = row["column"].flatMap(Int.init), (0...LoomCompilerXPCInterface.maximumModuleBytes).contains(column)
            else { throw LoomCompilation.Failure(message: "Invalid compiler diagnostic.") }
            return ["severity": severity, "file": file, "line": line, "column": column, "message": message]
        }
    }
    #endif

    private func reset(throttled: Bool, onlyIf expected: NSXPCConnection? = nil) {
        lock.lock()
        if let expected, connection !== expected {
            lock.unlock()
            return
        }
        let c = connection
        connection = nil
        let current = now()
        if throttled || current.timeIntervalSince(connectedAt) < LoomCompilerClient.cooldown {
            cooldownUntil = max(cooldownUntil, max(current, connectedAt).addingTimeInterval(LoomCompilerClient.cooldown))
        }
        lock.unlock()
        c?.invalidate()
    }

    private var coolingDown: Bool {
        lock.lock()
        defer { lock.unlock() }
        return now() < cooldownUntil
    }

    public func compile(_ source: String, prelude: String?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil, includeTelegramReads: Bool = false) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        let result = try compileRequest(source, prelude: prelude, trust: trust, modules: modules, sourceID: sourceID,
                           includeTelegramReads: includeTelegramReads, plugin: false)
        return (result.document, result.sourceMap)
    }

    public func compileEncoded(_ source: String, prelude: String?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil, includeTelegramReads: Bool = false) throws -> Data {
        try compileReply(source, prelude: prelude, trust: trust, modules: modules, sourceID: sourceID, includeTelegramReads: includeTelegramReads, plugin: false, widget: false).bytes
    }

    public func editSkin(_ data: Data, fields: [String: String]) throws -> Data { try edit(data, fields: fields, screen: false) }

    private func edit(_ data: Data, fields: [String: String], screen: Bool) throws -> Data {
        let response = LoomCompilerReply<(Data?, String?)>()
        let edit = try JSONEncoder().encode(fields)
        guard data.count <= LoomSkinPackage.maxInput, edit.count <= 1 << 20, LoomPlatform.allows(.user), !coolingDown,
              let (remote, active) = proxyWithConnection({ _ in response.resolve((nil, nil)) }) else {
            throw LoomCompilation.Failure(message: "Reduce the input to 2 MiB or retry when the compiler is available.")
        }
        if screen { remote.editSource(data, edit: edit) { response.resolve(($0, $1)) } }
        else { remote.editSkin(data, edit: edit) { response.resolve(($0, $1)) } }
        guard let (bytes, error) = response.wait(timeout: LoomCompilerXPCInterface.clientTimeout) else {
            reset(throttled: true, onlyIf: active)
            throw LoomCompilation.Failure(message: "Editor timed out.", transient: true)
        }
        guard let bytes, bytes.count <= LoomSkinPackage.maxInput else {
            throw LoomCompilation.Failure(message: String((error ?? "Invalid editor response").prefix(512)))
        }
        return bytes
    }

    public func packSkinFolder(_ files: [String: String]) throws -> Data {
        try editSkin(try JSONEncoder().encode(files), fields: ["layout": "folder"])
    }

    public func skinFolder(_ data: Data) throws -> [String: String] {
        try PropertyListDecoder().decode([String: String].self, from: try editSkin(data, fields: ["export": "folder"]))
    }

    public func compileSkin(_ data: Data, build: Int) throws -> LoomSkinPackage {
        let response = LoomCompilerReply<(Data?, String?)>()
        guard data.count <= (data.starts(with: LoomSkinPackage.chainMagic) ? LoomSkinPackage.maxChainInput : LoomSkinPackage.maxInput), LoomPlatform.allows(.user), !coolingDown,
              let (remote, active) = proxyWithConnection({ _ in response.resolve((nil, nil)) }) else {
            throw LoomCompilation.Failure(message: "Skin too large or compiler unavailable")
        }
        remote.compileSkin(data, build: build) { response.resolve(($0, $1)) }
        guard let (bytes, error) = response.wait(timeout: LoomCompilerXPCInterface.clientTimeout) else {
            reset(throttled: true, onlyIf: active)
            throw LoomCompilation.Failure(message: "Skin compiler timed out", transient: true)
        }
        guard let bytes else { throw LoomCompilation.Failure(message: String((error ?? "Invalid skin response").prefix(512))) }
        return try LoomSkinPackage.compiled(bytes, build: build)
    }

    public func compilePlugin(_ source: String, sourceID: String, modules: @escaping LoomModuleResolver) throws -> Document {
        try compileRequest(source, prelude: nil, trust: .user, modules: modules, sourceID: sourceID,
                           includeTelegramReads: false, plugin: true).document
    }

    public func compilePluginReportingWarnings(_ source: String, sourceID: String, modules: @escaping LoomModuleResolver) throws -> (document: Document, warnings: [LoomCompilation.Failure]) {
        let result = try compileRequest(source, prelude: nil, trust: .user, modules: modules, sourceID: sourceID,
                                        includeTelegramReads: false, plugin: true)
        return (result.document, result.warnings)
    }

    public func compileWidget(_ source: String) throws -> (document: Document, warnings: [LoomCompilation.Failure]) {
        guard source.utf8.count <= LoomWidgetProfile.maximumSourceBytes else { throw LoomCompilation.Failure(message: "widget source exceeds 64 KiB") }
        let result = try compileRequest(source, prelude: nil, trust: .untrusted, modules: nil, sourceID: nil,
                                        includeTelegramReads: false, plugin: false, widget: true)
        try LoomWidgetProfile.validate(result.document)
        return (result.document, result.warnings)
    }

    public func compileWidget(_ source: String, sourceID: String, modules: @escaping LoomModuleResolver) throws -> (document: Document, warnings: [LoomCompilation.Failure]) {
        guard source.utf8.count <= LoomWidgetProfile.maximumSourceBytes else { throw LoomCompilation.Failure(message: "widget source exceeds 64 KiB") }
        let result = try compileRequest(source, prelude: nil, trust: .untrusted, modules: modules, sourceID: sourceID,
                                        includeTelegramReads: false, plugin: false, widget: true)
        try LoomWidgetProfile.validate(result.document)
        return (result.document, result.warnings)
    }

    private func compileRequest(_ source: String, prelude: String?, trust: LoomTrust, modules: LoomModuleResolver?,
                                sourceID: String?, includeTelegramReads: Bool, plugin: Bool, widget: Bool = false) throws -> (document: Document, sourceMap: [Int32: Range<Int>], warnings: [LoomCompilation.Failure]) {
        let (bytes, map, warnings) = try compileReply(source, prelude: prelude, trust: trust, modules: modules, sourceID: sourceID, includeTelegramReads: includeTelegramReads, plugin: plugin, widget: widget)
        var document = try Document(data: bytes, limits: trust == .app ? .bundled : DecodeLimits())
        guard let locations = LoomDebugSymbols.split(map, nodes: document.nodes.count),
              let sourceMap = LoomCompilerXPCInterface.decodeSourceMap(locations.map, nodeCount: document.nodes.count, sourceUTF16Count: source.utf16.count),
              let diagnostics = LoomCompilerXPCInterface.decodeWarnings(warnings, source: source) else {
            throw LoomCompilation.Failure(message: "invalid compiler reply")
        }
        let messages = diagnostics.map { LoomCompilation.Failure(message: $0.message, line: $0.line, column: $0.column) }
        if !plugin && !widget { LoomCompilation.lastWarnings = messages }
        document.symbols = locations.symbols
        return (document, sourceMap, messages)
    }

    private func compileReply(_ source: String, prelude: String?, trust: LoomTrust, modules: LoomModuleResolver?,
                              sourceID: String?, includeTelegramReads: Bool, plugin: Bool, widget: Bool) throws -> (bytes: Data, map: Data, warnings: Data?) {
        guard LoomPlatform.allows(plugin ? .user : trust) else { throw LoomCompilation.Failure(message: LoomPlatform.untrustedContentUnavailable) }
        guard source.utf8.count <= LoomCompilerXPCInterface.maximumSourceBytes else { throw LoomCompilation.Failure(message: "the screen is larger than \(LoomCompilerXPCInterface.maximumSourceBytes / 1024) KB") }
        guard (prelude?.utf8.count ?? 0) <= LoomCompilerXPCInterface.maximumPreludeBytes else { throw LoomCompilation.Failure(message: "the component library is too large") }
        guard !coolingDown else { throw LoomCompilation.Failure(message: "the Loom compiler service is restarting", transient: true) }
        let sourceData = Data(source.utf8)
        let preludeData = prelude.map { Data($0.utf8) }
        let outcome = LoomCompilerReply<Result<(Data, Data, Data?), LoomCompilation.Failure>>()
        guard let (remote, activeConnection) = proxyWithConnection({ error in
            outcome.resolve(.failure(LoomCompilation.Failure(message: "the Loom compiler service stopped: \(error.localizedDescription)", transient: true)))
        }) else {
            throw LoomCompilation.Failure(message: "the Loom compiler service is unavailable", transient: true)
        }
        let reply: (Data?, Data?, Data?, String?, Int32, Int32) -> Void = { bytes, map, warnings, message, line, column in
            if let bytes, let map, message == nil, line == 0, column == 0 { outcome.resolve(.success((bytes, map, warnings))) } else if bytes == nil, map == nil, warnings == nil {
                let description = LoomCompilerXPCInterface.boundedDiagnostic(message ?? "compile failed")
                outcome.resolve(.failure(LoomCompilation.Failure(message: description, line: max(0, Int(line)), column: max(0, Int(column)))))
            } else {
                outcome.resolve(.failure(LoomCompilation.Failure(message: "invalid compiler reply")))
            }
        }
        let moduleHost = modules.map(LoomCompileModuleHost.init)
        if widget, let moduleHost, let sourceID {
            remote.compileWidgetPackage(sourceData, modules: moduleHost, sourceID: sourceID, reply: reply)
        } else if widget {
            remote.compileWidget(sourceData, reply: reply)
        } else if plugin, let moduleHost, let sourceID {
            remote.compilePlugin(sourceData, modules: moduleHost, sourceID: sourceID, reply: reply)
        } else if let moduleHost {
            remote.compileWithModules(sourceData, prelude: preludeData, trust: Int32(trust.rawValue), includeTelegramReads: includeTelegramReads, modules: moduleHost, sourceID: sourceID, reply: reply)
        } else {
            remote.compile(sourceData, prelude: preludeData, trust: Int32(trust.rawValue), includeTelegramReads: includeTelegramReads, reply: reply)
        }
        defer { withExtendedLifetime(moduleHost) {} }
        guard let response = outcome.wait(timeout: LoomCompilerXPCInterface.clientTimeout) else {
            reset(throttled: true, onlyIf: activeConnection)
            throw LoomCompilation.Failure(message: "the Loom compiler service timed out", transient: true)
        }
        let (bytes, map, warnings) = try response.get()
        guard bytes.count <= (widget ? LoomWidgetProfile.maximumDocumentBytes : LoomCompilerXPCInterface.maximumDocumentBytes) else { throw LoomCompilation.Failure(message: "the compiled screen is too large") }
        return (bytes, map, warnings)
    }
}

private final class LoomCompileModuleHost: NSObject, LoomCompileModulesXPC {
    private let resolveModule: LoomModuleResolver

    init(_ resolveModule: @escaping LoomModuleResolver) { self.resolveModule = resolveModule }

    func resolve(_ path: String, importer: String?, reply: @escaping (String?, Data?, String?) -> Void) {
        do {
            let source = try resolveModule(path, importer)
            guard source.text.utf8.count <= LoomCompilerXPCInterface.maximumModuleBytes else {
                reply(nil, nil, "the module source is too large")
                return
            }
            reply(source.id, Data(source.text.utf8), nil)
        } catch {
            reply(nil, nil, String(String(describing: error).prefix(512)))
        }
    }
}
