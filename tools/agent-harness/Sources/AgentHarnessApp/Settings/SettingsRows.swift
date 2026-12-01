import AppKit
import ColorPalette
import TGUIKit

extension NSImage {
    var raster: CGImage? {
        return cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: System.backingScale) as NSAffineTransform])
    }
}

enum SettingsTheme {
    static var isRTL: Bool {
        if let application = NSApp {
            return application.userInterfaceLayoutDirection == .rightToLeft
        }
        return NSParagraphStyle.defaultWritingDirection(forLanguage: L10n.bundle.preferredLocalizations.first) == .rightToLeft
    }

    static var textAlignment: NSTextAlignment { isRTL ? .right : .left }

    static func directional(_ rect: NSRect, in width: CGFloat) -> NSRect {
        return L10n.directional(rect, in: width, rtl: isRTL)
    }

    static func mirrorSubviews(in view: NSView) {
        guard isRTL else { return }
        for child in view.subviews {
            child.frame = directional(child.frame, in: view.bounds.width)
        }
    }

    static func apply() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let palette = monochrome ? (dark ? SettingsMono.dark : SettingsMono.light) : (dark ? nightAccentPalette : dayClassicPalette)
        guard presentation.colors.isDark != palette.isDark || presentation.colors.name != palette.name else { return }
        icons.removeAll()
        updateTheme(PresentationTheme(colors: palette, search: presentation.search, inputTheme: presentation.inputTheme))
    }

    static let monochrome = true

    @discardableResult
    static func updateScale(_ value: CGFloat?) -> Bool {
        guard let value, value >= 1, System.backingScale != value else { return false }
        System.updateScaleFactor(value)
        icons.removeAll()
        return true
    }

    static var onAccent: NSColor { presentation.colors.underSelectedColor }

    static var switchAppearance: SwitchViewAppearance {
        let colors = presentation.colors
        let on = monochrome ? (colors.isDark ? NSColor(0x9a9a9a) : NSColor(0x000000)) : colors.accent
        return SwitchViewAppearance(backgroundColor: colors.background, stateOnColor: on, stateOffColor: colors.grayForeground, disabledColor: colors.grayTransparent, borderColor: colors.border)
    }

    private static func tileColor(_ color: NSColor) -> NSColor {
        return monochrome ? presentation.colors.text.withAlphaComponent(0.1) : color
    }

    private static var tileInk: NSColor {
        return monochrome ? presentation.colors.text : .white
    }

    static func tint(_ color: NSColor) -> NSColor {
        guard monochrome else { return color }
        let saturation = color.usingColorSpace(.deviceRGB)?.saturationComponent ?? 1
        return saturation < 0.1 ? color : presentation.colors.text
    }

    static var disclosure: CGImage? {
        let color = presentation.colors.grayIcon
        return tile("disclosure|\(color.hexString)", nil, side: disclosureSize) { rect in
            let configuration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold).applying(.init(paletteColors: [color]))
            if let image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                let size = image.size
                image.draw(in: CGRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2, width: size.width, height: size.height))
            }
        }
    }

    static let disclosureSize: CGFloat = 14

    static func inset(_ width: CGFloat) -> CGFloat {
        return max(20, floor((width - contentWidth) / 2))
    }
    static let contentWidth: CGFloat = 720
    static let padding: CGFloat = 14
    static let iconSize: CGFloat = 26
    static let spacing: CGFloat = 12

    private static var icons: [String: CGImage] = [:]

    static func icon(_ symbol: String, _ color: NSColor, scale: CGFloat? = nil) -> CGImage? {
        return tile("\(symbol)|\(color.hexString)", tileColor(color), scale: scale) { rect in
            let configuration = NSImage.SymbolConfiguration(pointSize: rect.width / 2, weight: .semibold).applying(.init(hierarchicalColor: tileInk))
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                let size = image.size
                image.draw(in: CGRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2, width: size.width, height: size.height))
            }
        }
    }

    static func blank(_ color: NSColor) -> CGImage? {
        return tile("blank|\(color.hexString)", tileColor(color)) { _ in }
    }

    static func mark(_ symbol: String, _ color: NSColor) -> CGImage? {
        let ink = monochrome ? presentation.colors.text : color
        let filled = symbol.hasSuffix(".fill")
        let configuration = NSImage.SymbolConfiguration(pointSize: filled ? 15 : 12, weight: .semibold).applying(.init(paletteColors: filled ? [monochrome ? onAccent : .white, ink] : [ink]))
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)?.raster
    }

    static func glyph(_ text: String, _ color: NSColor) -> CGImage? {
        return tile("#\(text)|\(color.hexString)", tileColor(color)) { rect in
            let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold), .foregroundColor: tileInk])
            let size = string.size()
            string.draw(at: NSMakePoint((rect.width - size.width) / 2, (rect.height - size.height) / 2))
        }
    }

    static func brand(_ id: String, _ symbol: String, _ color: NSColor) -> CGImage? {
        guard let logo = BrandMarks.logo(for: id), let path = BrandMarks.path(for: id) else {
            return icon(symbol, color)
        }
        let dark = logo.luminance < 0.08
        let light = logo.luminance > 0.62
        let background = dark ? NSColor(white: 0.16, alpha: 1) : NSColor(red: logo.red, green: logo.green, blue: logo.blue, alpha: 1)
        return tile("brand|\(id)", tileColor(background)) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            let side = rect.width * 0.56
            let scale = side / 24
            var transform = CGAffineTransform(translationX: (rect.width - side) / 2, y: (rect.height + side) / 2).scaledBy(x: scale, y: -scale)
            guard let glyph = path.copy(using: &transform) else { return }
            ctx.addPath(glyph)
            ctx.setFillColor(monochrome ? tileInk.cgColor : light ? NSColor.black.withAlphaComponent(0.82).cgColor : NSColor.white.cgColor)
            ctx.fillPath()
        }
    }

    static func selectedIcon(_ symbol: String) -> CGImage? {
        return tile("selected|\(symbol)", onAccent.withAlphaComponent(monochrome ? 0.12 : 0.24)) { rect in
            let configuration = NSImage.SymbolConfiguration(pointSize: rect.width / 2, weight: .semibold).applying(.init(paletteColors: [onAccent]))
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                let size = image.size
                image.draw(in: CGRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2, width: size.width, height: size.height))
            }
        }
    }

    private static let appIconSource: CGImage? = {
        var rect = CGRect(x: 0, y: 0, width: 256, height: 256)
        return NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath).cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }()

    static func applyDockIcon() {
        apply()
        updateDockIcon()
    }

    static func updateDockIcon() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let image = monochrome && NSApp.activationPolicy() == .regular ? monochromeIcon(dark: dark) : nil
        NSApp.applicationIconImage = image.map { NSImage(cgImage: $0, size: NSSize(width: 128, height: 128)) }
    }

    private static var appIcons: [Bool: CGImage?] = [:]

    static var appIcon: CGImage? {
        guard monochrome else { return appIconSource }
        let dark = presentation.colors.isDark
        return monochromeIcon(dark: dark) ?? appIconSource
    }

    private static func monochromeIcon(dark: Bool) -> CGImage? {
        if let cached = appIcons[dark] {
            return cached
        }
        let image = renderMonochromeIcon(dark: dark)
        appIcons[dark] = image
        return image
    }

    private static func renderMonochromeIcon(dark: Bool) -> CGImage? {
        guard let url = Bundle.main.url(forResource: dark ? "AppIconMonoDark" : "AppIconMonoLight", withExtension: "png"), let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let side: CGFloat = 512
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let margin = side * 50 / 512
        context.interpolationQuality = .high
        context.setShadow(offset: CGSize(width: 0, height: -side / 128), blur: side / 64, color: NSColor.black.withAlphaComponent(0.28).cgColor)
        context.draw(image, in: CGRect(x: margin, y: margin, width: side - margin * 2, height: side - margin * 2))
        return context.makeImage()
    }

    private static func tile(_ key: String, _ color: NSColor?, side: CGFloat = iconSize, radius: CGFloat = 7, scale: CGFloat? = nil, draw: (CGRect) -> Void) -> CGImage? {
        let scale = scale ?? System.backingScale
        let key = "\(key)@\(scale)"
        if let cached = icons[key] {
            return cached
        }
        let pixels = Int(side * scale)
        guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        if let color {
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        draw(rect)
        NSGraphicsContext.restoreGraphicsState()
        let result = ctx.makeImage()
        icons[key] = result
        return result
    }
}

enum SettingsPosition: Equatable {
    case single
    case first
    case inner
    case last

    static func of(_ index: Int, in count: Int) -> SettingsPosition {
        if count == 1 { return .single }
        if index == 0 { return .first }
        return index == count - 1 ? .last : .inner
    }

    var roundsTop: Bool { self == .single || self == .first }
    var roundsBottom: Bool { self == .single || self == .last }
    var separator: Bool { self == .first || self == .inner }
}

final class SettingsHeaderItem: TableRowItem {
    static let iconSide: CGFloat = 28
    let title: TextViewLayout
    let subtitle: TextViewLayout
    let accessory: SettingsAccessory
    let icon: CGImage?
    private let id: AnyHashable

    init(_ size: NSSize, id: AnyHashable, title: String, subtitle: String, icon: CGImage? = nil, accessory: SettingsAccessory = .none) {
        self.id = id
        self.accessory = accessory
        self.icon = icon
        self.title = TextViewLayout(L10n.directionalText(.initialize(string: title, color: presentation.colors.text, font: .bold(22))), alignment: SettingsTheme.textAlignment)
        self.subtitle = TextViewLayout(L10n.directionalText(.initialize(string: subtitle, color: presentation.colors.grayText, font: .normal(13))), alignment: SettingsTheme.textAlignment)
        super.init(size)
    }

    override var stableId: AnyHashable { id }

    override func makeSize(_ width: CGFloat = CGFloat.greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let accessoryWidth = accessory.width
        title.measure(width: width - SettingsTheme.inset(width) * 2 - titleLeft - (accessoryWidth > 0 ? accessoryWidth + SettingsTheme.spacing : 0))
        subtitle.measure(width: width - SettingsTheme.inset(width) * 2)
        return result
    }

    var titleLeft: CGFloat {
        return icon == nil ? 0 : SettingsHeaderItem.iconSide + 10
    }

    override var height: CGFloat {
        return 28 + title.layoutSize.height + 4 + subtitle.layoutSize.height + 14
    }

    override func viewClass() -> AnyClass { SettingsHeaderView.self }
}

class SettingsPlainRowView: TableRowView {
    override func focusAnimation(_ innerId: AnyHashable?, text: String?) {
    }
}

final class SettingsHeaderView: SettingsPlainRowView {
    private let title = TextView()
    private let subtitle = TextView()
    private let iconLayer = CALayer()
    private let slot = SettingsAccessorySlot(glass: true)
    private var held = false
    private var lifted = false

    var iconRect: NSRect? {
        guard (item as? SettingsHeaderItem)?.icon != nil else { return nil }
        layoutSubtreeIfNeeded()
        return iconLayer.frame
    }

    var titleRect: NSRect {
        layoutSubtreeIfNeeded()
        return title.frame
    }

    func lift(_ lifted: Bool) {
        guard self.lifted != lifted else { return }
        self.lifted = lifted
        title.isHidden = lifted
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        iconLayer.isHidden = lifted || (item as? SettingsHeaderItem)?.icon == nil
        CATransaction.commit()
    }

    func hold() {
        held = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        iconLayer.opacity = 0
        CATransaction.commit()
    }

    func land(animated: Bool) {
        guard held else { return }
        held = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        iconLayer.opacity = 1
        CATransaction.commit()
        if animated {
            iconLayer.settingsPop(from: 1.1, stiffness: 420, damping: 17)
        }
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        layer?.addSublayer(iconLayer)
        title.userInteractionEnabled = false
        subtitle.userInteractionEnabled = false
        addSubview(title)
        addSubview(subtitle)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backdorColor: NSColor { presentation.colors.listBackground }

    override func set(item: TableRowItem, animated: Bool = false) {
        let reuse = self.item?.stableId == item.stableId
        if self.item !== item {
            lifted = false
            title.isHidden = false
        }
        super.set(item: item, animated: animated)
        guard let item = item as? SettingsHeaderItem else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        iconLayer.contents = item.icon
        iconLayer.isHidden = item.icon == nil || lifted
        CATransaction.commit()
        title.update(item.title)
        subtitle.update(item.subtitle)
        slot.update(item.accessory, in: self, reuse: reuse, animated: animated && reuse && window != nil)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        defer { SettingsTheme.mirrorSubviews(in: self); iconLayer.frame = SettingsTheme.directional(iconLayer.frame, in: bounds.width) }
        guard let item = item as? SettingsHeaderItem else { return }
        let side = SettingsHeaderItem.iconSide
        title.setFrameOrigin(NSMakePoint(SettingsTheme.inset(frame.width) + item.titleLeft, 28))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        iconLayer.frame = NSMakeRect(SettingsTheme.inset(frame.width), floor(title.frame.midY - side / 2), side, side)
        CATransaction.commit()
        subtitle.setFrameOrigin(NSMakePoint(SettingsTheme.inset(frame.width), title.frame.maxY + 4))
        if let accessoryView = slot.view {
            accessoryView.setFrameOrigin(NSMakePoint(frame.width - SettingsTheme.inset(frame.width) - accessoryView.frame.width, title.frame.midY - accessoryView.frame.height / 2))
        }
    }
}

final class SettingsTextItem: TableRowItem {
    enum Style {
        case caption
        case note
        case error
    }

