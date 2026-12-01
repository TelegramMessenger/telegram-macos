import AppKit
import ColorPalette
import Combine
import HarnessCore
import TGUIKit

struct SettingsEntry {
    let stableId: AnyHashable
    let index: Int
    let content: AnyHashable
    let make: (NSSize) -> TableRowItem
    var swap: AnyHashable?
}

struct SettingsStage: Hashable {
    let value: Int
}

struct SettingsEntries {
    private struct Card {
        let position: SettingsPosition
        let icon: Bool
        let level: Int
        let make: (NSSize, AnyHashable, Bool, Int) -> TableRowItem
    }

    private var entries: [SettingsEntry] = []
    private var cards: [Int: Card] = [:]
    var symbol: (String, NSColor)?

    var isEmpty: Bool { entries.isEmpty }

    var list: [SettingsEntry] {
        var result = entries
        var block: [Int] = []
        func flush() {
            let icons = block.contains(where: { cards[$0]?.icon == true })
            for (offset, row) in block.enumerated() {
                guard let card = cards[row] else { continue }
                let indented = icons && !card.icon
                let divider = offset + 1 < block.count ? min(card.level, cards[block[offset + 1]]?.level ?? card.level) : card.level
                guard indented || divider != card.level else { continue }
                let entry = entries[row]
                result[row] = SettingsEntry(stableId: entry.stableId, index: entry.index, content: [entry.content, indented, divider] as [AnyHashable], make: { card.make($0, entry.stableId, indented, divider) }, swap: entry.swap)
            }
            block = []
        }
        for index in entries.indices {
            guard let card = cards[index] else {
                flush()
                continue
            }
            if card.position == .first || card.position == .single {
                flush()
            }
            block.append(index)
            if card.position == .last || card.position == .single {
                flush()
            }
        }
        flush()
        return result
    }

    mutating func add(_ id: AnyHashable, _ content: AnyHashable, swap: AnyHashable? = nil, _ make: @escaping (NSSize, AnyHashable) -> TableRowItem) {
        entries.append(SettingsEntry(stableId: id, index: entries.count, content: content, make: { make($0, id) }, swap: swap))
    }

    mutating func search(_ id: String, placeholder: String, text: @escaping @autoclosure () -> String, key: AnyHashable = 0, accessory: SettingsAccessory = .none, _ change: @escaping (String) -> Void) {
        add(id, [placeholder, key] as [AnyHashable], swap: text()) { SettingsSearchItem($0, id: $1, placeholder: placeholder, text: text, accessory: accessory, change: change) }
    }

    mutating func header(_ title: String, _ subtitle: String) {
        let symbol = symbol
        add("header", [title, subtitle, symbol?.0, symbol?.1.hexString] as [AnyHashable?]) { SettingsHeaderItem($0, id: $1, title: title, subtitle: subtitle, icon: symbol.flatMap { SettingsTheme.icon($0.0, $0.1) }) }
    }

    mutating func caption(_ id: String, _ text: String) {
        add(id, text) { SettingsTextItem($0, id: $1, text: text, style: .caption) }
    }

    mutating func note(_ id: String, _ text: String) {
        add(id, text) { SettingsTextItem($0, id: $1, text: text, style: .note) }
    }

    mutating func error(_ id: String, _ text: String) {
        add(id, text) { SettingsTextItem($0, id: $1, text: text, style: .error) }
    }

    mutating func gap(_ id: String, _ height: CGFloat = 18) {
        add(id, height) { SettingsSpacerItem($0, id: $1, height: height) }
    }

    mutating func tabs(_ id: String, _ titles: [String], selected: Int, _ choose: @escaping (Int) -> Void) {
        add(id, [titles, selected] as [AnyHashable], swap: selected) { SettingsTabsItem($0, id: $1, titles: titles, selected: selected, choose: choose) }
    }

    mutating func block(_ rows: [SettingsRowSpec]) {
        for (index, spec) in rows.enumerated() {
            row(spec.id, spec.content, icon: spec.icon, image: spec.image, title: spec.title, subtitle: spec.subtitle, titleLines: spec.titleLines, bold: spec.bold, accessory: spec.accessory, position: .of(index, in: rows.count), level: spec.level, disclosure: spec.disclosure, stage: spec.stage, action: spec.action)
        }
    }

    mutating func section(_ id: String, _ rows: [SettingsRowSpec], summary: String? = nil, opensByDefault: Bool = false, _ invalidate: @escaping () -> Void) {
        guard var header = rows.first else { return }
        let open = SettingsSections.isOpen(id, default: opensByDefault)
        header.disclosure = open
        header.action = {
            SettingsSections.set(id, !open)
            invalidate()
        }
        if !open {
            header.subtitle = summary ?? header.subtitle
            header.accessory = .none
        }
        block(open ? [header] + rows.dropFirst() : [header])
    }

    mutating func row(_ id: String, _ content: AnyHashable, icon: (String, NSColor)? = nil, image: CGImage? = nil, title: String, subtitle: String? = nil, titleLines: Int32 = 2, bold: Bool = false, accessory: SettingsAccessory = .none, position: SettingsPosition, level: Int = 0, disclosure: Bool? = nil, stage: SettingsRowStage? = nil, action: (() -> Void)? = nil) {
        let tick = image == nil && icon?.0 == "checkmark" ? icon.flatMap { SettingsTheme.blank($0.1) } : nil
        let image = image ?? icon.flatMap { SettingsTheme.icon($0.0, $0.1) }
        let make: (NSSize, AnyHashable, Bool, Int) -> TableRowItem = { SettingsRowItem($0, id: $1, icon: image, tick: tick, title: title, subtitle: subtitle, titleLines: titleLines, bold: bold, accessory: accessory, position: position, indented: $2, level: level, divider: $3, disclosure: disclosure, stage: stage, action: action) }
        cards[entries.count] = Card(position: position, icon: image != nil, level: level, make: make)
        add(id, [content, title, subtitle, "\(position)", icon.map { "\($0.0)|\($0.1.hexString)" }, disclosure, level, stage] as [AnyHashable?]) { make($0, $1, false, level) }
    }
}

enum SettingsSections {
    private static let key = "settingsSections"
    static var override: Bool?

    static func isOpen(_ id: String, default value: Bool = false) -> Bool {
        if let override {
            return override
        }
        return (UserDefaults.standard.dictionary(forKey: key)?[id] as? Bool) ?? value
    }

    static func set(_ id: String, _ open: Bool) {
        var stored = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        stored[id] = open
        UserDefaults.standard.set(stored, forKey: key)
    }
}

struct SettingsRowSpec {
    var id: String
    var content: AnyHashable
    var icon: (String, NSColor)?
    var image: CGImage?
    var title: String
    var subtitle: String?
    var titleLines: Int32 = 2
    var bold = false
    var accessory: SettingsAccessory = .none
    var disclosure: Bool?
    var action: (() -> Void)?
    var level = 0
    var stage: SettingsRowStage?

    static func nested(_ rows: [SettingsRowSpec]) -> [SettingsRowSpec] {
        return rows.map { row in
            var row = row
            row.level += 1
            return row
        }
    }

    init(_ id: String, _ content: AnyHashable, icon: (String, NSColor)? = nil, image: CGImage? = nil, title: String, subtitle: String? = nil, titleLines: Int32 = 2, bold: Bool = false, accessory: SettingsAccessory = .none, disclosure: Bool? = nil, action: (() -> Void)? = nil) {
        self.id = id
        self.content = content
        self.icon = icon
        self.image = image
        self.title = title
        self.subtitle = subtitle
        self.titleLines = titleLines
        self.bold = bold
        self.accessory = accessory
        self.disclosure = disclosure
        self.action = action
    }
}

private final class SidebarItem: TableRowItem {
    let section: Section?
    let title: TextViewLayout
    let icon: CGImage?
    let selected: Bool
    let badge: Int
    let select: () -> Void
    private let id: AnyHashable

