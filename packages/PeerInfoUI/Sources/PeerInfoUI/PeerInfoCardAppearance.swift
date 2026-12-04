import Cocoa
import QuartzCore
import HostedRows
import TGUIKit
import TelegramTheme

enum PeerInfoAvatarScale {
    static func transform(_ scale: CGFloat, size: CGSize, anchorPoint: CGPoint) -> CATransform3D {
        guard scale != 1 else { return CATransform3DIdentity }
        let dx = (0.5 - anchorPoint.x) * size.width
        let dy = (0.5 - anchorPoint.y) * size.height
        let scaled = CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), scale, scale, 1)
        return CATransform3DTranslate(scaled, -dx, -dy, 0)
    }
}

struct PeerInfoHeaderStack {
    let statusCenterY: CGFloat
    let nameCenterY: CGFloat
    let musicY: CGFloat
    let balanceY: CGFloat
    let actionsY: CGFloat

    static let navigationTitleSpacing: CGFloat = 2

    static let navigationBackdropFadeDistance: CGFloat = 72

    static func giftCollapseFraction(scroll: CGFloat, nameCenterY: CGFloat, navigationHeight: CGFloat) -> CGFloat {
        let distance = max(1, nameCenterY - navigationHeight / 2)
        return min(1, max(0, scroll) / distance)
    }

    private static func pinnedTitleTop(navigation: NSRect, titleHeight: CGFloat, statusHeight: CGFloat, backingScale: CGFloat) -> CGFloat {
        let stackHeight = titleHeight + (statusHeight > 0 ? statusHeight + navigationTitleSpacing : 0)
        return navigation.minY + floorToScreenPixels(backingScale, (navigation.height - stackHeight) / 2)
    }

    static func titlePlacement(inlineTop: CGFloat, navigation: NSRect?, titleHeight: CGFloat, statusHeight: CGFloat,
                               backingScale: CGFloat) -> (top: CGFloat, progress: CGFloat, pinned: Bool) {
        guard let navigation, !navigation.isEmpty else { return (inlineTop, 0, false) }
        let pinnedTop = pinnedTitleTop(navigation: navigation, titleHeight: titleHeight, statusHeight: statusHeight, backingScale: backingScale)
        let distance = max(0, inlineTop - pinnedTop)
        return (max(inlineTop, pinnedTop), 1 - min(1, distance / 36), inlineTop <= pinnedTop)
    }

    static func navigationBackdropAlpha(inlineTop: CGFloat, navigation: NSRect?, titleHeight: CGFloat, statusHeight: CGFloat,
                                        backingScale: CGFloat) -> CGFloat {
        guard let navigation, !navigation.isEmpty else { return 0 }
        let pinnedTop = pinnedTitleTop(navigation: navigation, titleHeight: titleHeight, statusHeight: statusHeight, backingScale: backingScale)
        let distance = max(0, inlineTop - pinnedTop)
        return 1 - min(1, distance / navigationBackdropFadeDistance)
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

    var groupRowTheme: PeerInfoRowTheme {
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

    var mediaRowTheme: PeerInfoRowTheme {
        let ink = mediaInk
        return rowTheme(
            text: ink.text, accent: ink.accent,
            unselected: generateChatGroupToggleUnselected(foregroundColor: ink.accent, backgroundColor: fill),
            selected: generateChatGroupToggleSelected(foregroundColor: fill, backgroundColor: ink.accent)
        )
    }

    private func rowTheme(text: NSColor = .white, accent: NSColor? = nil, unselected: CGImage = theme.icons.chatToggleUnselected, selected: CGImage = theme.icons.chatToggleSelected) -> PeerInfoRowTheme {
        PeerInfoRowTheme(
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

    static let cardLayout = PeerInfoCardLayout(maxWidth: 674, horizontalInset: 20, cornerRadius: 26)
    static let ownProfileCardLayout = PeerInfoCardLayout(maxWidth: 674, horizontalInset: 20, cornerRadius: 12)

    static func cardWidth(for width: CGFloat) -> CGFloat {
        return cardLayout.width(for: width)
    }

    static func applyCardLayout(to item: HostedRowItem) {
        applyCardLayout(to: item, layout: cardLayout, force: false)
    }

    static func applyCardLayout(to item: HostedRowItem, layout: PeerInfoCardLayout, force: Bool = false) {
        guard let item = item as? PeerInfoRowItem, case .modern = item.viewType,
              item.viewType != .separator, (force || item.cardLayout == nil),
              !(item is BotProfileWidgetRowItem) else {
            return
        }
        item.setCardLayout(layout)
    }

    static func contactEditTheme(edge: NSColor?, presentation: TelegramPresentationTheme = theme) -> PeerInfoRowTheme {
        let appearance = edge.map(PeerInfoCardAppearance.init(edge:))
        let colors = presentation.colors
        return PeerInfoRowTheme(
            backgroundColor: appearance == nil ? colors.background : .clear,
            highlightColor: appearance == nil ? colors.grayHighlight : .clear,
            borderColor: appearance?.separator ?? colors.border,
            accentColor: appearance == nil ? colors.accent : .white,
            secondaryColor: appearance?.label ?? colors.grayText,
            textColor: appearance == nil ? colors.text : .white,
            grayTextColor: appearance?.label ?? colors.grayText,
            redColor: appearance == nil ? colors.redUI : .white,
            indicatorColor: appearance == nil ? colors.indicatorColor : .white,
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

