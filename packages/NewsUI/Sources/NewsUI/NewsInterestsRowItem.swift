import TelegramCore
import LoomCore
import LoomUI
import NewsRules

final class NewsInterestsRowItem: NewsRow {
    struct Chip {
        let category: EngineInterestCategory
        let selected: Bool
        var width: CGFloat

        var textEmoji: String? {
            category.emojiFileId == nil ? category.emoji.flatMap { $0.isEmpty ? nil : $0 } : nil
        }

        var hasEmoji: Bool { category.emojiFileId != nil || textEmoji != nil }
    }

    let acknowledged: Bool
    private(set) var chips: [Chip]
    let toggle: (Int32) -> Void
    let headerHeight = max(NewsPostRowItem.avatarSize, NewsPostRowItem.compactNameHeight)
    private var layout: NewsRowMeasurement.Geometry?

    init(_ initialSize: NSSize, stableId: AnyHashable, categories: [EngineInterestCategory], selected: Set<Int32>, acknowledged: Bool, toggle: @escaping (Int32) -> Void) {
        self.acknowledged = acknowledged
        self.chips = categories.map { Chip(category: $0, selected: selected.contains($0.id), width: 0) }
        self.toggle = toggle
        super.init(initialSize, stableId: stableId)
    }

    override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude) -> Bool {
        _ = super.makeSize(width)
        let metrics = NewsRowMeasurement.interestMetrics
        let available = max(0, width - metrics.inset * 2)
        let font: LoomFont = metrics.semibold ? .semibold(.text) : .medium(.text)
        for index in chips.indices {
            let padding = chips[index].hasEmoji ? metrics.chipLeading + 20 + 6 + 12 : 24
            let textSize = LoomCoreTextBackend.Label(chips[index].category.title, font: font).layout(width: max(available - padding, 30), lineLimit: 1)?.size ?? .zero
            chips[index].width = min(available, textSize.width + padding)
        }
        layout = NewsRowMeasurement.interestGeometry(header: headerHeight, widths: chips.map(\.width), width: width)
        return true
    }

    override var height: CGFloat { layout?.height ?? 0 }

    static func chipElementId(key: Int, id: Int32) -> String { "news_interest_\(key)_\(id)" }

    func toggles(from previous: NewsInterestsRowItem, now: Double, tap: (id: Int32, origin: CGPoint)?) -> [Int32: NewsInterestToggle] {
        let before = Dictionary(previous.chips.map { ($0.category.id, $0.selected) }, uniquingKeysWith: { _, last in last })
        var result: [Int32: NewsInterestToggle] = [:]
        for chip in chips where before[chip.category.id].map({ $0 != chip.selected }) == true {
            let origin = tap.flatMap { $0.id == chip.category.id ? $0.origin : nil }
            result[chip.category.id] = NewsInterestToggle(at: now, on: chip.selected, origin: origin)
        }
        return result
    }

    func record(key: Int, width: CGFloat, toggles: [Int32: NewsInterestToggle], cascade: Value = .null) -> Value {
        if measured != width || layout == nil { _ = makeSize(width) }
        return .record([
            "key": .int(key),
            "kind": .string("interests"),
            "height": .double(Double(height)),
            "interestLayout": layout?.value ?? .null,
            "acknowledged": .bool(acknowledged),
            "header": .double(Double(headerHeight)),
            "chips": .list(chips.map { chipRecord($0, toggle: toggles[$0.category.id]) }),
            "cascade": cascade,
        ])
    }

    private func chipRecord(_ chip: Chip, toggle: NewsInterestToggle?) -> Value {
        let category = chip.category
        var fields: [String: Value] = [:]
        fields["id"] = .int(Int(category.id))
        fields["title"] = .string(category.title)
        fields["emoji"] = chip.textEmoji.map(Value.string) ?? .null
        fields["image"] = category.emojiFileId.map { Value.string("emoji:\($0)") } ?? .null
        let spark: String? = category.emoji.flatMap { $0.isEmpty ? nil : $0 }
        fields["spark"] = spark.map(Value.string) ?? .null
        fields["selected"] = .bool(chip.selected)
        fields["w"] = .double(Double(chip.width))
        fields["at"] = .double(toggle?.at ?? 0)
        fields["on"] = .bool(toggle?.on ?? chip.selected)
        let origin: CGPoint? = toggle?.origin
        fields["ox"] = origin.map { Value.double(Double($0.x)) } ?? .null
        fields["oy"] = origin.map { Value.double(Double($0.y)) } ?? .null
        return .record(fields)
    }
}

struct NewsInterestToggle {
    let at: Double
    let on: Bool
    let origin: CGPoint?
}

final class NewsEmptyRowItem: NewsRow {
    static var actionFont: LoomFont { .medium(.header) }

    let message: LoomRecord
    private(set) var textHeight: CGFloat = 0
    let action: (() -> Void)?
    private var measuredHeight: CGFloat?

    init(_ initialSize: NSSize, stableId: AnyHashable, message: LoomRecord, action: (() -> Void)? = nil) {
        self.message = message
        self.action = action
        super.init(initialSize, stableId: stableId)
    }

    override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude) -> Bool {
        _ = super.makeSize(width)
        let inset = CGFloat(message["inset"]?.asDouble ?? 32)
        textHeight = LoomCoreTextBackend.Label(message["text"]?.asString ?? "", font: .normal(.text)).layout(width: max(width - inset * 2, 30))?.size.height ?? 0
        let actionHeight = message["actionTitle"]?.asString.map { LoomCoreTextBackend.Label($0, font: Self.actionFont).layout(width: .greatestFiniteMagnitude, lineLimit: 1)?.size.height ?? 0 }
        measuredHeight = NewsRowMeasurement.emptyHeight(message, body: textHeight, action: actionHeight)
        return true
    }

    override var height: CGFloat {
        measuredHeight ?? NewsRowMeasurement.emptyHeight(message, body: 0, action: message["actionTitle"]?.asString.map { _ in 0 })
    }
}