    init(_ size: NSSize, id: AnyHashable, section: Section?, title: String, selected: Bool, badge: Int, select: @escaping () -> Void) {
        self.id = id
        self.section = section
        self.selected = selected
        self.badge = badge
        self.select = select
        self.icon = section.flatMap { SettingsTheme.icon($0.symbol, $0.nsColor) }
        let color = section == nil ? presentation.colors.grayText : presentation.colors.text
        self.title = TextViewLayout(L10n.directionalText(.initialize(string: title, color: color, font: section == nil ? .medium(12) : .normal(13))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
        super.init(size)
    }

    override var stableId: AnyHashable { id }

    override func makeSize(_ width: CGFloat = CGFloat.greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        title.measure(width: width - 80)
        return result
    }

    override var height: CGFloat { section == nil ? 30 : 34 }

    override func viewClass() -> AnyClass { SidebarRowView.self }
}

private final class SidebarSearchItem: TableRowItem {
    let text: () -> String
    let change: (String) -> Void
    private let id: AnyHashable

    init(_ size: NSSize, id: AnyHashable, text: @escaping () -> String, change: @escaping (String) -> Void) {
        self.id = id
        self.text = text
        self.change = change
        super.init(size)
    }

    override var stableId: AnyHashable { id }

    override var height: CGFloat { 46 }

    override func viewClass() -> AnyClass { SidebarSearchView.self }
}

private final class SidebarSearchView: TableRowView {
    private let search = SettingsSearchField(frame: NSMakeRect(0, 0, 200, 30))

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(search)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backdorColor: NSColor { .clear }

    func focus() {
        search.focus()
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? SidebarSearchItem else { return }
        search.update(placeholder: L10n.tr("settingsWindow.search"), text: item.text(), fill: presentation.colors.text.withAlphaComponent(0.07), change: item.change) //TODOLANG
        needsLayout = true
    }

    override func layout() {
        super.layout()
        search.frame = NSMakeRect(10, 5, frame.width - 20, 30)
    }
}

private final class SidebarStatusView: View {
    private let dot = View(frame: NSMakeRect(0, 0, 8, 8))
    private let title = TextView()
    private let subtitle = TextView()
    private var button: NSView?
    private var key = ""
    private var buttonKey = ""
    private var buttonLabel = ""
    private var action: () -> Void = {}
    private var open: (() -> Void)?
    private var pressed = false
    private let pulse = CALayer()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.cornerRadius = 14
        layer?.masksToBounds = false
        dot.layer?.cornerRadius = 4
        pulse.cornerRadius = 4
        pulse.bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
        pulse.opacity = 0
        layer?.addSublayer(pulse)
        addSubview(dot)
        title.userInteractionEnabled = false
        subtitle.userInteractionEnabled = false
        addSubview(title)
        addSubview(subtitle)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateBackground(animated: Bool) {
        SettingsMotion.recolor(self, presentation.colors.text.withAlphaComponent(pressed ? 0.12 : 0.06), animated: animated)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard let hit, open != nil else { return hit }
        if let button, hit === button || hit.isDescendant(of: button) {
            return hit
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        guard open != nil else {
            super.mouseDown(with: event)
            return
        }
        pressed = true
        updateBackground(animated: false)
    }

    override func mouseUp(with event: NSEvent) {
        guard pressed else {
            super.mouseUp(with: event)
            return
        }
        pressed = false
        updateBackground(animated: true)
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            open?()
        }
    }

    override func isAccessibilityElement() -> Bool {
        return TGUIKitAccessibility.isEnabled && open != nil
    }

    override func accessibilityChildren() -> [Any]? {
        return isAccessibilityElement() ? [] : super.accessibilityChildren()
    }

    override func accessibilityPerformPress() -> Bool {
        guard let open else { return false }
        open()
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard isAccessibilityElement(), button is Control, !buttonLabel.isEmpty else { return nil }
        return [NSAccessibilityCustomAction(name: buttonLabel, handler: { [weak self] in
            self?.action()
            return true
        })]
    }

    private var wasBusy = false

    func update(color: NSColor, title text: String, subtitle detail: String, symbol: String?, busy: Bool, ready: Bool, label: String, action: @escaping () -> Void, hint: String?, open: (() -> Void)?, key: String) {
        self.action = action
        self.open = open
        buttonLabel = label
        toolTip = hint
        setAccessibilityRole(open == nil ? .group : .button)
        setAccessibilityHelp(hint)
        guard key != self.key else { return }
        let animated = !self.key.isEmpty && window != nil
        self.key = key
        updateBackground(animated: false)
        SettingsMotion.recolor(dot, color, animated: animated, duration: SettingsMotion.duration)
        pulse.backgroundColor = color.cgColor
        pulse.removeAllAnimations()
        pulse.isHidden = !busy
        if busy {
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 1
            scale.toValue = 2.6
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.55
            fade.toValue = 0
            let group = CAAnimationGroup()
            group.animations = [scale, fade]
            group.duration = 1.2
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.isRemovedOnCompletion = false
            pulse.add(group, forKey: "pulse")
        }
        let width = frame.width - 34 - (symbol == nil && !busy ? 0 : 34) - 10
        let titleLayout = TextViewLayout(L10n.directionalText(.initialize(string: text, color: presentation.colors.text, font: .medium(12.5))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
        titleLayout.measure(width: max(40, width))
        if animated, title.textLayout?.attributedString.string != text {
            SettingsMotion.fade(title, duration: SettingsMotion.duration)
        }
        title.update(titleLayout)
        let subtitleLayout = TextViewLayout(L10n.directionalText(.initialize(string: detail, color: presentation.colors.grayText, font: .normal(11.5))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
        subtitleLayout.measure(width: max(40, width))
        if animated, subtitle.textLayout?.attributedString.string != detail {
            SettingsMotion.fade(subtitle, duration: SettingsMotion.duration)
        }
        subtitle.update(subtitleLayout)
        setAccessibilityLabel("\(text), \(detail)")
        needsLayout = true
        if animated, !busy, wasBusy, ready, let host = layer {
            SettingsRipple.emit(in: host, at: CGPoint(x: dot.frame.midX, y: dot.frame.midY), color: color, from: 4, to: 13)
        }
        wasBusy = busy
        let nextButtonKey = [symbol ?? "", label, "\(busy)", presentation.colors.name].joined(separator: "|")
        guard nextButtonKey != buttonKey else { return }
        buttonKey = nextButtonKey
        let old = button
        button = nil
        if let symbol {
            let control = ImageButton(frame: NSMakeRect(0, 0, 28, 28))
            let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold).applying(.init(paletteColors: [presentation.colors.accent]))
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)?.raster {
                control.set(image: image, for: .Normal)
            }
            control.scaleOnClick = true
            control.setGlassEffect(size: NSMakeSize(28, 28), forceAppearance: presentation.colors.isDark ? .forceDark : .forceLight)
            control.setFrameSize(NSMakeSize(28, 28))
            control.toolTip = label
            control.setAccessibilityRole(.button)
            control.setAccessibilityLabel(label)
            control.set(handler: { [weak self] _ in self?.action() }, for: .Click)
            addSubview(control)
            button = control
        } else if busy {
            let spinner = SettingsSpinnerView()
            let holder = View(frame: NSMakeRect(0, 0, 28, 28))
            spinner.setFrameOrigin(NSMakePoint(6, 6))
            holder.addSubview(spinner)
            addSubview(holder)
            button = holder
        }
        if let button {
            button.setFrameOrigin(NSMakePoint(frame.width - button.frame.width - 10, (frame.height - button.frame.height) / 2))
        }
        SettingsMotion.replace(old, with: button, animated: animated)
    }

    override func layout() {
        super.layout()
        defer { SettingsTheme.mirrorSubviews(in: self); pulse.position.x = SettingsTheme.isRTL ? bounds.width - pulse.position.x : pulse.position.x }
        let height = title.frame.height + 1 + subtitle.frame.height
        title.setFrameOrigin(NSMakePoint(26, (frame.height - height) / 2))
        subtitle.setFrameOrigin(NSMakePoint(26, title.frame.maxY + 1))
        dot.setFrameOrigin(NSMakePoint(10, title.frame.midY - 4))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pulse.position = CGPoint(x: dot.frame.midX, y: dot.frame.midY)
        CATransaction.commit()
        if let button {
            button.setFrameOrigin(NSMakePoint(frame.width - button.frame.width - 10, (frame.height - button.frame.height) / 2))
        }
    }
}

private final class SidebarRowView: TableRowView {
    private let highlight = View()
    private let iconLayer = CALayer()
    private let title = TextView()
    private let badge = View()
    private let badgeText = TextView()
    private var hovering = false
    private var tracking: NSTrackingArea?
    private var count = 0

    func iconRect(for section: Section) -> NSRect? {
        guard let item = item as? SidebarItem, item.section == section, item.icon != nil else { return nil }
        layoutSubtreeIfNeeded()
        return iconLayer.frame.offsetBy(dx: highlight.frame.minX, dy: highlight.frame.minY)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {
            removeTrackingArea(tracking)
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func updateMouse(animated: Bool) {
        super.updateMouse(animated: animated)
        let inside = window != nil && mouseInside()
        if inside != hovering {
            hovering = inside
            updateHighlight(animated: true)
        }
    }

    private func updateHighlight(animated: Bool) {
        var color = NSColor.clear
        if let item = item as? SidebarItem, item.section != nil {
            color = hovering && !item.selected ? presentation.colors.text.withAlphaComponent(0.06) : .clear
        }
        SettingsMotion.recolor(highlight, color, animated: animated)
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        highlight.layer?.cornerRadius = 10
        addSubview(highlight)
        highlight.layer?.addSublayer(iconLayer)
        title.userInteractionEnabled = false
        badgeText.userInteractionEnabled = false
        badgeText.isSelectable = false
        badgeText.backgroundColor = .clear
        badge.layer?.cornerRadius = 9
        badge.addSubview(badgeText)
        highlight.addSubview(title)
        highlight.addSubview(badge)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backdorColor: NSColor { .clear }

    override func set(item: TableRowItem, animated: Bool = false) {
        let reuse = self.item?.stableId == item.stableId
        super.set(item: item, animated: animated)
        guard let item = item as? SidebarItem else { return }
        let animated = animated && reuse && window != nil
        hovering = window != nil && mouseInside()
        updateHighlight(animated: animated)
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        iconLayer.contents = item.icon
        iconLayer.isHidden = item.icon == nil
        CATransaction.commit()
        title.update(item.title)
        if item.badge > 0 {
            let layout = SidebarBadge.layout(item.badge, selected: false)
            badgeText.update(layout)
            badge.backgroundColor = SidebarBadge.color(selected: false)
            if animated, SettingsMotion.enabled, item.badge != count {
                if count == 0 {
                    SettingsMotion.appear(badge)
                }
                needsLayout = true
                layoutSubtreeIfNeeded()
                badge.layer?.settingsPop(from: count == 0 ? 0.3 : 1.35, stiffness: 420, damping: 14)
            }
            badge.isHidden = false
        } else {
            badge.isHidden = true
        }
        count = item.badge
        setAccessibilityLabel(item.title.attributedString.string)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        defer { SettingsTheme.mirrorSubviews(in: highlight); iconLayer.frame = SettingsTheme.directional(iconLayer.frame, in: highlight.bounds.width) }
        guard let item = item as? SidebarItem else { return }
        if item.section == nil {
            highlight.frame = NSMakeRect(10, 0, frame.width - 20, frame.height)
            title.setFrameOrigin(NSMakePoint(8, frame.height - title.frame.height - 4))
            return
        }
        highlight.frame = NSMakeRect(10, 2, frame.width - 20, frame.height - 4)
        iconLayer.frame = NSMakeRect(8, (highlight.frame.height - 22) / 2, 22, 22)
        title.setFrameOrigin(NSMakePoint(item.icon == nil ? 8 : 38, (highlight.frame.height - title.frame.height) / 2))
        let badgeSize = NSMakeSize(max(18, badgeText.frame.width + 10), 18)
        badge.frame = NSMakeRect(highlight.frame.width - badgeSize.width - 8, floor((highlight.frame.height - badgeSize.height) / 2), badgeSize.width, badgeSize.height)
        badgeText.setFrameOrigin(NSMakePoint(floor((badgeSize.width - badgeText.frame.width) / 2), floor((badgeSize.height - badgeText.frame.height) / 2)))
    }

    override func mouseDown(with event: NSEvent) {
        (item as? SidebarItem)?.select()
    }

    override func mouseUp(with event: NSEvent) {
    }
}

private enum SidebarBadge {
    static func layout(_ count: Int, selected: Bool) -> TextViewLayout {
        let mono = SettingsTheme.monochrome
        let ink = mono ? (selected ? presentation.colors.accent : SettingsTheme.onAccent) : NSColor.white
        let layout = TextViewLayout(L10n.directionalText(.initialize(string: L10n.argument(count), color: ink, font: .medium(11))), alignment: SettingsTheme.textAlignment)
        layout.measure(width: 1000)
        return layout
    }

    static func color(selected: Bool) -> NSColor {
        if SettingsTheme.monochrome {
            return selected ? SettingsTheme.onAccent : presentation.colors.accent
        }
        return selected ? NSColor.white.withAlphaComponent(0.28) : presentation.colors.redUI
    }
}

private final class SidebarSelectionView: View {
    private let pill = View()
    private let content = View()
    private var mirrors: [NSView] = []
    private var icons: [CALayer] = []
    private var target: NSRect?
    private var key: [AnyHashable] = []
    private var slides = 0

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        layer?.zPosition = 50
        pill.layer?.cornerRadius = 10
        pill.layer?.masksToBounds = true
        pill.isHidden = true
        addSubview(pill)
        pill.addSubview(content)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override func isAccessibilityElement() -> Bool {
        return false
    }

    override func accessibilityChildren() -> [Any]? {
        return []
    }

    private func label(_ text: String, color: NSColor, font: NSFont, width: CGFloat, at origin: (NSSize) -> NSPoint) {
        let layout = TextViewLayout(L10n.directionalText(.initialize(string: text, color: color, font: font)), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
        layout.measure(width: width)
        let view = TextView()
        view.userInteractionEnabled = false
        view.isSelectable = false
        view.isAccessibilityDecorative = true
        view.backgroundColor = .clear
        view.update(layout)
        view.setFrameOrigin(origin(layout.layoutSize))
        content.addSubview(view)
        mirrors.append(view)
    }

    private func rebuild(_ rows: [(SidebarItem, NSRect)]) {
        mirrors.forEach { $0.removeFromSuperview() }
        icons.forEach { $0.removeFromSuperlayer() }
        mirrors = []
        icons = []
        let ink = SettingsTheme.onAccent
        for (item, rect) in rows {
            let text = item.title.attributedString.string
            guard let section = item.section else {
                label(text, color: ink.withAlphaComponent(0.55), font: .medium(12), width: rect.width - 80) { size in
                    NSMakePoint(18, rect.minY + rect.height - size.height - 4)
                }
                continue
            }
            let top = rect.minY + 2
            let height = rect.height - 4
            let icon = CALayer()
            icon.contents = SettingsTheme.selectedIcon(section.symbol)
            icon.frame = NSMakeRect(18, top + (height - 22) / 2, 22, 22)
            content.layer?.addSublayer(icon)
            icons.append(icon)
            label(text, color: ink, font: .normal(13), width: rect.width - 80) { size in
                NSMakePoint(10 + 38, top + (height - size.height) / 2)
            }
            if item.badge > 0 {
                let layout = SidebarBadge.layout(item.badge, selected: true)
                let size = NSMakeSize(max(18, layout.layoutSize.width + 10), 18)
                let badge = View(frame: NSMakeRect(rect.width - 10 - size.width - 8, top + floor((height - size.height) / 2), size.width, size.height))
                badge.layer?.cornerRadius = 9
                badge.backgroundColor = SidebarBadge.color(selected: true)
                let number = TextView()
                number.userInteractionEnabled = false
                number.isSelectable = false
                number.isAccessibilityDecorative = true
                number.backgroundColor = .clear
                number.update(layout)
                number.setFrameOrigin(NSMakePoint(floor((size.width - layout.layoutSize.width) / 2), floor((size.height - layout.layoutSize.height) / 2)))
                badge.addSubview(number)
                content.addSubview(badge)
                mirrors.append(badge)
            }
        }
    }

    func update(_ table: TableView, animated: Bool) {
        var rows: [(SidebarItem, NSRect)] = []
        for index in 0 ..< table.count {
            if let item = table.item(at: index) as? SidebarItem {
                rows.append((item, table.rectOf(index: index)))
            }
        }
        let next = rows.first(where: { $0.0.selected && $0.0.section != nil }).map { NSMakeRect(10, $0.1.minY + 2, $0.1.width - 20, $0.1.height - 4) }
        let signature: [AnyHashable] = [presentation.colors.name, presentation.colors.accent.hexString] + rows.map { [$0.0.title.attributedString.string, $0.0.section?.rawValue ?? "", $0.0.badge, $0.1.minY, $0.1.width] as [AnyHashable] }
        if signature != key {
            key = signature
            rebuild(rows)
        }
        pill.backgroundColor = presentation.colors.accent
        let previous = target
        target = next
        guard let next else {
            pill.isHidden = true
            return
        }
        pill.isHidden = false
        pill.frame = next
        content.frame = NSMakeRect(-next.minX, -next.minY, bounds.width, bounds.height)
        guard animated, SettingsMotion.enabled, let previous, previous != next, window?.occlusionState.contains(.visible) == true else { return }
        let delta = CGPoint(x: previous.minX - next.minX, y: previous.minY - next.minY)
        slides += 1
        for (layer, offset) in [(pill.layer, delta), (content.layer, CGPoint(x: -delta.x, y: -delta.y))] {
            let slide = CASpringAnimation(keyPath: "position")
            slide.isAdditive = true
            slide.fromValue = offset
            slide.toValue = CGPoint.zero
            slide.mass = 1
            slide.stiffness = 330
            slide.damping = 30
            slide.duration = slide.settlingDuration
            layer?.add(slide, forKey: "slide\(slides)")
        }
    }
}

private final class SettingsToastView: View {
    let text: String

    static func duration(_ text: String) -> Double {
        return min(12, 4 + Double(text.count) / 20)
    }
    private let glass = NSVisualEffectView()
    private let label = TextView()
    private let close = ImageButton(frame: NSMakeRect(0, 0, 24, 24))
    private let icon = ImageView(frame: NSMakeRect(0, 0, 18, 18))

    init(_ text: String, dismiss: @escaping () -> Void) {
        self.text = text
        super.init(frame: NSMakeRect(0, 0, 300, 44))
        backgroundColor = .clear
        glass.material = .popover
        glass.blendingMode = .withinWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 22
        glass.layer?.masksToBounds = true
        addSubview(glass)
        layer?.cornerRadius = 22
        layer?.borderWidth = .borderSize
        layer?.borderColor = presentation.colors.border.cgColor
        shadow = NSShadow()
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 12
        layer?.shadowOffset = NSMakeSize(0, -4)
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold).applying(.init(paletteColors: [SettingsTheme.onAccent, presentation.colors.accent]))
        icon.image = NSImage(systemSymbolName: "info.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(configuration)?.raster
        icon.contentGravity = .center
        addSubview(icon)
        label.userInteractionEnabled = false
        addSubview(label)
        let closeConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold).applying(.init(paletteColors: [presentation.colors.grayText]))
        if let image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?.withSymbolConfiguration(closeConfiguration)?.raster {
            close.set(image: image, for: .Normal)
        }
        close.autohighlight = false
        close.scaleOnClick = true
        close.layer?.cornerRadius = 12
        close.set(background: .clear, for: .Normal)
        close.set(background: presentation.colors.text.withAlphaComponent(0.08), for: .Hover)
        close.set(background: presentation.colors.text.withAlphaComponent(0.16), for: .Highlight)
        close.setFrameSize(NSMakeSize(24, 24))
        close.set(handler: { _ in dismiss() }, for: .Click)
        close.setAccessibilityLabel(L10n.tr("settingsAbout.close")) //TODOLANG
        addSubview(close)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
        DispatchQueue.main.asyncAfter(deadline: .now() + SettingsToastView.duration(text)) { [weak self] in
            if self?.superview != nil {
                dismiss()
            }
        }
    }

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }

    func fit(_ width: CGFloat) -> NSSize {
        let layout = TextViewLayout(L10n.directionalText(.initialize(string: text, color: presentation.colors.text, font: .normal(13))), maximumNumberOfLines: 3, alignment: SettingsTheme.textAlignment)
        layout.measure(width: width - 16 - 18 - 10 - 10 - close.frame.width - 12)
        label.update(layout)
        return NSMakeSize(min(width, ceil(layout.layoutSize.width) + 16 + 18 + 10 + 10 + close.frame.width + 12), max(44, layout.layoutSize.height + 24))
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        icon.setFrameOrigin(NSMakePoint(16, (frame.height - 18) / 2))
        label.setFrameOrigin(NSMakePoint(16 + 18 + 10, (frame.height - label.frame.height) / 2))
        close.setFrameOrigin(NSMakePoint(frame.width - close.frame.width - 10, (frame.height - close.frame.height) / 2))
    }
}

struct SettingsLift {
    static let rise: CGFloat = 8
    static let fall: CGFloat = 2
    static let pull: CGFloat = 320
    private(set) var value: CGFloat = 0
    private(set) var raised = false
    private var speed: CGFloat = 0

    var settled: Bool {
        return speed == 0 && value == (raised ? 1 : 0)
    }

    mutating func aim(offset: CGFloat, covered: Bool) -> Bool {
        let goal = !covered && offset > (raised ? SettingsLift.fall : SettingsLift.rise)
        guard goal != raised else { return false }
        raised = goal
        return true
    }

    mutating func snap() {
        value = raised ? 1 : 0
        speed = 0
    }

    mutating func step(_ passed: CFTimeInterval) {
        let goal: CGFloat = raised ? 1 : 0
        var left = CGFloat(min(0.05, max(0, passed)))
        while left > 0 {
            let slice = min(left, 0.004)
            speed += (SettingsLift.pull * (goal - value) - 2 * sqrt(SettingsLift.pull) * speed) * slice
            value += speed * slice
            left -= slice
        }
        value = min(max(value, 0), 1)
        if abs(goal - value) < 0.002 && abs(speed) < 0.05 {
            snap()
        }
    }
}

struct SettingsTitleSource {
    var icon: NSRect?
    var title: NSRect

    func shifted(_ offset: CGFloat) -> SettingsTitleSource {
        return SettingsTitleSource(icon: icon?.offsetBy(dx: 0, dy: offset), title: title.offsetBy(dx: 0, dy: offset))
    }
}

private final class SettingsTopBar: View {
    static let height: CGFloat = 56
    private static let side: CGFloat = 18
    private static let gap: CGFloat = 7
    private static let shrink: CGFloat = 13.0 / 22.0
    private let edge = EdgeEffectView(frame: .zero)
    private let veil = View()
    private let fade = CAGradientLayer()
    private let mark = View()
    private let large = TextView()
    private let small = TextView()
    private var name = ""
    private var image: CGImage?
    private var amount: CGFloat = 0
    private var source: SettingsTitleSource?
    private var pressed = false
    var tapped: () -> Void = {}

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        addSubview(edge)
        fade.startPoint = CGPoint(x: 0.5, y: 0)
        fade.endPoint = CGPoint(x: 0.5, y: 1)
        veil.layer?.addSublayer(fade)
        addSubview(veil)
        mark.layer?.contentsGravity = .resizeAspect
        addSubview(mark)
        for text in [large, small] {
            text.userInteractionEnabled = false
            text.isSelectable = false
            text.backgroundColor = .clear
            addSubview(text)
        }
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    private var target: NSRect {
        let rest = rest
        return (image == nil ? rest.title : rest.title.union(rest.icon)).insetBy(dx: -10, dy: -8)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, amount > 0.5, let superview else { return nil }
        return target.contains(convert(point, from: superview)) ? self : nil
    }

    override var mouseDownCanMoveWindow: Bool {
        return false
    }

    override func accessibilityPerformPress() -> Bool {
        guard !isHidden, amount > 0.5 else { return false }
        tapped()
        return true
    }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        apply()
    }

    override func mouseUp(with event: NSEvent) {
        guard pressed else { return }
        pressed = false
        apply()
        if target.contains(convert(event.locationInWindow, from: nil)) {
            tapped()
        }
    }

    func set(_ name: String, icon: CGImage?) {
        guard name != self.name || icon !== image else { return }
        self.name = name
        image = icon
        setAccessibilityLabel(name)
        refresh()
    }

    func refresh() {
        for (text, font) in [(large, NSFont.bold(22)), (small, NSFont.medium(13))] {
            let layout = TextViewLayout(L10n.directionalText(.initialize(string: name, color: presentation.colors.text, font: font)), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
            layout.measure(width: 2000)
            text.layer?.transform = CATransform3DIdentity
            text.update(layout)
        }
        mark.layer?.contents = image
        mark.isHidden = image == nil
        needsLayout = true
    }

    func place(_ amount: CGFloat, from source: SettingsTitleSource?) {
        self.amount = min(max(amount, 0), 1)
        self.source = source
        apply()
    }

    private var rest: (icon: NSRect, title: NSRect) {
        let lead: CGFloat = image == nil ? 0 : SettingsTopBar.side + SettingsTopBar.gap
        let size = small.frame.size
        let left = floor((frame.width - lead - size.width) / 2)
        let middle = floor(frame.height / 2)
        return (SettingsTheme.directional(NSMakeRect(left, middle - SettingsTopBar.side / 2, SettingsTopBar.side, SettingsTopBar.side), in: bounds.width), SettingsTheme.directional(NSMakeRect(left + lead, floor(middle - size.height / 2), size.width, size.height), in: bounds.width))
    }

    private func baseline(_ text: TextView) -> CGFloat {
        return text.textLayout?.lines.first?.frame.minY ?? text.frame.height
    }

    private func move(_ view: NSView, to rect: NSRect?) {
        guard let layer = view.layer else { return }
        let base = view.frame
        guard let rect, base.width > 0, base.height > 0 else {
            layer.transform = CATransform3DIdentity
            return
        }
        let anchor = layer.anchorPoint
        let shift = CGPoint(x: rect.minX + anchor.x * rect.width - base.minX - anchor.x * base.width, y: rect.minY + anchor.y * rect.height - base.minY - anchor.y * base.height)
        layer.transform = CATransform3DConcat(CATransform3DMakeScale(rect.width / base.width, rect.height / base.height, 1), CATransform3DMakeTranslation(shift.x, shift.y, 0))
    }

    private func apply() {
        isHidden = amount == 0
        guard amount > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edge.layer?.opacity = Float(amount)
        veil.layer?.opacity = Float(amount)
        if let source, amount < 1 {
            let rest = rest
            let near = 1 - amount
            let left = source.title.minX * near + rest.title.minX * amount
            let line = (source.title.minY + baseline(large)) * near + (rest.title.minY + baseline(small)) * amount
            let tall = near + amount * SettingsTopBar.shrink
            let grow = tall / SettingsTopBar.shrink
            let width = large.frame.width * near + small.frame.width * amount
            move(large, to: NSMakeRect(left, line - baseline(large) * tall, width, large.frame.height * tall))
            move(small, to: NSMakeRect(left, line - baseline(small) * grow, width, small.frame.height * grow))
            if let from = source.icon {
                move(mark, to: NSMakeRect(from.minX * near + rest.icon.minX * amount, from.minY * near + rest.icon.minY * amount, from.width * near + rest.icon.width * amount, from.height * near + rest.icon.height * amount))
                mark.layer?.opacity = 1
            } else {
                move(mark, to: nil)
                mark.layer?.opacity = Float(amount)
            }
            large.isHidden = false
            large.layer?.opacity = Float(near)
            small.layer?.opacity = Float(amount)
        } else {
            let solid: Float = (source == nil ? Float(amount) : 1) * (pressed ? 0.55 : 1)
            move(large, to: nil)
            move(small, to: nil)
            move(mark, to: nil)
            large.isHidden = true
            small.layer?.opacity = solid
            mark.layer?.opacity = solid
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        let reach = max(1, bounds.height * 0.6)
        edge.frame = bounds
        edge.update(color: .clear, blur: System.blurEnabled ? EdgeEffectView.Blur(rect: bounds, edgeSize: reach) : nil, alpha: 0, edge: .bottom, edgeSize: reach, rect: bounds, transition: .immediate)
        veil.frame = bounds
        let ground = presentation.colors.listBackground
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = veil.bounds
        fade.colors = [ground.cgColor, ground.withAlphaComponent(0).cgColor]
        CATransaction.commit()
        for view in [mark, large, small] {
            view.layer?.transform = CATransform3DIdentity
        }
        let rest = rest
        mark.frame = rest.icon
        small.setFrameOrigin(rest.title.origin)
        large.setFrameOrigin(rest.title.origin)
        apply()
    }
}

private final class SettingsPageGhost: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.contentsGravity = .resize
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }
}

private final class SettingsRootView: View {
    let sidebar = TableView(frame: .zero)
    let content = TableView(frame: .zero)
    let topBar = SettingsTopBar(frame: .zero)
    private let glass = NSVisualEffectView()
    private let shade = View()
    private var scrolling: TableScrollListener?
    private let divider = View()
    private var toast: SettingsToastView?
    let status = SidebarStatusView(frame: NSMakeRect(0, 0, 200, 52))

    func showToast(_ text: String?, dismiss: @escaping () -> Void) {
        guard toast?.text != text else { return }
        let old = toast
        toast = text.map { SettingsToastView($0, dismiss: dismiss) }
        if let toast {
            addSubview(toast)
            placeToast()
            if SettingsMotion.enabled, window?.occlusionState.contains(.visible) == true, let layer = toast.layer {
                layer.animateAlpha(from: 0, to: 1, duration: SettingsMotion.duration)
                layer.animatePosition(from: NSMakePoint(0, 14), to: .zero, duration: 0.26, additive: true)
            }
        }
        SettingsMotion.replace(old, with: nil, animated: true)
        needsLayout = true
    }

    private func placeToast() {
        guard let toast else { return }
        let size = toast.fit(min(560, content.frame.width - 40))
        toast.frame = NSMakeRect(floor(content.frame.midX - size.width / 2), frame.height - size.height - 18, size.width, size.height)
    }
    private(set) var hosted: NSView?
    private var hostedBelowRows = false
    private let selection = SidebarSelectionView(frame: .zero)

    func updateSelection(animated: Bool) {
        guard let document = sidebar.documentView else { return }
        if selection.superview !== document {
            document.addSubview(selection)
        }
        selection.frame = document.bounds
        selection.update(sidebar, animated: animated)
    }

    func sidebarIcon(_ section: Section) -> NSRect? {
        var found: NSRect?
        sidebar.enumerateVisibleViews(with: { view in
            if let row = view as? SidebarRowView, let rect = row.iconRect(for: section) {
                found = convert(rect, from: row)
            }
        })
        return found
    }

    func capturePage() -> NSView? {
        guard SettingsMotion.enabled, let window = window as? Window, window.isVisible, window.occlusionState.contains(.visible), let image = window.windowImageShot() else { return nil }
        let scale = CGFloat(image.width) / max(1, bounds.width)
        let area = content.frame
        guard let piece = image.cropping(to: CGRect(x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale)) else { return nil }
        let view = SettingsPageGhost(frame: area)
        view.layer?.contents = piece
        addSubview(view, positioned: .above, relativeTo: hosted ?? content)
        return view
    }

    func captureArea(below edge: CGFloat) -> NSView? {
        guard SettingsMotion.enabled, let window = window as? Window, window.isVisible, window.occlusionState.contains(.visible), let image = window.windowImageShot() else { return nil }
        let scale = CGFloat(image.width) / max(1, bounds.width)
        let top = max(content.frame.minY, edge)
        let area = NSMakeRect(content.frame.minX, top, content.frame.width, content.frame.maxY - top)
        guard area.height > 1, let piece = image.cropping(to: CGRect(x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale)) else { return nil }
        let view = SettingsPageGhost(frame: area)
        view.layer?.contents = piece
        addSubview(view, positioned: .above, relativeTo: hosted ?? content)
        return view
    }

    func animateTurn(replacing ghost: NSView?, forward: Bool, after row: Int, shift: CGFloat, rise: Bool) {
        let travel: CGFloat = forward ? 1 : -1
        let axis = rise ? "transform.translation.y" : "transform.translation.x"
        if let ghost, let layer = ghost.layer {
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak ghost] in
                ghost?.removeFromSuperview()
            }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = rise ? 0.14 : 0.1
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let leave = CABasicAnimation(keyPath: axis)
            leave.fromValue = 0
            leave.toValue = (rise ? -12 : -22) * travel
            leave.duration = fade.duration
            leave.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer.opacity = 0
            layer.add(fade, forKey: "fade")
            layer.add(leave, forKey: "leave")
            CATransaction.commit()
        }
        guard !content.isHidden, SettingsMotion.enabled else { return }
        var order = 0
        content.enumerateVisibleViews(with: { view in
            guard let layer = view.layer, let index = (view as? TableRowView)?.item?.index else { return }
            if abs(shift) > 0.5 {
                let glide = CASpringAnimation(keyPath: "transform.translation.y")
                glide.fromValue = shift
                glide.toValue = 0
                glide.mass = 1
                glide.stiffness = 300
                glide.damping = 32
                glide.duration = glide.settlingDuration
                layer.add(glide, forKey: "turnGlide")
            }
            guard index > row else { return }
            let start = layer.settingsBegin((rise ? 0.1 : 0.065) + Double(min(order, 10)) * (rise ? 0.03 : 0.012))
            order += 1
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = rise ? 0.26 : 0.2
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fade.beginTime = start
            fade.fillMode = .backwards
            let slide = CASpringAnimation(keyPath: axis)
            slide.fromValue = (rise ? 20 : 22) * travel
            slide.toValue = 0
            slide.mass = 1
            slide.stiffness = rise ? 300 : 400
            slide.damping = rise ? 28 : 34
            slide.duration = slide.settlingDuration
            slide.beginTime = start
            slide.fillMode = .backwards
            layer.add(fade, forKey: "turnFade")
            layer.add(slide, forKey: rise ? "turnRise" : "turnSlide")
        })
    }

    func animatePage(replacing ghost: NSView?, forward: Bool) {
        let travel: CGFloat = forward ? 1 : -1
        if let ghost, let layer = ghost.layer {
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak ghost] in
                ghost?.removeFromSuperview()
            }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.09
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let leave = CABasicAnimation(keyPath: "transform.translation.y")
            leave.fromValue = 0
            leave.toValue = -12 * travel
            leave.duration = 0.09
            leave.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer.opacity = 0
            layer.add(fade, forKey: "fade")
            layer.add(leave, forKey: "leave")
            CATransaction.commit()
        }
        guard !content.isHidden else { return }
        SettingsCascade.run(content, from: 14 * travel)
    }

    func setHosted(_ view: NSView?, belowRows: Bool = false) {
        if view !== hosted {
            hosted?.removeFromSuperview()
            hosted = view
            if let view, let toast {
                addSubview(view, positioned: .below, relativeTo: toast)
            } else if let view {
                addSubview(view)
            }
            SettingsMotion.appear(view)
        }
        hostedBelowRows = belowRows
        content.isHidden = view != nil && !belowRows
        needsLayout = true
    }

    static let sidebarWidth: CGFloat = 220

    private var lift = SettingsLift()
    private var liftLink: CADisplayLink?
    private var liftStamp: CFTimeInterval = 0
    private var liftOrigin: SettingsTitleSource?

    func resetTopBar() {
        liftLink?.invalidate()
        liftLink = nil
        lift = SettingsLift()
        liftOrigin = nil
        placeTopBar()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, liftLink != nil {
            liftLink?.invalidate()
            liftLink = nil
            lift.snap()
            placeTopBar()
        }
    }

    private var liftGliding: Bool {
        return content.clipView.isAnimateScrolling && window?.isVisible == true && window?.occlusionState.contains(.visible) == true
    }

    private var liftOffset: CGFloat {
        return (liftGliding ? content.clipView.layer?.presentation()?.bounds.minY : nil) ?? content.documentOffset.y
    }

    func updateTopBar() {
        if liftGliding {
            startLift()
        } else if lift.aim(offset: content.documentOffset.y, covered: hosted != nil && content.isHidden) {
            if window?.occlusionState.contains(.visible) == true {
                startLift()
            } else {
                lift.snap()
            }
        }
        placeTopBar()
    }

    private func startLift() {
        guard liftLink == nil else { return }
        let link = displayLink(target: self, selector: #selector(liftTick(_:)))
        link.add(to: .main, forMode: .common)
        liftLink = link
        liftStamp = 0
    }

    @objc private func liftTick(_ link: CADisplayLink) {
        lift.step(liftStamp == 0 ? link.targetTimestamp - link.timestamp : link.targetTimestamp - liftStamp)
        liftStamp = link.targetTimestamp
        if window == nil {
            lift.snap()
        } else {
            _ = lift.aim(offset: liftOffset, covered: hosted != nil && content.isHidden)
        }
        if lift.settled, window == nil || !liftGliding {
            link.invalidate()
            liftLink = nil
        }
        placeTopBar()
    }

    private func placeTopBar() {
        let item = content.count > 0 ? content.item(at: 0) as? SettingsHeaderItem : nil
        let view = item?.view as? SettingsHeaderView
        let offset = liftOffset
        if let item {
            topBar.set(item.title.attributedString.string, icon: item.icon)
        }
        if let view, view.window != nil {
            liftOrigin = SettingsTitleSource(icon: view.iconRect.map { topBar.convert($0, from: view) }, title: topBar.convert(view.titleRect, from: view)).shifted(offset)
        } else if item == nil {
            liftOrigin = nil
        }
        let source = SettingsMotion.enabled ? liftOrigin?.shifted(-offset) : nil
        topBar.place(lift.value, from: source)
        view?.lift(source != nil && lift.value > 0)
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        glass.material = .sidebar
        glass.blendingMode = .behindWindow
        glass.state = .followsWindowActiveState
        addSubview(glass)
        addSubview(shade)
        addSubview(sidebar)
        addSubview(status)
        addSubview(divider)
        addSubview(content)
        addSubview(topBar)
        let listener = TableScrollListener(dispatchWhenVisibleRangeUpdated: false) { [weak self] _ in
            self?.updateTopBar()
        }
        scrolling = listener
        content.addScroll(listener: listener)
        topBar.tapped = { [weak self] in
            self?.content.scroll(to: .up(true))
        }
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func updateColors() {
        sidebar.getBackgroundColor = { .clear }
        glass.appearance = NSAppearance(named: presentation.colors.isDark ? .darkAqua : .aqua)
        shade.backgroundColor = SettingsTheme.monochrome ? (presentation.colors.isDark ? NSColor.black.withAlphaComponent(0.45) : NSColor.white.withAlphaComponent(0.35)) : .clear
        topBar.refresh()
        content.getBackgroundColor = { presentation.colors.listBackground }
        divider.backgroundColor = presentation.colors.border
        sidebar.updateLocalizationAndTheme(theme: presentation)
        content.updateLocalizationAndTheme(theme: presentation)
    }

    override func layout() {
        super.layout()
        defer { SettingsTheme.mirrorSubviews(in: self) }
        let titlebar: CGFloat = 38
        status.frame = NSMakeRect(10, frame.height - 52 - 10, SettingsRootView.sidebarWidth - 20, 52)
        sidebar.frame = NSMakeRect(0, titlebar, SettingsRootView.sidebarWidth, status.frame.minY - 8 - titlebar)
        glass.frame = NSMakeRect(0, 0, SettingsRootView.sidebarWidth, frame.height)
        shade.frame = glass.frame
        divider.frame = NSMakeRect(SettingsRootView.sidebarWidth, 0, .borderSize, frame.height)
        let width = frame.width - SettingsRootView.sidebarWidth - .borderSize
        topBar.frame = NSMakeRect(SettingsRootView.sidebarWidth + .borderSize, 0, width, SettingsTopBar.height)
        content.frame = NSMakeRect(SettingsRootView.sidebarWidth + .borderSize, 0, frame.width - SettingsRootView.sidebarWidth - .borderSize, frame.height)
        if let hosted {
            if hostedBelowRows {
                let top = min(content.listHeight, content.frame.height - 120) + 12
                hosted.frame = NSMakeRect(content.frame.minX + SettingsTheme.inset(content.frame.width), top, content.frame.width - SettingsTheme.inset(content.frame.width) * 2, content.frame.height - top - 20)
            } else {
                hosted.frame = content.frame
            }
        }
        placeToast()
    }
}

private struct SettingsMoments: Equatable {
    var fullAccess: Bool
    var lockdown: Bool
    var paired: Bool
}

private struct SettingsEffects {
    var moments: SettingsMoments?
    var linked: Date?
}

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private static var shared: SettingsWindow?

    static func show(_ section: Section? = nil, focus: String? = nil, from source: NSRect? = nil) {
        SettingsTheme.apply()
        let settings = shared ?? SettingsWindow(controller: HarnessController.shared)
        shared = settings
        settings.scaleChanged()
        if let section {
            settings.open(section, focus: focus)
        }
        if settings.window.isMiniaturized {
            settings.window.deminiaturize(nil)
        }
        SettingsWindowMorph.open(settings.window, from: source, show: {
            settings.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }, done: {
            settings.presentOnboarding(DictationOnboardingState.shared.shown)
            settings.celebrateIfReady()
        })
    }

    static func screensChanged() {
        if let shared, shared.window.isVisible {
            shared.scaleChanged()
        } else {
            SettingsTheme.updateScale(NSScreen.main?.backingScaleFactor)
        }
    }

    static func present() -> Window {
        if shared?.window.isVisible != true || shared?.window.isMiniaturized == true {
            show()
        }
        return shared!.window
    }

    static func route(_ value: String) {
        let controller = HarnessController.shared
        if value == "desktop" {
            controller.computerTab = .desktop
        }
        show(Section(rawValue: value) ?? (value == "desktop" ? .computer : nil))
    }

    let window: Window
    private let root: SettingsRootView
    private let controller: HarnessController
    private var section: Section = .overview
    private var entries: [SettingsEntry] = []
    private var sidebarEntries: [SettingsEntry] = []
    private let memory = MemoryPageState()
    private let telegramPage = TelegramPageState()
    private lazy var telegramActivity = TelegramActivityFeed(urls: (controller.harness?.paths ?? HarnessPaths()).telegramActivityLogs)
    private let model = ModelPageState()
    private let dictation = DictationPageState()
    private let home = HomePageState()
    private let plugins = PluginsPageState()
    private let computer = ComputerPageState()
    private var computerHost: ComputerTab?
    private var activityView: SettingsLogView?
    private var activityObserver: AnyCancellable?
    private var poller: Timer?
    private var ticker: Timer?
    private var observers: Set<AnyCancellable> = []
    private var reloadScheduled = false
    private var onboarding: NSWindow?
    private var tracking = 0
    private var appearance: NSKeyValueObservation?
    private var history: [Section] = []
    private var keys: Any?
    private var query = ""
    private var dictationBadge = 0
    private var effects = SettingsEffects()
    private var stagedEffects = SettingsEffects()
    private var stagedTake = 0
    private var lab: SetupRehearsal?
    private var switched: CFTimeInterval = 0

    private var rehearsal: SetupRehearsal {
        if let lab {
            return lab
        }
        let made = SetupRehearsal()
        made.changed = { [weak self] in
            guard let self, self.section == .setupLab else { return }
            self.reload()
        }
        lab = made
        return made
    }

    private var staged: HarnessController {
        return section == .setupLab ? rehearsal.controller : controller
    }

    private init(controller: HarnessController) {
        self.controller = controller
        SettingsGrainRenderer.warm()
        SettingsDustRenderer.warm()
        let rect = NSMakeRect(0, 0, 980, 680)
        window = Window(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.title = "Dictator" //TODOLANG
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = NSMakeSize(880, 600)
        window.isReleasedWhenClosed = false
        root = SettingsRootView(frame: rect)
        window.contentView = root
        super.init()
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Teleharness.main") //TODOLANG
        root.layoutSubtreeIfNeeded()
        root.topBar.set(section.title, icon: SettingsTheme.icon(section.symbol, section.nsColor))
        root.setHosted(HostedPages.view(section))
        let changes: [AnyPublisher<Void, Never>] = [
            DictationSettingsStore.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            DictationController.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            dictation.shortcut.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            dictation.cancel.objectWillChange.map { _ in () }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(changes).sink { [weak self] in
            guard let self else { return }
            if self.section == .dictation {
                self.scheduleReload()
            } else {
                DispatchQueue.main.async { [weak self] in
                    if let self, DictationSettingsStore.shared.badge != self.dictationBadge {
                        self.reload()
                    }
                }
            }
        }.store(in: &observers)
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window, !hasModals(self.window) else { return event }
            let held = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if held.isEmpty, event.keyCode == 125 || event.keyCode == 126, self.query.isEmpty, !contextMenuOnScreen(), self.stepsSections(self.window.firstResponder) {
                self.step(event.keyCode == 125 ? 1 : -1)
                return nil
            }
            guard held == .command else { return event }
            switch event.charactersIgnoringModifiers {
            case "[":
                self.back()
            case "f":
                (self.root.sidebar.item(at: 0).view as? SidebarSearchView)?.focus()
            default:
                return event
            }
            return nil
        }
        DictationOnboardingState.shared.$shown.removeDuplicates().sink { [weak self] shown in
            DispatchQueue.main.async { self?.presentOnboarding(shown) }
        }.store(in: &observers)
        appearance = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.appearanceChanged() }
        }
        reload()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refresh(self.section)
        }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        reload()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        if window.occlusionState.contains(.visible) {
            reload()
        } else {
            updateTicker()
        }
    }

