import Foundation
import LoomApp
import PlatformServices

public enum LoomCompileProfile: UInt8 {
    case screen = 1, plugin, widget, page

    public var trustCeiling: LoomTrust {
        switch self {
        case .screen, .page: return .app
        case .plugin: return .user
        case .widget: return .untrusted
        }
    }
}

public struct LoomCompileRequest {
    public struct Import: Hashable {
        public let path: String
        public let importer: String?

        public init(path: String, importer: String?) {
            self.path = path
            self.importer = importer
        }
    }

    public enum Module {
        case source(LoomModuleSource)
        case refused(String)
    }

    static let maximumImports = 256
    public static let maximumPathBytes = 4096
    static let maximumBytes = 24 << 20

    public let source: Data
    public let profile: LoomCompileProfile
    public let trust: LoomTrust
    public var prelude: Data?
    public var sourceID: String?
    public var includesTelegramReads = false
    public var checks = false
    public var modules: [Import: Module]?

    public init(_ source: Data, profile: LoomCompileProfile = .screen, trust: LoomTrust? = nil) {
        self.source = source
        self.profile = profile
        self.trust = trust ?? profile.trustCeiling
    }

    public init?(_ payload: Data) {
        let decoded: LoomCompileRequest? = IsolatedReader.read(payload) { reader in
            let profile: LoomCompileProfile = try reader.raw(), trust: LoomTrust = try reader.raw()
            let flags = (reads: try reader.bool(), checks: try reader.bool())
            let maximumSource = profile == .widget ? LoomWidgetProfile.maximumSourceBytes : LoomCompilerXPCInterface.maximumSourceBytes
            var request = LoomCompileRequest(try reader.slice(maximum: maximumSource), profile: profile, trust: trust)
            request.includesTelegramReads = flags.reads
            request.checks = flags.checks
            request.prelude = try reader.optional { try $0.slice(maximum: LoomCompilerXPCInterface.maximumPreludeBytes) }
            request.sourceID = try reader.optional { try $0.string(maximum: Self.maximumPathBytes) }
            let entries = try reader.optional { try $0.array(maximum: Self.maximumImports, Self.readModule) }
            request.modules = try entries.map { try Dictionary($0) { _, _ in throw IsolatedFailureCode.malformedInput } }
            try reader.check(trust <= profile.trustCeiling && (profile == .screen || profile == .page || request.prelude == nil))
            return request
        }
        guard let decoded else { return nil }
        self = decoded
    }

    public func encode() -> Data {
        var writer = IsolatedWriter(capacity: source.count + (prelude?.count ?? 0) + 1024)
        writer.put(profile.rawValue)
        writer.put(trust.rawValue)
        writer.put(includesTelegramReads)
        writer.put(checks)
        writer.put(source)
        writer.put(prelude) { $0.put($1) }
        writer.put(sourceID) { $0.put($1) }
        writer.put(modules) { writer, modules in
            writer.put(Array(modules)) { writer, entry in
                entry.key.write(to: &writer)
                switch entry.value {
                case let .source(module):
                    writer.put(true)
                    writer.put(module.id)
                    writer.put(module.text)
                case let .refused(message):
                    writer.put(false)
                    writer.put(LoomCompilerXPCInterface.boundedDiagnostic(message))
                }
            }
        }
        return writer.data
    }

    private static func readModule(_ reader: inout IsolatedReader) throws -> (Import, Module) {
        let key = try Import(&reader)
        guard try reader.bool() else { return (key, .refused(try reader.string(maximum: LoomCompilerXPCInterface.maximumDiagnosticBytes))) }
        let id = try reader.string(maximum: maximumPathBytes)
        return (key, .source(LoomModuleSource(id: id, text: try reader.string(maximum: LoomCompilerXPCInterface.maximumModuleBytes))))
    }

    fileprivate func mayImport(_ item: Import) -> Bool {
        guard let modules, modules[item] == nil else { return false }
        return item.importer == sourceID || modules.values.contains {
            if case let .source(module) = $0 { return module.id == item.importer }
            return false
        }
    }
}

