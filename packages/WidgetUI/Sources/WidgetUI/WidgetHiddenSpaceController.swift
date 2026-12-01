import Foundation
import Cocoa
import TGUIKit
import TelegramTheme
import TelegramIconsTheme
import TelegramContext
import TelegramUtils
import Localization

public struct WidgetHiddenSpaceCard {
    public let explain: () -> Void
    public let hideChats: () -> Void
    public let leave: () -> Void

    public init(explain: @escaping () -> Void, hideChats: @escaping () -> Void, leave: @escaping () -> Void) {
        self.explain = explain
        self.hideChats = hideChats
        self.leave = leave
    }
}

private struct WidgetHiddenSpaceFact {
    let symbol: String
    let color: NSColor
    let title: String
    let subtitle: String
}

private let widgetHiddenSpaceFacts: [WidgetHiddenSpaceFact] = [
    WidgetHiddenSpaceFact(symbol: "key.fill", color: NSColor(red: 0x58 / 255.0, green: 0x56 / 255.0, blue: 0xD6 / 255.0, alpha: 1), title: "Opens only with your phrase", subtitle: "Type it in chat search"), //TODOLANG
    WidgetHiddenSpaceFact(symbol: "eye.slash.fill", color: NSColor(red: 0x00 / 255.0, green: 0x7A / 255.0, blue: 0xFF / 255.0, alpha: 1), title: "Hidden everywhere else", subtitle: "List, search, badge, notifications"), //TODOLANG
    WidgetHiddenSpaceFact(symbol: "phone.down.fill", color: NSColor(red: 0xFF / 255.0, green: 0x3B / 255.0, blue: 0x30 / 255.0, alpha: 1), title: "Calls are declined silently", subtitle: "Unless you are in this mode"), //TODOLANG
    WidgetHiddenSpaceFact(symbol: "lock.fill", color: NSColor(red: 0xFF / 255.0, green: 0x95 / 255.0, blue: 0x00 / 255.0, alpha: 1), title: "Closes when you step away", subtitle: "⌘L, sleep, screen lock or idle"), //TODOLANG
]

private func widgetHiddenSpaceSymbol(_ name: String, pointSize: CGFloat, side: CGFloat, color: NSColor, background: NSColor? = nil, cornerRadius: CGFloat = 0) -> CGImage? {
    return generateImage(NSMakeSize(side, side), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        if let background = background {
            ctx.addPath(CGPath(roundedRect: CGRect(origin: CGPoint(), size: size), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
            ctx.setFillColor(background.cgColor)
            ctx.fillPath()
        }
        guard #available(macOS 11.0, *), let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
            return
        }
        let symbol = base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)) ?? base
        let scale: CGFloat = 4
        guard let glyphContext = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return
        }
        glyphContext.scaleBy(x: scale, y: scale)
        let symbolSize = symbol.size
        let rect = NSRect(x: (size.width - symbolSize.width) / 2, y: (size.height - symbolSize.height) / 2, width: symbolSize.width, height: symbolSize.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: glyphContext, flipped: false)
        symbol.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        glyphContext.setBlendMode(.sourceIn)
        glyphContext.setFillColor(color.cgColor)
        glyphContext.fill(CGRect(origin: CGPoint(), size: size))
        if let glyph = glyphContext.makeImage() {
            ctx.draw(glyph, in: CGRect(origin: CGPoint(), size: size))
        }
    }, scale: System.backingScale)
}

private final class WidgetHiddenSpaceFactView: View {
    private let iconView = View()
    private let titleView = TextView()
    private let subtitleView = TextView()
    private let fact: WidgetHiddenSpaceFact