    let text: TextViewLayout
    let style: Style
    private let id: AnyHashable

    init(_ size: NSSize, id: AnyHashable, text: String, style: Style) {
        self.id = id
        self.style = style
        let font: NSFont = style == .caption ? .medium(13) : .normal(12)
        let color: NSColor
        switch style {
        case .caption: color = presentation.colors.text
        case .note: color = presentation.colors.grayText
        case .error: color = presentation.colors.redUI
        }
        self.text = TextViewLayout(L10n.directionalText(.initialize(string: text, color: color, font: font)), alignment: SettingsTheme.textAlignment)
        super.init(size)
    }

    override var stableId: AnyHashable { id }

    override func makeSize(_ width: CGFloat = CGFloat.greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        text.measure(width: width - (SettingsTheme.inset(width) + 4) * 2)
        return result
    }

    override var height: CGFloat {
        return text.layoutSize.height + (style == .caption ? 22 : 12)
    }

    override func viewClass() -> AnyClass { SettingsTextView.self }
}

private final class SettingsTextView: SettingsPlainRowView {
    private let text = TextView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        text.userInteractionEnabled = false
        addSubview(text)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backdorColor: NSColor { presentation.colors.listBackground }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? SettingsTextItem else { return }
        text.update(item.text)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        defer { SettingsTheme.mirrorSubviews(in: self) }
        guard let item = item as? SettingsTextItem else { return }
        text.setFrameOrigin(NSMakePoint(SettingsTheme.inset(frame.width) + 4, item.style == .caption ? 16 : 6))
    }
}

final class SettingsSpacerItem: TableRowItem {
    private let id: AnyHashable
    private let fixed: CGFloat

    init(_ size: NSSize, id: AnyHashable, height: CGFloat) {
        self.id = id
        self.fixed = height
        super.init(size)
    }

    override var stableId: AnyHashable { id }

    override var height: CGFloat { fixed }

    override func viewClass() -> AnyClass { SettingsSpacerView.self }
}

private final class SettingsSpacerView: SettingsPlainRowView {
    override var backdorColor: NSColor { presentation.colors.listBackground }
}

enum SettingsAccessory {
    case none
    case toggle(Bool, enabled: Bool, (Bool) -> Void)
    case button(String, destructive: Bool, enabled: Bool, () -> Void)
    case choice([String], selected: Int, (Int) -> Void)
    case stepper(Int, ClosedRange<Int>, step: Int, (Int) -> Void)
    case mark(String, NSColor)
    case menu([String], selected: Int, (Int) -> Void)
    case buttons([SettingsInputButton])
    case slider(Double, enabled: Bool, (Double) -> Void)
    case recorder(caps: [String], button: String, enabled: Bool, () -> Void)
    case spinner
    case input([SettingsField], [SettingsInputButton])
    case primary(String, enabled: Bool, () -> Void)
    case featured(String, enabled: Bool, () -> Void)
    case text(String)
    case chevron
    case more([SettingsMenuAction])
    case actions(String, [SettingsMenuAction])
    case google(enabled: Bool, () -> Void)
    case meter(Double?, NSColor)
    case log(String)
    case group([SettingsAccessory])
    case progress(Double, NSColor)
    case chips([SettingsChip])
    case pace(String, Double?, Bool)

    var width: CGFloat {
        switch self {
        case .none, .input, .progress, .chips, .log: return 0
        case .meter: return SettingsMeterView.width
        case .toggle: return SwitchView.preferredSize.width
        case let .button(title, _, _, _): return SettingsButton.width(title)
        case let .primary(title, _, _): return SettingsButton.width(title)
        case let .featured(title, _, _): return SettingsButton.width(title)
        case let .choice(options, _, _): return SettingsChoiceView.width(options)
        case .stepper: return SettingsStepperView.width
        case .mark: return 20
        case let .menu(options, selected, _): return SettingsMenuButton.width(options[safeIndex: selected] ?? "")
        case .spinner: return 16
        case .slider: return 200
        case let .recorder(caps, button, _, _): return SettingsRecorderView.width(caps, button)
        case let .buttons(buttons): return buttons.map { SettingsButton.width($0.title) }.reduce(0, +) + CGFloat(max(0, buttons.count - 1)) * 8
        case let .text(text): return SettingsValueView.size(text).width
        case .chevron: return 8
        case .more: return 28
        case let .actions(title, _): return SettingsMenuButton.width(title)
        case .google: return SettingsGoogleButton.width
        case let .group(items): return items.map(\.width).reduce(0, +) + CGFloat(max(0, items.count - 1)) * 8
        case let .pace(text, _, _): return SettingsPaceView.width(text)
        }
    }

    var fullWidth: Bool {
        switch self {
        case .input, .progress, .chips, .log: return true
        default: return false
        }
    }

    var accessibilityText: String? {
        switch self {
        case let .text(text): return text
        case let .pace(text, _, _): return text
        case let .group(items): return items.lazy.compactMap(\.accessibilityText).first
        default: return nil
        }
    }

    var isOn: Bool? {
        switch self {
        case let .toggle(isOn, _, _): return isOn
        case let .group(items): return items.lazy.compactMap(\.isOn).first
        default: return nil
        }
    }
}

enum SettingsMotion {
    static let duration: Double = 0.2

    static var enabled: Bool {
        return !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func appear(_ view: NSView?, duration: Double = SettingsMotion.duration) {
        guard enabled, let view, view.window != nil, let layer = view.layer else { return }
        layer.animateAlpha(from: 0, to: 1, duration: duration)
    }

    static func replace(_ old: NSView?, with new: NSView?, animated: Bool) {
        guard animated, enabled else {
            old?.removeFromSuperview()
            return
        }
        appear(new)
        let morphs = old is SettingsButton && new is SettingsButton
        if morphs, let new, new.window != nil {
            new.layer?.settingsPop(from: 0.8, stiffness: 380, damping: 22)
        }
        guard let old, old.window != nil, let layer = old.layer else {
            old?.removeFromSuperview()
            return
        }
        retire(old)
        if morphs {
            let shrink = CABasicAnimation(keyPath: "transform")
            shrink.fromValue = CATransform3DIdentity
            shrink.toValue = layer.settingsScale(0.8)
            shrink.duration = duration
            shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer.add(shrink, forKey: "shrink")
        }
        old.alphaValue = 0
        layer.animateAlpha(from: 1, to: 0, duration: duration) { [weak old] _ in
            old?.removeFromSuperview()
        }
    }

    private static func retire(_ view: NSView) {
        (view as? Control)?.userInteractionEnabled = false
        for child in view.subviews {
            retire(child)
        }
    }

    static func recolor(_ view: View, _ color: NSColor, animated: Bool, duration: Double = 0.15) {
        guard view.backgroundColor != color else { return }
        guard animated, enabled, view.window != nil, let layer = view.layer else {
            view.backgroundColor = color
            return
        }
        let current = layer.presentation()?.backgroundColor ?? layer.backgroundColor
        let animation = CABasicAnimation(keyPath: "backgroundColor")
        animation.fromValue = (current?.alpha ?? 0) == 0 ? color.withAlphaComponent(0).cgColor : current
        animation.toValue = color.alphaComponent == 0 ? current?.copy(alpha: 0) : color.cgColor
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        view.backgroundColor = color
        layer.add(animation, forKey: "backgroundColor")
    }

    static func fade(_ view: NSView?, duration: Double = 0.15) {
        guard enabled, let view, view.window != nil, let layer = view.layer else { return }
        let transition = CATransition()
        transition.type = .fade
        transition.duration = duration
        transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(transition, forKey: "contentFade")
    }
}

protocol SettingsAccessoryUpdating: AnyObject {
    func update(_ accessory: SettingsAccessory, animated: Bool) -> Bool
}

final class SettingsAccessorySlot {
    private(set) var view: NSView?
    private var accessory = SettingsAccessory.none
    private var signature: AnyHashable?
    private var theme = ""
    private var unplaced = false
    private let glass: Bool

    init(glass: Bool = false) {
        self.glass = glass
    }

    func placement(_ transition: ContainedViewLayoutTransition) -> ContainedViewLayoutTransition {
        defer { unplaced = false }
        return unplaced ? .immediate : transition
    }

    static func refresh(_ view: NSView, _ accessory: SettingsAccessory, animated: Bool) -> Bool {
        if case let .toggle(isOn, enabled, _) = accessory, let view = view as? SwitchView {
            view.setIsOn(isOn, animated: view.isOn != isOn)
            view.isEnabled = enabled
            return true
        }
        return (view as? SettingsAccessoryUpdating)?.update(accessory, animated: animated && SettingsMotion.enabled) ?? false
    }

    func update(_ next: SettingsAccessory, in parent: NSView, reuse: Bool, animated: Bool) {
        accessory = next
        let palette = presentation.colors.name + presentation.colors.accent.hexString
        let reuse = reuse && palette == theme
        let nextSignature = next.signature
        if reuse, let view {
            if let nextSignature, nextSignature == signature {
                return
            }
            let size = view.frame.size
            if SettingsAccessorySlot.refresh(view, next, animated: animated) {
                signature = nextSignature
                unplaced = unplaced || view.frame.size != size
                return
            }
        }
        let old = view
        let new = SettingsRowView.makeAccessory(next, glass: glass, live: { [weak self] in self?.accessory })
        view = new
        signature = nextSignature
        theme = palette
        unplaced = true
        if let new {
            parent.addSubview(new)
        }
        SettingsMotion.replace(old, with: new, animated: animated && reuse)
    }
}

extension SettingsAccessory {
    var signature: AnyHashable? {
        switch self {
        case .none:
            return "none"
        case let .toggle(isOn, enabled, _):
            return ["toggle", isOn, enabled] as [AnyHashable]
        case let .button(title, destructive, enabled, _):
            return ["button", title, destructive, enabled] as [AnyHashable]
        case let .choice(options, selected, _):
            return ["choice", options, selected] as [AnyHashable]
        case let .stepper(value, range, step, _):
            return ["stepper", value, range.lowerBound, range.upperBound, step] as [AnyHashable]
        case let .mark(symbol, color):
            return ["mark", symbol, color] as [AnyHashable]
        case let .menu(options, selected, _):
            return ["menu", options, selected] as [AnyHashable]
        case let .buttons(buttons):
            return ["buttons", buttons.map(\.title), buttons.map(\.destructive)] as [AnyHashable]
        case .slider, .recorder, .input:
            return nil
        case .spinner:
            return "spinner"
        case let .primary(title, enabled, _):
            return ["primary", title, enabled] as [AnyHashable]
        case let .featured(title, enabled, _):
            return ["featured", title, enabled] as [AnyHashable]
        case let .text(text):
            return ["text", text] as [AnyHashable]
        case .chevron:
            return "chevron"
        case .more:
            return "more"
        case let .actions(title, _):
            return ["actions", title] as [AnyHashable]
        case let .google(enabled, _):
            return ["google", enabled] as [AnyHashable]
        case let .meter(value, color):
            return ["meter", value ?? -1, color] as [AnyHashable]
        case let .log(text):
            return ["log", text] as [AnyHashable]
        case let .group(items):
            let parts = items.compactMap(\.signature)
            return parts.count == items.count ? ["group", parts] as [AnyHashable] : nil
        case let .progress(fraction, color):
            return ["progress", fraction, color] as [AnyHashable]
        case let .chips(chips):
            return ["chips", chips.map { [$0.title, $0.symbol, $0.on, $0.help] as [AnyHashable] }] as [AnyHashable]
        case let .pace(text, fraction, running):
            return ["pace", text, fraction.map { $0.isFinite ? Int(min(1, max(0, $0)) * 100) : -1 } ?? -1, running] as [AnyHashable]
        }
    }
}

struct SettingsMenuAction {
    var title: String
    var enabled = true
    var destructive = false
    var action: () -> Void = {}

    static let separator = SettingsMenuAction(title: "")
}

struct SettingsChip {
    var title: String
    var symbol: String
    var on: Bool
    var help: String
    var toggle: () -> Void
}

struct SettingsField {
    var placeholder: String
    var secure = false
    var width: CGFloat?
    var text = ""
    var change: ((String) -> Void)?
}

struct SettingsInputButton {
    var title: String
    var destructive = false
    var submits = true
    var action: ([String]) -> Bool
}

final class SettingsTabsItem: TableRowItem {
    let titles: [String]
    let selected: Int
    let choose: (Int) -> Void
    private let id: AnyHashable

    init(_ size: NSSize, id: AnyHashable, titles: [String], selected: Int, choose: @escaping (Int) -> Void) {
        self.id = id
        self.titles = titles
        self.selected = selected
        self.choose = choose
        super.init(size)
    }

    override var stableId: AnyHashable { id }

    static let control: CGFloat = 30

    override var height: CGFloat { SettingsTabsItem.control + 16 }

