import Foundation
import LoomCore

public struct LoomMenuItem: Equatable {
    public let title: String, reply: Value
    public let destructive, separator, checked: Bool
    public let icon: String?, submenu: [LoomMenuItem], spans: Value
    public let hovers, enabled: Bool
    public let key: String, wrap: Int
    public let avatar, status: String
    public let ring, lock: Bool
    public let image: String, nameMark: Value, badge: String
    public let badgeSpace, picksWithSubmenu: Bool
    public var slider: LoomMenuSlider?
    public private(set) var sliderEvent: String?
    public var picks = true
    public var iconSpace = false
    public var display: [String: Value] = [:]

    public init(title: String, reply: Value, destructive: Bool = false, icon: String? = nil, separator: Bool = false, checked: Bool = false, submenu: [LoomMenuItem] = [], spans: Value = .null, hovers: Bool = false, enabled: Bool = true, key: String = "", wrap: Int = 0, avatar: String = "", status: String = "", ring: Bool = false, lock: Bool = false, image: String = "", nameMark: Value = .null, badge: String = "", badgeSpace: Bool = false, picksWithSubmenu: Bool = false) {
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
        self.picksWithSubmenu = picksWithSubmenu
    }

    public static func parse(_ items: Value) -> [LoomMenuItem] {
        (items.asList ?? []).enumerated().map { index, item in
            guard case let .record(fields) = item else {
                return LoomMenuItem(title: item.text, reply: .int(index))
            }
            let id = fields["id"] ?? .null
            let icon = fields["icon"]?.text ?? ""
            let spans: Value = fields["spans"].flatMap { $0.asList == nil ? nil : $0 } ?? .null
            let title = fields["title"]?.text ?? (spans == .null ? "" : LoomSpans.plainText(spans))
            let submenu = fields["items"].map(parse) ?? []
            var item = LoomMenuItem(title: title, reply: id == .null ? .int(index) : id, destructive: fields["destructive"]?.isTruthy == true, icon: icon.isEmpty ? nil : icon, separator: fields["separator"]?.isTruthy == true, checked: fields["checked"]?.isTruthy == true, submenu: submenu, spans: spans, hovers: fields["hover"]?.isTruthy == true, enabled: fields["enabled"].map { $0 == .null || $0.isTruthy } ?? true, key: fields["key"]?.text ?? "", wrap: max(0, fields["wrap"]?.asInt ?? 0), avatar: fields["avatar"]?.text ?? "", status: fields["status"]?.text ?? "", ring: fields["ring"]?.isTruthy == true, lock: fields["lock"]?.isTruthy == true, image: fields["image"]?.text ?? "", nameMark: fields["nameMark"] ?? .null, badge: fields["badge"]?.text ?? "", badgeSpace: fields["badgeSpace"]?.isTruthy == true, picksWithSubmenu: !submenu.isEmpty && id != .null)
            item.slider = fields["slider"].flatMap(LoomMenuSlider.parse)
            if item.slider != nil, case let .record(slider) = fields["slider"], let event = slider["onChange"]?.asString, !event.isEmpty {
                item.sliderEvent = event
            }
            item.picks = fields["picks"].map { $0 == .null || $0.isTruthy } ?? true
            item.iconSpace = fields["iconSpace"]?.isTruthy == true
            item.display = Dictionary(uniqueKeysWithValues: fields.filter { displayKeys.contains($0.0) && !$0.1.isNull })
            return item
        }
    }

    public static let displayKeys: Set<String> = ["header", "media", "strip", "lockImage", "checkImage", "full", "accessory", "extra", "follow", "folderMark", "sliderPreset", "emoji", "hoverText", "detail"]
}

public struct LoomMenuSlider: Equatable {
    public let min, max, value: Double
    public let mid: Double?
    public let icon, iconOff, line: String

    public init(min: Double, max: Double, value: Double, mid: Double? = nil, icon: String = "", iconOff: String = "", line: String = "") {
        self.min = min
        self.max = max
        self.value = Swift.min(Swift.max(value, min), max)
        self.mid = mid.map { Swift.min(Swift.max($0, min), max) }
        self.icon = icon
        self.iconOff = iconOff.isEmpty ? icon : iconOff
        self.line = line
    }

    public static func parse(_ value: Value) -> LoomMenuSlider? {
        guard case let .record(fields) = value else { return nil }
        let min = fields["min"]?.asDouble ?? 0
        let max = fields["max"]?.asDouble ?? 1
        guard min.isFinite, max.isFinite, max > min else { return nil }
        let current = fields["value"]?.asFiniteDouble ?? min
        let mid = fields["mid"]?.asFiniteDouble
        return LoomMenuSlider(min: min, max: max, value: current, mid: mid, icon: fields["icon"]?.text ?? "", iconOff: fields["iconOff"]?.text ?? fields["mutedIcon"]?.text ?? "", line: fields["line"]?.text ?? "")
    }

    public func record(line fallback: String) -> Value {
        var fields: [String: Value] = [
            "min": .double(min),
            "max": .double(max),
            "value": .double(value),
            "line": .string(line.isEmpty ? fallback : line),
        ]
        if let mid { fields["mid"] = .double(mid) }
        return .record(LoomRecord(fields))
    }
}

public struct LoomMenuEvents: Equatable {
    public let open, close, slide, more: String?

    public init(_ options: Value) {
        func name(_ key: String) -> String? {
            guard case let .record(fields) = options, let value = fields[key], value != .null else { return nil }
            let text = value.text
            return text.isEmpty ? nil : text
        }
        open = name("open")
        close = name("close")
        slide = name("slide")
        more = name("more")
    }
}

public enum LoomDatePick {
    public static func start(current: Value, ahead: Value?, now: Date) -> Date {
        var start = current.asDouble.flatMap { $0 > 0 && $0 < 1e12 ? Date(timeIntervalSince1970: $0) : nil } ?? now.addingTimeInterval(3600)
        if let ahead = ahead?.asFiniteDouble {
            start = max(start, now.addingTimeInterval(ahead))
        }
        return start
    }
}
