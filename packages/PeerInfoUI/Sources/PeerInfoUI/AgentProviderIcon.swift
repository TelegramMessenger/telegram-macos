import Cocoa
import CoreText
import TGUIKit
import TelegramContext
import TelegramTheme
import LoomUI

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

class AgentIconRowItem: PeerInfoActionRowItem {
    let iconEmojiId: Int64?
    let iconContext: (any AccountContextProtocol)?
    let iconSize: NSSize
    let hostedVendorText: NSAttributedString?
    private(set) var hostedVendorLayout: LoomHostTextLayout?
    private(set) var hostedVendorWidth: CGFloat?

    init(_ size: NSSize, stableId: AnyHashable, context: (any AccountContextProtocol)?, name: String, iconEmojiId: Int64?,
         iconSize: AgentIconSize, description: String?, type: PeerInfoInteractedType, viewType: PeerInfoViewType,
         action: @escaping () -> Void, enabled: Bool = true, menuItems: (() -> [ContextMenuItem])? = nil, customTheme: PeerInfoRowTheme? = nil) {
        self.iconEmojiId = iconEmojiId
        self.iconContext = context
        self.iconSize = iconSize.dimensions
        self.hostedVendorText = description.map {
            NSAttributedString.initialize(string: $0, color: theme.colors.grayText, font: .normal(.text))
        }
        super.init(size, stableId: stableId, name: name, icon: iconSize.spacer,
                   type: type, viewType: viewType, action: action, enabled: enabled, menuItems: menuItems, customTheme: customTheme)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let textWidth = max(1, nameWidth)
        if let hostedVendorText, hostedVendorWidth != textWidth {
            hostedVendorWidth = textWidth
            hostedVendorLayout = TextSystem.shapeAttributedText(hostedVendorText, maxWidth: textWidth, alignment: .natural, lineLimit: 4)
        }
        return result
    }

    func height(forTitleHeight titleHeight: CGFloat) -> CGFloat {
        let base = height(usingTitleHeight: titleHeight)
        guard hostedVendorText != nil else { return base }
        let subtitleHeight = hostedVendorLayout?.size.height ?? 0
        if viewType == .legacy { return base + subtitleHeight }
        return base + ((hostedVendorLayout?.lines.count ?? 0) > 1 ? subtitleHeight - 10 : 8)
    }

    override var accessibilityHelp: String? {
        guard let hostedVendorText else { return super.accessibilityHelp }
        let spoken = TGUIKitAccessibility.spokenText(hostedVendorText)
        return spoken.isEmpty ? nil : spoken
    }
}

func agentFallbackIcon(name: String, dimensions: NSSize) -> CGImage? {
    let initial = name.first.map { String($0).uppercased() } ?? ""
    let text = NSAttributedString.initialize(string: initial, color: theme.colors.underSelectedColor, font: .medium(dimensions.width / 2))
    let line = CTLineCreateWithAttributedString(text)
    let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    let accent = theme.colors.accent.cgColor
    return generateImage(dimensions, contextGenerator: { size, context in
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
}

final class AgentProviderRowItem: AgentIconRowItem {
    init(_ size: NSSize, stableId: AnyHashable, context: (any AccountContextProtocol)?, provider: AgentProvider,
         type: PeerInfoInteractedType = .none, viewType: PeerInfoViewType, action: @escaping () -> Void = {},
         menuItems: (() -> [ContextMenuItem])? = nil, customTheme: PeerInfoRowTheme? = nil) {
        super.init(size, stableId: stableId, context: context, name: provider.name, iconEmojiId: provider.iconEmojiId,
                   iconSize: .provider, description: provider.vendor, type: type, viewType: viewType,
                   action: action, menuItems: menuItems, customTheme: customTheme)
    }
}
