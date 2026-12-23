import Foundation
import IsolatedXPC
import LoomAssetHelper
import LoomCMSVerifierServer
import PlatformServices

public enum LoomCMSHelperService {
    public static func run() -> Never { XPCIsolatedHelper.run(.cmsVerifier, work: answer) }

    public static func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        guard let input = LoomCMSRequest(request.payload) else { return .failure(.malformedInput) }
        guard LoomCMSVerifier.verifySignature(input.signature, digest: input.digest, certificate: input.certificate),
              let record = LoomCMSSignerExtractor.record(input.signature) else { return .failure(.unsupportedInput) }
        return .success(record.encoded)
    }
}
