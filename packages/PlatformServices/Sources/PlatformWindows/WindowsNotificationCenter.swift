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
    func observe(_ activated: @escaping (_ arguments: String, _ input: String?) -> Void) -> PlatformObservation
    func show(_ toast: WindowsToast) throws
    func shownTags(in group: String) throws -> Set<String>
    func remove(tag: String, group: String)
    func removeAll()
}

public final class WindowsNotificationCenter: PlatformNotifications {
    private struct Key: Hashable {
        let account: Int64?
        let identifier: String
    }

    private struct Record {
        let number: UInt64
        let notification: PlatformDeliveredNotification
        let canReply: Bool
        let canDismiss: Bool
        let picture: URL?

        var tag: String { "\(number)" }
    }

    public weak var delegate: PlatformNotificationsDelegate?

    private let bus: WindowsToastBus
    private let packagedSounds: [String: String]
    private let pictures: WindowsToastPictures
    private let isolate: (@escaping () -> Void) -> Void
    private let deliver: (@escaping () -> Void) -> Void
    private let session = UUID().uuidString
    private let lock = NSLock()
    private var supported = true
    private var observation: PlatformObservation?
    private var replies: [String: PlatformNotificationReplyAction] = [:]
    private var records: [Key: Record] = [:]
    private var lastNumber: UInt64 = 0

    public init(bus: WindowsToastBus, packagedSounds: [String: String] = [:], pictures: URL? = nil, isolate: ((@escaping () -> Void) -> Void)? = nil,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        let queue = DispatchQueue(label: "org.telegram.windows-notifications")
        self.bus = bus
        self.packagedSounds = packagedSounds
        self.pictures = WindowsToastPictures(folder: pictures)
        self.isolate = isolate ?? { queue.async(execute: $0) }
        self.deliver = deliver
        observation = bus.observe { [weak self] arguments, input in self?.run { $0.respond(arguments, input) } }
        run {
            $0.bus.removeAll()
            $0.pictures.removeAll()
        }
        withSetting { _ in }
    }

    deinit { observation?.cancel() }

    public var isSupported: Bool { lock.withLock { supported } }

    public func setCategories(_ categories: [PlatformNotificationCategory]) {
        run { center in
            center.replies = [:]
            for category in categories { center.replies[category.identifier] = category.reply }
        }
    }

    public func requestAuthorization(_ completion: @escaping (Bool) -> Void) {
        withSetting { completion($0 == .enabled) }
    }

    public func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void) {
        withSetting { setting in
            switch setting {
            case .enabled: completion(.authorized)
            case .disabled: completion(.denied)
            case .unavailable: completion(.unsupported)
            }
        }
    }

    public func soundsEnabled(_ completion: @escaping (Bool) -> Void) {
        withSetting { completion($0 == .enabled) }
    }

    public func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) {
        run(onRelease: { completion?(WindowsNotificationError.cancelled) }) { center in
            let result = Result { try center.show(request) }
            center.deliver { [weak center] in
                switch result {
                case let .success(notification):
                    center?.delegate?.platformNotificationDelivered(notification)
                    completion?(nil)
                case let .failure(error):
                    completion?(error)
                }
            }
        }
    }

    public func delivered(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) {
        run(onRelease: { completion([]) }) { center in
            if let shown = try? center.bus.shownTags(in: center.session) {
                for (key, record) in center.records where !shown.contains(record.tag) { center.forget(key, record) }
            }
            let delivered = center.records.values.sorted { $0.number < $1.number }.map(\.notification)
            center.deliver { completion(delivered) }
        }
    }

    public func pending(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) {
        run(onRelease: { completion([]) }) { $0.deliver { completion([]) } }
    }

    public func removeDelivered(identifiers: [String]) {
        let identifiers = Set(identifiers)
        run { center in
            for (key, record) in center.records where identifiers.contains(key.identifier) { center.remove(key, record) }
        }
    }

    public func removePending(identifiers: [String]) {}

    private func run(onRelease: (() -> Void)? = nil, _ body: @escaping (WindowsNotificationCenter) -> Void) {
        isolate { [weak self, deliver] in
            if let self {
                body(self)
            } else if let onRelease {
                deliver(onRelease)
            }
        }
    }

    private func withSetting(_ body: @escaping (WindowsToastSetting) -> Void) {
        run(onRelease: { body(.unavailable) }) { center in
            let setting = center.bus.setting
            center.lock.withLock { center.supported = setting != .unavailable }
            center.deliver { body(setting) }
        }
    }

    private func show(_ request: PlatformNotificationRequest) throws -> PlatformDeliveredNotification {
        let key = Key(account: request.userInfo["accountId"] as? Int64, identifier: request.identifier)
        let notification = PlatformDeliveredNotification(identifier: request.identifier, userInfo: request.userInfo)
        lastNumber += 1
        let reply = request.categoryIdentifier.flatMap { replies[$0] }
        let record = Record(number: records[key]?.number ?? lastNumber, notification: notification,
                            canReply: reply != nil, canDismiss: request.dismissButtonTitle != nil,
                            picture: request.image.flatMap { pictures.save($0, name: "\(session)-\(lastNumber)") })
        do {
            try bus.show(WindowsToast(request, reply: reply, picture: record.picture, tag: record.tag, group: session, packagedSounds: packagedSounds))
        } catch {
            pictures.remove(record.picture)
            throw error
        }
        pictures.remove(records[key]?.picture)
        records[key] = record
        return notification
    }

    private func respond(_ arguments: String, _ input: String?) {
        guard let arguments = WindowsToastArguments(arguments), arguments.group == session,
              let (key, record) = records.first(where: { $0.value.tag == arguments.tag }),
              arguments.action != .reply || record.canReply,
              arguments.action != .dismiss || record.canDismiss else { return }
        remove(key, record)
        guard let response = arguments.action.response(input) else { return }
        deliver { [weak self] in self?.delegate?.platformNotification(record.notification, didReceive: response) }
    }

    private func remove(_ key: Key, _ record: Record) {
        forget(key, record)
        bus.remove(tag: record.tag, group: session)
    }

    private func forget(_ key: Key, _ record: Record) {
        records[key] = nil
        pictures.remove(record.picture)
    }
}
