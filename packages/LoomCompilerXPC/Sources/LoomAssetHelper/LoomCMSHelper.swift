import Foundation
import LoomAssetWire
import PlatformServices

public extension IsolatedOperationID {
    static let cmsVerify = IsolatedOperationID(rawValue: 1)
}

public extension IsolatedHelper {
    static let cmsVerifier = IsolatedHelper(name: "LoomCMSVerifier", operations: [
        IsolatedOperation(id: .cmsVerify, maximumRequestBytes: LoomCMSRequest.maximumBytes, maximumReplyBytes: LoomCMSRequest.maximumReplyBytes,
                          timeLimit: LoomCMSVerifierInterface.serviceTimeout, validateRequest: { LoomCMSRequest($0) != nil },
                          validateReply: { reply, _ in LoomCMSSignerRecord.decode(reply) != nil }),
    ])
}

public struct LoomCMSRequest: Equatable {
    static let maximumBytes = 12 + 32 + LoomCMSVerifierInterface.maxCertificateBytes + LoomCMSVerifierInterface.maxSignatureBytes
    static let maximumReplyBytes = 9 + LoomCMSSignerRecord.maxSignatureBytes + LoomCMSSignerRecord.maxAttributeBytes

    public let signature: Data
    public let digest: Data
    public let certificate: Data

    public init?(signature: Data, digest: Data, certificate: Data) {
        guard LoomCMSVerifierInterface.acceptable(signature, digest: digest, certificate: certificate) else { return nil }
        self.signature = signature
        self.digest = digest
        self.certificate = certificate
    }

    public init?(_ data: Data) {
        let fields = IsolatedReader.read(data) { reader in
            (try reader.bytes(maximum: LoomCMSVerifierInterface.maxSignatureBytes), try reader.bytes(maximum: 32),
             try reader.bytes(maximum: LoomCMSVerifierInterface.maxCertificateBytes))
        }
        guard let fields else { return nil }
        self.init(signature: fields.0, digest: fields.1, certificate: fields.2)
    }

    public var encoded: Data {
        var writer = IsolatedWriter(capacity: Self.maximumBytes)
        for field in [signature, digest, certificate] { writer.put(field) }
        return writer.data
    }
}

public extension IsolatedService {
    func signerRecord(_ request: LoomCMSRequest) -> LoomCMSSignerRecord? {
        (try? submitAndWait(.cmsVerify, payload: request.encoded, timeout: LoomCMSVerifierInterface.clientTimeout)).flatMap(LoomCMSSignerRecord.decode)
    }
}
