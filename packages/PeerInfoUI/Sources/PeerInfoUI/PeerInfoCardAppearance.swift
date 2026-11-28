import Cocoa
import QuartzCore
import TGUIKit
import GeneralRows
import TelegramTheme

struct PeerInfoHeaderStack {
    let statusCenterY: CGFloat
    let nameCenterY: CGFloat
    let musicY: CGFloat
    let balanceY: CGFloat
    let actionsY: CGFloat

    static let navigationTitleSpacing: CGFloat = 2

    static func titlePlacement(inlineTop: CGFloat, navigation: NSRect?, titleHeight: CGFloat, statusHeight: CGFloat,
                               backingScale: CGFloat) -> (top: CGFloat, progress: CGFloat, pinned: Bool) {
        guard let navigation, !navigation.isEmpty else { return (inlineTop, 0, false) }
        let stackHeight = titleHeight + (statusHeight > 0 ? statusHeight + navigationTitleSpacing : 0)
        let pinnedTop = navigation.minY + floorToScreenPixels(backingScale, (navigation.height - stackHeight) / 2)
        let distance = max(0, inlineTop - pinnedTop)
        return (max(inlineTop, pinnedTop), 1 - min(1, distance / 36), inlineTop <= pinnedTop)
    }

    init(collapsedStatusCenterY: CGFloat, expandedPhotoHeight: CGFloat?, extraNameHeight: CGFloat, hasMusic: Bool, hasBalance: Bool) {
        let statusY = expandedPhotoHeight.map { $0 - 39 } ?? collapsedStatusCenterY
        let musicInset: CGFloat = hasMusic ? 40 : 0
        let balanceInset: CGFloat = hasBalance ? 32 : 0
        statusCenterY = statusY
        nameCenterY = statusY - 24 - extraNameHeight / 2
        musicY = statusY + 27
        balanceY = statusY + 19 + musicInset
        actionsY = musicY + musicInset + balanceInset
    }
}

extension EdgeEffectView {
    func updateProfileNavigation(barFrame: CGRect, color: NSColor, overPhoto: Bool, blurEnabled: Bool, transition: ContainedViewLayoutTransition) {
        var frame = barFrame
        frame.size.height = barFrame.height / 2 + 58
        var blurFrame = frame
        blurFrame.size.height -= 10
        let blur = blurEnabled ? Blur(rect: blurFrame, edgeSize: 62, radius: 4) : nil
        let opacity: CGFloat = overPhoto ? 0.18 : (blurEnabled ? 0.46 : 1)
        transition.updateFrame(view: self, frame: frame)
        update(color: overPhoto ? .black : color, blur: blur, alpha: opacity, edge: .bottom, edgeSize: 72, rect: frame, transition: transition)
    }
}

protocol PeerInfoColoredRow: AnyObject {
    var profileCardContainer: GeneralRowContainerView? { get }
    func setProfileAppearance(_ appearance: PeerInfoCardAppearance?)
}

struct PeerInfoCardAppearance: Equatable {
    let fill: NSColor
    let label: NSColor
    let separator = NSColor.white.withAlphaComponent(0.15)
    private let shade: CGFloat
    private let lift: CGFloat

    init(edge: NSColor) {
        let edge = edge.usingColorSpace(.sRGB) ?? edge
        let luminance = Self.luminance(edge)
        let lightness = luminance > 0.008856 ? 116 * pow(luminance, 1.0 / 3) - 16 : 903.3 * luminance
        let x = min(max((lightness - 52) / 14, 0), 1)
        shade = lightness < 26 ? 0 : 0.06 + 0.048 * x * x * (3 - 2 * x)
        lift = lightness < 26 ? 0.06 : 0
        fill = Self.fill(over: edge, shade: shade, lift: lift)

        let soft = Self.overlay(Self.overlay(fill, source: 1, amount: 1), source: 1, amount: 0.5)
        var label = soft
        var step: CGFloat = 0
        while (label.saturationComponent > 0.3 || (Self.luminance(label) + 0.05) / (Self.luminance(fill) + 0.05) < 3.5), step < 0.7 {
            step += 0.02
            label = Self.mix(soft, .white, step)
        }
        self.label = label
    }