private extension LoomCompileRequest.Import {
    init(_ reader: inout IsolatedReader) throws {
        self.init(path: try reader.string(maximum: LoomCompileRequest.maximumPathBytes),
                  importer: try reader.optional { try $0.string(maximum: LoomCompileRequest.maximumPathBytes) })
    }

    func write(to writer: inout IsolatedWriter) {
        writer.put(path)
        writer.put(importer) { $0.put($1) }
    }
}

public struct LoomCompileDiagnostic: Equatable {
    public let isError: Bool
    public let file: String
    public let line: Int
    public let column: Int
    public let message: String
    public let fix: LoomSourceFix?

    static let maximumEdits = 64
    static let maximumEditBytes = 16 << 10

    public init(isError: Bool, file: String, line: Int, column: Int, message: String, fix: LoomSourceFix? = nil) {
        self.isError = isError
        self.file = file
        self.line = min(max(0, line), LoomCompilerXPCInterface.maximumModuleBytes)
        self.column = min(max(0, column), LoomCompilerXPCInterface.maximumModuleBytes)
        self.message = LoomCompilerXPCInterface.boundedDiagnostic(message)
        self.fix = fix.flatMap { fix in
            fix.edits.count <= Self.maximumEdits && fix.edits.reduce(0) { $0 + $1.old.utf8.count + $1.new.utf8.count } <= Self.maximumEditBytes ? fix : nil
        }
    }

    public static func located(_ rows: [LoomCompileDiagnostic], in source: String, file: String) -> [LoomCompileDiagnostic] {
        guard !rows.isEmpty else { return [] }
        let lines = source.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
        return rows.filter { row in
            guard row.line > 0, row.column > 0 else { return row.line == row.column }
            return row.file != file || row.line <= lines.count && row.column <= lines[row.line - 1].count + 1
        }
    }

    fileprivate init(_ reader: inout IsolatedReader) throws {
        let positions = 0 ... UInt32(LoomCompilerXPCInterface.maximumModuleBytes)
        self.init(isError: try reader.bool(), file: try reader.string(maximum: LoomCompileRequest.maximumPathBytes),
                  line: Int(try reader.integer(in: positions)), column: Int(try reader.integer(in: positions)),
                  message: try reader.string(maximum: LoomCompilerXPCInterface.maximumDiagnosticBytes),
                  fix: try reader.optional { LoomSourceFix(try $0.array(maximum: Self.maximumEdits) { reader in
                      .init(offset: Int(try reader.integer(in: 0 ... UInt32(LoomCompilerXPCInterface.maximumSourceBytes))),
                            old: try reader.string(maximum: Self.maximumEditBytes), new: try reader.string(maximum: Self.maximumEditBytes))
                  }) })
    }

    fileprivate func write(to writer: inout IsolatedWriter) {
        writer.put(isError)
        writer.put(file)
        writer.put(UInt32(line))
        writer.put(UInt32(column))
        writer.put(message)
        writer.put(fix?.edits) { writer, edits in
            writer.put(edits) { writer, edit in
                writer.put(UInt32(clamping: edit.offset))
                writer.put(edit.old)
                writer.put(edit.new)
            }
        }
    }
}

public enum LoomCompileReply: Equatable {
    case compiled(document: Data, sourceMap: Data, warnings: [LoomCompileDiagnostic])
    case failed(LoomCompileDiagnostic)
    case imports([LoomCompileRequest.Import])

    static let maximumMapBytes = 12 << 20
    static let maximumBytes = LoomCompilerXPCInterface.maximumDocumentBytes + maximumMapBytes + (1 << 20)

