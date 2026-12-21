import Foundation

public struct LoomStoreLimits: Equatable {
    public var maxBytes: Int
    public var maxKeys: Int
    public var maxKeyBytes: Int
    public var opsPerSecond: Double
    public var opsBurst: Double

    public init(maxBytes: Int = 1 << 20, maxKeys: Int = 5000, maxKeyBytes: Int = 256, opsPerSecond: Double = 64, opsBurst: Double = 256) {
        self.maxBytes = maxBytes
        self.maxKeys = maxKeys
        self.maxKeyBytes = maxKeyBytes
        self.opsPerSecond = opsPerSecond
        self.opsBurst = opsBurst
    }
}

public struct LoomStoreConfiguration: Equatable {
    public var limits: [LoomStoreNamespace.Kind: LoomStoreLimits]
    public var accountMaxBytes: Int
    public var accountMaxNamespaces: Int
    public var untrustedMaxBytes: Int
    public var untrustedMaxNamespaces: Int
    public var untrustedOpsPerSecond: Double
    public var untrustedOpsBurst: Double
    public var maxPendingBatches: Int
    public var flushDelay: TimeInterval
    public var untrustedFlushDelay: TimeInterval
    public var preloadBytes: Int
    public var xpcRequestsPerSecond: Double
    public var xpcRequestsBurst: Double
    public var xpcMaxRequestBytes: Int
    public var xpcMaxOps: Int
    public var xpcMaxProtocolErrors: Int

    public init(limits: [LoomStoreNamespace.Kind: LoomStoreLimits] = [.app: LoomStoreLimits(maxBytes: 4 << 20)], accountMaxBytes: Int = 64 << 20, accountMaxNamespaces: Int = 2000, untrustedMaxBytes: Int = 16 << 20, untrustedMaxNamespaces: Int = 500, untrustedOpsPerSecond: Double = 256, untrustedOpsBurst: Double = 1024, maxPendingBatches: Int = 64, flushDelay: TimeInterval = 0.25, untrustedFlushDelay: TimeInterval = 2, preloadBytes: Int = 256 << 10, xpcRequestsPerSecond: Double = 32, xpcRequestsBurst: Double = 128, xpcMaxRequestBytes: Int = 2 << 20, xpcMaxOps: Int = 256, xpcMaxProtocolErrors: Int = 8) {
        self.limits = limits
        self.accountMaxBytes = accountMaxBytes
        self.accountMaxNamespaces = accountMaxNamespaces
        self.untrustedMaxBytes = untrustedMaxBytes
        self.untrustedMaxNamespaces = untrustedMaxNamespaces
        self.untrustedOpsPerSecond = untrustedOpsPerSecond
        self.untrustedOpsBurst = untrustedOpsBurst
        self.maxPendingBatches = maxPendingBatches
        self.flushDelay = flushDelay
        self.untrustedFlushDelay = untrustedFlushDelay
        self.preloadBytes = preloadBytes
        self.xpcRequestsPerSecond = xpcRequestsPerSecond
        self.xpcRequestsBurst = xpcRequestsBurst
        self.xpcMaxRequestBytes = xpcMaxRequestBytes
        self.xpcMaxOps = xpcMaxOps
        self.xpcMaxProtocolErrors = xpcMaxProtocolErrors
    }

    public static let `default` = LoomStoreConfiguration()

    public func limits(for kind: LoomStoreNamespace.Kind) -> LoomStoreLimits {
        limits[kind] ?? LoomStoreLimits()
    }
}

public enum LoomStoreError: String, Error {
    case quota
    case keys
    case key
    case value
    case rate
    case account
    case unavailable
}

struct LoomStoreBucket {
    private var tokens: Double
    private var stamp: TimeInterval
    let rate: Double
    let burst: Double

    init(rate: Double, burst: Double, now: TimeInterval) {
        self.rate = rate
        self.burst = burst
        self.tokens = burst
        self.stamp = now
    }

    mutating func take(_ count: Double, now: TimeInterval) -> Bool {
        tokens = min(burst, tokens + max(0, now - stamp) * rate)
        stamp = now
        guard tokens >= count else { return false }
        tokens -= count
        return true
    }
}

enum LoomStoreKey {
    static func isValid(_ key: String, maxBytes: Int = 256) -> Bool {
        let count = key.utf8.count
        guard count > 0, count <= maxBytes else { return false }
        return key.unicodeScalars.allSatisfy(isValidScalar)
    }

    static func isValidScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value < 128 { return (32...126).contains(scalar.value) }
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned:
            return false
        default:
            return true
        }
    }
}
