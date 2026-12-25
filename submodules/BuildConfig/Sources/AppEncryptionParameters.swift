import Foundation
import PlatformServices

public final class AppEncryptionParameters {
    fileprivate typealias Files = PlatformFiles
    fileprivate typealias Envelope = DatabaseKeyEnvelope

    fileprivate enum PendingState {
        case none, resolved, aborted, undecided, invalid
    }

    fileprivate struct SealedKey {
        let envelope: Envelope
        let key: [UInt8]
    }

    private static let monitor = NSRecursiveLock()
    private static let creationBackoff: TimeInterval = 60
    private static let defaultEnvelopeKeyLimit = 8
    private static let guardPrefix = ".tempkeyEncrypted.guard-"
    private static let existingProfilePrefixes = ["account-", ".tempkeyEncrypted.writing-", ".tempkeyEncrypted.v2.writing-", guardPrefix]

    private static var transactionResolver: (() -> String?)?
    private static var deviceKeyProvider: ((String, Bool) -> DatabaseDeviceKey)?
    private static var ownsDeviceKey = false
    private static var creationFailures: [String: Date] = [:]
    private static var defaultEnvelopeKeys: [[UInt8]: [UInt8]] = [:]

    private let rootPath: String
    private let root: URL
    private var envelopeKeys: [[UInt8]: [UInt8]] = [:]
    private var legacyDigest: [UInt8]?
    private var authorizedLegacyEnvelope: [UInt8]?
    private var authorizedLegacyPlainIdentifier: String?
    private var migrationEnvelope: [UInt8]?
    private var resolvedEnvelope: [UInt8]?
    private var undecidedEnvelope: [UInt8]?
    private var usesDefaultPasscode = false
    private var readOnlyAccess = false
    private var heldDeviceKey: [UInt8]?
    private var operationDeviceKey: DatabaseDeviceKey?

    public init(path: String) {
        rootPath = path
        root = URL(fileURLWithPath: path, isDirectory: true)
        initializeStorage()
    }

    public static func defaultKey() -> String { "no-matter-key" }

    public static func setTransactionResolver(_ resolver: @escaping () -> String?) {
        synchronized { transactionResolver = resolver }
    }

    public static func keyDerivationCount() -> UInt {
        synchronized { DatabaseKeyCrypto.derivations }
    }

    public static func setDeviceKeyProvider(_ provider: ((String, Bool) -> DatabaseDeviceKey)?, owner: Bool) {
        synchronized {
            deviceKeyProvider = provider
            ownsDeviceKey = provider != nil && owner
            creationFailures = [:]
        }
    }

    public static func accountsMetadataEncryption(withPath path: String, status: inout DatabaseDeviceKeyStatus) -> DeviceSpecificEncryptionParameters? {
        synchronized {
            let device = deviceKey(path, create: false)
            status = device?.status ?? .unavailable
            guard let key = device?.bytes else { return nil }
            let result = DeviceSpecificEncryptionParameters()
            result.key = Data(DatabaseKeyCrypto.authenticate("telegram.accounts-metadata.v1", key: key))
            result.salt = Data(DatabaseKeyCrypto.authenticate("telegram.accounts-metadata.salt.v1", key: key).prefix(16))
            return result
        }
    }

    public func retryAccess() {
        Self.synchronized {
            clearCredentials()
            Self.creationFailures[rootPath] = nil
            initializeStorage()
        }
    }

    @discardableResult public func adoptCredentials(from other: AppEncryptionParameters) -> Bool {
        guard other !== self else { return true }
        return Self.synchronized {
            guard (other.rootPath as NSString).standardizingPath == (rootPath as NSString).standardizingPath else { return false }
            envelopeKeys = other.envelopeKeys
            legacyDigest = other.legacyDigest
            authorizedLegacyEnvelope = other.authorizedLegacyEnvelope
            authorizedLegacyPlainIdentifier = other.authorizedLegacyPlainIdentifier
            migrationEnvelope = other.migrationEnvelope
            resolvedEnvelope = nil
            undecidedEnvelope = nil
            usesDefaultPasscode = other.usesDefaultPasscode
            return true
        }
    }

    public func applyPasscode(_ passcode: String) {
        Self.synchronized {
            clearCredentials()
            _ = locked(allowReadOnly: true) { configureCredentials(passcode) }
        }
    }

