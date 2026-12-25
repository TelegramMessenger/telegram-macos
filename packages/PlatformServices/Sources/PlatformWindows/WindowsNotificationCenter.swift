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

public final class WindowsNotificationCenter: DesktopNotifications {
    private struct Record {
        let number: UInt64
        let notification: PlatformDeliveredNotification
        let canReply: Bool
        let canDismiss: Bool
        let picture: URL?

        var tag: String { "\(number)" }
    }

    private let bus: WindowsToastBus
    private let packagedSounds: [String: String]
    private let pictures: WindowsToastPictures
    private let session = UUID().uuidString
    private var records: [Key: Record] = [:]
    private var lastNumber: UInt64 = 0

    public init(bus: WindowsToastBus, packagedSounds: [String: String] = [:], pictures: URL? = nil, isolate: ((@escaping () -> Void) -> Void)? = nil,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.bus = bus
        self.packagedSounds = packagedSounds
        self.pictures = WindowsToastPictures(folder: pictures)
        super.init(label: "org.telegram.windows-notifications", isolate: isolate, deliver: deliver)
        keep(bus.observe { [weak self] arguments, input in self?.onQueue { $0.respond(arguments, input) } })
        onQueue {
            $0.bus.removeAll()
            $0.pictures.removeAll()
        }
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
            let result = Result { try center.show(request) }
            center.dispatch { [weak center] in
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

    public override func deliveredItems() -> [PlatformDeliveredNotification] {
        if let shown = try? bus.shownTags(in: session) {
            for (key, record) in records where !shown.contains(record.tag) { forget(key, record) }
        }
        return records.values.sorted { $0.number < $1.number }.map(\.notification)
    }

    public override func removeDelivered(identifiers: [String]) {
        let identifiers = Set(identifiers)
        onQueue { center in
            for (key, record) in center.records where identifiers.contains(key.identifier) { center.remove(key, record) }
        }
    }

    private func onQueue(ifReleased fallback: (() -> Void)? = nil, _ body: @escaping (WindowsNotificationCenter) -> Void) {
        run(ifReleased: fallback) { ($0 as? WindowsNotificationCenter).map(body) }
    }

    private func withSetting(_ body: @escaping (WindowsToastSetting) -> Void) {
        onQueue(ifReleased: { body(.unavailable) }) { center in
            let setting = center.bus.setting
            center.setSupported(setting != .unavailable)
            center.dispatch { body(setting) }
        }
    }

    private func show(_ request: PlatformNotificationRequest) throws -> PlatformDeliveredNotification {
        let key = Key(request)
        let notification = PlatformDeliveredNotification(identifier: request.identifier, userInfo: request.userInfo)
        lastNumber += 1
        let reply = replyAction(for: request.categoryIdentifier)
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
        deliverResponse(record.notification, response)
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
