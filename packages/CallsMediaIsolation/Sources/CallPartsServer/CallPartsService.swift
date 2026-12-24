import CallParts
import CCallParts
import Foundation
#if os(macOS)
import IsolatedXPC
#else
import IsolatedProcess
#endif
import PlatformServices

public enum CallPartsService {
    public static func run() -> Never {
        #if os(macOS)
        XPCIsolatedHelper.run(.callParts) { request, _ in answer(request.operation, request.payload) }
        #else
        ProcessIsolatedHelper.run(.callParts) { request, _ in answer(request.operation, request.payload) }
        #endif
    }

    static func answer(_ operation: IsolatedOperationID, _ part: Data) -> Result<Data, IsolatedFailureCode> {
        let count: Int
        if operation == .callSound {
            count = call_parts_read_sound([UInt8](part), part.count)
        } else {
            guard let header = CallPartHeader(part) else { return .failure(.malformedInput) }
            count = call_parts_read_film(header.container, [UInt8](header.slice), header.slice.count)
        }
        var bytes = [UInt8](repeating: 0, count: count)
        return count > 0 && call_parts_copy_answer(&bytes, count) == count ? .success(Data(bytes)) : .failure(.unsupportedInput)
    }
}
