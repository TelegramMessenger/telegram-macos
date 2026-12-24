import Foundation
import PlatformServices

public protocol LinuxFileChanges: AnyObject {
    func watch(directory: String, _ handler: @escaping () -> Void) -> PlatformObservation?
}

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
    struct Signature: Equatable {
        let target: String?
        let identity: [String]
    }

    public static let settleTime: TimeInterval = 0.25

    private let lock = NSLock()
    private let zoneFile: String
    private let apply: () -> Void
    private let notify: () -> Void
    private let schedule: PortalLocation.Schedule
    private let deliver: (@escaping () -> Void) -> Void
    private var signature: Signature
    private var pending: PlatformObservation?
    private var observations: [PlatformObservation] = []
    private var isStopped = false

    public static func system(bus: LinuxTimeZoneBus? = nil, files: LinuxFileChanges? = nil,
                              environment: [String: String] = ProcessInfo.processInfo.environment) -> LinuxTimeZone? {
        guard environment["TZ"] == nil else { return nil }
        #if os(Linux)
        let files = files ?? LinuxInotify()
        #else
        guard let files else { return nil }
        #endif
        return LinuxTimeZone(bus: bus, files: files)
    }

    public init(zoneFile: String = "/etc/localtime", bus: LinuxTimeZoneBus?, files: LinuxFileChanges?,
                apply: @escaping () -> Void = LinuxTimeZone.refreshSystem,
                notify: @escaping () -> Void = { NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil) },
                schedule: @escaping PortalLocation.Schedule = PortalLocation.scheduleOnBackgroundQueue,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.zoneFile = zoneFile
        self.apply = apply
        self.notify = notify
        self.schedule = schedule
        self.deliver = deliver
        signature = Self.signature(of: zoneFile)
        if let observation = bus?.onZoneChange({ [weak self] in self?.changed() }) { observations.append(observation) }
        let directory = (zoneFile as NSString).deletingLastPathComponent
        if let observation = files?.watch(directory: directory.isEmpty ? "/" : directory, { [weak self] in self?.changed() }) { observations.append(observation) }
    }

    deinit { stop() }

    public func stop() {
        let ended = lock.withLock { () -> [PlatformObservation] in
            isStopped = true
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
        let (isRunning, previous) = lock.withLock { () -> (Bool, PlatformObservation?) in
            defer { pending = nil }
            return (!isStopped, pending)
        }
        previous?.cancel()
        guard isRunning else { return }
        let next = schedule(Self.settleTime) { [weak self] in self?.settle() }
        let isStoppedNow = lock.withLock { () -> Bool in
            if !isStopped { pending = next }
            return isStopped
        }
        if isStoppedNow { next.cancel() }
    }

    private func settle() {
        let now = Self.signature(of: zoneFile)
        let isChanged = lock.withLock { () -> Bool in
            guard !isStopped, now != signature else { return false }
            signature = now
            return true
        }
        guard isChanged else { return }
        deliver { [weak self] in
            guard let self, !self.lock.withLock({ self.isStopped }) else { return }
            self.apply()
            self.notify()
        }
    }

    static func signature(of path: String) -> Signature {
        let manager = FileManager.default
        let target = try? manager.destinationOfSymbolicLink(atPath: path)
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard let attributes = try? manager.attributesOfItem(atPath: resolved) else { return Signature(target: target, identity: []) }
        let time = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970
        let size = (attributes[.size] as? NSNumber)?.stringValue
        let node = (attributes[.systemFileNumber] as? NSNumber)?.stringValue
        return Signature(target: target, identity: [resolved, time.map { String($0) } ?? "", size ?? "", node ?? ""])
    }
}

#if os(Linux)
public final class LinuxInotify: LinuxFileChanges {
    public init() {}

    public func watch(directory: String, _ handler: @escaping () -> Void) -> PlatformObservation? {
        let descriptor = inotify_init1(Int32(IN_NONBLOCK | IN_CLOEXEC))
        guard descriptor >= 0 else { return nil }
        let events = UInt32(IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO | IN_ATTRIB | IN_CLOSE_WRITE)
        guard inotify_add_watch(descriptor, directory, events) >= 0 else {
            close(descriptor)
            return nil
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: DispatchQueue(label: "org.telegram.LinuxInotify", qos: .utility))
        source.setEventHandler {
            var buffer = [UInt8](repeating: 0, count: 4096)
            while read(descriptor, &buffer, buffer.count) > 0 {}
            handler()
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return PlatformBlockObservation { source.cancel() }
    }
}
#endif
