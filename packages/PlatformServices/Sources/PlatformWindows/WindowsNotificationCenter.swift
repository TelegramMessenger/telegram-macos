import Foundation
import Dispatch
import PlatformServices

public struct WindowsToastIdentity: Hashable, Sendable {
    public let group: String
    public let tag: String

    public init(group: String, tag: String) {
        self.group = group
        self.tag = tag
    }
}

public struct WindowsToast: Equatable, Sendable {
    public let identity: WindowsToastIdentity
    public let xml: String

    public init(identity: WindowsToastIdentity, xml: String) {
        self.identity = identity
        self.xml = xml
    }
}

public enum WindowsToastEvent: Sendable {
    case activated(WindowsToastIdentity)
    case replied(WindowsToastIdentity, String)
    case dismissed(WindowsToastIdentity)
}

public protocol WindowsToastTransport: AnyObject {
    func show(_ toast: WindowsToast, completion: @escaping (Bool) -> Void)
    func remove(_ identity: WindowsToastIdentity)
    func list(_ completion: @escaping ([WindowsToastIdentity]) -> Void)
    func observe(_ handler: @escaping (WindowsToastEvent) -> Void) -> PlatformObservation
}

public enum WindowsNotificationError: Error, Equatable {
    case unavailable
    case rejected
}

public enum WindowsToastBuilder {
    public static let maximumPayloadBytes = 5 * 1024

    public static func xml(title: String, subtitle: String?, body: String, reply: PlatformNotificationReplyAction?, dismissButtonTitle: String?) -> String {
        var title = limit(title)
        var subtitle = limit(subtitle ?? "")
        var body = limit(body)
        var dismiss = limit(dismissButtonTitle ?? "")
        var replyTitle = limit(reply?.buttonTitle ?? "")
        var replyPlaceholder = limit(reply?.placeholder ?? "")

        func render() -> String {
            var texts = "<text>" + escape(title) + "</text>"
            if !subtitle.isEmpty {
                texts += "<text>" + escape(subtitle) + "</text>"
            }
            if !body.isEmpty {
                texts += "<text>" + escape(body) + "</text>"
            }
            var actions = ""
            if reply != nil || !dismiss.isEmpty {
                actions = "<actions>"
                if reply != nil {
                    actions += "<input id=\"reply\" type=\"text\" placeHolderContent=\"" + escape(replyPlaceholder) + "\"/>"
                }
                if !dismiss.isEmpty {
                    actions += "<action content=\"" + escape(dismiss) + "\" arguments=\"dismiss\"/>"
                }
                if reply != nil {
                    actions += "<action content=\"" + escape(replyTitle) + "\" arguments=\"reply\" hint-inputId=\"reply\"/>"
                }
                actions += "</actions>"
            }
            return "<toast><visual><binding template=\"ToastGeneric\">" + texts + "</binding></visual>" + actions + "</toast>"
        }

        var xml = render()
        while xml.utf8.count > maximumPayloadBytes {
            if !body.isEmpty {
                body.removeLast()
            } else if !title.isEmpty {
                title.removeLast()
            } else if !subtitle.isEmpty {
                subtitle.removeLast()
            } else if !replyPlaceholder.isEmpty {
                replyPlaceholder.removeLast()
            } else if !replyTitle.isEmpty {
                replyTitle.removeLast()
            } else if !dismiss.isEmpty {
                dismiss.removeLast()
            } else {
                break
            }
            xml = render()
        }
        return xml
    }

    static func sanitized(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where isXMLScalar(scalar) {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    private static func limit(_ text: String) -> String {
        String(sanitized(text).prefix(2_000))
    }

    private static func isXMLScalar(_ scalar: UnicodeScalar) -> Bool {
        let value = scalar.value
        return value == 0x9 || value == 0xA || value == 0xD
            || (value >= 0x20 && value <= 0xD7FF)
            || (value >= 0xE000 && value <= 0xFFFD)
            || (value >= 0x10000 && value <= 0x10FFFF)
    }

    private static func escape(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for character in text {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            default: result.append(character)
            }
        }
        return result
    }
}

public final class WindowsNotificationCenter: PlatformNotifications {
    private struct Key: Hashable {
        let account: Int64?
        let identifier: String
    }

    private struct Record {
        let identity: WindowsToastIdentity
        let notification: PlatformDeliveredNotification
        let offersReply: Bool
        let offersDismiss: Bool
    }

    public weak var delegate: PlatformNotificationsDelegate?

    private let transport: WindowsToastTransport
    private let isolate: (@escaping () -> Void) -> Void
    private let deliver: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var supported = true
    private var observation: PlatformObservation?
    private var replies: [String: PlatformNotificationReplyAction] = [:]
    private var groups: [Int64?: String] = [:]
    private var identities: [Key: WindowsToastIdentity] = [:]
    private var nextGroup = 0
    private var nextTag = 0
    private var records: [Key: Record] = [:]
    private var keysByIdentity: [WindowsToastIdentity: Key] = [:]

    public init(transport: WindowsToastTransport, isolate: ((@escaping () -> Void) -> Void)? = nil,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        let queue = DispatchQueue(label: "org.telegram.windows-notifications")
        self.transport = transport
        self.isolate = isolate ?? { queue.async(execute: $0) }
        self.deliver = deliver
        observation = transport.observe { [weak self] event in self?.run { $0.receive(event) } }
    }

