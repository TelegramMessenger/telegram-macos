import Foundation
import Security

public enum ClientScope: Equatable {
    case full
    case setup
    case none
}

public enum ClientRoutePolicy {
    public static let publicRoutes: Set<String> = ["GET /v1/status"]
    public static let setupRoutes: Set<String> = publicRoutes.union([
        "GET /v1/setup",
        "POST /v1/setup/provision",
        "POST /v1/setup/provider",
        "POST /v1/setup/chatgpt/start",
        "POST /v1/setup/connect",
        "POST /v1/setup/open",
        "POST /v1/setup/plugins/install",
        "POST /v1/setup/preferences"
    ])

    public static func isPublic(method: String, path: String) -> Bool {
        return publicRoutes.contains("\(method) \(path)")
    }

    public static func isSetupRoute(method: String, path: String) -> Bool {
        return setupRoutes.contains("\(method) \(path)")
    }

    public static func allows(method: String, path: String, scope: ClientScope) -> Bool {
        switch scope {
        case .full:
            return true
        case .setup:
            return isSetupRoute(method: method, path: path)
        case .none:
            return isPublic(method: method, path: path)
        }
    }

    public static func allows(method: String, path: String, peerTrusted: Bool, selfSigned: Bool, override: Bool) -> Bool {
        return isPublic(method: method, path: path) || peerTrusted || !selfSigned || override
    }
}

public enum ClientPeerVerdict: Equatable {
    case trusted
    case setup
    case stranger
    case outdated
    case unhardened

    public var refusal: String? {
        switch self {
        case .trusted:
            return nil
        case .setup:
            return "the Dictator setup tool may only read the setup report and run setup steps"
        case .stranger:
            return "only Telegram and Dictator signed by the Telegram team may use this socket"
        case .outdated:
            return "this Telegram build is older than \(ClientPeer.minimumTelegramBuild), the first one that works with Dictator"
        case .unhardened:
            return "a released build must be signed with the hardened runtime and without the get-task-allow entitlement"
        }
    }
}

public struct ClientPeerSigning: Equatable {
    public var flags: UInt32
    public var debuggable: Bool

    public init(flags: UInt32, debuggable: Bool) {
        self.flags = flags
        self.debuggable = debuggable
    }

    public var isHardened: Bool {
        return flags & SecCodeSignatureFlags.runtime.rawValue != 0 && !debuggable
    }
}

public enum ClientPeer {
    public static let team = "6N38VWS5BX"
    public static let minimumTelegramBuild = "283390"
    public static let buildFloor = "info[CFBundleVersion] >= \"\(minimumTelegramBuild)\""
    private static let signer = "(certificate leaf[subject.OU] = \"\(team)\" or certificate leaf[field.1.2.840.113635.100.6.1.9] exists)"
    public static let identity = "anchor apple generic and (identifier \"ru.keepcoder.Telegram\" or identifier \"org.telegram.agent-harness\") and \(signer)"
    public static let requirement = "anchor apple generic and ((identifier \"ru.keepcoder.Telegram\" and \(buildFloor)) or identifier \"org.telegram.agent-harness\") and \(signer)"
    public static let setupIdentifier = "org.telegram.agent-harness.setup"
    public static let setupRequirement = "anchor apple generic and identifier \"\(setupIdentifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    public static let developerIDRequirement = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
    public static let debuggableEntitlement = "com.apple.security.get-task-allow"
    public static let overrideVariable = "TELEHARNESS_TRUST_LOCAL_CLIENTS"
    public static let setupScopeVariable = "TELEHARNESS_SETUP_SCOPE_CLIENTS"

    private static let lock = NSLock()
    private static var verdicts: [Data: ClientPeerVerdict] = [:]
    private static var lastRefusal: [Int32: Date] = [:]