    override func viewClass() -> AnyClass { SettingsTabsView.self }
}

private final class SettingsTabsView: SettingsPlainRowView {
    private let segment = GlassSegmentView(frame: NSMakeRect(0, 0, 100, SettingsTabsItem.control), height: SettingsTabsItem.control, font: .medium(.text))
    private var themed = ""

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        layer?.zPosition = 1
        addSubview(segment)
        segment.didSelect = { [weak self] index in
            guard let item = self?.item as? SettingsTabsItem else { return }
            let selected = SettingsTheme.isRTL ? item.titles.count - 1 - index : index
            guard selected != item.selected else { return }
            item.choose(selected)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backdorColor: NSColor { .clear }

    override func set(item: TableRowItem, animated: Bool = false) {
        let previous = self.item?.stableId
        super.set(item: item, animated: animated)
        guard let item = item as? SettingsTabsItem else { return }
        if themed != presentation.colors.name {
            themed = presentation.colors.name
            segment.appearance = NSAppearance(named: presentation.colors.isDark ? .darkAqua : .aqua)
            segment.updateLocalizationAndTheme(theme: presentation)
        }
        let titles = SettingsTheme.isRTL ? Array(item.titles.reversed()) : item.titles
        let selected = SettingsTheme.isRTL ? titles.count - 1 - item.selected : item.selected
        segment.set(titles: titles, selected: selected, animated: previous == item.stableId && segment.titles == titles)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(item.titles[safeIndex: item.selected])
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size = segment.contentSize
        segment.frame = SettingsTheme.directional(NSMakeRect(SettingsTheme.inset(frame.width), 4, size.width, size.height), in: bounds.width)
    }
}

final class SettingsSearchField: View {
    static let height: CGFloat = 30

    private let search = SearchView(frame: NSMakeRect(0, 0, 200, SettingsSearchField.height))
    private var glass: LiquidGlassView?
    private var change: ((String) -> Void)?
    private var themed: [AnyHashable] = []
    private var restoring = false
    private var reported = ""

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        addSubview(search)
        search.searchInteractions = SearchInteractions({ [weak self] state, _ in
            if state.state == .None {
                self?.report("")
            }
        }, { [weak self] state in
            self?.report(state.request ?? "")
        })
    }

    required init?(coder: NSCoder) { fatalError() }

    private func report(_ text: String) {
        guard !restoring, text != reported else { return }
        reported = text
        change?(text)
    }

    private func restore(_ text: String) {
        restoring = true
        reported = text
        let responder = window?.firstResponder
        if !text.isEmpty {
            search.change(state: .Focus, false)
            search.setString(text)
        } else if search.state == .None {
            search.setString("")
        } else {
            search.cancel(false)
        }
        if let window, let responder, window.firstResponder !== responder {
            window.makeFirstResponder(responder)
        }
        restoring = false
    }

    func focus() {
        search.change(state: .Focus, true)
        if window?.firstResponder !== search.input {
            _ = window?.makeFirstResponder(search.input)
        }
    }

