import AudioDecodeCore
import AudioDecodeHelperCore
import Foundation
import IsolatedXPC
import PlatformServices

public enum AudioDecodeService {
    public static func run() -> Never {
        XPCIsolatedHelper.run(.audioDecode) { request, _ in answer(request.payload) }
    }

    static func answer(_ payload: Data) -> Result<Data, IsolatedFailureCode> {
        guard let request = AudioDecodeRequest(payload: payload) else { return .failure(.malformedInput) }
        do {
            return .success(try AudioDecoder.decode(request.data, fileExtension: request.fileExtension).encoded())
        } catch {
            return .failure((error as? AudioDecodeFailure)?.code ?? .internalError)
        }
    }
}
