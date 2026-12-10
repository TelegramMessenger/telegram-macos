import Cocoa
import TGUIKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import InputTextView
import LoomCore
import LoomUI
import InlineStickerLayer

final class PeerInfoSectionTextItem: PeerInfoRowItem {
    private let originalSource: NSAttributedString
    private(set) var source: NSAttributedString
    private(set) var profileAppearance: PeerInfoCardAppearance?
    private var content: LoomCaptionContent
    private(set) var layout: LoomHostTextLayout?
    private(set) var codeHeaders: [TextAndLabelItem.CodeHeader] = []

    static func make(_ size: NSSize, stableId: AnyHashable, text: PeerInfoRowTextType, viewType: PeerInfoViewType,
                     textColor: NSColor = theme.colors.listGrayText) -> PeerInfoSectionTextItem {
        let fontSize: CGFloat = 11.5
        let source: NSMutableAttributedString
        switch text {
        case let .plain(value):
            source = NSMutableAttributedString(string: value, attributes: [.font: NSFont.normal(fontSize), .foregroundColor: textColor])
        case let .attributed(value):
            source = NSMutableAttributedString(attributedString: value)
        case let .markdown(value, action):
            let font = NSFont.normal(fontSize)
            let attributes = MarkdownAttributes(
                body: MarkdownAttributeSet(font: font, textColor: textColor),
                bold: MarkdownAttributeSet(font: .bold(fontSize), textColor: textColor),
                link: MarkdownAttributeSet(font: font, textColor: theme.colors.link),
                linkAttribute: { (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink($0, action)) }
            )
            source = NSMutableAttributedString(attributedString: parseMarkdownIntoAttributedString(value, attributes: attributes))
        }
        source.detectBoldColorInString(with: .bold(fontSize))
        return PeerInfoSectionTextItem(size, stableId: stableId, source: source, viewType: viewType, inset: NSEdgeInsets(left: 20, right: 20, top: 4, bottom: 2))
    }

    static func make(_ size: NSSize, stableId: AnyHashable, text: String, viewType: PeerInfoViewType,
                     textColor: NSColor = theme.colors.listGrayText) -> PeerInfoSectionTextItem {
        let fontSize: CGFloat = 11.5
        let source = NSMutableAttributedString(string: text, attributes: [.font: NSFont.normal(fontSize), .foregroundColor: textColor])
        source.detectBoldColorInString(with: .medium(fontSize))
        return PeerInfoSectionTextItem(size, stableId: stableId, source: source, viewType: viewType, inset: NSEdgeInsets(left: 20, right: 20))
    }

    private static func makeContent(_ source: NSAttributedString) -> LoomCaptionContent {
        let linked = NSMutableAttributedString(attributedString: source)
        source.enumerateAttribute(TextInputAttributes.formattedDate, in: source.range) { value, range, _ in
            if let value { linked.addAttribute(.link, value: value, range: range) }
        }
        return LoomCaptionContent(linked)
    }

    private init(_ size: NSSize, stableId: AnyHashable, source: NSAttributedString, viewType: PeerInfoViewType, inset: NSEdgeInsets) {
        let copy = NSAttributedString(attributedString: source)
        originalSource = copy
        self.source = copy
        content = Self.makeContent(copy)
        super.init(size, height: 0, stableId: stableId, viewType: viewType, inset: inset)
    }

    func updateProfileText(_ appearance: PeerInfoCardAppearance?) {
        guard profileAppearance != appearance else { return }
        profileAppearance = appearance
        let next: NSAttributedString
        if let appearance {
            let colored = NSMutableAttributedString(attributedString: originalSource)
            let full = NSRange(location: 0, length: colored.length)
            colored.addAttribute(.foregroundColor, value: appearance.label, range: full)
            colored.enumerateAttribute(.link, in: full) { value, range, _ in
                if value != nil {
                    colored.addAttribute(.foregroundColor, value: NSColor.white, range: range)
                }
            }
            next = colored
        } else {
            next = originalSource
        }
        source = next
        content = Self.makeContent(next)
        if width > 0 {
            _ = makeSize(width, oldWidth: width)
        }
    }

