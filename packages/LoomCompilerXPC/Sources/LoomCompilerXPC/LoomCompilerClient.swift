import Foundation
@_exported import LoomCompilerContract
import LoomCore
@_spi(LoomTools) import LoomUI
import PlatformServices

public final class LoomCompilerClient {
    public static let shared = LoomCompilerClient()
    public static let retryDelay: TimeInterval = 10

    private let service: () -> IsolatedService

    public init(service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.loomCompile) }) {
        self.service = service
    }

    public static var isServiceBundled: Bool {
        #if os(macOS)
        return FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/\(IsolatedHelper.loomCompile.name).xpc").path)
        #else
        return IsolatedHelper.loomCompile.program() != nil
        #endif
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
        service().submit(.loomDeveloperCall, payload: data, timeout: LoomCompilerXPCInterface.clientTimeout) { result in
            let call = (try? result.get()).flatMap(LoomDeveloperCall.init)
            reply(call?.id, call?.method, call?.token, call?.params)
        }
    }
    #endif

    public func compile(_ source: String, prelude: String?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil, includeTelegramReads: Bool = false) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        let result = try compileRequest(source, prelude: prelude, trust: trust, modules: modules, sourceID: sourceID,
                                        includeTelegramReads: includeTelegramReads, profile: .screen)
        return (result.document, result.sourceMap)
    }

    public func compileEncoded(_ source: String, prelude: String?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil, includeTelegramReads: Bool = false) throws -> Data {
        try compiled(compileRequest(source, prelude: prelude, trust: trust, sourceID: sourceID, includeTelegramReads: includeTelegramReads, profile: .screen), modules: modules).document
    }

    public func editSkin(_ data: Data, fields: [String: String]) throws -> Data { try edit(data, fields: fields, screen: false) }

    private func edit(_ data: Data, fields: [String: String], screen: Bool) throws -> Data {
        guard let request = LoomEditRequest(source: data, fields: try JSONEncoder().encode(fields), maximum: LoomSkinPackage.maxInput),
              LoomPlatform.allows(.user) else { throw LoomCompilation.Failure(message: Self.editorUnavailable) }
        return try edited(screen ? .loomEditSource : .loomEditSkin, request.encode(), maximum: LoomSkinPackage.maxInput,
                          unavailable: Self.editorUnavailable, timedOut: "Editor timed out.")
    }

    private static let editorUnavailable = "Reduce the input to 2 MiB or retry when the compiler is available."
    private static let skinUnavailable = "Skin too large or compiler unavailable"
    private static let invalidReply = LoomCompilation.Failure(message: "invalid compiler reply")

    private func edited(_ operation: IsolatedOperationID, _ payload: Data, maximum: Int, unavailable: String, timedOut: String) throws -> Data {
        let reply = try send(operation, payload, timeout: LoomCompilerXPCInterface.clientTimeout, unavailable: unavailable, timedOut: timedOut)
        switch LoomEditReply.decode(reply, maximum: maximum) {
        case let .success(bytes)?: return bytes
        case let .failure(refusal)?: throw LoomCompilation.Failure(message: refusal.description)
        case nil: throw Self.invalidReply
        }
    }

    private func send(_ operation: IsolatedOperationID, _ payload: Data, timeout: TimeInterval, unavailable: String, timedOut: String) throws -> Data {
        do {
            return try service().submitAndWait(operation, payload: payload, timeout: timeout)
        } catch IsolatedServiceError.timeLimitExceeded, IsolatedServiceError.deadlineExceeded {
            throw LoomCompilation.Failure(message: timedOut, transient: true)
        } catch IsolatedServiceError.invalidReply, IsolatedServiceError.protocolViolation {
            throw Self.invalidReply
        } catch {
            let refused = [.invalidRequest, .rejected(.malformedInput), .rejected(.unsupportedInput)].contains(error as? IsolatedServiceError)
            throw LoomCompilation.Failure(message: unavailable, transient: operation == .loomCompile && !refused)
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
        let bytes = try edited(.loomCompileSkin, LoomSkinRequest(build: build, source: data).encode(), maximum: LoomSkinPackage.maxReply,
                               unavailable: Self.skinUnavailable, timedOut: "Skin compiler timed out")
        return try LoomSkinPackage.compiled(bytes, build: build)
    }

    public func compilePlugin(_ source: String, sourceID: String, modules: @escaping LoomModuleResolver) throws -> Document {
        try compileRequest(source, prelude: nil, trust: .user, modules: modules, sourceID: sourceID, profile: .plugin).document
    }

    public func compileWidget(_ source: String, sourceID: String = "widget", modules: LoomModuleResolver? = nil) throws -> (document: Document, warnings: [LoomCompilation.Failure]) {
        guard source.utf8.count <= LoomWidgetProfile.maximumSourceBytes else { throw LoomCompilation.Failure(message: "widget source exceeds 64 KiB") }
        let result = try compileRequest(source, prelude: nil, trust: .untrusted, modules: modules, sourceID: sourceID, profile: .widget)
        try LoomWidgetProfile.validate(result.document)
        return (result.document, result.warnings)
    }

    private func compileRequest(_ source: String, prelude: String?, trust: LoomTrust, modules: LoomModuleResolver?, sourceID: String?,
                                includeTelegramReads: Bool = false, profile: LoomCompileProfile) throws -> (document: Document, sourceMap: [Int32: Range<Int>], warnings: [LoomCompilation.Failure]) {
        let request = try compileRequest(source, prelude: prelude, trust: trust, sourceID: sourceID, includeTelegramReads: includeTelegramReads, profile: profile)
        let output = try compiled(request, modules: modules)
        var document = try Document(data: output.document, limits: trust == .app ? .bundled : DecodeLimits())
        guard let locations = LoomDebugSymbols.split(output.sourceMap, nodes: document.nodes.count),
              let sourceMap = LoomCompilerXPCInterface.decodeSourceMap(locations.map, nodeCount: document.nodes.count, sourceUTF16Count: source.utf16.count) else { throw Self.invalidReply }
        let file = request.sourceID ?? ""
        let warnings = LoomCompileDiagnostic.located(output.warnings, in: source, file: file).map { Self.failure($0, in: file) }
        if profile == .screen || request.checks { LoomCompilation.lastWarnings = warnings }
        document.symbols = locations.symbols
        return (document, sourceMap, warnings)
    }

    private static func failure(_ row: LoomCompileDiagnostic, in file: String) -> LoomCompilation.Failure {
        LoomCompilation.Failure(message: row.message, line: row.line, column: row.column, file: row.file == file ? nil : row.file, fix: row.fix)
    }

    private func compileRequest(_ source: String, prelude: String?, trust: LoomTrust, sourceID: String?,
                                includeTelegramReads: Bool, profile: LoomCompileProfile) throws -> LoomCompileRequest {
        guard LoomPlatform.allows(trust) else { throw LoomCompilation.Failure(message: LoomPlatform.untrustedContentUnavailable) }
        guard source.utf8.count <= LoomCompilerXPCInterface.maximumSourceBytes else { throw LoomCompilation.Failure(message: "the screen is larger than \(LoomCompilerXPCInterface.maximumSourceBytes / 1024) KB") }
        guard (prelude?.utf8.count ?? 0) <= LoomCompilerXPCInterface.maximumPreludeBytes else { throw LoomCompilation.Failure(message: "the component library is too large") }
        var request = LoomCompileRequest(Data(source.utf8), profile: profile, trust: trust)
        request.prelude = prelude.map { Data($0.utf8) }
        request.sourceID = sourceID
        request.includesTelegramReads = includeTelegramReads
        #if !APP_STORE
        request.checks = LoomCompilation.requestsPerformanceChecks
        #endif
        return request
    }

    private func compiled(_ request: LoomCompileRequest, modules: LoomModuleResolver?) throws -> (document: Data, sourceMap: Data, warnings: [LoomCompileDiagnostic]) {
        switch try reply(to: request, modules: modules) {
        case let .compiled(document, sourceMap, warnings): return (document, sourceMap, warnings)
        case let .failed(row): throw Self.failure(row, in: request.sourceID ?? "")
        case .imports: throw Self.invalidReply
        }
    }

    private func reply(to request: LoomCompileRequest, modules: LoomModuleResolver?) throws -> LoomCompileReply {
        var request = request
        if modules != nil { request.modules = [:] }
        let deadline = ProcessInfo.processInfo.systemUptime + LoomCompilerXPCInterface.clientTimeout
        while true {
            let payload = try send(.loomCompile, request.encode(), timeout: deadline - ProcessInfo.processInfo.systemUptime,
                                   unavailable: "the Loom compiler service is unavailable", timedOut: "the Loom compiler service timed out")
            guard let reply = LoomCompileReply(payload, to: request) else { throw Self.invalidReply }
            guard case let .imports(imports) = reply, let modules else { return reply }
            for item in imports { request.modules?[item] = Self.resolve(item, modules) }
        }
    }

    private static func resolve(_ item: LoomCompileRequest.Import, _ modules: LoomModuleResolver) -> LoomCompileRequest.Module {
        do {
            let module = try modules(item.path, item.importer)
            return module.text.utf8.count <= LoomCompilerXPCInterface.maximumModuleBytes && module.id.utf8.count <= LoomCompileRequest.maximumPathBytes
                ? .source(module) : .refused("the module source is too large")
        } catch {
            return .refused(String(describing: error))
        }
    }
}

extension LoomSkinPackage {
    public func iconSet() -> LoomIconSet? {
        guard let icons, !icons.isEmpty else { return nil }
        return try? LoomIconSet(bytes: [UInt8](icons))
    }
}
