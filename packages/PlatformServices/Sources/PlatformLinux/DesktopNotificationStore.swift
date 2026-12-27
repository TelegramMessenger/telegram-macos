import Foundation
import PlatformServices
import TelegramRust

public struct DesktopNotificationStore {
    public enum Command: Equatable {
        case notify(ticket: UInt64, replaces: UInt32, call: DesktopNotificationCall)
        case close(UInt32)
    }

    public enum Event {
        case delivered(PlatformDeliveredNotification)
        case response(PlatformDeliveredNotification, PlatformNotificationResponse)
    }

    public struct Update {
        public var commands: [Command] = []
        public var events: [Event] = []
        var supersededTickets: [UInt64] = []
    }

    private static let pictures = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first.flatMap(startPictures)

    static func startPictures(in cache: URL) -> URL? {
        let files = FileManager.default
        let root = cache.appendingPathComponent("org.telegram.desktop-notifications", isDirectory: true)
        let pid = String(ProcessInfo.processInfo.processIdentifier)
        let folder = root.appendingPathComponent(pid, isDirectory: true)
        do {
            try files.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard try files.attributesOfItem(atPath: root.path)[.type] as? FileAttributeType == .typeDirectory else { return nil }
            for name in try files.contentsOfDirectory(atPath: root.path) where Int32(name) != nil {
                if name == pid || !files.fileExists(atPath: "/proc/\(name)") { try? files.removeItem(at: root.appendingPathComponent(name)) }
            }
            try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            return folder
        } catch { return nil }
    }

    private final class Picture {
        let file: URL

        init?(_ image: PlatformImage) {
            guard let folder = pictures else { return nil }
            file = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
            guard DesktopNotifications.writePicture(image, to: file) else { return nil }
        }

        deinit { try? FileManager.default.removeItem(at: file) }
    }

    private final class Rules {
        private let id: UInt64

        init(_ answer: TelegramRustAnswer = telegram_notification_store_open(0, [], 0)) { id = answer.object ?? 0 }
        deinit { _ = loom_bridge_free(id) }

        func copy() -> Rules { Rules(telegram_notification_store_copy(id, [], 0)) }

        func ask(_ step: String, _ values: [String?]) -> [[String]] {
            let input = telegramRustFields([step] + values)
            return telegram_notification_store_step(id, input, input.count).lines
        }
    }

    private var rules = Rules()
    private var notifications: [UInt64: PlatformDeliveredNotification] = [:]
    private var pictures: [UInt64: Picture] = [:]

    public init() { _ = Self.pictures }

    public var pending: [PlatformDeliveredNotification] { list("pending") }
    public var delivered: [PlatformDeliveredNotification] { list("delivered") }

    private func list(_ step: String) -> [PlatformDeliveredNotification] {
        rules.ask(step, []).compactMap { UInt64($0[1]).flatMap { notifications[$0] } }
    }

    private mutating func change(_ step: String, _ values: [String?] = [], post: (UInt64, UInt32) -> Command? = { _, _ in nil })
        -> (update: Update, tickets: [UInt64], banners: [UInt64: UInt32]) {
        if !isKnownUniquelyReferenced(&rules) { rules = rules.copy() }
        var update = Update(), tickets: [UInt64] = [], banners: [UInt64: UInt32] = [:]
        for line in rules.ask(step, values) {
            guard let number = UInt64(line[1]) else { continue }
            let notification = notifications[number]
            func respond(_ response: PlatformNotificationResponse) {
                if let notification { update.events.append(.response(notification, response)) }
            }
            switch line[0] {
            case "notify": post(number, UInt32(line[2]) ?? 0).map { update.commands.append($0) }
            case "close": update.commands.append(.close(UInt32(number)))
            case "delivered": notification.map { update.events.append(.delivered($0)) }
            case "opened": respond(.opened)
            case "dismissed": respond(.dismissedWithButton)
            case "replied": respond(.replied(line[2]))
            case "superseded": update.supersededTickets.append(number)
            case "ticket": tickets.append(number)
            case "banner": banners[number] = UInt32(line[2])
            case "picture": pictures[number] = nil
            default: (notifications[number], pictures[number]) = (nil, nil)
            }
        }
        return (update, tickets, banners)
    }

    public mutating func post(_ request: PlatformNotificationRequest, call: DesktopNotificationCall) -> Update {
        var call = call
        let picture = request.image.flatMap(Picture.init)
        if let picture { call.hints["image-path"] = .string(picture.file.absoluteString) }
        let key = DesktopNotifications.Key(request)
        let update = change("post", [key.account.map(String.init), key.identifier] + call.actions) { .notify(ticket: $0, replaces: $1, call: call) }.update
        if case let .notify(ticket, _, _)? = update.commands.first {
            (notifications[ticket], pictures[ticket]) = (PlatformDeliveredNotification(request), picture)
        }
        return update
    }

    public mutating func acknowledge(ticket: UInt64, id: UInt32) -> Update { change("acknowledge", [String(ticket), String(id)]).update }

    public mutating func fail(ticket: UInt64) -> Update { change("fail", [String(ticket)]).update }

    @discardableResult
    public mutating func removePending(identifiers: [String]) -> [UInt64] { change("remove pending", identifiers).tickets }

    mutating func cancelPending(identifiers: [String]) -> (tickets: [UInt64], banners: [UInt64: UInt32]) {
        let removed = change("cancel pending", identifiers)
        return (removed.tickets, removed.banners)
    }

    public mutating func removeDelivered(identifiers: [String]) -> Update { change("remove delivered", identifiers).update }

    public mutating func closed(id: UInt32) { _ = change("closed", [String(id)]) }

    public mutating func invoked(id: UInt32, action: String) -> Update { change("invoked", [String(id), action]).update }

    public mutating func replied(id: UInt32, text: String) -> Update { change("replied", [String(id), text]).update }

    public mutating func serverLost() -> [UInt64] { change("server lost").tickets }
}