    private static func symbol(_ name: String, _ colors: [NSColor], side: CGFloat) -> CGImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium).applying(.init(paletteColors: colors))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else {
            return nil
        }
        let scale = System.backingScale
        let pixels = Int((side * scale).rounded())
        guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.scaleBy(x: scale, y: scale)
        let size = image.size
        let origin = CGPoint(x: ((side - size.width) / 2 * scale).rounded() / scale, y: ((side - size.height) / 2 * scale).rounded() / scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: CGRect(origin: origin, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    func update(placeholder: String, text: String, fill: NSColor?, change: @escaping (String) -> Void) {
        self.change = change
        if window?.firstResponder !== search.input {
            if search.query.trimmingCharacters(in: .whitespacesAndNewlines) != text {
                restore(text)
            } else {
                reported = text
            }
        }
        let key: [AnyHashable] = [presentation.colors.name, placeholder, fill, System.backingScale]
        if themed != key, let icon = SettingsSearchField.symbol("magnifyingglass", [presentation.colors.grayIcon], side: 16), let clear = SettingsSearchField.symbol("xmark.circle.fill", [presentation.colors.background, presentation.colors.grayIcon], side: 15) {
            themed = key
            search.searchTheme = SearchTheme(fill ?? .clear, icon, clear, { placeholder }, presentation.colors.text, presentation.colors.grayText)
            let appearance: LiquidGlassAppearance = presentation.colors.isDark ? .forceDark : .forceLight
            if fill != nil {
                glass?.removeFromSuperview()
                glass = nil
            } else if let glass {
                glass.forceAppearance = appearance
            } else {
                layer?.masksToBounds = false
                let view = LiquidGlassView(frame: bounds, cornerRadius: 999, hasShadow: true, hasBorder: true, forceAppearance: appearance)
                addSubview(view, positioned: .below, relativeTo: search)
                glass = view
            }
        }
        search.setAccessibilityLabel(placeholder)
    }

    override func layout() {
        super.layout()
        glass?.frame = bounds
        search.frame = bounds
    }
}

final class SettingsSearchItem: TableRowItem {
    let placeholder: String
    let text: () -> String
    let accessory: SettingsAccessory
    let change: (String) -> Void
    private let id: AnyHashable

    init(_ size: NSSize, id: AnyHashable, placeholder: String, text: @escaping () -> String, accessory: SettingsAccessory = .none, change: @escaping (String) -> Void) {
        self.id = id
        self.placeholder = placeholder
        self.text = text
        self.accessory = accessory
        self.change = change
        super.init(size)
    }

    override var stableId: AnyHashable { id }

    override var height: CGFloat { SettingsSearchField.height + 12 }

    override func viewClass() -> AnyClass { SettingsSearchView.self }
}

private final class SettingsSearchView: SettingsPlainRowView {
    private let search = SettingsSearchField(frame: NSMakeRect(0, 0, 200, SettingsSearchField.height))
    private let slot = SettingsAccessorySlot(glass: true)

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        layer?.zPosition = 1
        addSubview(search)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backdorColor: NSColor { .clear }

    override func set(item: TableRowItem, animated: Bool = false) {
        let reuse = self.item?.stableId == item.stableId
        super.set(item: item, animated: animated)
        guard let item = item as? SettingsSearchItem else { return }
        search.update(placeholder: item.placeholder, text: item.text(), fill: nil, change: item.change)
        slot.update(item.accessory, in: self, reuse: reuse, animated: animated && reuse && window != nil)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        defer { SettingsTheme.mirrorSubviews(in: self) }
        var right = frame.width - SettingsTheme.inset(frame.width)
        if let accessoryView = slot.view {
            accessoryView.setFrameOrigin(NSMakePoint(right - accessoryView.frame.width, 2 + floor((SettingsSearchField.height - accessoryView.frame.height) / 2)))
            right = accessoryView.frame.minX - 10
        }
        search.frame = NSMakeRect(SettingsTheme.inset(frame.width), 2, max(120, right - SettingsTheme.inset(frame.width)), SettingsSearchField.height)
    }
}

enum SettingsRowStage: Hashable {
    case waiting
    case running
    case finished
}

final class SettingsRowItem: TableRowItem {
    let icon: CGImage?
    let title: TextViewLayout
    let subtitle: TextViewLayout?
    let accessory: SettingsAccessory
    let position: SettingsPosition
    let indented: Bool
    let level: Int
    let divider: Int
    let disclosure: Bool?
    let action: (() -> Void)?
    let tick: CGImage?
    let stage: SettingsRowStage?
    private let id: AnyHashable
    private(set) var chips: [CGRect] = []

    init(_ size: NSSize, id: AnyHashable, icon: CGImage? = nil, tick: CGImage? = nil, title: String, subtitle: String? = nil, titleLines: Int32 = 2, bold: Bool = false, accessory: SettingsAccessory = .none, position: SettingsPosition, indented: Bool = false, level: Int = 0, divider: Int? = nil, disclosure: Bool? = nil, stage: SettingsRowStage? = nil, action: (() -> Void)? = nil) {
        self.id = id
        self.icon = icon
        self.tick = tick
        self.stage = stage
        self.indented = indented
        self.level = level
        self.divider = divider ?? level
        self.disclosure = disclosure
        self.action = action
        self.title = TextViewLayout(L10n.directionalText(.initialize(string: title, color: stage == .waiting ? presentation.colors.grayText : presentation.colors.text, font: bold ? .medium(14) : stage == .running ? .medium(13) : .normal(13))), maximumNumberOfLines: titleLines, alignment: SettingsTheme.textAlignment)
        self.subtitle = subtitle.map { TextViewLayout(L10n.directionalText(.initialize(string: $0, color: presentation.colors.grayText, font: stage == nil ? .normal(11.5) : .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular))), alignment: SettingsTheme.textAlignment) }
        self.accessory = accessory
        self.position = position
        super.init(size)
    }

    override var stableId: AnyHashable { id }

    override var accessibilityLabel: String? {
        return action == nil ? nil : title.attributedString.string
    }

    override var accessibilityValue: String? {
        var parts: [String] = []
        if action != nil, let text = accessory.accessibilityText {
            parts.append(text)
        }
        if action != nil, let isOn = accessory.isOn {
            parts.append(isOn ? L10n.tr("settingsRows.on") : L10n.tr("dictationPage.off")) //TODOLANG
        }
        if let disclosure {
            parts.append(disclosure ? L10n.tr("settingsRows.expanded") : L10n.tr("settingsRows.collapsed")) //TODOLANG
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    override var accessibilityIncludesChildren: Bool {
        return action == nil
    }

    var trailing: CGFloat {
        return disclosure == nil ? 0 : SettingsTheme.disclosureSize + 10
    }

    var press: (() -> Void)? {
        if let action {
            return action
        }
        if case let .toggle(isOn, enabled, change) = accessory, enabled {
            return { change(!isOn) }
        }
        return nil
    }

    override var accessibilityHelp: String? {
        return action == nil ? nil : subtitle?.attributedString.string
    }

    override var accessibilityRole: NSAccessibility.Role? {
        return action == nil ? nil : .button
    }

    override func accessibilityPerformPress() -> Bool {
        guard let action else { return super.accessibilityPerformPress() }
        action()
        return true
    }

    private func leading(_ level: Int) -> CGFloat {
        return SettingsTheme.padding + CGFloat(level) * (SettingsTheme.iconSize + SettingsTheme.spacing)
    }

    private var column: CGFloat {
        return icon == nil && !indented ? 0 : SettingsTheme.iconSize + SettingsTheme.spacing
    }

    var iconLeft: CGFloat {
        return leading(level)
    }

    var textLeft: CGFloat {
        return leading(level) + column
    }

    var separatorLeft: CGFloat {
        return leading(divider) + column
    }

    var contentLeft: CGFloat {
        return indented ? textLeft : leading(level)
    }

    override func makeSize(_ width: CGFloat = CGFloat.greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let block = width - SettingsTheme.inset(width) * 2
        let accessoryWidth = accessory.width
        let available = block - textLeft - SettingsTheme.padding - trailing - (accessoryWidth > 0 ? accessoryWidth + SettingsTheme.spacing : 0)
        title.measure(width: max(40, available))
        subtitle?.measure(width: max(40, available))
        if case let .chips(items) = accessory {
            chips = SettingsChipsView.frames(items, width: block - contentLeft - SettingsTheme.padding)
        }
        return result
    }

    override var height: CGFloat {
        switch accessory {
        case .input: return 44
        case .progress: return 22
        case .log: return 256
        case .chips: return (chips.map(\.maxY).max() ?? 0) + 16
        default: break
        }
        let text = title.layoutSize.height + (subtitle.map { 2 + $0.layoutSize.height } ?? 0)
        return max(44, text + 20)
    }

    override func viewClass() -> AnyClass { SettingsRowView.self }
}

final class SettingsRowView: TableRowView {
    private let backdrop = View()
    private let block = View()
    private let separator = View()
    private let iconLayer = CALayer()
    private let title = TextView()
    private let subtitle = TextView()
    private let stream = SettingsStreamText(frame: .zero)
    private var stage: SettingsRowStage?
    private let slot = SettingsAccessorySlot()
    private let mask = CAShapeLayer()
    private var maskKey: [AnyHashable] = []
    private let chevron = CALayer()
    private var disclosed: Bool?
    private var ticked = false

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        addSubview(backdrop)
        addSubview(block)
        backdrop.layer?.mask = mask
        block.backgroundColor = .clear
        block.layer?.masksToBounds = false
        block.layer?.addSublayer(iconLayer)
        chevron.bounds = CGRect(x: 0, y: 0, width: SettingsTheme.disclosureSize, height: SettingsTheme.disclosureSize)
        chevron.isHidden = true
        block.layer?.addSublayer(chevron)
        title.userInteractionEnabled = false
        subtitle.userInteractionEnabled = false
        block.addSubview(title)
        block.addSubview(subtitle)
        stream.isHidden = true
        block.addSubview(stream)
        block.addSubview(separator)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backdorColor: NSColor { presentation.colors.listBackground }

    override func set(item: TableRowItem, animated: Bool = false) {
        let reuse = self.item?.stableId == item.stableId
        super.set(item: item, animated: animated)
        guard let item = item as? SettingsRowItem else { return }
        let animated = animated && reuse && window != nil && SettingsMotion.enabled
        if !reuse {
            lift(animated: false)
        }
        SettingsMotion.recolor(backdrop, presentation.colors.background, animated: false)
        disclose(item.disclosure, animated: animated)
        separator.backgroundColor = presentation.colors.border
        separator.isHidden = !item.position.separator
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        iconLayer.contents = item.icon
        iconLayer.isHidden = item.icon == nil
        iconLayer.opacity = item.stage == .waiting ? 0.5 : 1
        CATransaction.commit()
        if animated, item.tick != nil, !ticked {
            SettingsCheckDraw.play(iconLayer, blank: item.tick)
        }
        ticked = item.tick != nil
        if animated, stage != item.stage {
            SettingsMotion.fade(title, duration: 0.2)
        }
        stage = item.stage
        title.update(item.title)
        let streams = item.stage != nil
        let detail: NSView = streams ? stream : subtitle
        let appearing = animated && detail.isHidden && item.subtitle != nil
        if streams, let layout = item.subtitle {
            stream.update(layout, animated: animated && !stream.isHidden)
        } else {
            subtitle.update(item.subtitle)
        }
        subtitle.isHidden = item.subtitle == nil || streams
        stream.isHidden = item.subtitle == nil || !streams
        if appearing {
            SettingsMotion.appear(detail)
        }
        slot.update(item.accessory, in: block, reuse: reuse, animated: animated)
        if let isOn = item.accessory.isOn, let view = slot.view {
            let name = item.action == nil ? item.title.attributedString.string : isOn ? L10n.tr("pluginsPage.turn.off") : L10n.tr("settingsRows.turn.on") //TODOLANG
            ((view as? SwitchView) ?? view.subviews.lazy.compactMap { $0 as? SwitchView }.first)?.setAccessibilityLabel(name)
        }
        needsLayout = true
    }

    private var pressed = false
    private let tile = SettingsPressTile()
    private weak var quieted: SettingsRowView?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            lift(animated: false)
        }
    }

    private func sink(_ event: NSEvent) {
        pressed = true
        tile.lost = { [weak self] in
            self?.lift(animated: true)
        }
        tile.press(in: self, below: block, frame: backdrop.frame, content: block.layer, at: convert(event.locationInWindow, from: nil), ink: ink)
        calm(true, animated: true)
    }

    private func lift(animated: Bool, bloom: Bool = false) {
        pressed = false
        if animated {
            tile.release(bloom: bloom)
        } else {
            tile.reset()
        }
        calm(false, animated: animated)
    }

    private func calm(_ on: Bool, animated: Bool) {
        quiet(on, animated: animated)
        guard on else {
            quieted?.quiet(false, animated: animated)
            quieted = nil
            return
        }
        if quieted == nil, let item, let table = item.table, item.index > 0, let above = table.viewNecessary(at: item.index - 1) as? SettingsRowView {
            above.quiet(true, animated: animated)
            quieted = above
        }
    }

    private func quiet(_ on: Bool, animated: Bool) {
        let value: CGFloat = on ? 0 : 1
        guard separator.alphaValue != value else { return }
        guard animated, SettingsMotion.enabled, window != nil else {
            separator.alphaValue = value
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = on ? 0.1 : 0.22
            separator.animator().alphaValue = value
        }
    }

    private func disclose(_ open: Bool?, animated: Bool) {
        let previous = disclosed
        disclosed = open
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chevron.isHidden = open == nil
        chevron.contents = open == nil ? nil : SettingsTheme.disclosure
        let angle: CGFloat = open == true ? .pi : 0
        chevron.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        CATransaction.commit()
        if animated, let open, let previous, previous != open {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = open ? 0 : CGFloat.pi
            turn.toValue = angle
            turn.duration = SettingsMotion.duration
            turn.timingFunction = CAMediaTimingFunction(name: .easeOut)
            chevron.add(turn, forKey: "turn")
        } else {
            chevron.removeAnimation(forKey: "turn")
        }
    }

    private var ink: NSColor {
        return SettingsTheme.monochrome ? presentation.colors.text : presentation.colors.accent
    }

    override func focusAnimation(_ innerId: AnyHashable?, text: String?) {
        guard let host = layer else { return }
        let flash = CALayer()
        flash.frame = backdrop.frame
        flash.zPosition = 1
        flash.backgroundColor = presentation.colors.accent.withAlphaComponent(0.16).cgColor
        let shape = CAShapeLayer()
        shape.path = mask.path
        flash.mask = shape
        flash.opacity = 0
        host.addSublayer(flash)
        let pulse = CAKeyframeAnimation(keyPath: "opacity")
        pulse.values = [0, 1, 1, 0]
        pulse.keyTimes = [0, 0.2, 0.55, 1]
        pulse.duration = 1.1
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            flash.removeFromSuperlayer()
        }
        flash.add(pulse, forKey: "flash")
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        guard let item = item as? SettingsRowItem, item.press != nil else {
            if (slot.view as? SettingsInputView)?.press(event) != true {
                super.mouseDown(with: event)
            }
            return
        }
        sink(event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard pressed else {
            super.mouseDragged(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if !backdrop.frame.contains(point) {
            if tile.isDown {
                tile.release(bloom: false)
                calm(false, animated: true)
            }
        } else if tile.isDown {
            tile.track(point)
        } else {
            sink(event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let item = item as? SettingsRowItem, let press = item.press else {
            if pressed {
                lift(animated: true)
            }
            super.mouseUp(with: event)
            return
        }
        let inside = pressed && backdrop.frame.contains(convert(event.locationInWindow, from: nil))
        if inside, item.disclosure != nil, let table = item.table, let document = table.documentView {
            SettingsExpandGlow.arm(table, id: item.stableId, at: document.convert(event.locationInWindow, from: nil), ink: ink)
        }
        lift(animated: true, bloom: inside)
        if inside {
            press()
        }
    }

    static func makeAccessory(_ accessory: SettingsAccessory, glass: Bool = false, live: (() -> SettingsAccessory?)? = nil) -> NSView? {
        let live = live ?? { accessory }
        switch accessory {
        case .none:
            return nil
        case let .toggle(isOn, enabled, _):
            let view = SwitchView(frame: NSRect(origin: .zero, size: SwitchView.preferredSize))
            view.autoswitch = false
            view.presentation = SettingsTheme.switchAppearance
            view.setIsOn(isOn, animated: false)
            view.isEnabled = enabled
            view.stateChanged = { [weak view] in
                if let view, case let .toggle(_, _, change)? = live() {
                    change(!view.isOn)
                }
            }
            return view
        case let .button(title, destructive, enabled, _):
            return SettingsButton(title, destructive: destructive, glass: glass, enabled: enabled) {
                if case let .button(_, _, _, action)? = live() {
                    action()
                }
            }
        case let .choice(options, selected, _):
            return SettingsChoiceView(options, selected: selected) { index in
                if case let .choice(_, _, choose)? = live() {
                    choose(index)
                }
            }
        case let .stepper(value, range, step, _):
            return SettingsStepperView(value, range: range, step: step) { value in
                if case let .stepper(_, _, _, change)? = live() {
                    change(value)
                }
            }
        case let .mark(symbol, color):
            let view = ImageView(frame: NSMakeRect(0, 0, 20, 20))
            view.image = SettingsTheme.mark(symbol, color)
            return view
        case let .menu(options, selected, _):
            return SettingsMenuButton(options[safeIndex: selected] ?? "", glass: glass) { control in
                guard case let .menu(options, selected, choose)? = live() else { return }
                SettingsMenu.show(options.enumerated().map { index, option in SettingsMenuAction(title: option, action: { choose(index) }) }, selected: selected, from: control)
            }
        case let .buttons(buttons):
            let views = buttons.enumerated().map { index, button in
                SettingsButton(button.title, destructive: button.destructive, glass: glass, enabled: true) {
                    if case let .buttons(buttons)? = live() {
                        _ = buttons[safeIndex: index]?.action([])
                    }
                }
            }
            let width = views.map(\.frame.width).reduce(0, +) + CGFloat(max(0, views.count - 1)) * 8
            let container = View(frame: NSMakeRect(0, 0, width, views.first?.frame.height ?? 26))
            container.layer?.masksToBounds = false
            var x: CGFloat = 0
            for view in views {
                view.setFrameOrigin(NSMakePoint(x, 0))
                container.addSubview(view)
                x += view.frame.width + 8
            }
            return container
        case let .slider(value, enabled, change):
            return SettingsSliderView(value, enabled: enabled, change: change)
        case let .recorder(caps, button, enabled, toggle):
            return SettingsRecorderView(caps, button: button, enabled: enabled, toggle: toggle)
        case .spinner:
            return SettingsSpinnerView()
        case let .input(fields, buttons):
            return SettingsInputView(fields: fields, buttons: buttons)
        case let .primary(title, enabled, _):
            return SettingsButton(title, prominent: true, glass: glass, enabled: enabled) {
                if case let .primary(_, _, action)? = live() {
                    action()
                }
            }
        case let .featured(title, enabled, _):
            let button = SettingsButton(title, prominent: true, glass: glass, enabled: enabled) {
                if case let .featured(_, _, action)? = live() {
                    action()
                }
            }
            button.shine()
            return button
        case let .text(text):
            return SettingsValueView(text)
        case .chevron:
            let view = ImageView(frame: NSMakeRect(0, 0, 8, 12))
            let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [presentation.colors.grayIcon]))
            view.image = NSImage(systemSymbolName: SettingsTheme.isRTL ? "chevron.left" : "chevron.right", accessibilityDescription: nil)?.withSymbolConfiguration(configuration)?.raster
            view.contentGravity = .center
            return view
        case .more:
            return SettingsMoreButton(glass: glass) {
                if case let .more(actions)? = live() {
                    return actions
                }
                return []
            }
        case let .actions(title, _):
            return SettingsMenuButton(title, glass: glass) { control in
                if case let .actions(_, actions)? = live() {
                    SettingsMenu.show(actions, from: control)
                }
            }
        case let .google(enabled, _):
            return SettingsGoogleButton(enabled: enabled) {
                if case let .google(_, action)? = live() {
                    action()
                }
            }
        case let .group(items):
            return SettingsGroupView.make(items, glass: glass, live: live)
        case let .progress(fraction, color):
            return SettingsProgressView(fraction, color: color)
        case let .chips(chips):
            return SettingsChipsView(chips) { index in
                if case let .chips(chips)? = live() {
                    chips[safeIndex: index]?.toggle()
                }
            }
        case let .meter(value, color):
            return SettingsMeterView(value, color: color)
        case let .log(text):
            return SettingsLogView(text)
        case let .pace(text, fraction, running):
            return SettingsPaceView(text, fraction: fraction, running: running)
        }
    }

    override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        guard let item = item as? SettingsRowItem else { return }
        let rect = NSMakeRect(SettingsTheme.inset(size.width), 0, size.width - SettingsTheme.inset(size.width) * 2, size.height)
        transition.updateFrame(view: block, frame: rect)
        transition.updateFrame(view: backdrop, frame: rect)
        tile.resize(rect)
        let key: [AnyHashable] = [rect.width, rect.height, item.position.roundsTop, item.position.roundsBottom]
        if key != maskKey {
            let animated = transition.isAnimated && !maskKey.isEmpty
            maskKey = key
            mask.path = SettingsRowView.maskPath(CGRect(origin: .zero, size: rect.size), top: item.position.roundsTop, bottom: item.position.roundsBottom)
            if animated {
                mask.animatePath(duration: SettingsMotion.duration)
            }
        }
        defer {
            SettingsTheme.mirrorSubviews(in: block)
            iconLayer.frame = SettingsTheme.directional(iconLayer.frame, in: block.bounds.width)
            chevron.position.x = SettingsTheme.isRTL ? block.bounds.width - chevron.position.x : chevron.position.x
        }
        let height = rect.height
        CATransaction.begin()
        CATransaction.setDisableActions(!transition.isAnimated)
        iconLayer.frame = NSMakeRect(item.iconLeft, (height - SettingsTheme.iconSize) / 2, SettingsTheme.iconSize, SettingsTheme.iconSize)
        chevron.position = CGPoint(x: rect.width - SettingsTheme.padding - SettingsTheme.disclosureSize / 2, y: height / 2)
        CATransaction.commit()
        let textHeight = item.title.layoutSize.height + (item.subtitle.map { 2 + $0.layoutSize.height } ?? 0)
        let top = (height - textHeight) / 2
        transition.updateFrame(view: title, frame: NSRect(origin: NSMakePoint(item.textLeft, top), size: title.frame.size))
        transition.updateFrame(view: subtitle, frame: NSRect(origin: NSMakePoint(item.textLeft, top + item.title.layoutSize.height + 2), size: subtitle.frame.size))
        transition.updateFrame(view: stream, frame: NSRect(origin: NSMakePoint(item.textLeft, top + item.title.layoutSize.height + 2), size: stream.frame.size))
        transition.updateFrame(view: separator, frame: NSMakeRect(item.separatorLeft, height - .borderSize, rect.width - item.separatorLeft, .borderSize))
        if let accessoryView = slot.view {
            let transition = slot.placement(transition)
            if item.accessory.fullWidth {
                transition.updateFrame(view: accessoryView, frame: NSMakeRect(item.contentLeft, 0, rect.width - item.contentLeft - SettingsTheme.padding, height))
                (accessoryView as? SettingsChipsView)?.place(item.chips)
            } else {
                let size = accessoryView.frame.size
                transition.updateFrame(view: accessoryView, frame: NSRect(origin: NSMakePoint(rect.width - SettingsTheme.padding - item.trailing - size.width, (height - size.height) / 2), size: size))
            }
        }
    }

    private static func maskPath(_ rect: CGRect, top: Bool, bottom: Bool) -> CGPath {
        let radius: CGFloat = 10
        let path = CGMutablePath()
        let topRadius = top ? radius : 0
        let bottomRadius = bottom ? radius : 0
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.midX, y: rect.minY), radius: topRadius)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.midY), radius: topRadius)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.midX, y: rect.maxY), radius: bottomRadius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.midY), radius: bottomRadius)
        path.closeSubpath()
        return path
    }
}

final class SettingsGroupView: View, SettingsAccessoryUpdating {
    private var views: [NSView?] = []
    private var signatures: [AnyHashable?] = []
    private var widths: [CGFloat] = []
    private var glass = false
    private var live: () -> SettingsAccessory? = { nil }

    private static func child(_ item: SettingsAccessory, _ index: Int, glass: Bool, live: @escaping () -> SettingsAccessory?) -> NSView? {
        return SettingsRowView.makeAccessory(item, glass: glass, live: {
            if case let .group(items)? = live() {
                return items[safeIndex: index]
            }
            return nil
        })
    }

