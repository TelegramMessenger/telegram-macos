import Foundation
import Security

public enum SecretKind: String, CaseIterable {
    case llm
    case env
    case chatgpt
    case mcp
}

public enum KeychainRead: Equatable {
    case value(String)
    case missing
    case unavailable(OSStatus)
}

public enum KeychainOwnership {
    public enum Verdict: Equatable {
        case own
        case foreign
        case unknown
    }

    typealias CopyRequirement = @convention(c) (SecTrustedApplication, UnsafeMutablePointer<SecRequirement?>) -> OSStatus

    private static let systemCopyRequirement: CopyRequirement? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SecTrustedApplicationCopyRequirement").map { unsafeBitCast($0, to: CopyRequirement.self) }

    private static let lock = NSLock()
    private static var checksCode: Bool = {
        #if DEBUG
        return false
        #else
        return true
        #endif
    }()
    private static var requirementLookupValue: ((SecTrustedApplication) -> SecRequirement?)? = systemCopyRequirement.map { copy in
        { application in
            var requirement: SecRequirement?
            return copy(application, &requirement) == errSecSuccess ? requirement : nil
        }
    }

    public static var verifiesOwnerCode: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return checksCode
        }
        set {
            lock.lock()
            checksCode = newValue
            lock.unlock()
        }
    }

    public static var requirementLookup: ((SecTrustedApplication) -> SecRequirement?)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return requirementLookupValue
        }
        set {
            lock.lock()
            requirementLookupValue = newValue
            lock.unlock()
        }
    }

    public static var systemRequirementLookup: ((SecTrustedApplication) -> SecRequirement?)? {
        return systemCopyRequirement.map { copy in
            { application in
                var requirement: SecRequirement?
                return copy(application, &requirement) == errSecSuccess ? requirement : nil
            }
        }
    }

    public static func verdict(_ item: SecKeychainItem) -> Verdict {
        var access: SecAccess?
        guard SecKeychainItemCopyAccess(item, &access) == errSecSuccess, let access else {
            return .unknown
        }
        var list: CFArray?
        guard SecAccessCopyACLList(access, &list) == errSecSuccess, let acls = list as? [SecACL] else {
            return .unknown
        }
        var readers: [[SecTrustedApplication]] = []
        for acl in acls {
            let authorizations = SecACLCopyAuthorizations(acl) as? [String] ?? []
            guard authorizations.contains(kSecACLAuthorizationDecrypt as String) || authorizations.contains(kSecACLAuthorizationAny as String) else {
                continue
            }
            var applications: CFArray?
            var description: CFString?
            var prompt = SecKeychainPromptSelector()
            guard SecACLCopyContents(acl, &applications, &description, &prompt) == errSecSuccess else {
                return .unknown
            }
            guard let trusted = applications as? [SecTrustedApplication], !trusted.isEmpty else {
                return .foreign
            }
            readers.append(trusted)
        }
        guard !readers.isEmpty else {
            return .foreign
        }
        guard verifiesOwnerCode else {
            return .own
        }
        guard let lookup = requirementLookup else {
            return .unknown
        }
        var me: SecCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me else {
            return .unknown
        }
        for trusted in readers {
            let mine = trusted.contains { application in
                guard let requirement = lookup(application) else { return false }
                return SecCodeCheckValidity(me, [], requirement) == errSecSuccess
            }
            if !mine {
                return .foreign
            }
        }
        return .own
    }
}

public struct KeychainStatus: Error, Equatable {
    public let status: OSStatus
}

final class OwnedAccounts {
    static let shared = OwnedAccounts()
    private let lock = NSLock()
    private var resolved: [String: String] = [:]
    private var reported: Set<String> = []

    func cached(_ key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return resolved[key]
    }

    func remember(_ key: String, _ account: String) {
        lock.lock()
        resolved[key] = account
        lock.unlock()
    }

    func forget(_ key: String) {
        lock.lock()
        resolved[key] = nil
        lock.unlock()
    }

    func firstReport(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return reported.insert(key).inserted
    }
}

public struct SecretStore {
    static var serviceOverride: String? {
        #if DEBUG
        return ProcessInfo.processInfo.environment["AGENT_HARNESS_KEYCHAIN_SERVICE"]
        #else
        return nil
        #endif
    }

    public static var loginKeychainPath: String? {
        guard let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir else {
            return nil
        }
        let folder = URL(fileURLWithPath: String(cString: home)).appendingPathComponent("Library/Keychains", isDirectory: true)
        for name in ["login.keychain-db", "login.keychain"] {
            let path = folder.appendingPathComponent(name).path
            if FileManager.default.fileExists(atPath: path) {
                return path
            }
        }
        return nil
    }

    private let service: String
    private let keychainPath: String?

    public init(service: String? = nil, keychainPath: String? = nil) {
        self.service = service ?? SecretStore.serviceOverride ?? "org.telegram.agent-harness"
        self.keychainPath = keychainPath
    }

    func keychain() throws -> SecKeychain {
        guard let path = keychainPath ?? SecretStore.loginKeychainPath else {
            throw HarnessError.keychain(errSecNoSuchKeychain)
        }
        var keychain: SecKeychain?
        let status = SecKeychainOpen(path, &keychain)
        guard status == errSecSuccess, let keychain else {
            throw HarnessError.keychain(status)
        }
        return keychain
    }

