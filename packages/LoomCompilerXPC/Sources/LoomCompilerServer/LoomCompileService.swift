import Foundation
import IsolatedXPC
import LoomCompilerContract
import LoomCompilerCore
import LoomTelegram
import LoomUI
import PlatformServices

public enum LoomCompileService {
    private static let registration: Void = LoomTelegramModules.register()

    public static func run() -> Never {
        XPCIsolatedHelper.run(.loomCompile) { request, _ in answer(request) }
    }

    public static func answer(_ request: IsolatedHelperRequest) -> Result<Data, IsolatedFailureCode> {
        _ = registration
        return LoomCompileHelper.answer(request, shaderError: { LoomShaders.compileError($0) }, skins: answerSkin)
    }
}