    func windowDidChangeBackingProperties(_ notification: Notification) {
        scaleChanged()
    }

    func scaleChanged() {
        guard SettingsTheme.updateScale(window.screen?.backingScaleFactor ?? window.backingScaleFactor) else { return }
        root.updateColors()
        root.topBar.set(section.title, icon: SettingsTheme.icon(section.symbol, section.nsColor))
        if computerHost == .activity {
            hostComputer(nil)
        }
        reload(rebuild: true)
    }

    private func appearanceChanged() {
        let name = presentation.colors.name
        SettingsTheme.apply()
        guard presentation.colors.name != name else { return }
        SettingsTheme.applyDockIcon()
        root.updateColors()
        root.topBar.set(section.title, icon: SettingsTheme.icon(section.symbol, section.nsColor))
        if computerHost == .activity {
            hostComputer(nil)
        }
        reload(rebuild: true)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard onboarding == nil, !hasModals(window), SettingsWindowMorph.close(window, to: StatusBar.shared.iconFrame) else {
            return true
        }
        window.close()
        return false
    }

    func windowWillClose(_ notification: Notification) {
        closeAllModals(window: window)
        root.resetTopBar()
        telegramActivity.end()
        SettingsDust.reset()
        appearance?.invalidate()
        appearance = nil
        if let keys {
            NSEvent.removeMonitor(keys)
        }
        keys = nil
        if section == .dictation {
            DictationSettingsStore.shared.disappear()
        }
        dictation.shortcut.stop()
        dictation.cancel.stop()
        ticker?.invalidate()
        ticker = nil
        lab?.pause()
        hostComputer(nil)
        poller?.invalidate()
        poller = nil
        SettingsWindow.shared = nil
    }

