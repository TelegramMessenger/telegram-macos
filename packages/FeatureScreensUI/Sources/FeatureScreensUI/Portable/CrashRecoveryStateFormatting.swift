public enum CrashRecoveryUpdateKind: String, Equatable, Sendable {
    case appStore
    case website
    case updater
}

public enum CrashRecoveryStatusSnapshot: Equatable, Sendable {
    case checking
    case downloading(version: String, current: Int, total: Int)
    case preparing(version: String)
    case readyToInstall(version: String)
    case installing
    case upToDate
    case failed
}

public struct CrashRecoveryStatusFields: Equatable, Sendable {
    public let kind: String
    public let version: String?
    public let current: Int?
    public let total: Int?
    public let currentSize: String?
    public let totalSize: String?

    public init(
        kind: String,
        version: String? = nil,
        current: Int? = nil,
        total: Int? = nil,
        currentSize: String? = nil,
        totalSize: String? = nil
    ) {
        self.kind = kind
        self.version = version
        self.current = current
        self.total = total
        self.currentSize = currentSize
        self.totalSize = totalSize
    }
}

public enum CrashRecoveryStateFormatting {
    public static func kindKey(_ kind: CrashRecoveryUpdateKind) -> String {
        kind.rawValue
    }

    public static func statusFields(
        _ status: CrashRecoveryStatusSnapshot,
        formatBytes: (Int64) -> String
    ) -> CrashRecoveryStatusFields {
        switch status {
        case .checking:
            return CrashRecoveryStatusFields(kind: "checking")
        case let .downloading(version, current, total):
            let currentSize = total > 0 ? formatBytes(Int64(current)) : ""
            let totalSize = total > 0 ? formatBytes(Int64(total)) : ""
            return CrashRecoveryStatusFields(
                kind: "downloading",
                version: version,
                current: current,
                total: total,
                currentSize: currentSize,
                totalSize: totalSize
            )
        case let .preparing(version):
            return CrashRecoveryStatusFields(kind: "preparing", version: version)
        case let .readyToInstall(version):
            return CrashRecoveryStatusFields(kind: "readyToInstall", version: version)
        case .installing:
            return CrashRecoveryStatusFields(kind: "installing")
        case .upToDate:
            return CrashRecoveryStatusFields(kind: "upToDate")
        case .failed:
            return CrashRecoveryStatusFields(kind: "failed")
        }
    }
}