    var textWidth: CGFloat {
        let inner = viewType.innerInset
        return max(1, blockWidth - inner.left - inner.right)
    }

    override var height: CGFloat {
        let inner = viewType.innerInset
        return (layout?.size.height ?? 0) + inset.top + inset.bottom + inner.top + inner.bottom
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let shape = content.measure(width: textWidth, lineLimit: nil)
        let measured = TextAndLabelItem.makeValueLayout(content, shape: shape, collapsed: false, usesNativeSpoilerBounds: true)
        layout = measured.layout
        codeHeaders = measured.codeHeaders
        return result
    }

    var linkValues: [Any] { content.links.map(\.value) }
    var shapedSource: NSAttributedString { content.shaped }

    func copyCode(_ index: Int, interactions: TextViewInteractions, from control: NSView?) {
        let write = interactions.copyToClipboard ?? { text in
            _ = interactions.copyAttributedString(NSAttributedString(string: text))
        }
        TextAndLabelItem.copyCode(index, headers: codeHeaders, write: write, from: control)
    }
}

enum PeerInfoActionText {
    private static let valueBackgroundPrefix = "peerEditValueBackground:"

    static func titleSource(_ row: PeerInfoActionRowItem) -> NSAttributedString {
        NSAttributedString.initialize(string: row.name,
            color: row.enabled ? row.nameStyle.foregroundColor : theme.colors.grayText, font: row.nameStyle.font)
    }

    static func valueBackgroundName(_ color: NSColor) -> String {
        valueBackgroundPrefix + PeerInfoLoomRowsItem.hex(color)
    }

    static func valueBackgroundImage(_ name: String) -> CGImage? {
        guard name.hasPrefix(valueBackgroundPrefix),
              case let .rgba(color)? = ColorRef(string: String(name.dropFirst(valueBackgroundPrefix.count))) else { return nil }
        return generateImage(CGSize(width: 1, height: 1), contextGenerator: { size, context in
            let bounds = CGRect(origin: .zero, size: size)
            context.clear(bounds)
            context.setFillColor(LoomTheme.rgb(color >> 8, CGFloat(color & 0xff) / 255))
            context.fill(bounds)
        }, scale: 1)
    }
}

final class PeerInfoProfileRowText {
    private struct Label {
        let source: NSAttributedString
        let width: CGFloat
        let size: CGSize
        let spans: Value

        func record(x: CGFloat, y: CGFloat, tint: String? = nil) -> Value {
            var fields: LoomRecord = [
                "text": .string(source.string), "spans": spans,
                "x": .double(x), "y": .double(y), "width": .double(size.width), "height": .double(size.height),
            ]
            fields["tint"] = tint.map(Value.string)
            return .record(fields)
        }
    }

    private struct HoursLabel {
        let caption: PeerInfoHoursCaption
        let width: CGFloat?
        let color: NSColor
        let spans: Value
    }

    private struct HoursZoneExit {
        let id: Int
        let row: AnyHashable
        let registration: String?
        let value: Value
    }

    let registry: LoomHostText
    let prefix: String

    init(registry: LoomHostText = LoomHostText(limit: .max, costLimit: .max, keepsTextForRegistration: true), prefix: String = "") {
        self.registry = registry
        self.prefix = prefix
    }

    private func hostRegister(_ id: String, _ layout: LoomHostTextLayout) -> UInt64 {
        registry.register(prefix + id, layout)
    }