    static func make(_ items: [SettingsAccessory], glass: Bool, live: @escaping () -> SettingsAccessory?) -> SettingsGroupView {
        let view = SettingsGroupView(frame: .zero)
        view.build(items, glass: glass, live: live)
        return view
    }

    private func build(_ items: [SettingsAccessory], glass: Bool, live: @escaping () -> SettingsAccessory?) {
        self.glass = glass
        self.live = live
        layer?.masksToBounds = false
        widths = items.map(\.width)
        signatures = items.map(\.signature)
        for (index, item) in items.enumerated() {
            let view = SettingsGroupView.child(item, index, glass: glass, live: live)
            views.append(view)
            if let view {
                addSubview(view)
            }
        }
        arrange()
    }

    private func arrange() {
        defer { SettingsTheme.mirrorSubviews(in: self) }
        let shown = views.compactMap { $0 }
        let height = shown.map(\.frame.height).max() ?? 0
        setFrameSize(NSMakeSize(widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * 8, height))
        var x: CGFloat = 0
        for view in shown {
            view.setFrameOrigin(NSMakePoint(x, (height - view.frame.height) / 2))
            x += view.frame.width + 8
        }
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(_ accessory: SettingsAccessory, animated: Bool) -> Bool {
        guard case let .group(items) = accessory, items.count == views.count else { return false }
        for (index, item) in items.enumerated() {
            let signature = item.signature
            if let signature, signature == signatures[index] {
                continue
            }
            if let view = views[index], SettingsAccessorySlot.refresh(view, item, animated: animated) {
                signatures[index] = signature
                continue
            }
            guard animated else { return false }
            let old = views[index]
            let new = SettingsGroupView.child(item, index, glass: glass, live: live)
            views[index] = new
            signatures[index] = signature
            if let new {
                addSubview(new)
            }
            widths = items.map(\.width)
            arrange()
            if let old, let new {
                let shift = new.frame.maxX - old.frame.maxX
                old.setFrameOrigin(NSMakePoint(old.frame.minX + shift, old.frame.minY))
            }
            SettingsMotion.replace(old, with: new, animated: true)
        }
        let next = items.map(\.width)
        if next != widths {
            widths = next
            arrange()
        }
        return true
    }
}

final class SettingsButton: TextButton {
    private static var widths: [String: CGFloat] = [:]

    static func width(_ title: String) -> CGFloat {
        if let width = widths[title] {
            return width
        }
        let width = SettingsButton(title, destructive: false, enabled: true, action: {}).frame.width
        widths[title] = width
        return width
    }

    private var sheen: SettingsSheen?
    private var glass: SettingsPressGlass?
    private var pressing = false
    private var filled = false

    override func stateDidUpdate(_ state: ControlState) {
        super.stateDidUpdate(state)
        guard pressing else { return }
        if state == .Highlight, isEnabled {
            let glass = self.glass ?? SettingsPressGlass()
            self.glass = glass
            glass.press(self, radius: 13, accent: filled)
        } else {
            glass?.release()
        }
    }

    func shine() {
        guard sheen == nil, isEnabled else { return }
        let sheen = SettingsSheen(ink: SettingsTheme.onAccent)
        self.sheen = sheen
        sheen.attach(to: layer)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        sheen?.place(bounds, radius: bounds.height / 2, running: window != nil)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sheen?.place(bounds, radius: bounds.height / 2, running: window != nil)
    }

    init(_ title: String, destructive: Bool = false, prominent: Bool = false, glass: Bool = false, enabled: Bool, action: @escaping () -> Void) {
        let height: CGFloat = glass ? 30 : 26
        super.init(frame: NSMakeRect(0, 0, 60, height))
        set(text: title, for: .Normal)
        set(font: .medium(12.5), for: .Normal)
        set(color: prominent ? SettingsTheme.onAccent : destructive ? presentation.colors.redUI : presentation.colors.accent, for: .Normal)
        if glass {
            autohighlight = false
            scaleOnClick = true
            set(background: .clear, for: .Normal)
            setGlassEffect(tintColor: prominent ? presentation.colors.accent : nil, forceAppearance: presentation.colors.isDark ? .forceDark : .forceLight)
            layer?.masksToBounds = false
        } else {
            SettingsButton.style(self, prominent: prominent)
            scaleOnClick = false
            pressing = true
            filled = prominent
        }
        isEnabled = enabled
        alphaValue = enabled ? 1 : 0.5
        setAccessibilityLabel(title)
        set(handler: { _ in action() }, for: .Click)
        _ = sizeToFit(NSMakeSize(28, 0))
        setFrameSize(NSMakeSize(frame.width, height))
    }

    static func style(_ button: Control, prominent: Bool = false) {
        let base = prominent ? presentation.colors.accent : presentation.colors.grayBackground
        let tint = prominent ? SettingsTheme.onAccent : presentation.colors.text
        (button as? Button)?.autohighlight = false
        button.scaleOnClick = true
        button.set(background: base, for: .Normal)
        button.set(background: base.blended(withFraction: prominent ? 0.12 : 0.07, of: tint) ?? base, for: .Hover)
        button.set(background: base.blended(withFraction: prominent ? 0.22 : 0.14, of: tint) ?? base, for: .Highlight)
        button.layer?.cornerRadius = 13
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) { fatalError() }
}

@MainActor
enum SettingsMenu {
    static func show(_ actions: [SettingsMenuAction], selected: Int? = nil, from view: NSView, event: NSEvent? = nil) {
        guard let event = event ?? NSApp.currentEvent else { return }
        let menu = ContextMenu()
        for (index, action) in actions.enumerated() {
            if action.title.isEmpty {
                menu.addItem(ContextSeparatorItem())
                continue
            }
            let item = ContextMenuItem(action.title, handler: action.action, state: selected.map { $0 == index ? .on : .off }, itemMode: action.destructive ? .destruct : .normal)
            item.isEnabled = action.enabled
            menu.addItem(item)
        }
        System.legacyMenu = false
        SettingsReveal.source = view
        AppMenu.show(menu: menu, event: event, for: view)
    }
}

final class SettingsChoiceView: View, SettingsAccessoryUpdating {
    private static func widths(_ options: [String]) -> [CGFloat] {
        return options.map { option in
            let layout = TextViewLayout(L10n.directionalText(.initialize(string: option, font: .medium(12))), alignment: SettingsTheme.textAlignment)
            layout.measure(width: 1000)
            return max(62, ceil(layout.layoutSize.width) + 22)
        }
    }

    static func width(_ options: [String]) -> CGFloat {
        return widths(options).reduce(0, +)
    }

    private let options: [String]
    private var selected: Int
    private var shown: Int
    private var tracking = false
    private var destination = NSRect.zero
    private var settles: CFTimeInterval = 0
    private let choose: (Int) -> Void
    private let segments: [CGFloat]
    private let pill = View()
    private let glass = SettingsPressGlass()
    private var labels: [TextView] = []

    init(_ options: [String], selected: Int, choose: @escaping (Int) -> Void) {
        self.options = options
        self.selected = selected
        self.shown = selected
        self.choose = choose
        self.segments = SettingsChoiceView.widths(options)
        super.init(frame: NSMakeRect(0, 0, segments.reduce(0, +), 26))
        build()
    }

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        backgroundColor = presentation.colors.grayBackground
        layer?.cornerRadius = 13
        pill.backgroundColor = presentation.colors.isDark ? presentation.colors.text.withAlphaComponent(0.16) : presentation.colors.background
        pill.layer?.cornerRadius = 11
        destination = pillFrame(CGFloat(shown))
        pill.frame = destination
        addSubview(pill)
        for index in options.indices {
            let label = TextView()
            label.userInteractionEnabled = false
            label.isSelectable = false
            label.update(title(index))
            addSubview(label)
            labels.append(label)
        }
    }

    override func isAccessibilityElement() -> Bool {
        return TGUIKitAccessibility.isEnabled
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        return .radioGroup
    }

    override func accessibilityValue() -> Any? {
        return options[safeIndex: selected]
    }

    override func accessibilityChildren() -> [Any]? {
        return isAccessibilityElement() ? [] : super.accessibilityChildren()
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard isAccessibilityElement() else { return nil }
        return options.indices.filter { $0 != selected }.map { index in
            NSAccessibilityCustomAction(name: options[index], handler: { [weak self] in
                self?.commit(index)
                return true
            })
        }
    }

    private func title(_ index: Int) -> TextViewLayout {
        let layout = TextViewLayout(L10n.directionalText(.initialize(string: options[index], color: index == shown ? presentation.colors.text : presentation.colors.grayText, font: .medium(12))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
        layout.measure(width: segments[index] - 6)
        return layout
    }

    private func origin(_ index: Int) -> CGFloat {
        return segments.prefix(index).reduce(0, +)
    }

    private func pillFrame(_ position: CGFloat) -> NSRect {
        guard !segments.isEmpty else { return .zero }
        let clamped = min(max(position, 0), CGFloat(segments.count - 1))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, segments.count - 1)
        let progress = clamped - CGFloat(lower)
        let x = origin(lower) + (origin(upper) - origin(lower)) * progress
        let width = segments[lower] + (segments[upper] - segments[lower]) * progress
        return SettingsTheme.directional(NSMakeRect(x + 2, 2, width - 4, frame.height - 4), in: bounds.width)
    }

    private func position(center x: CGFloat) -> CGFloat {
        let centers = segments.indices.map { origin($0) + segments[$0] / 2 }
        for index in 0 ..< max(centers.count - 1, 0) where x < centers[index + 1] {
            return CGFloat(index) + max(0, x - centers[index]) / (centers[index + 1] - centers[index])
        }
        return CGFloat(max(centers.count - 1, 0))
    }

    private func index(at x: CGFloat) -> Int? {
        let x = SettingsTheme.isRTL ? bounds.width - x : x
        return segments.indices.first(where: { x >= origin($0) && x < origin($0) + segments[$0] })
    }

    private func highlight(_ index: Int, animated: Bool) {
        guard index != shown else { return }
        let previous = shown
        shown = index
        for changed in [previous, index] where labels.indices.contains(changed) {
            if animated {
                SettingsMotion.fade(labels[changed])
            }
            labels[changed].update(title(changed))
        }
        needsLayout = true
    }

    private func show(_ index: Int, animated: Bool) {
        let animated = animated && SettingsMotion.enabled && window != nil
        highlight(index, animated: animated)
        let frame = pillFrame(CGFloat(index))
        guard frame != destination else { return }
        destination = frame
        if animated {
            settles = CACurrentMediaTime() + 0.35
            ContainedViewLayoutTransition.animated(duration: 0.35, curve: .spring).updateFrame(view: pill, frame: frame)
        } else {
            pill.layer?.removeAllAnimations()
            pill.frame = frame
        }
    }

    private func drag(_ position: CGFloat) {
        highlight(Int(position.rounded()), animated: true)
        let frame = pillFrame(position)
        destination = frame
        if SettingsMotion.enabled, CACurrentMediaTime() < settles {
            ContainedViewLayoutTransition.animated(duration: 0.1, curve: .easeOut).updateFrame(view: pill, frame: frame)
        } else {
            pill.layer?.removeAllAnimations()
            pill.frame = frame
        }
    }

    private func commit(_ index: Int) {
        show(index, animated: true)
        guard index != selected else { return }
        choose(index)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, !self.tracking, self.shown != self.selected else { return }
            self.show(self.selected, animated: true)
        }
    }

    func update(_ accessory: SettingsAccessory, animated: Bool) -> Bool {
        guard case let .choice(options, selected, _) = accessory, options == self.options, options.indices.contains(selected) else { return false }
        self.selected = selected
        if !tracking {
            show(selected, animated: animated)
        }
        return true
    }

    override func layout() {
        super.layout()
        if !tracking, pill.layer?.animation(forKey: "position") == nil {
            destination = pillFrame(CGFloat(shown))
            pill.frame = destination
        }
        for (index, label) in labels.enumerated() {
            label.setFrameOrigin(NSMakePoint(origin(index) + floor((segments[index] - label.frame.width) / 2), floor((frame.height - label.frame.height) / 2)))
            label.frame = SettingsTheme.directional(label.frame, in: bounds.width)
        }
    }

    override var mouseDownCanMoveWindow: Bool {
        return false
    }

    override func mouseDown(with event: NSEvent) {
        let start = convert(event.locationInWindow, from: nil)
        guard let window, let pressed = index(at: start.x) else { return }
        let center = origin(pressed) + segments[pressed] / 2
        var target = pressed
        var moved = false
        tracking = true
        glass.press(self, radius: 13, accent: false, depth: 0.97)
        defer {
            glass.release()
        }
        show(pressed, animated: true)
        while true {
            let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.25), inMode: .eventTracking, dequeue: true)
            guard self.window === window else {
                tracking = false
                show(selected, animated: false)
                break
            }
            guard let next else {
                if NSEvent.pressedMouseButtons & 1 == 0 {
                    tracking = false
                    show(selected, animated: true)
                    break
                }
                continue
            }
            let point = convert(next.locationInWindow, from: nil)
            let inside = bounds.insetBy(dx: -24, dy: -24).contains(point)
            glass.track(point)
            if next.type == .leftMouseUp {
                tracking = false
                if inside {
                    commit(target)
                } else {
                    show(selected, animated: true)
                }
                break
            }
            moved = moved || abs(point.x - start.x) > 2 || !inside
            guard moved else { continue }
            if inside {
                let position = self.position(center: center + (point.x - start.x) * (SettingsTheme.isRTL ? -1 : 1))
                target = Int(position.rounded())
                drag(position)
            } else if target != selected || shown != selected {
                target = selected
                show(selected, animated: true)
            }
        }
        tracking = false
    }
}