    func fill(over backdrop: NSColor) -> NSColor {
        return Self.fill(over: backdrop.usingColorSpace(.sRGB) ?? backdrop, shade: shade, lift: lift)
    }

    private static func fill(over backdrop: NSColor, shade: CGFloat, lift: CGFloat) -> NSColor {
        if lift > 0 {
            return mix(backdrop, .white, lift)
        }
        return mix(overlay(backdrop, source: 0, amount: 0.12), .black, shade)
    }

    var groupRowTheme: GeneralRowItem.Theme {
        rowTheme()
    }

    var mediaInk: (text: NSColor, accent: NSColor) {
        let lightness = Self.luminance(fill)
        let ink: NSColor = lightness > 0.179 ? .black : .white
        let accent: NSColor
        if ink == .black {
            accent = Self.mix(fill, .black, 0.84)
        } else {
            accent = (Self.luminance(label) + 0.05) / (lightness + 0.05) >= 3.5 ? label : ink
        }
        return (ink, accent)
    }

    var mediaRowTheme: GeneralRowItem.Theme {
        let ink = mediaInk
        return rowTheme(
            text: ink.text, accent: ink.accent,
            unselected: generateChatGroupToggleUnselected(foregroundColor: ink.accent, backgroundColor: fill),
            selected: generateChatGroupToggleSelected(foregroundColor: fill, backgroundColor: ink.accent)
        )
    }

    private func rowTheme(text: NSColor = .white, accent: NSColor? = nil, unselected: CGImage = theme.icons.chatToggleUnselected, selected: CGImage = theme.icons.chatToggleSelected) -> GeneralRowItem.Theme {
        GeneralRowItem.Theme(
            backgroundColor: fill,
            grayForeground: fill.blended(withFraction: 0.10, of: .white) ?? fill,
            borderColor: separator,
            accentColor: accent ?? label,
            textColor: text,
            grayTextColor: accent ?? label,
            unselectedImage: unselected,
            selectedImage: selected
        )
    }

    func updateCard(_ card: GeneralRowContainerView, screenY: CGFloat, backdropAt: (CGFloat) -> NSColor) {
        let colors = (0 ..< 8).map { index in
            fill(over: backdropAt(screenY + card.bounds.height * CGFloat(index) / 7)).cgColor
        }
        card.setBackgroundGradient(colors)
    }

    static func viewportLayout(size: CGSize, cardInset: CGFloat, headerHeight: CGFloat, navigationOverflow: CGFloat = 0, navigationHeight: CGFloat) -> (background: CGRect, navigation: CGRect, content: CGRect) {
        let background = CGRect(origin: .zero, size: size)
        let width = max(0, size.width - cardInset * 2)
        let top = cardInset + headerHeight
        let navigation = CGRect(x: cardInset, y: top + navigationOverflow, width: width, height: navigationHeight)
        let content = CGRect(x: cardInset, y: top, width: width, height: max(0, size.height - top - cardInset))
        return (background, navigation, content)
    }

    static func tabsArePinned(paneTop: CGFloat, scroll: CGFloat, navigationBottom: CGFloat) -> Bool {
        return paneTop - scroll <= navigationBottom
    }

    static let cardLayout = GeneralRowItem.Theme.CardLayout(maxWidth: 674, horizontalInset: 20, cornerRadius: 26)

    static func cardWidth(for width: CGFloat) -> CGFloat {
        return cardLayout.width(for: width)
    }

    static func applyCardLayout(to item: TableRowItem) {
        guard let item = item as? GeneralRowItem, case .modern = item.viewType,
              item.viewType != .separator, !item.fullSize, item.cardLayout == nil,
              !(item is BotProfileWidgetRowItem) else {
            return
        }
        item.setCardLayout(cardLayout)
    }

    static func contactEditTheme(edge: NSColor?) -> GeneralRowItem.Theme {
        let appearance = edge.map(PeerInfoCardAppearance.init(edge:))
        return GeneralRowItem.Theme(
            backgroundColor: appearance == nil ? theme.colors.background : .clear,
            highlightColor: appearance == nil ? theme.colors.grayHighlight : .clear,
            borderColor: appearance?.separator ?? theme.colors.border,
            accentColor: appearance == nil ? theme.colors.accent : .white,
            secondaryColor: appearance?.label ?? theme.colors.grayText,
            textColor: appearance == nil ? theme.colors.text : .white,
            grayTextColor: appearance?.label ?? theme.colors.grayText,
            redColor: appearance == nil ? theme.colors.redUI : .white,
            indicatorColor: appearance == nil ? theme.colors.indicatorColor : .white,
            cardLayout: cardLayout
        )
    }

