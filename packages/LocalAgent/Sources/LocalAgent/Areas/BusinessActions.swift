import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentQuickReply {
    public let id: Int32
    public let shortcut: String
    public let preview: String
    public let messages: Int

    public init(id: Int32, shortcut: String, preview: String, messages: Int) {
        self.id = id
        self.shortcut = shortcut
        self.preview = preview
        self.messages = messages
    }
}

public struct LocalAgentBusinessLink: Equatable {
    public let url: String
    public let text: String
    public let title: String?
    public let views: Int

    public init(url: String, text: String, title: String?, views: Int) {
        self.url = url
        self.text = text
        self.title = title
        self.views = views
    }

    public var json: [String: Any] {
        var object: [String: Any] = ["link": url, "text": text, "views": views]
        if let title {
            object["title"] = title
        }
        return object
    }
}

public struct LocalAgentBusinessHours: Equatable {
    public static let week = 7 * 24 * 60
    public static let days = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]

    public var timezone: String
    public var intervals: [ClosedRange<Int>]

    public init(timezone: String, intervals: [ClosedRange<Int>]) {
        self.timezone = timezone
        self.intervals = intervals
    }

    public static func parse(_ text: String, timezone: String) -> Result<LocalAgentBusinessHours, LocalAgentActionError> {
        let lowered = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if ["always", "24/7", "open 24/7", "all day"].contains(lowered) {
            return .success(LocalAgentBusinessHours(timezone: timezone, intervals: [0...week]))
        }
        var intervals: [ClosedRange<Int>] = []
        for part in lowered.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" }) {
            let words = part.split(separator: " ").map(String.init).filter { !$0.isEmpty }
            guard words.count == 2 else {
                return .failure(.invalid("write hours like “mon-fri 09:00-18:00, sat 10:00-14:00”, or “always”"))
            }
            guard let days = dayRange(words[0]) else {
                return .failure(.invalid("unknown days “\(words[0])”; use mon, tue, wed, thu, fri, sat, sun or a range like mon-fri"))
            }
            let times = words[1].split(separator: "-").map(String.init)
            guard times.count == 2, let start = minutes(times[0]), var end = minutes(times[1]) else {
                return .failure(.invalid("unknown time “\(words[1])”; use 24-hour times like 09:00-18:00"))
            }
            if end <= start {
                end += 24 * 60
            }
            for day in days {
                intervals.append((day * 1440 + start)...(day * 1440 + end))
            }
        }
        guard !intervals.isEmpty else {
            return .failure(.invalid("hours are required, e.g. “mon-fri 09:00-18:00”"))
        }
        return .success(LocalAgentBusinessHours(timezone: timezone, intervals: merged(intervals)))
    }

    static func dayRange(_ text: String) -> [Int]? {
        if text == "daily" || text == "everyday" || text == "every-day" {
            return Array(0..<7)
        }
        if text == "weekdays" {
            return Array(0..<5)
        }
        if text == "weekends" {
            return [5, 6]
        }
        let ends = text.split(separator: "-").map { String($0.prefix(3)) }
        guard let first = ends.first.flatMap({ days.firstIndex(of: $0) }) else {
            return nil
        }
        guard ends.count == 2 else {
            return ends.count == 1 ? [first] : nil
        }
        guard let last = days.firstIndex(of: ends[1]) else {
            return nil
        }
        return last >= first ? Array(first...last) : Array(first..<7) + Array(0...last)
    }

    static func minutes(_ text: String) -> Int? {
        let parts = text.split(separator: ":").map(String.init)
        guard let first = parts.first, parts.count <= 2, let hour = Int(first), hour >= 0, hour <= 24 else {
            return nil
        }
        let minute = parts.count > 1 ? Int(parts[1]) : 0
        guard let minute, minute >= 0, minute < 60, hour * 60 + minute <= 1440 else {
            return nil
        }
        return hour * 60 + minute
    }

    static func merged(_ intervals: [ClosedRange<Int>]) -> [ClosedRange<Int>] {
        var result: [ClosedRange<Int>] = []
        for interval in intervals.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = result.last, interval.lowerBound <= last.upperBound {
                result[result.count - 1] = last.lowerBound...max(last.upperBound, interval.upperBound)
            } else {
                result.append(interval)
            }
        }
        return result
    }

    public var readable: [String] {
        if intervals == [0...LocalAgentBusinessHours.week] {
            return ["open 24/7"]
        }
        func clock(_ minute: Int) -> String {
            let value = minute % 1440
            return String(format: "%02d:%02d", value / 60, value % 60)
        }
        return intervals.map { interval in
            let day = LocalAgentBusinessHours.days[(interval.lowerBound / 1440) % 7]
            let endDay = LocalAgentBusinessHours.days[(interval.upperBound / 1440) % 7]
            let spansDays = interval.upperBound / 1440 != interval.lowerBound / 1440 && interval.upperBound % 1440 != 0
            return "\(day) \(clock(interval.lowerBound))-\(spansDays ? endDay + " " : "")\(interval.upperBound % 1440 == 0 ? "24:00" : clock(interval.upperBound))"
        }
    }
}