    public func decrypt() -> DeviceSpecificEncryptionParameters? {
        let opened = locked(allowReadOnly: true) { () -> [UInt8]? in
            guard let plain = plain() else { return nil }
            _ = prepareStorage(plain)
            return plain
        }
        guard case let plain?? = opened else { return nil }
        let result = DeviceSpecificEncryptionParameters()
        result.key = Data(plain[0 ..< 32])
        result.salt = Data(plain[32 ..< 48])
        if plain.count == Envelope.rotatingPlainLength {
            result.previousKey = Data(plain[48 ..< 80])
            result.previousSalt = Data(plain[80 ..< 96])
        }
        return result
    }

    public func status() -> AppEncryptionStatus {
        locked(allowReadOnly: true) { currentStatus() } ?? .databaseUnavailable
    }

    public func rotationRequested() -> Bool {
        locked(allowReadOnly: true) {
            guard let plain = plain() else { return false }
            return [resolvedEnvelope, currentEnvelope(), undecidedEnvelope].contains { Envelope($0)?.isRotationRequested == true && open($0) == plain }
        } ?? false
    }

    @discardableResult public func beginRotation() -> Bool {
        reseal({ $0.count == Envelope.plainLength ? DatabaseKeyCrypto.random(Envelope.plainLength) + $0 : nil }, flags: { $0.intersection(.protected) })
    }

    @discardableResult public func finishRotation() -> Bool {
        reseal({ $0.count == Envelope.rotatingPlainLength ? Array($0.prefix(Envelope.plainLength)) : nil }, flags: { $0 })
    }

    @discardableResult public func change(_ passcode: String) -> Bool {
        locked {
            guard let plain = plain(), !Files.exists(pendingURL), prepareStorage(plain) else { return false }
            let flags = Envelope(Files.contents(envelopeURL))?.flags ?? []
            guard let sealed = seal(plain, passcode: passcode, flags: flags), Files.save(sealed.envelope.bytes, to: envelopeURL) else { return false }
            adopt(sealed, passcode: passcode)
            if Files.contents(plainURL) == plain { Files.remove(plainURL) }
            return true
        } ?? false
    }

    @discardableResult public func remove() -> Bool { change(Self.defaultKey()) }

    @discardableResult public func change(_ passcode: String, credentialUpdate: (String) -> Bool) -> Bool {
        change(passcode, requestingRotation: false, credentialUpdate: credentialUpdate)
    }

    @discardableResult public func change(_ passcode: String, requestingRotation: Bool, credentialUpdate: (String) -> Bool) -> Bool {
        locked {
            guard let plain = plain(), !Files.exists(pendingURL), let resolver = Self.transactionResolver, prepareStorage(plain), let source = Files.contents(envelopeURL) else { return false }
            let flags = (Envelope(source)?.flags ?? []).union(requestingRotation ? .rotationRequested : [])
            guard let sealed = seal(plain, passcode: passcode, flags: flags) else { return false }
            let envelope = sealed.envelope.bytes
            let identifier = "\(UUID().uuidString):\(DatabaseKeyCrypto.identifier(envelope))"
            let record: [String: Any] = ["id": identifier, "envelope": Data(envelope), "source": DatabaseKeyCrypto.identifier(source)]
            guard let journal = try? PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0), Files.save([UInt8](journal), to: pendingURL) else { return false }
            envelopeKeys[envelope] = sealed.key
            _ = credentialUpdate(identifier)
            guard let committed = resolver() else { return false }
            _ = resolvePending()
            guard committed == identifier else { return false }
            adopt(sealed, passcode: passcode)
            return true
        } ?? false
    }

    public func hasPendingChange() -> Bool { Files.exists(pendingURL) }

    @discardableResult public func resolvePendingChange() -> Bool {
        locked {
            let state = resolvePending()
            return state == .none || state == .resolved
        } ?? false
    }

    public func hasPasscode() -> Bool {
        locked(allowReadOnly: true) {
            let state = resolvePending()
            if state == .invalid || state == .undecided { return true }
            guard let current = resolvedEnvelope ?? currentEnvelope() else {
                return Files.exists(envelopeURL) || Files.exists(legacyURL) || Files.contents(plainURL)?.count != Envelope.plainLength
            }
            guard let envelope = Envelope(current) else {
                return DatabaseKeyCrypto.openLegacy(current, digest: DatabaseKeyCrypto.legacyDigest(Self.defaultKey())) == nil
            }
            if envelope.isProtected { return true }
            if !envelope.isDeviceBound { return Self.defaultEnvelopeKey(envelope) == nil }
            if usesDefaultPasscode { return open(current) == nil }
            if envelope.open(envelopeKeys[current]) != nil { return false }
            guard let device = deviceKey(create: false)?.bytes else { return true }
            return envelope.open(Envelope.deviceBoundKey(device, passcodeKey: nil)) == nil
        } ?? true
    }

    public func passcodeState() -> AppPasscodeState {
        let state: AppPasscodeState
        if Files.exists(envelopeURL) {
            state = Self.passcodeState(Files.contents(envelopeURL))
        } else if Files.exists(legacyURL) {
            state = Self.passcodeState(Files.contents(legacyURL))
        } else if Files.exists(plainURL) {
            state = Files.contents(plainURL)?.count == Envelope.plainLength ? .notSet : .unknown
        } else {
            state = .notSet
        }
        guard state != .set, let pending = pendingEnvelope(), Self.passcodeState(pending) == .set else { return state }
        return .set
    }
}

