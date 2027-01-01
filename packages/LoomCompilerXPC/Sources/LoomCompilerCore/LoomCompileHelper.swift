import Foundation
import LoomCompiler
import LoomCompilerContract
import LoomApp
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
        var result = Result<Data, IsolatedFailureCode>.failure(.internalError)
        DeepStackWorker.run { result = work() }
        return result
    }

    private static func compile(_ request: LoomCompileRequest, shaderError: ShaderCheck?) -> Result<Data, IsolatedFailureCode> {
        #if APP_STORE
        guard !request.checks else { return .failure(.unsupportedInput) }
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
        let output = LoomSourceCompiler.compile(
            request.source, profile: request.profile, prelude: request.prelude, trust: Int32(request.trust.rawValue),
            modules: request.profile == .widget ? resolver.map(LoomSourceCompiler.widgetModules) : resolver, sourceID: request.sourceID,
            includeTelegramReads: request.includesTelegramReads, shaderError: shaderError, checks: request.checks
        )
        if !missing.isEmpty { return .success(LoomCompileReply.imports(missing).encode()) }
        if let failure = output.failure { return .success(LoomCompileReply.failed(failure).encode()) }
        guard let document = output.bytes, let map = output.map else { return .failure(.internalError) }
        return .success(LoomCompileReply.compiled(document: document, sourceMap: map, warnings: output.warnings).encode())
    }
}

private final class DeepStackWorker {
    private static let lock = NSLock()
    private static var idle: [DeepStackWorker] = []

    private let start = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
    private var work: (() -> Void)?

    static func run(_ work: @escaping () -> Void) {
        let worker = lock.withLock { idle.popLast() } ?? DeepStackWorker()
        worker.work = work
        worker.start.signal()
        worker.done.wait()
        lock.withLock { idle.append(worker) }
    }

    private init() {
        let thread = Thread { [self] in
            while true {
                start.wait()
                autoreleasepool { work?() }
                work = nil
                done.signal()
            }
        }
        thread.stackSize = LoomCompileHelper.stackSize
        thread.qualityOfService = .userInitiated
        thread.start()
    }
}
