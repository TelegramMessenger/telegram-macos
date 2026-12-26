import Foundation
#if os(macOS)
import IsolatedXPC
#else
import IsolatedProcess
#endif
import LoomCompilerCore
import LoomTelegram
import LoomUI
import PlatformServices

public enum LoomCompileService {
    private static let registration: Void = LoomTelegramModules.register()

    public static func run() -> Never {
        #if os(macOS)
        XPCIsolatedHelper.run(.loomCompile) { request, _ in answer(request) }
        #else
        ProcessIsolatedHelper.run(.loomCompile, prepare: { _ = registration; LoomCompileHelper.prepare() }) { request, _ in answer(request) }
        #endif
    }

    public static func answer(_ request: IsolatedHelperRequest) -> Result<Data, IsolatedFailureCode> {
        _ = registration
        #if os(macOS)
        return LoomCompileHelper.answer(request, shaderError: { LoomShaders.compileError($0) })
        #else
        return LoomCompileHelper.answer(request)
        #endif
    }
}