    public init?(_ payload: Data, to request: LoomCompileRequest) {
        let decoded: LoomCompileReply? = IsolatedReader.read(payload) { reader in
            switch try reader.integer(UInt8.self) {
            case 1:
                let maximum = request.profile == .widget ? LoomWidgetProfile.maximumDocumentBytes : LoomCompilerXPCInterface.maximumDocumentBytes
                return .compiled(document: try reader.bytes(maximum: maximum), sourceMap: try reader.bytes(maximum: Self.maximumMapBytes),
                                 warnings: try reader.array(maximum: LoomCompilerXPCInterface.maximumWarnings) { try LoomCompileDiagnostic(&$0) })
            case 2:
                return .failed(try LoomCompileDiagnostic(&reader))
            case 3:
                let imports = try reader.array(maximum: LoomCompileRequest.maximumImports) { try LoomCompileRequest.Import(&$0) }
                try reader.check(!imports.isEmpty && Set(imports).count == imports.count && imports.allSatisfy(request.mayImport)
                    && imports.count + (request.modules?.count ?? 0) <= LoomCompileRequest.maximumImports)
                return .imports(imports)
            default: throw IsolatedFailureCode.malformedInput
            }
        }
        guard let decoded else { return nil }
        self = decoded
    }

    public func encode() -> Data {
        var writer = IsolatedWriter()
        switch self {
        case let .compiled(document, sourceMap, warnings):
            writer.put(UInt8(1))
            writer.put(document)
            writer.put(sourceMap)
            writer.put(warnings) { $1.write(to: &$0) }
        case let .failed(diagnostic):
            writer.put(UInt8(2))
            diagnostic.write(to: &writer)
        case let .imports(imports):
            writer.put(UInt8(3))
            writer.put(imports) { $1.write(to: &$0) }
        }
        return writer.data
    }
}

public enum LoomEditReply {
    public static func encode(_ result: Result<Data, Error>) -> Data {
        var writer = IsolatedWriter()
        switch result {
        case let .success(bytes):
            writer.put(true)
            writer.put(bytes)
        case let .failure(error):
            writer.put(false)
            writer.put(LoomCompilerXPCInterface.boundedDiagnostic(String(describing: error)))
        }
        return writer.data
    }

    public static func decode(_ payload: Data, maximum: Int) -> Result<Data, LoomCompileRefusal>? {
        IsolatedReader.read(payload) { reader in
            guard try reader.bool() else { return .failure(LoomCompileRefusal(try reader.string(maximum: LoomCompilerXPCInterface.maximumDiagnosticBytes))) }
            return .success(try reader.bytes(maximum: maximum))
        }
    }
}

public struct LoomCompileRefusal: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

public struct LoomEditRequest {
    public let source: Data
    public let fields: Data

    public init?(source: Data, fields: Data, maximum: Int) {
        guard source.count <= maximum, fields.count <= LoomCompilerXPCInterface.maximumEditBytes else { return nil }
        self.source = source
        self.fields = fields
    }

    public init?(_ payload: Data, maximum: Int) {
        guard let decoded: (Data, Data) = IsolatedReader.read(payload, {
            (try $0.bytes(maximum: maximum), try $0.bytes(maximum: LoomCompilerXPCInterface.maximumEditBytes))
        }) else { return nil }
        self.init(source: decoded.0, fields: decoded.1, maximum: maximum)
    }

    public func encode() -> Data { IsolatedWriter.write(capacity: source.count + fields.count + 8) { $0.put(source); $0.put(fields) } }
}

public struct LoomSkinRequest {
    public let build: Int
    public let source: Data

    public init(build: Int, source: Data) {
        self.build = build
        self.source = source
    }

    public init?(_ payload: Data) {
        guard let decoded: (Int64, Data) = IsolatedReader.read(payload, {
            (try $0.integer(), try $0.bytes(maximum: LoomCompilerXPCInterface.maximumSkinChainBytes))
        }) else { return nil }
        self.init(build: Int(decoded.0), source: decoded.1)
    }

    public func encode() -> Data { IsolatedWriter.write(capacity: source.count + 12) { $0.put(Int64(build)); $0.put(source) } }
}

public struct LoomDeveloperCall: Decodable, Equatable {
    public static let maximumBytes = 8 << 20
    public let v: Int
    public let id, method: String
    public let token: String?
    public let params: [String: String]

    public init(id: String, method: String, token: String?, params: [String: String]) {
        v = 1
        self.id = id
        self.method = method
        self.token = token
        self.params = params
    }