    static func controlTint(_ color: NSColor) -> NSColor {
        let color = color.usingColorSpace(.sRGB) ?? color
        return NSColor(
            hue: color.hueComponent,
            saturation: min(1, color.saturationComponent * 1.18),
            brightness: min(1, color.brightnessComponent * 1.28),
            alpha: 0.84
        )
    }

    func colorize(_ original: NSAttributedString, with color: NSColor) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: original)
        text.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: text.length))
        return text
    }

    private static func overlay(_ base: NSColor, source: CGFloat, amount: CGFloat) -> NSColor {
        func channel(_ value: CGFloat) -> CGFloat {
            let overlay = value < 0.5 ? 2 * value * source : 1 - 2 * (1 - value) * (1 - source)
            return value + (overlay - value) * amount
        }
        return NSColor(srgbRed: channel(base.redComponent), green: channel(base.greenComponent), blue: channel(base.blueComponent), alpha: 1)
    }

    private static func mix(_ a: NSColor, _ b: NSColor, _ amount: CGFloat) -> NSColor {
        let b = b.usingColorSpace(.sRGB) ?? b
        return NSColor(srgbRed: a.redComponent + (b.redComponent - a.redComponent) * amount,
                       green: a.greenComponent + (b.greenComponent - a.greenComponent) * amount,
                       blue: a.blueComponent + (b.blueComponent - a.blueComponent) * amount,
                       alpha: 1)
    }

    private static func luminance(_ color: NSColor) -> CGFloat {
        func linear(_ channel: CGFloat) -> CGFloat {
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent) + 0.0722 * linear(color.blueComponent)
    }
}

final class PeerInfoActionRowItem: GeneralInteractedRowItem {
    override func viewClass() -> AnyClass {
        PeerInfoActionRowView.self
    }
}

class PeerInfoActionRowView: GeneralInteractedRowView, PeerInfoColoredRow {
    private var profileAppearance: PeerInfoCardAppearance?

    var profileCardContainer: GeneralRowContainerView? { containerView }
    override var backdorColor: NSColor { profileAppearance == nil ? super.backdorColor : .clear }
    override var highlightColor: NSColor { profileAppearance == nil ? super.highlightColor : .clear }
    override var borderColor: NSColor { profileAppearance?.separator ?? super.borderColor }

    func setProfileAppearance(_ appearance: PeerInfoCardAppearance?) {
        guard profileAppearance != appearance else { return }
        profileAppearance = appearance
        if appearance == nil {
            containerView.setBackgroundGradient(nil)
        }
        if let item {
            set(item: item, animated: false)
        }
    }

    override func set(item: TableRowItem, animated: Bool) {
        if let item = item as? GeneralInteractedRowItem, item.nameAttributed == nil {
            let color: NSColor
            if let profileAppearance {
                color = item.enabled ? .white : profileAppearance.label
            } else {
                color = item.enabled ? item.nameStyle.foregroundColor : theme.colors.grayText
            }
            item.nameLayout.setAttributedString(.initialize(string: item.name, color: color, font: item.nameStyle.font))
            item.nameLayout.measure(width: max(1, item.nameWidth))
        }
        super.set(item: item, animated: animated)
        if let profileAppearance, let item = item as? GeneralInteractedRowItem {
            if let value = textView?.textLayout {
                value.setAttributedString(profileAppearance.colorize(value.attributedString, with: profileAppearance.label))
            }
            if let description = item.descLayout, let descriptionView {
                let layout = TextViewLayout(profileAppearance.colorize(description.attributedString, with: profileAppearance.label),
                                            maximumNumberOfLines: description.maximumNumberOfLines)
                layout.measure(width: max(1, item.nameWidth))
                descriptionView.update(layout)
            }
        }
        updateColors()
    }
}