public struct LocalAgentAutoMessage: Equatable {
    public enum Schedule: Equatable {
        case always
        case outsideHours
        case custom(from: Int32, to: Int32)
    }

    public static let categories = ["existing_chats", "new_chats", "contacts", "non_contacts"]

    public var shortcut: String?
    public var text: String?
    public var recipients: [String]
    public var inactivityDays: Int
    public var schedule: Schedule
    public var onlyWhenOffline: Bool

    public init(shortcut: String? = nil, text: String? = nil, recipients: [String] = [], inactivityDays: Int = 7, schedule: Schedule = .always, onlyWhenOffline: Bool = false) {
        self.shortcut = shortcut
        self.text = text
        self.recipients = recipients
        self.inactivityDays = inactivityDays
        self.schedule = schedule
        self.onlyWhenOffline = onlyWhenOffline
    }
}

public protocol LocalAgentBusinessEnvironment: AnyObject {
    func quickReplies() -> [LocalAgentQuickReply]?
    func sendQuickReply(_ reply: LocalAgentQuickReply, to chat: LocalAgentChat) -> Bool
    func createQuickReply(shortcut: String, text: String) -> Result<LocalAgentQuickReply, LocalAgentActionError>
    func deleteQuickReply(_ reply: LocalAgentQuickReply) -> Bool
    func businessSettings() -> [String: Any]?
    func setBusinessHours(_ hours: LocalAgentBusinessHours?) -> String?
    func setBusinessLocation(address: String?, latitude: Double?, longitude: Double?) -> String?
    func setAutoMessage(greeting: Bool, _ message: LocalAgentAutoMessage?, quickReplyId: Int32?) -> String?
    func setBusinessIntro(title: String?, text: String?) -> String?
    func disconnectBusinessBot() -> String?
    func businessLinks() -> [LocalAgentBusinessLink]?
    func saveBusinessLink(url: String?, text: String, title: String?) -> Result<LocalAgentBusinessLink, LocalAgentActionError>
    func deleteBusinessLink(url: String) -> Bool
}

public extension LocalAgentBusinessEnvironment {
    func quickReplies() -> [LocalAgentQuickReply]? {
        return nil
    }

    func sendQuickReply(_ reply: LocalAgentQuickReply, to chat: LocalAgentChat) -> Bool {
        return false
    }

    func createQuickReply(shortcut: String, text: String) -> Result<LocalAgentQuickReply, LocalAgentActionError> {
        return .failure(.failed("quick replies can't be created here"))
    }

    func deleteQuickReply(_ reply: LocalAgentQuickReply) -> Bool {
        return false
    }

    func businessSettings() -> [String: Any]? {
        return nil
    }

    func setBusinessHours(_ hours: LocalAgentBusinessHours?) -> String? {
        return "Business settings can't be changed here."
    }

    func setBusinessLocation(address: String?, latitude: Double?, longitude: Double?) -> String? {
        return "Business settings can't be changed here."
    }

    func setAutoMessage(greeting: Bool, _ message: LocalAgentAutoMessage?, quickReplyId: Int32?) -> String? {
        return "Business settings can't be changed here."
    }

    func setBusinessIntro(title: String?, text: String?) -> String? {
        return "Business settings can't be changed here."
    }

    func disconnectBusinessBot() -> String? {
        return "Business settings can't be changed here."
    }

    func businessLinks() -> [LocalAgentBusinessLink]? {
        return nil
    }

    func saveBusinessLink(url: String?, text: String, title: String?) -> Result<LocalAgentBusinessLink, LocalAgentActionError> {
        return .failure(.failed("Business chat links can't be changed here."))
    }

    func deleteBusinessLink(url: String) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    static let quickReplyMissing = L10n.businessActionsQuickRepliesLoadFailed

    static func shortcutName(_ raw: String) -> String {
        return raw.hasPrefix("/") ? String(raw.dropFirst()) : raw
    }

