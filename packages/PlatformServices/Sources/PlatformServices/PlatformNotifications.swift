import Foundation

public enum PlatformNotificationAuthorization: Hashable {
    case notDetermined
    case denied
    case authorized
    case provisional
    case unsupported
}

public struct PlatformNotificationRequest {
    public var identifier: String
    public var title: String
    public var subtitle: String?
    public var body: String
    public var soundName: String?
    public var filterCriteria: String?
    public var categoryIdentifier: String?
    public var userInfo: [String: Any]
    public var image: PlatformImage?
    public var hasActionButton: Bool
    public var dismissButtonTitle: String?

    public static let defaultSoundName = "default"

    public var soundFile: String? {
        guard let bytes = soundName?.utf8, !bytes.contains(0) else { return nil }
        let isPath = bytes.first == UInt8(ascii: "/") || bytes.first == UInt8(ascii: "\\") || bytes.dropFirst().first == UInt8(ascii: ":")
        return isPath ? soundName : nil
    }

    public init(identifier: String, title: String, subtitle: String? = nil, body: String, soundName: String? = nil, categoryIdentifier: String? = nil,
                userInfo: [String: Any] = [:], image: PlatformImage? = nil,
                hasActionButton: Bool = true, dismissButtonTitle: String? = nil) {
        self.identifier = identifier
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.soundName = soundName
        self.categoryIdentifier = categoryIdentifier
        self.userInfo = userInfo
        self.image = image
        self.hasActionButton = hasActionButton
        self.dismissButtonTitle = dismissButtonTitle
    }
}

public struct PlatformNotificationReplyAction {
    public var identifier: String
    public var title: String
    public var buttonTitle: String
    public var placeholder: String

    public init(identifier: String, title: String, buttonTitle: String, placeholder: String) {
        self.identifier = identifier
        self.title = title
        self.buttonTitle = buttonTitle
        self.placeholder = placeholder
    }
}

public struct PlatformNotificationCategory {
    public var identifier: String
    public var reply: PlatformNotificationReplyAction?

    public init(identifier: String, reply: PlatformNotificationReplyAction? = nil) {
        self.identifier = identifier
        self.reply = reply
    }
}

public struct PlatformDeliveredNotification {
    public let identifier: String
    public let userInfo: [String: Any]

    public init(identifier: String, userInfo: [String: Any]) {
        self.identifier = identifier
        self.userInfo = userInfo
    }

    package init(_ request: PlatformNotificationRequest) { self.init(identifier: request.identifier, userInfo: request.userInfo) }
}

public enum PlatformNotificationResponse {
    case opened
    case replied(String)
    case dismissedWithButton
}

public protocol PlatformNotificationsDelegate: AnyObject {
    func platformNotification(_ notification: PlatformDeliveredNotification, shouldPresent completion: @escaping (Bool) -> Void)
    func platformNotificationDelivered(_ notification: PlatformDeliveredNotification)
    func platformNotification(_ notification: PlatformDeliveredNotification, didReceive response: PlatformNotificationResponse)
}

public extension PlatformNotificationsDelegate {
    func platformNotification(_ notification: PlatformDeliveredNotification, shouldPresent completion: @escaping (Bool) -> Void) {
        completion(true)
    }
}

public protocol PlatformNotifications: AnyObject {
    var isSupported: Bool { get }
    var delegate: PlatformNotificationsDelegate? { get set }
    func setCategories(_ categories: [PlatformNotificationCategory])
    func requestAuthorization(_ completion: @escaping (Bool) -> Void)
    func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void)
    func soundsEnabled(_ completion: @escaping (Bool) -> Void)
    func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?)
    func delivered(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void)
    func pending(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void)
    func removeDelivered(identifiers: [String])
    func removePending(identifiers: [String])
}