    public static let isSelfTeamSigned: Bool = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else {
            return false
        }
        var compiled: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"" as CFString, [], &compiled) == errSecSuccess, let compiled else {
            return false
        }
        return SecCodeCheckValidity(code, [], compiled) == errSecSuccess
    }()

    public static var isOverridden: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment[overrideVariable] == "1"
        #else
        return false
        #endif
    }

    public static var isSetupScopeForced: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment[setupScopeVariable] == "1"
        #else
        return false
        #endif
    }

    public static func allows(fd: Int32, method: String, path: String) -> Bool {
        return refusal(fd: fd, method: method, path: path) == nil
    }

    public static func scope(_ fd: Int32) -> ClientScope {
        return scope(verdict: { verdict(fd) }, override: isOverridden, selfSigned: isSelfTeamSigned, forceSetup: isSetupScopeForced)
    }

    public static func scope(verdict: () -> ClientPeerVerdict, override: Bool, selfSigned: Bool, forceSetup: Bool) -> ClientScope {
        if override {
            return .full
        }
        if !selfSigned && !forceSetup {
            return .full
        }
        switch verdict() {
        case .trusted:
            return .full
        case .setup:
            return .setup
        default:
            return forceSetup ? .setup : .none
        }
    }

    public static func refusal(scope: ClientScope, verdict: ClientPeerVerdict, method: String, path: String) -> String? {
        guard !ClientRoutePolicy.allows(method: method, path: path, scope: scope) else {
            return nil
        }
        if scope == .setup {
            return ClientPeerVerdict.setup.refusal
        }
        return verdict.refusal ?? ClientPeerVerdict.stranger.refusal
    }

    public static func isTrusted(_ fd: Int32) -> Bool {
        return verdict(fd) == .trusted
    }

    public static func refusal(fd: Int32, method: String, path: String) -> String? {
        if ClientRoutePolicy.isPublic(method: method, path: path) {
            return nil
        }
        let peer = scope(fd)
        guard peer != .full else {
            return nil
        }
        return refusal(scope: peer, verdict: verdict(fd), method: method, path: path)
    }

    public static func verdict(_ fd: Int32) -> ClientPeerVerdict {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else {
            return .stranger
        }
        let tokenData = withUnsafeBytes(of: &token) { Data($0) }
        lock.lock()
        if let verdict = verdicts[tokenData] {
            lock.unlock()
            return verdict
        }
        lock.unlock()
        var verdict = ClientPeerVerdict.stranger
        var code: SecCode?
        if SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: tokenData] as CFDictionary, [], &code) == errSecSuccess, let code {
            let released = satisfies(code, developerIDRequirement)
            let signed = satisfies(code, identity)
            verdict = ClientPeer.verdict(signed: signed, current: signed && satisfies(code, requirement), released: released, signing: released ? signing(code) : nil, setupTool: !signed && satisfies(code, setupRequirement))
        }
        lock.lock()
        if verdicts.count > 64 {
            verdicts.removeAll()
        }
        verdicts[tokenData] = verdict
        lock.unlock()
        return verdict
    }

    public static func verdict(signed: Bool, current: Bool, released: Bool, signing: ClientPeerSigning?, setupTool: Bool = false) -> ClientPeerVerdict {
        guard signed else {
            guard setupTool else {
                return .stranger
            }
            if released, signing?.isHardened != true {
                return .unhardened
            }
            return .setup
        }
        guard current else {
            return .outdated
        }
        if released, signing?.isHardened != true {
            return .unhardened
        }
        return .trusted
    }

    static func satisfies(_ code: SecCode, _ text: String) -> Bool {
        var compiled: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &compiled) == errSecSuccess, let compiled else {
            return false
        }
        return SecCodeCheckValidity(code, [], compiled) == errSecSuccess
    }

    static func signing(_ code: SecCode) -> ClientPeerSigning? {
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }
        return signing(staticCode)
    }

    public static func signing(_ code: SecStaticCode) -> ClientPeerSigning? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSRequirementInformation), &info) == errSecSuccess, let facts = info as? [String: Any], let flags = facts[kSecCodeInfoFlags as String] as? NSNumber else {
            return nil
        }
        let entitlements = facts[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:]
        return ClientPeerSigning(flags: flags.uint32Value, debuggable: entitlements[debuggableEntitlement] as? Bool == true)
    }

    public static func pid(_ fd: Int32) -> Int32 {
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0 else {
            return -1
        }
        return pid
    }

    public static func refusedRecently(within interval: TimeInterval = 120, now: Date = Date()) -> [Int32] {
        lock.lock()
        defer { lock.unlock() }
        return lastRefusal.filter { now.timeIntervalSince($0.value) < interval }.map { $0.key }
    }

    public static func shouldLogRefusal(pid: Int32, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let last = lastRefusal[pid], now.timeIntervalSince(last) < 60 {
            return false
        }
        if lastRefusal.count > 64 {
            lastRefusal.removeAll()
        }
        lastRefusal[pid] = now
        return true
    }
}
