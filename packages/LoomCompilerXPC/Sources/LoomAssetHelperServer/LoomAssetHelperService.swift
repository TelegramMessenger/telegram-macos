import Foundation
import IsolatedXPC
import LoomAssetCore
import LoomAssetHelper
import PlatformServices

public enum LoomAssetHelperService {
    public static func run() -> Never { XPCIsolatedHelper.run(.loomAssets, work: answer) }

    public static func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        LoomAssetProcessor.answer(request.payload).map(Result.success) ?? .failure(.malformedInput)
    }
}