    public init?(_ payload: Data) {
        guard let decoded: LoomDeveloperCall = IsolatedReader.read(payload, { reader in
            let id = try reader.string(maximum: 64), method = try reader.string(maximum: 32), token = try reader.optional { try $0.string(maximum: 64) }
            let params = try reader.array(maximum: 4) { (try $0.string(maximum: 16), try $0.string(maximum: Self.maximumBytes)) }
            return LoomDeveloperCall(id: id, method: method, token: token,
                                     params: try Dictionary(params) { _, _ in throw IsolatedFailureCode.malformedInput })
        }), decoded.isValid else { return nil }
        self = decoded
    }

    public var isValid: Bool {
        v == 1 && (1 ... 64).contains(id.utf8.count) && method.utf8.count <= 32 && (token?.utf8.count ?? 0) <= 64
            && params.count <= 4 && params.keys.allSatisfy { $0.utf8.count <= 16 }
    }

    public func encode() -> Data {
        var writer = IsolatedWriter()
        writer.put(id)
        writer.put(method)
        writer.put(token) { $0.put($1) }
        writer.put(Array(params)) { writer, entry in
            writer.put(entry.key)
            writer.put(entry.value)
        }
        return writer.data
    }
}

public extension IsolatedOperationID {
    static let loomCompile = IsolatedOperationID(rawValue: 1)
    static let loomEditSource = IsolatedOperationID(rawValue: 2)
    static let loomEditSkin = IsolatedOperationID(rawValue: 3)
    static let loomCompileSkin = IsolatedOperationID(rawValue: 4)
    static let loomDeveloperCall = IsolatedOperationID(rawValue: 5)
}

public extension IsolatedHelper {
    static let loomCompile = IsolatedHelper(name: "LoomCompileService", operations: [
        IsolatedOperation(id: .loomCompile, maximumRequestBytes: LoomCompileRequest.maximumBytes, maximumReplyBytes: LoomCompileReply.maximumBytes,
                          timeLimit: LoomCompilerXPCInterface.requestWatchdog, validateRequest: { LoomCompileRequest($0) != nil },
                          validateReply: { reply, request in LoomCompileRequest(request).flatMap { LoomCompileReply(reply, to: $0) } != nil }),
        edit(.loomEditSource, maximum: LoomCompilerXPCInterface.maximumSourceBytes),
        edit(.loomEditSkin, maximum: LoomCompilerXPCInterface.maximumSkinBytes),
        IsolatedOperation(id: .loomCompileSkin, maximumRequestBytes: LoomCompilerXPCInterface.maximumSkinChainBytes + 12,
                          maximumReplyBytes: LoomCompilerXPCInterface.maximumSkinReplyBytes + 5, timeLimit: LoomCompilerXPCInterface.requestWatchdog,
                          validateRequest: { LoomSkinRequest($0) != nil },
                          validateReply: { reply, _ in LoomEditReply.decode(reply, maximum: LoomCompilerXPCInterface.maximumSkinReplyBytes) != nil }),
        IsolatedOperation(id: .loomDeveloperCall, maximumRequestBytes: LoomDeveloperCall.maximumBytes, maximumReplyBytes: LoomDeveloperCall.maximumBytes + 1024,
                          timeLimit: LoomCompilerXPCInterface.requestWatchdog, validateRequest: { !$0.isEmpty },
                          validateReply: { reply, _ in LoomDeveloperCall(reply) != nil }),
    ], maximumConcurrentRequests: 4, files: ["LoomTelegram_LoomTelegram.resources", "Loom_LoomCompiler.resources"])

    private static func edit(_ id: IsolatedOperationID, maximum: Int) -> IsolatedOperation {
        IsolatedOperation(id: id, maximumRequestBytes: maximum + LoomCompilerXPCInterface.maximumEditBytes + 8,
                          maximumReplyBytes: LoomCompilerXPCInterface.maximumSkinBytes + 5, timeLimit: LoomCompilerXPCInterface.requestWatchdog,
                          validateRequest: { LoomEditRequest($0, maximum: maximum) != nil },
                          validateReply: { reply, _ in LoomEditReply.decode(reply, maximum: LoomCompilerXPCInterface.maximumSkinBytes) != nil })
    }
}