private extension AppEncryptionParameters {
    var envelopeURL: URL { root.appendingPathComponent(".tempkeyEncrypted.v2", isDirectory: false) }
    var legacyURL: URL { root.appendingPathComponent(".tempkeyEncrypted", isDirectory: false) }
    var plainURL: URL { root.appendingPathComponent(".tempkey", isDirectory: false) }
    var pendingURL: URL { root.appendingPathComponent(".tempkeyEncrypted.pending", isDirectory: false) }
    var lockURL: URL { root.appendingPathComponent(".tempkeyEncrypted.lock", isDirectory: false) }

    static func synchronized<R>(_ body: () -> R) -> R {
        monitor.lock()
        defer { monitor.unlock() }
        return body()
    }

    func locked<R>(allowReadOnly: Bool = false, _ operation: () -> R) -> R? {
        Self.synchronized {
            defer { operationDeviceKey = nil }
            do {
                return try Files.withExclusiveLock(at: lockURL, operation)
            } catch {
                guard allowReadOnly, case Files.LockFailure.readOnly = error, !Files.exists(lockURL), !Files.exists(pendingURL) else { return nil }
                readOnlyAccess = true
                defer { readOnlyAccess = false }
                return operation()
            }
        }
    }

    static func isDefault(_ passcode: String) -> Bool {
        passcode.utf8.elementsEqual(defaultKey().utf8)
    }

    static func passcodeState(_ bytes: [UInt8]?) -> AppPasscodeState {
        if let envelope = DatabaseKeyEnvelope(bytes) { return envelope.isProtected ? .set : .notSet }
        guard bytes?.count == DatabaseKeyCrypto.legacyLength else { return .unknown }
        return DatabaseKeyCrypto.openLegacy(bytes, digest: DatabaseKeyCrypto.legacyDigest(defaultKey())) != nil ? .notSet : .set
    }

    static func rememberDefaultEnvelopeKey(_ sealed: SealedKey) {
        if defaultEnvelopeKeys[sealed.envelope.bytes] == nil, defaultEnvelopeKeys.count >= defaultEnvelopeKeyLimit { defaultEnvelopeKeys = [:] }
        defaultEnvelopeKeys[sealed.envelope.bytes] = sealed.key
    }

    static func defaultEnvelopeKey(_ envelope: DatabaseKeyEnvelope) -> [UInt8]? {
        guard !envelope.isDeviceBound, !envelope.isProtected else { return nil }
        if let known = defaultEnvelopeKeys[envelope.bytes] { return known }
        guard let key = envelope.passcodeKey(defaultKey()), envelope.open(key) != nil else { return nil }
        rememberDefaultEnvelopeKey(SealedKey(envelope: envelope, key: key))
        return key
    }

    static func deviceKey(_ path: String, create: Bool) -> DatabaseDeviceKey? {
        guard let result = deviceKeyProvider?(path, create && ownsDeviceKey) else { return nil }
        return result.status == .available && result.bytes == nil ? .damaged() : result
    }