    private func hostUnregister(_ id: String) {
        registry.unregister(prefix + id)
    }
    private var sectionSelections: [String: (row: AnyHashable, source: String, range: NSRange)] = [:]
    private var hoursLabels: [String: HoursLabel] = [:]
    private var mountedHours: Set<AnyHashable> = []
    private var hoursZones: [AnyHashable: Int] = [:]
    private var hoursZoneExits: [HoursZoneExit] = []
    private var nextHoursZoneID = 0
    private var labels: [String: Label] = [:]
    private var warningLabel: (row: UnofficialWarningItem, width: CGFloat, colored: Bool, spans: Value)?

    func warningSpans(_ row: UnofficialWarningItem, layout: LoomHostTextLayout, colored: Bool) -> Value {
        if let previous = warningLabel, previous.row === row, previous.width == row.blockWidth, previous.colored == colored {
            return previous.spans
        }
        let id = "warning/caption"
        let generation = hostRegister(id, layout.withFixedColors())
        let spans = LoomHostText.spans(id: prefix + id, generation: generation, text: layout.string as String)
        warningLabel = (row, row.blockWidth, colored, spans)
        return spans
    }

    func clearWarning() {
        if warningLabel != nil {
            hostUnregister("warning/caption")
            warningLabel = nil
        }
    }

    func infoSpans(_ id: String, source: NSAttributedString, shapedSource: NSAttributedString? = nil,
                   layout: LoomHostTextLayout?, width: CGFloat,
                   links: [(range: NSRange, target: String)]? = nil) -> Value? {
        guard let layout else { return nil }
        if let previous = labels[id], previous.width == width, previous.size == layout.size, previous.source.isEqual(to: source) {
            return previous.spans
        }
        let hosted: LoomHostTextLayout
        if let links, let shapedSource {
            guard let updated = LoomHostTextLayout(lines: layout.lines, origins: layout.origins, size: layout.size,
                lineHeight: layout.lineHeight, string: shapedSource, paletteIdentity: 0, supported: true, links: links,
                fills: layout.fills, spoilers: layout.spoilers, spoilerColor: layout.spoilerColor, emojis: layout.emojis,
                decoration: layout.decoration, spoilerMaskBounds: layout.spoilerMaskBounds) else { return nil }
            hosted = updated
        } else {
            hosted = layout
        }
        let generation = hostRegister(id, hosted.withFixedColors())
        let spans = LoomHostText.spans(id: prefix + id, generation: generation, text: source.string)
        labels[id] = Label(source: source, width: width, size: layout.size, spans: spans)
        return spans
    }

    func keepInfoLabels(_ active: Set<String>) {
        for id in labels.keys.filter({ $0.hasPrefix("info-text/") && !active.contains($0) }) {
            hostUnregister(id)
            labels.removeValue(forKey: id)
            sectionSelections.removeValue(forKey: id)
        }
    }

    func selectedSectionText(_ item: PeerInfoSectionTextItem, index: Int,
                             proposed: NSRange?) -> (range: NSRange, text: NSAttributedString)? {
        let id = "info-text/\(index)/section"
        let retained = sectionSelections[id].flatMap { selection in
            selection.row == item.stableId && selection.source == item.source.string ? selection.range : nil
        }
        guard let range = retained ?? proposed, range.location >= 0, range.location < item.source.length,
              range.length > 0, range.length <= item.source.length - range.location else { return nil }
        sectionSelections[id] = (item.stableId, item.source.string, range)
        return (range, item.source.attributedSubstring(from: range))
    }

    func reconcileSectionSelection(_ item: PeerInfoSectionTextItem, id: String) {
        if let selection = sectionSelections[id], selection.row != item.stableId || selection.source != item.source.string {
            sectionSelections.removeValue(forKey: id)
        }
    }

    func communityRecords(title: String, subtitle: String, width: CGFloat, height: CGFloat, x: CGFloat, scale: CGFloat) -> (title: Value, subtitle: Value) {
        let title = label("community/title", text: title, color: theme.colors.text, font: .medium(.text), width: width)
        let subtitle = label("community/subtitle", text: subtitle, color: theme.colors.grayText, font: .normal(.text), width: width)
        let y = floorToScreenPixels(scale, (height - title.size.height - subtitle.size.height - 2) / 2)
        return (title.record(x: x, y: y), subtitle.record(x: x, y: y + title.size.height + 2))
    }