    func performBusiness(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "quick_replies":
            return confirmIfNeeded(rule, request(L10n.businessActionsSeeYourQuickReplies)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let replies = self.environment.quickReplies() else {
                    return .failure(.failed(LocalAgentActionDispatcher.quickReplyMissing))
                }
                return .success(["quick_replies": replies.map { ["shortcut": "/" + $0.shortcut, "preview": $0.preview, "messages": $0.messages] as [String: Any] }, "note": "send_quick_reply sends one to a chat with a person; create_quick_reply and delete_quick_reply change them."])
            }
        case "send_quick_reply":
            return chat(params, permissions: permissions).flatMap { chat in
                guard let raw = LocalAgentActionDispatcher.string(params["shortcut"]) else {
                    return .failure(.invalid("shortcut is required, as listed by quick_replies"))
                }
                let shortcut = LocalAgentActionDispatcher.shortcutName(raw)
                guard chat.kind == .user else {
                    return .failure(.invalid("quick replies are sent in chats with people"))
                }
                return self.quickReply(shortcut).flatMap { reply in
                    self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.businessActionsSendAsYou, text: L10n.businessActionsSendQuickReplyOther(reply.shortcut, Int(reply.messages), chat.title), actionTitle: L10n.businessActionsSend)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        guard self.environment.sendQuickReply(reply, to: chat) else {
                            return .failure(.failed(L10n.businessActionsQuickReplySendFailed))
                        }
                        return .success(["sent": "/" + reply.shortcut, "messages": reply.messages, "chat": chat.json])
                    }
                }
            }
        case "create_quick_reply":
            guard let raw = LocalAgentActionDispatcher.string(params["shortcut"]), let text = LocalAgentActionDispatcher.string(params["text"]) else {
                return .failure(.invalid("shortcut and text are required"))
            }
            let shortcut = LocalAgentActionDispatcher.shortcutName(raw)
            guard shortcut.count <= 32, shortcut.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else {
                return .failure(.invalid("a shortcut is up to 32 letters, digits or _"))
            }
            if let existing = environment.quickReplies(), existing.contains(where: { $0.shortcut.lowercased() == shortcut.lowercased() }) {
                return .failure(.invalid("/\(shortcut) already exists; delete_quick_reply it first or pick another name"))
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.businessActionsCreateAQuickReply, text: L10n.businessActionsSaveQuickReply(shortcut, String(text.prefix(200))), actionTitle: L10n.businessActionsCreate)).flatMap { () -> Result<Any, LocalAgentActionError> in
                self.environment.createQuickReply(shortcut: shortcut, text: text).map { reply -> Any in
                    ["created": "/" + reply.shortcut, "preview": reply.preview]
                }
            }
        case "delete_quick_reply":
            guard let raw = LocalAgentActionDispatcher.string(params["shortcut"]) else {
                return .failure(.invalid("shortcut is required, as listed by quick_replies"))
            }
            return quickReply(LocalAgentActionDispatcher.shortcutName(raw)).flatMap { reply in
                self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.businessActionsDeleteAQuickReply, text: L10n.businessActionsDeleteQuickReplyOther(reply.shortcut, Int(reply.messages)), actionTitle: L10n.businessActionsDelete)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.deleteQuickReply(reply) ? .success(["deleted": "/" + reply.shortcut]) : .failure(.failed(L10n.businessActionsQuickReplyDeleteFailed))
                }
            }
        case "business_settings":
            return confirmIfNeeded(rule, request(L10n.businessActionsSeeYourTelegramBusinessSettings)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let settings = self.environment.businessSettings() else {
                    return .failure(.failed(L10n.businessActionsSettingsLoadFailed))
                }
                return .success(settings)
            }
        case "set_business_hours":
            let off = params["off"] as? Bool == true || (LocalAgentActionDispatcher.string(params["hours"])?.lowercased() == "off")
            var hours: LocalAgentBusinessHours?
            if !off {
                guard let text = LocalAgentActionDispatcher.string(params["hours"]) else {
                    return .failure(.invalid("hours are required, e.g. “mon-fri 09:00-18:00, sat 10:00-14:00”, or off: true"))
                }
                switch LocalAgentBusinessHours.parse(text, timezone: LocalAgentActionDispatcher.string(params["timezone"]) ?? TimeZone.current.identifier) {
                case let .failure(error):
                    return .failure(error)
                case let .success(value):
                    hours = value
                }
            }
            let summary = hours.map { "\($0.readable.joined(separator: ", ")) (\($0.timezone))" } ?? "no opening hours"
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.businessActionsChangeOpeningHours, text: L10n.businessActionsSetBusinessHours(summary), actionTitle: L10n.businessActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setBusinessHours(hours) {
                    return .failure(.failed(error))
                }
                return .success(hours.map { ["hours": $0.readable, "timezone": $0.timezone] as [String: Any] } ?? ["hours": "off"])
            }
        case "set_business_location":
            let address = LocalAgentActionDispatcher.string(params["address"])
            let latitude = (params["latitude"] as? NSNumber)?.doubleValue
            let longitude = (params["longitude"] as? NSNumber)?.doubleValue
            guard params["off"] as? Bool == true || address != nil else {
                return .failure(.invalid("address is required, or off: true to remove the location"))
            }
            guard (latitude == nil) == (longitude == nil), (latitude ?? 0) >= -90, (latitude ?? 0) <= 90, (longitude ?? 0) >= -180, (longitude ?? 0) <= 180 else {
                return .failure(.invalid("give both latitude and longitude, or neither"))
            }
            let shown = params["off"] as? Bool == true ? nil : address
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.businessActionsChangeBusinessLocation, text: shown.map { L10n.businessActionsShowBusinessLocation($0) } ?? L10n.businessActionsRemoveBusinessLocation, actionTitle: L10n.businessActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setBusinessLocation(address: shown, latitude: shown == nil ? nil : latitude, longitude: shown == nil ? nil : longitude) {
                    return .failure(.failed(error))
                }
                return .success(["location": shown ?? "off"])
            }
        case "set_greeting_message", "set_away_message":
            let greeting = action == "set_greeting_message"
            let name = greeting ? L10n.businessActionsGreeting : L10n.businessActionsAwayMessage
            if params["off"] as? Bool == true {
                return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.businessActionsDisableAutoMessageTitle(name), text: L10n.businessActionsStopAutoMessage(name), actionTitle: L10n.businessActionsTurnOff)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.setAutoMessage(greeting: greeting, nil, quickReplyId: nil).map { .failure(.failed($0)) } ?? .success([greeting ? "greeting" : "away": "off"])
                }
            }
            switch autoMessage(params, greeting: greeting) {
            case let .failure(error):
                return .failure(error)
            case let .success(message):
                return applyAutoMessage(message, greeting: greeting, rule: rule)
            }
        case "set_business_intro":
            let off = params["off"] as? Bool == true
            let title = LocalAgentActionDispatcher.string(params["title"])
            let text = LocalAgentActionDispatcher.string(params["text"])
            guard off || title != nil || text != nil else {
                return .failure(.invalid("title or text is required, or off: true"))
            }
            guard (title?.count ?? 0) <= 32, (text?.count ?? 0) <= 70 else {
                return .failure(.invalid("the intro title is up to 32 characters and the text up to 70"))
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.businessActionsChangeTheBusinessIntro, text: off ? L10n.businessActionsRemoveIntro : L10n.businessActionsSetIntro(title ?? "", text ?? ""), actionTitle: L10n.businessActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setBusinessIntro(title: off ? nil : title, text: off ? nil : text) {
                    return .failure(.failed(error))
                }
                return .success(off ? ["intro": "off"] : ["intro": ["title": title ?? "", "text": text ?? ""]])
            }
        case "business_links":
            guard let links = environment.businessLinks() else {
                return .failure(.failed(L10n.businessActionsChatLinksLoadFailed))
            }
            return .success(["links": links.map(\.json)])
        case "create_business_link", "edit_business_link":
            let creating = action == "create_business_link"
            guard let text = LocalAgentActionDispatcher.string(params["text"]) else {
                return .failure(.invalid("text is required: the message that appears in the chat box when someone opens the link"))
            }
            guard text.count <= 4096 else {
                return .failure(.invalid("text is at most 4096 characters"))
            }
            let title = LocalAgentActionDispatcher.string(params["title"])
            guard (title?.count ?? 0) <= 32 else {
                return .failure(.invalid("title is at most 32 characters"))
            }
            var existing: LocalAgentBusinessLink?
            if !creating {
                switch businessLink(params["link"]) {
                case let .failure(error):
                    return .failure(error)
                case let .success(link):
                    existing = link
                }
            }
            let confirmation = LocalAgentConfirmation(title: creating ? L10n.businessActionsCreateAChatLink : L10n.businessActionsChangeAChatLink, text: creating ? L10n.businessActionsCreateChatLink(text) : L10n.businessActionsChangeChatLink(existing?.url ?? "", text), actionTitle: creating ? L10n.businessActionsCreate : L10n.businessActionsChange)
            return confirmIfNeeded(rule, confirmation).flatMap {
                self.environment.saveBusinessLink(url: existing?.url, text: text, title: title).map { $0.json as Any }
            }
        case "delete_business_link":
            return businessLink(params["link"]).flatMap { link in
                self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.businessActionsDeleteAChatLink, text: L10n.businessActionsDeleteChatLink(link.url), actionTitle: L10n.businessActionsDelete)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.deleteBusinessLink(url: link.url) ? .success(["deleted": link.url]) : .failure(.failed(L10n.businessActionsChatLinkDeleteFailed))
                }
            }
        case "disconnect_business_bot":
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.businessActionsDisconnectTheChatbot, text: L10n.businessActionsDisconnectChatbot, actionTitle: L10n.businessActionsDisconnect)).flatMap { () -> Result<Any, LocalAgentActionError> in
                self.environment.disconnectBusinessBot().map { .failure(.failed($0)) } ?? .success(["chatbot": "disconnected"])
            }
        default:
            return nil
        }
    }

    func businessLink(_ value: Any?) -> Result<LocalAgentBusinessLink, LocalAgentActionError> {
        guard let raw = LocalAgentActionDispatcher.string(value) else {
            return .failure(.invalid("link is required, as listed by business_links"))
        }
        guard let links = environment.businessLinks() else {
            return .failure(.failed(L10n.businessActionsChatLinksLoadFailed))
        }
        let key = LocalAgentActionDispatcher.linkSlug(raw)
        guard let link = links.first(where: { LocalAgentActionDispatcher.linkSlug($0.url) == key || $0.title?.caseInsensitiveCompare(raw) == .orderedSame }) else {
            return .failure(.invalid("no chat link \(raw); business_links lists them"))
        }
        return .success(link)
    }

    static func linkSlug(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: CharacterSet(charactersIn: " /")).lowercased()
        return trimmed.split(separator: "/").last.map(String.init) ?? trimmed
    }

    func quickReply(_ shortcut: String) -> Result<LocalAgentQuickReply, LocalAgentActionError> {
        guard let replies = environment.quickReplies() else {
            return .failure(.failed(LocalAgentActionDispatcher.quickReplyMissing))
        }
        guard let reply = replies.first(where: { $0.shortcut.lowercased() == shortcut.lowercased() }) else {
            return .failure(.invalid("no quick reply /\(shortcut); you have \(replies.isEmpty ? "none" : replies.map { "/" + $0.shortcut }.joined(separator: ", "))"))
        }
        return .success(reply)
    }

    func autoMessage(_ params: [String: Any], greeting: Bool) -> Result<LocalAgentAutoMessage, LocalAgentActionError> {
        var message = LocalAgentAutoMessage(shortcut: LocalAgentActionDispatcher.string(params["quick_reply"]).map(LocalAgentActionDispatcher.shortcutName), text: LocalAgentActionDispatcher.string(params["text"]))
        guard (message.shortcut == nil) != (message.text == nil) else {
            return .failure(.invalid("give either text (saved as the /\(greeting ? "hello" : "away") quick reply) or quick_reply (an existing /shortcut)"))
        }
        let recipients = (params["recipients"] as? [String] ?? (params["recipients"] as? String).map { [$0] } ?? []).map { $0.lowercased() }.filter { $0 != "all" }
        if let unknown = recipients.first(where: { !LocalAgentAutoMessage.categories.contains($0) }) {
            return .failure(.invalid("unknown recipients “\(unknown)”; use all or any of \(LocalAgentAutoMessage.categories.joined(separator: ", "))"))
        }
        message.recipients = recipients
        if greeting {
            message.inactivityDays = [7, 14, 21, 28].min(by: { abs($0 - LocalAgentActionDispatcher.int(params["inactivity_days"], default: 7, range: 1...365)) < abs($1 - LocalAgentActionDispatcher.int(params["inactivity_days"], default: 7, range: 1...365)) }) ?? 7
            return .success(message)
        }
        message.onlyWhenOffline = params["only_when_offline"] as? Bool ?? false
        switch (LocalAgentActionDispatcher.string(params["schedule"]) ?? "always").lowercased() {
        case "always":
            message.schedule = .always
        case "outside_hours", "outside_business_hours":
            message.schedule = .outsideHours
        case "custom":
            guard let from = LocalAgentActionDispatcher.instant(params["from"]), let to = LocalAgentActionDispatcher.instant(params["to"]), to > from else {
                return .failure(.invalid("a custom schedule needs from and to as ISO 8601 times, to after from"))
            }
            message.schedule = .custom(from: LocalAgentActionDispatcher.unixTime(from), to: LocalAgentActionDispatcher.unixTime(to))
        default:
            return .failure(.invalid("schedule is always, outside_hours or custom"))
        }
        return .success(message)
    }

    func applyAutoMessage(_ message: LocalAgentAutoMessage, greeting: Bool, rule: LocalAgentRule) -> Result<Any, LocalAgentActionError> {
        let name = greeting ? L10n.businessActionsGreeting : L10n.businessActionsAwayMessage
        let defaultShortcut = greeting ? "hello" : "away"
        let who = message.recipients.isEmpty ? "all private chats" : message.recipients.map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", ")
        var when = ""
        if greeting {
            when = " to people who haven't written for \(message.inactivityDays) days"
        } else {
            switch message.schedule {
            case .always:
                when = " at any time"
            case .outsideHours:
                when = " outside your business hours"
            case let .custom(from, to):
                let formatter = DateFormatter()
                formatter.dateStyle = .medium
                formatter.timeStyle = .short
                when = " from \(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(from)))) to \(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(to))))"
            }
            if message.onlyWhenOffline {
                when += " while you're offline"
            }
        }
        let content = message.text.map { "“\($0.prefix(200))”" } ?? "/\(message.shortcut ?? "")"
        let replaces = message.text != nil && (environment.quickReplies()?.contains(where: { $0.shortcut == defaultShortcut }) ?? false)
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.businessActionsEnableAutoMessageTitle(name), text: L10n.businessActionsEnableAutoMessage(content, when, who, replaces ? L10n.businessActionsReplaceQuickReply(defaultShortcut) : ""), actionTitle: L10n.businessActionsTurnOn)).flatMap { () -> Result<Any, LocalAgentActionError> in
            let reply: LocalAgentQuickReply
            if let text = message.text {
                if let existing = self.environment.quickReplies()?.first(where: { $0.shortcut == defaultShortcut }), !self.environment.deleteQuickReply(existing) {
                    return .failure(.failed(L10n.businessActionsQuickReplyReplaceFailed(defaultShortcut)))
                }
                switch self.environment.createQuickReply(shortcut: defaultShortcut, text: text) {
                case let .failure(error):
                    return .failure(error)
                case let .success(value):
                    reply = value
                }
            } else {
                switch self.quickReply(message.shortcut ?? "") {
                case let .failure(error):
                    return .failure(error)
                case let .success(value):
                    reply = value
                }
            }
            if let error = self.environment.setAutoMessage(greeting: greeting, message, quickReplyId: reply.id) {
                return .failure(.failed(error))
            }
            var result: [String: Any] = ["quick_reply": "/" + reply.shortcut, "recipients": message.recipients.isEmpty ? ["all"] : message.recipients]
            if greeting {
                result["inactivity_days"] = message.inactivityDays
            } else {
                result["only_when_offline"] = message.onlyWhenOffline
            }
            return .success([greeting ? "greeting" : "away": result])
        }
    }
}

