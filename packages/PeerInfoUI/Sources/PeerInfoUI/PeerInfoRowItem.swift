import PlatformServices
import Cocoa
import Postbox
import HostedRows
import LoomCore
import LoomUI
import Colors; import FoundationUtils
import SwiftSignalKit
import TelegramTheme

enum PeerInfoInteractedType: Equatable {
    case none
    case next
    case nextContext(String)
    case nextCount(Int32?)
    case colorSwatches(Value)
    case balance([PeerInfoBalancePart])
    case selectable(Bool)
    case switchable(Bool)
    case context(String)
    case loading
    case badge(String, PlatformColor)
}

enum PeerInfoRowPosition: String {
    case first, last, inner, single
}

enum PeerInfoViewType: Equatable {
    case legacy
    case modern(position: PeerInfoRowPosition, insets: PlatformEdgeInsets)

    static let positions: [String: PeerInfoViewType] = [
        "legacy": .legacy, "heading": .textTopItem, "footer": .textBottomItem, "single": .singleItem,
        "first": .firstItem, "inner": .innerItem, "last": .lastItem
    ]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.card?.position == rhs.card?.position && lhs.innerInset == rhs.innerInset
    }

    private var card: (position: PeerInfoRowPosition, insets: PlatformEdgeInsets)? {
        guard case let .modern(position, insets) = self else { return nil }
        return (position, insets)
    }

    var innerInset: PlatformEdgeInsets { card?.insets ?? PlatformEdgeInsets(top: 0, left: 0, bottom: 0, right: 0) }
    var rowBackground: PlatformColor { self == .legacy ? theme.colors.background : .clear }
    var documentPosition: Value { .string(self == .legacy ? "legacy" : position.rawValue) }
    var position: PeerInfoRowPosition { card?.position ?? .single }

    func withUpdatedInsets(_ insets: PlatformEdgeInsets) -> PeerInfoViewType {
        guard let card else { return self }
        return .modern(position: card.position, insets: insets)
    }

    private static let itemInsets = PlatformEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
    static let firstItem: PeerInfoViewType = .modern(position: .first, insets: itemInsets)
    static let innerItem: PeerInfoViewType = .modern(position: .inner, insets: itemInsets)
    static let lastItem: PeerInfoViewType = .modern(position: .last, insets: itemInsets)
    static let singleItem: PeerInfoViewType = .modern(position: .single, insets: itemInsets)
    static let textTopItem: PeerInfoViewType = .modern(position: .single, insets: PlatformEdgeInsets(top: 0, left: 14, bottom: 5, right: 0))
    static let textBottomItem: PeerInfoViewType = .modern(position: .single, insets: PlatformEdgeInsets(top: 5, left: 14, bottom: 0, right: 0))
    static let separator: PeerInfoViewType = .modern(position: .single, insets: PlatformEdgeInsets(top: 0, left: 0, bottom: 0, right: 0))
}

struct PeerInfoCardLayout: Equatable {
    let maxWidth: CGFloat
    let horizontalInset: CGFloat
    let cornerRadius: CGFloat

    func width(for width: CGFloat) -> CGFloat {
        return max(0, min(maxWidth, width - horizontalInset * 2))
    }
}

struct PeerInfoRowTheme: Equatable {
    let cardLayout: PeerInfoCardLayout?
    let backgroundColor: PlatformColor
    let grayForeground: PlatformColor
    let highlightColor: PlatformColor
    let borderColor: PlatformColor
    let accentColor: PlatformColor
    let secondaryColor: PlatformColor
    let textColor: PlatformColor
    let grayTextColor: PlatformColor
    let redColor: PlatformColor
    let indicatorColor: PlatformColor
    let unselectedImage: LoomPixelImage
    let selectedImage: LoomPixelImage

    func documentColor(_ color: KeyPath<PeerInfoRowTheme, PlatformColor>) -> String {
        let value = self[keyPath: color]
        return "\(value.hexString)@\(value.alphaComponent)"
    }

