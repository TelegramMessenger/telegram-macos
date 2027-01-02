import Foundation
import PlatformServices
import TelegramRust

package final class LottieHelper {
    private let step: ([UInt8]) -> [UInt8]?

    package init(step: @escaping ([UInt8]) -> [UInt8]?) { self.step = step }

    package convenience init() {
        let handle = telegram_helper_rules(0, [43], 1).object ?? 0
        self.init(step: { telegram_helper_rules(handle, $0, $0.count).bytes })
    }

    package func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool = { false }) -> Result<Data, IsolatedFailureCode> {
        var input: [UInt8] = [44] + repeatElement(0, count: 8)
        input.append(isCancelled() ? 1 : 0)
        input += stride(from: 24, through: 0, by: -8).map { UInt8(truncatingIfNeeded: request.operation.rawValue >> $0) }
        input += request.payload
        while let reply = step(input), let answer = reply.first {
            switch answer {
            case 0: return .success(Data(reply.dropFirst()))
            case 1: return .failure(reply.dropFirst().first.flatMap { IsolatedFailureCode(rawValue: UInt32($0)) } ?? .internalError)
            case 2 where reply.count == 10:
                input = [44] + reply[1 ..< 9]
                input.append(isCancelled() ? 1 : 0)
            default: return .failure(.internalError)
            }
        }
        return .failure(.internalError)
    }
}
