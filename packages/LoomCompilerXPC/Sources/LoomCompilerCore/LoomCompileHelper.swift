import Foundation
import LoomCompiler
import LoomCompilerContract
import LoomCore
import LoomTelegram
import LoomTelegramAddons
import PlatformServices

public enum LoomCompileHelper {
    public typealias ShaderCheck = (Document) -> (message: String, line: Int, column: Int)?
    static let stackSize = 64 << 20

    public static func prepare() {
        _ = LoomTelegramLibraries.declarations
        _ = LoomAddonPrelude.source
        LoomBuiltinModules.names.forEach { _ = LoomBuiltinModules.text($0) }
    }

    public static func answer(_ request: IsolatedHelperRequest, shaderError: ShaderCheck? = nil) -> Result<Data, IsolatedFailureCode> {
        switch request.operation {
        case .loomCompile:
            return LoomCompileRequest(request.payload).map { input in onDeepStack { compile(input, shaderError: shaderError) } } ?? .failure(.malformedInput)
        case .loomEditSource:
            guard let input = LoomEditRequest(request.payload, maximum: LoomCompilerXPCInterface.maximumSourceBytes),
                  let text = String(data: input.source, encoding: .utf8),
                  let fields = try? JSONDecoder().decode([String: String].self, from: input.fields) else { return .failure(.malformedInput) }
            return onDeepStack { .success(LoomEditReply.encode(Result { Data(try LoomElementSource.edit(text, fields).utf8) })) }
        case .loomDeveloperCall:
            #if APP_STORE
            return .failure(.unsupportedInput)
            #else
            guard let call = try? JSONDecoder().decode(LoomDeveloperCall.self, from: request.payload), call.isValid else { return .failure(.malformedInput) }
            return .success(call.encode())
            #endif
        default:
            return onDeepStack { answerSkin(request) }
        }
    }

    private static func onDeepStack(_ work: @escaping () -> Result<Data, IsolatedFailureCode>) -> Result<Data, IsolatedFailureCode> {
        let done = DispatchSemaphore(value: 0)
        var result = Result<Data, IsolatedFailureCode>.failure(.internalError)
        let thread = Thread {
            result = work()
            done.signal()
        }
        thread.stackSize = stackSize
        thread.qualityOfService = .userInitiated
        thread.start()
        done.wait()
        return result
    }

    private static func compile(_ request: LoomCompileRequest, shaderError: ShaderCheck?) -> Result<Data, IsolatedFailureCode> {
        #if APP_STORE
        guard !request.diagnoses else { return .failure(.unsupportedInput) }
        #endif
        var missing: [LoomCompileRequest.Import] = []
        var resolver: LoomModuleResolver?
        if let modules = request.modules {
            resolver = { path, importer in
                let item = LoomCompileRequest.Import(path: path, importer: importer)
                switch modules[item] {
                case let .source(module)?: return module
                case let .refused(message)?: throw LoomCompileRefusal(message)
                case nil:
                    if !missing.contains(item) { missing.append(item) }
                    return LoomModuleSource(id: "missing:\(missing.count)", text: "let missing\(missing.count) = 0")
                }
            }
        }
        var diagnostics: [LoomCompileDiagnostic] = []
        let main = request.sourceID ?? ""
        let output = LoomSourceCompiler.compile(
            request.source, profile: request.profile, prelude: request.prelude, trust: Int32(request.trust.rawValue),
            modules: request.profile == .widget ? resolver.map(LoomSourceCompiler.widgetModules) : resolver, sourceID: request.sourceID,
            includeTelegramReads: request.includesTelegramReads, shaderError: shaderError
        ) { severity, file, line, column, message in
            let file = file.flatMap { $0.utf8.count <= LoomCompileRequest.maximumPathBytes ? $0 : nil } ?? main
            diagnostics.append(LoomCompileDiagnostic(isError: severity == "error", file: file, line: line, column: column, message: message))
        }
        if !missing.isEmpty { return .success(LoomCompileReply.imports(missing).encode()) }
        let failure = output.message.map {
            LoomCompileDiagnostic(isError: true, file: main, line: Int(output.line), column: Int(output.column), message: $0)
        }
        if request.diagnoses {
            if let failure, diagnostics.last?.isError != true { diagnostics.append(failure) }
            return .success(LoomCompileReply.diagnosed(diagnostics).encode())
        }
        if let failure { return .success(LoomCompileReply.failed(failure).encode()) }
        guard let document = output.bytes, let map = output.map else { return .failure(.internalError) }
        return .success(LoomCompileReply.compiled(document: document, sourceMap: map, warnings: output.warnings).encode())
    }
}
