import Foundation
import PlatformServices

public final class LinuxTimeZoneBus {
    public enum Change {
        case properties(changed: [String], invalidated: [String])
        case owner
    }

    private let observe: (@escaping (Change) -> Void) -> PlatformObservation?

    public init(observe: @escaping (@escaping (Change) -> Void) -> PlatformObservation?) {
        self.observe = observe
    }

    public func onZoneChange(_ handler: @escaping () -> Void) -> PlatformObservation? {
        observe { change in
            switch change {
            case .owner: handler()
            case let .properties(changed, invalidated):
                if (changed + invalidated).contains("Timezone") { handler() }
            }
        }
    }
}

public final class LinuxTimeZone {
    public typealias Watch = (_ directory: String, _ changed: @escaping () -> Void) -> PlatformObservation?
    public typealias Schedule = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation

    public static let settleTime: TimeInterval = 0.25
    public static let scheduleOnBackgroundQueue: Schedule = PlatformBlockObservation.scheduleOnBackgroundQueue
    public static let watch: Watch = { directory, changed in
        Platform.current.regularFiles.observeDirectory(directory, queue: DispatchQueue(label: "org.telegram.LinuxTimeZone", qos: .utility)) { _ in changed() }
    }

    private let lock = NSLock()
    private let zoneFile: String
    private let apply: () -> Void
    private let notify: () -> Void
    private let schedule: Schedule
    private let deliver: (@escaping () -> Void) -> Void
    private var signature: LinuxFileSignature
    private var pending: PlatformObservation?
    private var observations: [PlatformObservation] = []
    private var generation: UInt64? = 0

    public static func system(bus: LinuxTimeZoneBus? = nil, watch: Watch? = LinuxTimeZone.watch,
                              environment: [String: String] = ProcessInfo.processInfo.environment) -> LinuxTimeZone? {
        environment["TZ"] == nil ? LinuxTimeZone(bus: bus, watch: watch) : nil
    }

    public init(zoneFile: String = "/etc/localtime", bus: LinuxTimeZoneBus?, watch: Watch?,
                apply: @escaping () -> Void = LinuxTimeZone.refreshSystem,
                notify: @escaping () -> Void = { NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil) },
                schedule: @escaping Schedule = LinuxTimeZone.scheduleOnBackgroundQueue,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.zoneFile = zoneFile
        self.apply = apply
        self.notify = notify
        self.schedule = schedule
        self.deliver = deliver
        signature = LinuxFileSignature(zoneFile)
        if let observation = bus?.onZoneChange({ [weak self] in self?.changed() }) { observations.append(observation) }
        let directory = zoneFile.pathWithSingleSlashes.deletingLastPathComponent
        if let observation = watch?(directory.isEmpty ? "/" : directory, { [weak self] in self?.changed() }) { observations.append(observation) }
    }

    deinit { stop() }

    public func stop() {
        let ended = lock.withLock { () -> [PlatformObservation] in
            generation = nil
            defer { observations = []; pending = nil }
            return observations + (pending.map { [$0] } ?? [])
        }
        ended.forEach { $0.cancel() }
    }

    public static func refreshSystem() {
        NSTimeZone.resetSystemTimeZone()
        tzset()
    }

    func changed() {
        let change = lock.withLock { () -> (UInt64, PlatformObservation?)? in
            guard let generation else { return nil }
            let request = generation + 1
            self.generation = request
            defer { pending = nil }
            return (request, pending)
        }
        guard let (request, previous) = change else { return }
        previous?.cancel()
        let next = schedule(Self.settleTime) { [weak self] in self?.settle(request) }
        let installed = lock.withLock {
            guard generation == request else { return false }
            pending = next
            return true
        }
        if !installed { next.cancel() }
    }

    private func settle(_ request: UInt64) {
        let now = LinuxFileSignature(zoneFile)
        let isChanged = lock.withLock { () -> Bool in
            guard generation == request, now != signature else { return false }
            signature = now
            return true
        }
        guard isChanged else { return }
        deliver { [weak self] in
            guard let self, self.lock.withLock({ self.generation != nil }) else { return }
            self.apply()
            self.notify()
        }
    }
}
