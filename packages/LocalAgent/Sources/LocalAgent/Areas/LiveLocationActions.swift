import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentLiveLocation: Equatable {
    public let person: LocalAgentChat
    public let messageId: Int32
    public let latitude: Double
    public let longitude: Double
    public let accuracy: Int?
    public let heading: Int?
    public let updated: Int32
    public let until: Int32?

    public init(person: LocalAgentChat, messageId: Int32, latitude: Double, longitude: Double, accuracy: Int? = nil, heading: Int? = nil, updated: Int32, until: Int32?) {
        self.person = person
        self.messageId = messageId
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.heading = heading
        self.updated = updated
        self.until = until
    }

    public var json: [String: Any] {
        let formatter = ISO8601DateFormatter()
        var object: [String: Any] = ["person": person.json, "message_id": Int(messageId), "latitude": latitude, "longitude": longitude, "updated": formatter.string(from: Date(timeIntervalSince1970: TimeInterval(updated))), "map": "https://maps.apple.com/?ll=\(latitude),\(longitude)"]
        if let accuracy {
            object["accuracy_m"] = accuracy
        }
        if let heading {
            object["heading"] = heading
        }
        if let until {
            object["until"] = until == Int32.max ? "until turned off" : formatter.string(from: Date(timeIntervalSince1970: TimeInterval(until)))
        }
        return object
    }
}

public protocol LocalAgentLiveLocationEnvironment: AnyObject {
    func liveLocations(in chat: LocalAgentChat) -> [LocalAgentLiveLocation]?
    func startLiveLocation(latitude: Double, longitude: Double, seconds: Int32, in chat: LocalAgentChat) -> String?
    func updateLiveLocation(in chat: LocalAgentChat, latitude: Double?, longitude: Double?, stop: Bool) -> String?
    func followLiveLocation(in chat: LocalAgentChat, until: Date?) -> String?
}

public extension LocalAgentLiveLocationEnvironment {
    func liveLocations(in chat: LocalAgentChat) -> [LocalAgentLiveLocation]? {
        return nil
    }

    func startLiveLocation(latitude: Double, longitude: Double, seconds: Int32, in chat: LocalAgentChat) -> String? {
        return "sharing live locations is not supported here"
    }

    func updateLiveLocation(in chat: LocalAgentChat, latitude: Double?, longitude: Double?, stop: Bool) -> String? {
        return "sharing live locations is not supported here"
    }