extension TelegramAgentEnvironment {
    func quickReplies() -> [LocalAgentQuickReply]? {
        let list = context.engine.accountData.shortcutMessageList(onlyRemote: false) |> filter { !$0.isLoading }
        return wait(list, timeout: 15).map { list in
            list.items.compactMap { item in
                item.id.map { LocalAgentQuickReply(id: $0, shortcut: item.shortcut, preview: TelegramAgentEnvironment.describe(item.topMessage._asMessage()), messages: item.totalCount) }
            }
        }
    }

    func sendQuickReply(_ reply: LocalAgentQuickReply, to chat: LocalAgentChat) -> Bool {
        guard let peerId = peerId(chat) else {
            return false
        }
        context.engine.accountData.sendMessageShortcut(peerId: peerId, id: reply.id)
        return true
    }

    func createQuickReply(shortcut: String, text: String) -> Result<LocalAgentQuickReply, LocalAgentActionError> {
        let message = EnqueueMessage.message(text: text, attributes: [OutgoingQuickReplyMessageAttribute(shortcut: shortcut)], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        guard wait(enqueueMessages(account: context.account, peerId: context.account.peerId, messages: [message]), timeout: 15) != nil else {
            return .failure(.failed(L10n.businessActionsQuickReplySaveFailed))
        }
        let list = context.engine.accountData.shortcutMessageList(onlyRemote: true) |> filter { list in
            !list.isLoading && list.items.contains(where: { $0.shortcut == shortcut && $0.id != nil })
        }
        guard let item = wait(list, timeout: 20)?.items.first(where: { $0.shortcut == shortcut }), let id = item.id else {
            return .failure(.failed(L10n.businessActionsQuickReplyNotConfirmed(shortcut)))
        }
        return .success(LocalAgentQuickReply(id: id, shortcut: shortcut, preview: TelegramAgentEnvironment.describe(item.topMessage._asMessage()), messages: item.totalCount))
    }

    func deleteQuickReply(_ reply: LocalAgentQuickReply) -> Bool {
        context.engine.accountData.deleteMessageShortcuts(ids: [reply.id])
        let gone = context.engine.accountData.shortcutMessageList(onlyRemote: false) |> filter { list in
            !list.isLoading && !list.items.contains(where: { $0.id == reply.id })
        }
        return wait(gone, timeout: 15) != nil
    }

    static func recipientsJSON(_ recipients: TelegramBusinessRecipients) -> [String: Any] {
        var categories: [String] = []
        if recipients.categories.contains(.existingChats) { categories.append("existing_chats") }
        if recipients.categories.contains(.newChats) { categories.append("new_chats") }
        if recipients.categories.contains(.contacts) { categories.append("contacts") }
        if recipients.categories.contains(.nonContacts) { categories.append("non_contacts") }
        var object: [String: Any] = [:]
        if recipients.exclude {
            object["chats"] = categories.isEmpty ? "all private chats" : "all private chats except " + categories.joined(separator: ", ")
            if !recipients.excludePeers.isEmpty {
                object["excluded_people"] = recipients.excludePeers.count
            }
        } else {
            object["chats"] = categories
            if !recipients.additionalPeers.isEmpty {
                object["selected_people"] = recipients.additionalPeers.count
            }
        }
        return object
    }

    static func recipients(_ message: LocalAgentAutoMessage) -> TelegramBusinessRecipients {
        var categories: TelegramBusinessRecipients.Categories = []
        for value in message.recipients {
            switch value {
            case "existing_chats": categories.insert(.existingChats)
            case "new_chats": categories.insert(.newChats)
            case "contacts": categories.insert(.contacts)
            case "non_contacts": categories.insert(.nonContacts)
            default: break
            }
        }
        return TelegramBusinessRecipients(categories: categories, additionalPeers: [], excludePeers: [], exclude: categories.isEmpty)
    }

    func businessSettings() -> [String: Any]? {
        let id = context.account.peerId
        let data = context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.BusinessHours(id: id),
            TelegramEngine.EngineData.Item.Peer.BusinessLocation(id: id),
            TelegramEngine.EngineData.Item.Peer.BusinessGreetingMessage(id: id),
            TelegramEngine.EngineData.Item.Peer.BusinessAwayMessage(id: id),
            TelegramEngine.EngineData.Item.Peer.BusinessIntro(id: id),
            TelegramEngine.EngineData.Item.Peer.BusinessConnectedBot(id: id)
        )
        guard let (hours, location, greeting, away, intro, bot) = wait(data, timeout: 15) else {
            return nil
        }
        let shortcuts = Dictionary((quickReplies() ?? []).map { ($0.id, "/" + $0.shortcut) }, uniquingKeysWith: { first, _ in first })
        var object: [String: Any] = [:]
        if let hours {
            let readable = LocalAgentBusinessHours(timezone: hours.timezoneId, intervals: hours.weeklyTimeIntervals.map { $0.startMinute...$0.endMinute })
            object["hours"] = ["timezone": hours.timezoneId, "open": readable.readable]
        } else {
            object["hours"] = "off"
        }
        if let location {
            var value: [String: Any] = ["address": location.address]
            if let coordinates = location.coordinates {
                value["latitude"] = coordinates.latitude
                value["longitude"] = coordinates.longitude
            }
            object["location"] = value
        } else {
            object["location"] = "off"
        }
        if let greeting {
            object["greeting"] = ["quick_reply": shortcuts[greeting.shortcutId] ?? "#\(greeting.shortcutId)", "inactivity_days": greeting.inactivityDays, "recipients": TelegramAgentEnvironment.recipientsJSON(greeting.recipients)]
        } else {
            object["greeting"] = "off"
        }
        if let away {
            var schedule: Any
            switch away.schedule {
            case .always:
                schedule = "always"
            case .outsideWorkingHours:
                schedule = "outside_hours"
            case let .custom(begin, end):
                let formatter = ISO8601DateFormatter()
                schedule = ["from": formatter.string(from: Date(timeIntervalSince1970: TimeInterval(begin))), "to": formatter.string(from: Date(timeIntervalSince1970: TimeInterval(end)))]
            }
            object["away"] = ["quick_reply": shortcuts[away.shortcutId] ?? "#\(away.shortcutId)", "schedule": schedule, "only_when_offline": away.sendWhenOffline, "recipients": TelegramAgentEnvironment.recipientsJSON(away.recipients)]
        } else {
            object["away"] = "off"
        }
        if case let .known(value) = intro, let value {
            object["intro"] = ["title": value.title, "text": value.text]
        } else {
            object["intro"] = "off"
        }
        if let bot {
            let title = self.peer(bot.id)?.title ?? "a bot"
            object["chatbot"] = ["bot": title, "can_reply": bot.rights.contains(.reply), "recipients": TelegramAgentEnvironment.recipientsJSON(bot.recipients)]
        } else {
            object["chatbot"] = "none"
        }
        object["note"] = "set_business_hours, set_business_location, set_greeting_message, set_away_message and set_business_intro change these; quick replies hold the greeting and away texts."
        return object
    }

