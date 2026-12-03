import Localization
import Cocoa
import TGUIKit
import TelegramCore
import TelegramContext
import TelegramTheme
import LoomCore
import LoomUI

final class NewsInterestsRowItem: NewsRow {
    struct Chip {
        let category: EngineInterestCategory
        let attributedTitle: NSAttributedString
        let selected: Bool
        var frame: NSRect

        var hasCustomEmoji: Bool {
            return category.emojiFileId != nil
        }

        var textEmoji: String? {
            guard category.emojiFileId == nil, let emoji = category.emoji, !emoji.isEmpty else {
                return nil
            }
            return emoji
        }

        var hasEmoji: Bool {
            return hasCustomEmoji || textEmoji != nil
        }
    }

    static let icon = "📰"
    static let chipHeight: CGFloat = 28
    static let chipPadding: CGFloat = 12
    static let chipSpacing: CGFloat = 6
    static let emojiSize: CGFloat = 20
    static let emojiSpacing: CGFloat = 6

    let context: any AccountContextProtocol
    let title: String
    private let attributedTitle: NSAttributedString
    private(set) var chips: [Chip]
    let toggle: (Int32) -> Void
    private(set) var headerHeight: CGFloat = 0
    private var contentHeight: CGFloat = 0
    private var measuredWidth: CGFloat = 0

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, categories: [EngineInterestCategory], selected: Set<Int32>, acknowledged: Bool, toggle: @escaping (Int32) -> Void) {
        self.context = context
        self.title = acknowledged ? L.news.interestsRowItemAcknowledged : L.news.interestsRowItemInterests
        self.attributedTitle = .initialize(string: title, color: theme.colors.text, font: .medium(.text))
        self.chips = categories.map { category -> Chip in
            return Chip(category: category, attributedTitle: .initialize(string: category.title, color: theme.colors.accent, font: .medium(.text)), selected: selected.contains(category.id), frame: .zero)
        }
        self.toggle = toggle
        super.init(initialSize, stableId: stableId)
    }

    override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude) -> Bool {
        _ = super.makeSize(width)

        let inset = NewsPostRowItem.horizontalInset
        let padding = NewsInterestsRowItem.chipPadding
        let spacing = NewsInterestsRowItem.chipSpacing
        let chipHeight = NewsInterestsRowItem.chipHeight
        let emojiWidth = NewsInterestsRowItem.emojiSize + NewsInterestsRowItem.emojiSpacing

        let titleWidth = max(width - inset * 2 - NewsPostRowItem.avatarSize - 6, 30)
        let titleSize = TextSystem.shapeAttributedText(attributedTitle, maxWidth: titleWidth, alignment: .leading, lineLimit: 1)?.size ?? .zero
        headerHeight = max(NewsPostRowItem.avatarSize, titleSize.height)

        var x = inset
        var y = NewsPostRowItem.verticalInset + headerHeight + 11
        for index in chips.indices {
            let extra = chips[index].hasEmoji ? emojiWidth : 0
            let textWidth = max(width - inset * 2 - padding * 2 - extra, 30)
            let textSize = TextSystem.shapeAttributedText(chips[index].attributedTitle, maxWidth: textWidth, alignment: .leading, lineLimit: 1)?.size ?? .zero
            let chipWidth = textSize.width + extra + padding * 2
            if x > inset && x + chipWidth > width - inset {
                x = inset
                y += chipHeight + spacing
            }
            chips[index].frame = NSMakeRect(x, y, chipWidth, chipHeight)
            x += chipWidth + spacing
        }
        contentHeight = y + chipHeight + NewsPostRowItem.verticalInset
        measuredWidth = width
        return true
    }

    override var height: CGFloat {
        return contentHeight
    }

    static func chipElementId(key: Int, id: Int32) -> String {
        return "news_interest_\(key)_\(id)"
    }

    func toggles(from previous: NewsInterestsRowItem, now: Double, tap: (id: Int32, origin: CGPoint)?) -> [Int32: NewsInterestToggle] {
        var before: [Int32: Bool] = [:]
        for chip in previous.chips {
            before[chip.category.id] = chip.selected
        }
        var result: [Int32: NewsInterestToggle] = [:]
        for chip in chips {
            guard let was = before[chip.category.id], was != chip.selected else {
                continue
            }
            let origin = tap.flatMap { $0.id == chip.category.id ? $0.origin : nil }
            result[chip.category.id] = NewsInterestToggle(at: now, on: chip.selected, origin: origin, sparks: chip.selected && !(chip.category.emoji ?? "").isEmpty ? NewsInterestSpark.random() : [])
        }
        return result
    }

    func record(key: Int, width: CGFloat, toggles: [Int32: NewsInterestToggle], cascade: Value = .null) -> Value {
        if measuredWidth != width || contentHeight == 0 {
            _ = makeSize(width)
        }
        let chipRecords: [Value] = chips.map { chip in
            let toggle = toggles[chip.category.id]
            let size = chip.frame.size
            var record: [String: Value] = [
                "id": .int(Int(chip.category.id)),
                "title": .string(chip.category.title),
                "emoji": chip.textEmoji.map(Value.string) ?? .null,
                "image": chip.category.emojiFileId.map { .string("emoji:\($0)") } ?? .null,
                "spark": chip.category.emoji.flatMap { $0.isEmpty ? nil : Value.string($0) } ?? .null,
                "selected": .bool(chip.selected),
                "w": .double(Double(size.width)),
                "at": .double(toggle?.at ?? 0),
                "on": .bool(toggle?.on ?? chip.selected),
                "ink": NewsInterestMotion.ink(size: size, origin: toggle?.origin),
            ]
            if let toggle, toggle.on {
                record["shine"] = NewsInterestMotion.shine(size: size)
                record["ripple"] = NewsInterestMotion.ripple(width: size.width)
                record["sparks"] = .list(toggle.sparks.enumerated().map { $1.record(index: $0) })
            } else {
                record["sparks"] = .list([])
            }
            return .record(record)
        }
        return .record([
            "key": .int(key),
            "kind": .string("interests"),
            "icon": .string(NewsInterestsRowItem.icon),
            "title": .string(title),
            "header": .double(Double(headerHeight)),
            "chips": .list(chipRecords),
            "motion": NewsInterestMotion.record,
            "cascade": cascade,
        ])
    }
}