    private func scheduleReload() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.reloadScheduled = false
            self?.reload()
        }
    }

    private func presentOnboarding(_ shown: Bool) {
        if shown, onboarding == nil, window.isVisible, !SettingsWindowMorph.busy {
            let sheet = HostedPages.onboarding()
            onboarding = sheet
            window.beginSheet(sheet)
        } else if !shown, let sheet = onboarding {
            onboarding = nil
            window.endSheet(sheet)
        }
    }

    private func open(_ target: Section, focus: String?) {
        if let focus {
            controller.focusTarget = focus
            if target == .telegram {
                telegramPage.activity = focus == "telegram.activityLog"
                telegramPage.showAll = false
            }
            if let card = ["updates.agentAuto": UpdatesSettingsPage.agentCard(controller), "updates.appAuto": UpdatesSettingsPage.appCard(controller)][focus] {
                SettingsSections.set(card, true)
            }
        }
        let shown = (target == .activity ? Section.computer : target) == section
        select(target)
        if shown, focus != nil {
            reload()
        }
        if let focus {
            let overrides = ["memory.list": "tabs", "dictation.microphone": "device", "secrets.requests": "requestsCaption"]
            let id = overrides[focus] ?? String(focus.split(separator: ".").last ?? "")
            if entries.contains(where: { $0.stableId == AnyHashable(id) }) {
                root.content.scroll(to: .center(id: AnyHashable(id), innerId: nil, animated: true, focus: TableScrollFocus(focus: true), inset: 0))
            }
            controller.focusTarget = nil
        }
    }

    private func back() {
        select(history.popLast() ?? .overview, remember: false)
    }

    private func stepsSections(_ responder: NSResponder?) -> Bool {
        guard let view = responder as? NSView else { return responder === window }
        var current: NSView? = view
        while let item = current {
            if item is NSText || item is NSControl || String(describing: type(of: item)).contains("Hosting") {
                return false
            }
            current = item.superview
        }
        return true
    }

    private func step(_ offset: Int) {
        let order = Section.groups.flatMap(\.1)
        guard let index = order.firstIndex(of: section), order.indices.contains(index + offset) else { return }
        select(order[index + offset])
    }

    func select(_ target: Section, remember: Bool = true) {
        if target == .activity {
            controller.computerTab = .activity
        }
        let target = target == .activity ? Section.computer : target
        guard target != section else { return }
        if remember {
            history = Array((history + [section]).suffix(20))
        }
        SectionTiming.begin(target, from: section, journal: controller.harness?.journal)
        if section == .dictation {
            dictation.shortcut.stop()
            dictation.cancel.stop()
            DictationSettingsStore.shared.disappear()
        }
        if section == .setupLab {
            lab?.pause()
        }
        let order = Section.groups.flatMap(\.1)
        let forward = (order.firstIndex(of: target) ?? 0) >= (order.firstIndex(of: section) ?? 0)
        let now = CACurrentMediaTime()
        let rapid = now - switched < 0.25
        switched = now
        let ghost = rapid ? nil : root.capturePage()
        let source = rapid ? nil : root.sidebarIcon(target)
        section = target
        if target == .plugins, controller.pluginsTab == "forYou" {
            plugins.tab = .forYou
            controller.pluginsTab = nil
        }
        hostComputer(nil)
        root.resetTopBar()
        SettingsDust.reset()
        root.topBar.set(target.title, icon: SettingsTheme.icon(target.symbol, target.nsColor))
        root.setHosted(HostedPages.view(target))
        reload(scrollToTop: true)
        root.layoutSubtreeIfNeeded()
        if !rapid {
            root.animatePage(replacing: ghost, forward: forward)
        }
        if let source, !root.content.isHidden, root.content.count > 0, let header = root.content.viewNecessary(at: 0) as? SettingsHeaderView, let slot = header.iconRect {
            header.hold()
            if !SettingsIconFlight.run(in: root, image: SettingsTheme.icon(target.symbol, target.nsColor), from: source, to: root.convert(slot, from: header), landed: { [weak header] in header?.land(animated: true) }) {
                header.land(animated: false)
            }
        }
        root.displayIfNeeded()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.section == target else { return }
            self.refresh(target)
        }
    }

    private func refresh(_ section: Section) {
        switch section {
        case .overview:
            controller.refreshMemory()
            controller.refreshSecrets()
            home.detects = true
            reload()
        case .telegram, .mac:
            controller.reloadSettings()
        case .secrets:
            controller.refreshSecrets()
        case .plugins:
            PluginsSettingsPage.refresh(controller, plugins.tab)
        case .computer:
            controller.refreshComputer()
            controller.refreshStorage()
            controller.refreshAgentRelease()
        case .memory:
            controller.refreshMemory()
        case .updates:
            controller.refreshAgentRelease()
        case .model:
            controller.refreshAccounts()
            controller.loadModels()
            controller.refreshChatGPT()
        case .dictation:
            DictationSettingsStore.shared.appear()
        default:
            break
        }
    }

    private func reload(scrollToTop: Bool = false, rebuild: Bool = false) {
        tracking += 1
        let generation = tracking
        let stage = staged
        let (sidebar, page, message) = withObservationTracking {
            updateStatus()
            return (sidebarItems(), pageEntries(), stage.message)
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.tracking == generation else { return }
                self.reload()
            }
        }
        sidebarEntries = SettingsWindow.apply(sidebar, previous: rebuild ? [] : sidebarEntries, to: root.sidebar, scrollToTop: false, rebuild: rebuild)
        root.updateSelection(animated: !rebuild)
        present(page, scrollToTop: scrollToTop, rebuild: rebuild)
        playEffects()
        root.updateTopBar()
        hostComputer(section == .computer ? controller.computerTab : nil)
        watchTelegramActivity()
        root.showToast(message) { [weak stage] in
            if stage?.message == message {
                stage?.message = nil
            }
        }
        updateTicker()
    }

    private func watchTelegramActivity() {
        if section == .telegram, telegramPage.activity, window.isVisible {
            telegramActivity.visible = { [weak self] in
                guard let window = self?.window else { return false }
                return window.isVisible && window.occlusionState.contains(.visible) && !NSApp.isHidden
            }
            telegramActivity.begin()
        } else {
            telegramActivity.end()
        }
    }

    private func present(_ page: [SettingsEntry], scrollToTop: Bool, rebuild: Bool) {
        let turn = rebuild || scrollToTop ? nil : SettingsWindow.turn(entries, page)
        var ghost: NSView?
        var before: CGFloat?
        if let turn, let view = root.content.viewNecessary(at: turn.old) {
            let frame = view.convert(view.bounds, to: root)
            before = frame.minY
            ghost = root.captureArea(below: frame.maxY)
        }
        entries = SettingsWindow.apply(page, previous: rebuild ? [] : entries, to: root.content, scrollToTop: scrollToTop, rebuild: rebuild, quiet: turn != nil)
        if let turn {
            root.content.layoutSubtreeIfNeeded()
            var shift: CGFloat = 0
            if let before, let view = root.content.viewNecessary(at: turn.new) {
                shift = before - view.convert(view.bounds, to: root).minY
            }
            root.animateTurn(replacing: ghost, forward: turn.forward, after: turn.new, shift: shift, rise: turn.rise)
        }
    }

    private func playEffects() {
        let rehearsing = section == .setupLab
        let stage = staged
        if rehearsing, stagedTake != rehearsal.take {
            stagedTake = rehearsal.take
            stagedEffects = SettingsEffects()
        }
        var track = rehearsing ? stagedEffects : effects
        defer {
            if rehearsing {
                stagedEffects = track
            } else {
                effects = track
            }
        }
        let next = SettingsMoments(fullAccess: stage.telegram.fullAccess && stage.telegram.enabled, lockdown: stage.lockdown, paired: stage.paired)
        let previous = track.moments
        track.moments = next
        celebrateIfReady()
        guard let previous, window.occlusionState.contains(.visible) else {
            if previous != nil, next.paired, previous?.paired == false {
                track.linked = Date()
            }
            return
        }
        if next.paired, !previous.paired {
            track.linked = Date()
        }
        if next.fullAccess, !previous.fullAccess, section == .telegram {
            let colors = SettingsTheme.monochrome ? [presentation.colors.text, presentation.colors.grayText] : [SettingsColors.amber, SettingsColors.rose, SettingsColors.violet]
            SettingsCardEffect.sweep(root.content, rows: ["access", "fullAccess"], colors: colors)
        }
        if next.lockdown, !previous.lockdown, section == .overview || section == .computer {
            let table = root.content
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                SettingsCardEffect.clamp(table, rows: ["lockdown"], color: SettingsTheme.tint(SettingsColors.violet))
            }
        }
        if let linked = track.linked, section == .overview || rehearsing, window.isKeyWindow {
            track.linked = nil
            if Date().timeIntervalSince(linked) < 300 {
                HomeSettingsPage.celebrateLink(root.content)
            }
        }
    }

    private func celebrateIfReady() {
        let stage = staged
        guard section == .overview || section == .setupLab, window.isVisible, window.occlusionState.contains(.visible), !SettingsWindowMorph.busy, !stage.readyCelebrated, HomeSettingsPage.setupDone(stage), HomeSettingsPage.showsReady(stage), !HomeSettingsPage.finishing(stage) else { return }
        stage.readyCelebrated = true
        HomeSettingsPage.celebrateReady(root.content)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if (section == .setupLab ? stagedEffects : effects).linked != nil {
            playEffects()
        }
    }

    private func hostComputer(_ tab: ComputerTab?) {
        let offer = tab == .desktop && !controller.installedPlugins.contains(HarnessPlugins.desktopId)
        let tab = tab == .overview || offer ? nil : tab
        if tab != computerHost {
            if computerHost == .activity {
                controller.activityLog.end()
                activityObserver = nil
                activityView = nil
            }
            computerHost = tab
            switch tab {
            case .desktop:
                root.setHosted(HostedPages.desktop(controller), belowRows: true)
            case .activity:
                let view = SettingsLogView(ComputerSettingsPage.shown(controller.activityLog.text, computer), page: true)
                activityView = view
                controller.activityLog.begin()
                activityObserver = controller.activityLog.objectWillChange.sink { [weak self] _ in
                    DispatchQueue.main.async { self?.updateActivity() }
                }
                root.setHosted(view, belowRows: true)
            default:
                if section == .computer {
                    root.setHosted(nil)
                }
            }
        } else if tab != nil {
            root.needsLayout = true
        }
        updateActivity()
        updatePoller()
    }

    private func updateActivity() {
        activityView?.update(ComputerSettingsPage.shown(controller.activityLog.text, computer))
    }

    private func updatePoller() {
        let wanted = section == .computer && controller.computerTab == .overview && window.isVisible
        if wanted, poller == nil {
            poller = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.controller.refreshComputer()
                }
            }
        } else if !wanted, let poller {
            poller.invalidate()
            self.poller = nil
        }
    }

    private func updateTicker() {
        let wanted = ((section == .overview && home.ticks) || (section == .plugins && plugins.ticks) || (section == .dictation && dictation.ticks) || (section == .updates && controller.appUpdateLastCheck != nil)) && window.isVisible
        if wanted, ticker == nil {
            ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reload()
                }
            }
        } else if !wanted, let ticker {
            ticker.invalidate()
            self.ticker = nil
        }
    }

    private static func turn(_ old: [SettingsEntry], _ new: [SettingsEntry]) -> (old: Int, new: Int, forward: Bool, rise: Bool)? {
        for (index, entry) in new.enumerated() {
            guard let swap = entry.swap, let position = old.firstIndex(where: { $0.stableId == entry.stableId }), let before = old[position].swap else { continue }
            if let next = swap.base as? Int, let previous = before.base as? Int, previous != next {
                return (position, index, next > previous, false)
            }
            if let next = swap.base as? SettingsStage, let previous = before.base as? SettingsStage, previous != next {
                return (position, index, next.value > previous.value, true)
            }
        }
        return nil
    }

    private static func apply(_ next: [SettingsEntry], previous: [SettingsEntry], to table: TableView, scrollToTop: Bool, rebuild: Bool = false, quiet: Bool = false) -> [SettingsEntry] {
        let size = table.frame.size
        guard !scrollToTop, !rebuild, let (deleted, inserted, updated) = diff(previous, next) else {
            let offset = table.documentOffset
            SettingsExpandGlow.drop(table, overlay: true)
            table.removeAll()
            table.insert(items: next.map { $0.make(size) })
            table.scroll(to: .up(false), inset: scrollToTop ? NSEdgeInsets() : NSEdgeInsets(top: max(0, offset.y)))
            return next
        }
        if !deleted.isEmpty || !inserted.isEmpty || !updated.isEmpty {
            let motion = SettingsMotion.enabled && table.window?.occlusionState.contains(.visible) == true
            let structural = !deleted.isEmpty || !inserted.isEmpty
            let rows = motion && deleted.count + inserted.count <= 16 && !(structural && swapped(previous, next))
            if motion, !deleted.isEmpty, SettingsDust.claim(), !quiet, SettingsDust.dissolve(deleted.compactMap { table.viewNecessary(at: $0) }) != nil {
                for index in deleted where table.viewNecessary(at: index) != nil {
                    let item = table.item(at: index)
                    table.replace(item: SettingsSpacerItem(size, id: item.stableId, height: item.height), at: index, animated: false)
                }
            }
            let grow = rows ? SettingsExpandGlow.begin(table, previous: previous.map(\.stableId), next: next.map(\.stableId), deleted: deleted, inserted: inserted) : nil
            if !rows {
                SettingsExpandGlow.drop(table, overlay: structural)
            }
            let hold = anchor(table, kept: Set(next.map(\.stableId)))
            table.merge(with: TableUpdateTransition(deleted: deleted, inserted: inserted.map { ($0, next[$0].make(size)) }, updated: updated.map { ($0, next[$0].make(size)) }, animated: rows))
            grow?()
            if let hold {
                settle(table, hold, animated: rows)
            }
            if motion, !rows, !quiet, !inserted.isEmpty {
                table.layoutSubtreeIfNeeded()
                for index in inserted {
                    SettingsMotion.appear(table.viewNecessary(at: index))
                }
            }
        }
        return next
    }

    private static func anchor(_ table: TableView, kept: Set<AnyHashable>) -> (id: AnyHashable, top: CGFloat, offset: CGFloat)? {
        let offset = table.documentOffset.y
        let range = table.visibleRows()
        guard offset > 0, range.length > 0 else { return nil }
        for index in range.location ..< min(table.count, range.location + range.length) {
            let item = table.item(at: index)
            if kept.contains(item.stableId) {
                return (item.stableId, table.rectOf(item: item).minY, offset)
            }
        }
        return nil
    }

    private static func settle(_ table: TableView, _ hold: (id: AnyHashable, top: CGFloat, offset: CGFloat), animated: Bool) {
        table.layoutSubtreeIfNeeded()
        guard let item = table.item(stableId: hold.id) else { return }
        let top = table.rectOf(item: item).minY
        guard !animated || top == hold.top else { return }
        guard top != hold.top || table.documentOffset.y != hold.offset else { return }
        let wanted = min(max(0, hold.offset + top - hold.top), max(0, table.listHeight - table.frame.height))
        if abs(wanted - table.documentOffset.y) > 0.5 {
            table.clipView.scroll(to: NSMakePoint(0, wanted), animated: false)
        }
    }

    private static func swapped(_ old: [SettingsEntry], _ new: [SettingsEntry]) -> Bool {
        let keys = Dictionary(old.compactMap { entry in entry.swap.map { (entry.stableId, $0) } }, uniquingKeysWith: { first, _ in first })
        return new.contains { entry in
            guard let swap = entry.swap, let previous = keys[entry.stableId] else { return false }
            return swap != previous
        }
    }

    private static func diff(_ old: [SettingsEntry], _ new: [SettingsEntry]) -> ([Int], [Int], [Int])? {
        let oldIds = Set(old.map(\.stableId))
        let newIds = Set(new.map(\.stableId))
        guard oldIds.count == old.count, newIds.count == new.count else { return nil }
        let kept = old.map(\.stableId).filter { newIds.contains($0) }
        guard kept == new.map(\.stableId).filter({ oldIds.contains($0) }) else { return nil }
        let previous = Dictionary(uniqueKeysWithValues: old.map { ($0.stableId, $0.content) })
        let deleted = old.indices.filter { !newIds.contains(old[$0].stableId) }
        let inserted = new.indices.filter { !oldIds.contains(new[$0].stableId) }
        let updated = new.indices.filter { index in previous[new[index].stableId].map { $0 != new[index].content } ?? false }
        return (deleted, inserted, updated)
    }

    private func updateStatus() {
        let controller = staged
        let failed = controller.setup?.isFailed == true && !controller.isProvisioned
        let title = failed ? L10n.tr("homePage.setup.needs.attention") : HomeSettingsPage.signedOut(controller) && !controller.stopping ? L10n.tr("settingsWindow.needs.sign.in") : controller.phaseTitle //TODOLANG
        let subtitle = controller.telegramConnected ? L10n.tr("settingsWindow.telegram.connected") : controller.paired ? L10n.tr("settingsWindow.waiting.for.telegram.to.open") : L10n.tr("settingsWindow.telegram.not.connected") //TODOLANG
        var symbol: String?
        var label = ""
        var action = {}
        let busy = controller.stopping || controller.isBusy
        if controller.paired {
            if controller.stopping {
                symbol = "stop.fill"
                label = L10n.tr("settingsWindow.stop.now") //TODOLANG
                action = { [weak controller] in controller?.stop() }
            } else if controller.isRunning && controller.phase != .provisioning && controller.phase != .installingPlugin {
                symbol = "stop.fill"
                label = L10n.tr("settingsWindow.stop.the.agent") //TODOLANG
                action = { [weak controller] in controller?.stop() }
            } else if controller.canStart {
                symbol = "play.fill"
                label = L10n.tr("settingsWindow.start.the.agent") //TODOLANG
                action = { [weak controller] in controller?.start() }
            }
        }
        let color = HomeSettingsPage.statusColor(controller)
        let hint = controller.paired ? (controller.telegramConnected ? L10n.tr("settingsWindow.show.telegram") : L10n.tr("homePage.open.telegram")) : nil //TODOLANG
        let open = controller.paired ? { [weak controller] in controller?.showTelegram() } as (() -> Void) : nil
        root.status.update(color: color, title: title, subtitle: subtitle, symbol: symbol, busy: busy, ready: controller.phase == .ready && !controller.stopping, label: label, action: action, hint: hint, open: open, key: [title, subtitle, symbol ?? "", "\(busy)", color.hexString, presentation.colors.name].joined(separator: "|"))
    }

    private func sidebarItems() -> [SettingsEntry] {
        var entries = SettingsEntries()
        entries.add("search", 0, swap: query) { [weak self] in
            SidebarSearchItem($0, id: $1, text: { self?.query ?? "" }, change: { text in
                self?.query = text
                self?.reload()
            })
        }
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty {
            let results = SettingsSearch.results(for: search)
            if results.isEmpty {
                entries.add("noResults", search) { SidebarItem($0, id: $1, section: nil, title: L10n.tr("settingsWindow.no.settings.match", L10n.argument(search)), selected: false, badge: 0, select: {}) } //TODOLANG
            }
            for result in results {
                entries.add("result.\(result.id)", result.title) { [weak self] in
                    SidebarItem($0, id: $1, section: result.section, title: result.title, selected: false, badge: 0, select: { self?.open(result.section, focus: result.focus) })
                }
            }
            return entries.list
        }
        for (title, sections) in Section.groups {
            if let title {
                entries.add("group.\(title)", title) { SidebarItem($0, id: $1, section: nil, title: title, selected: false, badge: 0, select: {}) }
            }
            for item in sections {
                let selected = item == section
                let badge = badge(for: item)
                entries.add(item.rawValue, [selected ? 1 : 0, badge]) { [weak self] in
                    SidebarItem($0, id: $1, section: item, title: item.title, selected: selected, badge: badge, select: { self?.select(item) })
                }
            }
        }
        return entries.list
    }

    private func badge(for item: Section) -> Int {
        switch item {
        case .secrets: return controller.secretRequests.count
        case .updates: return UpdatesSettingsPage.badge(controller)
        case .overview: return controller.incidents.filter { $0.resolved == nil }.count
        case .dictation:
            dictationBadge = DictationSettingsStore.shared.badge
            return dictationBadge
        default: return 0
        }
    }

    private func pageEntries() -> [SettingsEntry] {
        var entries = SettingsEntries()
        entries.symbol = (section.symbol, section.nsColor)
        switch section {
        case .overview:
            HomeSettingsPage.build(&entries, controller, home, { [weak self] in self?.open($0, focus: $1) }, { [weak self] in self?.reload() })
        case .computer:
            ComputerSettingsPage.build(&entries, controller, computer, anchor: { [weak self] in self?.root.content }, { [weak self] in self?.reload() })
        case .plugins:
            PluginsSettingsPage.build(&entries, controller, plugins, { [weak self] in self?.select($0) }, { [weak self] in self?.reload() })
        case .telegram:
            TelegramSettingsPage.build(&entries, controller, telegramPage, telegramActivity) { [weak self] in self?.reload() }
        case .mac:
            MacSettingsPage.build(&entries, controller)
        case .secrets:
            SecretsSettingsPage.build(&entries, controller)
        case .memory:
            MemorySettingsPage.build(&entries, controller, memory) { [weak self] in self?.reload() }
        case .updates:
            UpdatesSettingsPage.build(&entries, controller, { [weak self] in self?.reload() })
        case .model:
            ModelSettingsPage.build(&entries, controller, model) { [weak self] in self?.reload() }
        case .dictation:
            DictationSettingsPage.build(&entries, controller, dictation) { [weak self] in self?.reload() }
        case .setupLab:
            SetupLabPage.build(&entries, rehearsal) { [weak self] in self?.reload() }
        default:
            break
        }
        if !entries.isEmpty, !hostsBelowRows {
            entries.gap("bottomInset", 28)
        }
        return entries.list
    }

    private var hostsBelowRows: Bool {
        guard section == .computer else { return false }
        switch controller.computerTab {
        case .overview: return false
        case .activity: return true
        case .desktop: return controller.installedPlugins.contains(HarnessPlugins.desktopId)
        }
    }
}