    func deviceKey(create: Bool) -> DatabaseDeviceKey? {
        if let heldDeviceKey { return .available(Data(heldDeviceKey)) }
        guard Self.deviceKeyProvider != nil else { return nil }
        let creating = create && Self.ownsDeviceKey
        if let previous = operationDeviceKey, !(creating && previous.status == .missing) { return previous }
        if creating, let failure = Self.creationFailures[rootPath], -failure.timeIntervalSinceNow < Self.creationBackoff { return .unavailable() }
        let result = Self.deviceKey(rootPath, create: creating)
        operationDeviceKey = result
        if let key = result?.bytes {
            heldDeviceKey = key
            Self.creationFailures[rootPath] = nil
        } else if creating {
            Self.creationFailures[rootPath] = Date()
        }
        return result
    }

    func currentEnvelope() -> [UInt8]? {
        Files.exists(envelopeURL) ? Files.contents(envelopeURL) : Files.contents(legacyURL)
    }

    func pendingRecord() -> [String: Any]? {
        guard let journal = Files.contents(pendingURL) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: Data(journal), options: [], format: nil)) as? [String: Any]
    }

    func pendingEnvelope() -> [UInt8]? {
        (pendingRecord()?["envelope"] as? Data).map { [UInt8]($0) }
    }

    func clearCredentials() {
        envelopeKeys = [:]
        legacyDigest = nil
        authorizedLegacyEnvelope = nil
        authorizedLegacyPlainIdentifier = nil
        migrationEnvelope = nil
        resolvedEnvelope = nil
        undecidedEnvelope = nil
        usesDefaultPasscode = false
        heldDeviceKey = nil
        operationDeviceKey = nil
    }

    func adopt(_ sealed: SealedKey, passcode: String) {
        clearCredentials()
        usesDefaultPasscode = Self.isDefault(passcode)
        envelopeKeys[sealed.envelope.bytes] = sealed.key
        migrationEnvelope = sealed.envelope.bytes
    }

    func key(for envelope: DatabaseKeyEnvelope, passcode: String) -> [UInt8]? {
        let isDefault = Self.isDefault(passcode)
        guard envelope.isDeviceBound else { return isDefault ? Self.defaultEnvelopeKey(envelope) : envelope.passcodeKey(passcode) }
        guard envelope.isProtected != isDefault, let device = deviceKey(create: false)?.bytes, envelope.matches(deviceKey: device) else { return nil }
        guard !isDefault else { return DatabaseKeyEnvelope.deviceBoundKey(device, passcodeKey: nil) }
        guard let passcodeKey = envelope.passcodeKey(passcode) else { return nil }
        return DatabaseKeyEnvelope.deviceBoundKey(device, passcodeKey: passcodeKey)
    }

    func authenticate(_ bytes: [UInt8]?, passcode: String) -> [UInt8]? {
        guard let envelope = DatabaseKeyEnvelope(bytes), let key = key(for: envelope, passcode: passcode), let plain = envelope.open(key) else { return nil }
        envelopeKeys[envelope.bytes] = key
        return plain
    }

    func open(_ bytes: [UInt8]?) -> [UInt8]? {
        guard let bytes else { return nil }
        guard let envelope = DatabaseKeyEnvelope(bytes) else {
            return bytes == authorizedLegacyEnvelope ? DatabaseKeyCrypto.openLegacy(bytes, digest: legacyDigest) : nil
        }
        if let key = envelopeKeys[bytes] { return envelope.open(key) }
        guard usesDefaultPasscode, envelope.isDeviceBound, !envelope.isProtected else { return nil }
        return authenticate(bytes, passcode: Self.defaultKey())
    }

    func seal(_ plain: [UInt8], passcode: String, flags: DatabaseKeyEnvelope.Flags) -> SealedKey? {
        let isProtected = !Self.isDefault(passcode)
        let isDeviceBound = DatabaseKeyEnvelope(currentEnvelope())?.isDeviceBound == true || DatabaseKeyEnvelope(pendingEnvelope())?.isDeviceBound == true
        let device = Self.ownsDeviceKey || isDeviceBound ? deviceKey(create: !isDeviceBound)?.bytes : nil
        guard device != nil || !isDeviceBound && plain.count == DatabaseKeyEnvelope.plainLength else { return nil }
        let salt = DatabaseKeyCrypto.random(16)
        let rounds = DatabaseKeyEnvelope.defaultRounds
        let passcodeKey = isProtected || device == nil ? DatabaseKeyEnvelope.derivedKey(passcode, salt: salt, rounds: rounds) : nil
        if let device {
            let kept = flags.intersection(.rotationRequested).union(isProtected ? .protected : [])
            guard let key = DatabaseKeyEnvelope.deviceBoundKey(device, passcodeKey: passcodeKey),
                  let envelope = DatabaseKeyEnvelope.sealDeviceBound(plain, flags: kept, rounds: isProtected ? rounds : 0, deviceKeyCheck: DatabaseKeyEnvelope.check(deviceKey: device), salt: salt, key: key) else { return nil }
            return SealedKey(envelope: envelope, key: key)
        }
        guard let passcodeKey, let envelope = DatabaseKeyEnvelope.seal(plain, protected: isProtected, salt: salt, key: passcodeKey) else { return nil }
        let sealed = SealedKey(envelope: envelope, key: passcodeKey)
        if !isProtected { Self.rememberDefaultEnvelopeKey(sealed) }
        return sealed
    }

    func upgraded(_ envelope: DatabaseKeyEnvelope, plain: [UInt8]) -> SealedKey? {
        guard Self.ownsDeviceKey, !envelope.isDeviceBound, plain.count == DatabaseKeyEnvelope.plainLength, !Files.exists(pendingURL),
              let passcodeKey = envelopeKeys[envelope.bytes], envelope.open(passcodeKey) == plain, let device = deviceKey(create: true)?.bytes,
              let key = DatabaseKeyEnvelope.deviceBoundKey(device, passcodeKey: envelope.isProtected ? passcodeKey : nil),
              let result = DatabaseKeyEnvelope.sealDeviceBound(plain, flags: envelope.flags.union(.rotationRequested), rounds: envelope.isProtected ? envelope.rounds : 0,
                                                               deviceKeyCheck: DatabaseKeyEnvelope.check(deviceKey: device), salt: envelope.isProtected ? envelope.salt : DatabaseKeyCrypto.random(16), key: key) else { return nil }
        return SealedKey(envelope: result, key: key)
    }

    func reseal(_ payload: ([UInt8]) -> [UInt8]?, flags: (DatabaseKeyEnvelope.Flags) -> DatabaseKeyEnvelope.Flags) -> Bool {
        locked {
            guard Self.ownsDeviceKey, let plain = plain(), !Files.exists(pendingURL), prepareStorage(plain),
                  let current = DatabaseKeyEnvelope(Files.contents(envelopeURL)), let check = current.deviceKeyCheck, let key = envelopeKeys[current.bytes], current.open(key) == plain,
                  let updated = payload(plain),
                  let envelope = DatabaseKeyEnvelope.sealDeviceBound(updated, flags: flags(current.flags), rounds: current.rounds, deviceKeyCheck: check, salt: current.salt, key: key),
                  Files.save(envelope.bytes, to: envelopeURL) else { return false }
            envelopeKeys[envelope.bytes] = key
            migrationEnvelope = envelope.bytes
            return open(Files.contents(envelopeURL)) == updated
        } ?? false
    }

    func configureCredentials(_ passcode: String) {
        clearCredentials()
        usesDefaultPasscode = Self.isDefault(passcode)
        let current = currentEnvelope()
        var plain = authenticate(current, passcode: passcode)
        if let current, current.count == DatabaseKeyCrypto.legacyLength {
            let digest = DatabaseKeyCrypto.legacyDigest(passcode)
            plain = DatabaseKeyCrypto.openLegacy(current, digest: digest)
            if plain != nil {
                legacyDigest = digest
                authorizedLegacyEnvelope = current
            }
        } else if current == nil, usesDefaultPasscode, !Files.exists(envelopeURL), !Files.exists(legacyURL),
                  let stored = Files.contents(plainURL), stored.count == DatabaseKeyEnvelope.plainLength {
            plain = stored
            authorizedLegacyPlainIdentifier = DatabaseKeyCrypto.identifier(stored)
        }
        _ = authenticate(pendingEnvelope(), passcode: passcode)
        guard let plain else { return }
        if let current, DatabaseKeyEnvelope(current) != nil {
            migrationEnvelope = current
            if !readOnlyAccess, Files.exists(envelopeURL), !Files.exists(pendingURL), !isLegacyGuardInstalled() {
                _ = installLegacyGuard(plain, envelope: current, legacyDigest: hasLegacyCiphertext() ? DatabaseKeyCrypto.legacyDigest(passcode) : nil)
            }
        } else if let sealed = seal(plain, passcode: passcode, flags: .rotationRequested) {
            envelopeKeys[sealed.envelope.bytes] = sealed.key
            migrationEnvelope = sealed.envelope.bytes
        }
    }

    func initializeStorage() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        _ = locked(allowReadOnly: true) {
            configureCredentials(Self.defaultKey())
            let state = resolvePending()
            guard state == .none || state == .resolved, !Files.exists(envelopeURL), !Files.exists(legacyURL), !Files.exists(plainURL),
                  let entries = Files.entries(root), !entries.contains(where: { entry in Self.existingProfilePrefixes.contains { entry.hasPrefix($0) } }) else { return }
            let plain = DatabaseKeyCrypto.random(DatabaseKeyEnvelope.plainLength)
            guard let sealed = seal(plain, passcode: Self.defaultKey(), flags: []) else { return }
            envelopeKeys[sealed.envelope.bytes] = sealed.key
            migrationEnvelope = sealed.envelope.bytes
            _ = prepareStorage(plain)
        }
    }

    func guardSidecars() -> [URL] {
        (Files.entries(root) ?? []).filter { $0.hasPrefix(Self.guardPrefix) }.map { root.appendingPathComponent($0, isDirectory: false) }
    }

    func isLegacyGuardInstalled() -> Bool {
        guard Files.kind(legacyURL) == .directory, let entries = Files.entries(root) else { return false }
        return !entries.contains { $0.hasPrefix(Self.guardPrefix) }
    }

    func hasLegacyCiphertext() -> Bool {
        ([legacyURL] + guardSidecars()).contains { Files.contents($0)?.count == DatabaseKeyCrypto.legacyLength }
    }

    func installLegacyGuard(_ plain: [UInt8], envelope: [UInt8], legacyDigest: [UInt8]?) -> Bool {
        guard Files.contents(envelopeURL) == envelope, Files.synchronize(root) else { return false }
        switch Files.kind(legacyURL) {
        case .directory:
            break
        case .file:
            guard Files.replace(legacyURL, withDirectoryKeepingItAt: root.appendingPathComponent(Self.guardPrefix + UUID().uuidString, isDirectory: false)) else { return false }
        case .missing:
            guard Files.makeDirectory(legacyURL) else { return false }
        case .other:
            return false
        }
        guard Files.synchronize(root) else { return true }
        for sidecar in guardSidecars() {
            switch Files.kind(sidecar) {
            case .directory:
                Files.removeDirectory(sidecar)
            case .file:
                let staged = Files.contents(sidecar)
                if DatabaseKeyCrypto.openLegacy(staged, digest: legacyDigest) == plain || open(staged) == plain { Files.remove(sidecar) }
            case .missing, .other:
                break
            }
        }
        _ = Files.synchronize(root)
        return true
    }

    func prepareStorage(_ plain: [UInt8]) -> Bool {
        guard !readOnlyAccess else { return false }
        var stored = DatabaseKeyEnvelope(Files.contents(envelopeURL))
        if stored == nil || open(stored?.bytes) != plain {
            guard !Files.exists(pendingURL), let migrationEnvelope, open(migrationEnvelope) == plain, Files.save(migrationEnvelope, to: envelopeURL),
                  open(Files.contents(envelopeURL)) == plain else { return false }
            stored = DatabaseKeyEnvelope(migrationEnvelope)
        }
        guard var envelope = stored else { return false }
        if let sealed = upgraded(envelope, plain: plain), Files.save(sealed.envelope.bytes, to: envelopeURL) {
            envelopeKeys[sealed.envelope.bytes] = sealed.key
            if open(Files.contents(envelopeURL)) == plain {
                migrationEnvelope = sealed.envelope.bytes
                envelope = sealed.envelope
            }
        }
        authorizedLegacyEnvelope = nil
        authorizedLegacyPlainIdentifier = nil
        guard isLegacyGuardInstalled() || installLegacyGuard(plain, envelope: envelope.bytes, legacyDigest: legacyDigest) else { return false }
        legacyDigest = nil
        if Files.contents(plainURL) == plain { Files.remove(plainURL) }
        return true
    }

    func resolvePending() -> PendingState {
        resolvedEnvelope = nil
        undecidedEnvelope = nil
        guard Files.exists(pendingURL) else { return .none }
        guard let record = pendingRecord(), let identifier = record["id"] as? String, let source = record["source"] as? String, let stored = record["envelope"] as? Data,
              let envelope = DatabaseKeyEnvelope([UInt8](stored))?.bytes, identifier.hasSuffix(":" + DatabaseKeyCrypto.identifier(envelope)) else { return .invalid }
        let current = currentEnvelope()
        guard current == envelope || DatabaseKeyCrypto.identifier(current ?? []) == source else { return .invalid }
        guard let committed = Self.transactionResolver?() else {
            undecidedEnvelope = envelope
            return .undecided
        }
        if committed == identifier {
            resolvedEnvelope = envelope
            envelopeKeys = envelopeKeys.filter { $0.key == envelope }
            migrationEnvelope = envelopeKeys.isEmpty ? nil : envelope
            authorizedLegacyEnvelope = nil
            authorizedLegacyPlainIdentifier = nil
            if current == envelope || Files.save(envelope, to: envelopeURL) { Files.remove(pendingURL) }
            return .resolved
        }
        if current != envelope { envelopeKeys[envelope] = nil }
        return Files.remove(pendingURL) ? .resolved : .aborted
    }

    func plain() -> [UInt8]? {
        switch resolvePending() {
        case .invalid:
            return nil
        case .undecided:
            let current = open(currentEnvelope())
            let candidate = open(undecidedEnvelope)
            if let current, let candidate, current != candidate { return nil }
            return current ?? candidate
        case .none, .resolved, .aborted:
            if let resolvedEnvelope { return open(resolvedEnvelope) }
            if Files.exists(envelopeURL) { return open(Files.contents(envelopeURL)) }
            if Files.exists(legacyURL) { return open(Files.contents(legacyURL)) }
            guard let stored = Files.contents(plainURL), isAuthorizedPlain(stored) else { return nil }
            return stored
        }
    }

    func isAuthorizedPlain(_ stored: [UInt8]) -> Bool {
        usesDefaultPasscode && stored.count == DatabaseKeyEnvelope.plainLength && DatabaseKeyCrypto.identifier(stored) == authorizedLegacyPlainIdentifier
    }

    func statusCandidates(_ state: PendingState) -> [[UInt8]] {
        if state == .undecided { return [currentEnvelope(), undecidedEnvelope].compactMap { $0 } }
        if let resolvedEnvelope { return [resolvedEnvelope] }
        if Files.exists(envelopeURL) { return [Files.contents(envelopeURL) ?? []] }
        if Files.exists(legacyURL) { return [Files.contents(legacyURL) ?? []] }
        return []
    }

    func currentStatus() -> AppEncryptionStatus {
        let state = resolvePending()
        guard state != .invalid else { return .damaged }
        let candidates = statusCandidates(state)
        let opened = Set(candidates.compactMap { open($0) })
        guard opened.isEmpty else { return opened.count == 1 ? .ok : .damaged }
        guard !candidates.isEmpty else {
            guard let stored = Files.contents(plainURL), stored.count == DatabaseKeyEnvelope.plainLength else { return .damaged }
            return isAuthorizedPlain(stored) ? .ok : .wrongPasscode
        }
        var needsPasscode = false
        var isReadable = false
        for candidate in candidates {
            guard let envelope = DatabaseKeyEnvelope(candidate) else {
                needsPasscode = needsPasscode || candidate.count == DatabaseKeyCrypto.legacyLength
                continue
            }
            if envelope.isDeviceBound {
                let device = deviceKey(create: false)
                switch device?.status ?? .unavailable {
                case .missing: return .deviceKeyMissing
                case .damaged: return .deviceKeyDamaged
                case .unavailable: return .deviceKeyUnavailable
                case .available: break
                }
                guard let key = device?.bytes, envelope.matches(deviceKey: key) else { return .deviceKeyMismatch }
                if !envelope.isProtected, envelope.open(DatabaseKeyEnvelope.deviceBoundKey(key, passcodeKey: nil)) != nil { isReadable = true }
            } else if !envelope.isProtected, Self.defaultEnvelopeKey(envelope) != nil {
                isReadable = true
            }
            needsPasscode = needsPasscode || envelope.isProtected
        }
        if isReadable, state != .undecided { return .ok }
        guard needsPasscode || isReadable else { return .damaged }
        return state == .undecided ? .recoveryPending : .wrongPasscode
    }
}