struct NewsInterestToggle {
    let at: Double
    let on: Bool
    let origin: CGPoint?
    let sparks: [NewsInterestSpark]
}

struct NewsInterestSpark {
    let angle: Double
    let distance: CGFloat
    let spin: Double
    let size: CGFloat

    static func random() -> [NewsInterestSpark] {
        return (0 ..< 5).map { i in
            NewsInterestSpark(angle: (-165 + Double(i) * 37.5 + Double.random(in: -9 ... 9)) * .pi / 180, distance: CGFloat.random(in: 24 ... 36), spin: Double.random(in: -50 ... 50), size: CGFloat.random(in: 11 ... 13))
        }
    }

    func record(index: Int) -> Value {
        let steps = NewsInterestMotion.steps
        let dx = CGFloat(cos(angle)) * distance
        let dy = CGFloat(sin(angle)) * distance
        var x: [Value] = [], y: [Value] = [], rotation: [Value] = [], scale: [Value] = [], opacity: [Value] = []
        for step in 0 ... steps {
            let p = CGFloat(step) / CGFloat(steps)
            let move = 1 - pow(1 - p, 3)
            let sparkScale = p < 0.22 ? 0.35 + 0.65 * (p / 0.22) : 1 - 0.45 * ((p - 0.22) / 0.78)
            let fade = p < 0.06 ? 0 : p < 0.2 ? (p - 0.06) / 0.14 : (p > 0.5 ? max(0, 1 - (p - 0.5) / 0.5) : 1)
            x.append(.double(Double(dx * move)))
            y.append(.double(Double(dy * move + 8 * p * p)))
            rotation.append(.double(spin * Double(move)))
            scale.append(.double(Double(sparkScale)))
            opacity.append(.double(Double(fade)))
        }
        return .record(["i": .int(index), "size": .double(Double(size)), "x": .list(x), "y": .list(y), "rotation": .list(rotation), "scale": .list(scale), "opacity": .list(opacity)])
    }
}