final class SettingsStepperView: View, SettingsAccessoryUpdating {
    static let width: CGFloat = 100

    private let minus = TextButton()
    private let plus = TextButton()
    private let well = View(frame: NSMakeRect(30, 0, 40, 26))
    private let label = TextView()
    private var value: Int
    private var range: ClosedRange<Int>
    private var step: Int
    private let change: (Int) -> Void

    init(_ value: Int, range: ClosedRange<Int>, step: Int, change: @escaping (Int) -> Void) {
        self.value = value
        self.range = range
        self.step = step
        self.change = change
        super.init(frame: NSMakeRect(0, 0, SettingsStepperView.width, 26))
        backgroundColor = presentation.colors.grayBackground
        layer?.cornerRadius = 13
        for (button, title, direction) in [(minus, "−", -1), (plus, "+", 1)] {
            button.set(text: title, for: .Normal)
            button.set(font: .medium(14), for: .Normal)
            button.set(color: presentation.colors.text, for: .Normal)
            button.autohighlight = false
            button.scaleOnClick = true
            button.set(background: .clear, for: .Normal)
            button.set(background: presentation.colors.text.withAlphaComponent(0.08), for: .Hover)
            button.set(background: presentation.colors.text.withAlphaComponent(0.16), for: .Highlight)
            button.set(handler: { [weak self] _ in self?.bump(direction) }, for: .Click)
            _ = button.sizeToFit(NSZeroSize, NSMakeSize(30, 26), thatFit: true)
            button.setAccessibilityLabel(direction < 0 ? L10n.tr("settingsRows.decrease") : L10n.tr("settingsRows.increase")) //TODOLANG
            addSubview(button)
        }
        minus.setFrameOrigin(.zero)
        plus.setFrameOrigin(NSMakePoint(SettingsStepperView.width - 30, 0))
        well.backgroundColor = .clear
        label.userInteractionEnabled = false
        label.isSelectable = false
        well.addSubview(label)
        addSubview(well)
        render(animated: false, up: true)
        SettingsTheme.mirrorSubviews(in: self)
    }

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }

    private func bump(_ direction: Int) {
        let next = min(range.upperBound, max(range.lowerBound, value + direction * step))
        if next != value {
            change(next)
        }
    }

    private func render(animated: Bool, up: Bool) {
        if animated {
            let transition = CATransition()
            transition.type = .push
            transition.subtype = up ? .fromTop : .fromBottom
            transition.duration = SettingsMotion.duration
            transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
            well.layer?.add(transition, forKey: "value")
        }
        let layout = TextViewLayout(L10n.directionalText(.initialize(string: L10n.argument(value), color: presentation.colors.text, font: .medium(13))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
        layout.measure(width: 40)
        label.update(layout)
        label.setFrameOrigin(NSMakePoint(floor((well.frame.width - layout.layoutSize.width) / 2), floor((well.frame.height - layout.layoutSize.height) / 2)))
        for (button, enabled) in [(minus, value > range.lowerBound), (plus, value < range.upperBound)] {
            button.isEnabled = enabled
            button.change(opacity: enabled ? 1 : 0.35, animated: animated)
        }
        setAccessibilityLabel(L10n.argument(value))
    }

    func update(_ accessory: SettingsAccessory, animated: Bool) -> Bool {
        guard case let .stepper(value, range, step, _) = accessory else { return false }
        let previous = self.value
        self.value = value
        self.range = range
        self.step = step
        render(animated: animated && value != previous, up: value > previous)
        return true
    }
}

private final class SettingsFieldCell: NSTextFieldCell {
    override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
        let editor = super.setUpFieldEditorAttributes(textObj)
        editor.drawsBackground = false
        (editor as? NSTextView)?.insertionPointColor = presentation.colors.accent
        return editor
    }
}

private final class SettingsSecureFieldCell: NSSecureTextFieldCell {
    override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
        let editor = super.setUpFieldEditorAttributes(textObj)
        editor.drawsBackground = false
        (editor as? NSTextView)?.insertionPointColor = presentation.colors.accent
        return editor
    }
}

final class SettingsTextField: NSTextField {
    override class var cellClass: AnyClass? {
        get { SettingsFieldCell.self }
        set {}
    }

    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }
}

final class SettingsSecureField: NSSecureTextField {
    override class var cellClass: AnyClass? {
        get { SettingsSecureFieldCell.self }
        set {}
    }

    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }
}

private final class SettingsFieldWell: Control {
    weak var field: NSTextField?

    private func nearest(_ event: NSEvent, in field: NSTextField) -> NSPoint? {
        let rect = field.convert(field.bounds, to: nil)
        guard !rect.contains(event.locationInWindow) else { return nil }
        return NSPoint(x: min(max(event.locationInWindow.x, rect.minX + 1), rect.maxX - 1), y: rect.midY)
    }

    private func index(_ event: NSEvent, in field: NSTextField, _ editor: NSTextView) -> Int {
        let rect = field.convert(field.bounds, to: nil)
        let point = NSPoint(x: min(max(event.locationInWindow.x, rect.minX + 1), rect.maxX - 1), y: rect.midY)
        return editor.characterIndexForInsertion(at: editor.convert(point, from: nil))
    }

    private func extend(_ anchor: NSRange, in field: NSTextField, _ editor: NSTextView) {
        guard let window = field.window else { return }
        while true {
            let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.25), inMode: .eventTracking, dequeue: true)
            guard field.window === window, field.currentEditor() === editor else { break }
            guard let next else {
                if NSEvent.pressedMouseButtons & 1 == 0 {
                    break
                }
                continue
            }
            guard next.type == .leftMouseDragged else { break }
            let position = index(next, in: field, editor)
            let start = min(anchor.location, position)
            let range = NSRange(location: start, length: max(NSMaxRange(anchor), position) - start)
            editor.setSelectedRange(range)
            editor.scrollRangeToVisible(NSRange(location: position, length: 0))
        }
    }

    private func editor(_ field: NSTextField) -> NSTextView? {
        if field.currentEditor() == nil {
            _ = field.window?.makeFirstResponder(field)
        }
        return field.currentEditor() as? NSTextView
    }

    override func mouseDown(with event: NSEvent) {
        guard let field, let editor = editor(field) else { return }
        guard nearest(event, in: field) != nil else {
            editor.mouseDown(with: event)
            return
        }
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        if editor.hasMarkedText() {
            editor.inputContext?.discardMarkedText()
            editor.unmarkText()
        }
        let index = index(event, in: field, editor)
        let current = editor.selectedRange()
        if event.modifierFlags.contains(.shift) {
            let anchor = index < current.location ? NSMaxRange(current) : current.location
            editor.setSelectedRange(NSRange(location: min(anchor, index), length: abs(anchor - index)))
            extend(NSRange(location: anchor, length: 0), in: field, editor)
        } else if event.clickCount > 2 || (event.clickCount == 2 && field is NSSecureTextField) {
            editor.selectAll(nil)
        } else {
            editor.setSelectedRange(NSRange(location: index, length: 0))
            if event.clickCount == 2 {
                editor.selectWord(nil)
            }
            extend(editor.selectedRange(), in: field, editor)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let field, let editor = editor(field) else { return }
        let moved = nearest(event, in: field).flatMap { NSEvent.mouseEvent(with: event.type, location: $0, modifierFlags: event.modifierFlags, timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure) }
        editor.rightMouseDown(with: moved ?? event)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .iBeam)
    }
}

final class SettingsInputView: View {
    private static let gap: CGFloat = SettingsTheme.spacing * 2 + .borderSize

    private let fields: [NSTextField]
    private var wells: [SettingsFieldWell] = []
    private var dividers: [View] = []
    private let secure: [Bool]
    private let widths: [CGFloat?]
    private var buttons: [SettingsButton] = []

    private var changes: [ObjectIdentifier: (String) -> Void] = [:]

    init(fields: [SettingsField], buttons: [SettingsInputButton]) {
        self.fields = fields.map { field in
            let view: NSTextField = field.secure ? SettingsSecureField() : SettingsTextField()
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            view.placeholderAttributedString = NSAttributedString(string: field.placeholder, attributes: [.foregroundColor: presentation.colors.grayText, .font: NSFont.normal(13), .paragraphStyle: paragraph])
            view.appearance = NSAppearance(named: presentation.colors.isDark ? .darkAqua : .aqua)
            view.stringValue = field.text
            view.isEditable = true
            view.isSelectable = true
            view.isBordered = false
            view.drawsBackground = true
            view.backgroundColor = presentation.colors.background
            view.focusRingType = .none
            view.font = .normal(13)
            view.textColor = presentation.colors.text
            view.cell?.isScrollable = true
            view.cell?.wraps = false
            view.setAccessibilityLabel(field.placeholder)
            return view
        }
        self.widths = fields.map(\.width)
        self.secure = fields.map(\.secure)
        super.init(frame: NSMakeRect(0, 0, 300, 48))
        let inputs = self.fields
        let secure = self.secure
        let values = { zip(inputs, secure).map { field, secure in secure ? field.stringValue : field.stringValue.trimmingCharacters(in: .whitespaces) } }
        for (field, spec) in zip(inputs, fields) {
            let well = SettingsFieldWell()
            well.field = field
            well.backgroundColor = .clear
            wells.append(well)
            addSubview(well)
            addSubview(field)
            if wells.count > 1 {
                let divider = View()
                divider.backgroundColor = presentation.colors.border
                dividers.append(divider)
                addSubview(divider)
            }
            if let change = spec.change {
                changes[ObjectIdentifier(field)] = change
                NotificationCenter.default.addObserver(self, selector: #selector(textChanged(_:)), name: NSControl.textDidChangeNotification, object: field)
            }
        }
        for button in buttons {
            let view = SettingsButton(button.title, destructive: button.destructive, enabled: true) {
                if button.action(values()) {
                    inputs.forEach { $0.stringValue = "" }
                }
            }
            self.buttons.append(view)
            addSubview(view)
        }
        if let first = buttons.first(where: \.submits), let last = inputs.last {
            last.target = self
            last.action = #selector(submit)
            submitAction = {
                if first.action(values()) {
                    inputs.forEach { $0.stringValue = "" }
                }
            }
        }
    }

    private var submitAction: (() -> Void)?

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func submit() {
        submitAction?()
    }

    @objc private func textChanged(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        changes[ObjectIdentifier(field)]?(field.stringValue)
    }

    override func layout() {
        super.layout()
        defer { SettingsTheme.mirrorSubviews(in: self) }
        var right = frame.width
        for button in buttons.reversed() {
            right -= button.frame.width
            button.setFrameOrigin(NSMakePoint(right, (frame.height - button.frame.height) / 2))
            right -= 8
        }
        right -= SettingsTheme.spacing - 8
        let flexible = fields.indices.filter { widths[$0] == nil }.count
        let gaps = CGFloat(max(0, fields.count - 1)) * SettingsInputView.gap
        var fixed = widths.compactMap { $0 }.reduce(0, +)
        var squeeze: CGFloat = 1
        if flexible > 0, fixed > 0, right - fixed - gaps < 160 * CGFloat(flexible) {
            squeeze = min(1, max(0.5, (right - gaps - 160 * CGFloat(flexible)) / fixed))
            fixed *= squeeze
        }
        let share = flexible > 0 ? max(40, (right - fixed - gaps) / CGFloat(flexible)) : 0
        var x: CGFloat = 0
        let height: CGFloat = 18
        for (index, field) in fields.enumerated() {
            let width = widths[index].map { floor($0 * squeeze) } ?? share
            wells[index].frame = NSMakeRect(x, 0, width, frame.height)
            field.frame = NSMakeRect(x - 2, (frame.height - height) / 2, width + 2, height)
            if index > 0 {
                dividers[index - 1].frame = NSMakeRect(x - SettingsTheme.spacing - .borderSize, 0, .borderSize, frame.height)
            }
            x += width + SettingsInputView.gap
        }
    }

    func press(_ event: NSEvent) -> Bool {
        let x = convert(event.locationInWindow, from: nil).x
        guard let last = wells.last, x < last.frame.maxX else { return false }
        let well = wells.min(by: { max($0.frame.minX - x, x - $0.frame.maxX, 0) < max($1.frame.minX - x, x - $1.frame.maxX, 0) })
        well?.mouseDown(with: event)
        return true
    }

    override func mouseDown(with event: NSEvent) {
        if !press(event) {
            super.mouseDown(with: event)
        }
    }
}

final class SettingsMenuButton: Control {
    private static var widths: [String: CGFloat] = [:]