    func documentHex(_ color: KeyPath<PeerInfoRowTheme, PlatformColor>) -> String {
        let argb = self[keyPath: color].argb
        return String(format: "#%08x", (argb << 8) | (argb >> 24))
    }

    static func initialize(_ theme: TelegramPresentationTheme) -> PeerInfoRowTheme {
        return .init(backgroundColor: theme.colors.background,
                     grayForeground: theme.colors.grayForeground,
                     highlightColor: theme.colors.grayHighlight,
                     borderColor: theme.colors.border,
                     accentColor: theme.colors.accent,
                     secondaryColor: theme.colors.grayUI,
                     textColor: theme.colors.text,
                     grayTextColor: theme.colors.grayText,
                     redColor: theme.colors.redUI,
                     indicatorColor: theme.colors.indicatorColor,
                     unselectedImage: theme.icons[.chatToggleUnselected],
                     selectedImage: theme.icons[.chatToggleSelected])
    }

    init(backgroundColor: PlatformColor = theme.colors.background,
         grayForeground: PlatformColor = theme.colors.grayForeground,
         highlightColor: PlatformColor = theme.colors.grayHighlight,
         borderColor: PlatformColor = theme.colors.border,
         accentColor: PlatformColor = theme.colors.accent,
         secondaryColor: PlatformColor = theme.colors.grayText,
         textColor: PlatformColor = theme.colors.text,
         grayTextColor: PlatformColor = theme.colors.grayText,
         redColor: PlatformColor = theme.colors.redUI,
         indicatorColor: PlatformColor = theme.colors.indicatorColor,
         unselectedImage: LoomPixelImage = theme.icons[.chatToggleUnselected],
         selectedImage: LoomPixelImage = theme.icons[.chatToggleSelected],
         cardLayout: PeerInfoCardLayout? = nil) {
        self.cardLayout = cardLayout
        self.backgroundColor = backgroundColor
        self.grayForeground = grayForeground
        self.highlightColor = highlightColor
        self.borderColor = borderColor
        self.accentColor = accentColor
        self.secondaryColor = secondaryColor
        self.textColor = textColor
        self.grayTextColor = grayTextColor
        self.redColor = redColor
        self.indicatorColor = indicatorColor
        self.unselectedImage = unselectedImage
        self.selectedImage = selectedImage
    }
}

class PeerInfoRowItem: HostedRowItem {
    var profileRole: LoomRecord = [:]
    let enabled: Bool
    var documentHeight: CGFloat = 0
    var _height: CGFloat
    override var height: CGFloat {
        return _height
    }

    var inset: PlatformEdgeInsets { outerInset }
    private let outerInset: PlatformEdgeInsets
    let action: () -> Void
    let type: PeerInfoInteractedType
    let viewType: PeerInfoViewType
    let customTheme: PeerInfoRowTheme?
    private(set) var cardLayout: PeerInfoCardLayout?

    override var backdorColor: PlatformColor {
        return customTheme?.backgroundColor ?? super.backdorColor
    }

    init(_ initialSize: NSSize, height: CGFloat = 40.0, stableId: AnyHashable = arc4random(), type: PeerInfoInteractedType = .none, viewType: PeerInfoViewType = .legacy, action: @escaping () -> Void = {}, inset: PlatformEdgeInsets = PlatformEdgeInsets(left: 20, right: 20), enabled: Bool = true, customTheme: PeerInfoRowTheme? = nil) {
        self.type = type
        _height = height
        self.outerInset = inset
        self.customTheme = customTheme
        self.cardLayout = customTheme?.cardLayout
        self.action = action
        self.enabled = enabled
        self.viewType = viewType
        super.init(initialSize, stableId: stableId)
        _ = self.makeSize(initialSize.width)
    }

    override var instantlyResize: Bool {
        return true
    }

    override var canBeAnchor: Bool {
        return false
    }