    func personalChannelRecords(header: String, subscribers: String?, width: CGFloat, insets: NSEdgeInsets, color: NSColor) -> (header: Value, subscribers: Value) {
        let count = label("personal-channel/subscribers", text: subscribers ?? "", color: color, font: .normal(.small), width: max(1, width / 2 - 16))
        let title = label("personal-channel/header", text: header, color: color, font: .normal(11.5),
                          width: max(1, width - 40 - count.size.width))
        return (title.record(x: insets.left, y: 4),
                subscribers.map { _ in count.record(x: width - insets.right - count.size.width, y: 4) } ?? .null)
    }

    func personalChannelCardText(_ row: PersonalChannelRowItem, ink: PeerInfoCardAppearance?) -> (title: Value, date: Value, preview: Value, titleSize: CGSize) {
        let colored = ink != nil
        let origin = PersonalChannelRowItem.titleOrigin
        let title = label("personal-channel/title", text: row.title, color: colored ? .white : row.titleColor,
                          font: row.titleFont, width: row.titleWidth(colored: colored))
        let date: Value
        if let value = row.date {
            let width = colored ? max(1, row.blockWidth / 2) : .greatestFiniteMagnitude
            let caption = label("personal-channel/date", text: value, color: ink?.label ?? row.dateColor, font: row.dateFont, width: width)
            date = caption.record(x: row.blockWidth - caption.size.width - 14, y: origin.y)
        } else {
            let id = "personal-channel/date"
            if labels.removeValue(forKey: id) != nil { hostUnregister(id) }
            date = .null
        }
        let preview = personalChannelPreview(row, ink: ink, y: origin.y + title.size.height + 3)
        return (title.record(x: origin.x, y: origin.y), date, preview, title.size)
    }

    private func personalChannelPreview(_ row: PersonalChannelRowItem, ink: PeerInfoCardAppearance?, y: CGFloat) -> Value {
        let id = "personal-channel/preview"
        let source = PeerInfoLoomRowsItem.personalChannelPreviewSource(row, ink: ink)
        let width = max(ink == nil ? .leastNormalMagnitude : 1, row.blockWidth - 80)
        let label: Label
        if let previous = labels[id], previous.width == width, previous.source.isEqual(to: source) {
            label = previous
        } else if let layout = Self.personalChannelPreviewLayout(source, width: width) {
            let generation = hostRegister(id, layout.withFixedColors())
            let spans = LoomHostText.spans(id: prefix + id, generation: generation, text: source.string)
            label = Label(source: source, width: width, size: layout.size, spans: spans)
            labels[id] = label
        } else {
            if labels.removeValue(forKey: id) != nil { hostUnregister(id) }
            return .null
        }
        let tint = PeerInfoLoomRowsItem.hex(PeerInfoLoomRowsItem.inlineStickerTextColor(source))
        return label.record(x: PersonalChannelRowItem.titleOrigin.x, y: y, tint: tint)
    }

    static func personalChannelPreviewLayout(_ source: NSAttributedString, width: CGFloat) -> LoomHostTextLayout? {
        guard source.length > 0 else { return nil }
        let content = LoomCaptionContent(source)
        let shape = TextSystem.shapeAttributedParagraph(content.shaped, width: width, lineLimit: 2,
                                                        blocks: content.blocks, defaultFont: .normal(.text))
        let surface = LoomCaptionSurface(content: content, shape: shape, presentation: .init(),
                                         usesNativeBlockArtwork: true, includesLinks: false)
        guard let hosted = surface.hosted else { return nil }
        let emojis: [(range: NSRange, id: String, rect: CGRect)] = content.marks.compactMap { mark in
            guard let id = InlineStickerItem.loomEmojiId(mark.value),
                  let rect = hosted.embeddedRect(for: mark.range), rect.width > 10 else { return nil }
            return (mark.range, id, rect)
        }
        if emojis.isEmpty { return hosted }
        return LoomHostTextLayout(lines: hosted.lines, origins: hosted.origins, size: hosted.size, lineHeight: hosted.lineHeight,
                                  string: content.shaped, paletteIdentity: 0, supported: true, fills: hosted.fills,
                                  emojis: emojis, decoration: hosted.decoration)
    }

