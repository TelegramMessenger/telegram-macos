import Foundation
#if os(macOS)
import IsolatedXPC
#else
import IsolatedProcess
#endif
import LoomAssetCore
import LoomAssetHelper
import PlatformServices

public enum LoomAssetHelperService {
    public static func run() -> Never {
        #if os(macOS)
        XPCIsolatedHelper.run(.loomAssets, work: answer)
        #else
        ProcessIsolatedHelper.run(.loomAssets, work: answer)
        #endif
    }

    public static func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        LoomAssetProcessor.answer(request.payload).map(Result.success) ?? .failure(.malformedInput)
    }
}
