import Foundation
import IsolatedXPC
import HelperBootstrap
import LottieRenderCore
import PlatformServices

public enum LottieRenderService {
    public static func run() -> Never {
        let helper = LottieHelper()
        XPCIsolatedHelper.run(.lottieRender, prepare: warmUp, willServe: { _ = helper_bootstrap_drop() }) { request, isCancelled in
            #if DEBUG
            if LottieOperation(request.operation) == .bootstrapStatus { return .success(bootstrapStatus()) }
            #endif
            return helper.answer(request, isCancelled: isCancelled)
        }
    }

    private static func warmUp() {
        helper_bootstrap_prepare("LottieRenderService", true)
    }

    #if DEBUG
    private static func bootstrapStatus() -> Data {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = helper_bootstrap_report(&buffer, buffer.count)
        return Data(buffer.prefix(length).map { UInt8(bitPattern: $0) })
    }
    #endif
}