    func followLiveLocation(in chat: LocalAgentChat, until: Date?) -> String? {
        return "following this Mac's location is not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performLiveLocation(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        if action == "share_live_location" {
            return shareLiveLocation(params: params, rule: rule, permissions: permissions)
        }
        guard action == "live_locations" else {
            return nil
        }
        return chat(params, permissions: permissions).flatMap { chat in
            self.confirmIfNeeded(rule, self.request(L10n.liveLocationActionsViewLiveLocations(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let locations = self.environment.liveLocations(in: chat) else {
                    return .failure(.failed(L10n.liveLocationActionsLiveLocationsLoadFailed))
                }
                let shared = locations.filter { !permissions.isBlocked($0.person) }
                return .success(["chat": chat.json, "live_locations": shared.map(\.json), "note": shared.isEmpty ? L10n.liveLocationActionsNobodySharing : L10n.liveLocationActionsSharingNote])
            }
        }
    }
}

extension LocalAgentActionDispatcher {
    private func shareLiveLocation(params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError> {
        let operation = LocalAgentActionDispatcher.string(params["action"])?.lowercased() ?? "start"
        guard ["start", "update", "stop"].contains(operation) else {
            return .failure(.invalid("action is start, update or stop"))
        }
        var latitude: Double?
        var longitude: Double?
        if operation != "stop" {
            switch coordinates(params) {
            case let .success(value?):
                latitude = value.latitude
                longitude = value.longitude
            case .success(nil):
                return .failure(.invalid("pass latitude (-90 to 90) and longitude (-180 to 180), or here true for this Mac's location"))
            case let .failure(error):
                return .failure(error)
            }
        }
        let here = params["here"] as? Bool == true || LocalAgentActionDispatcher.string(params["here"])?.lowercased() == "true"
        let follow = here && (params["follow"] as? Bool ?? (LocalAgentActionDispatcher.string(params["follow"]).map { $0.lowercased() != "false" } ?? true))
        return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
            switch operation {
            case "start":
                let minutes = LocalAgentActionDispatcher.string(params["minutes"])?.lowercased()
                let seconds: Int32
                switch minutes {
                case nil, "15":
                    seconds = 15 * 60
                case "60":
                    seconds = 60 * 60
                case "480":
                    seconds = 8 * 60 * 60
                case "until_off":
                    seconds = liveLocationIndefinitePeriod
                default:
                    return .failure(.invalid("minutes is 15, 60, 480 or until_off"))
                }
                let period = seconds == liveLocationIndefinitePeriod ? "until you stop it" : "for \(seconds / 60) minutes"
                return self.confirmIfNeeded(permissions.fullAccess && rule == .allow ? .confirm : rule, LocalAgentConfirmation(title: L10n.liveLocationActionsShareLiveLocationTitle, text: L10n.liveLocationActionsShareLocationConfirmation(String(latitude!), String(longitude!), chat.title, period, follow ? L10n.liveLocationActionsFollowsMac : L10n.liveLocationActionsAgentUpdatesPosition), actionTitle: L10n.liveLocationActionsShare)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.startLiveLocation(latitude: latitude!, longitude: longitude!, seconds: seconds, in: chat) {
                        return .failure(.failed(error))
                    }
                    if follow {
                        let until = seconds == liveLocationIndefinitePeriod ? nil : Date().addingTimeInterval(TimeInterval(seconds))
                        if let error = self.environment.followLiveLocation(in: chat, until: until) {
                            return .success(["chat": chat.json, "sharing": period, "following": false, "note": "Shared, but it won't follow the Mac: \(error)"])
                        }
                        return .success(["chat": chat.json, "sharing": period, "following": true, "note": "It follows this Mac: the point moves when the Mac moves. stop ends it."])
                    }
                    return .success(["chat": chat.json, "sharing": period, "note": "update with new latitude and longitude moves it; stop ends it."])
                }
            case "update":
                return self.confirmIfNeeded(rule, self.request(L10n.liveLocationActionsMoveLiveLocation(chat.title, String(latitude!), String(longitude!)))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.updateLiveLocation(in: chat, latitude: latitude, longitude: longitude, stop: false) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "latitude": latitude!, "longitude": longitude!])
                }
            default:
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.liveLocationActionsStopSharingTitle, text: L10n.liveLocationActionsStopLocationConfirmation(chat.title), actionTitle: L10n.liveLocationActionsStop)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    LocalAgentLiveLocationFollowers.shared.stop(chat.id)
                    if let error = self.environment.updateLiveLocation(in: chat, latitude: nil, longitude: nil, stop: true) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "stopped": true])
                }
            }
        }
    }
}

final class LocalAgentLiveLocationFollowers {
    static let shared = LocalAgentLiveLocationFollowers()
    static let interval: TimeInterval = 60
    static let minimumMove: Double = 50

    private let lock = NSLock()
    private var timers: [String: DispatchSourceTimer] = [:]

    func start(_ chatId: String, until: Date?, tick: @escaping () -> Bool) {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + LocalAgentLiveLocationFollowers.interval, repeating: LocalAgentLiveLocationFollowers.interval)
        timer.setEventHandler { [weak self] in
            if let until, Date() >= until {
                self?.stop(chatId)
            } else if !tick() {
                self?.stop(chatId)
            }
        }
        lock.lock()
        timers.removeValue(forKey: chatId)?.cancel()
        timers[chatId] = timer
        lock.unlock()
        timer.resume()
    }

    func stop(_ chatId: String) {
        lock.lock()
        let timer = timers.removeValue(forKey: chatId)
        lock.unlock()
        timer?.cancel()
    }

    func isFollowing(_ chatId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return timers[chatId] != nil
    }

    static func distance(_ a: (latitude: Double, longitude: Double), _ b: (latitude: Double, longitude: Double)) -> Double {
        let radians = Double.pi / 180
        let dLat = (b.latitude - a.latitude) * radians
        let dLon = (b.longitude - a.longitude) * radians
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(a.latitude * radians) * cos(b.latitude * radians) * sin(dLon / 2) * sin(dLon / 2)
        return 6_371_000 * 2 * atan2(sqrt(h), sqrt(1 - h))
    }
}

