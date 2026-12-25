import Foundation

public enum PlatformBiometryKind: Hashable {
    case fingerprint, face
}

public struct PlatformBiometry: Equatable {
    public let kind: PlatformBiometryKind?
    public let isAvailable: Bool

    public init(kind: PlatformBiometryKind?, isAvailable: Bool) {
        self.kind = kind
        self.isAvailable = isAvailable
    }

    public static let none = PlatformBiometry(kind: nil, isAvailable: false)
}

public enum PlatformUserVerificationMethod: Hashable {
    case biometrics, deviceOwner
}

public enum PlatformUserVerificationError: Error, Hashable {
    case unavailable, cancelled, failed
}

public protocol PlatformUserVerification: AnyObject {
    var biometry: PlatformBiometry { get }
    var isAvailable: Bool { get }
    func verify(_ method: PlatformUserVerificationMethod, reason: String, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) -> PlatformObservation
}

public extension PlatformUserVerification {
    var isAvailable: Bool { biometry.isAvailable }
}

package final class PlatformVerificationState<State> {
    private let read: (@escaping (State) -> Void) -> Void
    private let lock = NSLock()
    private var known: State
    private var isRefreshing = false

    package init(_ initial: State, read: @escaping (@escaping (State) -> Void) -> Void) {
        known = initial
        self.read = read
        refresh()
    }

    package var current: State {
        refresh()
        return lock.withLock { known }
    }

    private func refresh() {
        let starts: Bool = lock.withLock {
            defer { isRefreshing = true }
            return !isRefreshing
        }
        guard starts else { return }
        read { [weak self] state in
            guard let self else { return }
            self.lock.withLock { (self.known, self.isRefreshing) = (state, false) }
        }
    }
}

public final class HeadlessUserVerification: PlatformUserVerification {
    public var biometry: PlatformBiometry
    public var results: [PlatformUserVerificationMethod: Result<Void, PlatformUserVerificationError>] = [:]

    public init(biometry: PlatformBiometry = .none) {
        self.biometry = biometry
    }

    public func verify(_ method: PlatformUserVerificationMethod, reason: String, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) -> PlatformObservation {
        let result = results[method] ?? .failure(.unavailable)
        let work = DispatchWorkItem { completion(result) }
        DispatchQueue.main.async(execute: work)
        return PlatformBlockObservation { work.cancel() }
    }
}
