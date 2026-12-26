import PlatformServices
import Foundation; import PeerInfoLayout
import Postbox
import HostedRows
import LoomCore
import LoomUI
import Colors; import FoundationUtils
import SwiftSignalKit
import TelegramTheme

typealias PeerInfoRowPosition = PeerInfoLayout.PeerInfoRowPosition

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

typealias PeerInfoCardLayout = PeerInfoLayout.PeerInfoCardLayout

public struct PeerInfoRowTheme: Equatable {
    public var backgroundColor = theme.colors.background
    public var grayForeground = theme.colors.grayForeground
    public var borderColor = theme.colors.border
    public var accentColor = theme.colors.accent
    public var textColor = theme.colors.text
    public var grayTextColor = theme.colors.grayText
    public var unselectedImage: LoomPixelImage = theme.icons[.chatToggleUnselected]
    public var selectedImage: LoomPixelImage = theme.icons[.chatToggleSelected]
    var cardLayout: PeerInfoCardLayout?

    func documentColor(_ color: KeyPath<PeerInfoRowTheme, PlatformColor>) -> String {
        let value = self[keyPath: color]
        return "\(value.hexString)@\(value.alphaComponent)"
    }

    func documentHex(_ color: KeyPath<PeerInfoRowTheme, PlatformColor>) -> String {
        let argb = self[keyPath: color].argb
        return String(format: "#%08x", (argb << 8) | (argb >> 24))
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
    let viewType: PeerInfoViewType
    private(set) var cardLayout: PeerInfoCardLayout?

    init(_ initialSize: CGSize, height: CGFloat = 40.0, stableId: AnyHashable = UInt32.random(in: .min ... .max), viewType: PeerInfoViewType = .legacy, action: @escaping () -> Void = {}, inset: PlatformEdgeInsets = PlatformEdgeInsets(left: 20, right: 20), enabled: Bool = true) {
        _height = height
        self.outerInset = inset
        self.action = action
        self.enabled = enabled
        self.viewType = viewType
        super.init(initialSize, stableId: stableId)
        if self is PeerInfoButtonRowItem { cardLayout = PeerInfoCardAppearance.cardLayout }
        _ = self.makeSize(initialSize.width)
    }

    func record(id: String, index: Int, kind: String) -> LoomRecord {
        ["id": .string(id), "index": .int(index), "kind": .string(kind), "enabled": .bool(enabled), "height": .double(height), "position": viewType.documentPosition]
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
        let isLegacy = self.viewType == .legacy
        return PeerInfoRowMetrics.blockWidth(totalWidth: self.width, outerHorizontalInset: self.inset.left + self.inset.right, isLegacy: isLegacy, cardLayout: cardLayout)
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
    let role: LoomRecord, avatarPeer: Peer?, balance: [PeerInfoBalancePart]?
    var name: String { role["title"]?.asString ?? "" }
    var inviteMember: (() -> Void)?
    private let menuItems: (() -> [ContextMenuItem])?

    init(_ initialSize: CGSize, stableId: AnyHashable = UInt32.random(in: .min ... .max), role: LoomRecord, avatarPeer: Peer? = nil, balance: [PeerInfoBalancePart]? = nil, viewType: PeerInfoViewType = .legacy, action: @escaping () -> Void = {}, menuItems: (() -> [ContextMenuItem])? = nil) {
        self.role = role
        self.avatarPeer = avatarPeer
        self.balance = balance
        self.menuItems = menuItems
        super.init(initialSize, height: 0, stableId: stableId, viewType: viewType, action: action, enabled: role["enabled"] != .bool(false))
    }

    override func record(id: String, index: Int, kind: String) -> LoomRecord {
        var record = super.record(id: id, index: index, kind: kind)
        (record["role"], record["name"]) = (.record(role), .string(name))
        record["balance"] = balance.map { .list($0.map { .record(["currency": .string($0.currency.rawValue), "text": .string($0.text)]) }) }
        return record
    }

    override var height: CGFloat {
        documentHeight > 0 ? documentHeight : height(usingTitleHeight: viewType == .legacy || name.isEmpty ? 0 : TextSystem.singleLineHeight(for: .normal(.title)))
    }

    func height(usingTitleHeight titleHeight: CGFloat) -> CGFloat {
        let insets = viewType.innerInset
        return PeerInfoRowMetrics.actionRowHeight(baseHeight: super.height, isLegacy: viewType == .legacy, verticalInsets: insets.top + insets.bottom, titleHeight: titleHeight)
    }

    override func menuItems(in location: CGPoint) -> Signal<[ContextMenuItem], NoError> {
        if let menuItems {
            return .single(menuItems())
        }
        return super.menuItems(in: location)
    }

    override var accessibilityLabel: String? {
        return name.isEmpty ? nil : name
    }

    override var accessibilityValue: String? {
        ["context", "badge", "detail"].lazy.compactMap { self.role[$0]?.asString }.first { !$0.isEmpty }
    }

    override var accessibilityRole: PlatformAccessibilityRole? {
        if role["loading"] == .bool(true) { return .busyIndicator }
        if case .bool? = role["on"] { return .checkBox }
        if case .bool? = role["selected"] { return .radioButton }
        return .button
    }

    override var accessibilityIsEnabled: Bool { enabled }

    override var accessibilityIncludesChildren: Bool {
        return false
    }

    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }
}

enum PeerInfoRowTextType {
    case plain(String)
    case text(PeerInfoRowText)
    case spans([LoomCoreTextBackend.Label.Span])
    case markdown(String, linkHandler: (String) -> Void)
}
