public enum CrashRecoveryUpdateState: Equatable, Sendable {
    case checking
    case downloading(version: String, current: Int, total: Int)
    case preparing(version: String)
    case readyToInstall(version: String)
    case installing
    case upToDate
    case failed
}