extension TelegramAgentEnvironment {
    func followLiveLocation(in chat: LocalAgentChat, until: Date?) -> String? {
        guard LocalAgentHooks.shared?.macLocation != nil else {
            return L10n.liveLocationActionsMacLocationUnavailable
        }
        var last: (latitude: Double, longitude: Double)?
        LocalAgentLiveLocationFollowers.shared.start(chat.id, until: until) { [weak self] in
            guard let self else {
                return false
            }
            let mine = String(self.context.peerId.toInt64())
            guard let current = self.liveLocations(in: chat)?.first(where: { $0.person.id == mine }) else {
                return false
            }
            guard case let .found(location) = self.macLocation() else {
                return true
            }
            let from = last ?? (current.latitude, current.longitude)
            guard LocalAgentLiveLocationFollowers.distance(from, (location.latitude, location.longitude)) >= LocalAgentLiveLocationFollowers.minimumMove else {
                return true
            }
            if self.updateLiveLocation(in: chat, latitude: location.latitude, longitude: location.longitude, stop: false) == nil {
                last = (location.latitude, location.longitude)
            }
            return true
        }
        return nil
    }

    func startLiveLocation(latitude: Double, longitude: Double, seconds: Int32, in chat: LocalAgentChat) -> String? {
        let map = TelegramMediaMap(latitude: latitude, longitude: longitude, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: seconds)
        return enqueue(map, to: chat, topic: nil) ? nil : L10n.liveLocationActionsSendLocationFailed
    }

    func updateLiveLocation(in chat: LocalAgentChat, latitude: Double?, longitude: Double?, stop: Bool) -> String? {
        guard let peerId = peerId(chat) else {
            return L10n.liveLocationActionsChatUnavailable
        }
        guard let mine = liveLocations(in: chat)?.filter({ $0.person.id == String(context.peerId.toInt64()) }).max(by: { $0.messageId < $1.messageId }) else {
            return L10n.liveLocationActionsNoSharedLocation(chat.title)
        }
        let coordinate = latitude.flatMap { lat in longitude.map { (latitude: lat, longitude: $0, accuracyRadius: Int32?.none) } }
        let signal = context.engine.messages.requestEditLiveLocation(messageId: messageId(mine.messageId, in: peerId), stop: stop, coordinate: coordinate, heading: nil, proximityNotificationRadius: nil, extendPeriod: nil)
        return wait(signal |> then(.single(())) |> take(1), timeout: 20) == nil ? L10n.liveLocationActionsRequestTimedOut : nil
    }

    func liveLocations(in chat: LocalAgentChat) -> [LocalAgentLiveLocation]? {
        guard let peerId = peerId(chat) else {
            return nil
        }
        guard let (_, messages) = wait(context.engine.messages.topPeerActiveLiveLocationMessages(peerId: peerId) |> take(1), timeout: 15) else {
            return nil
        }
        let now = Int32(Date().timeIntervalSince1970)
        return messages.compactMap { message -> LocalAgentLiveLocation? in
            guard let map = message.media.compactMap({ $0 as? TelegramMediaMap }).first, let timeout = map.liveBroadcastingTimeout, let author = message.author else {
                return nil
            }
            let until: Int32 = timeout == liveLocationIndefinitePeriod ? Int32.max : message.timestamp + timeout
            guard until > now else {
                return nil
            }
            let updated = message.attributes.compactMap { ($0 as? EditedMessageAttribute)?.date }.first ?? message.timestamp
            return LocalAgentLiveLocation(person: self.chat(from: author._asPeer(), unread: nil), messageId: message.id.id, latitude: map.latitude, longitude: map.longitude, accuracy: map.accuracyRadius.map { Int($0) }, heading: map.heading.map { Int($0) }, updated: updated, until: until)
        }
    }
}
