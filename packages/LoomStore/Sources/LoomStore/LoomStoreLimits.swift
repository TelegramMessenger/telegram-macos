import Foundation

public struct LoomStoreLimits: Equatable {
    public var maxBytes: Int = 1 << 20
    public var maxKeys: Int = 5000
    public var maxKeyBytes: Int = 256
    public var opsPerSecond: Double = 64
    public var opsBurst: Double = 256
}

public struct LoomStoreConfiguration: Equatable {
    public var limits: [LoomStoreNamespace.Kind: LoomStoreLimits] = [.app: LoomStoreLimits(maxBytes: 4 << 20)]
    public var accountMaxBytes: Int = 64 << 20
    public var accountMaxNamespaces: Int = 2000
    public var untrustedMaxBytes: Int = 16 << 20
    public var untrustedMaxNamespaces: Int = 500
    public var untrustedOpsPerSecond: Double = 256
    public var untrustedOpsBurst: Double = 1024
    public var maxPendingBatches: Int = 64
    public var flushDelay: TimeInterval = 0.25
    public var untrustedFlushDelay: TimeInterval = 2
    public var preloadBytes: Int = 256 << 10
    public var xpcRequestsPerSecond: Double = 32
    public var xpcRequestsBurst: Double = 128
    public var xpcMaxRequestBytes: Int = 2 << 20
    public var xpcMaxOps: Int = 256
    public var xpcMaxProtocolErrors: Int = 8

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
