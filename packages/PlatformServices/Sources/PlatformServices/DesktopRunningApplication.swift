package final class DesktopRunningApplication: PlatformRunningApplication {
    private let pid: Int32
    private let currentPID: () -> Int32
    private let live: () -> Bool
    private let name: () -> String?
    private let identifier: () -> String?
    private let activation: () -> (() -> Void)?

    package init(pid: Int32, currentPID: @escaping () -> Int32, live: @escaping () -> Bool,
                 name: @escaping () -> String?, identifier: @escaping () -> String?, activation: @escaping () -> (() -> Void)?) {
        self.pid = pid
        self.currentPID = currentPID
        self.live = live
        self.name = name
        self.identifier = identifier
        self.activation = activation
    }

    package var isCurrent: Bool { pid == currentPID() }
    package var isTerminated: Bool { !live() }
    package var localizedName: String? { name() }
    package var bundleIdentifier: String? { identifier() }
    package var canActivate: Bool { !isTerminated && activation() != nil }
    package func activate() { if !isTerminated { activation()?() } }

    package static func process<Record>(_ pid: Int32, read: @escaping (Int32) -> Record?, startTime: KeyPath<Record, UInt64>) -> (initial: Record, live: () -> Record?)? {
        guard pid > 0, let initial = read(pid) else { return nil }
        let stamp = initial[keyPath: startTime]
        return (initial, { read(pid).flatMap { $0[keyPath: startTime] == stamp ? $0 : nil } })
    }
}