    func setCardLayout(_ layout: PeerInfoCardLayout) {
        let previousWidth = blockWidth
        cardLayout = layout
        if blockWidth != previousWidth {
            _ = makeSize(width)
        }
    }

    var blockWidth: CGFloat {
        switch self.viewType {
        case .legacy:
            return self.width - self.inset.left - self.inset.right
        case .modern:
            if let card = cardLayout {
                return card.width(for: width)
            }
            return min(600, self.width - self.inset.left - self.inset.right)
        }
    }

    override var accessibilityIsSpacer: Bool {
        return Swift.type(of: self) == PeerInfoRowItem.self
    }
}

class PeerInfoButtonRowItem: PeerInfoRowItem {
    override var accessibilityRole: PlatformAccessibilityRole? { .button }

    override var accessibilityIncludesChildren: Bool { false }

    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }
}

final class PeerInfoActionRowItem: PeerInfoRowItem {
    let avatarPeer: Peer?
    let provider: LoomRecord?
    let name: String
    let nameColor: PlatformColor
    let icon: LoomPixelImage?
    var inviteMember: (() -> Void)?
    let disabledAction: (() -> Void)?
    let boostLevelBadge: Int?
    private let menuItems: (() -> [ContextMenuItem])?

    var leadingIconSize: NSSize? { provider == nil ? icon?.systemSize : NSSize(width: 30, height: 30) }

    init(_ initialSize: NSSize, stableId: AnyHashable = arc4random(), name: String, avatarPeer: Peer? = nil, provider: LoomRecord? = nil, icon: LoomPixelImage? = nil, nameColor: PlatformColor = theme.colors.text, type: PeerInfoInteractedType = .none, viewType: PeerInfoViewType = .legacy, action: @escaping () -> Void = {}, enabled: Bool = true, disabledAction: (() -> Void)? = nil, menuItems: (() -> [ContextMenuItem])? = nil, customTheme: PeerInfoRowTheme? = nil, boostLevelBadge: Int? = nil) {
        self.avatarPeer = avatarPeer
        self.provider = provider
        self.boostLevelBadge = boostLevelBadge
        self.name = name
        self.menuItems = menuItems
        self.nameColor = nameColor
        self.icon = icon
        self.disabledAction = disabledAction
        super.init(initialSize, height: 0, stableId: stableId, type: type, viewType: viewType, action: action, enabled: enabled, customTheme: customTheme)
    }

    override var height: CGFloat {
        documentHeight > 0 ? documentHeight : height(usingTitleHeight: viewType == .legacy || name.isEmpty ? 0 : TextSystem.singleLineHeight(for: .normal(.title)))
    }

    func height(usingTitleHeight titleHeight: CGFloat) -> CGFloat {
        switch viewType {
        case .legacy:
            return super.height + 40
        case let .modern(_, insets):
            return super.height + insets.top + insets.bottom + titleHeight
        }
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        if let menuItems {
            return .single(menuItems())
        }
        return super.menuItems(in: location)
    }

    override var accessibilityLabel: String? {
        return name.isEmpty ? nil : name
    }

    override var accessibilityValue: String? {
        switch type {
        case let .context(value), let .nextContext(value), let .badge(value, _):
            return value.isEmpty ? nil : value
        default:
            return nil
        }
    }

    override var accessibilityRole: PlatformAccessibilityRole? {
        switch type {
        case .switchable:
            return .checkBox
        case .selectable:
            return .radioButton
        case .loading:
            return .busyIndicator
        default:
            return .button
        }
    }

    override var accessibilityIsEnabled: Bool { enabled }

    override var accessibilityIncludesChildren: Bool {
        return false
    }

    override func accessibilityPerformPress() -> Bool {
        if enabled {
            action()
        } else {
            disabledAction?()
        }
        return true
    }
}

enum PeerInfoRowTextType {
    case plain(String)
    case text(PeerInfoRowText)
    case spans([LoomCoreTextBackend.Label.Span])
    case markdown(String, linkHandler: (String) -> Void)

}
