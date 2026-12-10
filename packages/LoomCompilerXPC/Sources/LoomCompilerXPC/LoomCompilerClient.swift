import Foundation
import LoomCore
import LoomUI

public final class LoomCompilerClient {
    public static let shared = LoomCompilerClient(makeConnection: { NSXPCConnection(serviceName: LoomCompilerXPCInterface.serviceName) })

    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private var cooldownUntil = Date.distantPast
    private var connectedAt = Date.distantPast
    public static let cooldown: TimeInterval = 10
    private let makeConnection: () -> NSXPCConnection

    public init(makeConnection: @escaping () -> NSXPCConnection) {
        self.makeConnection = makeConnection
    }

    public static var isServiceBundled: Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/\(LoomCompilerXPCInterface.bundleName)").path)
    }

    public static func install() {
        guard isServiceBundled else { return }
        shared.installCompiler()
    }

    func installCompiler() {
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

    private func proxy(_ failed: @escaping (Error) -> Void) -> LoomCompileServiceXPC? {
        lock.lock()
        defer { lock.unlock() }
        if connection == nil {
            let c = makeConnection()
            c.remoteObjectInterface = LoomCompilerXPCInterface.service()
            c.invalidationHandler = { [weak self] in self?.reset(throttled: false) }
            c.interruptionHandler = { [weak self] in self?.reset(throttled: false) }
            c.resume()
            connection = c
            connectedAt = Date()
        }
        return connection?.remoteObjectProxyWithErrorHandler(failed) as? LoomCompileServiceXPC
    }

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
        guard let remote = proxy({ _ in response.resolve(nil) }) else { throw LoomCompilation.Failure(message: "The Loom compiler service is unavailable.") }
        let host = LoomCompileModuleHost(modules)
        remote.diagnoseDeveloperPlugin(Data(source.utf8), modules: host, sourceID: sourceID) { response.resolve($0) }
        defer { withExtendedLifetime(host) {} }
        guard let outcome = response.wait(timeout: LoomCompilerXPCInterface.clientTimeout) else {
            reset(throttled: true)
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

    private func reset(throttled: Bool) {
        lock.lock()
        let c = connection
        connection = nil
        let now = Date()
        if throttled || now.timeIntervalSince(connectedAt) < LoomCompilerClient.cooldown {
            cooldownUntil = max(cooldownUntil, max(now, connectedAt).addingTimeInterval(LoomCompilerClient.cooldown))
        }
        lock.unlock()
        c?.invalidate()
    }

    private var coolingDown: Bool {
        lock.lock()
        defer { lock.unlock() }
        return Date() < cooldownUntil
    }

    public func compile(_ source: String, prelude: String?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil, includeTelegramReads: Bool = false) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        let result = try compileRequest(source, prelude: prelude, trust: trust, modules: modules, sourceID: sourceID,
                           includeTelegramReads: includeTelegramReads, plugin: false)
        return (result.document, result.sourceMap)
    }

    public func compileEncoded(_ source: String, prelude: String?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil, includeTelegramReads: Bool = false) throws -> Data {
        try compileReply(source, prelude: prelude, trust: trust, modules: modules, sourceID: sourceID, includeTelegramReads: includeTelegramReads, plugin: false, widget: false).bytes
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
        let document = try Document(data: bytes, limits: trust == .app ? .bundled : DecodeLimits())
        guard let sourceMap = LoomCompilerXPCInterface.decodeSourceMap(map, nodeCount: document.nodes.count, sourceUTF16Count: source.utf16.count),
              let diagnostics = LoomCompilerXPCInterface.decodeWarnings(warnings, source: source) else {
            throw LoomCompilation.Failure(message: "invalid compiler reply")
        }
        let messages = diagnostics.map { LoomCompilation.Failure(message: $0.message, line: $0.line, column: $0.column) }
        if !plugin && !widget { LoomCompilation.lastWarnings = messages }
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
        guard let remote = proxy({ error in
            outcome.resolve(.failure(LoomCompilation.Failure(message: "the Loom compiler service stopped: \(error.localizedDescription)", transient: true)))
        }) else {
            throw LoomCompilation.Failure(message: "the Loom compiler service is unavailable", transient: true)
        }
        let reply: (Data?, Data?, Data?, String?, Int32, Int32) -> Void = { bytes, map, warnings, message, line, column in
            if let bytes, let map, message == nil, line == 0, column == 0 {
                outcome.resolve(.success((bytes, map, warnings)))
            } else if bytes == nil, map == nil, warnings == nil {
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
            reset(throttled: true)
            throw LoomCompilation.Failure(message: "the Loom compiler service timed out", transient: true)
        }
        let (bytes, map, warnings) = try response.get()
        guard bytes.count <= (widget ? LoomWidgetProfile.maximumDocumentBytes : LoomCompilerXPCInterface.maximumDocumentBytes) else { throw LoomCompilation.Failure(message: "the compiled screen is too large") }
        return (bytes, map, warnings)
    }
}

private final class LoomCompileModuleHost: NSObject, LoomCompileModulesXPC {
    private let resolveModule: LoomModuleResolver

    init(_ resolveModule: @escaping LoomModuleResolver) {
        self.resolveModule = resolveModule
    }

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