    func resizePersonalChannelRecords(header: String, subscribers: String?, width: CGFloat, insets: NSEdgeInsets, color: NSColor) -> (header: Value, subscribers: Value) {
        guard let title = labels["personal-channel/header"], let count = labels["personal-channel/subscribers"],
              title.size.width + count.size.width + 40 <= width else {
            return personalChannelRecords(header: header, subscribers: subscribers, width: width, insets: insets, color: color)
        }
        return (title.record(x: insets.left, y: 4),
                subscribers.map { _ in count.record(x: width - insets.right - count.size.width, y: 4) } ?? .null)
    }

    func resizePersonalChannelMetadata(in record: Value, row: PersonalChannelRowItem, ink: PeerInfoCardAppearance?) -> Value? {
        guard case var .record(fields) = record, case var .list(rows)? = fields["rows"],
              let index = rows.firstIndex(where: { value in
                  guard case let .record(row) = value else { return false }
                  return row["kind"]?.asString == "personalChannel"
              }), case var .record(card) = rows[index] else { return nil }
        let metadata = resizePersonalChannelRecords(header: row.headerTitle, subscribers: row.headerSubscribers,
                                                    width: row.blockWidth, insets: row.viewType.innerInset,
                                                    color: ink?.label ?? theme.colors.listGrayText)
        let captions = personalChannelCardText(row, ink: ink)
        card["header"] = metadata.header
        card["subscribers"] = metadata.subscribers
        card["title"] = captions.title
        card["date"] = captions.date
        card["preview"] = captions.preview
        if case var .record(status)? = card["status"] {
            status["x"] = .double(Double(PersonalChannelRowItem.titleOrigin.x + captions.titleSize.width + 2))
            card["status"] = .record(status)
        }
        rows[index] = .record(card)
        fields["rows"] = .list(rows)
        return .record(fields)
    }

    func locationRecords(_ row: PeerInfoLocationRowItem, titleColor: NSColor, addressColor: NSColor) -> (title: Value, address: Value) {
        let width = row.availableTextWidth
        let title = label("location/title", text: row.title, color: titleColor, font: row.titleFont, width: width, lineLimit: nil)
        let address = label("location/address", text: row.location.address, color: addressColor, font: row.addressFont, width: width, lineLimit: nil)
        let insets = row.viewType.innerInset
        return (title.record(x: insets.left, y: insets.top), address.record(x: insets.left, y: insets.top + title.size.height + 4))
    }

    func hoursSpans(_ id: String, caption: PeerInfoHoursCaption, color: NSColor) -> Value {
        if let previous = hoursLabels[id], previous.caption === caption, previous.width == caption.width, previous.color == color {
            return previous.spans
        }
        guard let layout = caption.layout(color: color) else {
            if hoursLabels.removeValue(forKey: id) != nil { hostUnregister(id) }
            return .list([])
        }
        let generation = hostRegister(id, layout.withFixedColors())
        let spans = LoomHostText.spans(id: prefix + id, generation: generation, text: caption.text)
        hoursLabels[id] = HoursLabel(caption: caption, width: caption.width, color: color, spans: spans)
        return spans
    }

    func exposesHoursDays(_ row: PeerInfoHoursRowItem) -> Bool {
        if row.revealed { mountedHours.insert(row.stableId) }
        return mountedHours.contains(row.stableId)
    }