enum TelegramSettingsPage {
    static func botStatus(_ bot: TelegramBotStatus) -> String {
        guard bot.hasToken else { return L10n.tr("settingsWindow.add.a.bot.token.to.start") } //TODOLANG
        guard bot.enabled else { return L10n.tr("dictationPage.off") } //TODOLANG
        let name = bot.bot.map { "@\($0)" } ?? L10n.tr("settingsWindow.the.bot") //TODOLANG
        switch bot.state {
        case .off:
            return L10n.tr("dictationPage.off") //TODOLANG
        case .validating:
            return L10n.tr("pluginsPage.connecting") //TODOLANG
        case .polling:
            let connected = bot.busy ? L10n.tr("settingsWindow.connected.as.answering", L10n.argument(name)) : L10n.tr("settingsWindow.connected.as", L10n.argument(name)) //TODOLANG
            guard let conflict = bot.conflict else { return connected }
            return connected + " · " + L10n.tr("settingsWindow.bot.conflict.at", L10n.argument(conflict.formatted(date: .omitted, time: .shortened))) //TODOLANG
        case let .backoff(until):
            let at = until.formatted(date: .omitted, time: .standard)
            return L10n.tr("settingsWindow.reconnecting.at", L10n.argument(at), L10n.argument(bot.error ?? "")) //TODOLANG
        case let .failed(reason):
            return reason
        }
    }

