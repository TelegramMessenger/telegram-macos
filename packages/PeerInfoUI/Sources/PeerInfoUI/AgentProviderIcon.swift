import Cocoa
import CoreText
import TGUIKit
import GeneralRows
import TelegramContext
import TelegramTheme
import InlineStickerLayer

enum AgentIconSize {
    case provider
    case model

    private static let providerSpacer = spacer(side: 30)
    private static let modelSpacer = spacer(side: 24)

    var dimensions: NSSize {
        switch self {
        case .provider: return NSMakeSize(30, 30)
        case .model: return NSMakeSize(24, 24)
        }
    }

    var spacer: CGImage? {
        switch self {
        case .provider: return Self.providerSpacer
        case .model: return Self.modelSpacer
        }
    }

    private static func spacer(side: CGFloat) -> CGImage? {
        return generateImage(NSMakeSize(side, side), contextGenerator: { size, context in
            context.clear(size.bounds)
        })
    }
}

class AgentIconRowItem: GeneralInteractedRowItem {
    let iconEmojiId: Int64?
    let iconContext: any AccountContextProtocol
    let iconSize: NSSize
    let fallbackIcon: CGImage?

    init(_ size: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, name: String, nameAttributed: NSAttributedString? = nil, iconEmojiId: Int64?, iconSize: AgentIconSize, description: String?, type: GeneralInteractedType, viewType: GeneralViewType, action: @escaping () -> Void, enabled: Bool = true, menuItems: (() -> [ContextMenuItem])? = nil, rightIcon: CGImage? = nil, customTheme: GeneralRowItem.Theme? = nil) {
        self.iconEmojiId = iconEmojiId
        self.iconContext = context
        self.iconSize = iconSize.dimensions
        let dimensions = iconSize.dimensions
        let initial = name.first.map { String($0).uppercased() } ?? ""
        let text = NSAttributedString.initialize(string: initial, color: theme.colors.underSelectedColor, font: .medium(dimensions.width / 2))
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let accent = theme.colors.accent.cgColor
        self.fallbackIcon = generateImage(dimensions, contextGenerator: { size, context in
            context.clear(size.bounds)
            let radius = floor(size.width / 4)
            context.setFillColor(accent)
            context.addPath(CGPath(roundedRect: size.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
            guard !bounds.isEmpty else { return }
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: size.width / 2 - bounds.midX, y: size.height / 2 - bounds.midY)
            CTLineDraw(line, context)
        })
        super.init(size, stableId: stableId, name: name, nameAttributed: nameAttributed, icon: iconSize.spacer, description: description, type: type, viewType: viewType, action: action, enabled: enabled, menuItems: menuItems, customTheme: customTheme, rightIcon: rightIcon)
    }

    override func viewClass() -> AnyClass { AgentIconRowView.self }
}

final class AgentProviderRowItem: AgentIconRowItem {
    init(_ size: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, provider: AgentProvider, type: GeneralInteractedType = .none, viewType: GeneralViewType, action: @escaping () -> Void = {}, menuItems: (() -> [ContextMenuItem])? = nil, customTheme: GeneralRowItem.Theme? = nil) {
        super.init(size, stableId: stableId, context: context, name: provider.name, iconEmojiId: provider.iconEmojiId, iconSize: .provider, description: provider.vendor, type: type, viewType: viewType, action: action, menuItems: menuItems, customTheme: customTheme)
    }
}

private final class AgentIconRowView: PeerInfoActionRowView {
    private let fallbackIcon = ImageView(frame: .zero)
    private var emojiIcon: InlineStickerItemLayer?
    private var emojiId: Int64?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        fallbackIcon.isEventLess = true
        fallbackIcon.isAccessibilityDecorative = true
        containerView.addSubview(fallbackIcon)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? AgentIconRowItem else { return }
        fallbackIcon.image = item.fallbackIcon
        if emojiId != item.iconEmojiId || emojiIcon?.bounds.size != item.iconSize || emojiIcon?.textColor != theme.colors.accent {
            emojiIcon?.contentDidUpdate = nil
            emojiIcon?.removeFromSuperlayer()
            emojiIcon = nil
            emojiId = item.iconEmojiId

            if let id = item.iconEmojiId {
                let icon = InlineStickerItemLayer(account: item.iconContext.account, inlinePacksContext: item.iconContext.inlinePacksContext, emoji: .init(fileId: id, file: nil, emoji: ""), size: item.iconSize, playPolicy: .framesCount(1), textColor: theme.colors.accent)
                icon.superview = containerView
                containerView.layer?.addSublayer(icon)
                emojiIcon = icon
                icon.isPlayable = true
                icon.contentDidUpdate = { [weak self, weak icon] _ in
                    guard let self, self.emojiIcon === icon else { return }
                    self.fallbackIcon.isHidden = true
                }
            }
        }
        fallbackIcon.isHidden = emojiIcon?.contents != nil
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? AgentIconRowItem else { return }
        var frame = containerView.focus(item.iconSize)
        switch item.viewType {
        case .legacy:
            frame.origin.x = item.inset.left
        case let .modern(_, insets):
            frame.origin.x = insets.left
        }
        fallbackIcon.frame = frame
        emojiIcon?.frame = frame
    }
}
