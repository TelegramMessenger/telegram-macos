import ClientNative
import Foundation
import PlatformServices
#if os(Linux)
import PlatformLinux
#endif

public enum StartCodeSigning {
    public static func verify(_ signature: Data, of message: Data, algorithm: PlatformSignatureAlgorithm, certificate: Data) -> Bool {
        let kind: Int32 = switch algorithm {
        case .rsaSHA256: 1
        case .ecdsaSHA256: 2
        }
        return pc_verify_x509_signature(kind, [UInt8](signature), signature.count, [UInt8](message), message.count, [UInt8](certificate), certificate.count)
    }

    public static func make() -> PlatformCodeSigning? {
        #if os(Linux)
        return LinuxCodeSigning(verifySignature: verify)
        #else
        return nil
        #endif
    }
}