    @MainActor
    static func remoteBot(_ entries: inout SettingsEntries, _ controller: HarnessController) {
        let bot = controller.telegramBot
        let status = botStatus(bot)
        let count = bot.hasToken ? 3 : 2
        entries.caption("botCaption", L10n.tr("section.remote.control.bot")) //TODOLANG
        entries.row("botSwitch", [bot.enabled, bot.hasToken, status] as [AnyHashable], icon: ("iphone.radiowaves.left.and.right", SettingsColors.accent), title: L10n.tr("settingsWindow.reach.dictator.from.your.phone"), subtitle: status, accessory: .toggle(bot.enabled, enabled: bot.hasToken, { value in //TODOLANG
            controller.setTelegramBotEnabled(value)
        }), position: .first)
        if bot.hasToken {
            let name = bot.bot.map { "@\($0) · " } ?? ""
            entries.row("botToken", name, title: L10n.tr("settingsWindow.bot.token"), subtitle: L10n.tr("settingsWindow.stored.in.your.keychain", L10n.argument(name)), accessory: .button(L10n.tr("modelPage.remove"), destructive: true, enabled: true, { //TODOLANG
                SettingsAlert.confirm(L10n.tr("settingsWindow.remove.the.bot.token"), L10n.tr("settingsWindow.the.bot.stops.and.forgets.who.it.is"), ok: L10n.tr("modelPage.remove"), destructive: true) { //TODOLANG
                    controller.removeTelegramBotToken()
                }
            }), position: .inner)
            ownerRow(&entries, controller, bot, position: .of(count - 1, in: count))
            botSetup(&entries, controller, bot)
        } else {
            let save = SettingsInputButton(title: L10n.tr("hUDLabView.save")) { values in //TODOLANG
                guard let token = values.first, !token.isEmpty else { return false }
                return controller.saveTelegramBotToken(token)
            }
            entries.row("botTokenInput", 0, title: "", accessory: .input([SettingsField(placeholder: L10n.tr("settingsWindow.bot.token.from.botfather"), secure: true)], [save]), position: .last) //TODOLANG
        }
        entries.note("botNote", L10n.tr("settingsWindow.create.a.bot.with.botfather.newbot.paste.its")) //TODOLANG
    }