enum NewsInterestMotion {
    static let steps = 40
    static let inkOn = 0.42
    static let inkOff = 0.32
    static let burst = 0.66

    private static func list(_ values: [CGFloat]) -> Value {
        return .list(values.map { .double(Double($0)) })
    }

    private static func maxInkRadius(_ point: CGPoint, size: CGSize) -> CGFloat {
        let dx = max(point.x, size.width - point.x)
        let dy = max(point.y, size.height - point.y)
        return (dx * dx + dy * dy).squareRoot() + 2
    }

    static func ink(size: CGSize, origin: CGPoint?) -> Value {
        let point = origin ?? CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = ceil(maxInkRadius(point, size: size))
        return .record(["d": .double(Double(radius * 2)), "x": .double(Double(point.x - radius)), "y": .double(Double(point.y - radius))])
    }

    static func shine(size: CGSize) -> Value {
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        let normal = CGPoint(x: 0.5 * width * width, y: height * height)
        let scale = (0.25 * width * width + height * height) / (normal.x * normal.x + normal.y * normal.y)
        let start = CGPoint(x: -0.25, y: 0)
        let end = CGPoint(x: start.x + normal.x * scale, y: start.y + normal.y * scale)
        return .record([
            "start": list([start.x, start.y]),
            "end": list([end.x, end.y]),
            "x": list([-width, 2 * width]),
        ])
    }

    static func ripple(width: CGFloat) -> Value {
        return list((0 ... steps).map { i in
            let p = CGFloat(i) / CGFloat(steps)
            return width + 14 * (1 - pow(1 - p, 2))
        })
    }

    private static func emoji(selected: Bool) -> Value {
        let emojiScale = newsSample(from: 1, [.ease(selected ? 1.28 : 0.85, 0.14), .spring(1, 0.5, 0.5)], settle: 0.7)
        guard selected else {
            return .record(["scale": list(emojiScale.values), "rotation": .list([]), "duration": .double(emojiScale.duration)])
        }
        let emojiAngle = newsSample(from: 0, [.linear(-12, 0.1), .ease(8, 0.14), .spring(0, 0.4, 0.7)], settle: 0.6)
        let count = max(emojiScale.values.count, emojiAngle.values.count)
        let scale = (0 ..< count).map { emojiScale.values[min($0, emojiScale.values.count - 1)] }
        let angle = (0 ..< count).map { emojiAngle.values[min($0, emojiAngle.values.count - 1)] }
        return .record(["scale": list(scale), "rotation": list(angle), "duration": .double(Double(count - 1) / 60)])
    }

    private static func pop(selected: Bool) -> Value {
        let pop = newsSample(from: 1, [.ease(selected ? 1.08 : 0.94, 0.12), .spring(1, 0.45, 0.5)], settle: 0.7)
        return .record(["scale": list(pop.values), "duration": .double(pop.duration)])
    }

    static let record: Value = {
        let height = (0 ... steps).map { i -> CGFloat in
            let p = CGFloat(i) / CGFloat(steps)
            return NewsInterestsRowItem.chipHeight + 14 * (1 - pow(1 - p, 2))
        }
        let opacity = (0 ... steps).map { i -> CGFloat in
            let p = CGFloat(i) / CGFloat(steps)
            return i == 0 || i == steps ? 0 : 0.45 * pow(1 - p, 2)
        }
        return .record([
            "popOn": pop(selected: true),
            "popOff": pop(selected: false),
            "emojiOn": emoji(selected: true),
            "emojiOff": emoji(selected: false),
            "inkOn": .double(inkOn),
            "inkOff": .double(inkOff),
            "burst": .double(burst),
            "rippleHeight": list(height),
            "rippleOpacity": list(opacity),
        ])
    }()
}