    func setBusinessHours(_ hours: LocalAgentBusinessHours?) -> String? {
        let value = hours.map { TelegramBusinessHours(timezoneId: $0.timezone, weeklyTimeIntervals: $0.intervals.map { TelegramBusinessHours.WorkingTimeInterval(startMinute: $0.lowerBound, endMinute: $0.upperBound) }) }
        return wait(context.engine.accountData.updateAccountBusinessHours(businessHours: value) |> map { _ in true } |> then(.single(true)), timeout: 15) == nil ? L10n.businessActionsOpeningHoursSaveFailed : nil
    }

    func setBusinessLocation(address: String?, latitude: Double?, longitude: Double?) -> String? {
        let value = address.map { TelegramBusinessLocation(address: $0, coordinates: latitude.flatMap { lat in longitude.map { TelegramBusinessLocation.Coordinates(latitude: lat, longitude: $0) } }) }
        return wait(context.engine.accountData.updateAccountBusinessLocation(businessLocation: value) |> map { _ in true } |> then(.single(true)), timeout: 15) == nil ? L10n.businessActionsLocationSaveFailed : nil
    }

    func setAutoMessage(greeting: Bool, _ message: LocalAgentAutoMessage?, quickReplyId: Int32?) -> String? {
        let accountData = context.engine.accountData
        let signal: Signal<Never, NoError>
        if greeting {
            signal = accountData.updateBusinessGreetingMessage(greetingMessage: message.flatMap { message in quickReplyId.map { TelegramBusinessGreetingMessage(shortcutId: $0, recipients: TelegramAgentEnvironment.recipients(message), inactivityDays: message.inactivityDays) } })
        } else {
            signal = accountData.updateBusinessAwayMessage(awayMessage: message.flatMap { message in quickReplyId.map { id in
                let schedule: TelegramBusinessAwayMessage.Schedule
                switch message.schedule {
                case .always:
                    schedule = .always
                case .outsideHours:
                    schedule = .outsideWorkingHours
                case let .custom(from, to):
                    schedule = .custom(beginTimestamp: from, endTimestamp: to)
                }
                return TelegramBusinessAwayMessage(shortcutId: id, recipients: TelegramAgentEnvironment.recipients(message), schedule: schedule, sendWhenOffline: message.onlyWhenOffline)
            } })
        }
        return wait(signal |> map { _ in true } |> then(.single(true)), timeout: 15) == nil ? (greeting ? L10n.businessActionsGreetingSaveFailed : L10n.businessActionsAwayMessageSaveFailed) : nil
    }

