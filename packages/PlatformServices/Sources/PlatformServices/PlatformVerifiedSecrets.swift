import Foundation

public enum PlatformVerifiedSecretStore: Hashable {
    case current, legacy
}

public protocol PlatformVerifiedSecretReader: AnyObject {
    func read(service: String, account: String, store: PlatformVerifiedSecretStore) throws -> Data?
    func stopAsking()
}

public protocol PlatformVerifiedSecrets: AnyObject {
    func contains(service: String, account: String, store: PlatformVerifiedSecretStore) -> Bool?
    func makeReader(reason: String?) -> PlatformVerifiedSecretReader
    func save(_ secret: Data, service: String, account: String) throws
    func remove(service: String, account: String) throws
}

public extension PlatformServicing {
    var verifiedSecrets: PlatformVerifiedSecrets { SecretsBehindVerification(secrets: secrets, verification: userVerification) }
}

public final class SecretsBehindVerification: PlatformVerifiedSecrets {
    private let secrets: PlatformSecrets
    private let verification: PlatformUserVerification

    public init(secrets: PlatformSecrets, verification: PlatformUserVerification) {
        (self.secrets, self.verification) = (secrets, verification)
    }

    public func contains(service: String, account: String, store: PlatformVerifiedSecretStore) -> Bool? {
        guard store == .current else { return false }
        return (try? secrets.accounts(service: service))?.contains(account)
    }

    public func makeReader(reason: String?) -> PlatformVerifiedSecretReader {
        VerifyingSecretReader(secrets: secrets, verification: verification, reason: reason ?? "")
    }

    public func save(_ secret: Data, service: String, account: String) throws {
        guard try !secrets.replace(secret, service: service, account: account) else { return }
        try secrets.add(secret, service: service, account: account)
    }

    public func remove(service: String, account: String) throws {
        try secrets.remove(service: service, account: account)
    }
}

private final class VerifyingSecretReader: PlatformVerifiedSecretReader {
    private let secrets: PlatformSecrets
    private let verification: PlatformUserVerification
    private let reason: String
    private let lock = NSLock(), verifyLock = NSLock()
    private var isVerified = false, asks = true

    init(secrets: PlatformSecrets, verification: PlatformUserVerification, reason: String) {
        (self.secrets, self.verification, self.reason) = (secrets, verification, reason)
    }

    func read(service: String, account: String, store: PlatformVerifiedSecretStore) throws -> Data? {
        guard store == .current, try secrets.accounts(service: service).contains(account) else { return nil }
        try verify()
        return try secrets.read(service: service, account: account)
    }

    func stopAsking() { lock.withLock { asks = false } }

    private func verify() throws {
        verifyLock.lock()
        defer { verifyLock.unlock() }
        guard let mayAsk = lock.withLock({ isVerified ? nil : asks && !Thread.isMainThread }) else { return }
        guard mayAsk else { throw PlatformSecretsError.failed }
        var answer = Result<Void, PlatformUserVerificationError>.failure(.failed)
        let answered = DispatchSemaphore(value: 0)
        let request = verification.verify(.biometrics, reason: reason) { answer = $0; answered.signal() }
        answered.wait()
        request.cancel()
        switch answer {
        case .success: lock.withLock { isVerified = true }
        case .failure(.cancelled): throw PlatformSecretsError.cancelled
        case .failure(.unavailable): throw PlatformSecretsError.unavailable
        case .failure(.failed): throw PlatformSecretsError.failed
        }
    }
}
