import Foundation
#if os(macOS)
import IsolatedXPC
#else
import IsolatedProcess
#endif
import LoomCompilerContract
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
        ProcessIsolatedHelper.run(.loomCompile) { request, _ in answer(request) }
        #endif
    }

    public static func answer(_ request: IsolatedHelperRequest) -> Result<Data, IsolatedFailureCode> {
        _ = registration
        #if os(macOS)
        let shaderError: LoomCompileHelper.ShaderCheck = { LoomShaders.compileError($0) }
        #else
        let shaderError: LoomCompileHelper.ShaderCheck? = nil
        #endif
        return LoomCompileHelper.answer(request, shaderError: shaderError, skins: answerSkin)
    }
}