    private static func layout(_ title: String) -> TextViewLayout {
        let layout = TextViewLayout(L10n.directionalText(.initialize(string: title, color: presentation.colors.text, font: .medium(12.5))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
        layout.measure(width: 320)
        return layout
    }

    static func width(_ title: String) -> CGFloat {
        if let width = widths[title] {
            return width
        }
        let width = ceil(layout(title).layoutSize.width) + 14 + 6 + 10 + 12
        widths[title] = width
        return width
    }

    private let label = TextView()
    private let chevron = ImageView(frame: NSMakeRect(0, 0, 10, 10))

    private var glassView: LiquidGlassView?

    init(_ title: String, glass: Bool = false, show: @escaping (Control) -> Void) {
        super.init(frame: NSMakeRect(0, 0, SettingsMenuButton.width(title), glass ? 30 : 26))
        label.userInteractionEnabled = false
        label.isSelectable = false
        label.update(SettingsMenuButton.layout(title))
        addSubview(label)
        let configuration = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold).applying(.init(paletteColors: [presentation.colors.grayText]))
        chevron.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?.withSymbolConfiguration(configuration)?.raster
        chevron.contentGravity = .center
        addSubview(chevron)
        if glass {
            scaleOnClick = true
            layer?.masksToBounds = false
            let view = LiquidGlassView(frame: bounds, cornerRadius: 999, hasShadow: true, hasBorder: true, forceAppearance: presentation.colors.isDark ? .forceDark : .forceLight)
            addSubview(view, positioned: .below, relativeTo: label)
            interactiveGlassView = view
            glassView = view
        } else {
            SettingsButton.style(self)
        }
        setAccessibilityRole(.popUpButton)
        setAccessibilityLabel(title)
        set(handler: { control in show(control) }, for: .Click)
    }

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        defer { SettingsTheme.mirrorSubviews(in: self) }
        glassView?.frame = bounds
        label.setFrameOrigin(NSMakePoint(14, floor((frame.height - label.frame.height) / 2)))
        chevron.setFrameOrigin(NSMakePoint(frame.width - 12 - chevron.frame.width, floor((frame.height - chevron.frame.height) / 2) + 1))
    }
}

extension Array {
    subscript(safeIndex index: Int) -> Element? {
        return indices.contains(index) ? self[index] : nil
    }
}

final class SettingsSliderView: NSSlider {
    private let change: (Double) -> Void

    init(_ value: Double, enabled: Bool, change: @escaping (Double) -> Void) {
        self.change = change
        super.init(frame: NSMakeRect(0, 0, 200, 22))
        minValue = 0
        maxValue = 1
        doubleValue = value
        isEnabled = enabled
        isContinuous = true
        controlSize = .small
        trackFillColor = SettingsTheme.tint(presentation.colors.accent)
        appearance = NSAppearance(named: presentation.colors.isDark ? .darkAqua : .aqua)
        target = self
        action = #selector(changed)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func changed() {
        change(doubleValue)
    }
}

final class SettingsRecorderView: View {
    private static func capsWidth(_ caps: [String]) -> CGFloat {
        guard !caps.isEmpty else { return 0 }
        let layout = TextViewLayout(.initialize(string: caps.joined(separator: " "), font: .medium(13)), alignment: SettingsTheme.textAlignment)
        layout.measure(width: 1000)
        return ceil(layout.layoutSize.width) + 18
    }

    static func width(_ caps: [String], _ button: String) -> CGFloat {
        let keys = capsWidth(caps)
        return keys + (keys > 0 ? 8 : 0) + SettingsButton.width(button)
    }

    init(_ caps: [String], button title: String, enabled: Bool, toggle: @escaping () -> Void) {
        let keys = SettingsRecorderView.capsWidth(caps)
        let button = SettingsButton(title, destructive: false, enabled: enabled, action: toggle)
        super.init(frame: NSMakeRect(0, 0, SettingsRecorderView.width(caps, title), 26))
        if keys > 0 {
            let pill = View(frame: NSMakeRect(0, 0, keys, 26))
            pill.backgroundColor = presentation.colors.grayBackground
            pill.layer?.cornerRadius = 7
            let text = TextView()
            text.userInteractionEnabled = false
            let layout = TextViewLayout(.initialize(string: caps.joined(separator: " "), color: presentation.colors.text, font: .medium(13)), alignment: SettingsTheme.textAlignment)
            layout.measure(width: 1000)
            text.update(layout)
            text.setFrameOrigin(NSMakePoint((keys - text.frame.width) / 2, (26 - text.frame.height) / 2))
            pill.addSubview(text)
            addSubview(pill)
        }
        button.setFrameOrigin(NSMakePoint(frame.width - button.frame.width, 0))
        addSubview(button)
        setAccessibilityLabel(caps.joined(separator: " "))
    }

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }
}

final class SettingsValueView: View, SettingsAccessoryUpdating {
    static func layout(_ text: String) -> TextViewLayout {
        let layout = TextViewLayout(L10n.directionalText(.initialize(string: text, color: presentation.colors.grayText, font: .normal(13))), maximumNumberOfLines: 1, truncationType: .middle, alignment: SettingsTheme.textAlignment)
        layout.measure(width: 260)
        return layout
    }

    static func rolls(_ text: String) -> Bool {
        guard text.count <= 8, text.contains(where: \.isNumber) else { return false }
        return text.allSatisfy { $0.isNumber || $0 == "%" || $0 == ":" || $0 == "." }
    }

    static func counter(_ text: String) -> DynamicCounterTextView.Value {
        return DynamicCounterTextView.make(for: text, count: text, font: .normal(13), textColor: presentation.colors.grayText, width: 260, kerned: true)
    }

    static func size(_ text: String) -> NSSize {
        return rolls(text) ? counter(text).size : layout(text).layoutSize
    }

    private let label = TextView()
    private var roller: DynamicCounterTextView?

    init(_ text: String) {
        if SettingsValueView.rolls(text) {
            let value = SettingsValueView.counter(text)
            super.init(frame: NSRect(origin: .zero, size: value.size))
            let roller = DynamicCounterTextView(frame: bounds)
            roller.userInteractionEnabled = false
            roller.update(value, animated: false)
            addSubview(roller)
            self.roller = roller
            layer?.masksToBounds = false
            setAccessibilityLabel(text)
            return
        }
        let layout = SettingsValueView.layout(text)
        super.init(frame: NSMakeRect(0, 0, layout.layoutSize.width, layout.layoutSize.height))
        label.userInteractionEnabled = false
        label.update(layout)
        addSubview(label)
        setAccessibilityLabel(text)
    }

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }

    func update(_ accessory: SettingsAccessory, animated: Bool) -> Bool {
        guard case let .text(text) = accessory, SettingsValueView.rolls(text) == (roller != nil) else { return false }
        if let roller {
            let value = SettingsValueView.counter(text)
            setFrameSize(value.size)
            roller.setFrameSize(value.size)
            roller.update(value, animated: animated)
            setAccessibilityLabel(text)
            return true
        }
        let layout = SettingsValueView.layout(text)
        if animated {
            SettingsMotion.fade(self)
        }
        setFrameSize(layout.layoutSize)
        label.update(layout)
        setAccessibilityLabel(text)
        return true
    }
}

final class SettingsPaceView: View, SettingsAccessoryUpdating {
    private static let gauge: CGFloat = 16
    private static let gap: CGFloat = 7

    static func layout(_ text: String) -> TextViewLayout {
        let layout = TextViewLayout(L10n.directionalText(.initialize(string: text, color: presentation.colors.grayText, font: .monospacedDigitSystemFont(ofSize: 13, weight: .regular))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
        layout.measure(width: 320)
        return layout
    }

    static func width(_ text: String) -> CGFloat {
        return gauge + gap + layout(text).layoutSize.width
    }

    private let label = TextView()
    private let spinner = SettingsSpinnerView(side: SettingsPaceView.gauge, strong: true)
    private var running = false

    init(_ text: String, fraction: Double?, running: Bool) {
        super.init(frame: NSMakeRect(0, 0, SettingsPaceView.width(text), 20))
        layer?.masksToBounds = false
        label.userInteractionEnabled = false
        label.isSelectable = false
        spinner.running = false
        spinner.alphaValue = 0
        addSubview(spinner)
        addSubview(label)
        set(text, fraction, running, animated: false)
    }

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    private func set(_ text: String, _ fraction: Double?, _ runs: Bool, animated: Bool) {
        let layout = SettingsPaceView.layout(text)
        label.update(layout)
        setFrameSize(NSMakeSize(SettingsPaceView.gauge + SettingsPaceView.gap + layout.layoutSize.width, 20))
        label.setFrameOrigin(NSMakePoint(frame.width - layout.layoutSize.width, floor((20 - layout.layoutSize.height) / 2)))
        spinner.setFrameOrigin(NSMakePoint(0, 2))
        SettingsTheme.mirrorSubviews(in: self)
        label.accessibilityPrefix = runs ? fraction.map { L10n.percent(min(1, max(0, $0))) } : nil
        let was = running
        running = runs
        let moves = animated && SettingsMotion.enabled && window != nil
        if runs {
            spinner.running = true
            spinner.measure(fraction, animated: moves && was)
        }
        guard was != runs else { return }
        spinner.layer?.removeAnimation(forKey: "opacity")
        spinner.alphaValue = runs ? 1 : 0
        guard moves else {
            spinner.running = runs
            return
        }
        if runs {
            spinner.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            spinner.layer?.settingsPop(from: 0.5, stiffness: 380, damping: 20)
        } else {
            spinner.layer?.animateAlpha(from: 1, to: 0, duration: 0.25) { [weak self] _ in
                guard let self, !self.running else { return }
                self.spinner.running = false
            }
        }
    }

    func update(_ accessory: SettingsAccessory, animated: Bool) -> Bool {
        guard case let .pace(text, fraction, running) = accessory else { return false }
        set(text, fraction, running, animated: animated)
        return true
    }
}

final class SettingsMoreButton: ImageButton {
    init(glass: Bool, _ actions: @escaping () -> [SettingsMenuAction]) {
        super.init(frame: NSMakeRect(0, 0, 28, 28))
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [presentation.colors.accent]))
        if let image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)?.withSymbolConfiguration(configuration)?.raster {
            set(image: image, for: .Normal)
        }
        if glass {
            scaleOnClick = true
            setGlassEffect(size: NSMakeSize(28, 28), forceAppearance: presentation.colors.isDark ? .forceDark : .forceLight)
        } else {
            SettingsButton.style(self)
            layer?.cornerRadius = 14
        }
        setAccessibilityRole(.popUpButton)
        setAccessibilityLabel(L10n.tr("settingsRows.more")) //TODOLANG
        set(handler: { control in
            SettingsMenu.show(actions(), from: control)
        }, for: .Click)
    }

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if frame.size != NSMakeSize(28, 28) {
            setFrameSize(NSMakeSize(28, 28))
        }
    }
}

final class SettingsGoogleButton: Control {
    private static let title = L10n.tr("settingsRows.sign.in.with.google") //TODOLANG

