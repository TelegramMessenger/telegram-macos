import Foundation
import LoomCore

public struct LoomMenuItem: Equatable {
    public let title: String
    public let reply: Value
    public let destructive: Bool
    public let icon: String?
    public let separator: Bool
    public let checked: Bool
    public let submenu: [LoomMenuItem]
    public let spans: Value
    public let hovers: Bool
    public let enabled: Bool
    public let key: String
    public let wrap: Int
    public let avatar: String
    public let status: String
    public let ring: Bool
    public let lock: Bool
    public let image: String
    public let nameMark: Value
    public let badge: String
    public let badgeSpace: Bool

    public init(title: String, reply: Value, destructive: Bool = false, icon: String? = nil, separator: Bool = false, checked: Bool = false, submenu: [LoomMenuItem] = [], spans: Value = .null, hovers: Bool = false, enabled: Bool = true, key: String = "", wrap: Int = 0, avatar: String = "", status: String = "", ring: Bool = false, lock: Bool = false, image: String = "", nameMark: Value = .null, badge: String = "", badgeSpace: Bool = false) {
        self.title = title
        self.reply = reply
        self.destructive = destructive
        self.icon = icon
        self.separator = separator
        self.checked = checked
        self.submenu = submenu
        self.spans = spans
        self.hovers = hovers
        self.enabled = enabled
        self.key = key
        self.wrap = wrap
        self.avatar = avatar
        self.status = status
        self.ring = ring
        self.lock = lock
        self.image = image
        self.nameMark = nameMark
        self.badge = badge
        self.badgeSpace = badgeSpace
    }

    public static func parse(_ items: Value) -> [LoomMenuItem] {
        (items.asList ?? []).enumerated().map { index, item in
            guard case let .record(fields) = item else {
                return LoomMenuItem(title: item.text, reply: .int(index), destructive: false, icon: nil, separator: false)
            }
            let id = fields["id"] ?? .null
            let icon = fields["icon"]?.text ?? ""
            let spans: Value = fields["spans"].flatMap { $0.asList == nil ? nil : $0 } ?? .null
            let title = fields["title"]?.text ?? (spans == .null ? "" : LoomSpans.plainText(spans))
            return LoomMenuItem(title: title, reply: id == .null ? .int(index) : id, destructive: fields["destructive"]?.isTruthy == true, icon: icon.isEmpty ? nil : icon, separator: fields["separator"]?.isTruthy == true, checked: fields["checked"]?.isTruthy == true, submenu: fields["items"].map(parse) ?? [], spans: spans, hovers: fields["hover"]?.isTruthy == true, enabled: fields["enabled"].map { $0 == .null || $0.isTruthy } ?? true, key: fields["key"]?.text ?? "", wrap: max(0, fields["wrap"]?.asInt ?? 0), avatar: fields["avatar"]?.text ?? "", status: fields["status"]?.text ?? "", ring: fields["ring"]?.isTruthy == true, lock: fields["lock"]?.isTruthy == true, image: fields["image"]?.text ?? "", nameMark: fields["nameMark"] ?? .null, badge: fields["badge"]?.text ?? "", badgeSpace: fields["badgeSpace"]?.isTruthy == true)
        }
    }
}

public enum LoomDatePick {
    public static func start(current: Value, ahead: Value?, now: Date) -> Date {
        var start = current.asDouble.flatMap { $0 > 0 && $0 < 1e12 ? Date(timeIntervalSince1970: $0) : nil } ?? now.addingTimeInterval(3600)
        if let ahead = ahead?.asDouble, ahead.isFinite {
            start = max(start, now.addingTimeInterval(ahead))
        }
        return start
    }
}