    func hoursZoneID(for row: PeerInfoHoursRowItem) -> Int? {
        let key = row.stableId
        guard row.displayZoneText != nil else {
            hoursZones.removeValue(forKey: key)
            return nil
        }
        if let id = hoursZones[key] { return id }
        nextHoursZoneID += 1
        hoursZones[key] = nextHoursZoneID
        return nextHoursZoneID
    }

    func beginHoursZoneExit(for row: AnyHashable, record: Value) -> (id: Int, rowID: String)? {
        guard case let .record(data) = record,
              let matching = data["rows"]?.asList?.first(where: { value in
                  guard case let .record(fields) = value else { return false }
                  return fields["kind"]?.asString == "hours"
              }), case let .record(fields) = matching, case var .record(zone)? = fields["zone"],
              let id = zone["id"]?.asInt, let rowID = fields["id"]?.asString, hoursZones[row] == id else { return nil }
        hoursZones.removeValue(forKey: row)
        zone["exiting"] = .bool(true)
        hoursZoneExits.append(HoursZoneExit(id: id, row: row, registration: zone["registration"]?.asString, value: .record(zone)))
        return (id, rowID)
    }

    func finishHoursZoneExit(_ id: Int) -> Bool {
        guard let index = hoursZoneExits.firstIndex(where: { $0.id == id }) else { return false }
        hoursZoneExits.remove(at: index)
        return true
    }

    func hoursZones(in row: PeerInfoHoursRowItem, active: Value?) -> [Value] {
        let zones = hoursZoneExits.compactMap { $0.row == row.stableId ? $0.value : nil } + (active.map { [$0] } ?? [])
        guard zones.count > 1, mountedHours.contains(row.stableId) else { return zones }
        return zones.sorted { first, second in
            guard case let .record(lhs) = first, case let .record(rhs) = second else { return false }
            let lhsY = lhs["y"]?.asDouble ?? 0
            let rhsY = rhs["y"]?.asDouble ?? 0
            let lhsH = lhs["height"]?.asDouble ?? 0
            let rhsH = rhs["height"]?.asDouble ?? 0
            let overlap = min(lhsY + lhsH, rhsY + rhsH) - max(lhsY, rhsY)
            if overlap >= min(lhsH, rhsH) / 2 {
                return (lhs["x"]?.asDouble ?? 0) < (rhs["x"]?.asDouble ?? 0)
            }
            return lhsY < rhsY
        }
    }

    func keepHoursLabels(_ active: Set<String>, for rows: Set<AnyHashable>) {
        mountedHours.formIntersection(rows)
        hoursZones = hoursZones.filter { rows.contains($0.key) }
        hoursZoneExits.removeAll { !rows.contains($0.row) }
        let registrations = active.union(hoursZoneExits.compactMap(\.registration))
        for id in hoursLabels.keys.filter({ !registrations.contains($0) }) {
            hostUnregister(id)
            hoursLabels.removeValue(forKey: id)
        }
    }

    func reset() {
        clearWarning()
        keepHoursLabels([], for: [])
        for key in labels.keys { hostUnregister(key) }
        labels.removeAll()
        sectionSelections.removeAll()
    }

    private func label(_ id: String, text: String, color: NSColor, font: NSFont, width: CGFloat, lineLimit: Int? = 1) -> Label {
        let source = NSAttributedString.initialize(string: text, color: color, font: font)
        if let previous = labels[id], previous.width == width, previous.source.isEqual(to: source) {
            return previous
        }
        let label: Label
        if let layout = TextSystem.shapeAttributedText(source, maxWidth: width, alignment: .natural, lineLimit: lineLimit) {
            let generation = hostRegister(id, layout.withFixedColors())
            label = Label(source: source, width: width, size: layout.size, spans: LoomHostText.spans(id: prefix + id, generation: generation, text: text))
        } else {
            if labels[id] != nil { hostUnregister(id) }
            label = Label(source: source, width: width, size: .zero, spans: .list([]))
        }
        labels[id] = label
        return label
    }
}