    init(fact: WidgetHiddenSpaceFact) {
        self.fact = fact
        super.init(frame: .zero)
        self.iconView.layer?.contentsGravity = .resizeAspect
        self.iconView.layer?.contents = widgetHiddenSpaceSymbol(fact.symbol, pointSize: 13, side: 28, color: .white, background: fact.color, cornerRadius: 8)
        self.titleView.userInteractionEnabled = false
        self.titleView.isSelectable = false
        self.subtitleView.userInteractionEnabled = false
        self.subtitleView.isSelectable = false
        self.addSubview(self.iconView)
        self.addSubview(self.titleView)
        self.addSubview(self.subtitleView)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = theme as! TelegramPresentationTheme
        let textWidth = max(0, self.frame.width - 42)
        let titleLayout = TextViewLayout(.initialize(string: self.fact.title, color: theme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1)
        titleLayout.measure(width: textWidth)
        self.titleView.update(titleLayout)
        let subtitleLayout = TextViewLayout(.initialize(string: self.fact.subtitle, color: theme.colors.grayText, font: .normal(.short)), maximumNumberOfLines: 1)
        subtitleLayout.measure(width: textWidth)
        self.subtitleView.update(subtitleLayout)
        self.needsLayout = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize.width != self.frame.width
        super.setFrameSize(newSize)
        if changed {
            self.updateLocalizationAndTheme(theme: theme)
        }
    }

    override func layout() {
        super.layout()
        self.iconView.frame = NSMakeRect(0, floor((self.frame.height - 28) / 2), 28, 28)
        let textHeight = self.titleView.frame.height + 1 + self.subtitleView.frame.height
        let top = floor((self.frame.height - textHeight) / 2)
        self.titleView.setFrameOrigin(NSMakePoint(42, top))
        self.subtitleView.setFrameOrigin(NSMakePoint(42, self.titleView.frame.maxY + 1))
    }
}

final class WidgetHiddenSpaceContainer: View {
    static let rowHeight: CGFloat = 40

    private let factViews: [WidgetHiddenSpaceFactView]

    required init(frame frameRect: NSRect) {
        self.factViews = widgetHiddenSpaceFacts.map { WidgetHiddenSpaceFactView(fact: $0) }
        super.init(frame: frameRect)
        for view in self.factViews {
            self.addSubview(view)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static var contentHeight: CGFloat {
        return rowHeight * CGFloat(widgetHiddenSpaceFacts.count)
    }

    override func layout() {
        super.layout()
        let rowHeight = WidgetHiddenSpaceContainer.rowHeight
        let top = max(0, floor((self.frame.height - rowHeight * CGFloat(self.factViews.count)) / 2))
        for (index, view) in self.factViews.enumerated() {
            view.frame = NSMakeRect(6, top + CGFloat(index) * rowHeight, self.frame.width - 12, rowHeight)
        }
    }
}

final class WidgetHiddenSpaceController<Context: AccountContextProtocol>: TelegramGenericViewController<WidgetView<WidgetHiddenSpaceContainer>, Context> {
    override var defaultBarTitle: String {
        return localizedString("Telegram.WidgetHiddenSpaceController")
    }

    private let card: WidgetHiddenSpaceCard

    init(_ context: Context, card: WidgetHiddenSpaceCard) {
        self.card = card
        super.init(context)
        self.bar = .init(height: 0)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.genericView.dataView = WidgetHiddenSpaceContainer(frame: .zero)
        let card = self.card
        let addIcon: () -> CGImage = {
            return widgetHiddenSpaceSymbol("plus", pointSize: 13, side: 18, color: theme.colors.accent) ?? theme.icons.widget_peers_both
        }
        let leaveIcon: () -> CGImage = {
            return widgetHiddenSpaceSymbol("lock.fill", pointSize: 12, side: 18, color: theme.colors.accent) ?? theme.icons.fastSettingsLock
        }
        self.genericView.update(WidgetData(title: {
            return "Hidden Chats" //TODOLANG
        }, desc: {
            return "[How safe is this?]()" //TODOLANG
        }, descClick: {
            card.explain()
        }, buttons: [
            WidgetData.Button(text: { "Add Chats" }, selected: { false }, image: addIcon, click: { //TODOLANG
                card.hideChats()
            }),
            WidgetData.Button(text: { "Leave" }, selected: { false }, image: leaveIcon, click: { //TODOLANG
                card.leave()
            }),
        ], contentHeight: WidgetHiddenSpaceContainer.contentHeight))
        self.readyOnce()
    }
}
