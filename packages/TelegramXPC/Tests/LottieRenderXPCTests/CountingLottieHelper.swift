import Foundation
import LottieRenderCore
import PlatformServices

final class CountingLottieHelper {
    private let helper = LottieHelper()
    private let lock = NSLock()
    private var open = 0

    var instanceCount: Int { lock.withLock { open } }

    func answer(_ request: IsolatedHelperRequest) -> Result<Data, IsolatedFailureCode> {
        let result = helper.answer(request)
        if case .success = result, let operation = LottieOperation(request.operation), operation == .open || operation == .close {
            lock.withLock { open += operation == .open ? 1 : -1 }
        }
        return result
    }
}
