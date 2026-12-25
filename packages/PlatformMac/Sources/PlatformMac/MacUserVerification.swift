import LocalAuthentication
import PlatformServices

final class MacUserVerification: PlatformUserVerification {
    private let makeContext: () -> LAContext

    init(makeContext: @escaping () -> LAContext = { LAContext() }) {
        self.makeContext = makeContext
    }

    let isAvailable = true

    var biometry: PlatformBiometry {
        let context = makeContext()
        let isAvailable = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        guard #available(macOS 10.13.2, *) else { return PlatformBiometry(kind: .fingerprint, isAvailable: isAvailable) }
        switch context.biometryType {
        case .touchID: return PlatformBiometry(kind: .fingerprint, isAvailable: isAvailable)
        case .faceID: return PlatformBiometry(kind: .face, isAvailable: isAvailable)
        default: return PlatformBiometry(kind: nil, isAvailable: isAvailable)
        }
    }

    func verify(_ method: PlatformUserVerificationMethod, reason: String, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) -> PlatformObservation {
        let context = makeContext()
        var isActive = true
        let lock = NSLock()
        context.evaluatePolicy(Self.policy(method), localizedReason: reason) { success, error in
            DispatchQueue.main.async {
                guard lock.withLock({ isActive }) else { return }
                completion(success ? .success(()) : .failure(Self.reason(error)))
            }
        }
        return PlatformBlockObservation {
            lock.withLock { isActive = false }
            context.invalidate()
        }
    }

    private static func policy(_ method: PlatformUserVerificationMethod) -> LAPolicy {
        if method == .biometrics, #available(macOS 10.15, *) { return .deviceOwnerAuthenticationWithBiometricsOrWatch }
        return .deviceOwnerAuthentication
    }

    private static func reason(_ error: Error?) -> PlatformUserVerificationError {
        switch (error as? LAError)?.code {
        case .userCancel?, .systemCancel?, .appCancel?: return .cancelled
        case .passcodeNotSet?, .touchIDNotAvailable?, .touchIDNotEnrolled?, .touchIDLockout?: return .unavailable
        default: return .failed
        }
    }
}