    public func set(_ kind: SecretKind, value: String) throws {
        try set(account: kind.rawValue, value: value)
    }

    public func set(account: String, value: String) throws {
        let keychain = try self.keychain()
        let data = Data(value.utf8)
        let status = SecItemUpdate(searchQuery(account, in: keychain) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = itemAttributes(account)
            item[kSecUseKeychain as String] = keychain
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw HarnessError.keychain(added) }
        } else if status != errSecSuccess {
            throw HarnessError.keychain(status)
        }
    }

    public func get(_ kind: SecretKind) throws -> String? {
        return try get(account: kind.rawValue)
    }

    public func get(account: String) throws -> String? {
        var query = searchQuery(account, in: try keychain())
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw HarnessError.keychain(status)
        }
        return String(data: data, encoding: .utf8)
    }

    public static let accountGenerations = 8
    private static let foreignLock = NSLock()
    private static var foreignHandler: ((String, String) -> Void)?

    public static var onForeignItem: ((_ service: String, _ account: String) -> Void)? {
        get {
            foreignLock.lock()
            defer { foreignLock.unlock() }
            return foreignHandler
        }
        set {
            foreignLock.lock()
            foreignHandler = newValue
            foreignLock.unlock()
        }
    }

    static func account(_ base: String, generation: Int) -> String {
        return generation == 0 ? base : "\(base).\(generation)"
    }

    private func cacheKey(_ base: String, _ keychain: SecKeychain) -> String {
        var length: UInt32 = 1024
        var buffer = [CChar](repeating: 0, count: 1024)
        SecKeychainGetPath(keychain, &length, &buffer)
        return "\(String(cString: buffer))|\(service)|\(base)"
    }

    func ownedAccount(_ base: String, in keychain: SecKeychain) -> Result<String, KeychainStatus> {
        let key = cacheKey(base, keychain)
        if let cached = OwnedAccounts.shared.cached(key) {
            return .success(cached)
        }
        for generation in 0 ..< SecretStore.accountGenerations {
            let account = SecretStore.account(base, generation: generation)
            var lookup = searchQuery(account, in: keychain)
            lookup[kSecReturnRef as String] = true
            lookup[kSecMatchLimit as String] = kSecMatchLimitOne
            var found: CFTypeRef?
            let status = SecItemCopyMatching(lookup as CFDictionary, &found)
            if status == errSecItemNotFound {
                return .success(account)
            }
            guard status == errSecSuccess, let found else {
                return .failure(KeychainStatus(status: status))
            }
            switch KeychainOwnership.verdict(found as! SecKeychainItem) {
            case .own, .unknown:
                OwnedAccounts.shared.remember(key, account)
                return .success(account)
            case .foreign:
                if OwnedAccounts.shared.firstReport("\(key)|\(generation)") {
                    SecretStore.onForeignItem?(service, account)
                }
            }
        }
        return .failure(KeychainStatus(status: errSecDuplicateItem))
    }

    public func read(account base: String, interactive: Bool, owned: Bool = false) -> KeychainRead {
        let keychain: SecKeychain
        do {
            keychain = try self.keychain()
        } catch let HarnessError.keychain(status) {
            return .unavailable(status)
        } catch {
            return .unavailable(errSecNoSuchKeychain)
        }
        var account = base
        if owned {
            switch ownedAccount(base, in: keychain) {
            case let .success(resolved):
                account = resolved
            case let .failure(failure):
                return .unavailable(failure.status)
            }
        }
        var query = searchQuery(account, in: keychain)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        if !interactive {
            query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return .missing
        }
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            return .unavailable(status == errSecSuccess ? errSecDecode : status)
        }
        return .value(value)
    }

    public func setOwned(account base: String, value: String) throws {
        let keychain = try self.keychain()
        switch ownedAccount(base, in: keychain) {
        case let .success(account):
            try set(account: account, value: value)
            OwnedAccounts.shared.remember(cacheKey(base, keychain), account)
        case let .failure(failure):
            throw HarnessError.keychain(failure.status)
        }
    }

    public func removeOwned(account base: String) throws {
        let keychain = try self.keychain()
        switch ownedAccount(base, in: keychain) {
        case let .success(account):
            OwnedAccounts.shared.forget(cacheKey(base, keychain))
            try remove(account: account)
        case let .failure(failure):
            throw HarnessError.keychain(failure.status)
        }
    }

    public func require(_ kind: SecretKind) throws -> String {
        guard let value = try get(kind), !value.isEmpty else {
            throw HarnessError.missingSecret(kind)
        }
        return value
    }

    public func remove(_ kind: SecretKind) throws {
        try remove(account: kind.rawValue)
    }

    public func remove(account: String) throws {
        let status = SecItemDelete(searchQuery(account, in: try keychain()) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw HarnessError.keychain(status)
        }
    }

    private func itemAttributes(_ account: String) -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private func searchQuery(_ account: String, in keychain: SecKeychain) -> [String: Any] {
        var query = itemAttributes(account)
        query[kSecMatchSearchList as String] = [keychain]
        return query
    }
}