    @MainActor
    static func botSetup(_ entries: inout SettingsEntries, _ controller: HarnessController, _ bot: TelegramBotStatus) {
        let name = bot.bot.map { "@\($0)" } ?? L10n.tr("settingsWindow.the.bot") //TODOLANG
        let done = SettingsAccessory.mark("checkmark.circle.fill", SettingsColors.mint)
        let botFather = SettingsInputButton(title: L10n.tr("telegramBotSetup.open.botfather"), submits: false) { _ in //TODOLANG
            controller.openTelegramLink("https://t.me/BotFather")
            return true
        }
        let botFatherApp = SettingsInputButton(title: L10n.tr("telegramBotSetup.open.botfather"), submits: false) { _ in //TODOLANG
            controller.openTelegramLink("https://t.me/BotFather?startapp")
            return true
        }
        let checkAgain = SettingsInputButton(title: L10n.tr("telegramBotSetup.check.again"), submits: false) { _ in //TODOLANG
            controller.refreshTelegramBotIdentity()
            return true
        }
        let inline = bot.inline == true
        let guest = bot.guest == true
        entries.caption("botSetupCaption", L10n.tr("telegramBotSetup.caption")) //TODOLANG
        entries.row("botGuest", [guest, name] as [AnyHashable], icon: ("person.crop.circle.badge.plus", guest ? SettingsColors.mint : SettingsColors.violet), title: L10n.tr("telegramBotSetup.guest"), subtitle: guest ? L10n.tr("telegramBotSetup.guest.on", L10n.argument(name)) : L10n.tr("telegramBotSetup.guest.off", L10n.argument(name)), accessory: guest ? done : .buttons([checkAgain, botFatherApp]), position: .first) //TODOLANG
        entries.row("botInline", [inline, name] as [AnyHashable], icon: ("at", inline ? SettingsColors.mint : SettingsColors.amber), title: L10n.tr("telegramBotSetup.inline"), subtitle: inline ? L10n.tr("telegramBotSetup.inline.on", L10n.argument(name)) : L10n.tr("telegramBotSetup.inline.off", L10n.argument(name)), accessory: inline ? done : .buttons([checkAgain, botFather]), position: .inner) //TODOLANG
        let feedback = bot.inlineFeedback
        entries.row("botInlineFeedback", [feedback, name] as [AnyHashable], icon: ("text.bubble.fill", feedback ? SettingsColors.mint : SettingsColors.amber), title: L10n.tr("telegramBotSetup.feedback"), subtitle: feedback ? L10n.tr("telegramBotSetup.feedback.on") : L10n.tr("telegramBotSetup.feedback.off", L10n.argument(name)), accessory: feedback ? done : .buttons([botFather]), position: .inner) //TODOLANG
        entries.row("botGroups", name, icon: ("person.3.fill", SettingsColors.accent), title: L10n.tr("telegramBotSetup.groups"), subtitle: L10n.tr("telegramBotSetup.groups.subtitle", L10n.argument(name)), accessory: .button(L10n.tr("telegramBotSetup.add.to.group"), destructive: false, enabled: bot.bot != nil, { //TODOLANG
            guard let username = bot.bot else { return }
            controller.openTelegramLink("https://t.me/\(username)?startgroup=true")
        }), position: .last)
    }

