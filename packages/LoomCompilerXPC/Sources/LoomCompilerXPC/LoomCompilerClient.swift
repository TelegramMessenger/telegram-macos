import Foundation
@_spi(CompilerService) import LoomCompilerContract
import LoomCore
import LoomUI

public final class LoomCompilerClient {
    public static let shared = LoomCompilerClient(makeConnection: { NSXPCConnection(serviceName: LoomCompilerXPCInterface.serviceName) })

    public static let cooldown: TimeInterval = 10
    private let connection: LoomCompilerConnection<LoomCompilerXPCTransport>
    var now: () -> Date {
        get { connection.now }
        set { connection.now = newValue }
    }

    public init(makeConnection: @escaping () -> NSXPCConnection) {
        connection = LoomCompilerConnection(cooldown: LoomCompilerClient.cooldown) { LoomCompilerXPCTransport(makeConnection()) }
    }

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

    #if !APP_STORE
    public func parseDeveloperRequest(_ data: Data, reply: @escaping (String?, String?, String?, [String: String]?) -> Void) {
        guard data.count <= 8 << 20, let remote = connection.remote(onError: { _ in reply(nil, nil, nil, nil) }) else {
            reply(nil, nil, nil, nil)
            return
        }
        remote.parseDeveloperRequest(data, reply: reply)
    }
    public func diagnoseDeveloperPlugin(_ source: String, sourceID: String, modules: @escaping LoomModuleResolver) throws -> [[String: Any]] {
        guard LoomPlatform.allows(.user), source.utf8.count <= LoomCompilerXPCInterface.maximumSourceBytes else { throw LoomCompilation.Failure(message: "The Loom compiler is unavailable for this source.") }
        let host = LoomCompileModuleHost(modules)
        let outcome: [[String: String]]? = try withExtendedLifetime(host) {
            try request(coolingDown: "The Loom compiler is unavailable for this source.", unavailable: "The Loom compiler service is unavailable.", timedOut: "The Loom compiler service timed out.", onError: { _ in nil }) { remote, response in
                remote.diagnoseDeveloperPlugin(Data(source.utf8), modules: host, sourceID: sourceID) { response.resolve($0) }
            }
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
        let edit = try JSONEncoder().encode(fields)
        guard data.count <= LoomSkinPackage.maxInput, edit.count <= 1 << 20, LoomPlatform.allows(.user) else { throw LoomCompilation.Failure(message: Self.editorUnavailable) }
        let (bytes, error) = try dataRequest(unavailable: Self.editorUnavailable, timedOut: "Editor timed out.") { remote, reply in
            if screen { remote.editSource(data, edit: edit, reply: reply) } else { remote.editSkin(data, edit: edit, reply: reply) }
        }
        guard let bytes, bytes.count <= LoomSkinPackage.maxInput else {
            throw LoomCompilation.Failure(message: String((error ?? "Invalid editor response").prefix(512)))
        }
        return bytes
    }

    private static let editorUnavailable = "Reduce the input to 2 MiB or retry when the compiler is available."
    private static let skinUnavailable = "Skin too large or compiler unavailable"

    private func dataRequest(unavailable: String, timedOut: String, send: (LoomCompileServiceXPC, @escaping (Data?, String?) -> Void) -> Void) throws -> (Data?, String?) {
        try request(coolingDown: unavailable, unavailable: unavailable, timedOut: timedOut, onError: { _ in (nil, nil) }) { remote, response in
            send(remote) { response.resolve(($0, $1)) }
        }
    }

    private func request<Reply>(coolingDown: String, unavailable: String, timedOut: String, retriesWhenUnavailable: Bool = false, onError: @escaping (Error) -> Reply, send: (LoomCompileServiceXPC, LoomCompilerReply<Reply>) -> Void) throws -> Reply {
        switch connection.request(timeout: LoomCompilerXPCInterface.clientTimeout, onError: onError, send: send) {
        case let .success(reply): return reply
        case .failure(.coolingDown): throw LoomCompilation.Failure(message: coolingDown, transient: retriesWhenUnavailable)
        case .failure(.unavailable): throw LoomCompilation.Failure(message: unavailable, transient: retriesWhenUnavailable)
        case .failure(.timedOut): throw LoomCompilation.Failure(message: timedOut, transient: true)
        }
    }

    public func packSkinFolder(_ files: [String: String]) throws -> Data {
        try editSkin(try JSONEncoder().encode(files), fields: ["layout": "folder"])
    }

    public func skinFolder(_ data: Data) throws -> [String: String] {
        try PropertyListDecoder().decode([String: String].self, from: try editSkin(data, fields: ["export": "folder"]))
    }

    public func compileSkin(_ data: Data, build: Int) throws -> LoomSkinPackage {
        guard data.count <= (data.starts(with: LoomSkinPackage.chainMagic) ? LoomSkinPackage.maxChainInput : LoomSkinPackage.maxInput), LoomPlatform.allows(.user) else { throw LoomCompilation.Failure(message: Self.skinUnavailable) }
        let (bytes, error) = try dataRequest(unavailable: Self.skinUnavailable, timedOut: "Skin compiler timed out") { $0.compileSkin(data, build: build, reply: $1) }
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
        let sourceData = Data(source.utf8)
        let preludeData = prelude.map { Data($0.utf8) }
        let moduleHost = modules.map(LoomCompileModuleHost.init)
        let outcome: Result<LoomCompilerResponse, LoomCompilation.Failure> = try withExtendedLifetime(moduleHost) {
            try request(coolingDown: "the Loom compiler service is restarting", unavailable: "the Loom compiler service is unavailable", timedOut: "the Loom compiler service timed out", retriesWhenUnavailable: true, onError: { error in
                .failure(LoomCompilation.Failure(message: "the Loom compiler service stopped: \(error.localizedDescription)", transient: true))
            }) { remote, response in
                let reply: (Data?, Data?, Data?, String?, Int32, Int32) -> Void = { document, sourceMap, warnings, message, line, column in
                    response.resolve(.success(LoomCompilerResponse(document: document, sourceMap: sourceMap, warnings: warnings, message: message, line: line, column: column)))
                }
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
            }
        }
        let bytes: Data, map: Data, warnings: Data?
        switch try outcome.get() {
        case let .compiled(document, sourceMap, diagnostics): (bytes, map, warnings) = (document, sourceMap, diagnostics)
        case let .failed(message, line, column): throw LoomCompilation.Failure(message: message, line: line, column: column)
        case .malformed: throw LoomCompilation.Failure(message: "invalid compiler reply")
        }
        guard bytes.count <= (widget ? LoomWidgetProfile.maximumDocumentBytes : LoomCompilerXPCInterface.maximumDocumentBytes) else { throw LoomCompilation.Failure(message: "the compiled screen is too large") }
        return (bytes, map, warnings)
    }
}

private final class LoomCompilerXPCTransport: LoomCompilerTransport {
    private let connection: NSXPCConnection

    init(_ connection: NSXPCConnection) { self.connection = connection }

    func start(onInvalidation: @escaping () -> Void) {
        connection.remoteObjectInterface = LoomCompilerXPCInterface.service()
        connection.invalidationHandler = onInvalidation
        connection.interruptionHandler = onInvalidation
        connection.resume()
    }

    func remote(onError: @escaping (Error) -> Void) -> LoomCompileServiceXPC? {
        return connection.remoteObjectProxyWithErrorHandler(onError) as? LoomCompileServiceXPC
    }

    func invalidate() { connection.invalidate() }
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