    func setBusinessIntro(title: String?, text: String?) -> String? {
        let intro = (title != nil || text != nil) ? TelegramBusinessIntro(title: title ?? "", text: text ?? "", stickerFile: nil) : nil
        return wait(context.engine.accountData.updateBusinessIntro(intro: intro) |> map { _ in true } |> then(.single(true)), timeout: 15) == nil ? L10n.businessActionsIntroSaveFailed : nil
    }

    func businessLinks() -> [LocalAgentBusinessLink]? {
        let accountData = context.engine.accountData
        _ = wait(accountData.refreshBusinessChatLinks() |> map { _ in true } |> then(.single(true)), timeout: 15)
        guard let links = wait(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BusinessChatLinks(id: context.account.peerId)), timeout: 15) else {
            return nil
        }
        return (links?.links ?? []).map { LocalAgentBusinessLink(url: $0.url, text: $0.message, title: $0.title, views: Int($0.viewCount)) }
    }

    func saveBusinessLink(url: String?, text: String, title: String?) -> Result<LocalAgentBusinessLink, LocalAgentActionError> {
        let accountData = context.engine.accountData
        let signal = url.map { accountData.editBusinessChatLink(url: $0, message: text, entities: [], title: title) } ?? accountData.createBusinessChatLink(message: text, entities: [], title: title)
        let mapped = signal |> map { link -> Result<LocalAgentBusinessLink, LocalAgentActionError> in
            .success(LocalAgentBusinessLink(url: link.url, text: link.message, title: link.title, views: Int(link.viewCount)))
        } |> `catch` { error -> Signal<Result<LocalAgentBusinessLink, LocalAgentActionError>, NoError> in
            switch error {
            case .tooManyLinks:
                return .single(.failure(.failed(L10n.businessActionsChatLinksLimitReached)))
            case .generic:
                return .single(.failure(.failed(L10n.businessActionsChatLinkSaveFailed)))
            }
        }
        return wait(mapped, timeout: 15) ?? .failure(.failed(L10n.businessActionsAnswerFailed))
    }

    func deleteBusinessLink(url: String) -> Bool {
        return wait(context.engine.accountData.deleteBusinessChatLink(url: url) |> map { _ in true } |> then(.single(true)), timeout: 15) != nil
    }

    func disconnectBusinessBot() -> String? {
        return wait(context.engine.accountData.setAccountConnectedBot(bot: nil) |> map { _ in true } |> then(.single(true)), timeout: 15) == nil ? L10n.businessActionsChatbotDisconnectFailed : nil
    }
}