    static func copyToPasteboard(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    @MainActor
    static func ownerRow(_ entries: inout SettingsEntries, _ controller: HarnessController, _ bot: TelegramBotStatus, position: SettingsPosition) {
        if let owner = bot.owner {
            entries.row("botOwner", owner.title, title: L10n.tr("settingsWindow.paired.with", L10n.argument(owner.title)), subtitle: L10n.tr("settingsWindow.only.this.account.can.use.the.bot"), accessory: .button(L10n.tr("settingsWindow.unpair"), destructive: true, enabled: true, { //TODOLANG
                SettingsAlert.confirm(L10n.tr("settingsWindow.unpair.1132", L10n.argument(owner.name)), L10n.tr("settingsWindow.the.bot.stops.answering.this.account.until.you"), ok: L10n.tr("settingsWindow.unpair"), destructive: true) { //TODOLANG
                    controller.unpairTelegramBot()
                }
            }), position: position)
        } else if let code = bot.pairing {
            let name = bot.bot.map { "@\($0)" } ?? L10n.tr("settingsWindow.the.bot") //TODOLANG
            let until = code.expires.formatted(date: .omitted, time: .shortened)
            let wrong = code.failures > 0 ? L10n.tr("bot.pairing.wrongCodes", code.failures) : "" //TODOLANG
            var buttons = [SettingsInputButton(title: L10n.tr("computerPage.copy"), submits: false) { _ in //TODOLANG
                copyToPasteboard("/pair \(code.display)")
                return true
            }]
            if let username = bot.bot {
                buttons.append(SettingsInputButton(title: L10n.tr("settingsWindow.copy.link"), submits: false) { _ in //TODOLANG
                    copyToPasteboard("https://t.me/\(username)?start=\(code.value)")
                    return true
                })
            }
            buttons.append(SettingsInputButton(title: L10n.tr("hUDLabView.cancel"), submits: false) { _ in //TODOLANG
                controller.cancelTelegramBotPairing()
                return true
            })
            entries.row("botOwner", [code.value, code.failures] as [AnyHashable], title: L10n.tr("settingsWindow.send.pair.to", L10n.argument(code.display), L10n.argument(name)), subtitle: L10n.tr("settingsWindow.works.once.until.copy.link.opens.the.bot", L10n.argument(until), L10n.argument(wrong)), accessory: .buttons(buttons), position: position) //TODOLANG
        } else {
            let ready = bot.enabled && bot.state == .polling
            let hint = ready ? L10n.tr("settingsWindow.pair.the.telegram.account.that.may.use.the") : L10n.tr("settingsWindow.turn.the.bot.on.to.pair.your.account") //TODOLANG
            entries.row("botOwner", [ready, bot.pairingBurned] as [AnyHashable], title: L10n.tr("settingsWindow.not.paired"), subtitle: bot.pairingBurned ? L10n.tr("settingsWindow.pairing.burned") : hint, accessory: .button(L10n.tr("settingsWindow.pair"), destructive: false, enabled: ready, { //TODOLANG
                controller.beginTelegramBotPairing()
            }), position: position)
        }
    }

    static let titles: [String: (String, String)] = Dictionary(uniqueKeysWithValues: TelegramCatalog.tools.map { ($0.name, ($0.localizedTitle, $0.localizedSubtitle)) })
    static let rules = ["allow", "confirm", "deny"]
    static let ruleTitles = [L10n.tr("dictationOnboardingView.allow"), L10n.tr("memoryPage.ask"), L10n.tr("pluginsPage.never")] //TODOLANG

    @MainActor
    static func build(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: TelegramPageState, _ activity: TelegramActivityFeed, _ invalidate: @escaping () -> Void) {
        let telegram = controller.telegram
        entries.header("Telegram", L10n.tr("settingsWindow.what.the.agent.may.do.in.telegram.for")) //TODOLANG
        entries.tabs("tabs", [L10n.tr("section.permissions"), L10n.tr("settingsTips.activity.log")], selected: state.activity ? 1 : 0) { index in //TODOLANG
            state.activity = index == 1
            state.showAll = false
            invalidate()
        }
        if state.activity {
            TelegramActivityPage.build(&entries, agents: TelegramActivityPage.agents(controller), activity, state, invalidate)
            return
        }
        remoteBot(&entries, controller)
        entries.caption("accessCaption", L10n.tr("settingsWindow.agent.in.telegram")) //TODOLANG
        entries.row("access", telegram.enabled, icon: ("paperplane.fill", Section.telegram.nsColor), title: L10n.tr("section.let.the.agent.use.telegram"), subtitle: L10n.tr("settingsWindow.read.chats.send.messages.and.more.by.the"), accessory: .toggle(telegram.enabled, enabled: true, { value in //TODOLANG
            controller.changeTelegram { $0.enabled = value }
        }), position: .first)
        entries.row("fullAccess", [telegram.fullAccess, telegram.enabled], icon: ("lock.open.fill", SettingsColors.amber), title: L10n.tr("section.full.access"), subtitle: L10n.tr("settingsWindow.what.you.ask.for.runs.without.asking.sending"), accessory: .toggle(telegram.fullAccess, enabled: telegram.enabled, { value in //TODOLANG
            guard value else {
                controller.changeTelegram { $0.fullAccess = false }
                return
            }
            SettingsAlert.confirm(L10n.tr("settingsWindow.give.the.agent.full.access.to.telegram"), L10n.tr("settingsWindow.it.will.send.messages.and.files.forward.react"), ok: L10n.tr("settingsWindow.give.full.access")) { //TODOLANG
                controller.changeTelegram { $0.fullAccess = true }
            }
        }), position: .last)
        entries.note("accessNote", telegram.fullAccess ? L10n.tr("settingsWindow.the.agent.can.read.send.forward.react.pin") : L10n.tr("settingsWindow.telegram.enforces.the.rules.below.itself.secret.chats")) //TODOLANG

        entries.caption("actionsCaption", L10n.tr("settingsWindow.actions")) //TODOLANG
        let actions = telegram.fullAccess ? [] : TelegramCatalog.tools.map(\.name)
        let count = actions.count + 1
        for (index, action) in actions.enumerated() {
            let rule = telegram.actions[action] ?? "deny"
            entries.row("action.\(action)", rule, title: titles[action]?.0 ?? action, subtitle: titles[action]?.1, accessory: .choice(ruleTitles, selected: rules.firstIndex(of: rule) ?? 2, { choice in
                controller.changeTelegram { $0.actions[action] = rules[choice] }
            }), position: .of(index, in: count))
        }
        entries.row("maxMessages", telegram.maxMessages, title: L10n.tr("settingsWindow.messages.per.read"), subtitle: L10n.tr("settingsWindow.at.most", L10n.argument(telegram.maxMessages)), accessory: .stepper(telegram.maxMessages, 5 ... 100, step: 5, { value in //TODOLANG
            controller.changeTelegram { $0.maxMessages = value }
        }), position: .of(count - 1, in: count))

        entries.caption("blockedCaption", L10n.tr("settingsWindow.blocked.chats")) //TODOLANG
        let blocked = telegram.blockedChats
        for (index, chat) in blocked.enumerated() {
            entries.row("blocked.\(chat)", chat, title: chat, accessory: .button(L10n.tr("modelPage.remove"), destructive: true, enabled: true, { //TODOLANG
                SettingsDust.arm()
                controller.changeTelegram { try? $0.apply(["unblock", chat]) }
            }), position: .of(index, in: blocked.count + 1))
        }
        entries.row("blockInput", blocked.count, title: "", accessory: .input([SettingsField(placeholder: L10n.tr("settingsWindow.username.or.chat.id"))], [SettingsInputButton(title: L10n.tr("settingsWindow.block")) { values in //TODOLANG
            guard let chat = values.first, !chat.isEmpty else { return false }
            controller.changeTelegram { try? $0.apply(["block", chat]) }
            return true
        }]), position: .of(blocked.count, in: blocked.count + 1))
    }
}
