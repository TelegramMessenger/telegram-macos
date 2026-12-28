import AudioDecodeCore
import AudioDecodeHelperCore
import Foundation
#if os(macOS)
import IsolatedXPC
#else
import IsolatedProcess
#endif
import PlatformServices

public enum AudioDecodeService {
    public static func run() -> Never {
        #if os(macOS)
        XPCIsolatedHelper.run(.audioDecode) { request, _ in answer(request.payload) }
        #else
        ProcessIsolatedHelper.run(.audioDecode) { request, _ in answer(request.payload) }
        #endif
    }

    static func answer(_ payload: Data) -> Result<Data, IsolatedFailureCode> {
        guard let request = AudioDecodeRequest(payload: payload) else { return .failure(.malformedInput) }
        do {
            #if os(macOS)
            return .success(try AudioDecoder.decode(request.data, fileExtension: request.fileExtension).encoded())
            #else
            return .success(try PortableAudioDecoder.encoded(request.data, fileExtension: request.fileExtension))
            #endif
        } catch {
            return .failure((error as? AudioDecodeFailure)?.code ?? .internalError)
        }
    }
}
