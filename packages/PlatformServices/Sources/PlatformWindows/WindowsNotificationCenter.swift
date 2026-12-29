import Foundation
import PlatformServices

public enum WindowsNotificationError: Error {
    case cancelled
}

public enum WindowsToastSetting {
    case enabled
    case disabled
    case unavailable
}

public protocol WindowsToastBus: AnyObject {
    var setting: WindowsToastSetting { get }
    var isUnrestricted: Bool { get }
    func observe(_ activated: @escaping (_ arguments: String, _ input: String?) -> Void) -> PlatformObservation
    func show(_ toast: WindowsToast) throws
    func shownTags(in group: String) throws -> Set<String>
    func remove(tag: String, group: String)
    func removeAll()
}

public extension WindowsToastBus {
    var isUnrestricted: Bool { false }
}

public final class WindowsNotificationCenter: DesktopNotifications {
    private struct Record {
        let number: UInt64
        let notification: PlatformDeliveredNotification
        let canReply: Bool
        let canDismiss: Bool
        var picture: URL?
        var expires: TimeInterval? = nil

        var tag: String { "\(number)" }
    }

    private let bus: WindowsToastBus
    private let pictures: WindowsToastPictures
    private let session = UUID().uuidString
    private var records: [Key: Record] = [:]
    private var lastNumber: UInt64 = 0
    var uptime = { ProcessInfo.processInfo.systemUptime }

    public init(bus: WindowsToastBus, pictures: URL? = nil, isolate: ((@escaping () -> Void) -> Void)? = nil,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
                sounds: @escaping () -> PlatformSounds = { Platform.current.sounds }, soundPause: TimeInterval = 0.5) {
        self.bus = bus
        self.pictures = WindowsToastPictures(folder: pictures)
        super.init(label: "org.telegram.windows-notifications", isolate: isolate, deliver: deliver, sounds: sounds, soundPause: soundPause)
        keep(bus.observe { [weak self] arguments, input in self?.onQueue { $0.respond(arguments, input) } })
        withSetting { _ in }
    }

    public override func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void) {
        withSetting { setting in
            switch setting {
            case .enabled: completion(.authorized)
            case .disabled: completion(.denied)
            case .unavailable: completion(.unsupported)
            }
        }
    }

    public override func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) {
        onQueue(ifReleased: { completion?(WindowsNotificationError.cancelled) }) { center in
            do { center.deliverDelivered(try center.show(request), completion: completion) }
            catch { center.dispatch { completion?(error) } }
        }
    }

    public override func deliveredItems() -> [PlatformDeliveredNotification] {
        let shown = try? bus.shownTags(in: session), now = uptime()
        for (key, record) in records {
            if shown?.contains(record.tag) == true { records[key]?.expires = nil }
            else if record.expires.map({ $0 <= now }) == true { records[key] = nil }
            else if record.expires == nil, shown != nil {
                pictures.remove(record.picture)
                records[key]?.picture = nil
                records[key]?.expires = now + 5
            }
        }
        return records.values.filter { $0.expires == nil }.sorted { $0.number < $1.number }.map(\.notification)
    }

    public override func removeDelivered(identifiers: [String]) {
        let identifiers = Set(identifiers)
        onQueue { center in
            for (key, record) in center.records where identifiers.contains(key.identifier) { center.remove(key, record) }
        }
    }

    public override func removeEarlierRuns() {
        bus.removeAll()
        pictures.removeAll()
    }

    public override func removeShown() { for (key, record) in records { remove(key, record) } }

    private func withSetting(_ body: @escaping (WindowsToastSetting) -> Void) {
        onQueue(ifReleased: { body(.unavailable) }) { center in
            let setting = center.bus.setting
            center.setSupported(setting != .unavailable)
            center.dispatch { body(setting) }
        }
    }

    private func show(_ request: PlatformNotificationRequest) throws -> PlatformDeliveredNotification {
        limitToThisRun()
        let key = Key(request)
        let playsTone = request.soundFile != nil && bus.isUnrestricted
        lastNumber += 1
        let reply = replyAction(for: request.categoryIdentifier)
        let record = Record(number: records[key]?.number ?? lastNumber, notification: PlatformDeliveredNotification(request),
                            canReply: reply != nil, canDismiss: request.dismissButtonTitle != nil,
                            picture: request.image.flatMap { pictures.save($0, name: "\(session)-\(lastNumber)") })
        do {
            try bus.show(WindowsToast(request, reply: reply, picture: record.picture, tag: record.tag, group: session, isSilent: playsTone))
        } catch {
            pictures.remove(record.picture)
            throw error
        }
        pictures.remove(records[key]?.picture)
        records[key] = record
        if playsTone { playSound(of: request) }
        return record.notification
    }

    private func respond(_ arguments: String, _ input: String?) {
        let parts = arguments.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == session, let action = WindowsToastAction(rawValue: String(parts[2])),
              let (key, record) = records.first(where: { $0.value.tag == parts[1] }),
              record.expires.map({ $0 > uptime() }) ?? true,
              action != .reply || record.canReply, action != .dismiss || record.canDismiss else { return }
        remove(key, record)
        guard let response = action.response(input) else { return }
        deliverResponse(record.notification, response)
    }

    private func remove(_ key: Key, _ record: Record) {
        records[key] = nil
        pictures.remove(record.picture)
        bus.remove(tag: record.tag, group: session)
    }
}
