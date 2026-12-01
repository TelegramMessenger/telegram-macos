import Cocoa
import TGUIKit
import TelegramTheme
import GeneralRows

public enum AIAssistantArtwork {
    public static func dictatorLogo(size: CGFloat) -> CGImage? {
        guard let url = Bundle.module.url(forResource: "DictatorLogo", withExtension: "png"), let logo = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let pixel = Int(size * 2)
        guard let context = CGContext(data: nil, width: pixel, height: pixel, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(logo, in: CGRect(x: 0, y: 0, width: pixel, height: pixel))
        return context.makeImage()
    }

    public static func badge(size: CGFloat, cornerRadius: CGFloat? = nil) -> CGImage? {
        let pixel = Int(size * 2)
        guard let context = CGContext(data: nil, width: pixel, height: pixel, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.scaleBy(x: 2, y: 2)
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        let radius = cornerRadius ?? size / 2
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        let colors = [NSColor(red: 0.42, green: 0.36, blue: 0.98, alpha: 1).cgColor, NSColor(red: 0.85, green: 0.33, blue: 0.86, alpha: 1).cgColor, NSColor(red: 1.0, green: 0.55, blue: 0.38, alpha: 1).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.6, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
        }
        if #available(macOS 11.0, *), let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size * 0.5, weight: .semibold)) {
            let tinted = NSImage(size: symbol.size, flipped: false) { bounds in
                symbol.draw(in: bounds)
                NSColor.white.set()
                bounds.fill(using: .sourceAtop)
                return true
            }
            if let image = tinted.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let width = symbol.size.width, height = symbol.size.height
                context.draw(image, in: CGRect(x: (size - width) / 2, y: (size - height) / 2, width: width, height: height))
            }
        }
        return context.makeImage()
    }
}

final class AIAssistantHeaderRowItem: GeneralRowItem {
    struct Bubble {
        let layout: TextViewLayout
        let outgoing: Bool
    }

    let headerLayout: TextViewLayout
    let bubbles: [Bubble]
    let options: [OptionsListView.Option]
    let badge: CGImage?
    private let contentWidth: CGFloat

    init(_ initialSize: NSSize, stableId: AnyHashable, title: String, text: String, demo: [(String, Bool)], options: [(String, String, String)]) {
        let headerText = NSMutableAttributedString()
        headerText.append(string: title, color: theme.colors.text, font: .medium(.header))
        headerText.append(string: "\n")
        headerText.append(string: text, color: theme.colors.grayText, font: .normal(.text))
        self.contentWidth = initialSize.width - 40
        self.headerLayout = TextViewLayout(headerText, alignment: .center)
        self.headerLayout.measure(width: contentWidth)
        self.bubbles = demo.map { text, outgoing in
            let layout = TextViewLayout(.initialize(string: text, color: outgoing ? theme.colors.textBubble_outgoing : theme.colors.text, font: .normal(.text)))
            layout.measure(width: (initialSize.width - 40) * 0.72)
            return Bubble(layout: layout, outgoing: outgoing)
        }
        self.options = options.compactMap { symbol, header, text in
            var image: CGImage? = AIAssistantArtwork.badge(size: 18)
            if #available(macOS 11.0, *) {
                image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 18, weight: .regular))?.precomposed(theme.colors.accent) ?? image
            }
            guard let image else {
                return nil
            }
            return OptionsListView.Option(image: image, header: .init(.initialize(string: header, color: theme.colors.text, font: .medium(.text))), text: .init(.initialize(string: text, color: theme.colors.grayText, font: .normal(.text))), width: initialSize.width - 40)
        }
        self.badge = AIAssistantArtwork.dictatorLogo(size: 84) ?? AIAssistantArtwork.badge(size: 84)
        super.init(initialSize, stableId: stableId, viewType: .legacy)
    }

    var bubblesHeight: CGFloat {
        return bubbles.reduce(0) { $0 + $1.layout.layoutSize.height + 16 + 6 } + 16
    }

    override var height: CGFloat {
        var height: CGFloat = 84 + 16
        height += headerLayout.layoutSize.height + 20
        if !bubbles.isEmpty {
            height += bubblesHeight + 20
        }
        height += OptionsListView.height(options: options, spacing: 16) + 10
        return height
    }

    override func viewClass() -> AnyClass {
        return AIAssistantHeaderRowView.self
    }

    override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(headerLayout.attributedString)
    }
}

private final class AIAssistantDemoView: View {
    private var bubbleViews: [(View, TextView, Bool)] = []

    func update(_ bubbles: [AIAssistantHeaderRowItem.Bubble]) {
        bubbleViews.forEach { $0.0.removeFromSuperview() }
        bubbleViews = bubbles.map { bubble in
            let container = View()
            container.layer?.cornerRadius = 14
            container.backgroundColor = bubble.outgoing ? theme.colors.bubbleBackground_outgoing.first ?? theme.colors.accent : theme.colors.background
            let text = TextView()
            text.userInteractionEnabled = false
            text.isSelectable = false
            text.update(bubble.layout)
            container.addSubview(text)
            addSubview(container)
            return (container, text, bubble.outgoing)
        }
        layer?.cornerRadius = 16
        backgroundColor = theme.colors.listBackground
        needsLayout = true
    }

    override func layout() {
        super.layout()
        var y: CGFloat = 8
        for (container, text, outgoing) in bubbleViews {
            let size = NSMakeSize(text.frame.width + 24, text.frame.height + 16)
            container.frame = NSMakeRect(outgoing ? frame.width - size.width - 10 : 10, y, size.width, size.height)
            text.setFrameOrigin(12, 8)
            y += size.height + 6
        }
    }
}

private final class AIAssistantHeaderRowView: GeneralContainableRowView {
    private let badgeView = ImageView()
    private let headerView = TextView()
    private let demoView = AIAssistantDemoView()
    private let optionsView = OptionsListView(frame: .zero)

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        badgeView.isAccessibilityDecorative = true
        addSubview(badgeView)
        addSubview(headerView)
        addSubview(demoView)
        addSubview(optionsView)
        headerView.isSelectable = false
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func layout() {
        super.layout()
        guard let item = item as? AIAssistantHeaderRowItem else {
            return
        }
        badgeView.centerX(y: 0)
        headerView.centerX(y: badgeView.frame.maxY + 16)
        var y = headerView.frame.maxY + 20
        if item.bubbles.isEmpty {
            demoView.isHidden = true
        } else {
            demoView.isHidden = false
            demoView.frame = NSMakeRect(20, y, frame.width - 40, item.bubblesHeight)
            y = demoView.frame.maxY + 20
        }
        optionsView.centerX(y: y)
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? AIAssistantHeaderRowItem else {
            return
        }
        badgeView.image = item.badge
        badgeView.setFrameSize(84, 84)
        headerView.update(item.headerLayout)
        demoView.update(item.bubbles)
        optionsView.spacing = 16
        optionsView.update(options: item.options)
        needsLayout = true
    }
}
