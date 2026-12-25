import ClientNative
import PlatformServices

public enum StartCodeSigning {
    public static func make() -> PlatformCodeSigning {
        UnsignedCode { signature, message, algorithm, certificate in
            pc_verify_x509_signature(algorithm == .rsaSHA256 ? 1 : 2, [UInt8](signature), signature.count, [UInt8](message), message.count, [UInt8](certificate), certificate.count)
        }
    }
}
