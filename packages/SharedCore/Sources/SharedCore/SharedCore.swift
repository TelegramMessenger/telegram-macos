import Foundation

@_silgen_name("OPENSSL_init_crypto")
private func OPENSSL_init_crypto(_ _: UInt64, _ _: OpaquePointer?) -> Int32

private let OPENSSL_INIT_NO_LOAD_CONFIG: UInt64 = 0x00000080
private let OPENSSL_INIT_NO_ATEXIT: UInt64 = 0x00080000

public enum SharedCore {
    public static func initializeOpenSSL() {
        #if os(macOS) && !LOOM_PORTABLE
        _ = OPENSSL_init_crypto(OPENSSL_INIT_NO_ATEXIT | OPENSSL_INIT_NO_LOAD_CONFIG, nil)
        #endif
    }
}
