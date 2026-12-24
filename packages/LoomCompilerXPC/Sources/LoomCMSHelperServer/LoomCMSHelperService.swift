import Foundation
#if os(macOS)
import IsolatedXPC
#else
import IsolatedProcess
#endif
import LoomAssetHelper
import LoomCMSVerifierServer
import PlatformServices

public enum LoomCMSHelperService {
    public static func run() -> Never {
        #if os(macOS)
        XPCIsolatedHelper.run(.cmsVerifier, work: answer)
        #else
        ProcessIsolatedHelper.run(.cmsVerifier, work: answer)
        #endif
    }

    public static func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        guard let input = LoomCMSRequest(request.payload) else { return .failure(.malformedInput) }
        guard LoomCMSSignature.verify(input.signature, digest: input.digest, certificate: input.certificate),
              let record = LoomCMSSignerExtractor.record(input.signature) else { return .failure(.unsupportedInput) }
        return .success(record.encoded)
    }
}