enum NewsKeyframe {
    case linear(CGFloat, Double)
    case ease(CGFloat, Double)
    case spring(CGFloat, Double, Double)
}

private func newsSpringValue(from: CGFloat, to: CGFloat, time: Double, response: Double, dampingRatio: Double) -> CGFloat {
    let omega = 2 * Double.pi / response
    let delta = Double(from - to)
    let value: Double
    if dampingRatio < 1 {
        let damped = omega * (1 - dampingRatio * dampingRatio).squareRoot()
        value = delta * exp(-dampingRatio * omega * time) * (cos(damped * time) + dampingRatio * omega / damped * sin(damped * time))
    } else {
        value = delta * exp(-omega * time) * (1 + omega * time)
    }
    return to + CGFloat(value)
}

func newsSample(from start: CGFloat, _ frames: [NewsKeyframe], settle: Double) -> (values: [CGFloat], duration: Double) {
    let step = 1.0 / 60.0
    var values: [CGFloat] = [start]
    var current = start
    for (index, frame) in frames.enumerated() {
        let isLast = index == frames.count - 1
        switch frame {
        case let .linear(target, duration), let .ease(target, duration):
            let from = current
            let steps = max(1, Int((duration / step).rounded()))
            for i in 1 ... steps {
                var t = CGFloat(i) / CGFloat(steps)
                if case .ease = frame {
                    t = 1 - pow(1 - t, 3)
                }
                values.append(from + (target - from) * t)
            }
            current = target
        case let .spring(target, duration, dampingRatio):
            let from = current
            let total = isLast ? max(duration, settle) : duration
            let steps = max(1, Int((total / step).rounded()))
            for i in 1 ... steps {
                values.append(newsSpringValue(from: from, to: target, time: Double(i) * step, response: duration, dampingRatio: dampingRatio))
            }
            current = isLast ? target : values[values.count - 1]
        }
    }
    values[values.count - 1] = current
    return (values, Double(values.count - 1) * step)
}

final class NewsEmptyRowItem: NewsRow {
    static let sideInset: CGFloat = 32
    static let verticalInset: CGFloat = 32
    static let actionSpacing: CGFloat = 12
    static var actionFont: NSFont { .medium(.header) }

    let text: String
    let actionTitle: String?
    let action: (() -> Void)?
    private let attributedText: NSAttributedString
    private let attributedActionTitle: NSAttributedString?
    private var textHeight: CGFloat = 0
    private var actionHeight: CGFloat = 0

    init(_ initialSize: NSSize, stableId: AnyHashable, text: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.text = text
        self.actionTitle = actionTitle
        self.action = action
        self.attributedText = .initialize(string: text, color: theme.colors.grayText, font: .normal(.text))
        self.attributedActionTitle = actionTitle.map {
            .initialize(string: $0, color: theme.colors.accent, font: NewsEmptyRowItem.actionFont)
        }
        super.init(initialSize, stableId: stableId)
    }

    override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude) -> Bool {
        _ = super.makeSize(width)
        let textWidth = max(width - NewsEmptyRowItem.sideInset * 2, 30)
        textHeight = TextSystem.shapeAttributedText(attributedText, maxWidth: textWidth, alignment: .center)?.size.height ?? 0
        if let attributedActionTitle {
            actionHeight = TextSystem.shapeAttributedText(attributedActionTitle, maxWidth: .greatestFiniteMagnitude, alignment: .leading, lineLimit: 1)?.size.height ?? 0
        }
        return true
    }

    override var height: CGFloat {
        var height = NewsEmptyRowItem.verticalInset + textHeight + NewsEmptyRowItem.verticalInset
        if actionTitle != nil {
            height += NewsEmptyRowItem.actionSpacing + actionHeight + 8
        }
        return height
    }
}