    deinit {
        observation?.cancel()
    }

    public var isSupported: Bool {
        lock.lock()
        defer { lock.unlock() }
        return supported
    }

    public func setCategories(_ categories: [PlatformNotificationCategory]) {
        run { center in
            center.replies = [:]
            for category in categories {
                center.replies[category.identifier] = category.reply
            }
        }
    }

    public func requestAuthorization(_ completion: @escaping (Bool) -> Void) {
        deliver { [weak self] in completion(self?.isSupported == true) }
    }

    public func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void) {
        deliver { [weak self] in completion(self?.isSupported == true ? .authorized : .unsupported) }
    }

    public func soundsEnabled(_ completion: @escaping (Bool) -> Void) {
        deliver { completion(true) }
    }

    public func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) {
        run { $0.submit(request, completion: completion) }
    }

    public func delivered(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) {
        run { center in
            guard center.isSupported else {
                center.deliver { completion([]) }
                return
            }
            center.transport.list { [weak center] active in
                center?.run { current in
                    let active = Set(active)
                    current.prune(active: active)
                    let notifications = current.records.values.sorted { $0.identity.tag < $1.identity.tag }.map(\.notification)
                    current.deliver { completion(notifications) }
                }
            }
        }
    }

    public func pending(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) {
        deliver { completion([]) }
    }

    public func removeDelivered(identifiers: [String]) {
        run { center in
            let identifiers = Set(identifiers)
            let keys = center.records.keys.filter { identifiers.contains($0.identifier) }
            for key in keys {
                if let record = center.records.removeValue(forKey: key) {
                    center.keysByIdentity.removeValue(forKey: record.identity)
                    center.transport.remove(record.identity)
                }
            }
        }
    }

    public func removePending(identifiers: [String]) {}

    private func run(_ body: @escaping (WindowsNotificationCenter) -> Void) {
        isolate { [weak self] in
            if let self = self {
                body(self)
            }
        }
    }

    private func identity(for key: Key) -> WindowsToastIdentity {
        if let existing = identities[key] {
            return existing
        }
        let group: String
        if let existing = groups[key.account] {
            group = existing
        } else {
            nextGroup += 1
            group = "a\(nextGroup)"
            groups[key.account] = group
        }
        nextTag += 1
        let identity = WindowsToastIdentity(group: group, tag: "t\(nextTag)")
        identities[key] = identity
        return identity
    }

    private func submit(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) {
        guard isSupported else {
            deliver { completion?(WindowsNotificationError.unavailable) }
            return
        }
        let key = Key(account: request.userInfo["accountId"] as? Int64, identifier: request.identifier)
        let identity = identity(for: key)
        let reply = request.categoryIdentifier.flatMap { replies[$0] }
        let xml = WindowsToastBuilder.xml(title: request.title, subtitle: request.subtitle, body: request.body, reply: reply, dismissButtonTitle: request.dismissButtonTitle)
        transport.show(WindowsToast(identity: identity, xml: xml)) { [weak self] accepted in
            self?.run { center in
                guard accepted else {
                    center.deliver { completion?(WindowsNotificationError.rejected) }
                    return
                }
                center.transport.list { [weak center] active in
                    center?.run { current in
                        let notification = PlatformDeliveredNotification(identifier: request.identifier, userInfo: request.userInfo)
                        if active.contains(identity) {
                            let record = Record(identity: identity, notification: notification, offersReply: reply != nil, offersDismiss: request.dismissButtonTitle != nil)
                            current.records[key] = record
                            current.keysByIdentity[identity] = key
                            current.deliver {
                                completion?(nil)
                                current.delegate?.platformNotificationDelivered(notification)
                            }
                        } else {
                            current.records.removeValue(forKey: key)
                            current.keysByIdentity.removeValue(forKey: identity)
                            current.deliver { completion?(nil) }
                        }
                    }
                }
            }
        }
    }

    private func prune(active: Set<WindowsToastIdentity>) {
        let gone = records.filter { !active.contains($0.value.identity) }
        for (key, record) in gone {
            records.removeValue(forKey: key)
            keysByIdentity.removeValue(forKey: record.identity)
        }
    }

    private func receive(_ event: WindowsToastEvent) {
        switch event {
        case let .activated(identity):
            respond(identity, .opened, requiresReply: false, requiresDismiss: false)
        case let .replied(identity, text):
            respond(identity, .replied(text), requiresReply: true, requiresDismiss: false)
        case let .dismissed(identity):
            respond(identity, .dismissedWithButton, requiresReply: false, requiresDismiss: true)
        }
    }

    private func respond(_ identity: WindowsToastIdentity, _ response: PlatformNotificationResponse, requiresReply: Bool, requiresDismiss: Bool) {
        guard let key = keysByIdentity[identity], let record = records[key] else {
            return
        }
        if requiresReply && !record.offersReply {
            return
        }
        if requiresDismiss && !record.offersDismiss {
            return
        }
        keysByIdentity.removeValue(forKey: identity)
        records.removeValue(forKey: key)
        deliver { [weak self] in
            self?.delegate?.platformNotification(record.notification, didReceive: response)
        }
    }
}
