import CryptoKit
import Foundation
import Security

public enum PairingSeal {
    public static let keyAccount = "telegram-pairing-key"
    static let label = Data("dictator.telegram-paired.v1".utf8)

    public static func seal(key: Data) -> String {
        let code = HMAC<SHA256>.authenticationCode(for: label, using: SymmetricKey(data: key))
        return Data(code).base64EncodedString()
    }

    public static func verify(_ seal: String, key: Data?) -> Bool {
        guard let key, let given = Data(base64Encoded: seal) else {
            return false
        }
        return HMAC<SHA256>.isValidAuthenticationCode(given, authenticating: label, using: SymmetricKey(data: key))
    }

    public static func newKey() -> Data? {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return nil
        }
        return Data(bytes)
    }
}

public enum PairingState: String, Equatable {
    case paired
    case unpaired
    case unverified
}

public final class SealKey {
    public enum Read: Equatable {
        case key(Data)
        case missing
        case unavailable(OSStatus)
    }

    private let load: (_ interactive: Bool) -> KeychainRead
    private let store: (String) -> Bool
    private let remove: () -> Bool
    private let lock = NSLock()
    private var cached: Data?

    public init(load: @escaping (_ interactive: Bool) -> KeychainRead, store: @escaping (String) -> Bool, remove: @escaping () -> Bool = { false }) {
        self.load = load
        self.store = store
        self.remove = remove
    }

    public convenience init(secrets: SecretStore, account: String) {
        self.init(load: { interactive in
            secrets.read(account: account, interactive: interactive, owned: true)
        }, store: { value in
            (try? secrets.setOwned(account: account, value: value)) != nil
        }, remove: {
            (try? secrets.removeOwned(account: account)) != nil
        })
    }

    public func forget() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        cached = nil
        return remove()
    }

    public func read(interactive: Bool = false) -> Read {
        lock.lock()
        defer { lock.unlock() }
        return readLocked(interactive: interactive)
    }

    private func readLocked(interactive: Bool) -> Read {
        if let cached {
            return .key(cached)
        }
        switch load(interactive) {
        case let .value(text):
            guard let data = Data(base64Encoded: text), data.count == 32 else {
                return .unavailable(errSecDecode)
            }
            cached = data
            return .key(data)
        case .missing:
            return .missing
        case let .unavailable(status):
            return .unavailable(status)
        }
    }

    public func create(interactive: Bool = false) -> Read {
        lock.lock()
        defer { lock.unlock() }
        let current = readLocked(interactive: interactive)
        guard current == .missing else {
            return current
        }
        guard let fresh = PairingSeal.newKey(), store(fresh.base64EncodedString()) else {
            return .unavailable(errSecIO)
        }
        cached = fresh
        return .key(fresh)
    }

    @discardableResult
    public func rotate() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let fresh = PairingSeal.newKey(), store(fresh.base64EncodedString()) else {
            cached = nil
            return false
        }
        cached = fresh
        return true
    }
}

extension HarnessConfig {
    public mutating func markPaired(seal: String) {
        paired = true
        pairingSeal = seal
    }

    public mutating func markUnpaired() {
        paired = false
        pairingSeal = ""
    }
}

extension Harness {
    var pairingRenewalPending: Bool {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return deferredPairingMigrationValue
        }
        set {
            stateLock.lock()
            deferredPairingMigrationValue = newValue
            stateLock.unlock()
        }
    }

    public func pairingState(_ config: HarnessConfig) -> PairingState {
        guard config.paired else {
            return .unpaired
        }
        if config.pairingSeal.isEmpty {
            return renewUnsealedPairing(config)
        }
        switch pairingKeys.read() {
        case let .key(key):
            return PairingSeal.verify(config.pairingSeal, key: key) ? .paired : .unpaired
        case .missing:
            return .unpaired
        case .unavailable:
            return .unverified
        }
    }

    public func isPaired(_ config: HarnessConfig) -> Bool {
        return pairingState(config) == .paired
    }

    public var isPaired: Bool {
        return isPaired((try? loadConfig()) ?? .default)
    }

    public var pairingStateNow: PairingState {
        return pairingState((try? loadConfig()) ?? .default)
    }

    func pairingSeal() -> String? {
        switch pairingKeys.create() {
        case let .key(key):
            return PairingSeal.seal(key: key)
        case .missing, .unavailable:
            return nil
        }
    }

    public func migratePairingSeal() {
        let config = (try? loadConfig()) ?? .default
        let unsealed = config.paired && config.pairingSeal.isEmpty
        switch pairingKeys.read(interactive: true) {
        case .key:
            return
        case let .unavailable(status):
            journal.log("pairing", "the Keychain can't be read yet (\(status)); the Telegram connection is unverified until it can")
            pairingRenewalPending = unsealed
            return
        case .missing:
            break
        }
        guard case .key = pairingKeys.create(interactive: true) else {
            journal.log("pairing", "couldn't create the pairing key in the Keychain")
            pairingRenewalPending = unsealed
            return
        }
        if unsealed {
            askToRenewPairing()
        }
    }

    private func renewUnsealedPairing(_ config: HarnessConfig) -> PairingState {
        guard pairingRenewalPending else {
            return .unpaired
        }
        switch pairingKeys.read() {
        case .unavailable:
            return .unverified
        case .key:
            pairingRenewalPending = false
            return .unpaired
        case .missing:
            guard case .key = pairingKeys.create() else {
                return .unverified
            }
            askToRenewPairing()
            return .unpaired
        }
    }

    private func askToRenewPairing() {
        pairingRenewalPending = false
        pairingRenewal = true
        pairingRequested = true
        journal.log("pairing", "Telegram was connected before pairing was sealed; it asks to connect again once instead of trusting the old flag")
        notify(onPairingChanged)
    }

    public func endPairingKey() -> Bool {
        for _ in 0 ..< 3 {
            if pairingKeys.rotate() {
                return true
            }
        }
        return pairingKeys.forget()
    }
}