    private static func layout() -> TextViewLayout {
        let color = presentation.colors.isDark ? NSColor(red: 0.89, green: 0.89, blue: 0.89, alpha: 1) : NSColor(red: 0.12, green: 0.12, blue: 0.12, alpha: 1)
        let layout = TextViewLayout(L10n.directionalText(.initialize(string: title, color: color, font: .medium(13))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
        layout.measure(width: 300)
        return layout
    }

    static let width: CGFloat = ceil(layout().layoutSize.width) + 50

    private static let googleParts: [(String, NSColor)] = [
        ("M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z", NSColor(red: 0.918, green: 0.263, blue: 0.208, alpha: 1)),
        ("M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z", NSColor(red: 0.259, green: 0.522, blue: 0.957, alpha: 1)),
        ("M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z", NSColor(red: 0.984, green: 0.737, blue: 0.020, alpha: 1)),
        ("M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z", NSColor(red: 0.204, green: 0.659, blue: 0.325, alpha: 1))
    ]

    private static var marks: [CGFloat: CGImage] = [:]

    private static var mark: CGImage? {
        let scale = System.backingScale
        if let made = marks[scale] {
            return made
        }
        let image = drawMark(scale: scale)
        marks[scale] = image
        return image
    }

    private static func drawMark(scale: CGFloat) -> CGImage? {
        let side: CGFloat = 16
        guard let ctx = CGContext(data: nil, width: Int(side * scale), height: Int(side * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let unit = side / 48
        for (path, color) in googleParts.compactMap({ part in SVGPath.parse(part.0).map { ($0, part.1) } }) {
            var transform = CGAffineTransform(translationX: 0, y: side).scaledBy(x: unit, y: -unit)
            guard let shape = path.copy(using: &transform) else { continue }
            ctx.addPath(shape)
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()
        }
        return ctx.makeImage()
    }

    init(enabled: Bool, action: @escaping () -> Void) {
        super.init(frame: NSMakeRect(0, 0, SettingsGoogleButton.width, 30))
        let dark = presentation.colors.isDark
        backgroundColor = dark ? NSColor(red: 0.075, green: 0.075, blue: 0.078, alpha: 1) : .white
        layer?.cornerRadius = 15
        layer?.borderWidth = 1
        layer?.borderColor = (dark ? NSColor(red: 0.557, green: 0.569, blue: 0.561, alpha: 1) : NSColor(red: 0.455, green: 0.467, blue: 0.459, alpha: 1)).cgColor
        let icon = ImageView(frame: NSMakeRect(12, 7, 16, 16))
        icon.image = SettingsGoogleButton.mark
        addSubview(icon)
        let text = TextView()
        text.userInteractionEnabled = false
        let layout = SettingsGoogleButton.layout()
        text.update(layout)
        text.setFrameOrigin(NSMakePoint(38, (30 - layout.layoutSize.height) / 2))
        addSubview(text)
        SettingsTheme.mirrorSubviews(in: self)
        isEnabled = enabled
        alphaValue = enabled ? 1 : 0.45
        setAccessibilityRole(.button)
        setAccessibilityLabel(SettingsGoogleButton.title)
        set(handler: { _ in action() }, for: .Click)
    }

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }
}

final class SettingsProgressView: View, SettingsAccessoryUpdating {
    private static let thickness: CGFloat = 12
    private let track = View()
    private let fill = CALayer()
    private var canvas: CAMetalLayer?
    private var link: CADisplayLink?
    private var fraction: Double
    private var color: NSColor
    private var level: CGFloat = -1
    private var velocity: CGFloat = 0
    private var last: CFTimeInterval = 0
    private var calm = false
    private var lead: CGFloat = -1
    private var noted: CFTimeInterval = 0
    private var period: CFTimeInterval = 1
    private var flow: Double = 0
    private var energy: CGFloat = 0
    private var field = SettingsGrainField(seed: UInt64.random(in: 1 ... UInt64.max))
    private var packed: [Float] = []
    private var cursor: SIMD2<Float>?
    private var tracking: NSTrackingArea?

    init(_ fraction: Double, color: NSColor) {
        self.fraction = min(max(fraction, 0), 1)
        self.color = color
        super.init(frame: NSMakeRect(0, 0, 200, 22))
        backgroundColor = .clear
        track.backgroundColor = presentation.colors.grayBackground
        track.layer?.cornerRadius = SettingsProgressView.thickness / 2
        track.layer?.masksToBounds = true
        addSubview(track)
        fill.anchorPoint = CGPoint(x: 0, y: 0)
        fill.cornerRadius = SettingsProgressView.thickness / 2
        track.layer?.addSublayer(fill)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityValue(self.fraction)
    }

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }

    private var target: CGFloat {
        let width = track.frame.width
        return fraction >= 1 ? width + 14 : max(SettingsProgressView.thickness, width * fraction)
    }

    private var flows: Bool {
        return SettingsMotion.enabled && SettingsGrainRenderer.shared != nil && window != nil
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        place(animated: true)
    }

    private func place(animated: Bool) {
        let width = track.frame.width
        guard width > 0 else { return }
        if !animated || level < 0 || !flows {
            level = target
            lead = target
            velocity = 0
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.anchorPoint = CGPoint(x: SettingsTheme.isRTL ? 1 : 0, y: 0)
        fill.position = CGPoint(x: SettingsTheme.isRTL ? width : 0, y: 0)
        fill.backgroundColor = SettingsTheme.tint(color).cgColor
        fill.bounds = CGRect(x: 0, y: 0, width: min(width, target), height: SettingsProgressView.thickness)
        fill.isHidden = flows
        CATransaction.commit()
        guard flows, let renderer = SettingsGrainRenderer.shared, let host = track.layer else {
            stop()
            canvas?.removeFromSuperlayer()
            canvas = nil
            return
        }
        let layer = canvas ?? renderer.makeLayer()
        if canvas == nil {
            host.addSublayer(layer)
            canvas = layer
        }
        let scale = window?.backingScaleFactor ?? 2
        layer.setAffineTransform(CGAffineTransform(scaleX: SettingsTheme.isRTL ? -1 : 1, y: 1))
        layer.frame = host.bounds
        layer.contentsScale = scale
        layer.drawableSize = CGSize(width: max(1, host.bounds.width * scale), height: max(1, host.bounds.height * scale))
        start()
    }

    private func start() {
        guard link == nil else {
            return
        }
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        last = CACurrentMediaTime()
        render()
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        guard window != nil, canvas != nil else {
            stop()
            return
        }
        if link.targetTimestamp - link.timestamp < 0.012 {
            calm.toggle()
            if calm {
                return
            }
        }
        let delta = CGFloat(min(0.05, max(0, now - last)))
        last = now
        let goal = target
        let ends = fraction <= 0 || fraction >= 1
        let active: CGFloat = ends ? 0 : 1
        energy += (active - energy) * min(1, delta * 4)
        if ends, abs(goal - level) < 0.3, abs(velocity) < 2, abs(energy - active) < 0.02 {
            level = goal
            lead = goal
            velocity = 0
            energy = active
            if fraction <= 0 {
                field = SettingsGrainField(seed: UInt64.random(in: 1 ... UInt64.max))
            } else {
                field.step(delta: 1 / 60, level: Float(level), flow: Float(flow), energy: 0, height: Float(track.bounds.height), width: Float(track.bounds.width))
            }
            render()
            stop()
            return
        }
        if ends || lead < 0 || abs(goal - lead) > 36 {
            lead = goal
        } else {
            let left = max(Double(delta), noted + period - now)
            lead += (goal - lead) * min(1, delta / CGFloat(left))
        }
        velocity += ((lead - level) * 90 - velocity * 19) * delta
        level += velocity * delta
        let wanted = min(1.3, pow(fraction, 1.15) + min(0.4, Double(abs(velocity)) / 300))
        flow += (wanted - flow) * min(1, Double(delta) * 1.5)
        field.step(delta: Float(delta), level: Float(level), flow: Float(flow), energy: Float(energy), height: Float(track.bounds.height), width: Float(track.bounds.width), cursor: cursor)
        render()
    }

    private func render() {
        guard let renderer = SettingsGrainRenderer.shared, let canvas else { return }
        var uniforms = SettingsGrainUniforms()
        uniforms.ink = SettingsGrainRenderer.components(SettingsTheme.tint(color))
        uniforms.size = SIMD4(Float(track.bounds.width), Float(track.bounds.height), Float(canvas.contentsScale), 0)
        field.write(into: &packed, level: Float(level), width: Float(track.bounds.width))
        canvas.opacity = fraction <= 0 ? Float(energy) : 1
        let count = packed.count / SettingsGrainField.stride
        packed.withUnsafeBytes { renderer.draw(uniforms, grains: $0, count: count, into: canvas) }
    }

    func update(_ accessory: SettingsAccessory, animated: Bool) -> Bool {
        guard case let .progress(fraction, color) = accessory else { return false }
        let next = min(max(fraction, 0), 1)
        if next != self.fraction {
            let now = CACurrentMediaTime()
            let gap = now - noted
            if noted > 0, gap > 0.05, gap < 4 {
                period = min(2.5, max(0.2, period * 0.5 + gap * 0.5))
            }
            noted = now
        }
        self.fraction = next
        self.color = color
        track.backgroundColor = presentation.colors.grayBackground
        place(animated: animated)
        setAccessibilityValue(self.fraction)
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {
            removeTrackingArea(tracking)
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    private func follow(_ event: NSEvent) {
        let spot = track.convert(event.locationInWindow, from: nil)
        cursor = SIMD2(Float(SettingsTheme.isRTL ? track.bounds.width - spot.x : spot.x), Float(spot.y))
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        follow(event)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        follow(event)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        cursor = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        cursor = nil
        if window == nil {
            stop()
        }
        place(animated: false)
    }

    override func layout() {
        super.layout()
        let thickness = SettingsProgressView.thickness
        let frame = NSMakeRect(0, floor((self.frame.height - thickness) / 2), self.frame.width, thickness)
        guard track.frame != frame else { return }
        track.frame = frame
        place(animated: false)
    }
}

final class SettingsChipsView: View, SettingsAccessoryUpdating {
    private static func layout(_ chip: SettingsChip) -> TextViewLayout {
        let layout = TextViewLayout(L10n.directionalText(.initialize(string: chip.title, color: chip.on ? SettingsTheme.onAccent : presentation.colors.text, font: .normal(12.5))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
        layout.measure(width: 400)
        return layout
    }

    static func frames(_ chips: [SettingsChip], width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 8
        for chip in chips {
            let size = NSMakeSize(ceil(layout(chip).layoutSize.width) + 41, 26)
            if x > 0, x + size.width > width {
                x = 0
                y += size.height + 8
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + 8
        }
        return frames
    }

    private var chips: [SettingsChip]
    private var buttons: [SettingsPressControl] = []
    private var icons: [ImageView] = []
    private var texts: [TextView] = []

    init(_ chips: [SettingsChip], toggle: @escaping (Int) -> Void) {
        self.chips = chips
        super.init(frame: NSMakeRect(0, 0, 300, 40))
        for index in chips.indices {
            let button = SettingsPressControl(frame: NSMakeRect(0, 0, 80, 26))
            button.layer?.cornerRadius = 13
            let icon = ImageView(frame: NSMakeRect(12, 6, 14, 14))
            icon.contentGravity = .center
            button.addSubview(icon)
            let text = TextView()
            text.userInteractionEnabled = false
            button.addSubview(text)
            button.setAccessibilityRole(.checkBox)
            button.set(handler: { _ in toggle(index) }, for: .Click)
            addSubview(button)
            buttons.append(button)
            icons.append(icon)
            texts.append(text)
            render(index, animated: false)
        }
    }

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }

    private func render(_ index: Int, animated: Bool) {
        let chip = chips[index]
        let button = buttons[index]
        if animated {
            SettingsMotion.fade(button)
        }
        button.backgroundColor = chip.on ? presentation.colors.accent : presentation.colors.grayBackground
        button.accent = chip.on
        let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [chip.on ? SettingsTheme.onAccent : presentation.colors.text]))
        icons[index].image = NSImage(systemSymbolName: chip.on ? "checkmark" : chip.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)?.raster
        let layout = SettingsChipsView.layout(chip)
        texts[index].update(layout)
        texts[index].setFrameOrigin(NSMakePoint(31, (26 - layout.layoutSize.height) / 2))
        button.toolTip = chip.help
        button.setAccessibilityLabel(chip.title)
        button.setAccessibilityValue(chip.on)
    }

    func update(_ accessory: SettingsAccessory, animated: Bool) -> Bool {
        guard case let .chips(next) = accessory, next.map(\.title) == chips.map(\.title) else { return false }
        let previous = chips
        chips = next
        for index in next.indices where next[index].on != previous[index].on || next[index].symbol != previous[index].symbol || next[index].help != previous[index].help {
            render(index, animated: animated && next[index].on != previous[index].on)
        }
        return true
    }

    func place(_ frames: [CGRect]) {
        for (index, rect) in frames.enumerated() where buttons.indices.contains(index) {
            buttons[index].frame = SettingsTheme.directional(rect, in: bounds.width)
            icons[index].setFrameOrigin(NSMakePoint(SettingsTheme.isRTL ? rect.width - 26 : 12, 6))
            texts[index].setFrameOrigin(NSMakePoint(SettingsTheme.isRTL ? rect.width - 31 - texts[index].frame.width : 31, texts[index].frame.minY))
        }
    }
}

final class SettingsMeterView: View, SettingsAccessoryUpdating {
    static let width: CGFloat = 156

    private let track = View(frame: NSMakeRect(0, 7, 100, 6))
    private let fill = View(frame: NSMakeRect(0, 0, 6, 6))
    private let text = TextView()

    init(_ value: Double?, color: NSColor) {
        super.init(frame: NSMakeRect(0, 0, SettingsMeterView.width, 20))
        track.backgroundColor = presentation.colors.grayBackground
        track.layer?.cornerRadius = 3
        fill.layer?.cornerRadius = 3
        track.addSubview(fill)
        addSubview(track)
        text.userInteractionEnabled = false
        addSubview(text)
        setAccessibilityRole(.levelIndicator)
        render(value, color, animated: false)
    }

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }

    private func render(_ value: Double?, _ color: NSColor, animated: Bool) {
        let fraction = min(max(value ?? 0, 0), 1)
        let animated = animated && !fill.isHidden && value != nil
        fill.isHidden = value == nil
        SettingsMotion.recolor(fill, SettingsTheme.tint(fraction > 0.9 ? SettingsColors.rose : color), animated: animated, duration: 0.3)
        track.setFrameOrigin(NSMakePoint(SettingsTheme.isRTL ? bounds.width - 100 : 0, 7))
        fill.setFrameOrigin(NSMakePoint(SettingsTheme.isRTL ? 100 - max(6, 100 * fraction) : 0, 0))
        fill.change(size: NSMakeSize(max(6, 100 * fraction), 6), animated: animated, duration: 0.3)
        let layout = TextViewLayout(L10n.directionalText(.initialize(string: value.map { L10n.percent($0) } ?? "–", color: presentation.colors.text, font: .medium(13))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment)
        layout.measure(width: 48)
        text.update(layout)
        text.setFrameOrigin(NSMakePoint(SettingsTheme.isRTL ? 0 : SettingsMeterView.width - layout.layoutSize.width, (20 - layout.layoutSize.height) / 2))
        setAccessibilityValue(value)
    }

    func update(_ accessory: SettingsAccessory, animated: Bool) -> Bool {
        guard case let .meter(value, color) = accessory else { return false }
        render(value, color, animated: animated)
        return true
    }
}

final class SettingsLogView: View, SettingsAccessoryUpdating {
    func update(_ accessory: SettingsAccessory, animated: Bool) -> Bool {
        guard case let .log(text) = accessory else { return false }
        update(text)
        return true
    }

    let scroll = NSScrollView()
    let text = ClickFocusTextView()
    private let well = View()

    init(_ string: String, page: Bool = false) {
        self.page = page
        super.init(frame: NSMakeRect(0, 0, 300, 256))
        backgroundColor = .clear
        well.backgroundColor = page ? presentation.colors.background : presentation.colors.grayBackground
        well.layer?.cornerRadius = 10
        addSubview(well)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 10
        text.minSize = .zero
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 8, height: 10)
        scroll.documentView = text
        addSubview(scroll)
        update(string)
    }

    private let page: Bool

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }

    private var follows: Bool {
        scroll.frame.height <= 0 || text.string.isEmpty || scroll.documentVisibleRect.maxY >= text.bounds.maxY - 40
    }

    func update(_ string: String) {
        guard text.string != string else { return }
        let follow = follows
        text.string = string
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.textColor = presentation.colors.text
        if follow {
            text.scrollToEndOfDocument(nil)
        }
    }

    override func layout() {
        super.layout()
        let frame = page ? bounds : NSMakeRect(0, 8, bounds.width, bounds.height - 16)
        well.frame = frame
        guard scroll.frame != frame else { return }
        let follow = follows
        scroll.frame = frame
        if follow {
            text.scrollToEndOfDocument(nil)
        }
    }
}
